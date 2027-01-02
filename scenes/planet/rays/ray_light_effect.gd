extends CompositorEffect
## The rays of a frame, before the game paints it: thrown from what the eye sees (ray_trace), added to what the frames before found
## (ray_remember), shared between neighbours (ray_smooth). [member output] holds the light of each pixel, which the materials read
## (ray_light.gdshaderinc).

const RayScene := preload("res://scenes/planet/rays/ray_scene.gd")
const RaySurvey := preload("res://scenes/planet/rays/ray_survey.gd")
const RayLamps := preload("res://scenes/planet/rays/ray_lamps.gd")
const DIR := "res://scenes/planet/rays/"
const PASSES: Array[String] = ["ray_trace", "ray_remember", "ray_smooth"]
## How far the neighbours are that share their light (pixels), one round after the other: an even number of them.
const REACHES: Array[int] = [1, 2, 4, 8]
## Floats of the frame's numbers (ray_frame.glslinc).
const NO_GROUND := -2.0
const FRAME := 16 * 5 + 4 * 10

## One ray for a block of so many pixels a side (2 or 4), and how many times its light bounces at most.
var how := Vector2i(2, 4)
## The frame the rays are thrown in, and how what carries the eye stands in it (a vehicle).
var home := Transform3D.IDENTITY
var carrier := Transform3D.IDENTITY
## Towards the sun and away from the ground (the world's axes), the sun's light, the one that lives under the canopy, and how much of a
## forest this is (0..1).
var sun_way := Vector3.UP
var sun_light := Color.BLACK
var up := Vector3.UP
var forest := Vector3.ZERO
var forest_share := 0.0
## The light the environment gives beside the sky's (linear), and what it takes of the sky's.
var haze := Color.BLACK
var sky_share := 1.0
## What the ground far below sends back (linear), and the sine of how high its horizon is: seen from above, under 0.
var ground := Color.BLACK
var horizon := NO_GROUND
## No place is left darker than this (linear).
var least := Color.BLACK
## The lamps, counted from the scene's anchor (RayLamps.read).
var lamps := PackedFloat32Array()
## The plants' pictures (RaySurvey.sheets), and the sky's, all round (linear).
var sheets: Array[TextureLayered] = []
var sky: Texture2D = null
var output := Texture2DRD.new()

var _no_plant := Texture2DArray.new()

var _scene: RayScene
# The render thread's.
var _r: Dictionary = {}  # what it made there, by name
var _size := Vector2i.ZERO
var _frame := 0
var _old_clip := Projection()
var _old_carrier := Transform3D.IDENTITY
var _old_anchor := Vector3.ZERO


func _init(scene: RayScene) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	needs_normal_roughness = true
	access_resolved_depth = true  # with MSAA on
	_scene = scene
	_no_plant.create_from_images([Image.create(4, 4, false, Image.FORMAT_RGBA8)])


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		output.texture_rd_rid = RID()
		RenderingServer.call_on_render_thread(_free_all.bind(_r.values()))


func _render_callback(_type: int, data: RenderData) -> void:
	var rd := RenderingServer.get_rendering_device()
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var eye := data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or eye == null or buffers.get_internal_size().x == 0 or sky == null or not _ready(rd):
		return
	if buffers.get_internal_size() != _size:
		_make_pictures(rd, buffers.get_internal_size())
	_scene.sort(rd)
	if not _scene.known:
		return
	_send_frame(rd, eye)
	var depth := buffers.get_depth_layer(0)
	var normal := buffers.get_texture("forward_clustered", "normal_roughness")
	var now := "_a" if _frame % 2 == 0 else "_b"
	var old := "_b" if _frame % 2 == 0 else "_a"
	rd.capture_timestamp("rays:start")
	_run(rd, "ray_trace", [_block(0), _tree(1), _store(2, _scene.points), _store(3, _scene.corners), _store(4, _scene.kinds),
			_plants(5), _read(6, RenderingServer.texture_get_rd_texture(sky.get_rid()), _r.linear), _read(7, depth), _read(8, normal),
			_write(9, _r.fresh), _read(10, _r["light" + old]), _read(11, _r["place" + old]),
			_store(12, _scene.leaves), _store(13, _r.lamps)], how.x)
	rd.capture_timestamp("rays:traced")
	_run(rd, "ray_remember", [_block(0), _read(1, depth), _read(2, normal), _read(3, _r.fresh), _read(4, _r["light" + old]),
			_read(5, _r["place" + old]), _write(6, _r["light" + now]), _write(7, _r["place" + now])])
	rd.capture_timestamp("rays:remembered")
	var from: RID = _r["light" + now]
	for i in REACHES.size():
		var into: RID = _r.fresh if i % 2 == 0 else _r.out
		_run(rd, "ray_smooth", [_block(0), _read(1, _r["place" + now]), _read(2, normal), _read(3, from), _write(4, into)], 1,
				PackedInt32Array([REACHES[i], int(i == REACHES.size() - 1), 0, 0]).to_byte_array())
		from = into
	rd.capture_timestamp("rays:smoothed")
	_frame += 1


## Makes the passes the first time; false when they cannot be.
func _ready(rd: RenderingDevice) -> bool:
	if _r.is_empty():
		for one in PASSES:
			var shader := rd.shader_create_from_spirv((load(DIR + one + ".glsl") as RDShaderFile).get_spirv(), one)
			if not shader.is_valid():
				_r["broken"] = RID()
				return false
			_r["pipe:" + one] = rd.compute_pipeline_create(shader)
			_r["shader:" + one] = shader
		var wide := RDSamplerState.new()
		wide.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		wide.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		wide.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		wide.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
		wide.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
		_r["linear"] = rd.sampler_create(wide)
		_r["nearest"] = rd.sampler_create(RDSamplerState.new())
		_r["frame"] = rd.uniform_buffer_create(FRAME * 4)
		_r["lamps"] = rd.storage_buffer_create(RayLamps.MOST * RayLamps.FLOATS * 4)
	return not _r.has("broken")


func _make_pictures(rd: RenderingDevice, size: Vector2i) -> void:
	_size = size
	if _r.has("out"):
		_r["worn"] = _r.out
		_r.erase("out")
	for called: String in ["fresh", "out", "light_a", "light_b", "place_a", "place_b"]:
		if _r.has(called):
			rd.free_rid(_r[called])
		var format := RDTextureFormat.new()
		format.width = size.x
		format.height = size.y
		format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT if called.begins_with("place") \
				else RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
				| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		_r[called] = rd.texture_create(format, RDTextureView.new())
		rd.texture_clear(_r[called], Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	_hand_out.call_deferred(_r.out)


## The picture the materials read is changed between two frames: within one, those that hold the old one would draw nothing.
func _hand_out(picture: RID) -> void:
	output.texture_rd_rid = picture
	RenderingServer.call_on_render_thread(_free_worn)


func _free_worn() -> void:
	if _r.has("worn"):
		RenderingServer.get_rendering_device().free_rid(_r.worn)
		_r.erase("worn")


static func _free_all(all: Array) -> void:
	var rd := RenderingServer.get_rendering_device()
	for rid: RID in all:
		if rid.is_valid():
			rd.free_rid(rid)


func _send_frame(rd: RenderingDevice, eye: RenderSceneDataRD) -> void:
	var place := home.affine_inverse() * eye.get_cam_transform()
	place.origin -= _scene.anchor
	var lens := eye.get_cam_projection()
	var numbers := PackedFloat32Array()
	var carried := Transform3D(Basis.IDENTITY, -_old_anchor) * _old_carrier * carrier.affine_inverse()
	carried *= Transform3D(Basis.IDENTITY, _scene.anchor)
	var facing := Transform3D(home.basis, Vector3.ZERO)
	for m: Projection in [lens.inverse(), Projection(place), _old_clip, Projection(facing), Projection(carried)]:
		for column: Vector4 in [m.x, m.y, m.z, m.w]:
			numbers.append_array([column.x, column.y, column.z, column.w])
	var turn := home.basis.inverse()
	var way := (turn * sun_way).normalized()
	var high := (turn * up).normalized()
	numbers.append_array([way.x, way.y, way.z, 0.0, sun_light.r, sun_light.g, sun_light.b, 0.0, forest.x, forest.y, forest.z, forest_share,
			haze.r, haze.g, haze.b, sky_share, least.r, least.g, least.b, 0.0,
			high.x, high.y, high.z, 0.0, ground.r, ground.g, ground.b, horizon, _scene.moved.x, _scene.moved.y, _scene.moved.z,
			float(carrier != Transform3D.IDENTITY or _old_carrier != Transform3D.IDENTITY)])
	var bytes := numbers.to_byte_array()
	@warning_ignore("integer_division")
	bytes.append_array(PackedInt32Array([_size.x, _size.y, _frame, lamps.size() / RayLamps.FLOATS, how.x, how.y, 0, 0]).to_byte_array())
	if not lamps.is_empty():
		rd.buffer_update(_r.lamps, 0, lamps.size() * 4, lamps.to_byte_array())
	rd.buffer_update(_r.frame, 0, bytes.size(), bytes)
	_scene.moved = Vector3.ZERO
	_old_carrier = carrier
	_old_anchor = _scene.anchor
	_old_clip = lens * Projection(place.affine_inverse())


## Runs pass [param one] over the picture, [param side] pixels at a time.
func _run(rd: RenderingDevice, one: String, uniforms: Array[RDUniform], side := 1, push := PackedByteArray()) -> void:
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _r["pipe:" + one])
	rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_r["shader:" + one], 0, uniforms), 0)
	if not push.is_empty():
		rd.compute_list_set_push_constant(list, push, push.size())
	rd.compute_list_dispatch(list, ceili(_size.x / 8.0 / side), ceili(_size.y / 8.0 / side), 1)
	rd.compute_list_end()


static func _uniform(binding: int, type: RenderingDevice.UniformType, ids: Array[RID]) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	for id in ids:
		uniform.add_id(id)
	return uniform


func _block(binding: int) -> RDUniform:
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, [_r.frame])


func _tree(binding: int) -> RDUniform:
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE, [_scene.top])


func _store(binding: int, rid: RID) -> RDUniform:
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [rid])


func _read(binding: int, rid: RID, sampler: RID = _r.nearest) -> RDUniform:
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [sampler, rid])


func _write(binding: int, rid: RID) -> RDUniform:
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_IMAGE, [rid])


## The plants' pictures, as amounts of light: RaySurvey.SHEETS of them, an empty one where there are fewer.
func _plants(binding: int) -> RDUniform:
	var ids: Array[RID] = []
	for i in RaySurvey.SHEETS:
		var sheet := sheets[i] if i < sheets.size() else _no_plant
		ids.append_array([_r.linear, RenderingServer.texture_get_rd_texture(sheet.get_rid(), true)])
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, ids)
