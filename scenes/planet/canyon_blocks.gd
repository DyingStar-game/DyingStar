@tool
extends "res://scenes/planet/hung_rock.gd"
## The broken rock of a canyon's walls on one terrain chunk (CanyonBlocksNative): blocks standing in front of the terrain's own
## wall, worn along the beds that run through them, laid flat in the rock where their chunk comes and out of it as he nears. The
## same blocks are in the collision (collision_faces), off the roads, the pads and the villages like the drawn ones.

const NATIVE := "res://scenes/planet/native/CanyonBlocksNative.cs"
## The blocks a chunk's builder found (CanyonBlocksNative.Layout) and what each wears, kept with its mesh.
const META := &"canyon_blocks"
const LOOK_META := &"canyon_blocks_look"
## Floats of a pack before its first block, then a block's (CanyonBlocksNative.Head and Stride).
const HEAD := 12
const STRIDE := 17
## Drawn together by cells of this side (m).
const GROUP_M := 180.0
## Up to this distance of a group (m), this detail; past them the beds' steps alone (2).
const LEVELS := [[70.0, 0], [360.0, 1]]
const PLAIN := 2
const HOLD := 1.12
## Their shadow falls from the groups this near (m), as far as the star's shadows are drawn.
const SHADOW_M := 480.0
## In the rock where their chunk comes, out of it at this share of that distance; at the fastest in RISE_S.
const LIE_SHARE := 0.92
const STAND_SHARE := 0.5
const RISE_S := 2.5

static var _script: Script
static var _tried := false
static var _mutex := Mutex.new()

var _pack: PackedFloat32Array
var _look: PackedByteArray
## of (numbers of blocks), box, level (-1: none), want, work, node, shade (the twin that casts its shadow).
var _groups: Array = []
var _grouping: ChunkWork
## How far in the rock they are, 1 hidden, 0 standing, before it is eased.
var _down := 1.0
var _lod_distance := Callable()
var _comes_m := 0.0


## CanyonBlocksNative, null without the C# assembly (the walls are then the terrain's alone, drawn and met alike).
static func native_script() -> Script:
	_mutex.lock()
	if not _tried:
		_tried = true
		_script = NativeScript.load_usable(NATIVE, ["Layout", "Look", "Mesh", "Faces", "Groups", "Ground"])
	_mutex.unlock()
	return _script


## The canyons whose walls break into blocks on chunk ([param nside], [param ipix]): the finest ones' of a body Nova dresses
## (its rock is drawn from the ground's settings), where a line runs.
static func _canyons_of(data: PlanetData, nside: int, ipix: int) -> RefCounted:
	if data.nova_relief == null or nside != (1 << data.max_quadtree_depth) or not data.has_pack_canyons() or native_script() == null:
		return null
	return data.pack_canyon_chunk_set(nside, ipix, 1.5 * HEALPix.pixel_side_length(nside, data.radius))


## The chunk's builder (a worker) finds its blocks from its [param ground] (its vertices from [param centre], its triangles,
## which of its grid's quads the refined ones replace) and keeps them with [param mesh], each with the ground's
## [param colours] and palette [param weights].
static func keep(mesh: ArrayMesh, data: PlanetData, nside: int, ipix: int, centre: Vector3, ground: Array,
		colours: PackedColorArray, weights: PackedByteArray) -> void:
	var canyons := _canyons_of(data, nside, ipix)
	if canyons == null:
		return
	var n: RefCounted = _script.new()
	var pack: PackedFloat32Array = n.Layout(ground[0], ground[1], ground[2], centre, data.radius, nside, ipix, canyons)
	if not pack.is_empty():
		mesh.set_meta(META, pack)
		mesh.set_meta(LOOK_META, n.Look(pack, colours, weights))


## What is scattered stands on where the ground of a canyon's walls is cut finer than the chunk's grid (the metas nova_fine):
## [param fine], those another change of the ground cut finer (empty: none), and the cells of [param ground] ([method keep]'s); with
## [param grid], the grid's points, its other cells too (empty: the canyon turns none of their diagonals).
static func ground_of(fine: Array, data: PlanetData, centre: Vector3, ground: Array, grid: PackedVector3Array) -> Array:
	if native_script() == null or ((ground[2] as PackedByteArray).is_empty() and grid.is_empty()):
		return fine
	return _script.new().Ground(ground[0], ground[1], ground[2], centre, data.radius, fine, grid)


## The faces of the same blocks for the collision of chunk ([param nside], [param ipix]), from the same ground as [param faces]
## (three corners each, from [param origin]; [param quads]: those replaced), wound as they are.
static func collision_faces(data: PlanetData, nside: int, ipix: int, faces: PackedVector3Array, quads: PackedByteArray,
		origin: Vector3) -> PackedVector3Array:
	var canyons := _canyons_of(data, nside, ipix)
	if canyons == null or faces.is_empty():
		return PackedVector3Array()
	var n: RefCounted = _script.new()
	var pack: PackedFloat32Array = n.Layout(faces, PackedInt32Array(range(faces.size())), quads, origin, data.radius, nside, ipix,
			canyons)
	if pack.is_empty():
		return PackedVector3Array()
	var of := PackedInt32Array()
	for list: PackedInt32Array in _clear(n.Groups(pack, GROUP_M), pack, NovaClearance.for_chunk(data, nside, ipix), origin):
		of.append_array(list)
	return n.Faces(pack, of, (faces[1] - faces[0]).cross(faces[2] - faces[0]).dot(origin) < 0.0)


## [param groups] of blocks without those standing on a road, a pad or a village ([param clearance], null: nothing around).
static func _clear(groups: Array, pack: PackedFloat32Array, clearance: NovaClearance, centre: Vector3) -> Array:
	if clearance == null:
		return groups
	var out := []
	for list: PackedInt32Array in groups:
		var kept := PackedInt32Array()
		for i in list:
			var k := HEAD + STRIDE * i
			var at := centre + Vector3(pack[k], pack[k + 1], pack[k + 2])
			if clearance.share_for(at.normalized(), pack[k + 3] + pack[k + 4], 0.99) > 0.99:
				kept.append(i)
		if not kept.is_empty():
			out.append(kept)
	return out


## Hangs the blocks of chunk [param mi] ([param nside], [param ipix]) on it, when its mesh has some. [param lod_distance]:
## from a place of the body's frame to its distance for the LOD (PlanetTerrain.lod_distance_of).
static func dress(mi: MeshInstance3D, data: PlanetData, nside: int, ipix: int, lod_distance: Callable) -> void:
	if not mi.mesh.has_meta(META) or native_script() == null:
		return
	var node = new()
	node.name = "CanyonBlocks"
	node._chunk = mi
	node._pack = mi.mesh.get_meta(META)
	node._look = mi.mesh.get_meta(LOOK_META)
	node._lod_distance = lod_distance
	node._comes_m = HEALPix.pixel_side_length(nside >> 1, data.radius) * sqrt(2.0) * PlanetLod.SUBDIVIDE_FACTOR
	var pack: PackedFloat32Array = node._pack
	var clearance := NovaClearance.for_chunk(data, nside, ipix)
	var centre := mi.position
	node._grouping = ChunkWork.new("canyon:groups", func() -> Array: return _grouped(pack, clearance, centre))
	mi.add_child(node)


static func _grouped(pack: PackedFloat32Array, clearance: NovaClearance, centre: Vector3) -> Array:
	var groups := []
	for list: PackedInt32Array in _clear(_script.new().Groups(pack, GROUP_M), pack, clearance, centre):
		var k := HEAD + STRIDE * list[0]
		var box := AABB(Vector3(pack[k], pack[k + 1], pack[k + 2]), Vector3.ZERO)
		for i in list:
			k = HEAD + STRIDE * i
			box = box.expand(Vector3(pack[k], pack[k + 1], pack[k + 2]))
		groups.append({"of": list, "box": box, "level": -1, "want": -1, "work": null, "node": null, "shade": null})
	return groups


## The detail wanted at [param dist] m for a group drawn at [param now].
static func level_at(dist: float, now: int) -> int:
	for l: Array in LEVELS:
		if dist < float(l[0]) * (HOLD if now >= 0 and now <= int(l[1]) else 1.0):
			return l[1]
	return PLAIN


## How far in the rock the blocks of a chunk [param dist] m away are, those that have them coming at [param comes] m.
static func down_at(dist: float, comes: float) -> float:
	return clampf(inverse_lerp(STAND_SHARE * comes, LIE_SHARE * comes, dist), 0.0, 1.0) if comes > 0.0 else 0.0


func _process(delta: float) -> void:
	if _grouping != null:
		if not _grouping.done():
			return
		_groups = _grouping.result()
		_grouping = null
	var want_down := down_at(_lod_distance.call(_chunk.position), _comes_m) if _lod_distance.is_valid() else 0.0
	var down := move_toward(_down, want_down, delta / RISE_S)
	if down != _down:
		_down = down
		for g: Dictionary in _groups:
			for mi: Variant in [g.node, g.shade]:
				if mi != null:
					(mi as MeshInstance3D).set_instance_shader_parameter(&"lod_morph", eased(down))
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = CHECK_S * randf_range(0.8, 1.2)  # not all the chunks in the same frame
	visible = _down < 1.0
	var cam := get_viewport().get_camera_3d()
	if cam == null or not is_visible_in_tree():
		return
	_turn_to_star()
	var eye := to_local(cam.global_position)
	for g: Dictionary in _groups:
		var box: AABB = g.box
		var near := eye.clamp(box.position, box.end).distance_to(eye)
		if g.work != null and g.work.done():
			_show(g, g.work.result())
			g.work = null
		var want := level_at(near, g.level)
		if g.work == null and want != g.level:
			g.want = want
			var a := [_pack, _look, g.of, want]
			g.work = ChunkWork.new("canyon:blocks", func() -> ArrayMesh: return _build(a))
		_shade(g, near < SHADOW_M)


static func _build(a: Array) -> ArrayMesh:
	var m: Array = _script.new().callv("Mesh", a)
	return _mesh_from(m[0], m[1], m[2], m[4], m[5], m[3], m[6], m[7], m[8]) if not (m[2] as PackedInt32Array).is_empty() else null


func _show(g: Dictionary, mesh: ArrayMesh) -> void:
	if g.node != null:
		(g.node as Node).queue_free()
	g.node = null
	g.shade = null
	g.level = g.want
	if mesh != null:
		g.node = _hung(mesh, eased(_down))
		(g.node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The shadow of group [param g], [param on] or not, cast by a twin with a plain shader (PlanetTerrain._canyon_shadow_twin says
## why): the ground's own, run in each shadow cascade, costs more than all the rest.
func _shade(g: Dictionary, on: bool) -> void:
	if g.node == null or on == (g.shade != null):
		return
	if not on:
		(g.shade as Node).queue_free()
		g.shade = null
		return
	var twin := MeshInstance3D.new()
	twin.mesh = (g.node as MeshInstance3D).mesh
	twin.material_override = shadow_material()
	twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	twin.layers = _chunk.layers
	twin.set_instance_shader_parameter(&"lod_morph", eased(_down))
	(g.node as Node).add_child(twin)
	g.shade = twin


const SHADOW_SHADER := preload("res://scenes/planet/canyon/canyon_shadow.gdshader")
static var _shadow_mat: ShaderMaterial = null


## The plain material a canyon's ground and its blocks cast their shadows with.
static func shadow_material() -> ShaderMaterial:
	if _shadow_mat == null:
		_shadow_mat = ShaderMaterial.new()
		_shadow_mat.shader = SHADOW_SHADER
	return _shadow_mat
