extends RefCounted
## The heap of broken rock at the foot of a corundum plateau's canal walls (CanalTalusNative): which triangles of a chunk's floor
## it lies on, for the mesh hung there (CanalWalls) and for the chunk's collision (PlanetChunk) alike.

const NATIVE := "res://scenes/planet/native/CanalTalusNative.cs"
## The chunk mesh's floor under it (PlanetChunk), as [method floor_of] gives it, with the ground's colours ("tints").
const META := &"canal_talus"
## Pitch (m) of the heap in the collision.
const COLLISION_PITCH_M := 3.1

static var _script: Script
static var _tried := false
static var _mutex := Mutex.new()


## CanalTalusNative for the network of [param data], counting from [param centre]; null without the C# assembly (no heap then,
## drawn or met). [param pitch_m]: between two vertices of the chunk.
static func native_for(data: PlanetData, centre: Vector3, pitch_m: float) -> RefCounted:
	_mutex.lock()
	if not _tried:
		_tried = true
		_script = NativeScript.load_usable(NATIVE, ["Configure", "Near", "Build", "Faces", "Surface"])
	_mutex.unlock()
	if _script == null or data.crack_noise().native == null:
		return null
	var n: RefCounted = _script.new()
	n.Configure(data.crack_noise().native, data.radius, data.crack_spacing_m, data.crack_width_m, pitch_m, centre)
	return n


## The floor a heap lies on in one chunk: {res, tris (the numbers of the grid's points, three a triangle), and at each of those
## corners its place ("points") and how much of the heap it bears ("shares", 0 to 1)}; empty without any.
## [param grid]: the (res + 1)² points, from the centre [param native] counts from; [param carved]: those the network carved;
## [param worked]: those a road, a railway or a pad moved; [param gone]: the cells drawn finer than the grid (GradeRefine), or
## empty; [param share_at]: how much of the network's depth the ground keeps at a unit direction.
static func floor_of(native: RefCounted, centre: Vector3, grid: PackedVector3Array, res: int, carved: PackedByteArray,
		worked: PackedByteArray, gone: PackedByteArray, share_at: Callable) -> Dictionary:
	if native == null or not carved.has(1):
		return {}
	var tris := PackedInt32Array()
	var bare := {}  # the points where the ground was worked: no heap there, none on what was built
	for yi in res:
		for xi in res:
			var i := yi * (res + 1) + xi
			var corners: Array[int] = [i, i + 1, i + res + 1, i + res + 2]
			if not gone.is_empty() and gone[yi * res + xi] == 1:
				for v in corners:
					bare[v] = true
				continue
			match carved[i] + carved[i + 1] + carved[i + res + 1] + carved[i + res + 2]:
				4:  # the grid's own diagonal (PlanetChunk._quad_flips)
					tris.append_array([i, i + res + 1, i + 1, i + 1, i + res + 1, i + res + 2])
				3:  # the half of the cell the wall leaves to the floor, wound as the whole ones
					if carved[i] == 0:
						tris.append_array([i + 1, i + res + 1, i + res + 2])
					elif carved[i + 1] == 0:
						tris.append_array([i + res + 2, i, i + res + 1])
					elif carved[i + res + 1] == 0:
						tris.append_array([i + 1, i, i + res + 2])
					else:
						tris.append_array([i, i + res + 1, i + 1])
	tris = native.Near(tris, grid)
	if tris.is_empty():
		return {}
	var known := {}
	var points := PackedVector3Array()
	var shares := PackedFloat32Array()
	for v in tris:
		if not known.has(v):
			var worn: bool = bare.has(v) or (v < worked.size() and worked[v] == 1)
			known[v] = 0.0 if worn else clampf(float(share_at.call((centre + grid[v]).normalized())), 0.0, 1.0)
		points.append(grid[v])
		shares.append(known[v])
	return {"res": res, "tris": tris, "points": points, "shares": shares}


## The faces of the heap on [param floor], for the collision, three corners each.
static func faces(native: RefCounted, floor: Dictionary) -> PackedVector3Array:
	if floor.is_empty():
		return PackedVector3Array()
	return native.Faces(floor.tris, floor.points, floor.shares, floor.res, COLLISION_PITCH_M)
