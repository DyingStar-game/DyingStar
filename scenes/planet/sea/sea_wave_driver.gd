class_name SeaWaveDriver
extends RefCounted
## Drives the level sea's waves for a PlanetTerrain (ocean step 3): reads Nova's body/sea_waves* settings, keeps
## one SeaWaves sea state from the wind over the camera's stretch of sea (SeaState: rebuilt when it changes), hands it to
## the sea's materials (near and far: they share sea_common's uniforms) — the Gerstner arrays (W1), the baked
## frames (W2, SeaFftNative on a worker thread), the GPU cascades (W3, SeaGpuFft) or the pictures of the whole surface
## worked out once a frame (W4, SeaSheet) — and moves the near displaced
## mesh (SeaNearPatch) with the camera. One instance per body with PlanetData.sea_surface; none elsewhere, so no
## other body draws, bakes or computes anything new.

const FFT_SCRIPT := "res://scenes/planet/sea/SeaFftNative.cs"
const SeaStateFade := preload("res://scenes/planet/sea/sea_state_fade.gd")

var technique := SeaWaves.NONE
var quality := 1
var near_mesh := true
var foam := true
var fetch_m := 200000.0
var chop := 0.8
var waves := SeaWaves.new()
## Ocean step 5 (Nova body/sea_shore, sea_swash, sea_shallow_waves, sea_fine_ripples, sea_sky_blur, sea_caustics):
## the shore of this sea state, and the sky table the sea mirrors.
var shore := SeaShore.new()
var shore_mode := 1
var swash := true
var shallow_waves := true
var fine_ripples := true
var sky_blur := true
var caustics := true
## Ocean step 6 (Nova body/sea_surf_irregular): the irregular surf, over the body's computed beach when it has one.
var surf_irregular := true
var sky_lut: SeaSkyLut
## The share of the statistical slopes the fine ripples draw where a pixel holds them (sea_common fine_ripple_share).
const FINE_RIPPLE_SHARE := 0.8
## What the bench reads: the last bake's time (ms, W2), the video memory the waves' textures take (bytes), the GPU
## simulation's last measured time (ms, W3), whether W2 / W3 could run.
var bake_ms := 0.0
var bake_fft_ms := 0.0
var texture_bytes := 0
var gpu_ms := 0.0
var status := ""

var _terrain: Node3D
var _data: PlanetData
var _patch: SeaNearPatch
var _wind := -1.0
var _dir := Vector3.ZERO
var _anchor := Vector3.ZERO
var _dirty := true
## The fetch the sea state was made for: fetch_m offshore, the open water around the camera in an arm of the sea or a bay (an
## ocean's waves there broke from shore to shore, in rings around its middle).
var _fetch := 0.0
## The stretch of sea the wind handed to update is that of (SeaState.cell_of); -1: seen from too high for one.
var cell := -1
## The Gerstner sea drawn (its uniforms), and the change to it under way (SeaStateFade; null: none).
var _shown: Dictionary = {}
var _fade: SeaStateFade
## The next sea state, made on a worker (_start_next): the task (-1: none).
var _next_task := -1
var _next: SeaState = null
var _fft: RefCounted
var _fft_script: Script
var _bake_task := -1
var _bake_result: Dictionary = {}
var _bake_mutex := Mutex.new()
var _disp_tex: Texture2DArray
var _deriv_tex: Texture2DArray
var _gpu: SeaGpuFft
var _sheet: SeaSheet
var _spray: SeaSpray
var _sheet_waves := {}   # the uniforms whose waves it draws
var _sheet_told := {}    # by material: what it was last told of the pictures
var _fft_uniforms: Dictionary = {}
## The sea seen from below (show_from_below), null while no eye is in it, and seconds until its numbers are read again from the sea's.
const BELOW_EVERY_S := 0.5
var _below: ShaderMaterial = null
var _below_due_s := 0.0
## What was last handed to each material for the near mesh (instance id -> [radius, quality]).
var _patch_sent: Dictionary = {}


func _init(terrain: Node3D, data: PlanetData) -> void:
	_terrain = terrain
	_data = data


## What the sea of a body is made with (SeaState.make), beside its wind and its open water: [param nova]'s settings, else the defaults.
static func settings_of(nova: NovaBody) -> Dictionary:
	var read := func(key: String) -> Variant: return nova.resolve(1, key) if nova != null else NovaSchema.default_of(key)
	return {"quality": int(read.call("body/sea_wave_quality")), "chop": float(read.call("body/sea_wave_chop")),
			"foam": bool(read.call("body/sea_foam")),
			"shore": int(read.call("body/sea_shore")), "irregular": bool(read.call("body/sea_surf_irregular")),
			"fetch": float(read.call("body/sea_fetch_km")) * 1000.0}


## Nova's settings (or the defaults without Nova): a new sea state at the next update.
func read_settings(nova: NovaBody) -> void:
	var made := settings_of(nova)
	var t := int(NovaSchema.default_of("body/sea_waves")) if nova == null else int(nova.resolve(1, "body/sea_waves"))
	var q: int = made.quality
	fetch_m = made.fetch
	chop = made.chop
	foam = made.foam
	shore_mode = made.shore
	surf_irregular = made.irregular
	if nova != null:
		near_mesh = bool(nova.resolve(1, "body/sea_near_mesh"))
		swash = bool(nova.resolve(1, "body/sea_swash"))
		shallow_waves = bool(nova.resolve(1, "body/sea_shallow_waves"))
		fine_ripples = bool(nova.resolve(1, "body/sea_fine_ripples"))
		sky_blur = bool(nova.resolve(1, "body/sea_sky_blur"))
		caustics = bool(nova.resolve(1, "body/sea_caustics"))
	if t != technique or q != quality:
		_release_fft()
	technique = t
	quality = q
	_dirty = true
	if _patch != null and _patch.quality != quality:
		_patch.queue_free()
		_patch = null


func _release_fft() -> void:
	# The materials first let go of the textures; the GPU ones are freed a few frames later, once no uniform set
	# drawn still holds them (freed at once, every sea draw failed: 23 450 errors, 7 fps, 2026-11-23).
	_apply({"sea_fft_disp": null, "sea_fft_deriv": null})
	if _gpu != null:
		_retired.append([_gpu, RETIRE_FRAMES])
		_gpu = null
	_let_go_of_sheet()
	_disp_tex = null
	_deriv_tex = null
	texture_bytes = 0


## GPU simulations let go of, freed after RETIRE_FRAMES frames.
const RETIRE_FRAMES := 4
var _retired: Array = []


func _free_retired() -> void:
	for k in range(_retired.size() - 1, -1, -1):
		_retired[k][1] -= 1
		if _retired[k][1] <= 0:
			_retired[k][0].free_resources()
			_retired.remove_at(k)


## Every frame (PlanetTerrain._process): the clock, the wind / anchor check, the bake's arrival, the near mesh.
func update(local_cam: Vector3, wind: float, wind_dir: Vector3, near_mat: Material, far_mat: Material,
		layers_mask: int, chunks_node: Node3D) -> void:
	_free_retired()
	_poll_next()
	var anchor := SeaWaves.anchor_for(local_cam if cell < 0 else SeaState.middle_of(cell))
	var fetch := _fetch_here()
	var moved := wind != _wind or wind_dir != _dir or fetch != _fetch
	if _dirty or (moved and _fade == null) or anchor != _anchor or _dir == Vector3.ZERO:
		# From one sea state to the next the waves are mixed over a few seconds; at once for new settings or another place.
		var smooth := not _dirty and _anchor != Vector3.ZERO and anchor.dot(_anchor) > 0.98
		_wind = wind
		_dir = wind_dir
		_anchor = anchor
		_fetch = fetch
		_dirty = false
		_rebuild(smooth)
	if _fade != null:
		_apply(_fade.at(Globals.reference_time()))
		if _fade.done:
			_fade = null
			_apply(_shown)
	_poll_bake()
	var mats: Array[ShaderMaterial] = []
	for m: Material in [near_mat, far_mat, _below]:
		if m is ShaderMaterial and not mats.has(m):
			mats.append(m)
	var now := Globals.reference_time()
	for m: ShaderMaterial in mats:
		m.set_shader_parameter(&"sea_wave_time", SeaWaves.time_of(now))
		if technique == SeaWaves.BAKED and not waves.cascades.is_empty():
			var ph := Vector4.ZERO
			for c in mini(4, waves.cascades.size()):
				ph[c] = fposmod(now, float(waves.cascades[c].loop_s)) / float(waves.cascades[c].loop_s)
			m.set_shader_parameter(&"sea_fft_phase", ph)
	if technique == SeaWaves.GPU and _gpu != null:
		_gpu.step(now)
		gpu_ms = _gpu.last_gpu_ms
	_follow_patch(local_cam, near_mat, mats, layers_mask, chunks_node)
	if technique == SeaWaves.SHEET:
		_draw_sheet(local_cam, now, mats)
	_update_shore(local_cam, now, mats)


## W4, every frame: the open sea's surface worked out round the camera (SeaSheet), where there is a sea in sight near enough to tell.
func _draw_sheet(local_cam: Vector3, now: float, mats: Array[ShaderMaterial]) -> void:
	if _sheet == null:
		_sheet = SeaSheet.new(quality)
		_sheet_told.clear()
	if not _sheet.works:
		push_warning("[SeaWaveDriver] SeaSheet cannot run here: Gerstner waves summed by the pixels instead")
		_let_go_of_sheet()
		technique = SeaWaves.GERSTNER
		_dirty = true
		return
	var told := {"sea_sheet_level": NO_PICTURES}
	var sea := _data.radius + _data.sea_level()
	var altitude := local_cam.length() - sea
	if _applied.has("sea_gw_nf") and altitude < SeaSheet.MAX_ALTITUDE_M \
			and (_patch == null or _patch.visible or altitude > SeaNearPatch.MAX_ALTITUDE_M):
		if not is_same(_applied, _sheet_waves):
			_sheet_waves = _applied
			_sheet.set_waves(_applied, waves.b1)
		var at := _patch.position if _patch != null and _patch.visible else local_cam.normalized() * sea
		if _patch != null and shallow_waves and shore_mode < 2 and _applied.has("shore_depth_table"):
			_patch.tell_bed(_sheet, _applied["shore_depth_table"])
		else:
			_sheet.no_bed()
		told = _sheet.step(at, altitude, waves, _applied, now)
		_blow_spray(at, altitude, told)
		if _sheet.ready:
			told.merge({"sea_sheet_slope": _sheet.slopes, "sea_sheet_foam": _sheet.foams, "sea_ripple_map": _sheet.ripples, "sea_lace": _sheet.lace})
	elif is_instance_valid(_spray):
		_spray.visible = false
	for m in mats:
		var last: Dictionary = _sheet_told.get_or_add(m.get_instance_id(), {})
		for k: String in told:
			if not last.has(k) or last[k] != told[k]:
				last[k] = told[k]
				m.set_shader_parameter(k, told[k])


## What the wind tears off the crests [param told] by the pictures, round the place [param at] under the eye.
func _blow_spray(at: Vector3, altitude: float, told: Dictionary) -> void:
	if _spray == null or not is_instance_valid(_spray):
		_spray = SeaSpray.new(quality)
		_terrain.add_child(_spray)
	_spray.follow(at, altitude, waves.b1, waves.wind_speed if foam else 0.0, _sheet, told, _data.surface_gravity)


const NO_PICTURES: PackedVector4Array = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]


func _let_go_of_sheet() -> void:
	if _sheet == null:
		return
	_apply({"sea_sheet_slope": null, "sea_sheet_foam": null, "sea_ripple_map": null, "sea_lace": null})
	if is_instance_valid(_spray):
		_spray.close()
	_spray = null
	_retired.append([_sheet, RETIRE_FRAMES])
	_sheet = null
	_sheet_waves = {}
	_sheet_told.clear()


## Ocean step 5, every frame: the shore's clock on the sea and on the ground, the sky table aimed under the camera.
func _update_shore(local_cam: Vector3, now: float, mats: Array[ShaderMaterial]) -> void:
	var t := SeaWaves.time_of(now, SeaShore.LOOP_S)
	var ground := _ground_material()
	if ground != null:
		ground.set_shader_parameter(&"shore_time", t)
	for m: ShaderMaterial in mats:
		m.set_shader_parameter(&"shore_time", t)
	if not sky_blur or not _terrain.is_inside_tree():
		return
	if sky_lut == null or not is_instance_valid(sky_lut):
		sky_lut = SeaSkyLut.new()
		sky_lut.name = "SeaSkyLut"
		_terrain.add_child(sky_lut)
		_sky_sent.clear()
	var cam := _terrain.get_viewport().get_camera_3d()
	if cam == null or local_cam.length_squared() < 1.0:
		return
	var up_local := local_cam.normalized()
	var sea_point := _terrain.global_transform * (up_local * (_data.radius + _data.sea_level()))
	var origin := sea_point - cam.global_position
	var up := (_terrain.global_basis * up_local).normalized()
	sky_lut.aim(origin, up)
	var near := mats[0] if not mats.is_empty() else null
	if near != null:
		var dust: Variant = near.get_shader_parameter(&"mirror_dust")
		sky_lut.raw_material.set_shader_parameter(&"lut_dust", int(dust) if dust != null else 1)
	for m: ShaderMaterial in mats:
		if not _sky_sent.has(m.get_instance_id()):
			_sky_sent[m.get_instance_id()] = true
			m.set_shader_parameter(&"sea_sky_lut", sky_lut.texture())
			m.set_shader_parameter(&"sea_sky_lut_range", SeaSkyLut.RANGE_M)
		m.set_shader_parameter(&"sea_sky_lut_origin", origin)
		m.set_shader_parameter(&"sea_sky_lut_up", up)


## The materials that were handed the sky table (instance id -> true).
var _sky_sent: Dictionary = {}


## The ground material of the body (Nova's), which draws the wet sand behind the swash; null without Nova.
func _ground_material() -> ShaderMaterial:
	if _data == null or _data.nova_relief == null:
		return null
	return _data.nova_relief.material


func _follow_patch(local_cam: Vector3, near_mat: Material, mats: Array[ShaderMaterial], layers_mask: int,
		chunks_node: Node3D) -> void:
	var want := near_mesh and technique != SeaWaves.NONE and near_mat != null
	if _patch != null and not is_instance_valid(_patch):
		_patch = null  # freed with the chunks' node
	if want and _patch == null and chunks_node != null:
		_patch = SeaNearPatch.new()
		_patch.name = "SeaNearPatch"
		_patch.setup(_data, quality)
		chunks_node.add_child(_patch)
	if _patch == null:
		for m: ShaderMaterial in mats:
			m.set_shader_parameter(&"sea_patch_radius", 0.0)
		return
	if not want:
		_patch.visible = false
	else:
		_patch.follow(local_cam, _anchor, waves.b1, waves.b2, near_mat, layers_mask)
		# Ocean step 6b: the star's direction, an instance uniform the chunks' sea gets from PlanetTerrain and the near
		# mesh never got (zero): its sun under the water was a grazing one (the light's path down five times too long,
		# the water too dark and green) and its caustics never lit (the sun's height was 0).
		var star: Variant = _terrain.get("_star_dir_world")
		if star is Vector3:
			_patch.set_instance_shader_parameter(&"star_dir_world", star)
	var radius := _patch.radius_m if _patch.visible else 0.0
	for m: ShaderMaterial in mats:
		m.set_shader_parameter(&"shore_ref_slope", _patch.shore_slope)
		var key := [radius, _patch.quality]
		if _patch_sent.get(m.get_instance_id()) == key:
			continue
		_patch_sent[m.get_instance_id()] = key
		m.set_shader_parameter(&"sea_patch_radius", radius)
		m.set_shader_parameter(&"sea_patch_grid", SeaNearPatch.GRID[_patch.quality])
		m.set_shader_parameter(&"sea_patch_finest", SeaNearPatch.FINEST_M[_patch.quality])


## The surface seen from below too, while the eye is in the water (UnderwaterView, every frame): [param water], how that water looks
## (water_inside.gdshaderinc); empty: no more.
func show_from_below(water: Dictionary) -> void:
	if water.is_empty() or _patch == null or not is_instance_valid(_patch):
		_below = null
		if is_instance_valid(_patch):
			_patch.show_below(null)
		return
	var above := _data.sea_surface_material(false) as ShaderMaterial
	if _below == null:
		_below = ShaderMaterial.new()
		_below.shader = load("res://assets/_universe/environment/terrain/sea_underside.gdshader")
		_below_due_s = 0.0
	# The sea's own numbers: some come from elsewhere than here (the terrain, the air), slowly.
	_below_due_s -= _terrain.get_process_delta_time()
	if _below_due_s <= 0.0:
		_below_due_s = BELOW_EVERY_S
		for u: Dictionary in _below.shader.get_shader_uniform_list():
			var value: Variant = above.get_shader_parameter(u["name"])
			if value != null:
				_below.set_shader_parameter(u["name"], value)
	_below.set_shader_parameter(&"sea_time", above.get_shader_parameter(&"sea_time"))
	for k: StringName in water:
		_below.set_shader_parameter(k, water[k])
	_patch.show_below(_below)


## The near mesh, for the bench (null when there is none).
func patch() -> SeaNearPatch:
	return _patch


## The open water the waves here were raised over (m), at most [member fetch_m].
func _fetch_here() -> float:
	if cell < 0:
		return fetch_m
	return SeaState.fetch_of(_data, cell, fetch_m) if SeaState.knows(_data, cell) else maxf(_fetch, SeaState.LEAST_FETCH_M)


## [param u], a Gerstner sea's uniforms, drawn at once or ([param smooth]) in place of the one drawn little by little.
func _show(u: Dictionary, smooth: bool) -> void:
	var before := _shown
	_shown = u.duplicate()  # _rebuild empties its own at the next state
	_fade = null
	if smooth and SeaWaves.sums_waves(u["sea_waves"]) and SeaWaves.sums_waves(before.get("sea_waves", SeaWaves.NONE)):
		var now := Globals.reference_time()
		_fade = SeaStateFade.new(before, u, maxf(now, SeaState.begins(SeaState.slot_of(now))))
	else:
		_apply(u)


func _rebuild(smooth := false) -> void:
	var made := smooth and _next_task < 0 and _next != null  # by _poll_next: the waves and the shore are those of this state
	if not made:
		_drop_next()
		if smooth and SeaWaves.sums_waves(technique) and not _shown.is_empty():
			_start_next()
			return
	var t := technique
	if (t == SeaWaves.BAKED or t == SeaWaves.GPU) and not _fft_ready():
		status = "FFT indisponible (assemblage C# absent ou ancien) : Gerstner à la place"
		t = SeaWaves.GERSTNER
	if not made:
		waves.configure(t, quality, _wind, _dir, _anchor, _fetch, chop, 1)
	_fft_uniforms.clear()
	var u := {"sea_waves": t, "sea_wave_b1": waves.b1, "sea_wave_b2": waves.b2, "sea_wave_hs": maxf(waves.total_hs(), 1e-3),
			"sea_whitecap": SeaWaves.foam_coverage(_wind) if foam else 0.0}
	# Ocean step 5: the shore of this sea state (sea and ground alike), and the near-shore optics switches. Step 6: the
	# irregular surf, over the computed beach (PlanetData.shore_profile) when the body has one.
	if not made:
		shore.irregular = surf_irregular
		shore.beach_k = _data.shore_constants() if _data.shore_on() else PackedFloat64Array()
		shore.configure(waves, shore_mode if t != SeaWaves.NONE else 0)
	var su := shore_uniforms(t)
	for k: String in su:
		u[k] = su[k]
	u["fine_ripple_share"] = FINE_RIPPLE_SHARE if fine_ripples and t != SeaWaves.SHEET else 0.0  # the pictures hold them already
	u["sea_sky_blur"] = 1 if sky_blur else 0
	u["caustics_on"] = 1 if caustics else 0
	var om := Vector4.ONE
	for c in mini(4, waves.cascades.size()):
		om[c] = waves.cascade_omega(c)
	u["sea_fft_omega"] = om
	var g := waves.gerstner_uniforms()
	for k: String in g:
		u[k] = g[k]
	var energy := 0.0
	for w: Dictionary in waves.waves:
		energy += float(w.a) * float(w.a)
	u["sea_gw_energy"] = maxf(energy, 1e-12)
	if made:
		u["sea_foam_jacobian"] = _next.foam
	else:
		u["sea_foam_jacobian"] = waves.foam_jacobian() if foam and SeaWaves.sums_waves(t) else -1.0
	_fft_uniforms = u
	if t == SeaWaves.BAKED or t == SeaWaves.GPU:
		_shown = {}
		_fade = null
	if t == SeaWaves.BAKED:
		_start_bake()
	elif t == SeaWaves.GPU:
		_start_gpu()
	else:
		_show(u, smooth)


func _fft_ready() -> bool:
	if _fft_script == null:
		_fft_script = NativeScript.load_usable(FFT_SCRIPT, ["Configure", "H0", "Bake", "HeightAt", "FitFoamFor"])
	return _fft_script != null


func _new_fft() -> RefCounted:
	var fft: RefCounted = _fft_script.new()
	var arr := waves.cascade_arrays()
	fft.Configure(waves.wind_speed, waves.fetch_m, waves.chop, waves.omega_peak, waves.alpha, waves.seed,
			waves.b1, waves.b2, waves.anchor, arr.m, arr.bands)
	return fft


## The shore's uniforms for technique [param t] (sea_shore.gdshaderinc): what the ground reads too.
func shore_uniforms(t: int) -> Dictionary:
	var su := shore.uniforms()
	var on := t != SeaWaves.NONE
	su["shore_mode"] = shore_mode if on else 0
	su["shore_swash"] = 1 if swash and on and shore_mode > 0 else 0
	su["shore_shallow"] = 1 if shallow_waves else 0
	return su


## The waves the materials draw: the last uniforms applied that had some.
var _applied := {}


## The materials of the moment: the uniforms of this sea state (and the shore's on the ground).
func _apply(u: Dictionary) -> void:
	if u.has("sea_gw_nf"):
		_applied = u
	for far: bool in [false, true]:
		var m := _data.sea_surface_material(far) as ShaderMaterial
		if m == null:
			continue
		for k: String in u:
			m.set_shader_parameter(k, u[k])
		# The swash's shell only on a material that reads the depth buffer (technique A says so in its code).
		m.set_shader_parameter(&"shore_shell", 1 if m.shader != null and m.shader.code.contains("SEA_SHELL_OK") else 0)
	if _below != null:
		for k: String in u:
			_below.set_shader_parameter(k, u[k])
	_tell_water(u)
	var ground := _ground_material()
	if ground != null:
		for k: String in u:
			if k.begins_with("shore_"):
				ground.set_shader_parameter(k, u[k])


## What floats here floats on the waves drawn (PlanetWater); on none where they are not Gerstner's.
func _tell_water(u: Dictionary) -> void:
	var water := PlanetWater.of(_terrain) if _terrain.is_inside_tree() else null
	if water == null:
		return
	if u.has("sea_gw_nf"):
		water.show(u, shore)


# --- W2 ---------------------------------------------------------------------------------------------------

func _start_bake() -> void:
	if _bake_task >= 0:
		_dirty = true  # one bake at a time: the next update starts the one for the new state
		return
	var fft := _new_fft()
	var size: int = SeaWaves.BAKED_SIZE[quality]
	var frames: int = SeaWaves.BAKED_FRAMES[quality]
	_bake_task = PerfTasks.add_task("sea_wave_driver", func() -> void:
		var out: Dictionary = fft.Bake(size, frames)
		_bake_mutex.lock()
		_bake_result = {"out": out, "fft": fft, "size": size, "frames": frames}
		_bake_mutex.unlock())


func _poll_bake() -> void:
	if _bake_task < 0 or not WorkerThreadPool.is_task_completed(_bake_task):
		return
	PerfTasks.wait(_bake_task, "sea_wave_driver")
	_bake_task = -1
	_bake_mutex.lock()
	var r := _bake_result
	_bake_result = {}
	_bake_mutex.unlock()
	if r.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var out: Dictionary = r.out
	_fft = r.fft
	_disp_tex = Texture2DArray.new()
	_disp_tex.create_from_images(out.disp)
	_deriv_tex = Texture2DArray.new()
	_deriv_tex.create_from_images(out.deriv)
	var size: int = r.size
	var layers: int = (out.disp as Array).size()
	texture_bytes = int(2.0 * layers * size * size * 8 * 4.0 / 3.0)
	bake_fft_ms = float(out.fft_ms)
	bake_ms = float(out.ms) + (Time.get_ticks_usec() - t0) / 1000.0
	var u := _fft_uniforms.duplicate()
	u["sea_fft_disp"] = _disp_tex
	u["sea_fft_deriv"] = _deriv_tex
	u["sea_fft_frames"] = int(r.frames)
	_add_fft_stats(u, _fft, size)
	u["sea_foam_jacobian"] = float(_fft.FoamJacobian()) if foam else -1.0
	_apply(u)


func _add_fft_stats(u: Dictionary, fft: RefCounted, size: int) -> void:
	var var2: PackedFloat64Array = fft.BandVariance()
	var hs: PackedFloat64Array = fft.SignificantHeight()
	var kept: PackedFloat64Array = fft.Kept()
	var m1 := PackedVector3Array()
	var m2 := PackedVector3Array()
	var band := PackedVector4Array()
	var keep := PackedVector4Array()
	for c in waves.cascades.size():
		var cas: Dictionary = waves.cascades[c]
		m1.append(cas.m1)
		m2.append(cas.m2)
		band.append(Vector4(float(cas.size_m) / size, var2[c * 2], var2[c * 2 + 1], hs[c]))
		keep.append(Vector4(kept[c * 4], kept[c * 4 + 1], kept[c * 4 + 2], kept[c * 4 + 3]))
	u["sea_fft_m1"] = m1
	u["sea_fft_m2"] = m2
	u["sea_fft_band"] = band
	u["sea_fft_kept"] = keep


## W2's water height at planet-local [param p] (the baked frames, as the GPU samples them); NAN before the bake.
func baked_height_at(p: Vector3, t: float) -> float:
	if _fft == null or technique != SeaWaves.BAKED:
		return NAN
	return float(_fft.HeightAt(p, t, 4))


# --- W3 ---------------------------------------------------------------------------------------------------

func _start_gpu() -> void:
	var t0 := Time.get_ticks_usec()
	var size: int = SeaWaves.GPU_SIZE[quality]
	var fft := _new_fft()
	var h0: Dictionary = fft.H0(size, SeaWaves.LOOP_S)
	if _gpu == null or _gpu.size != size:
		if _gpu != null:
			_apply({"sea_fft_disp": null, "sea_fft_deriv": null})
			_retired.append([_gpu, RETIRE_FRAMES])
		_gpu = SeaGpuFft.new()
		if not _gpu.setup(size, SeaWaves.CASCADE_DIV.size()):
			status = "FFT GPU indisponible : " + _gpu.error
			_gpu = null
			technique = SeaWaves.GERSTNER
			_dirty = true
			return
	_gpu.upload(h0.h0, h0.kvec, waves.chop)
	_fft = fft
	var u := _fft_uniforms.duplicate()
	u["sea_fft_disp"] = _gpu.disp_texture
	u["sea_fft_deriv"] = _gpu.deriv_texture
	u["sea_fft_frames"] = 1
	u["sea_fft_phase"] = Vector4.ZERO
	_add_fft_stats(u, fft, size)
	u["sea_foam_jacobian"] = float(fft.FitFoamFor(mini(size, 128), SeaWaves.LOOP_S)) if foam else -1.0
	texture_bytes = _gpu.bytes
	bake_ms = (Time.get_ticks_usec() - t0) / 1000.0
	_apply(u)


# --- foam -------------------------------------------------------------------------------------------------

## The next sea state worked out on a worker: its waves, its shore and its foam's threshold held the picture 12 to 34 ms, each
## time the wind or the open water changed the sea. The sea drawn stays until then (_poll_next).
func _start_next() -> void:
	_next = SeaState.new()
	_next.wind = _wind
	_next.dir = _dir
	_next.anchor = _anchor
	_next.fetch = _fetch
	_next_task = PerfTasks.add_task("sea_wave_driver",
			_next.make.bind(_data, {"technique": technique, "quality": quality, "chop": chop, "shore": shore_mode,
			"irregular": surf_irregular, "foam": foam}))


## The next sea has come: it takes the place of the one drawn, little by little.
func _poll_next() -> void:
	if _next_task < 0 or not WorkerThreadPool.is_task_completed(_next_task):
		return
	PerfTasks.wait(_next_task, "sea_wave_driver")
	_next_task = -1
	waves = _next.waves
	shore = _next.shore
	_rebuild(true)
	_next = null


## Lets go of the sea under way on a worker, once it is over.
func _drop_next() -> void:
	if _next_task >= 0:
		PerfTasks.wait(_next_task, "sea_wave_driver")
	_next_task = -1
	_next = null


func shutdown() -> void:
	_drop_next()
	if _bake_task >= 0:
		PerfTasks.wait(_bake_task, "sea_wave_driver")
		_bake_task = -1
	_release_fft()
	var ground := _ground_material()
	if ground != null:
		ground.set_shader_parameter(&"shore_swash", 0)
		ground.set_shader_parameter(&"shore_mode", 0)
	if sky_lut != null and is_instance_valid(sky_lut):
		sky_lut.queue_free()
	sky_lut = null
	for r: Array in _retired:
		r[0].free_resources()
	_retired.clear()
	if _patch != null and is_instance_valid(_patch):
		_patch.queue_free()
	_patch = null
