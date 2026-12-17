class_name VolcanoPlume
extends Node3D
## The smoke and the thrown stones of one active volcano, client side, in the volcano's own frame: the
## vent at the origin, +Y on the local up. Eruption timing derives from the shared clock and profiles;
## the local weather bends the smoke. No per-puff network state is needed.
##
## Costly on the GPU, so only the MAX_FULL volcanoes nearest the camera are drawn, within MAX_VIEW_M: volcano_watch.gd
## ranks them and wakes those; the others have no frame code at all.
## Never Godot's volumetric fog: it does not work this far from the origin (see DustLights). The shader
## works in local metres and receives the camera position computed here in double precision.

const SHADER_DIR := "res://assets/_universe/environment/terrain/volcano/"
const VENT_GLOW := preload("res://scenes/planet/volcano/volcano_vent_glow.gd")
const WATCH := preload("res://scenes/planet/volcano/volcano_watch.gd")
const MAX_VIEW_M := 300000.0
## In a storm, the share of the sunlight the dust stops that it scatters again as its diffuse glow over the
## smoke (through_dust): the rest goes back up, or warms the dust.
const DUST_GLOW_SHARE := 0.35
const MAX_FULL := 3
## Stones are not thrown for an eye farther than this (m): a stone is a pixel by then.
const STONES_VIEW_M := 40000.0
const BOX_CENTER := Vector3(0.0, 7000.0, 0.0)
const BOX_SIZE := Vector3(110000.0, 22000.0, 110000.0)
## Eye height (m) over the ground under which the camera is taken for a player a stone can hit.
const ON_FOOT_M := 6.0
const EYE_M := 1.7
const REFERENCE_HEIGHT_M := 2500.0
## The plume's light per unit of a DirectionalLight3D's energy: its sun colour (1.9) stands for the scene's
## sun (PlayerSunLight.sun_energy 2.0), so a moon's light reaches the smoke in the same proportion.
const LIGHT_PER_ENERGY := 0.95
## The group MoonLights puts its lights in: the plume takes the moonlight the terrain gets.
const MOON_LIGHT_GROUP := &"moon_light"
## Ash keeps falling from the plume this long (s) after an eruption stops throwing it.
const ASH_SETTLE_S := 300.0
## Mean settling speed (m/s) of the ash that reaches the ground near a volcano (fine ash ~0.5, lapilli
## several): with it and the wind, where a puff's ash lands (fallout_weight).
const ASH_FALL_M_S := 4.0
## Longest fall (s) taken into account: a footprint never lies further downwind than wind x this.
const ASH_MAX_FALL_S := 1800.0

## R&D only: added to the shared clock, to jump to a moment of the volcano's life.
static var debug_time_shift := 0.0
## Stones that have hit the player since the start.
static var hits_total := 0
static var _alive: Array[VolcanoPlume] = []
static var _billow: NoiseVolume = null

## Back to work after a rest: its sound wakes with it (VolcanoSound).
signal woken

var model := VolcanoPlumeModel.new()
var stones: VolcanoStoneField
## The vent's light, halo and flank flows (volcano_vent_glow.gd).
var vent_glow: VENT_GLOW
var volcano: VolcanoRelief.Volcano
var data: PlanetData
var _mat := ShaderMaterial.new()
var _box: MeshInstance3D
var _origin := Vector3.ZERO
var _up := Vector3.UP
var _ex := Vector3.RIGHT
var _ez := Vector3.BACK
var _a := PackedVector4Array()
var _b := PackedVector4Array()
var _c := PackedVector4Array()
## Set by volcano_watch.gd, a few times a second: 0 = the nearest of all, and whether this one is to be drawn.
var rank := 1 << 30
var drawn := false
var _dist := INF
## When this plume went to rest (µs), for what must have gone on meanwhile (its vent's glow cooling down).
var _rest_usec := 0
var _frame_no := 0
var _relight := VolcanoPlumeModel.COUNT
var _on_foot := false
var _foot_check_at := 0.0
var _planet: Planet
var _wind_tick := 0.0
var _model_elapsed := 0.0
var _light_elapsed := 0.0
var _last_eye := Vector3.INF
var _last_forward := Vector3.INF
var _last_fov := -1.0
## WorkerThreadPool task running model.update (-1: none). The model is the worker's until it is joined;
## the main thread reads the snapshot below (~10 ms per update during a 40 min eruption on a Xeon E5).
var _task := -1
var _snap_a := PackedVector4Array()
var _snap_b := PackedVector4Array()
var _snap_c := PackedVector4Array()
var _snap_active := PackedInt32Array()


## [param centre]: the vent in the planet's frame (the parent's).
static func create(planet_data: PlanetData, v: VolcanoRelief.Volcano, centre: Vector3) -> VolcanoPlume:
	var plume := VolcanoPlume.new()
	plume.name = "Plume"
	plume.data = planet_data
	plume.volcano = v
	plume._origin = centre
	plume._up = v.c.normalized()
	var ref := Vector3.UP if absf(plume._up.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	plume._ex = plume._up.cross(ref).normalized()
	plume._ez = plume._ex.cross(plume._up).normalized()
	plume.basis = Basis(plume._ex, plume._up, plume._ez)
	plume.model.profile = VolcanoActivityProfile.for_planet(planet_data.planet_name)
	plume.model.configure_appearance(v.seed, VolcanoFeatures.key_of(v), plume.model.profile.appearance_variation)
	# A cinder cone smokes less high than a stratovolcano, from a smaller mouth, and throws lower.
	var scale_h := clampf(v.h / REFERENCE_HEIGHT_M, 0.12, 1.4)
	plume.model.ceiling_m *= scale_h
	plume.model.umbrella_m *= scale_h
	plume.model.vent_radius = maxf(v.rc, 40.0)
	plume.model.slowdown_m *= scale_h
	plume.model.rise_speed *= sqrt(scale_h)
	plume.model.phase = float(v.seed) * 97.0
	plume.model.volcano_key = VolcanoFeatures.key_of(v)
	# The export gives no seed (all 0): the key, the same on every client, gives each volcano its own schedule.
	plume.model.volcano_seed = v.seed ^ int(plume.model.volcano_key.hash())
	plume.model.dormant = v.activity == "dormant"
	return plume


## The shared clock, in real seconds: the smoke does not follow a time-scaled or shifted sky.
static func clock() -> float:
	# The editor has no Globals (an autoload that is not @tool is a placeholder there): the call raised in
	# VolcanoPlume._ready and cut short the assembly of every chunk near a volcano.
	if Engine.is_editor_hint():
		return Time.get_ticks_msec() / 1000.0
	return (Globals.sim_time() - Globals.debug_time_offset) / Globals.time_scale + debug_time_shift


## The drawn volcano closest to the camera, for the tools.
static func nearest() -> VolcanoPlume:
	var best: VolcanoPlume = null
	for plume in _alive:
		if best == null or plume._dist < best._dist:
			best = plume
	return best


func _ready() -> void:
	var tok_head: int = ClientPerf.scope_begin()
	_alive.append(self)
	_planet = SurfaceProbe.planet_of(self)
	# No wind sampled here: the first frame that draws the plume does (_process). The weather's first sample in a new
	# place costs 100-265 ms, and a chunk of the Dying Mountain brought 50-90 volcanoes in at once: 3-13 s in one
	# frame of the intro, for smoke that is only drawn for the MAX_FULL nearest (2026-12-14).
	ClientPerf.scope_end("plume:head", tok_head)
	_a.resize(VolcanoPlumeModel.COUNT)
	_b.resize(VolcanoPlumeModel.COUNT)
	_c.resize(VolcanoPlumeModel.COUNT)
	# plume:* (debug_perf): where a volcano's first frame in the tree goes.
	var tok: int = ClientPerf.scope_begin()
	_mat.shader = load(SHADER_DIR + "plume.gdshader")
	AtmosphereRenderer.share_air(_mat)  # the air and the storm's dust between the eye and the smoke
	ClientPerf.scope_end("plume:shader", tok)
	tok = ClientPerf.scope_begin()
	_billow_texture().when_ready(_set_billow)
	ClientPerf.scope_end("plume:billow", tok)
	_mat.set_shader_parameter("box_center", BOX_CENTER)
	_mat.set_shader_parameter("sigma", model.sigma)
	_mat.set_shader_parameter("ash_dark", Vector3(0.075, 0.075, 0.08) * model.ash_brightness)
	_mat.set_shader_parameter("ash_light", Vector3(0.31, 0.30, 0.295) * model.ash_brightness)
	_mat.set_shader_parameter("ash_warm", Vector3(0.30, 0.22, 0.16) * model.ash_brightness)
	_mat.set_shader_parameter("cloud_tint", Vector3(0.55, 0.55, 0.57) * model.ash_brightness)
	var box := BoxMesh.new()
	box.size = BOX_SIZE
	_box = MeshInstance3D.new()
	_box.name = "Smoke"
	_box.mesh = box
	_box.material_override = _mat
	_box.position = BOX_CENTER
	_box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box.extra_cull_margin = 16384.0
	tok = ClientPerf.scope_begin()
	add_child(_box)
	ClientPerf.scope_end("plume:smoke", tok)
	tok = ClientPerf.scope_begin()
	stones = VolcanoStoneField.new(model, _relief, _impact_ground_albedo)
	stones.rebuild_on_jump = false
	var scale_h := clampf(volcano.h / REFERENCE_HEIGHT_M, 0.12, 1.4)
	stones.speed_scale = sqrt(scale_h)
	stones.throw_rate = scale_h
	stones.player_hit.connect(_on_player_hit)
	add_child(stones)
	ClientPerf.scope_end("plume:stones", tok)
	tok = ClientPerf.scope_begin()
	_mat.set_shader_parameter("vent_y", clampf(model.vent_radius, VENT_GLOW.LIGHT_MIN_Y_M, VENT_GLOW.LIGHT_MAX_Y_M))
	_mat.set_shader_parameter("lava_reach", clampf(model.vent_radius * 2.0, 400.0, 1200.0))
	# The vent over the planet's reference sphere: what the dust sea's heights are counted from (DustSea).
	var vent_alt := _origin.length() - data.radius
	_mat.set_shader_parameter("vent_alt_m", vent_alt)
	stones.trail_mat.set_shader_parameter("vent_alt_m", vent_alt)
	vent_glow = VENT_GLOW.new()
	vent_glow.setup(_relief, model.vent_radius, volcano.seed ^ int(model.volcano_key.hash()), vent_alt)
	add_child(vent_glow)
	ClientPerf.scope_end("plume:glow", tok)
	WATCH.joined(self)


func _exit_tree() -> void:
	_alive.erase(self)
	WATCH.left()
	_join_model(true)


## Joins the model's worker update when it is done (or now with [param wait]), then snapshots its puffs for
## the main thread. True when a new snapshot was taken.
func _join_model(wait: bool) -> bool:
	if _task < 0 or (not wait and not WorkerThreadPool.is_task_completed(_task)):
		return false
	PerfTasks.wait(_task, "volcano_plume")
	_task = -1
	# Copy on write: the next worker update writes its own buffers, these stay as they are.
	_snap_a = model.a
	_snap_b = model.b
	_snap_c = model.c
	_snap_active = model.active_indices.duplicate()
	return true


## The smoke's billows, made once on a worker (NoiseVolume: a NoiseTexture3D made its first image on the main
## thread at once, ~1 s with the stones' cracks).
static func _billow_texture() -> NoiseVolume:
	if _billow == null:
		var noise := FastNoiseLite.new()
		noise.noise_type = FastNoiseLite.TYPE_CELLULAR
		noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
		noise.frequency = 0.05
		noise.fractal_type = FastNoiseLite.FRACTAL_FBM
		noise.fractal_octaves = 3
		noise.fractal_gain = 0.5
		_billow = NoiseVolume.new(noise, Vector3i(96, 96, 96), true, true)
	return _billow


func _set_billow(tex: Texture3D) -> void:
	_mat.set_shader_parameter("billow_tex", tex)


## What the warm-up (Warmup.RUNTIME_SURFACES) starts while the menu shows: the noise volumes of the smoke and
## of the stones, made on workers, ready before the first volcano. To draw: the stones' impacts.
static func warm_surfaces() -> Array:
	_billow_texture()
	VolcanoStoneField.crack_texture()
	return VolcanoStoneField.warm_surfaces()


## The ground height in this node's frame at (x, z) of its tangent plane. Reads the same heights the
## terrain is built from: the client has no terrain collision to ask.
func _relief(x: float, z: float) -> float:
	var at := _origin + _ex * x + _ez * z
	var dir := at.normalized()
	var ground := dir * (data.radius + data.sample_height_for_direction(dir))
	return (ground - _origin).dot(_up)


## Height (m) over the ground of a point of this node's frame.
func height_over_ground(local: Vector3) -> float:
	return local.y - _relief(local.x, local.z)


## Convert the stone field's contact to a body-fixed direction, just as for the relief.
func _impact_ground_albedo(contact: Vector3) -> Color:
	return data.ground_albedo_at((_origin + basis * contact).normalized())


## volcano_watch.gd: this plume is one to draw again. If it was at rest, its vent cooled down while it rested.
func wake() -> void:
	if not is_processing():
		set_process(true)
		vent_glow.update((Time.get_ticks_usec() - _rest_usec) / 1e6, Vector3.ZERO, false, 0.0, 1.0)
	woken.emit()


func _process(delta: float) -> void:
	var fresh := _join_model(false)
	_wind_tick -= delta
	var viewport := get_viewport()
	var cam: Camera3D = viewport.get_camera_3d() if viewport != null else null
	if cam == null:
		stones.suspend()
		return
	var eye := to_local(cam.global_position)
	_dist = eye.length()
	if not drawn:
		_box.hide()
	stones.visible = drawn and _dist < STONES_VIEW_M
	if not stones.visible:
		stones.suspend()
	if not drawn:
		vent_glow.update(delta, eye, false, 0.0, 1.0)
		_model_elapsed = 1.0
		if _task < 0:  # else the next frames, until the worker's update is joined
			_rest_usec = Time.get_ticks_usec()
			set_process(false)
		return
	# The wind only for a drawn plume (its puffs, their ash fall and the stones' trails read it), twice a second: a
	# plume first drawn starts a steady history (VolcanoPlumeModel.sample_wind).
	if _wind_tick <= 0.0 and _task < 0:  # the wind history is the model's: never while a worker updates it
		_wind_tick = 0.5
		_update_wind(clock())
	var t := clock()
	_frame_no += 1
	_model_elapsed += delta
	_light_elapsed += delta
	# Actual time budgets, independent of monitor refresh/FPS. Sleeping volcanoes still wake at 5 Hz.
	var interval := 1.0 / 30.0 if _dist < 20000.0 else (1.0 / 15.0 if _dist < 80000.0 else 1.0 / 8.0)
	if _snap_active.is_empty() and model.activity(t) <= 0.0:
		interval = 0.2
	if (_model_elapsed >= interval or _relight > 12) and _task < 0:
		if _light_elapsed >= 0.1 or _relight > 12:
			_light()
			_light_elapsed = 0.0
		# Puffs and their lighting on a worker; drawn from the next frame that finds it done.
		_task = PerfTasks.add_claimable_task("volcano:plume", model.update.bind(t, _relight), "volcano plume")
		_relight = 12
		_model_elapsed = fmod(_model_elapsed, interval)
	var changed := fresh
	if changed:
		_update_smoke_bounds()
	var fwd: Vector3 = global_basis.inverse() * -cam.global_basis.z
	if changed or cam.fov != _last_fov or not eye.is_equal_approx(_last_eye) or not fwd.is_equal_approx(_last_forward):
		var shown := _compact(eye, fwd, cam.fov)
		_box.visible = shown > 0
		if shown > 0:
			_mat.set_shader_parameter("puff_a", _a)
			_mat.set_shader_parameter("puff_b", _b)
			_mat.set_shader_parameter("puff_c", _c)
			_mat.set_shader_parameter("puff_count", shown)
		_last_eye = eye
		_last_forward = fwd
		_last_fov = cam.fov
	_mat.set_shader_parameter("cam_local", eye)
	_mat.set_shader_parameter("sim_time", fmod(t, 50.0))
	var flicker := 0.8 + 0.2 * sin(fmod(t, 1000.0) * 9.0) * sin(fmod(t, 1000.0) * 3.7)
	var heat := clampf(model.eruption_activity(t), 0.0, 1.3)
	# An explosion's flash lights the underside of the plume too, and the lower plume from inside.
	var flashing := vent_glow.flash_level()
	_mat.set_shader_parameter("glow", heat * flicker + flashing)
	var tint := vent_glow.flash_color()
	_mat.set_shader_parameter("flash_inner", flashing * vent_glow.flash_plume_inner)
	_mat.set_shader_parameter("flash_tint", Vector3(tint.r, tint.g, tint.b))
	_mat.set_shader_parameter("flash_reach", model.ceiling_m * 0.5)
	vent_glow.update(delta, eye, true, heat, flicker)
	if stones.visible:
		_foot_check_at -= delta
		if not stones.has_live_stones(t):
			_on_foot = false
			_foot_check_at = 0.0
		elif _foot_check_at <= 0.0:
			_foot_check_at = 0.2
			_on_foot = eye.y - _relief(eye.x, eye.z) < ON_FOOT_M
		stones.update(t, eye, eye + Vector3.DOWN * EYE_M, _on_foot)


## Follow the actual smoke envelope so longer tails and taller plumes are never cut by the old box.
func _update_smoke_bounds() -> void:
	var low := Vector3.ZERO
	var high := Vector3.ZERO
	for i in _snap_active:
		if _snap_b[i].x <= 0.03:
			continue
		var puff := _snap_a[i]
		var centre := Vector3(puff.x, puff.y, puff.z)
		var radius := Vector3.ONE * puff.w
		low = low.min(centre - radius)
		high = high.max(centre + radius)
	# Quantization avoids rebuilding the simple box mesh for every small movement.
	low = (low / 2048.0).floor() * 2048.0 - Vector3.ONE * 512.0
	high = (high / 2048.0).ceil() * 2048.0 + Vector3.ONE * 512.0
	var box := _box.mesh as BoxMesh
	var size := high - low
	var centre := (high + low) * 0.5
	if not box.size.is_equal_approx(size):
		box.size = size
	if not _box.position.is_equal_approx(centre):
		_box.position = centre
		_mat.set_shader_parameter("box_center", centre)


func _update_wind(t: float) -> void:
	var local_wind := Vector3.ZERO
	if is_instance_valid(_planet):
		local_wind = global_basis.inverse() * _planet.wind_world_at(global_position)
	var multiplier := model.profile.wind_multiplier if model.profile != null else 1.6
	model.sample_wind(t, Vector2(local_wind.x, local_wind.z) * multiplier)
	if stones != null:
		stones.trail_mat.set_shader_parameter("wind", Vector3(model.wind.x, 0.0, model.wind.y) * 0.25)


## The clear day's [param sun] and [param sky] (the smoke's light units) as the storm's and the walls' dust
## around the eye leaves them ([param dust]: AtmosphereRenderer.dust_light_here): the beam dimmed by what the
## dust stops, the blue sky turned to the dust's diffuse glow, which the stopped sunlight feeds (a share of it:
## the rest goes back up or into the dust). They used to stay a clear day's, and the smoke stood bright and
## grey in a brown storm. Pure: [sun, sky].
static func through_dust(sun: Vector3, sky: Vector3, dust: Dictionary) -> Array:
	var beam: float = clampf(float(dust.get("beam", 1.0)), 0.0, 1.0)
	var overcast: float = clampf(float(dust.get("overcast", 0.0)), 0.0, 1.0)
	var hue: Vector3 = dust.get("hue", Vector3.ONE)
	var level: float = (sky.x + sky.y + sky.z) / 3.0 + (sun.x + sun.y + sun.z) / 3.0 * (1.0 - beam) * DUST_GLOW_SHARE
	return [sun * beam, sky.lerp(hue * level, overcast)]


## Sun and sky, in this frame: the star's real direction, and how much of it reaches here by now.
## At night every term goes to zero with the sun, like the ground's ambient (the sky, black at night):
## a floor here made the smoke a grey puff over a black landscape. Only the lava lights it then.
func _light() -> void:
	var to_star := Vector3.UP
	var scene: Node = NetworkOrchestrator.universe_scene
	var star: Node3D = scene.get_node_or_null("Star") as Node3D if scene != null else null
	if star != null:
		to_star = (star.global_position - global_position).normalized()
		to_star = (global_basis.inverse() * to_star).normalized()
	var day := smoothstep(-0.1, 0.18, to_star.y)
	var low := 1.0 - smoothstep(0.0, 0.35, to_star.y)
	var sun := Vector3(1.9, 1.8, 1.65).lerp(Vector3(2.1, 1.25, 0.7), low) * day
	var sky := Vector3(0.6, 0.66, 0.75) * day
	var lit: Array = through_dust(sun, sky, AtmosphereRenderer.dust_light_now())
	sun = lit[0]
	sky = lit[1]
	# By night the moons take the sun's place: the same directional light the terrain receives from
	# them (MoonLights), no ambient. No moon up, no light: the night stays black.
	var moon := _moonlight()
	var moon_color: Vector3 = moon[1]
	var light_dir := to_star
	var light_color := sun
	if day < 0.05 and moon_color.length_squared() > sun.length_squared():
		light_dir = moon[0]
		light_color = sun + moon_color
	model.sun_dir = light_dir
	stones.trail_mat.set_shader_parameter("smoke_color",
			Vector3(0.26, 0.25, 0.245) * (Vector3.ONE * day + moon_color / 1.9))
	_mat.set_shader_parameter("sun_dir", light_dir)
	_mat.set_shader_parameter("sun_color", light_color)
	_mat.set_shader_parameter("sky_color", sky)
	_mat.set_shader_parameter("ground_color", Vector3(0.3, 0.27, 0.25) * day)
	_mat.set_shader_parameter("lava_fill", lerpf(3.5, 0.7, day))
	# Once the sun no longer counts, the shader's one light probe looks toward the erupting vent instead
	# (a moonlit plume without an eruption keeps it toward the moon).
	var erupting := model.eruption_activity(clock()) > 0.02
	_mat.set_shader_parameter("vent_probe", day < 0.05 and (erupting or moon_color == Vector3.ZERO))
	# Drawn after the aerial pass that paints the dust sea: the smoke, the trails and the vent's glow fade
	# through the sea by themselves, as it is now.
	DustSea.light_material(_mat)
	DustSea.light_material(stones.trail_mat)
	vent_glow.sea()


## The moons' light here, summed: [direction toward it in this frame (the brightest wins), colour × energy
## in the plume's units]. Read from MoonLights' own lights, so it is what the terrain gets.
func _moonlight() -> Array:
	var color := Vector3.ZERO
	var dir := Vector3.ZERO
	for node in get_tree().get_nodes_in_group(MOON_LIGHT_GROUP):
		var light := node as DirectionalLight3D
		if light == null or not light.is_visible_in_tree() or light.light_energy <= 0.0:
			continue
		var c := light.light_color
		var part := Vector3(c.r, c.g, c.b) * light.light_energy * LIGHT_PER_ENERGY
		color += part
		# A directional light shines along -Z: its +Z points at the moon.
		dir += (global_basis.inverse() * light.global_basis.z).normalized() * (part.x + part.y + part.z)
	return [dir.normalized() if dir != Vector3.ZERO else Vector3.UP, color]


## Only the puffs that can touch the screen go to the shader: every pixel tests each one it receives.
func _compact(eye: Vector3, fwd: Vector3, fov_deg: float) -> int:
	# Half-angle of the corner of the screen, with a margin for the turn of the next frame.
	var half := deg_to_rad(fov_deg) * 0.5 * 1.95 + 0.05
	var n := 0
	for i in _snap_active:
		if _snap_b[i].x <= 0.03:
			continue
		var s: Vector4 = _snap_a[i]
		var to := Vector3(s.x, s.y, s.z) - eye
		var d := to.length()
		if d > s.w and acos(clampf(fwd.dot(to / d), -1.0, 1.0)) > half + asin(s.w / d):
			continue
		_a[n] = s
		_b[n] = _snap_b[i]
		_c[n] = _snap_c[i]
		n += 1
	return n


## Ash falling on a point of this frame: the summed density of the drawn puffs whose FALLOUT reaches it.
## Ash does not fall straight down from a puff: on its way down the wind carries it, so a puff's footprint
## lies downwind of it (fallout_weight). Only while an eruption throws ash, or did within ASH_SETTLE_S.
## For the ash fall, twice a second: one pass over the live puffs.
func ash_over(local: Vector3) -> float:
	var t := clock()
	if model.eruption_activity(t) <= 0.0 and model.eruption_activity(t - ASH_SETTLE_S) <= 0.0:
		return 0.0
	var ash := 0.0
	for i in _snap_active:
		ash += _snap_b[i].x * fallout_weight(_snap_a[i], local, model.wind, ASH_FALL_M_S)
	return ash


## How much (0..1) of the ash of puff [param puff] (centre xyz, radius w, this frame) lands on [param at]:
## the puff's disc moved downwind by what [param wind] (m/s, x/z, the plume's wind at its ceiling; half
## of it on average down the fall) carries the ash while it falls from the puff's height to [param at]'s at
## [param fall_m_s], widened by the turbulence on the way. 0 for a puff below. Pure.
static func fallout_weight(puff: Vector4, at: Vector3, wind: Vector2, fall_m_s: float) -> float:
	var drop := puff.y - at.y
	if drop <= 0.0:
		return 0.0
	var carried := wind * 0.5 * minf(drop / maxf(fall_m_s, 0.01), ASH_MAX_FALL_S)
	var footprint := Vector2(puff.x, puff.z) + carried
	var radius := maxf(puff.w + carried.length() * 0.15, 1.0)
	var off := Vector2(at.x, at.z).distance_to(footprint) / radius
	return 1.0 - smoothstep(0.5, 1.0, off)


func _on_player_hit(impact_speed: float, radius: float) -> void:
	hits_total += 1
	print("[Volcano] stone of %.1f m hit the player at %.0f m/s" % [radius, impact_speed])
