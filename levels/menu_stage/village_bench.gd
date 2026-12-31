class_name VillageBench
extends Node
## A repeatable measure of the client where the game is heaviest: the mining village (252 homes, its
## depots, garage, lamps) set on the menu stage's Tarsis 3, offline, and the camera on a fixed path --
## a turn in a street, a flyover, a turn inside a home -- by day, then by night. Each window is boiled
## down by BenchmarkStats (mean, percentiles, slowest 1 %, worst frame, GPU and render CPU, draws);
## the report lands in user://benchmarks/village_bench_<stamp>.txt and the game quits.
##
## Launched with `--village-bench` (after `--` on the command line, or anywhere): the stage builds as
## usual, then hands over to this instead of the menu. The same path, the same window and the same
## settings every run: two runs differ by the change between them, not by where the camera looked.
##
## `--bench-hide=shell,lights,...` takes a family out of the village before each window (HIDE), so a run
## with it against one without says what that family costs. `--bench-set=wind_dust:0,ssil:0` turns
## graphics options for the run only (RenderSettings.set_transient: nothing is saved).
##
## `--bench-faces=<looks.json>` takes pictures of characters instead of measuring (FACE_SPOTS, FACE_SHOTS): faces
## under the game's own sun, sky and lamps, where the creator shows them in a studio.

const ARG := "--village-bench"
const HIDE_ARG := "--bench-hide="
const SET_ARG := "--bench-set="
## A quick A/B: the day only, the street and the flyover.
const QUICK_ARG := "--bench-quick"
## A screenshot of each window's first pose, beside the report (to compare what a change shows).
const SHOTS_ARG := "--bench-shots"
## The sun's height (degrees) for the day windows instead of LIGHTS' (a dawn: --bench-sun=5).
const SUN_ARG := "--bench-sun="
## ClientPerf keeps logging during the windows (it is off by default: its census lands in them): to name
## the script behind a slow window, at the price of slightly worse numbers.
const PERF_ARG := "--bench-perf"
## Pictures only, from fixed poses (VIEWS), then quit: to show what a model change looks like up close.
const VIEWS_ARG := "--bench-views"
## Bounce light inside the furnished places: a VoxelGI baked for each building of PLACES (InteriorGi).
const VOXELGI_ARG := "--bench-voxelgi"
## Pictures of faces where the game shows them, then quit: a JSON of name -> encoded look (the looks.json that
## tools/character/face_survey/photo_pairs.tscn writes), each stood at every spot of FACE_SPOTS and taken from every
## shot of FACE_SHOTS, in user://benchmarks/faces/<spot>_<name>_<shot>.png.
const FACES_ARG := "--bench-faces="
## Only these spots of FACE_SPOTS (--bench-face-spots=sun,hall): a second look at one light.
const FACE_SPOTS_ARG := "--bench-face-spots="
## By path, not by class name: a class added without a re-import is not known by its name yet.
const InteriorGiScript := preload("res://scenes/common/interior_gi.gd")
## Name -> [eye, look], in the village's frame: over the roofs of tarsis_4-1001, its home 0-0-0's ceiling,
## and its doors' ID plates from afar.
const VIEWS := {
	"roofs": [Vector3(-1.0, 12.0, -3.0), Vector3(-3.5, 7.0, 6.0)],
	"roof_close": [Vector3(-0.5, 9.2, 0.5), Vector3(-3.5, 7.6, 3.5)],
	"ceiling": [Vector3(-3.0, 1.4, 1.3), Vector3(-4.2, 2.6, 1.0)],
	# The ID plates over tarsis_4-1001's doors from 30, 60 and 120 m (the far ones over the next building).
	"plates_30": [Vector3(30.0, 1.7, 4.0), Vector3(0.0, 4.0, 4.0)],
	"plates_60": [Vector3(60.0, 12.0, 4.0), Vector3(0.0, 4.0, 4.0)],
	"plates_120": [Vector3(120.0, 20.0, 4.0), Vector3(0.0, 4.0, 4.0)],
}
## The model's own roof, for --bench-hide=oldroof (the lighter one is the scene's override).
const ORIGINAL_MODEL := "res://assets/_universe/structures/buildings/habitat_container.glb"
## The families --bench-hide can take out.
const HIDE := ["shell", "interiors", "walkways", "lights", "shadows", "casters", "fringe", "labels", "props",
		"village", "outpost", "terrain", "aerial", "skyrefl", "sunshadow", "ssao", "ssil", "ssr", "glow",
		"hexq0", "hexq1", "terraincast", "aeriallut",
		"interiorlights", "arealights", "spotlights", "omnilights", "shelllod", "oldroof"]
const VILLAGE := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
## Where the village stands from the stage's anchor (m, degrees from north): clear of the outpost.
const DISTANCE_M := 350.0
const BEARING_DEG := 90.0
## The window every run is measured in: borderless, this size, no vsync, no frame cap.
const WINDOW_SIZE := Vector2i(1920, 1080)
## Seconds after placing the village before anything is measured: the pads level the ground, the
## tiles under them arrive, the homes near the camera furnish.
const SETTLE_S := 10.0
## Each window: seconds to settle at its first pose, then seconds measured along its path.
const SHOT_SETTLE_S := 2.0
const SHOT_S := 8.0
## The sun's height (degrees) for each light.
const LIGHTS := [["day", 35.0], ["night", -25.0]]
## A frame longer than this (ms) is listed with what came with it.
const SPIKE_MS := 40.0

## The shots, in the frame of building ANCHOR (its corner): where the eye is and what it looks at, as a
## function of t in 0..1 along the shot. Read from the building rather than the village's origin, so a
## village rearranged around it does not leave the camera inside whatever stands there now.
const ANCHOR := "tarsis_4-1001"
const STREET_EYE := Vector3(-4.0, 1.7, -3.0)
const FLY_CENTRE := Vector3(5.0, 0.0, 12.0)
const FLY_RADIUS_M := 90.0
const FLY_HEIGHT_M := 60.0
## Inside apartment 0-0-0 of tarsis_4-1001 (x -6.1..0, z 0..2.6), at eye height over its floor.
const HOME_EYE := Vector3(-3.0, 1.6, 1.3)
## The furnished places, each in its own building's frame: [node in the village, eye, first look]. The
## camera turns once on the spot from the first look. The town hall's front is its -Z side.
const PLACES := {
	"townhall": ["CivilAdmin", Vector3(6.0, 1.7, -26.0), Vector3(0.0, 6.0, 0.0)],
	"hall": ["CivilAdmin", Vector3(0.0, 1.7, -4.0), Vector3(0.0, 2.5, 10.6)],
	"garage": ["Garage", Vector3(-7.5, 1.7, -14.0), Vector3(-10.8, 1.2, -31.0)],
}

## Where a face is looked at: [name, the sun's height (degrees), building whose frame the points are in ("" = ANCHOR),
## where the feet stand, what the face is turned to, the viewer's head torch lit, a wall between the sun and the
## face]. Out of doors the face is turned to the sun's bearing plus these degrees (40: the sun on three quarters of
## the face, 90: from the side, 180: behind, the face lit by the sky alone); indoors, to a point.
const FACE_SPOTS := [
	["sun", 35.0, "", Vector3(-4.0, 0.0, -32.0), 40.0, false, false],
	["sun_side", 35.0, "", Vector3(-4.0, 0.0, -32.0), 90.0, false, false],
	["backlit", 35.0, "", Vector3(-4.0, 0.0, -32.0), 180.0, false, false],
	["shade", 35.0, "", Vector3(-4.0, 0.0, -32.0), 40.0, false, true],
	["garage", 35.0, "Garage", Vector3(-9.0, 0.0, -22.0), Vector3(-7.5, 0.0, -14.0), false, false],
	["hall", 35.0, "CivilAdmin", Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.0, -4.0), false, false],
	["low_sun", 7.0, "", Vector3(-4.0, 0.0, -32.0), 40.0, false, false],
	["night_hall", -25.0, "CivilAdmin", Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.0, -4.0), false, false],
	["night_torch", -25.0, "", Vector3(-4.0, 0.0, -32.0), 40.0, true, false],
]
## The wall that shades a spot: how far from the feet towards the sun it stands, and its size (m).
const FACE_WALL_AT_M := 3.0
const FACE_WALL_SIZE := Vector3(6.0, 7.0, 0.2)
## How it is looked at: [name, distance (m), degrees to the side of the face, the camera's field of view (degrees;
## 0 = the player's)]. "talk" is what a player sees of someone they speak to; the narrow fields are that picture
## enlarged (the light and the level of detail of 1.2 m, a face large enough to judge).
const FACE_SHOTS := [
	["body", 3.0, 0.0, 0.0],
	["talk", 1.2, 0.0, 0.0],
	["front", 1.2, 0.0, 20.0],
	["side", 1.2, 35.0, 20.0],
]
## Seconds a look is given to bake its live head and grow its hair before the first picture, and a pose to settle
## (the screen effects that gather several frames).
const FACE_BAKE_S := 3.0
const FACE_POSE_S := 0.4
## The puppet of the player's scene, and the outfit everyone wears when their look names none (as photo_pairs).
const PUPPET := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"
const FACE_OUTFIT := 1

## The report's columns: one window a line.
const ROW_HEAD := "%-14s %7s %7s %7s %7s %7s %7s %7s %5s %7s %7s %7s %7s %6s %7s %9s %6s %6s %5s"
const ROW := "%-14s %7.1f %7.2f %7.2f %7.2f %7.2f %7.1f %7.1f %5d %7.2f %7.2f %7.2f %7.2f %6d %7d %9d %6d %6d %5d"

var _stage: MenuStage
var _planet: Planet
var _rig: StageRig
var _village: Node3D
## The frame the shots are written in (ANCHOR's, in the village); the frame of each place in PLACES.
var _frame := Transform3D.IDENTITY
var _readback: ScreenReadback = null
var _results: Array = []
var _stats: BenchmarkStats
var _last_usec: int = 0
var _hidden: PackedStringArray = []
var _set: Dictionary = {}


## True when this run is a bench.
static func wanted() -> bool:
	return ARG in OS.get_cmdline_user_args() or ARG in OS.get_cmdline_args()


## The families asked off on the command line.
static func hidden_families() -> PackedStringArray:
	var out: PackedStringArray = []
	for family: String in _arg_list(HIDE_ARG):
		assert(family in HIDE, "unknown family %s" % family)
		out.append(family)
	return out


## The graphics options asked for on the command line: {key: value}.
static func set_options() -> Dictionary:
	var out: Dictionary = {}
	for pair: String in _arg_list(SET_ARG):
		var kv: PackedStringArray = pair.split(":")
		out[kv[0]] = str_to_var(kv[1]) if kv.size() > 1 else true
	return out


static func _arg_list(prefix: String) -> PackedStringArray:
	var out: PackedStringArray = []
	for arg: String in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if arg.begins_with(prefix):
			out.append_array(arg.trim_prefix(prefix).split(",", false))
	return out


## Set up by the stage once it is live: its planet, its camera rig, where its clock is read and the
## ground as the chunks draw it.
func setup(stage: MenuStage, planet: Planet, rig: StageRig, anchor_local: Vector3, ground: Callable) -> void:
	_stage = stage
	_planet = planet
	_rig = rig
	var frame := SurfaceFrame.new(anchor_local, planet.planet_data.radius, ground)
	var dir: Vector3 = frame.dir_at(DISTANCE_M, BEARING_DEG)
	_village = (load(VILLAGE) as PackedScene).instantiate() as Node3D
	_village.transform = Transform3D(frame.basis_at(dir, 0.0), frame.point(DISTANCE_M, BEARING_DEG))
	for piece: Node in _village.get_children():
		if piece is SpawnBuilding:
			(piece as SpawnBuilding).build_on_ready = true  # no server here to send its apartments
		ReplicaDress.prepare(piece, true)
	planet.add_child(_village)


func _ready() -> void:
	if not PERF_ARG in OS.get_cmdline_user_args():
		ClientPerf.set_process(false)  # its census would land in the windows
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	DisplayServer.window_set_size(WINDOW_SIZE)
	DisplayServer.window_set_position(Vector2i.ZERO)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	# The lamps' shadows as the game gives them: the local player carries this budget (PlayerClient).
	add_child(LampShadowBudget.new())
	_hidden = hidden_families()
	_set = set_options()
	if not _set.is_empty():
		SettingsManager.render.set_transient(_set)
	_run.call_deferred()


func _run() -> void:
	var anchor := _village.get_node_or_null(ANCHOR) as Node3D
	if anchor != null:
		_frame = anchor.transform
	else:
		push_warning("[VillageBench] no %s in the village: the shots fall back to its origin" % ANCHOR)
	_frame_at(STREET_EYE, STREET_EYE + Vector3.LEFT)
	await _wait(SETTLE_S)
	if VOXELGI_ARG in OS.get_cmdline_user_args():
		_bake_interior_gi()
	if VIEWS_ARG in OS.get_cmdline_user_args():
		await _views()
		get_tree().quit()
		return
	if not _arg_list(FACES_ARG).is_empty():
		await _faces(_arg_list(FACES_ARG)[0])
		get_tree().quit()
		return
	var quick: bool = not _arg_list(QUICK_ARG).is_empty() or QUICK_ARG in OS.get_cmdline_user_args()
	var sun: PackedStringArray = _arg_list(SUN_ARG)
	for light: Array in (LIGHTS.slice(0, 1) if quick else LIGHTS):
		var elevation: float = float(sun[0]) if not sun.is_empty() and light[0] == "day" else float(light[1])
		StageClock.set_sun_elevation(_planet, _village.position, elevation)
		await _shot("%s street" % light[0], _street)
		await _place_shot("%s townhall" % light[0], "townhall")
		await _shot("%s flyover" % light[0], _flyover)
		if not quick:
			await _place_shot("%s hall" % light[0], "hall")
			await _place_shot("%s garage" % light[0], "garage")
			await _shot("%s home" % light[0], _home)
	_write_report()
	get_tree().quit()


## A picture from each of VIEWS, in user://benchmarks/shots/view_<name>.png.
func _views() -> void:
	StageClock.set_sun_elevation(_planet, _village.position, float(LIGHTS[0][1]))
	_hide_families()
	for view: String in VIEWS:
		_frame_at(VIEWS[view][0], VIEWS[view][1])
		await _wait(SHOT_SETTLE_S)
		await _save_shot("view_%s" % view)


## The frame on screen, saved as user://benchmarks/shots/<file_name>.png with the colours the player
## sees: through ScreenReadback, as F7 does, since the window holds LINEAR colour (hdr_2d) and a raw
## read of it comes out far darker than the screen.
func _save_shot(file_name: String, folder: String = "shots") -> void:
	if _readback == null:
		_readback = ScreenReadback.new()
		add_child(_readback)
	DirAccess.make_dir_recursive_absolute("user://benchmarks/%s" % folder)
	var image: Image = await _readback.capture(get_viewport())
	image.save_png("user://benchmarks/%s/%s.png" % [folder, file_name])


## Pictures of the looks of [param looks_path] at each spot of FACE_SPOTS, in user://benchmarks/faces.
func _faces(looks_path: String) -> void:
	var stored: Variant = JSON.parse_string(FileAccess.get_file_as_string(looks_path))
	if not stored is Dictionary or (stored as Dictionary).is_empty():
		push_error("[VillageBench] no look in %s" % looks_path)
		return
	var only: PackedStringArray = _arg_list(FACE_SPOTS_ARG)
	var figure := (load(PUPPET) as PackedScene).instantiate() as Node3D
	_village.add_child(figure)
	var looks := figure.get_node(^"HumanAppearance") as HumanAppearance
	looks.face_life = true
	# A face that holds still for its picture: eyes straight ahead, no blink after the first.
	var life := figure.get_node(^"FaceLife") as FaceLife
	life.blink_min_s = 1e6
	life.blink_max_s = 1e6
	life.gaze_wander_deg = 0.0
	life.has_gaze_point = true
	var clip := figure.get_node(^"AnimationPlayer") as AnimationPlayer
	clip.play(&"ds_idle")
	clip.seek(0.0, true)
	clip.pause()
	# The player's head torch (player.tscn's Torch), worn by who looks: what lights a face met at night.
	var torch := SpotLight3D.new()
	torch.light_energy = 2.0
	torch.shadow_enabled = true
	torch.spot_range = 25.0
	torch.spot_angle = 41.4
	torch.visible = false
	_rig.camera.add_child(torch)
	# A building's shade without looking for a building where the sun is: a wall of its own.
	var wall := MeshInstance3D.new()
	wall.mesh = BoxMesh.new()
	(wall.mesh as BoxMesh).size = FACE_WALL_SIZE
	wall.visible = false
	_village.add_child(wall)
	var levelled: bool = false
	var sun_at: float = INF
	for spot: Array in FACE_SPOTS:
		if not only.is_empty() and not spot[0] in only:
			continue
		var building := _village.get_node_or_null(spot[2] if spot[2] != "" else ANCHOR) as Node3D
		if building == null:
			push_warning("[VillageBench] no %s in the village: spot %s skipped" % [spot[2], spot[0]])
			continue
		if float(spot[1]) != sun_at:
			sun_at = float(spot[1])
			StageClock.set_sun_elevation(_planet, _village.position, sun_at)
			await _wait(SHOT_SETTLE_S)  # the sun's light follows its star over a few frames: read below
		torch.visible = bool(spot[5])
		var in_world: Transform3D = _village.global_transform * building.transform
		var feet: Vector3 = in_world * (spot[3] as Vector3)
		var up: Vector3 = (feet - _planet.global_position).normalized()
		var facing: Vector3
		if spot[4] is Vector3:
			facing = (in_world * (spot[4] as Vector3) - feet).slide(up).normalized()
		else:
			# A directional light shines along its -Z: the sun is on its +Z side.
			var to_sun: Vector3 = (_rig.get_node("PlayerSunLight") as Node3D).global_basis.z.slide(up).normalized()
			facing = to_sun.rotated(up, deg_to_rad(float(spot[4])))
			wall.global_transform = Transform3D(Basis(up.cross(to_sun), up, to_sun),
					feet + to_sun * FACE_WALL_AT_M + up * FACE_WALL_SIZE.y * 0.5)
		wall.visible = bool(spot[6])
		# The puppet faces its +Z.
		figure.global_transform = Transform3D(Basis(up.cross(facing), up, facing), feet)
		# The camera where the pictures will be taken from while the place furnishes and the sky settles.
		_rig.frame(_planet.to_local(feet + up * 1.6 + facing * 1.2), _planet.to_local(feet + up * 1.6))
		await _wait(SHOT_SETTLE_S)
		for look_name: String in stored:
			var look: CharacterAppearance = CharacterAppearance.decode(String(stored[look_name]))
			if look.garments.is_empty():
				look.garments = CharacterAppearance.outfit_garments(FACE_OUTFIT).map(func(i: int) -> Array: return [i, 0])
			looks.set_appearance(look)
			await _wait(FACE_BAKE_S)
			if not looks.is_live():
				push_warning("[VillageBench] %s at %s: the live head is not baked yet" % [look_name, spot[0]])
			var skeleton: Skeleton3D = looks.skeleton()
			if not levelled:
				# The idle clip bows the head (in the game the player's camera aims it): level, as someone spoken to.
				skeleton.add_child(CreatorPreview.LevelHead.new())
				levelled = true
				await get_tree().process_frame
			var aim: Vector3 = (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("Head")).origin
					+ up * CreatorPreview.FACE_AIM_ABOVE_HEAD)
			life.gaze_point = aim + facing * 50.0
			for shot: Array in FACE_SHOTS:
				var from: Vector3 = aim + facing.rotated(up, deg_to_rad(float(shot[2]))) * float(shot[1])
				_rig.camera.fov = float(shot[3]) if float(shot[3]) > 0.0 else SettingsManager.get_fov()
				_rig.frame(_planet.to_local(from), _planet.to_local(aim))
				await _wait(FACE_POSE_S)
				await _save_shot("%s_%s_%s" % [spot[0], look_name, shot[0]], "faces")
		print("[VillageBench] faces: %s done" % spot[0])
	_rig.camera.fov = SettingsManager.get_fov()
	torch.queue_free()
	wall.queue_free()
	figure.queue_free()


## A turn on the spot in the street between the rows.
func _street(t: float) -> Array:
	var a: float = TAU * t
	return [STREET_EYE, STREET_EYE + Vector3(cos(a), -0.05, sin(a))]


## A circle over the village, looking at its middle.
func _flyover(t: float) -> Array:
	var a: float = TAU * t
	var eye: Vector3 = FLY_CENTRE + Vector3(cos(a) * FLY_RADIUS_M, FLY_HEIGHT_M, sin(a) * FLY_RADIUS_M)
	return [eye, FLY_CENTRE]


## A turn inside a home.
func _home(t: float) -> Array:
	var a: float = TAU * t
	return [HOME_EYE, HOME_EYE + Vector3(cos(a), -0.1, sin(a))]


## A VoxelGI in each building PLACES visits, baked once before the first window.
func _bake_interior_gi() -> void:
	var done: Array[String] = []
	for place: String in PLACES:
		var building_name: String = PLACES[place][0]
		var building := _village.get_node_or_null(building_name) as Node3D
		if building == null or building_name in done:
			continue
		done.append(building_name)
		InteriorGiScript.ensure(building)


## One window at a place of PLACES: a turn on the spot from its first look, in its building's frame
## (the anchor's frame is put back after). A place whose building is missing is skipped and said.
func _place_shot(label: String, place: String) -> void:
	var spec: Array = PLACES[place]
	var building := _village.get_node_or_null(spec[0]) as Node3D
	if building == null:
		push_warning("[VillageBench] no %s in the village: window %s skipped" % [spec[0], label])
		return
	var eye: Vector3 = spec[1]
	var toward: Vector3 = spec[2] - eye
	var start: float = atan2(toward.z, toward.x)
	var pitch: float = toward.y / Vector2(toward.x, toward.z).length()
	var anchor_frame := _frame
	_frame = building.transform
	await _shot(label, func(t: float) -> Array:
		var a: float = start + TAU * t
		return [eye, eye + Vector3(cos(a), pitch, sin(a))])
	_frame = anchor_frame


## One window: settle at the shot's first pose, then measure every frame along it.
func _shot(label: String, path: Callable) -> void:
	var pose: Array = path.call(0.0)
	_frame_at(pose[0], pose[1])
	await _wait(SHOT_SETTLE_S)
	_hide_families()
	if SHOTS_ARG in OS.get_cmdline_user_args():
		await _save_shot(label.replace(" ", "_"))
	_stats = BenchmarkStats.new()
	var pipe_at: int = PerfMath.pipeline_total()
	var elapsed: float = 0.0
	var spikes: PackedStringArray = []
	var pipe_before: PackedInt32Array = _pipes()
	var nodes_before: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	_last_usec = Time.get_ticks_usec()
	while elapsed < SHOT_S:
		await get_tree().process_frame
		var now: int = Time.get_ticks_usec()
		var frame_ms: float = float(now - _last_usec) / 1000.0
		_last_usec = now
		elapsed += frame_ms / 1000.0
		# A slow frame, with what came with it: shaders compiled, nodes added or freed, where the time went.
		var pipe_now: PackedInt32Array = _pipes()
		var nodes_now: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		if frame_ms > SPIKE_MS:
			var pipe_new: PackedStringArray = []
			for i in pipe_now.size():
				pipe_new.append(str(pipe_now[i] - pipe_before[i]))
			spikes.append("%.2fs %.0fms pipe+%s nodes%+d gpu %.1f proc %.1f phys %.1f setup %.1f" % [elapsed,
					frame_ms, "/".join(pipe_new), nodes_now - nodes_before,
					RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
					Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
					Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
					RenderingServer.get_frame_setup_time_cpu()])
		pipe_before = pipe_now
		nodes_before = nodes_now
		pose = path.call(clampf(elapsed / SHOT_S, 0.0, 1.0))
		_frame_at(pose[0], pose[1])
		_sample(frame_ms)
	var window: Dictionary = _stats.summary()
	window.merge({
		"draws": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"objects": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
		"primitives": RenderingServer.get_rendering_info(
				RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"vram_mib": BenchmarkFacts.vram_mib(),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"pipe": PerfMath.pipeline_total() - pipe_at,
	}, true)
	window["spikes"] = spikes
	_results.append([label, window])
	print("[VillageBench] %s: %.1f fps, p99 %.1f ms, worst %.1f ms, gpu %.2f ms" % [label, window["fps"],
			window["p99"], window["max"], window["gpu"]])


## The pipelines compiled so far, by source: canvas / mesh / surface / draw / specialization.
static func _pipes() -> PackedInt32Array:
	var out: PackedInt32Array = []
	for monitor: int in PerfMath.PIPE_MONITORS:
		out.append(int(Performance.get_monitor(monitor)))
	return out


func _sample(frame_ms: float) -> void:
	var root: RID = get_viewport().get_viewport_rid()
	_stats.add_frame(frame_ms, {
		"gpu": RenderingServer.viewport_get_measured_render_time_gpu(root),
		"cpu": RenderingServer.viewport_get_measured_render_time_cpu(root),
		"setup": RenderingServer.get_frame_setup_time_cpu(),
		"proc": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"phys": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
	})


## The rig at [param eye] looking at [param look], both in the current shot frame (_frame).
func _frame_at(eye: Vector3, look: Vector3) -> void:
	_rig.frame(_village.transform * _frame * eye, _village.transform * _frame * look)


## The world around the village: the whole village, the stage's outpost, the terrain, the sky's passes,
## the sun's shadow, the screen effects of the Environment.
func _hide_world() -> void:
	_village.visible = not "village" in _hidden
	if "outpost" in _hidden:
		(_planet.get_node("Outpost") as Node3D).visible = false
	if "terrain" in _hidden and _planet.planet_terrain != null:
		_planet.planet_terrain.visible = false
	if "terraincast" in _hidden and _planet.planet_terrain != null:
		for chunk: Node in _planet.planet_terrain.find_children("*", "GeometryInstance3D", true, false):
			(chunk as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for quality: int in 2:
		if "hexq%d" % quality in _hidden:
			RenderingServer.global_shader_parameter_set("planet_hex_quality", quality)
	var atmosphere := _rig.get_node_or_null("AtmosphereRenderer") as AtmosphereRenderer
	if "aerial" in _hidden and atmosphere != null:
		atmosphere.set_aerial_enabled(false)
	if "skyrefl" in _hidden and atmosphere != null:
		atmosphere.set_sky_reflection_enabled(false)
	if "aeriallut" in _hidden and atmosphere != null:
		atmosphere.set_aerial_lut_enabled(false)
	if "sunshadow" in _hidden and _rig.has_node("PlayerSunLight"):
		(_rig.get_node("PlayerSunLight") as Light3D).shadow_enabled = false
	var env: Environment = get_viewport().world_3d.environment if get_viewport().world_3d != null else null
	if env != null:
		env.ssao_enabled = env.ssao_enabled and not "ssao" in _hidden
		env.ssil_enabled = env.ssil_enabled and not "ssil" in _hidden
		env.ssr_enabled = env.ssr_enabled and not "ssr" in _hidden
		env.glow_enabled = env.glow_enabled and not "glow" in _hidden


## Take the families asked off out of the village (again each window: the homes near the camera
## furnish as it moves).
func _hide_families() -> void:
	if _hidden.is_empty():
		return
	_hide_world()
	for piece: Node in _village.get_children():
		var building := piece as SpawnBuilding
		if building == null:
			if "props" in _hidden and piece is Node3D:
				(piece as Node3D).visible = false
			continue
		for apartment: Node in building.get_node("MultiMeshInstance3D").get_children():
			if "shell" in _hidden and apartment.has_node("habitat_container"):
				(apartment.get_node("habitat_container") as Node3D).visible = false
			if "interiors" in _hidden and apartment.has_node("Interior"):
				apartment.get_node("Interior").free()
		if "interiors" in _hidden and building.has_node("InteriorStreamer"):
			building.get_node("InteriorStreamer").set_process(false)
		if "walkways" in _hidden and building.has_node("Walkways"):
			(building.get_node("Walkways") as Node3D).visible = false
	if "oldroof" in _hidden:
		var model: Node = (load(ORIGINAL_MODEL) as PackedScene).instantiate()
		var original: Mesh = (model.find_child("roof", true, false) as MeshInstance3D).mesh
		model.free()
		for roof: Node in _village.find_children("roof", "MeshInstance3D", true, false):
			(roof as MeshInstance3D).mesh = original
	if "shelllod" in _hidden:
		for lod: Node in _village.find_children("ShellLod", "", true, false):
			for path: String in ShellLod.DETAILED:
				var part := lod.get_parent().get_node_or_null(path) as GeometryInstance3D
				if part != null:
					part.visibility_range_end = 0.0
			lod.queue_free()
	for node: Node in _village.find_children("*", "Light3D", true, false):
		if "lights" in _hidden:
			(node as Light3D).visible = false
		if "interiorlights" in _hidden and _in_interior(node):
			(node as Light3D).visible = false
		if "arealights" in _hidden and node.get_class() == "AreaLight3D":
			(node as Light3D).visible = false
		if "spotlights" in _hidden and node is SpotLight3D:
			(node as Light3D).visible = false
		if "omnilights" in _hidden and node is OmniLight3D and not _in_interior(node):
			(node as Light3D).visible = false
		if "shadows" in _hidden:
			(node as Light3D).shadow_enabled = false
	for node: Node in _village.find_children("*", "GeometryInstance3D", true, false):
		var geometry := node as GeometryInstance3D
		if "casters" in _hidden:
			geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if "fringe" in _hidden and GroundLook.is_ours(geometry.material_overlay):
			geometry.material_overlay = null
		if "labels" in _hidden and geometry is Label3D:
			geometry.visible = false


## True when [param node] belongs to a home's furniture (an apartment's streamed Interior).
static func _in_interior(node: Node) -> bool:
	while node != null:
		if node.name == &"Interior":
			return true
		node = node.get_parent()
	return false


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _write_report() -> void:
	var lines: PackedStringArray = []
	var version: Dictionary = BenchmarkFacts.game_version()
	lines.append("VillageBench %s" % Time.get_datetime_string_from_system())
	lines.append("version: %s" % str(version))
	lines.append("adapter: %s (%s) | window %s | %s" % [RenderingServer.get_video_adapter_name(),
			RenderingServer.get_video_adapter_vendor(), str(DisplayServer.window_get_size()),
			ProjectSettings.get_setting("rendering/renderer/rendering_method")])
	lines.append("hidden: %s | set: %s" % [",".join(_hidden) if not _hidden.is_empty() else "none", str(_set)])
	lines.append(ROW_HEAD % ["window", "fps", "mean", "p50", "p95", "p99", "low1", "max", "hit", "gpu",
			"gpu95", "cpu", "setup", "draws", "objects", "prims", "vram", "nodes", "pipe"])
	for entry: Array in _results:
		var w: Dictionary = entry[1]
		lines.append(ROW % [entry[0], w["fps"], w["mean"], w["p50"], w["p95"], w["p99"], w["low1"], w["max"],
				w["hitches"], w["gpu"], w["gpu_p95"], w["cpu"], w["setup"], w["draws"], w["objects"],
				w["primitives"], w["vram_mib"], w["nodes"], w["pipe"]])
	for entry: Array in _results:
		for spike: String in entry[1]["spikes"]:
			lines.append("  spike %-14s %s" % [entry[0], spike])
	var text: String = "\n".join(lines)
	print(text)
	DirAccess.make_dir_recursive_absolute("user://benchmarks")
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var path: String = "user://benchmarks/village_bench_%s.txt" % stamp
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text + "\n")
	print("[VillageBench] report: %s" % ProjectSettings.globalize_path(path))
