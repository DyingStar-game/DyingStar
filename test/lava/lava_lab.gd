extends Node3D
## Offline laboratory. Launcher stages these exact sources in an ignored,
## minimal Godot project, avoiding multiplayer/C# and global game autoloads.

const Solver = preload("res://scenes/planet/lava/viscous_lava_solver.gd")
const Smoke = preload("res://scenes/planet/lava/lava_edge_smoke.gd")
const Surface = preload("res://scenes/planet/lava/viscous_lava_surface.gd")
const LAVA_SHADER = preload("res://assets/_universe/environment/terrain/viscous_lava.gdshader")
const GROUND_SHADER = preload("res://assets/_universe/environment/terrain/viscous_lava_ground.gdshader")
const BASALT_SHADER = preload("res://test/lava/basalt.gdshader")
const DT := 0.1
const MAX_STEPS_PER_FRAME := 8

var sim := Solver.new()
var surface := Surface.new()
var smoke: MultiMeshInstance3D
var _smoke_times: Array[float] = []
var terrain_node: MeshInstance3D
var lava_node: MeshInstance3D
var material: ShaderMaterial
var camera: Camera3D
var stats_label: Label
var status_label: Label
var pause_button: Button
var source_button: CheckButton
var terrain_choice: OptionButton
var quality_choice: OptionButton
var preset_choice: OptionButton
var viscosity_slider: HSlider
var temp_slider: HSlider
var rate_slider: HSlider
var clock_choice: OptionButton
var smoke_toggle: CheckButton
var source_on := true
var paused := false
var time_scale := 4.0
var source_rate := 4.0
var source_temperature := 1150.0
var nx := 32
var nz := 48
var spacing := 2.25
var terrain_kind := 0
var orbit := Vector2(0.68, 0.76)
var distance := 108.0
var target := Vector3(35, 0, 51)
var _accumulator := 0.0
var _hud_clock := 0.0
var _wall_clock := 0.0
var _step_times: Array[float] = []
var _upload_times: Array[float] = []
var _frame_times: Array[float] = []
var _visual_frames := 0
var _interpolated_frames := 0
var _initial_mesh_builds := 0
var _budget_frames := 0
var _capture_path := ""
var _capture_at := 0.0
var _capture_started := false
var _source_off_at := 0.0
## --gpu-bench: at --capture-at, the lava's GPU cost instead of a capture (see _gpu_bench).
var _gpu_bench_wanted := false
var _ground_overlay: ShaderMaterial
## Deterministic captures (to compare two shader versions pixel for pixel): the simulation stops at this tick
## (--stop-at-tick), its source at that one (--source-off-tick), and the shaders' TIME is frozen (--frozen-time).
var _stop_tick := 0
var _source_off_tick := 0
## Wall-clock times (s) at which the source is switched over, after _source_off_at (--source-toggle-at).
var _source_toggles := PackedFloat64Array()
## Render-test camera presets (--camera=…): target x, z, distance (m), yaw, pitch (rad).
const CAMERA_PRESETS := {
	"near": [37.0, 22.0, 5.0, 0.68, 0.55],
	"mid": [36.0, 28.0, 22.0, 0.68, 0.62],
	"far": [35.0, 51.0, 108.0, 0.68, 0.76],
}


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color("131922"))
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("171e29")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("a0b0c2")
	environment.ambient_light_energy = 0.65
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	world.environment = environment
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
	sun.light_color = Color("ffddba")
	sun.light_energy = 1.5
	sun.shadow_enabled = true
	add_child(sun)
	camera = Camera3D.new()
	camera.fov = 49.0
	camera.far = 600.0
	add_child(camera)
	terrain_node = MeshInstance3D.new()
	add_child(terrain_node)
	lava_node = MeshInstance3D.new()
	lava_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material = Surface.detail_material(LAVA_SHADER)
	lava_node.material_override = material
	add_child(lava_node)
	smoke = Smoke.new()
	add_child(smoke)
	_build_ui()
	_reset()
	_setup_render_test(OS.get_cmdline_user_args())
	for argument in OS.get_cmdline_user_args():
		if argument == "--no-smoke":
			smoke_toggle.button_pressed = false
		if argument.begins_with("--capture="):
			_capture_path = argument.trim_prefix("--capture=")
			_capture_at = 12.0
		if argument.begins_with("--capture-at="):
			_capture_at = float(argument.trim_prefix("--capture-at="))
		_render_test_argument(argument)
	_update_camera()


## Options that change the materials, applied before the others: --frozen-time=<s> (TIME replaced by that
## value, in copies of the shaders), --drape (the lava drawn as the ground overlay of the terrain, as on a
## planet's chunks, instead of the field mesh) and --both (mesh and overlay together, as on a planet).
func _setup_render_test(arguments: PackedStringArray) -> void:
	var lava_shader: Shader = LAVA_SHADER
	var ground_shader: Shader = GROUND_SHADER
	for argument in arguments:
		if argument.begins_with("--frozen-time="):
			# The window manager sizes the window as it likes: render at a fixed size, stretched to the window.
			get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
			get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
			get_window().content_scale_size = Vector2i(1440, 900)
			var at := float(argument.trim_prefix("--frozen-time="))
			lava_shader = _frozen(LAVA_SHADER, at)
			ground_shader = _frozen(GROUND_SHADER, at)
	if lava_shader != LAVA_SHADER:
		material = Surface.detail_material(lava_shader)
		lava_node.material_override = material
		surface.add_material(material, sim.cell_m)
	if "--drape" in arguments or "--both" in arguments:
		_ground_overlay = Surface.detail_material(ground_shader)
		surface.add_material(_ground_overlay, sim.cell_m)
		terrain_node.material_overlay = _ground_overlay
		lava_node.visible = "--both" in arguments  # --both: the mesh and the overlay, as on a planet


## A copy of [param shader] whose TIME is [param at] seconds.
static func _frozen(shader: Shader, at: float) -> Shader:
	var copy := Shader.new()
	var code := shader.code.replace("TIME,", "frozen_time,")
	code = code.replace("shader_type spatial;", "shader_type spatial;\nconst float frozen_time = %.3f;" % at)
	copy.code = code
	return copy


## Sets a shader parameter on the field's material and on the ground overlay when there is one.
func _lava_parameter(uniform: String, value: Variant) -> void:
	material.set_shader_parameter(uniform, value)
	if _ground_overlay != null:
		_ground_overlay.set_shader_parameter(uniform, value)


## Render-test options: --camera=near|mid|far, --view=x,z,distance,yaw,pitch, --lava-detail=0..3,
## --lava-param=<uniform>=<number>, --source-off-at=<s of wall clock>, --time-scale=<x>, --cleanup, --no-hud,
## --source-toggle-at=<s>,<s>... (the source switched over at each time), --stop-at-tick=<n>, --source-off-tick=<n>.
func _render_test_argument(argument: String) -> void:
	var view := PackedFloat64Array()
	if argument.begins_with("--camera="):
		view = PackedFloat64Array(CAMERA_PRESETS.get(argument.trim_prefix("--camera="), []))
	elif argument.begins_with("--view="):
		view = argument.trim_prefix("--view=").split_floats(",")
	elif argument.begins_with("--lava-detail="):
		_lava_parameter("detail_mode", int(argument.trim_prefix("--lava-detail=")))
	elif argument.begins_with("--lava-param="):
		var pair := argument.trim_prefix("--lava-param=").split("=")
		_lava_parameter(pair[0], float(pair[1]))
	elif argument.begins_with("--stop-at-tick="):
		_stop_tick = int(argument.trim_prefix("--stop-at-tick="))
	elif argument.begins_with("--source-off-tick="):
		_source_off_tick = int(argument.trim_prefix("--source-off-tick="))
	elif argument.begins_with("--source-off-at="):
		_source_off_at = float(argument.trim_prefix("--source-off-at="))
	elif argument.begins_with("--source-toggle-at="):
		_source_toggles = argument.trim_prefix("--source-toggle-at=").split_floats(",")
	elif argument.begins_with("--time-scale="):
		time_scale = float(argument.trim_prefix("--time-scale="))
	elif argument == "--gpu-bench":
		_gpu_bench_wanted = true
	elif argument == "--cleanup":
		# As on a planet: 2 min after the source stops, lava under 850 °C fades out over 3 min (sim time).
		sim.cleanup_enabled = true
	elif argument == "--no-hud":
		for child in get_children():
			if child is CanvasLayer:
				child.visible = false
	if view.size() == 5:
		target = Vector3(view[0], _bed_at(view[0], view[1]) + 1.0, view[1])
		distance = view[2]
		orbit = Vector2(view[3], view[4])


func _bed_at(x: float, z: float) -> float:
	var center := 35.0 + sin(z * 0.065) * 7.0
	var bank := pow(absf(x - center) / 19.0, 2.0) * 5.0
	var slope := 13.0 - z * 0.18
	var rough := sin(x * 0.47 + z * 0.17) * cos(z * 0.39) * 0.24
	if terrain_kind == 1:
		# Basin bounded by a sill: lava must fill it before overflowing.
		slope += 4.5 * exp(-pow((z - 66.0) / 5.0, 2.0))
	elif terrain_kind == 2:
		# Continuous ridge across the channel; no carving through it.
		slope += 7.0 * exp(-pow((z - 48.0) / 2.5, 2.0))
	else:
		# An island divides the advancing front into two lobes.
		bank += 6.0 * exp(-pow((x - 35.0) / 5.0, 2.0) - pow((z - 47.0) / 9.0, 2.0))
	return slope + bank + rough


func _reset() -> void:
	var bed := PackedFloat64Array()
	bed.resize(nx * nz)
	for z in nz:
		for x in nx:
			bed[z * nx + x] = _bed_at(x * spacing, z * spacing)
	sim.configure(nx, nz, spacing, bed)
	_accumulator = 0.0
	_budget_frames = 0
	_step_times.clear()
	_upload_times.clear()
	_smoke_times.clear()
	smoke.reset()
	_frame_times.clear()
	_visual_frames = 0
	_interpolated_frames = 0
	# A small initial discharge makes the vent visible immediately; accounted
	# for in injected_m3. The remaining evolution is the actual solver.
	sim.inject_disc(Vector2(37.0, 9.0), 3.0, 24.0, source_temperature)
	_build_terrain()
	_build_lava_surface()
	_update_camera()
	_update_hud()


func _build_terrain() -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for z in nz:
		for x in nx:
			var px := x * spacing
			var pz := z * spacing
			vertices.append(Vector3(px, sim.bed[z * nx + x], pz))
			normals.append(Vector3(_bed_at(px - 0.25, pz) - _bed_at(px + 0.25, pz), 0.5,
				_bed_at(px, pz - 0.25) - _bed_at(px, pz + 0.25)).normalized())
			var variation := 0.60 + 0.3 * sin(px * 1.27 + pz * 0.33) * cos(pz * 0.8)
			colors.append(Color(0.16, 0.17, 0.18) * variation)
	for z in nz - 1:
		for x in nx - 1:
			var i := z * nx + x
			indices.append_array(PackedInt32Array([i, i + 1, i + nx, i + 1, i + nx + 1, i + nx]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	terrain_node.mesh = mesh
	var rock := ShaderMaterial.new()
	rock.shader = BASALT_SHADER
	terrain_node.material_override = rock


func _build_lava_surface() -> void:
	surface.configure(sim, material)
	lava_node.mesh = surface.mesh
	lava_node.custom_aabb = surface.bounds
	_initial_mesh_builds = surface.mesh_builds


func _process(delta: float) -> void:
	_wall_clock += delta
	_frame_times.append(delta * 1000.0)
	if _frame_times.size() > 1200:
		_frame_times.pop_front()
	if not paused:
		_accumulator += delta * time_scale # Never discard authoritative ticks to meet a render budget.
		var steps := 0
		var frame_start := Time.get_ticks_usec()
		while _accumulator >= DT and steps < MAX_STEPS_PER_FRAME:
			var start := Time.get_ticks_usec()
			var commands := PackedInt64Array()
			if _source_off_tick > 0 and sim.tick + 1 > _source_off_tick and source_on:
				source_button.button_pressed = false
				source_on = false
			if source_on and source_rate > 0.0:
				commands = sim.disc_commands(37000, 9000, 3000, roundi(source_rate * 100.0), roundi(source_temperature * 10.0))
			if not sim.advance_tick(sim.tick + 1, commands):
				paused = true
				push_error("Lava tick rejected: source capacity or invalid canonical command")
				break
			_step_times.append((Time.get_ticks_usec() - start) / 1000.0)
			if _step_times.size() > 480:
				_step_times.pop_front()
			var upload_start := Time.get_ticks_usec()
			surface.publish(sim, DT, true)
			lava_node.custom_aabb = surface.bounds
			_upload_times.append((Time.get_ticks_usec() - upload_start) / 1000.0)
			if _upload_times.size() > 480:
				_upload_times.pop_front()
			_accumulator -= DT
			steps += 1
			if _stop_tick > 0 and sim.tick >= _stop_tick:
				paused = true
				_accumulator = DT  # shown at its own tick (interpolation 1)
				break
			if Time.get_ticks_usec() - frame_start > 6000:
				_budget_frames += 1
				break
		var alpha := clampf(_accumulator / DT, 0.0, 1.0)
		surface.set_interpolation(alpha)
		var smoke_start := Time.get_ticks_usec()
		smoke.advance(delta, sim)
		_smoke_times.append((Time.get_ticks_usec() - smoke_start) / 1000.0)
		if _smoke_times.size() > 1200:
			_smoke_times.pop_front()
		_visual_frames += 1
		if surface.publications > 0 and alpha > 0.001 and alpha < 0.999:
			_interpolated_frames += 1
	_hud_clock += delta
	if _hud_clock > 0.4:
		_hud_clock = 0.0
		_update_hud()
	if _source_off_at > 0.0 and _wall_clock >= _source_off_at and source_on:
		source_button.button_pressed = false
		source_on = false
		_source_off_at = 0.0
	if not _source_toggles.is_empty() and _wall_clock >= _source_toggles[0]:
		_source_toggles.remove_at(0)
		source_button.button_pressed = not source_on
		source_on = source_button.button_pressed
	if _ground_overlay != null:
		_ground_overlay.set_shader_parameter("patch_from_view",
			lava_node.global_transform.affine_inverse() * camera.global_transform)
	if _capture_at > 0.0 and _wall_clock >= _capture_at and not _capture_started:
		_capture_started = true
		if _gpu_bench_wanted:
			_gpu_bench()
		else:
			_capture()


## GPU time (ms) of the whole frame, averaged over [param frames] frames after [param warm] (vsync off).
func _gpu_ms(warm: int = 30, frames: int = 150) -> float:
	var rid := get_viewport().get_viewport_rid()
	for n in warm:
		await RenderingServer.frame_post_draw
	var total := 0.0
	for n in frames:
		await RenderingServer.frame_post_draw
		total += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	return total / frames


## The lava's GPU cost on the current view: the frame with the lava minus without, for the field mesh and for
## the ground overlay (the drape a planet's terrain chunks draw), procedural (detail 0) and close look (3). The
## simulation is paused, the sequence run twice (noise ±10-20 %).
func _gpu_bench() -> void:
	paused = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	smoke.visible = false
	if _ground_overlay == null:
		_ground_overlay = Surface.detail_material(GROUND_SHADER)
		surface.add_material(_ground_overlay, sim.cell_m)
	var results := {}
	for round in 2:
		for config in ["none", "mesh 0", "mesh 3", "drape 0", "drape 3"]:
			lava_node.visible = config.begins_with("mesh")
			terrain_node.material_overlay = _ground_overlay if config.begins_with("drape") else null
			var mode := int(config.right(1)) if config != "none" else 0
			material.set_shader_parameter("detail_mode", mode)
			_ground_overlay.set_shader_parameter("detail_mode", mode)
			var ms: float = await _gpu_ms()
			results[config] = (results.get(config, []) as Array) + [ms]
	var base: float = (results["none"][0] + results["none"][1]) / 2.0
	var line := "GPU_BENCH frame %.2f ms without lava" % base
	for config: String in ["mesh 0", "mesh 3", "drape 0", "drape 3"]:
		line += " | %s +%.2f (+%.2f, +%.2f)" % [config, (results[config][0] + results[config][1]) / 2.0 - base,
			results[config][0] - results["none"][0], results[config][1] - results["none"][1]]
	print(line)
	get_tree().quit()


func _capture() -> void:
	await RenderingServer.frame_post_draw
	var capture_error := get_viewport().get_texture().get_image().save_png(_capture_path)
	var report := sim.diagnostics()
	var speeds: Array[float] = []
	for i in sim.wet_indices:
		speeds.append(sim.velocity[i].length())
	report.merge({"speed_p50": _percentile(speeds, 0.5), "speed_p95": _percentile(speeds, 0.95),
		"speed_max": _percentile(speeds, 1.0)})
	report.merge({"solver_ms_p95": _percentile(_step_times, 0.95),
		"smoke_ms_p95": _percentile(_smoke_times, 0.95), "smoke_ms_max": _percentile(_smoke_times, 1.0),
		"smoke_enabled": smoke.smoke_enabled, "smoke_active": smoke.active_count,
		"state_sha256": sim.state_digest(), "backlog_ticks": int(_accumulator / DT),
		"upload_ms_p95": _percentile(_upload_times, 0.95),
		"frame_ms_p50": _percentile(_frame_times, 0.5), "frame_ms_p95": _percentile(_frame_times, 0.95),
		"frame_ms_p99": _percentile(_frame_times, 0.99),
		"visual_frames": _visual_frames, "interpolated_frames": _interpolated_frames,
		"mesh_rebuilds_during_simulation": surface.mesh_builds - _initial_mesh_builds,
		"state_publications": surface.publications, "fps": Engine.get_frames_per_second(),
		"budget_frames": _budget_frames, "grid": [nx, nz], "capture_error": capture_error})
	var file := FileAccess.open(_capture_path.get_basename() + ".json", FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report, "\t"))
	print("LAVA_CAPTURE ", JSON.stringify(report))
	get_tree().quit(0 if capture_error == OK else 1)


func _percentile(values: Array[float], fraction: float) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[mini(sorted.size() - 1, int(sorted.size() * fraction))]


func _update_hud() -> void:
	var d := sim.diagnostics()
	stats_label.text = (
		"%.0f s simulées  ·  %d FPS\n%d × %d cellules  ·  %d occupées\nVolume %.1f m³  ·  apport %.1f m³\n"
		+ "Écart de volume : %.6f m³\nCalcul P95 %.2f ms  ·  transfert P95 %.2f ms\nÉpaisseur max. %.2f m  ·  %d cellules figées"
	) % [
		sim.elapsed_s, Engine.get_frames_per_second(), nx, nz, d.wet_cells,
		d.volume_m3, d.injected_m3, d.volume_m3 - d.injected_m3,
		_percentile(_step_times, 0.95), _percentile(_upload_times, 0.95), d.max_depth_m, d.frozen_cells]
	status_label.text = "PAUSE" if paused else ("ÉMISSION ACTIVE" if source_on else "REFROIDISSEMENT · source coupée")


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(22, 22)
	panel.custom_minimum_size = Vector2(330, 0)
	layer.add_child(panel)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.045, 0.065, 0.94)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 16
	style.content_margin_bottom = 16
	style.corner_radius_top_left = 10
	style.corner_radius_bottom_right = 10
	panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 9)
	panel.add_child(box)
	_label(box, "DYING STAR / LAVE", 22, Color("ffb45e"))
	_label(box, "LABORATOIRE · FLUIDE VISQUEUX", 12, Color("93a7bd"))
	status_label = _label(box, "", 13, Color("ffd59a"))
	terrain_choice = _choice(box, "Relief", ["Vallée · îlot et bifurcation", "Bassin · remplissage et débordement", "Barrage · accumulation"])
	terrain_choice.item_selected.connect(func(index: int): terrain_kind = index; _reset())
	preset_choice = _choice(box, "Rhéologie", ["Basalte · 1 800 Pa·s", "Très visqueuse · 18 000 Pa·s", "Lave refroidie · 1 030 °C"])
	preset_choice.item_selected.connect(_preset)
	viscosity_slider = _slider(box, "Viscosité à 1 150 °C · Pa·s", 2.0, 5.0, log(1800.0) / log(10.0), 0.001, true)
	viscosity_slider.value_changed.connect(func(value: float): sim.viscosity_pa_s = pow(10.0, value))
	temp_slider = _slider(box, "Température à la source · °C", 960, 1250, 1150, 5)
	temp_slider.value_changed.connect(func(value: float): source_temperature = value)
	rate_slider = _slider(box, "Débit de lave · m³/s", 0, 16, 4, 0.5)
	rate_slider.value_changed.connect(func(value: float): source_rate = value)
	quality_choice = _choice(box, "Grille physique commune client / serveur", ["Éco · 32 × 48", "Équilibré · 48 × 72", "Fin · 64 × 96"])
	quality_choice.select(0)
	quality_choice.item_selected.connect(func(index: int):
		nx = [32, 48, 64][index]; nz = [48, 72, 96][index]; spacing = 72.0 / nx; _reset())
	clock_choice = _choice(box, "Temps (ralenti automatiquement si budget atteint)", ["Temps réel ×1", "Accéléré ×4", "Accéléré ×12"])
	clock_choice.select(1)
	clock_choice.item_selected.connect(func(index: int): time_scale = [1.0, 4.0, 12.0][index])
	source_button = CheckButton.new()
	source_button.text = "Alimenter la coulée"
	source_button.button_pressed = true
	source_button.toggled.connect(func(enabled: bool): source_on = enabled)
	box.add_child(source_button)
	var visual_options := HBoxContainer.new()
	box.add_child(visual_options)
	var thermal := CheckButton.new()
	thermal.text = "Thermique"
	thermal.toggled.connect(func(enabled: bool): material.set_shader_parameter("thermal_view", enabled))
	visual_options.add_child(thermal)
	smoke_toggle = CheckButton.new()
	smoke_toggle.text = "Fumée latérale"
	smoke_toggle.button_pressed = true
	smoke_toggle.toggled.connect(smoke.set_smoke_enabled)
	visual_options.add_child(smoke_toggle)
	var buttons := HBoxContainer.new()
	box.add_child(buttons)
	pause_button = Button.new()
	pause_button.text = "Pause [Espace]"
	pause_button.pressed.connect(_toggle_pause)
	buttons.add_child(pause_button)
	var reset := Button.new()
	reset.text = "Repartir [R]"
	reset.pressed.connect(_reset)
	buttons.add_child(reset)
	stats_label = _label(box, "", 13, Color("bdcbd9"))
	_label(box, "Glisser dans la vue : orbite · molette : zoom\nEspace : pause · R : repartir · L : source\n"
		+ "Modèle local 2,5D · sans éclaboussures", 12, Color("8698ab"))


func _label(parent: Node, text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


func _choice(parent: Node, title: String, items: Array) -> OptionButton:
	_label(parent, title, 12, Color("a9b9cc"))
	var choice := OptionButton.new()
	for item in items:
		choice.add_item(item)
	parent.add_child(choice)
	return choice


func _slider(parent: Node, title: String, low: float, high: float, initial: float, increment: float, logarithmic: bool = false) -> HSlider:
	var initial_display := pow(10.0, initial) if logarithmic else initial
	var label := _label(parent, title + "  [%.0f]" % initial_display, 12, Color("a9b9cc"))
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = increment
	slider.value = initial
	slider.custom_minimum_size.y = 18
	slider.value_changed.connect(func(value: float):
		var display := pow(10.0, value) if logarithmic else value
		label.text = title + "  [%.1f]" % display)
	parent.add_child(slider)
	return slider


func _preset(index: int) -> void:
	sim.viscosity_pa_s = 18000.0 if index == 1 else 1800.0
	sim.yield_pa = 350.0 if index == 1 else 120.0
	source_temperature = 1030.0 if index == 2 else 1150.0
	viscosity_slider.value = log(sim.viscosity_pa_s) / log(10.0)
	temp_slider.value = source_temperature
	_reset()


func _toggle_pause() -> void:
	paused = not paused
	pause_button.text = "Reprendre [Espace]" if paused else "Pause [Espace]"
	_update_hud()


func _update_camera() -> void:
	camera.position = target + Vector3(sin(orbit.x) * cos(orbit.y), sin(orbit.y), cos(orbit.x) * cos(orbit.y)) * distance
	camera.look_at(target)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		orbit.x -= event.relative.x * 0.005
		orbit.y = clampf(orbit.y + event.relative.y * 0.004, 0.15, 1.5)
		_update_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(2.0, distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(240.0, distance * 1.1)
		_update_camera()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE:
			_toggle_pause()
		elif event.keycode == KEY_R:
			_reset()
		elif event.keycode == KEY_L:
			source_button.button_pressed = not source_on
