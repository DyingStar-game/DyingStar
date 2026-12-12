class_name DmFineField
extends Node3D
## The fine mesh of one Dying Mountain relief — a volcano (DmVolcanNative) or a mountain chain
## (DmChainNative); dunes give their own height function the same way — laid over the 25 m terrain.
## A quadtree of square tiles follows the viewer: 64 cells a side, from 4 096 m tiles at a 64 m pitch far
## away down to 256 m tiles at 4 m underfoot. A tile is built on a worker (its ground, then
## DmFineMesh.BuildTile in C#) and freed once out of range. The finest tiles around the players are the
## server's collision (collision_shape), from the same arrays.

## [tile side (m), grid pitch (m)] of each quadtree level, coarsest first.
const LEVELS := [[16384.0, 256.0], [8192.0, 128.0], [4096.0, 64.0], [2048.0, 32.0], [1024.0, 16.0], [512.0, 8.0], [256.0, 4.0]]
## A tile is split when the viewer is nearer than this many of its sides.
const SPLIT := 2.2
## Tiles are drawn up to this distance (m).
const FAR_M := 96000.0
## Side of a collision tile (m) and its level: the finest.
const TILE_M := 256.0
const COLLISION_PITCH_M := 4.0
## Where the relief is only a few metres high the mesh dips this deep under the terrain (m), and a tile's
## skirt hangs this low (m).
const RIM_SINK_M := 8.0
const SKIRT_M := 6.0
## Tiles started per frame, and running at once.
const STARTS_PER_FRAME := 3
const MAX_RUNNING := 8
## The wanted tiles are worked out again once the viewer has moved this far (m).
const REFRESH_M := 24.0


## One relief the field can mesh: its plane (centre, east, north), its C# object (BuildTile, TouchesTile)
## and the ground under it WITHOUT it.
class Relief:
	extends RefCounted
	var key := ""
	var data: PlanetData
	var c := Vector3.UP
	var east := Vector3.RIGHT
	var north := Vector3.FORWARD
	var native: RefCounted
	## The volcano whose terrain layer must be taken out of the ground; null for a chain (its layer adds nothing).
	var volcano: VolcanoRelief.Volcano = null

	func dir_at(x: float, y: float) -> Vector3:
		return (c + (east * x + north * y) / data.radius).normalized()

	## The ground without the relief at (x east, y north) — the same on client and server, worker-thread safe.
	func ground(x: float, y: float) -> float:
		var d := dir_at(x, y)
		var h := data.sample_height_for_direction(d)
		if volcano != null:
			h -= VolcanoRelief.offset(d, data.radius, volcano, data._mtn_finest_spacing)
		return h

	## (x east, y north) of a point of the planet's frame.
	func plane_of(p: Vector3) -> Vector2:
		var unit := p.normalized()
		var d := unit - c
		return Vector2(d.dot(east), d.dot(north)) * data.radius

	## The tile's own origin in the planet's frame: its south-west corner at altitude 0.
	func origin_of(x0: float, y0: float) -> Vector3:
		return dir_at(x0, y0) * data.radius


static func relief_of_volcano(data: PlanetData, v: VolcanoRelief.Volcano) -> Relief:
	if v.dm == null or v.native == null or not v.native.has_method("BuildTile"):
		return null
	var r := Relief.new()
	r.key = "v_" + VolcanoFeatures.key_of(v)
	r.data = data
	r.c = v.c
	r.east = v.native.East()
	r.north = v.native.North()
	r.native = v.native
	r.volcano = v
	return r


static func relief_of_chain(data: PlanetData, ridge: MountainRelief.Ridge) -> Relief:
	if ridge.dm == null:
		return null
	var r := Relief.new()
	r.key = "c_" + ridge.dm_key
	r.data = data
	r.c = ridge.dm.Centre()
	r.east = ridge.dm.East()
	r.north = ridge.dm.North()
	r.native = ridge.dm
	return r


## The arrays of the tile whose south-west corner is (x0, y0), of [param size] metres a side at [param pitch]:
## [vertices, normals, indices] relative to rel.origin_of(x0, y0). Worker-thread safe; the client's mesh and the
## server's collision both come from here.
static func tile_arrays(rel: Relief, x0: float, y0: float, size: float, pitch: float) -> Array:
	# The ground without the relief is smooth: 4 cells a tile side, one more ring around (reading it is the cost of a tile).
	var gp := size / 4.0
	var gn := 4 + 3
	var ground := PackedFloat64Array()
	ground.resize(gn * gn)
	for j in gn:
		for i in gn:
			ground[j * gn + i] = rel.ground(x0 + (i - 1) * gp, y0 + (j - 1) * gp)
	return rel.native.BuildTile(rel.data.radius, x0, y0, int(round(size / pitch)), pitch, ground, gn, x0 - gp, y0 - gp, gp,
			rel.origin_of(x0, y0), RIM_SINK_M, SKIRT_M)


## The collision of the finest tile (ix, iy): its own triangles at COLLISION_PITCH_M, without its skirt,
## relative to rel.origin_of(ix · TILE_M, iy · TILE_M).
static func collision_shape(rel: Relief, ix: int, iy: int) -> ConcavePolygonShape3D:
	var arr := tile_arrays(rel, ix * TILE_M, iy * TILE_M, TILE_M, COLLISION_PITCH_M)
	var verts: PackedVector3Array = arr[0]
	var idx: PackedInt32Array = arr[2]
	var cells := int(round(TILE_M / COLLISION_PITCH_M))
	var faces := PackedVector3Array()
	var surface := cells * cells * 6
	var skirt := cells * 4 * 6
	faces.resize(idx.size() - skirt)
	for k in faces.size():
		faces[k] = verts[idx[k if k < surface else k + skirt]]
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	return shape


## The finest tiles (Vector2i) of [param rel] a ground disc of [param radius_m] around [param dir] touches.
static func tiles_near(rel: Relief, dir: Vector3, radius_m: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var c := rel.plane_of(dir)
	for iy in range(int(floor((c.y - radius_m) / TILE_M)), int(floor((c.y + radius_m) / TILE_M)) + 1):
		for ix in range(int(floor((c.x - radius_m) / TILE_M)), int(floor((c.x + radius_m) / TILE_M)) + 1):
			var m := Vector2((ix + 0.5) * TILE_M, (iy + 0.5) * TILE_M)
			if (m - c).length() - 0.71 * TILE_M <= radius_m and rel.native.TouchesTile(ix * TILE_M, iy * TILE_M, TILE_M):
				out.append(Vector2i(ix, iy))
	return out


var _rel: Relief
var _mat: Material
var _chain_anchor := Vector2.INF

# An export tile may hold hundreds of remote ridges. Only resolve terrain colour
# and allocate the material once this chain actually needs a visible tile.
static func build_chain(rel: Relief, anchor: Vector2) -> Node3D:
	var field = build(rel, null)
	field._chain_anchor = anchor
	return field

## "level_ix_iy" -> {"node": MeshInstance3D or null, "task": bool, "dead": bool}
var _tiles := {}
var _wanted := {}
var _queue: Array[String] = []
var _joins_dirty := false
var _running := 0
var _built := 0
var _built_ms := 0.0
var _last_view := Vector2.INF
var _altitude := -INF


## The field of [param rel] with material [param mat]; it sits at the planet's centre (every tile carries its
## own origin). Add it under the node that holds the terrain chunks.
static func build(rel: Relief, mat: Material) -> Node3D:
	if rel == null:
		return null
	var f = new()  # not DmFineField.new(): the class cache may not know the name yet on a first run
	f.name = "DmFine_" + rel.key
	f._rel = rel
	f._mat = mat
	return f


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var eye := to_local(cam.global_position)
	var view := _rel.plane_of(eye)
	var altitude := maxf(0.0, eye.length() - _rel.data.radius)
	# Keep all close levels on high peaks. Above them, stop refining invisible detail.
	if view.distance_to(_last_view) > REFRESH_M or absf(altitude - _altitude) > maxf(REFRESH_M, altitude * 0.02):
		_collect(view, altitude)
	# Rebuild the priority list only when the view changes. Once settled there is
	# no scan of resident tiles, even if several reliefs are visible at once.
	if not _joins_dirty:
		return
	var started := 0
	while not _queue.is_empty() and started < STARTS_PER_FRAME and _running < MAX_RUNNING:
		if _mat == null and _chain_anchor.is_finite():
			var dir := HEALPix.lonlat2vec(_chain_anchor.x, _chain_anchor.y)
			_mat = DmFineMeshNode.material(_rel.east, _rel.c, _rel.north, _rel.data.ground_albedo_at(dir))
		var key: String = _queue.pop_back()
		var w: Array = _wanted[key]
		var t := {"node": null, "task": true, "dead": false}
		_tiles[key] = t
		started += 1
		_running += 1
		t.job = PerfTasks.add_task("dm:fine_tile", _build_tile.bind(t, float(w[0]), float(w[1]), int(w[2])))
	if _queue.is_empty() and _running == 0:
		for key: String in _tiles.keys():
			if not _wanted.has(key):
				var t: Dictionary = _tiles[key]
				if t.node != null:
					(t.node as Node).queue_free()
				t.dead = true
				_tiles.erase(key)
		_update_joins()
		_joins_dirty = false


# Tiles can still be sampling the field when the last chunk releases it on teleport.
func _exit_tree() -> void:
	for t in _tiles.values():
		if t.has("job"):
			WorkerThreadPool.wait_for_task_completion(t.job)
			t.erase("job")


func _collect(view: Vector2, altitude: float) -> void:
	_joins_dirty = true
	_last_view = view
	_altitude = altitude
	_wanted.clear()
	var root: float = LEVELS[0][0]
	# Include the complete outer ring of root tiles on both sides.
	var limit := FAR_M
	var span := limit + root
	if _chain_anchor.is_finite() and not _rel.native.TouchesTile(view.x - span, view.y - span, 2.0 * span):
		_queue.clear()
		return
	for iy in range(floori((view.y - limit) / root), floori((view.y + limit) / root) + 1):
		for ix in range(floori((view.x - limit) / root), floori((view.x + limit) / root) + 1):
			_want(0, ix, iy, view)
	_queue.clear()
	for key: String in _wanted:
		if not _tiles.has(key):
			_queue.append(key)
	_queue.sort_custom(func(a: String, b: String) -> bool: return _wanted[a][3] > _wanted[b][3])


## Quadtree descent: tile (ix, iy) of [param level] is wanted whole, or split in four nearer the viewer.
func _want(level: int, ix: int, iy: int, view: Vector2) -> void:
	var size: float = LEVELS[level][0]
	var x0 := ix * size
	var y0 := iy * size
	if not _rel.native.TouchesTile(x0, y0, size):
		return
	var d := (Vector2(x0 + 0.5 * size, y0 + 0.5 * size) - view).length()
	if d - 0.71 * size > FAR_M:
		return
	if level < LEVELS.size() - 1 and maxf(d, _altitude - 16000.0) < SPLIT * size:
		for j in 2:
			for i in 2:
				_want(level + 1, ix * 2 + i, iy * 2 + j, view)
		return
	_wanted["%d_%d_%d" % [level, ix, iy]] = [x0, y0, level, d]


## Worker: the tile's ground grid, then its arrays (C#).
func _build_tile(t: Dictionary, x0: float, y0: float, level: int) -> void:
	var t0 := Time.get_ticks_usec()
	var size: float = LEVELS[level][0]
	var arr := tile_arrays(_rel, x0, y0, size, float(LEVELS[level][1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = arr[0]
	arrays[Mesh.ARRAY_NORMAL] = arr[1]
	arrays[Mesh.ARRAY_INDEX] = arr[2]
	if arr.size() > 3:
		arrays[Mesh.ARRAY_COLOR] = arr[3]  # the relief's height over the ground (dm_roche.gdshader: fade at the foot)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_tile_built.call_deferred(t, mesh, _edges(arr[0]), _edges(arr[1]), _rel.origin_of(x0, y0), (Time.get_ticks_usec() - t0) / 1000.0)


func _tile_built(t: Dictionary, mesh: ArrayMesh, edges: Array, edge_normals: Array, origin: Vector3, ms: float) -> void:
	_running -= 1
	_built += 1
	_built_ms += ms
	if t.has("job"):
		WorkerThreadPool.wait_for_task_completion(t.job)
		t.erase("job")
	t.task = false
	if t.dead:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat
	mi.position = origin
	# The material reads positions in the relief's own frame (dm_roche.gdshader): this tile's offset in it.
	mi.set_instance_shader_parameter("dm_tile_origin", origin - _rel.c * _rel.data.radius)
	add_child(mi)
	t.node = mi
	t.edges = edges
	t.edge_normals = edge_normals
	if _running == 0:
		print("[DmFine] %s: %d tile(s) shown, %d built so far, %.1f ms a tile (worker)" % [name, _tiles.size(), _built,
				_built_ms / _built])


# Edges run west to east or south to north. Keep only the perimeter on the CPU.
static func _edges(vertices: PackedVector3Array) -> Array:
	var result := [PackedVector3Array(), PackedVector3Array(), PackedVector3Array(), PackedVector3Array()]
	for i in 65:
		result[0].append(vertices[i])
		result[1].append(vertices[i * 65 + 64])
		result[2].append(vertices[64 * 65 + i])
		result[3].append(vertices[i * 65])
	return result


# A strip uses both original polylines. It never displaces a collision vertex.
static func _bridge(fine: PackedVector3Array, coarse: PackedVector3Array, start: int,
		shift: Vector3, verts: PackedVector3Array, indices: PackedInt32Array) -> void:
	var base := verts.size()
	verts.append_array(fine)
	for j in 33:
		verts.append(coarse[start + j] + shift)
	for j in 32:
		var a := base + j * 2
		var b := base + 65 + j
		# The profiles can cross. Emit both windings for a one-sided rock material.
		for tri in [[a, a+1, b], [a+1, b+1, b], [a+1, a+2, b+1]]:
			indices.append_array(PackedInt32Array([tri[0], tri[1], tri[2], tri[2], tri[1], tri[0]]))


func _update_joins() -> void:
	for key in _wanted:
		var w: Array = _wanted[key]
		var level := int(w[2])
		if level == 0:
			continue
		var size := float(LEVELS[level][0])
		var ix := roundi(float(w[0]) / size)
		var iy := roundi(float(w[1]) / size)
		var tile: Dictionary = _tiles[key]
		var mi: MeshInstance3D = tile.node
		var adjacent := []
		for step in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
			var other := "%d_%d_%d" % [level-1, (ix+step.x)>>1, (iy+step.y)>>1]
			adjacent.append(other if _wanted.has(other) else "")
		if tile.get("adjacent", []) == adjacent:
			continue
		tile.adjacent = adjacent
		if tile.has("join"):
			tile.join.queue_free()
			tile.erase("join")
		var verts := PackedVector3Array()
		var idx := PackedInt32Array()
		var norms := PackedVector3Array()
		for side in 4:
			if adjacent[side] == "":
				continue
			var other: Dictionary = _tiles[adjacent[side]]
			var shift := (other.node as Node3D).position - mi.position
			var start := 32 * ((ix if side % 2 == 0 else iy) & 1)
			_bridge(tile.edges[side], other.edges[(side+2)%4], start, shift, verts, idx)
			norms.append_array(tile.edge_normals[side])
			norms.append_array(other.edge_normals[(side+2)%4].slice(start, start+33))
		if verts.is_empty():
			continue

		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_INDEX] = idx
		var join := MeshInstance3D.new()
		join.mesh = ArrayMesh.new()
		join.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		join.material_override = _mat
		join.set_instance_shader_parameter("dm_tile_origin", mi.position - _rel.c * _rel.data.radius)
		mi.add_child(join)
		tile.join = join
