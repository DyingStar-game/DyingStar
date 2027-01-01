class_name DustSeaFlow
extends RefCounted
## The dust sea's surface around the eye as the heavy fluid it is: the wind pushes it over the real relief, it piles up
## against the cliffs, pours into the canals and swirls behind the headlands, and the cliffs throw their shadow on it.
## Owned by DustSea, client side; the march (dust_sea.gdshaderinc, sea_flow_*) draws the maps it hands over.
##
## Three square planes around the eye, each four times the one before (SPANS), the inner fed by the outer, the widest by
## the open sea's pattern (dust_sea_pattern.gdshaderinc), which is also what the march draws past them: no seam. Each is a
## shallow layer simulated on the graphics card (DustSeaFlowShaders) over the relief as it is drawn: the terrain's own
## meshes seen from straight above, in a viewport of their own.
##
## The sea stops at the coast: what lies under its top inland (the canals of a plateau) stays dry, but for the inlets, where
## it runs down to the bed. How far inland each place is comes from the widest plane's relief (INLAND_GLSL).
##
## Without a RenderingDevice (Compatibility), or with client.ini debug_no_sea_flow, the open sea's pattern is all there is.

## The planes' sides (m), nearest first, and their texels a side (LOW_TEXELS under LOW_STEPS of the atmosphere's quality).
const SPANS: Array[float] = [2048.0, 8192.0, 32768.0]
const TEXELS: int = 1024
const LOW_TEXELS: int = 512
const LOW_STEPS: int = 24
## The step of each plane (s): its smoothing was set for it. What is shown glides from one step to the next.
const STEP_S: Array[float] = [0.05, 0.1, 0.2]
## On arrival each plane, the widest first, runs WARM_S of its own time at WARM_STEP_S a step, WARM_BATCH steps a frame:
## the sea is met as the wind has made it, not setting off.
const WARM_S: Array[float] = [45.0, 90.0, 90.0]
const WARM_STEP_S: Array[float] = [0.1, 0.4, 1.0]
const WARM_BATCH: int = 12
## The fluid: its reduced gravity (m/s2: dusty air is barely heavier), the thickest layer that moves (m), the times (s) in
## which the wind takes it along, its level comes back to the sea's, its streaks to the open sea's, its stir ends.
const GRAVITY: float = 1.6
const LAYER_M: float = 65.0
const WIND_S: float = 220.0
const LEVEL_S: float = 90.0
const STREAKS_S: float = 45.0
const STIR_S: float = 30.0
## The open sea: its swell, billows and streaks in relief (m), the gusts' strength, the ground's drag, and how high over a
## shoal it drapes (m).
const SWELL_M: float = 50.0
const BILLOW_M: float = 38.0
const STREAK_M: float = 22.0
const GUSTS: float = 0.7
const DRAG: float = 0.012
const DRAPE_M: float = 20.0
## The wind over the sea, within these (m/s): under WIND_MIN it would lie dead. It turns no faster than TURN_DEG_S around
## the eye (the pattern turns with it).
const WIND_MIN: float = 8.0
const WIND_MAX: float = 16.0
const TURN_DEG_S: float = 0.25
## A plane moves with the eye by blocks of SHIFT_TEXELS (the relief is drawn again there), and follows the wider plane over
## its last BORDER_TEXELS.
const SHIFT_TEXELS: int = 64
const BORDER_TEXELS: float = 64.0
## The relief is drawn again when the terrain around has changed, at most this often (s, per plane), its meshes looked over
## SWEEP_US a frame, a round every SWEEP_S. A mesh smaller than MESH_MIN_M (a stone) is no relief.
const RELIEF_S: Array[float] = [0.7, 2.0, 4.0]
const SWEEP_US: int = 250
const SWEEP_S: float = 1.0
const MESH_MIN_M: float = 12.0
## The map of how far inland it is, over the widest plane: its texels a side.
const INLAND_TEXELS: int = 512
## The surface where the eye stands is read back this often (s).
const EYE_S: float = 0.2
## The cliffs' shadow is laid again when the sun has moved by SUN_MOVED (radians) or the relief has changed.
const SUN_MOVED: float = 0.004
## Where the eye sees none of it, nothing runs: over CEILING_M (m over the sea's top, per plane), under DEPTH_M in it.
const CEILING_M: Array[float] = [3500.0, 12000.0, 40000.0]
const DEPTH_M: float = 1800.0
const Shaders := preload("res://scenes/weather/dust_sea_flow_shaders.gd")
const PATTERN := "res://scenes/_universe/environment/dust_sea_pattern.gdshaderinc"
const RELIEF_SHADER := """shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform float radius;
uniform float top;
varying float over;
void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float s2 = dot(p.xz, p.xz);
	over = (2.0 * radius * p.y + p.y * p.y + s2) / (sqrt((radius + p.y) * (radius + p.y) + s2) + radius) - top;
}
void fragment() {
	ALBEDO = vec3(max(over, 0.0), max(-over, 0.0), 1.0);
}
"""


## One plane of the flow.
class FlowPlane:
	var span: float
	var centre := Vector2.ZERO
	## The texels it has moved by since its last step.
	var shift := Vector2i.ZERO
	## The time since its last step (s), and how long that one was.
	var waited: float = 0.0
	var step_s: float = 0.05
	var fresh: bool = true
	## The relief has changed since its last step.
	var reshaped: bool = false
	## Which of its two last outputs is the last, and how far the plane has moved between them (texels).
	var last: int = 0
	var slid := Vector2i.ZERO
	var warm: int = 0
	var placed: bool = false
	var dirty: bool = true
	var drawn_at: float = -INF
	var sun := Vector3.ZERO
	var tex: Dictionary = {}
	var sets: Dictionary = {}
	var params: RID
	var texture: Texture2DRD


## The last GPU time of a frame's steps (ms, -1 before the first), for the probe.
var last_gpu_ms: float = -1.0
## The sea's surface where the eye stands (m over its mean top; far under it on dry land), 0 where nothing is laid.
var eye_surface_m: float = 0.0
## The probe's: nothing flows, the maps stay as they are.
var debug_paused: bool = false

var _rd: RenderingDevice
var _broken: bool = ClientConfig.get_bool("debug_no_sea_flow", false)
var _n: int = TEXELS
var _planes: Array[FlowPlane] = []
var _shaders: Dictionary = {}
var _pipes: Dictionary = {}
var _owned: Array[RID] = []
var _sampler: RID
var _wrap_sampler: RID
var _ping: Array[RID] = []
## The map of how far inland it is, and the one it is worked out with; the eye's reading, and when it was asked.
var _inland: Array[RID] = []
var _inland_at := Vector4(0.0, 0.0, 1.0, 0.0)
var _eye_buffer: RID
var _eye_at: float = -INF
var _frame: int = 0
var _time: float = 0.0
## The flow's axes and where the sea's anchor stands on them (m): carried over when the anchor is laid again.
var _x := Vector3.ZERO
var _z := Vector3.ZERO
var _anchor := Vector3.ZERO
var _origin := Vector2.ZERO
var _wind := Vector2.ZERO
var _offset := Vector2.ZERO
## The viewport the relief is drawn in, the plane it is being drawn for and since which frame.
var _viewport: SubViewport
var _camera: Camera3D
var _material: ShaderMaterial
var _drawing: FlowPlane = null
var _drawing_centre := Vector2.ZERO
var _drawing_frame: int = 0
## The terrain's meshes laid in it, relative to the sea's anchor: source id -> [RID, Vector3 (centre x, z on the flow's
## plane, reach)].
var _laid: Dictionary = {}
var _seen: Dictionary = {}
var _stack: Array = []
var _sweep_at: float = 0.0
var _swept: bool = false


## One frame: [param eye] (planet frame, m from the centre), [param anchor] the sea's, [param wind] at its top, [param sun]
## the way to the star (planet frame), [param top] the mean top (m over the reference sphere).
func animate(renderer: AtmosphereRenderer, planet: Planet, eye: Vector3, anchor: Vector3, wind: Vector3, sun: Vector3,
		top: float, delta: float) -> void:
	_follow_anchor(anchor)
	var at := _plane_of(eye - anchor)
	_blow(wind, at, delta)
	_time += delta
	var over: float = eye.length() - planet.planet_data.radius - top
	if not _setup(renderer, planet, top):
		renderer.set_dust_param(&"sea_flow_on", 0)
		_push_pattern(renderer)
		return
	_sweep(planet)
	_take_relief()
	var running: Array[FlowPlane] = []
	for k in _planes.size():
		if over < CEILING_M[k] and over > -DEPTH_M:
			running.append(_planes[k])
		else:
			_planes[k].placed = false
			_planes[k].fresh = true
	_ask_relief(running, at)
	if not debug_paused:
		_run(running, sun, anchor.normalized(), delta)
	_push_pattern(renderer)
	_push_planes(renderer)
	_read_eye(at)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_release(_rd, _owned, _laid, _planes)


## Nothing is drawn any more: everything given back.
func free_resources() -> void:
	_release(_rd, _owned, _laid, _planes)
	_seen.clear()
	_stack.clear()
	_swept = false
	_drawing = null
	if is_instance_valid(_viewport):
		_viewport.queue_free()
	_viewport = null
	_ping.clear()
	_inland.clear()
	_inland_at.w = 0.0
	eye_surface_m = 0.0
	_shaders.clear()
	_pipes.clear()


## Static: an object being deleted has no methods left.
static func _release(rd: RenderingDevice, owned: Array[RID], laid: Dictionary, planes: Array[FlowPlane]) -> void:
	for entry: Array in laid.values():
		RenderingServer.free_rid(entry[0])
	laid.clear()
	for p: FlowPlane in planes:
		p.texture.texture_rd_rid = RID()
	planes.clear()
	for i in range(owned.size() - 1, -1, -1):
		rd.free_rid(owned[i])
	owned.clear()


## What it is doing, for the probe (DustSeaProbe).
func probe() -> Dictionary:
	var planes: Array = []
	for p: FlowPlane in _planes:
		planes.append({"span": p.span, "centre": p.centre, "placed": p.placed, "warm": p.warm})
	return {"texels": _n, "planes": planes, "meshes": _laid.size(), "wind": _wind, "gpu_ms": last_gpu_ms, "broken": _broken}


## Is the sea around the eye settled (its planes laid and warmed up)?
func settled() -> bool:
	if _broken:
		return true
	return not _planes.is_empty() and _planes.all(func(p: FlowPlane) -> bool: return p.placed and p.warm <= 0)


func _plane_of(q: Vector3) -> Vector2:
	return Vector2(q.dot(_x), q.dot(_z)) + _origin


## The sea's anchor was laid again: the flow keeps its own axes (carried over the sphere) and coordinates.
func _follow_anchor(anchor: Vector3) -> void:
	if anchor.is_equal_approx(_anchor):
		return
	var up := anchor.normalized()
	if _x == Vector3.ZERO or anchor.distance_to(_anchor) > 200000.0:
		_x = Vector3.UP.cross(up).normalized() if absf(up.y) < 0.999 else Vector3.RIGHT
		_origin = Vector2.ZERO
		for p: FlowPlane in _planes:
			p.placed = false
			p.fresh = true
	else:
		var moved := anchor - _anchor
		_origin += Vector2(moved.dot(_x), moved.dot(_z))
		_x = (_x - up * _x.dot(up)).normalized()
	_z = _x.cross(up)
	_anchor = anchor
	# Every mesh stands elsewhere in the new frame: laid again at the next round.
	for entry: Array in _laid.values():
		RenderingServer.free_rid(entry[0])
	_laid.clear()
	_stack.clear()
	_swept = false
	_sweep_at = 0.0


## The wind on the flow's plane, turning slowly around the eye [param at]: the pattern keeps its place there.
func _blow(wind: Vector3, at: Vector2, delta: float) -> void:
	var want := Vector2(wind.dot(_x), wind.dot(_z))
	if want.length() < 0.1:
		want = _wind if _wind != Vector2.ZERO else Vector2(1.0, 0.0)
	want = want.normalized() * clampf(want.length() * 1.4, WIND_MIN, WIND_MAX)
	if _wind == Vector2.ZERO:
		_wind = want
	var turn := clampf(_wind.angle_to(want), -deg_to_rad(TURN_DEG_S) * delta, deg_to_rad(TURN_DEG_S) * delta)
	var before := _wind.normalized()
	var after := before.rotated(turn)
	_wind = after * move_toward(_wind.length(), want.length(), 0.2 * delta)
	_offset += Vector2(at.dot(after.orthogonal() * -1.0) - at.dot(before.orthogonal() * -1.0), at.dot(after) - at.dot(before))
	_offset.y += _wind.length() * delta


## sea_pattern's drift: the wind's way, the pattern's origin across and along it.
func _drift(back_s: float = 0.0) -> Vector4:
	var way := _wind.normalized()
	return Vector4(way.x, way.y, _offset.x, _offset.y - _wind.length() * back_s)


func _push_pattern(renderer: AtmosphereRenderer) -> void:
	renderer.set_dust_param(&"sea_flow_x", _x)
	renderer.set_dust_param(&"sea_flow_z", _z)
	renderer.set_dust_param(&"sea_flow_origin", _origin)
	renderer.set_dust_param(&"sea_flow_drift", _drift())
	renderer.set_dust_param(&"sea_flow_time", _time)
	renderer.set_dust_param(&"sea_swell_m", SWELL_M)
	renderer.set_dust_param(&"sea_billow_m", BILLOW_M)
	renderer.set_dust_param(&"sea_streak_m", STREAK_M)


func _push_planes(renderer: AtmosphereRenderer) -> void:
	var names: Array[StringName] = [&"sea_flow_near_at", &"sea_flow_mid_at", &"sea_flow_wide_at"]
	var on := false
	for k in _planes.size():
		var p := _planes[k]
		# A plane not laid yet, or still warming up, is drawn by the wider one.
		var shown := p.placed and p.warm <= 0
		on = on or shown
		renderer.set_dust_param(names[k], Vector3(p.centre.x, p.centre.y, p.span) if shown else Vector3(1e9, 1e9, 1.0))
	renderer.set_dust_param(&"sea_flow_on", 1 if on else 0)


## The planes, shaders and viewport, made at the first need. False where there can be none.
func _setup(renderer: AtmosphereRenderer, planet: Planet, top: float) -> bool:
	if _broken:
		return false
	if not _planes.is_empty():
		return true
	_rd = RenderingServer.get_rendering_device()
	if _rd == null or planet.planet_terrain == null:
		_broken = _rd == null
		return false
	_n = LOW_TEXELS if renderer.view_steps <= LOW_STEPS else TEXELS
	var sources := compute_shaders()
	for pass_name: String in sources:
		_compile(pass_name, sources[pass_name])
	if _broken:
		free_resources()
		return false
	_make_viewport(renderer, planet, top)
	_sampler = _own(_rd.sampler_create(_sampler_state(RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE)))
	_wrap_sampler = _own(_rd.sampler_create(_sampler_state(RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT)))
	for i in 2:
		_ping.append(_texture(RenderingDevice.DATA_FORMAT_R32_SFLOAT))
		_inland.append(_texture(RenderingDevice.DATA_FORMAT_R32_SFLOAT, INLAND_TEXELS))
	_eye_buffer = _own(_rd.storage_buffer_create(16))
	var noise := RenderingServer.texture_get_rd_texture((renderer.aerial_param("sea_noise") as Texture3D).get_rid())
	for k in SPANS.size():
		_planes.append(_make_plane(SPANS[k]))
	for k in SPANS.size():
		_link(_planes[k], _planes[mini(k + 1, SPANS.size() - 1)], noise)
	var names: Array[StringName] = [&"sea_flow_near", &"sea_flow_mid", &"sea_flow_wide"]
	for k in SPANS.size():
		renderer.set_dust_param(names[k], _planes[k].texture)
	return true


## Its compute shaders, put together: pass -> GLSL. For the warm-up too (world_surfaces.gd), which compiles them ahead.
static func compute_shaders() -> Dictionary:
	var out := {}
	var head := "#version 450\n#define SET set = 0,\n#define OUT_FORMAT rgba16f\n#define PASS %d\n"
	var flow := Shaders.FLOW_GLSL.replace("#include_pattern", (load(PATTERN) as ShaderInclude).code) \
			.replace("#include_ground", Shaders.GROUND_GLSL)
	for k in 3:
		out["flow%d" % k] = head % k + flow
	out["shadow"] = "#version 450\n#define SET set = 0,\n#define PARAMS push_constant, std430\n" + Shaders.SHADOW_GLSL
	out["blend"] = "#version 450\n" + Shaders.BLEND_GLSL
	out["inland"] = "#version 450\n" + Shaders.INLAND_GLSL.replace("#include_ground", Shaders.GROUND_GLSL)
	out["eye"] = "#version 450\n" + Shaders.EYE_GLSL
	return out


func _own(rid: RID) -> RID:
	_owned.append(rid)
	return rid


func _sampler_state(repeat: RenderingDevice.SamplerRepeatMode) -> RDSamplerState:
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = repeat
	s.repeat_v = repeat
	s.repeat_w = repeat
	return s


func _compile(pass_name: String, code: String) -> void:
	var source := RDShaderSource.new()
	source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	source.source_compute = code
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv.compile_error_compute != "":
		push_warning("[DustSeaFlow] %s: %s" % [pass_name, spirv.compile_error_compute])
		_broken = true
		return
	_shaders[pass_name] = _own(_rd.shader_create_from_spirv(spirv, "dust_sea_" + pass_name))
	_pipes[pass_name] = _own(_rd.compute_pipeline_create(_shaders[pass_name]))


func _texture(format: RenderingDevice.DataFormat, side: int = _n) -> RID:
	var f := RDTextureFormat.new()
	f.format = format
	f.width = side
	f.height = side
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var t := _own(_rd.texture_create(f, RDTextureView.new(), []))
	_rd.texture_clear(t, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	return t


func _make_plane(span: float) -> FlowPlane:
	var p := FlowPlane.new()
	p.span = span
	for state: String in ["a0", "a1"]:
		p.tex[state] = _texture(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	for half: String in ["b0", "b1", "relief", "out0", "out1", "out"]:
		p.tex[half] = _texture(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	p.tex["shadow"] = _texture(RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	p.params = _own(_rd.uniform_buffer_create(160))
	p.texture = Texture2DRD.new()
	p.texture.texture_rd_rid = p.tex["out"]
	return p


## The uniform sets of [param p] fed by the wider plane [param outer] (itself for the widest, which reads none of it).
func _link(p: FlowPlane, outer: FlowPlane, noise: RID) -> void:
	var t := p.tex
	p.sets["flow0"] = _uniform_set("flow0", {0: t["a1"], 1: t["b1"]}, {2: t["a0"], 3: t["b0"], 4: t["relief"], 7: outer.tex["a0"],
			8: outer.tex["b0"], 10: _inland[0]}, p.params, noise)
	p.sets["flow1"] = _uniform_set("flow1", {0: t["a0"], 1: t["b0"]}, {2: t["a1"], 3: t["b1"], 4: t["relief"],
			7: outer.tex["a0" if outer != p else "a1"], 8: outer.tex["b0" if outer != p else "b1"], 10: _inland[0]}, p.params)
	for i in 2:
		p.sets["shown%d" % i] = _uniform_set("flow2", {0: t["out%d" % i]},
				{2: t["a0"], 3: t["b0"], 4: t["relief"], 9: t["shadow"], 10: _inland[0]}, p.params)
		p.sets["blend%d" % i] = _uniform_set("blend", {0: t["out"]}, {2: t["out%d" % (1 - i)], 3: t["out%d" % i]})
	p.sets["eye"] = _uniform_set("eye", {}, {2: t["out"]}, RID(), RID(), _eye_buffer)
	if outer == p:
		for i in 2:
			p.sets["inland%d" % i] = _uniform_set("inland", {0: _inland[i]}, {2: _inland[1 - i], 4: t["relief"]})
	var far: RID = outer.tex["shadow"] if outer != p else t["relief"]
	p.sets["shadow_first"] = _uniform_set("shadow", {0: _ping[0]}, {2: t["relief"], 3: far})
	p.sets["shadow_odd"] = _uniform_set("shadow", {0: _ping[1]}, {2: _ping[0], 3: far})
	p.sets["shadow_even"] = _uniform_set("shadow", {0: _ping[0]}, {2: _ping[1], 3: far})
	p.sets["shadow_last_odd"] = _uniform_set("shadow", {0: t["shadow"]}, {2: _ping[0], 3: far})
	p.sets["shadow_last_even"] = _uniform_set("shadow", {0: t["shadow"]}, {2: _ping[1], 3: far})


func _uniform_set(shader: String, images: Dictionary, textures: Dictionary, params := RID(), noise := RID(),
		buffer := RID()) -> RID:
	var uniforms: Array[RDUniform] = []
	for b: int in images:
		uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, b, [images[b]]))
	for b: int in textures:
		uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, b, [_sampler, textures[b]]))
	if params.is_valid():
		uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 6, [params]))
	if buffer.is_valid():
		uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [buffer]))
	if noise.is_valid():
		uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5, [_wrap_sampler, noise]))
	return _own(_rd.uniform_set_create(uniforms, _shaders[shader], 0))


func _uniform(type: RenderingDevice.UniformType, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id: RID in ids:
		u.add_id(id)
	return u


func _make_viewport(renderer: AtmosphereRenderer, planet: Planet, top: float) -> void:
	_viewport = SubViewport.new()
	_viewport.name = "DustSeaRelief"
	_viewport.own_world_3d = true
	_viewport.use_hdr_2d = true
	_viewport.positional_shadow_atlas_size = 0
	_viewport.size = Vector2i(_n, _n)
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	renderer.add_child(_viewport)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.near = 1.0
	_camera.far = 40000.0
	_viewport.add_child(_camera)
	_camera.current = true
	_material = ShaderMaterial.new()
	_material.shader = Shader.new()
	_material.shader.code = RELIEF_SHADER
	_material.set_shader_parameter("radius", planet.planet_data.radius)
	_material.set_shader_parameter("top", top)


## Goes round the terrain's meshes, a little each frame: those that came are laid in the relief's world, those that went
## taken out, and the planes they stand on drawn again.
func _sweep(planet: Planet) -> void:
	var now: float = Time.get_ticks_msec() * 0.001
	if _stack.is_empty():
		if now < _sweep_at:
			return
		_stack = [planet.planet_terrain]
		_seen = {}
	var until: int = Time.get_ticks_usec() + (SWEEP_US if _swept else SWEEP_US * 8)
	var home := planet.global_transform.affine_inverse()
	while not _stack.is_empty():
		var node: Variant = _stack.pop_back()
		if is_instance_valid(node):
			if node is MeshInstance3D:
				_lay(node, home)
			_stack.append_array((node as Node).get_children())
		if Time.get_ticks_usec() > until and not _stack.is_empty():
			return
	for id: int in _laid.keys():
		if not _seen.has(id):
			RenderingServer.free_rid(_laid[id][0])
			_mark(_laid[id][1])
			_laid.erase(id)
	_swept = true
	_sweep_at = now + SWEEP_S


func _lay(source: MeshInstance3D, home: Transform3D) -> void:
	if source.mesh == null or not source.is_visible_in_tree():
		return
	var id := hash([source.get_instance_id(), source.mesh.get_instance_id()])
	if _laid.has(id):
		_seen[id] = true
		return
	var box := source.get_aabb()
	if box.size.length() < MESH_MIN_M:
		return
	var up := _anchor.normalized()
	var at := home * source.global_transform
	var here := Transform3D(Basis(_x, up, _z).inverse(), Vector3.ZERO) * Transform3D(at.basis, at.origin - _anchor)
	var middle := here * box.get_center()
	var reach := box.size.length() * 0.5
	if Vector2(middle.x, middle.z).length() > SPANS[-1] * 1.5 + reach:
		return
	var laid := RenderingServer.instance_create2(source.mesh.get_rid(), _viewport.find_world_3d().scenario)
	RenderingServer.instance_set_transform(laid, here)
	RenderingServer.instance_geometry_set_material_override(laid, _material.get_rid())
	_laid[id] = [laid, Vector3(middle.x + _origin.x, middle.z + _origin.y, reach)]
	_seen[id] = true
	_mark(_laid[id][1])


## The planes the mesh at [param disc] (centre x, z, reach) stands on have to be drawn again.
func _mark(disc: Vector3) -> void:
	for p: FlowPlane in _planes:
		var off := (Vector2(disc.x, disc.y) - p.centre).abs()
		if maxf(off.x, off.y) < p.span * 0.5 + disc.z:
			p.dirty = true


## Asks for the relief of the plane that needs it most: one not laid, one the eye is leaving, one whose ground changed.
func _ask_relief(running: Array[FlowPlane], at: Vector2) -> void:
	if _drawing != null or not _swept:
		return
	var now: float = Time.get_ticks_msec() * 0.001
	var chosen: FlowPlane = null
	var centre := Vector2.ZERO
	for i in range(running.size() - 1, -1, -1):
		var p := running[i]
		var block := p.span / float(_n) * float(SHIFT_TEXELS)
		var want := (at / block).round() * block
		var off := (at - p.centre).abs()
		if not p.placed or maxf(off.x, off.y) > block:
			chosen = p
			centre = want
			if not p.placed:
				break
		elif chosen == null and p.dirty and now > p.drawn_at + RELIEF_S[_planes.find(p)]:
			chosen = p
			centre = p.centre
	if chosen == null:
		return
	_drawing = chosen
	_drawing_centre = centre
	_drawing_frame = Engine.get_frames_drawn()
	chosen.dirty = false
	chosen.drawn_at = now
	_camera.size = chosen.span
	_camera.transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP),
			Vector3(centre.x - _origin.x, 20000.0, centre.y - _origin.y))
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


## The relief asked for is drawn: the plane takes it, and moves to where it was drawn.
func _take_relief() -> void:
	if _drawing == null or Engine.get_frames_drawn() <= _drawing_frame:
		return
	var p := _drawing
	_drawing = null
	var drawn := RenderingServer.texture_get_rd_texture(_viewport.get_texture().get_rid())
	if not drawn.is_valid():
		return
	_rd.texture_copy(drawn, p.tex["relief"], Vector3.ZERO, Vector3.ZERO, Vector3(_n, _n, 1), 0, 0, 0, 0)
	var moved := (_drawing_centre - p.centre) / (p.span / float(_n))
	if not p.placed or maxf(absf(moved.x), absf(moved.y)) > float(_n) * 0.5:
		p.fresh = true
		var k := _planes.find(p)
		p.warm = ceili(WARM_S[k] / WARM_STEP_S[k])
	else:
		p.shift += Vector2i(moved.round())
	p.centre = _drawing_centre
	p.placed = true
	if p == _planes[-1]:
		_map_inland(p)
	p.reshaped = true
	p.sun = Vector3.ZERO


## How far inland it is, over the widest plane [param p], whose relief has just been drawn.
func _map_inland(p: FlowPlane) -> void:
	_inland_at = Vector4(p.centre.x, p.centre.y, p.span, 1.0)
	@warning_ignore("integer_division")
	var texels: int = _n / INLAND_TEXELS
	var stages: Array[int] = [0, 1, 2]
	for i in Shaders.INLAND_STEPS:
		stages.append(3)
	stages.append_array([4, 5])
	var list := _rd.compute_list_begin()
	for i in stages.size():
		var push := PackedFloat32Array([_n, p.span / float(_n), stages[i], texels])
		# The last one is written in the map the flow reads.
		_dispatch(list, "inland", p.sets["inland%d" % ((stages.size() - 1 - i) % 2)], push.to_byte_array(), INLAND_TEXELS)
	_rd.compute_list_end()


## Asks for the surface where the eye stands ([param at], on the flow's plane): it comes a few frames later.
func _read_eye(at: Vector2) -> void:
	var now: float = Time.get_ticks_msec() * 0.001
	if now < _eye_at + EYE_S:
		return
	_eye_at = now
	for p: FlowPlane in _planes:
		var u := (at - p.centre) / p.span + Vector2(0.5, 0.5)
		if p.placed and p.warm <= 0 and minf(u.x, u.y) > 0.05 and maxf(u.x, u.y) < 0.95:
			var list := _rd.compute_list_begin()
			_dispatch(list, "eye", p.sets["eye"], PackedFloat32Array([u.x, u.y, 0.0, 0.0]).to_byte_array(), 1)
			_rd.compute_list_end()
			_rd.buffer_get_data_async(_eye_buffer, _take_eye)
			return
	eye_surface_m = 0.0


func _take_eye(data: PackedByteArray) -> void:
	eye_surface_m = data.decode_float(0) if data.size() >= 4 else 0.0


## The steps due this frame, one plane at most (the widest first, unless they are laid anew), then what is shown.
func _run(running: Array[FlowPlane], sun: Vector3, up: Vector3, delta: float) -> void:
	_frame += 1
	_read_time()
	_rd.capture_timestamp("sea_flow_begin_%d" % _frame)
	var stepped := false
	for i in range(running.size() - 1, -1, -1):
		var p := running[i]
		var k := _planes.find(p)
		p.waited += delta
		if not p.placed:
			continue
		_light(p, k, sun, up)
		if p.warm > 0:
			# The wider plane first: this one starts from it.
			if k + 1 >= _planes.size() or _planes[k + 1].warm <= 0:
				_warm_up(p, k)
			break
		if p.fresh or p.shift != Vector2i.ZERO or (p.waited >= STEP_S[k] and not stepped):
			# Frames too slow for the steps: longer ones, up to twice.
			var dt := minf(STEP_S[k] if p.waited < STEP_S[k] * 1.5 else p.waited, STEP_S[k] * 2.0)
			dt = minf(dt, maxf(p.waited, 0.002))
			p.waited = minf(p.waited - dt, STEP_S[k])
			p.slid = p.shift
			_settle(p, k)
			_step(p, k, dt, p.waited, true)
			stepped = true
		_blend(p)
	_rd.capture_timestamp("sea_flow_end_%d" % _frame)


## The ground has changed under [param p]: the sea's level follows it, before anything flows.
func _settle(p: FlowPlane, k: int) -> void:
	if p.reshaped and not p.fresh:
		_step(p, k, 0.001, 0.0, false)


func _warm_up(p: FlowPlane, k: int) -> void:
	_settle(p, k)
	var batch := mini(WARM_BATCH, p.warm)
	for i in batch:
		p.warm -= 1
		_step(p, k, WARM_STEP_S[k], float(p.warm) * WARM_STEP_S[k], p.warm < 2)
	p.waited = 0.0
	p.step_s = STEP_S[k]
	if p.warm <= 0:
		_blend(p)


## One step of [param p] of [param dt] seconds, up to [param back_s] before now, then (if [param shown]) its output.
func _step(p: FlowPlane, k: int, dt: float, back_s: float, shown: bool) -> void:
	var drift := _drift(back_s)
	var outer: FlowPlane = _planes[k + 1] if k + 1 < _planes.size() else null
	var how := 1.0 if p.fresh else (2.0 if p.reshaped else 0.0)
	var data := PackedFloat32Array([_n, p.span / float(_n), dt, BORDER_TEXELS * float(_n) / float(TEXELS),
			_wind.x, _wind.y, GRAVITY, LAYER_M, WIND_S, LEVEL_S, STREAKS_S, STIR_S,
			p.centre.x, p.centre.y, _time - back_s, how, drift.x, drift.y, drift.z, drift.w,
			SWELL_M, GUSTS, DRAG, DRAPE_M, p.shift.x, p.shift.y, BILLOW_M, STREAK_M,
			outer.centre.x if outer != null else 0.0, outer.centre.y if outer != null else 0.0,
			outer.span if outer != null else 1.0, 1.0 if outer != null and outer.placed else 0.0, STEP_S[k], 0.0, 0.0, 0.0,
			_inland_at.x, _inland_at.y, _inland_at.z, _inland_at.w])
	_rd.buffer_update(p.params, 0, 160, data.to_byte_array())
	if shown:
		p.last = 1 - p.last
		p.step_s = dt
	p.fresh = false
	p.reshaped = false
	p.shift = Vector2i.ZERO
	var list := _rd.compute_list_begin()
	_dispatch(list, "flow0", p.sets["flow0"])
	_dispatch(list, "flow1", p.sets["flow1"])
	if shown:
		_dispatch(list, "flow2", p.sets["shown%d" % p.last])
	_rd.compute_list_end()


## What the march reads of [param p] now: between its two last outputs.
func _blend(p: FlowPlane) -> void:
	var share := clampf(p.waited / maxf(p.step_s, 0.001), 0.0, 1.0)
	var push := PackedFloat32Array([p.slid.x, p.slid.y, share, _n])
	var list := _rd.compute_list_begin()
	_dispatch(list, "blend", p.sets["blend%d" % p.last], push.to_byte_array())
	_rd.compute_list_end()


func _dispatch(list: int, pipe: String, set_rid: RID, push := PackedByteArray(), side: int = _n) -> void:
	_rd.compute_list_bind_compute_pipeline(list, _pipes[pipe])
	_rd.compute_list_bind_uniform_set(list, set_rid, 0)
	if not push.is_empty():
		_rd.compute_list_set_push_constant(list, push, push.size())
	var groups: int = ceili(side / 8.0)
	_rd.compute_list_dispatch(list, groups, groups, 1)
	_rd.compute_list_add_barrier(list)


## The cliffs' shadow on [param p], laid again when the sun has moved.
func _light(p: FlowPlane, k: int, sun: Vector3, up: Vector3) -> void:
	if p.sun != Vector3.ZERO and p.sun.distance_to(sun) < SUN_MOVED:
		return
	p.sun = sun
	if k > 0:
		_planes[k - 1].sun = Vector3.ZERO  # it goes on into the plane inside this one
	var way := Vector2(sun.dot(_x), sun.dot(_z))
	var tangent: float = maxf(sun.dot(up), 0.01) / maxf(way.length(), 1e-3)
	way = way.normalized()
	var outer: FlowPlane = _planes[k + 1] if k + 1 < _planes.size() else null
	var joined := outer != null and outer.placed
	var texel := p.span / float(_n)
	var last := int(round(log(float(_n)) / log(2.0))) - 1
	var list := _rd.compute_list_begin()
	for i in last + 1:
		var push := PackedFloat32Array([_n, texel, texel * float(1 << i), 1.0 if i == 0 else 0.0,
				way.x, way.y, tangent, 1.0 if i == last and joined else 0.0, p.centre.x, p.centre.y,
				outer.centre.x if joined else 0.0, outer.centre.y if joined else 0.0,
				outer.span if joined else 1.0, 0.0, 0.0, 0.0])
		var parity := "odd" if i % 2 == 1 else "even"
		var step_set: String = "shadow_first" if i == 0 else ("shadow_last_" if i == last else "shadow_") + parity
		_dispatch(list, "shadow", p.sets[step_set], push.to_byte_array())
	_rd.compute_list_end()


func _read_time() -> void:
	var begin: int = -1
	var mark: String = ""
	for i in _rd.get_captured_timestamps_count():
		var label := _rd.get_captured_timestamp_name(i)
		if label.begins_with("sea_flow_begin_"):
			begin = i
			mark = label.trim_prefix("sea_flow_begin_")
		elif begin >= 0 and label == "sea_flow_end_" + mark:
			last_gpu_ms = float(_rd.get_captured_timestamp_gpu_time(i) - _rd.get_captured_timestamp_gpu_time(begin)) / 1.0e6
