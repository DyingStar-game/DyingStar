@tool
extends Node3D
## The great blocks standing on one terrain chunk of a corundum plateau (PlateauBlocksNative), hung on the chunk's node:
## all of them in one light mesh, and near the viewer each on its own, finer as he comes. The terrain itself is left as it
## is: the blocks stand on it, off the canals, the roads, the towns and the levelled ground.

const NATIVE := "res://scenes/planet/native/PlateauBlocksNative.cs"
const FREE_META := &"plateau_free"
const COLOURS_META := &"plateau_colors"
## The blocks its builder found (PlateauBlocksNative.Pack), kept with the chunk's mesh.
const PACK_META := &"plateau_pack"
## A block's level by the distance to its nearest side (m).
const LEVELS := [[130.0, 0], [480.0, 1], [1300.0, 2]]
const HOLD := 1.12
## The chunk's own light mesh, by the chunk's nside against the finest's: level and rays of an outline.
const FAR := [[3, 128], [4, 56]]
const CHECK_S := 0.2
const PARAMETERS := [&"chunk_origin_mod", &"chunk_center_local", &"chunk_pitch_m"]
## The one that changes once the chunk is there: where the star is.
const STAR := &"star_dir_world"
## Rays of an outline asked to the clearance (roads, pads, villages), and how often along each (m).
const CLEAR_RAYS := 24
const CLEAR_STEP_M := 12.0

## The foot of a block shows the rock as a canal's wall does this deep (m), for its colour (RockImpurity).
const DEEP_M := 120.0

## The level the collision is built at.
const COLLISION_LEVEL := 5

## The blocks lie in the ground where the chunks that wear them come, and stand at these shares of that distance: they come
## up as the viewer nears them, not all at once when their chunk does.
const LIE_SHARE := 0.95
const STAND_SHARE := 0.5
## At the fastest (s), for a chunk that comes late.
const RISE_S := 2.5

const ChunkWork := preload("res://scenes/planet/chunk_work.gd")
const CanalWalls := preload("res://scenes/planet/canal_walls.gd")
const MassifCrystals := preload("res://scenes/planet/volcano/massif_crystals.gd")

static var _script: Script
static var _tried := false
static var _mutex := Mutex.new()

var _chunk: MeshInstance3D
var _native: RefCounted
var _slot := 0
var _far_level := 3
var _refine := false
## A block: i (its number), at (middle, m), reach (m), level (-1: in the chunk's mesh), work, want (its level), node.
var _blocks: Array[Dictionary] = []
var _far: MeshInstance3D
var _far_work: ChunkWork
var _far_of := PackedInt32Array()
var _far_dirty := false
## Around the middles of its blocks, the widest of them, and is any drawn on its own or being built?
var _box := AABB()
var _widest := 0.0
var _idle := true
var _star: Variant
var _wait := 0.0
## How far down the blocks are, 1 flat in the ground, 0 standing, before it is eased (eased).
var _down := 0.0
var _want_down := 0.0
## Its chunk's distance for the LOD (PlanetTerrain.lod_distance_of), and the one the chunks that wear blocks come at (m).
var _lod_distance := Callable()
var _comes_m := 0.0
## Left without its chunk: going back down.
var _left := false


static func native_script() -> Script:
	_mutex.lock()
	if not _tried:
		_tried = true
		_script = NativeScript.load_usable(NATIVE, ["Layout", "Mesh", "Limit", "RayPoint", "Pack", "Unpack", "RaisedBy", "Faces"])
	_mutex.unlock()
	return _script


## The faces of the blocks standing on the finest chunk ([param nside], [param ipix]), for its collision: the blocks the
## client draws, from the same ground ([param grid], [param dirs]: the builder's), under the same zones and clearance.
static func collision_faces(data: PlanetData, nside: int, ipix: int, grid: Array, dirs: Array, origin: Vector3,
		zones: Array, masked: bool, pois: Array, frame: PlanetData.TileFrame) -> PackedVector3Array:
	var out := PackedVector3Array()
	var res := dirs.size() - 1
	var body: NovaBody = data.nova_relief if data.nova_relief != null else data.nova
	if body == null or nside != (1 << data.max_quadtree_depth) or native_script() == null:
		return out
	# The ground of each zone, and of none (the last one), once: its key is long to put together.
	var of_zone := PackedInt32Array()
	var worn := false
	for zone: Dictionary in zones + [{}]:
		of_zone.append(body.variant_id_for_zone(zone))
		worn = worn or NovaScatter.wears_corundum(body, of_zone[-1], data.corundum_default_rock)
	if not worn:
		return out
	var flat := PackedVector3Array()
	for row: PackedVector3Array in dirs:
		flat.append_array(row)
	var vids := PackedInt32Array()
	vids.resize(flat.size())
	var lookup := PlanetChunk.populate_zone_lookup(zones)
	if (lookup[0] as PackedInt32Array).is_empty():
		vids.fill(of_zone[int(lookup[2])])
	else:
		for k in flat.size():
			vids[k] = of_zone[PlanetChunk.first_populate_zone_at(lookup, zones, flat[k])]
	var local := PackedVector3Array()
	for p: Vector3 in grid:
		local.append(p - origin)
	var massifs: Array[RefCounted] = []
	if masked:
		massifs = MassifCrystals.near(data, flat)
	var free := PlanetChunk.plateau_free(data, body, flat, vids, masked, pois, frame, massifs)
	if free.is_empty():
		return out
	var fxy := HEALPix.pix2face_xy(nside, ipix)
	var n: RefCounted = _script.new()
	n.RaisedBy(raised(massifs, flat))
	var found := _layout(n, data, [origin, local, free, PackedColorArray(), res, int(fxy.face), int(fxy.ix), int(fxy.iy), nside], 128)
	var kept := _kept(n, found, NovaClearance.for_chunk(data, nside, ipix), origin, 128)
	var of := PackedInt32Array()
	for b: Dictionary in kept:
		of.append(b.i)
	if of.is_empty():
		return out
	# Wound like the ground's own triangles: the navmesh reads one side only (PlanetTerrain._make_chunk_collision_body).
	var up := origin.normalized()
	return n.Faces(of, COLLISION_LEVEL, up, (local[res + 1] - local[0]).cross(local[1] - local[0]).dot(up))


## How many times coarser than the finest a chunk of [param nside] is (0: the finest), -1 past those that wear the blocks.
static func _step_of(data: PlanetData, nside: int) -> int:
	for step in FAR.size():
		if (nside << step) == (1 << data.max_quadtree_depth):
			return step
	return -1


## Do the chunks of [param nside] wear the blocks?
static func worn_at(data: PlanetData, nside: int) -> bool:
	return _step_of(data, nside) >= 0


static func _layout(n: RefCounted, data: PlanetData, a: Array, rays: int) -> PackedFloat32Array:
	return n.Layout(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], data.radius, data.crack_noise().native,
			data.crack_spacing_m, data.crack_width_m, data.terrain_vertex_spacing_m(), rays)


## How far (m) the ground of the [param massifs] around (MassifCrystals.near) stands over the chunk's own at those directions:
## the blocks at their foot stand on it. Empty when there is none.
static func raised(massifs: Array[RefCounted], dirs: PackedVector3Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for m in massifs:
		var one: PackedFloat32Array = m.native.Over(dirs)
		if out.is_empty():
			out = one
			continue
		for k in out.size():
			out[k] = maxf(out[k], one[k])
	return out


## The chunk's builder (a worker) finds its blocks and keeps them with [param mesh], which goes to the disk with them.
## [param over]: how far a massif's foot stands over the ground ([method raised]).
static func keep(mesh: ArrayMesh, data: PlanetData, nside: int, ipix: int, centre: Vector3, grid: PackedVector3Array,
		free: PackedByteArray, colours: PackedColorArray, res: int, over := PackedFloat32Array()) -> void:
	var step := _step_of(data, nside)
	if step < 0 or native_script() == null or data.crack_noise().native == null:
		return
	var fxy := HEALPix.pix2face_xy(nside, ipix)
	var n: RefCounted = _script.new()
	n.RaisedBy(over)
	_layout(n, data, [centre, grid, free, colours, res, int(fxy.face), int(fxy.ix), int(fxy.iy), nside], FAR[step][1])
	mesh.set_meta(PACK_META, n.Pack())


## Starts getting ready the blocks of a chunk whose [param mesh] waits for its assembly, off the roads, the pads and the
## villages of now; null when it has none. The chunk comes on screen with them (ready, hang), never before.
static func prepare(mesh: ArrayMesh, data: PlanetData, nside: int, ipix: int, centre: Vector3) -> ChunkWork:
	if mesh == null or not mesh.has_meta(PACK_META) or native_script() == null or data.crack_noise().native == null:
		return null
	var step := _step_of(data, nside)
	if step < 0:
		return null
	var clearance := NovaClearance.for_chunk(data, nside, ipix)
	var slot := _slot_of(mesh)
	return ChunkWork.new("plateau:blocks", func() -> Array:
		var n: RefCounted = _script.new()
		var found: PackedFloat32Array = n.Unpack(mesh.get_meta(PACK_META), centre, mesh.get_meta("nova_grid"),
				mesh.get_meta(FREE_META), mesh.get_meta(COLOURS_META), int(mesh.get_meta("nova_res")), data.radius,
				data.crack_noise().native, data.crack_spacing_m, data.crack_width_m, data.terrain_vertex_spacing_m())
		var blocks := _kept(n, found, clearance, centre, FAR[step][1])
		var all := PackedInt32Array()
		for b in blocks:
			all.append(b.i)
		return [n, blocks, _mesh_of(n, all, FAR[step][0], slot), slot])


static func _slot_of(mesh: ArrayMesh) -> int:
	var vid: PackedInt32Array = PackedInt32Array(Array(mesh.get_meta("nova_vid")))
	var pal: Vector4 = mesh.get_meta("nova_palette")
	var at := (mesh.get_meta(FREE_META) as PackedByteArray).find(1)
	for k in range(3, 0, -1):
		if int(pal[k]) == vid[at]:
			return k
	return 0


## Hangs what [method prepare] got ready on its chunk [param mi]. [param rise]: the ground it takes the place of had no
## block, they come up out of it. [param lod_distance]: from a place of the body's frame to its distance for the LOD.
static func hang(mi: MeshInstance3D, work: ChunkWork, data: PlanetData, nside: int, rise: bool, lod_distance := Callable()) -> void:
	var laid: Variant = work.result()
	if laid == null or (laid[1] as Array).is_empty():
		return
	var step := _step_of(data, nside)
	var node = new()
	node.name = "PlateauBlocks"
	node._chunk = mi
	node._refine = step == 0
	node._far_level = FAR[step][0]
	node._slot = laid[3]
	node._native = laid[0]
	node._blocks = laid[1]
	node._box = AABB(node._blocks[0].at, Vector3.ZERO)
	for b in node._blocks:
		node._box = node._box.expand(b.at)
		node._widest = maxf(node._widest, b.reach)
	mi.add_child(node)
	node._lod_distance = lod_distance
	var coarsest := (1 << data.max_quadtree_depth) >> (FAR.size() - 1)
	node._comes_m = HEALPix.pixel_side_length(coarsest >> 1, data.radius) * sqrt(2.0) * PlanetLod.SUBDIVIDE_FACTOR
	node._want_down = node._wanted_down()
	node._down = 1.0 if rise else node._want_down
	node._far = node._shown(laid[2], null)


## The chunk [param mi] goes, for a coarser ground that wears no block: its blocks stay behind on their own and go back
## down into that ground, then they are freed. They come up the same way (hang).
static func let_go(mi: MeshInstance3D) -> void:
	var node: Node3D = mi.get_node_or_null("PlateauBlocks")
	var home := mi.get_parent()
	if node == null or home == null or not mi.is_visible_in_tree():
		return
	node._left = true
	mi.remove_child(node)
	node.transform = mi.transform * node.transform
	node._chunk = null
	home.add_child(node)


## How far down the blocks of a chunk [param dist] m away are, those that wear them coming at [param comes] m.
static func down_at(dist: float, comes: float) -> float:
	return clampf(inverse_lerp(STAND_SHARE * comes, LIE_SHARE * comes, dist), 0.0, 1.0) if comes > 0.0 else 0.0


func _wanted_down() -> float:
	return down_at(_lod_distance.call(_chunk.position), _comes_m) if _lod_distance.is_valid() else 0.0


## The blocks [param found] (PlateauBlocksNative.Layout) that [param clearance] (null: nothing around) leaves standing.
static func _kept(n: RefCounted, found: PackedFloat32Array, clearance: NovaClearance, centre: Vector3, rays: int) -> Array[Dictionary]:
	var blocks: Array[Dictionary] = []
	@warning_ignore("integer_division")
	for i in found.size() / 4:
		var at := Vector3(found[4 * i], found[4 * i + 1], found[4 * i + 2])
		if clearance != null and not _clear(n, i, clearance, centre, at, found[4 * i + 3], rays):
			continue
		blocks.append({"i": i, "at": at, "reach": found[4 * i + 3], "level": -1, "want": -1, "work": null, "node": null})
	return blocks


## Keeps block [param i] of [param n] off the roads, the pads and the villages: its outline cut back ray by ray. False
## when nothing worth standing is left.
static func _clear(n: RefCounted, i: int, clearance: NovaClearance, centre: Vector3, at: Vector3, reach: float, rays: int) -> bool:
	if clearance.share_at((centre + at).normalized()) < 0.999:
		return false
	var shares := PackedFloat32Array()
	var whole := true
	var steps := maxi(ceili(reach / CLEAR_STEP_M), 2)
	for k in CLEAR_RAYS:
		@warning_ignore("integer_division")
		var ray := k * rays / CLEAR_RAYS
		var share := 1.0
		for s in range(1, steps + 1):
			var p: Vector3 = centre + n.RayPoint(i, ray, float(s) / steps)
			if clearance.share_at(p.normalized()) < 0.999:
				share = float(s - 1) / steps
				whole = false
				break
		shares.append(share)
	return whole or n.Limit(i, shares)


## [member _down] as it is drawn: without a jerk at either end.
static func eased(down: float) -> float:
	return down * down * (3.0 - 2.0 * down)


func _process(delta: float) -> void:
	if _left:
		_down = move_toward(_down, 1.0, delta / RISE_S)
		for mi: MeshInstance3D in get_children():
			mi.set_instance_shader_parameter(&"lod_morph", eased(_down))
		if _down >= 1.0:
			queue_free()
		return
	var down := move_toward(_down, _want_down, delta / RISE_S)
	if down != _down:
		_down = down
		for mi: MeshInstance3D in get_children():
			mi.set_instance_shader_parameter(&"lod_morph", eased(down))
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = CHECK_S * randf_range(0.8, 1.2)  # not all the chunks in the same frame
	_want_down = _wanted_down()
	_turn_to_star()
	var cam := get_viewport().get_camera_3d()
	if not _refine or cam == null or not is_visible_in_tree():
		return
	var eye := to_local(cam.global_position)
	if _idle and _far_work == null and not _far_dirty \
			and eye.clamp(_box.position, _box.end).distance_to(eye) - _widest > float(LEVELS[-1][0]) * HOLD:
		return
	_idle = true
	var native := _native
	var slot := _slot
	for b in _blocks:
		if b.work != null and b.work.done():
			var mesh: ArrayMesh = b.work.result()
			b.work = null
			_far_dirty = _far_dirty or b.level < 0
			b.level = b.want
			b.node = _shown(mesh, b.node)
		var want := level_at(maxf(eye.distance_to(b.at) - float(b.reach), 0.0), b.level)
		if b.work != null or want == b.level:
			_idle = _idle and b.work == null and b.node == null
			continue
		_idle = false
		if want < 0:
			b.level = -1
			_far_dirty = true  # its own node goes once the chunk's mesh holds it again
		else:
			b.want = want
			var one := PackedInt32Array([b.i])
			b.work = ChunkWork.new("plateau:block", func() -> ArrayMesh: return _mesh_of(native, one, want, slot))
	if _far_work != null and _far_work.done():
		_far = _shown(_far_work.result(), _far)
		_far_work = null
		for b in _blocks:
			if b.level < 0 and b.node != null and _far_of.has(b.i):
				(b.node as Node).queue_free()
				b.node = null
	if _far_dirty and _far_work == null:
		_far_dirty = false
		var of := PackedInt32Array()
		for b in _blocks:
			if b.level < 0:
				of.append(b.i)
		_far_of = of
		var level := _far_level
		_far_work = ChunkWork.new("plateau:far", func() -> ArrayMesh: return _mesh_of(native, of, level, slot))


## The level wanted at [param dist] m for a block drawn at [param now] (-1: in the chunk's mesh).
static func level_at(dist: float, now: int) -> int:
	for l: Array in LEVELS:
		if dist < float(l[0]) * (HOLD if now >= 0 and now <= int(l[1]) else 1.0):
			return l[1]
	return -1


static func _mesh_of(n: RefCounted, of: PackedInt32Array, level: int, slot: int) -> ArrayMesh:
	if of.is_empty():
		return null
	var a: Array = n.Mesh(of, level, true)
	var count := (a[0] as PackedVector3Array).size()
	if count == 0 or (a[2] as PackedInt32Array).is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = a[0]
	arrays[Mesh.ARRAY_NORMAL] = a[1]
	arrays[Mesh.ARRAY_INDEX] = a[2]
	arrays[Mesh.ARRAY_COLOR] = a[4]
	arrays[Mesh.ARRAY_TEX_UV] = a[5]
	arrays[Mesh.ARRAY_CUSTOM0] = a[3]
	arrays[Mesh.ARRAY_CUSTOM2] = a[6]
	arrays[Mesh.ARRAY_CUSTOM3] = CanalWalls.native_script().new().Weights(count, slot)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT))
	return mesh


func _shown(mesh: ArrayMesh, old: Variant) -> MeshInstance3D:
	if old != null:
		(old as Node).queue_free()
	if mesh == null:
		return null
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _chunk.get_active_material(0)
	mi.layers = _chunk.layers
	_follow(mi)
	mi.set_instance_shader_parameter("nova_palette", _chunk.get_instance_shader_parameter("nova_palette"))
	mi.set_instance_shader_parameter(&"lod_morph", eased(_down))
	add_child(mi)
	return mi


## What the chunk's shader is told per chunk.
func _follow(mi: MeshInstance3D) -> void:
	for p: StringName in PARAMETERS:
		mi.set_instance_shader_parameter(p, _chunk.get_instance_shader_parameter(p))
	mi.set_instance_shader_parameter(STAR, _chunk.get_instance_shader_parameter(STAR))


## The star has moved since the last look: all of them are told.
func _turn_to_star() -> void:
	var star: Variant = _chunk.get_instance_shader_parameter(STAR)
	if star == _star:
		return
	_star = star
	for mi: MeshInstance3D in get_children():
		mi.set_instance_shader_parameter(STAR, star)
