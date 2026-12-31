class_name CloudGpu
extends RefCounted
## The clouds' passes on the graphics card (CloudSky hands them their numbers and says which to run): textures, shaders and
## their order. Everything but the textures handed out and [member probe] is touched on the render thread only.

const DIR := "res://scenes/planet/clouds/"
const PASSES := ["cloud_noise", "cloud_table", "cloud_map", "cloud_march", "cloud_resolve", "cloud_shade", "cloud_dome", "cloud_probe",
	"cloud_cover", "cloud_rays"]
## The rule's maps round the eye: three are read while a fourth is made.
const MAP_SIZE := 1536
const MAPS := 4
const WORLD_SIZE := Vector2i(4096, 2048)
const WORLD_GRAIN_M := 9000.0
const SHADE_SIZE := 512
const SHADE_STEPS := 40
const DOME_SIZE := Vector2i(128, 64)
const DOME_PARTS := 4
const FRAME_VEC4 := 162
## The sun's shafts: directions across and down, slices away from the eye; steps to a slice, where the last one ends (m).
const RAYS_SIZE := Vector3i(192, 108, 48)
const RAYS_STEPS := 2
const RAYS_FAR_M := 45000.0
const HALF := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const FLAT := RenderingDevice.TEXTURE_TYPE_2D
const PILE := RenderingDevice.TEXTURE_TYPE_2D_ARRAY
const CUBE := RenderingDevice.TEXTURE_TYPE_3D
const IMAGE := RenderingDevice.UNIFORM_TYPE_IMAGE

## What is drawn from: the clouds' light and distance, the sky all round, the shadow on the ground.
var light_tex := Texture2DRD.new()
var far_tex := Texture2DRD.new()
var dome_tex := Texture2DRD.new()
var shade_tex := Texture2DArrayRD.new()
var rays_tex := Texture3DRD.new()
## The card's last reading of the light where the eye is (cloud_shape.glslinc, Probe), 12 numbers; empty before the first.
var probe := PackedFloat32Array()
## Measures: what each pass takes (ms), while [member timed].
var timed := false
var times := {}

var _r := {}
var _reading := false
var _drawn := 0    # the frame's number
var _looked := -9  # the last one whose depth was read (look)
## The textures handed out hold something.
var ready := false


func draw(data: PackedByteArray, jobs: Array, kept: Vector2i, count: int, maps: Array) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or _r.has("broken"):
		return
	var first := not _r.has("frame")
	if first and not _make(rd, maps):
		return
	if _r.get("size", Vector2i.ZERO) != kept:
		_make_pictures(rd, kept)
	_drawn = count
	if count - _looked > 2:  # nobody says any more what stands before them: another camera
		rd.texture_clear(_r["cover"], Color(6.0e4, 0.0, 0.0), 0, 1, 0, 1)
	if timed:
		_read_times(rd)
		rd.capture_timestamp("cloud:start")
	rd.buffer_update(_r["frame"], 0, data.size(), data)
	ready = true
	if first:
		_run(rd, "cloud_table", Vector2i(32, 8))
	for job: Array in jobs:
		if job[0] == "map":
			_map(rd, Vector2i.ONE * MAP_SIZE, job[1], job[2], job[3], job[4], job[5])
		elif job[0] == "world":
			_map(rd, WORLD_SIZE, -1, job[1], job[2], Basis(), 0.0)
	for job: Array in jobs:
		if job[0] == "shade":
			_run(rd, "cloud_shade", Vector2i.ONE * (SHADE_SIZE / 8), PackedInt32Array([job[1], SHADE_SIZE, SHADE_STEPS, 0]))
	_run(rd, "cloud_probe", Vector2i.ONE)
	_run(rd, "cloud_dome", Vector2i(DOME_SIZE.x / 8, ceili(DOME_SIZE.y / 8.0 / DOME_PARTS)),
			PackedInt32Array([DOME_SIZE.x, DOME_SIZE.y, count % DOME_PARTS, DOME_PARTS]))
	var groups := _groups(kept)
	_run(rd, "cloud_march", Vector2i((Vector2(groups) / 8.0).ceil()), PackedInt32Array([1, 0, 0, 0]))
	_run(rd, "cloud_march", groups, PackedInt32Array([0, 0, 0, 0]))
	_run(rd, "cloud_resolve", Vector2i(ceili(kept.x / 8.0), ceili(kept.y / 8.0)))
	if jobs.has(["rays"]):
		_run(rd, "cloud_rays", Vector2i(ceili(RAYS_SIZE.x / 8.0), ceili(RAYS_SIZE.y / 8.0)),
				PackedInt32Array([RAYS_STEPS, PackedFloat32Array([RAYS_FAR_M]).to_byte_array().decode_s32(0), 0, 0]))
	var size := Vector3(kept.x, kept.y, 1)
	rd.texture_copy(_r["new_light"], _r["kept_light"], Vector3.ZERO, Vector3.ZERO, size, 0, 0, 0, 0)
	rd.texture_copy(_r["new_far"], _r["kept_far"], Vector3.ZERO, Vector3.ZERO, size, 0, 0, 0, 0)
	if not _reading and count % 3 == 0:
		_reading = rd.buffer_get_data_async(_r["probe"], _on_probe) == OK


## The walk's groups of 8 x 8 pixels in a picture kept of [param kept]: it does a quarter of it each frame.
static func _groups(kept: Vector2i) -> Vector2i:
	return Vector2i((Vector2(kept) / 16.0).ceil())


## How far the eye sees in each of the walk's groups, from the depth of the frame just drawn (CloudCover); [param view]: tangents of
## half of it, how near and how far it is drawn (m).
func look(depth: RID, view: Vector4) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or not _r.has("cover") or not depth.is_valid():
		return
	var kept: Vector2i = _r["size"]
	var groups := _groups(kept)
	var uset := UniformSetCacheRD.get_cache(_r["shader:cloud_cover"], 0,
			[_sampled(0, _r["clamp"], depth), _bound(1, IMAGE, _r["cover"])])
	var push := PackedFloat32Array([16.0 / kept.x, 16.0 / kept.y, view.x, view.y, view.z, view.w]).to_byte_array()
	push.append_array(PackedInt32Array([groups.x, groups.y]).to_byte_array())
	if timed:
		rd.capture_timestamp("cloud:start")
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _r["pipe:cloud_cover"])
	rd.compute_list_bind_uniform_set(cl, uset, 0)
	rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, ceili(groups.x / 8.0), ceili(groups.y / 8.0), 1)
	rd.compute_list_end()
	if timed:
		rd.capture_timestamp("cloud:cloud_cover")
	_looked = _drawn


## Rows [param from] and on of a map of the rule: [param slot] its place in the pile (-1: the whole planet's), [param axes] east,
## north and up where it is centred, [param half] half its width (m).
func _map(rd: RenderingDevice, size: Vector2i, slot: int, from: int, rows: int, axes: Basis, half: float) -> void:
	var grain := half * 2.0 / size.x if slot >= 0 else WORLD_GRAIN_M
	var push := PackedInt32Array([size.x, size.y, from, 0]).to_byte_array()
	push.append_array(PackedFloat32Array([axes.x.x, axes.x.y, axes.x.z, half, axes.y.x, axes.y.y, axes.y.z, grain,
		axes.z.x, axes.z.y, axes.z.z, float(slot)]).to_byte_array())
	_run(rd, "cloud_map", Vector2i(size.x / 8, rows / 8), push.to_int32_array())


func _on_probe(raw: PackedByteArray) -> void:
	_reading = false
	probe = raw.to_float32_array()


func _run(rd: RenderingDevice, one: String, groups: Vector2i, push := PackedInt32Array()) -> void:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _r["pipe:" + one])
	rd.compute_list_bind_uniform_set(cl, _r["set0:" + one], 0)
	if _r.has("set1:" + one):
		rd.compute_list_bind_uniform_set(cl, _r["set1:" + one], 1)
	if not push.is_empty():
		rd.compute_list_set_push_constant(cl, push.to_byte_array(), push.size() * 4)
	rd.compute_list_dispatch(cl, groups.x, groups.y, 1)
	rd.compute_list_end()
	if timed:
		rd.capture_timestamp("cloud:" + one)


func _read_times(rd: RenderingDevice) -> void:
	var before := 0
	var sum := {}
	for i in rd.get_captured_timestamps_count():
		var name := rd.get_captured_timestamp_name(i)
		var at := rd.get_captured_timestamp_gpu_time(i)
		if name.begins_with("cloud:") and name != "cloud:start":
			var key := name.trim_prefix("cloud:")
			sum[key] = float(sum.get(key, 0.0)) + (at - before) / 1.0e6
		before = at
	for k: String in sum:
		times[k] = lerpf(float(times.get(k, sum[k])), float(sum[k]), 0.05)


func _texture(rd: RenderingDevice, size: Vector3i, format: int, type: int, layers := 1, mips := 1, data: Array = []) -> RID:
	var f := RDTextureFormat.new()
	f.width = size.x
	f.height = size.y
	f.depth = size.z
	f.array_layers = layers
	f.mipmaps = mips
	f.format = format
	f.texture_type = type
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT \
			| (RenderingDevice.TEXTURE_USAGE_STORAGE_BIT if data.is_empty() else RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT)
	var made := rd.texture_create(f, RDTextureView.new(), data)
	if data.is_empty() and type != CUBE:
		rd.texture_clear(made, Color(0, 0, 0, 0), 0, mips, 0, layers)
	return made


func _sampler(rd: RenderingDevice, round_u: bool, round_v: bool, round_w: bool, mips := false) -> RID:
	var s := RDSamplerState.new()
	var linear := RenderingDevice.SAMPLER_FILTER_LINEAR
	s.min_filter = linear
	s.mag_filter = linear
	s.mip_filter = linear if mips else RenderingDevice.SAMPLER_FILTER_NEAREST
	s.max_lod = 16.0 if mips else 0.0
	var modes := {true: RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT, false: RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE}
	s.repeat_u = modes[round_u]
	s.repeat_v = modes[round_v]
	s.repeat_w = modes[round_w]
	return rd.sampler_create(s)


static func _sampled(binding: int, sampler: RID, texture: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(sampler)
	u.add_id(texture)
	return u


static func _bound(binding: int, type: int, what: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type as RenderingDevice.UniformType
	u.binding = binding
	u.add_id(what)
	return u


func _make(rd: RenderingDevice, maps: Array) -> bool:
	for one: String in PASSES:
		var file := load(DIR + one + ".glsl") as RDShaderFile
		var spirv := file.get_spirv() if file != null else null
		if spirv == null or spirv.compile_error_compute != "":
			push_error("[CloudGpu] SHADER ERROR %s: %s" % [one, spirv.compile_error_compute if spirv != null else "not imported"])
			_r["broken"] = true
			return false
		_r["shader:" + one] = rd.shader_create_from_spirv(spirv)
		_r["pipe:" + one] = rd.compute_pipeline_create(_r["shader:" + one])
	var bytes := RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	_r["clamp"] = _sampler(rd, false, false, false)
	_r["round"] = _sampler(rd, true, false, true)
	_r["tile"] = _sampler(rd, true, true, true, true)
	_r["frame"] = rd.uniform_buffer_create(FRAME_VEC4 * 16)
	_r["probe"] = rd.storage_buffer_create(48)
	rd.buffer_clear(_r["probe"], 0, 48)
	_r["season"] = _texture(rd, Vector3i(360, 180, 12), bytes, CUBE, 1, 1, [maps[0]])
	_r["patches"] = _texture(rd, Vector3i(64, 64, 64), bytes, CUBE, 1, 1, [maps[1]])
	_r["puffs"] = _texture(rd, Vector3i(128, 128, 128), bytes, CUBE, 1, 8)
	_r["wisps"] = _texture(rd, Vector3i(32, 32, 32), bytes, CUBE, 1, 6)
	_r["maps"] = _texture(rd, Vector3i(MAP_SIZE, MAP_SIZE, 1), HALF, PILE, MAPS)
	_r["world"] = _texture(rd, Vector3i(WORLD_SIZE.x, WORLD_SIZE.y, 1), HALF, FLAT)
	_r["shades"] = _texture(rd, Vector3i(SHADE_SIZE, SHADE_SIZE, 1), RenderingDevice.DATA_FORMAT_R16_SFLOAT, PILE, 3)
	_r["rays"] = _texture(rd, RAYS_SIZE, HALF, CUBE)
	_r["table"] = _texture(rd, Vector3i(256, 64, 1), HALF, FLAT)
	_r["dome"] = _texture(rd, Vector3i(DOME_SIZE.x, DOME_SIZE.y, 1), HALF, FLAT)
	_make_sets(rd)
	_make_noise(rd, "puffs", 128, 0, 8)
	_make_noise(rd, "wisps", 32, 1, 6)
	dome_tex.texture_rd_rid = _r["dome"]
	shade_tex.texture_rd_rid = _r["shades"]
	rays_tex.texture_rd_rid = _r["rays"]
	return true


## What each pass reads (set 0) and writes (set 1).
func _make_sets(rd: RenderingDevice) -> void:
	var frame := _bound(0, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, _r["frame"])
	var shape := [frame, _sampled(3, _r["clamp"], _r["table"]), _sampled(4, _r["tile"], _r["puffs"]),
		_sampled(5, _r["tile"], _r["wisps"]), _sampled(6, _r["clamp"], _r["maps"]), _sampled(7, _r["round"], _r["world"])]
	var seen := shape + [_sampled(8, _r["clamp"], _r["shades"]),
		_bound(9, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, _r["probe"])]
	var rule := [frame, _sampled(1, _r["tile"], _r["patches"]), _sampled(2, _r["round"], _r["season"])]
	var sets := {"cloud_table": [[frame], [_bound(0, IMAGE, _r["table"])]],
		"cloud_map": [rule, [_bound(0, IMAGE, _r["maps"]), _bound(1, IMAGE, _r["world"])]],
		"cloud_shade": [shape, [_bound(0, IMAGE, _r["shades"])]],
		"cloud_dome": [seen, [_bound(0, IMAGE, _r["dome"])]],
		"cloud_rays": [seen, [_bound(0, IMAGE, _r["rays"])]],
		"cloud_probe": [seen], "cloud_march": [seen], "cloud_resolve": [[frame]]}
	for one: String in sets:
		for i in sets[one].size():
			_r["set%d:%s" % [i, one]] = _uset(rd, sets[one][i], one, i)


func _uset(rd: RenderingDevice, list: Array, one: String, at: int) -> RID:
	var uniforms: Array[RDUniform] = []
	uniforms.assign(list)
	return rd.uniform_set_create(uniforms, _r["shader:" + one], at)


func _make_noise(rd: RenderingDevice, into: String, size: int, kind: int, mips: int) -> void:
	for i in mips:
		_r["view:%s:%d" % [into, i]] = rd.texture_create_shared_from_slice(RDTextureView.new(), _r[into], 0, i, 1,
				RenderingDevice.TEXTURE_SLICE_3D)
	for i in mips:
		var side := size >> i
		var from: RID = _r["view:%s:%d" % [into, i - 1]] if i > 0 else _r["patches"]
		var made := _uset(rd, [_bound(0, IMAGE, _r["view:%s:%d" % [into, i]]), _sampled(1, _r["clamp"], from)], "cloud_noise", 0)
		_r["set:%s:%d" % [into, i]] = made
		var cl := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl, _r["pipe:cloud_noise"])
		rd.compute_list_bind_uniform_set(cl, made, 0)
		rd.compute_list_set_push_constant(cl, PackedInt32Array([side, kind, i, 0]).to_byte_array(), 16)
		rd.compute_list_dispatch(cl, ceili(side / 4.0), ceili(side / 4.0), ceili(side / 4.0))
		rd.compute_list_end()


## The pictures, made again when the screen changes size.
func _make_pictures(rd: RenderingDevice, kept: Vector2i) -> void:
	for k: String in ["set1:cloud_march", "set1:cloud_resolve", "seen_light", "seen_far", "new_light", "new_far", "kept_light", "kept_far",
			"rough_light", "rough_far", "cover"]:
		_free(rd, k)
	var two := RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
	var small := Vector3i(kept.x / 2, kept.y / 2, 1)
	var big := Vector3i(kept.x, kept.y, 1)
	_r["seen_light"] = _texture(rd, small, HALF, FLAT)
	_r["seen_far"] = _texture(rd, small, two, FLAT)
	var groups := Vector3i(_groups(kept).x, _groups(kept).y, 1)
	_r["rough_light"] = _texture(rd, groups, HALF, FLAT)
	_r["rough_far"] = _texture(rd, groups, two, FLAT)
	_r["cover"] = _texture(rd, groups, RenderingDevice.DATA_FORMAT_R16_SFLOAT, FLAT)
	_looked = -9
	for k: String in ["new", "kept"]:
		_r[k + "_light"] = _texture(rd, big, HALF, FLAT)
		_r[k + "_far"] = _texture(rd, big, two, FLAT)
	rd.texture_clear(_r["kept_light"], Color(0, 0, 0, 1), 0, 1, 0, 1)
	var c: RID = _r["clamp"]
	_r["set1:cloud_march"] = _uset(rd, [_bound(0, IMAGE, _r["seen_light"]), _bound(1, IMAGE, _r["seen_far"]),
		_bound(2, IMAGE, _r["rough_light"]), _bound(3, IMAGE, _r["rough_far"]), _sampled(4, c, _r["cover"])], "cloud_march", 1)
	_r["set1:cloud_resolve"] = _uset(rd, [_sampled(0, c, _r["seen_light"]), _sampled(1, c, _r["seen_far"]),
		_sampled(2, c, _r["kept_light"]), _sampled(3, c, _r["kept_far"]), _bound(4, IMAGE, _r["new_light"]),
		_bound(5, IMAGE, _r["new_far"])], "cloud_resolve", 1)
	_r["size"] = kept
	light_tex.texture_rd_rid = _r["kept_light"]
	far_tex.texture_rd_rid = _r["kept_far"]


func _free(rd: RenderingDevice, k: String) -> void:
	if not _r.get(k) is RID:
		return
	var one: RID = _r[k]
	_r.erase(k)
	if one.is_valid() and (not k.begins_with("set") or rd.uniform_set_is_valid(one)):
		rd.free_rid(one)


func free_all() -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	for t: Texture2DRD in [light_tex, far_tex, dome_tex]:
		t.texture_rd_rid = RID()
	shade_tex.texture_rd_rid = RID()
	rays_tex.texture_rd_rid = RID()
	# what depends on another goes first: the sets, the views, the pipelines, then the rest
	for start: String in ["set", "view:", "pipe:", ""]:
		for k: String in _r.keys():
			if k.begins_with(start):
				_free(rd, k)
	_r = {}


## The rule as the card has it at a place of a map (its place in the pile, -1: the whole planet's), for the bench (slow: a
## stall): cover, kind, rain (mm/h), ice.
func read_map(slot: int, uv: Vector2) -> Vector4:
	var rd := RenderingServer.get_rendering_device()
	var raw := rd.texture_get_data(_r["maps"] if slot >= 0 else _r["world"], maxi(slot, 0))
	var size := Vector2i.ONE * MAP_SIZE if slot >= 0 else WORLD_SIZE
	var c := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBAH, raw).get_pixelv(Vector2i(uv * Vector2(size)))
	return Vector4(c.r, c.g, 60.0 * c.b * c.b, c.a)
