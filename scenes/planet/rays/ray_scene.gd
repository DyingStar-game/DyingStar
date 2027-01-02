extends RefCounted
## What the rays can hit: every triangle round the eye, on the graphics card, sorted so that a ray finds what it meets at once. One
## structure a mesh's surface, one over them all that holds their copies, in the home's frame (RayLight), from [member anchor].
## A new world: [method learn], [method lay], which may run in a worker, then [method show]. The meshes are copied from the card to the
## card: nothing waits for it. The card's own things are touched on the render thread only.

const RayThing := preload("res://scenes/planet/rays/ray_thing.gd")
const Stretches := preload("res://scenes/planet/rays/stretches.gd")
const DIR := "res://scenes/planet/rays/"
enum Part { POINTS, PACKED_POINTS, CORNERS, SHORT_CORNERS, NO_CORNERS, LEAVES }
## Bytes a point, its leaf's picture, and a kind of thing.
const POINT := 12
const LEAF := 8
const KIND := 48
## The sheet's number of a thing that has none.
const PLAIN := 255
## Kinds at most, and the points, corners and copies there is room for: about 90 MB, the structures aside.
const KINDS := 8192
const ROOM := Vector3i(3_000_000, 6_000_000, 40_000)
## The longest part of a mesh the card can copy for the rays (bytes).
const RAW := 32 << 20
## Worlds a mesh is kept for once nothing wears it.
const KEEP := 8
## Triangles sorted a frame: more would be felt.
const SORTED := 400_000


class Shape:
	extends RefCounted
	var bottom := RID()
	var points := Vector2i.ZERO  # from, length, in the long buffers
	var corners := Vector2i.ZERO
	var used := 0  # the last world that holds it


class Kind:
	extends RefCounted
	var at := -1
	var used := 0


## Where the world is counted from, and how far that is from where the one before was.
var anchor := Vector3.ZERO
var moved := Vector3.ZERO
var points := RID()
var corners := RID()
var leaves := RID()
var kinds := RID()
var top := RID()
var triangles := 0
var copies := 0
## Where the world that the next frame throws its rays in is counted from.
var shown_from := Vector3.ZERO
## What nodes draw in the last world laid: [the node, its copy, how the mesh stands in the node, where it was seen] (RayWatch).
var worn: Array = []
## Whether the rays can be thrown: a first world is there.
var known := false

var _points := Stretches.new(ROOM.x)
var _corners := Stretches.new(ROOM.y)
var _kinds := Stretches.new(KINDS)
var _shapes: Dictionary = {}  # RayThing.shape -> Shape
var _sorts: Dictionary = {}  # RayThing.kind -> Kind
var _world := 0
var _laid: Array[RDAccelerationStructureInstance] = []
var _laid_from := Vector3.ZERO
var _full := false  # said once
# The render thread's.
var _raw := RID()
var _made: Dictionary = {}  # the passes that copy
var _white := ImageTexture.create_from_image(_white_image())
var _fresh: Array[Shape] = []  # not sorted yet
var _shown: Array[RDAccelerationStructureInstance] = []
var _turned := false  # some of them moved
var _next: Array = []  # the world to show once they are: its copies, its anchor, the structures it leaves
var _gone: Array[RID] = []


func _init() -> void:
	RenderingServer.call_on_render_thread(_make)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		var all: Array[RID] = [top]
		for shape: Shape in _shapes.values():
			all.append(shape.bottom)
		all.append_array(_gone)
		all.append_array([kinds, leaves, corners, points, _raw])
		all.append_array(_made.values())
		RenderingServer.call_on_render_thread(_free_all.bind(all))


## Has the card copy the meshes of [param things] it has not got, and tells it what they look like.
func learn(things: Array[RayThing]) -> void:
	for thing in things:
		if not _shapes.has(thing.shape()):
			_learn_shape(thing)
		if _shapes.has(thing.shape()) and not _sorts.has(thing.kind()):
			_learn_kind(thing)


## Lists every copy, counted from [param from]; the rays meet them once all is sorted after the next [method show].
func lay(things: Array[RayThing], from: Vector3) -> void:
	_world += 1
	_laid = []
	_laid_from = from
	worn = []
	for thing in things:
		var shape: Shape = _shapes.get(thing.shape())
		var kind: Kind = _sorts.get(thing.kind())
		if shape == null or kind == null:
			continue
		shape.used = _world
		kind.used = _world
		var flags := RenderingDevice.ACCELERATION_STRUCTURE_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT
		if thing.hollow:  # a ray meets its outside alone, which Vulkan takes for the back
			flags = RenderingDevice.ACCELERATION_STRUCTURE_INSTANCE_TRIANGLE_FLIP_FACING_BIT
		flags |= (RenderingDevice.ACCELERATION_STRUCTURE_INSTANCE_FORCE_NO_OPAQUE_BIT if thing.sheet >= 0
				else RenderingDevice.ACCELERATION_STRUCTURE_INSTANCE_FORCE_OPAQUE_BIT)
		for i in thing.places.size():
			var place := thing.places[i]
			if _laid.size() == ROOM.z:
				return
			var one := RDAccelerationStructureInstance.new()
			one.blas = shape.bottom
			one.id = kind.at
			one.transform = Transform3D(place.basis, place.origin - from)
			one.flags = flags
			one.mask = thing.met_by
			one.hit_sbt_range = 1  # unused by a ray query, but 0 is refused
			_laid.append(one)
			if thing.worn_by.has(i):
				worn.append([thing.worn_by[i][0], one, thing.worn_by[i][1], place])


## Whether meshes learnt are still to be sorted: shown now, the next world would have to wait for them.
func behind() -> bool:
	return not _fresh.is_empty()


func show() -> void:
	copies = _laid.size()
	shown_from = _laid_from
	var gone: Array[RID] = []
	for key: Array in _shapes.keys():
		var shape: Shape = _shapes[key]
		if _world - shape.used > KEEP:
			gone.append(shape.bottom)
			_shapes.erase(key)
			_points.give(shape.points.x, shape.points.y)
			_corners.give(shape.corners.x, shape.corners.y)
			@warning_ignore("integer_division")
			triangles -= shape.corners.y / 3
	for key: Array in _sorts.keys():
		var kind: Kind = _sorts[key]
		if _world - kind.used > KEEP:
			_sorts.erase(key)
			_kinds.give(kind.at, 1)
	RenderingServer.call_on_render_thread(_show.bind(_laid, _laid_from, gone))


## Moves copies of the last world shown: [a copy, where it now stands in the home's frame]….
func carry(moves: Array) -> void:
	RenderingServer.call_on_render_thread(_carry.bind(moves, shown_from))


func _carry(moves: Array, from: Vector3) -> void:
	for move: Array in moves:
		var place: Transform3D = move[1]
		(move[0] as RDAccelerationStructureInstance).transform = Transform3D(place.basis, place.origin - from)
	_turned = true


## Sorts what is new: the meshes, a few a frame, then the world they are in. Render thread, before the rays of a frame.
func sort(rd: RenderingDevice) -> void:
	var left := SORTED
	while not _fresh.is_empty() and left > 0:
		var shape: Shape = _fresh.pop_back()
		rd.blas_build(shape.bottom)
		@warning_ignore("integer_division")
		left -= shape.corners.y / 3
	if not _fresh.is_empty() or _next.is_empty():
		if _turned and not _shown.is_empty():
			rd.tlas_build(top, _shown)
			_turned = false
		return
	moved += _next[1] - anchor
	anchor = _next[1]
	_shown = _next[0]
	rd.tlas_build(top, _shown)
	_turned = false
	_next = []
	_free_all(_gone)
	_gone.clear()
	known = true


func _learn_shape(thing: RayThing) -> void:
	var mesh := thing.mesh
	var format := mesh.surface_get_format(thing.surface)
	var box := mesh.get_aabb()
	if format & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES and (mesh.get_surface_count() > 1 or mesh.custom_aabb != AABB()):
		box = RenderingServer.mesh_get_surface(mesh.get_rid(), thing.surface).aabb  # waits for the card
	var shape := Shape.new()
	shape.points.y = mesh.surface_get_array_len(thing.surface)
	var indexed := mesh.surface_get_array_index_len(thing.surface)
	shape.corners.y = indexed if indexed > 0 else shape.points.y
	if maxi(shape.points.y * POINT, shape.corners.y * 4) > RAW:
		return
	shape.points.x = _points.take(shape.points.y)
	shape.corners.x = _corners.take(shape.corners.y)
	if mini(shape.points.x, shape.corners.x) < 0:
		if shape.points.x >= 0:
			_points.give(shape.points.x, shape.points.y)
		if shape.corners.x >= 0:
			_corners.give(shape.corners.x, shape.corners.y)
		_say_full()
		return
	_shapes[thing.shape()] = shape
	@warning_ignore("integer_division")
	triangles += shape.corners.y / 3
	RenderingServer.call_on_render_thread(_copy.bind(shape, mesh, thing.surface, format, box, indexed > 0, thing.sheet >= 0))


func _learn_kind(thing: RayThing) -> void:
	var kind := Kind.new()
	kind.at = _kinds.take(1)
	if kind.at < 0:
		_say_full()
		return
	_sorts[thing.kind()] = kind
	var shape: Shape = _shapes[thing.shape()]
	RenderingServer.call_on_render_thread(_tell.bind(kind.at, shape.corners.x, thing.sheet, thing.look))


func _say_full() -> void:
	if not _full:
		push_warning("[Rays] no room left for every mesh round the eye")
	_full = true


func _make() -> void:
	var rd := RenderingServer.get_rendering_device()
	var build := RenderingDevice.BUFFER_CREATION_AS_STORAGE_BIT | RenderingDevice.BUFFER_CREATION_DEVICE_ADDRESS_BIT \
			| RenderingDevice.BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT
	points = rd.vertex_buffer_create(ROOM.x * POINT, [], build)
	corners = rd.index_buffer_create(ROOM.y, RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, [], false, build)
	leaves = rd.storage_buffer_create(ROOM.x * LEAF)
	kinds = rd.storage_buffer_create(KINDS * KIND)
	top = rd.tlas_create(ROOM.z, RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT)
	_raw = rd.storage_buffer_create(RAW)
	for one: String in ["ray_unpack", "ray_look"]:
		var shader := rd.shader_create_from_spirv((load(DIR + one + ".glsl") as RDShaderFile).get_spirv(), one)
		_made["pipe:" + one] = rd.compute_pipeline_create(shader)
		_made["shader:" + one] = shader
	_made["linear"] = rd.sampler_create(_smooth_sampler())


static func _smooth_sampler() -> RDSamplerState:
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	return state


static func _white_image() -> Image:
	var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	return image


static func _free_all(all: Array[RID]) -> void:
	var rd := RenderingServer.get_rendering_device()
	for rid in all:
		if rid.is_valid():
			rd.free_rid(rid)


## Has the card copy surface [param surface] of [param mesh], of that [param format], whose packed points are told within [param box].
func _copy(shape: Shape, mesh: ArrayMesh, surface: int, format: int, box: AABB, indexed: bool, leafy: bool) -> void:
	var rd := RenderingServer.get_rendering_device()
	var rid := mesh.get_rid()
	var count := shape.points.y
	var packed := format & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES != 0
	_unpack(rd, RenderingServer.mesh_surface_get_vertex_buffer_rd_rid(rid, surface), count * (8 if packed else POINT),
			Part.PACKED_POINTS if packed else Part.POINTS, [count, shape.points.x, 0, 0, 0, 0], box)
	var short := count <= 65536
	var from := RenderingServer.mesh_surface_get_index_buffer_rd_rid(rid, surface) if indexed else RID()
	var part := Part.NO_CORNERS if not indexed else Part.SHORT_CORNERS if short else Part.CORNERS
	_unpack(rd, from, shape.corners.y * (2 if short else 4), part, [shape.corners.y, shape.corners.x, shape.points.x, 0, 0, 0])
	if leafy:
		var stride := RenderingServer.mesh_surface_get_format_attribute_stride(format, count)
		var pairs := [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2].map(func(what: int) -> int:
			@warning_ignore("integer_division")
			return RenderingServer.mesh_surface_get_format_offset(format, count, what) / 4)
		@warning_ignore("integer_division")
		_unpack(rd, RenderingServer.mesh_surface_get_attribute_buffer_rd_rid(rid, surface), count * stride, Part.LEAVES,
				[count, shape.points.x, 0, stride / 4, pairs[0], pairs[1]])
	var g := RDAccelerationStructureGeometry.new()
	g.vertex_buffer = points
	g.vertex_stride = POINT
	g.vertex_count = shape.points.x + count
	g.vertex_format = RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
	g.index_buffer = corners
	g.index_offset = shape.corners.x * 4
	g.index_count = shape.corners.y
	shape.bottom = rd.blas_create([g], RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT)
	_fresh.append(shape)


## [param numbers]: count, into, first, stride, pair, pair2 (ray_unpack.glsl).
func _unpack(rd: RenderingDevice, from: RID, size: int, part: Part, numbers: Array, box := AABB()) -> void:
	if from.is_valid():
		rd.buffer_copy(from, _raw, 0, 0, size)
	var at := box.position
	var job := PackedFloat32Array([at.x, at.y, at.z, 0.0, box.size.x, box.size.y, box.size.z, 0.0]).to_byte_array()
	job.append_array(PackedInt32Array([part] + numbers + [0]).to_byte_array())
	@warning_ignore("integer_division")
	_run(rd, "ray_unpack", [_raw, points, corners, leaves], [], job, (int(numbers[0]) + 63) / 64)


func _tell(at: int, first: int, sheet: int, look: RayThing.RayLook) -> void:
	var c := look.colour
	var g := look.glow
	var job := PackedFloat32Array([c.r, c.g, c.b, 0.0, g.r, g.g, g.b, 0.0]).to_byte_array()
	job.append_array(PackedInt32Array([first, sheet if sheet >= 0 else PLAIN, 0, 0, at, 0, 0, 0]).to_byte_array())
	_run(RenderingServer.get_rendering_device(), "ray_look", [kinds], [look.picture, look.glow_picture], job, 1)


func _run(rd: RenderingDevice, one: String, buffers: Array, pictures: Array, job: PackedByteArray, groups: int) -> void:
	var uniforms: Array[RDUniform] = []
	for rid: RID in buffers:
		var uniform := RDUniform.new()
		uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		uniform.binding = uniforms.size()
		uniform.add_id(rid)
		uniforms.append(uniform)
	for picture: Texture2D in pictures:
		var uniform := RDUniform.new()
		uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		uniform.binding = uniforms.size()
		var rid := RenderingServer.texture_get_rd_texture(picture.get_rid(), true) if picture != null else RID()
		uniform.add_id(_made.linear)
		uniform.add_id(rid if rid.is_valid() else RenderingServer.texture_get_rd_texture(_white.get_rid()))
		uniforms.append(uniform)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _made["pipe:" + one])
	rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_made["shader:" + one], 0, uniforms), 0)
	rd.compute_list_set_push_constant(list, job, job.size())
	rd.compute_list_dispatch(list, groups, 1, 1)
	rd.compute_list_end()


func _show(laid: Array[RDAccelerationStructureInstance], from: Vector3, gone: Array[RID]) -> void:
	_next = [laid, from]
	_fresh = _fresh.filter(func(shape: Shape) -> bool: return not shape.bottom in gone)
	_gone.append_array(gone)
