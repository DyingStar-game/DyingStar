extends Node3D
## PROTOTYPE of the game's intro: a refugee's last minutes aboard an ARES shuttle, from far out in space down
## to the mining village M0001, then a fade to black where the adventure starts. Played on this machine only:
## no server, no Horizon. It answers "what does the player see, and can they walk meanwhile?" before the
## networked version is built.
##
## The shuttle stands still at the origin of the physics world and the universe is placed around it each
## frame (the world root gets the inverse of the shuttle's pose on the planet), as the server-side shuttle
## will see Tarsis 3 "at a coordinate relative to it": the passenger walks in a cabin that never moves for
## the physics, at any speed of approach. The village is the game's own layout, set here as a local copy.
##
## Directed as a film's opening (the way itself is ShuttleApproach's shot list):
## - the hour is the director's: the evening's low sun at the village (SUN_ELEVATION_DEG), and the shuttle
##   comes from the sun's side, so the planet is lit when it is first seen and the way goes into the dusk;
## - it opens on black with the planet's name, then a shot from outside (ShuttleFlyIn): the camera glides
##   along the shuttle's flank, in through a window and into the passenger's eyes, where the player takes
##   over; cinema bars and a vignette stay over the picture; a caption names each part of
##   the way;
## - its music starts with that shot and plays once (one track, MUSIC), then the way goes on in silence;
## - the cabin is dark in space (night lights, the windows the brightest thing aboard), glows and shakes
##   with the hot air on the way down, and is lit for the landing; the hull burns in a sheath of glowing
##   air meanwhile (ReentryPlasma), seen through the windows;
## - the ship is heard (ShuttleSound): thrust, manoeuvring thrusters, the air; its engines burn white
##   (EngineFlames) with the thrust, and a few grains of space dust streak past it until the air (SpaceDust).
##
## The passenger starts in their seat by the second right window (ShuttleCabin.PLAYER_SEAT), their ARES badge
## on the seat back in front (a refugee from the Icare system, posted to M0001), the route and the countdown
## on a screen at the front. The game's own keys are taught on the way: "exit" stands up (into the aisle),
## "action" near the seat sits down again; before the atmospheric entry the crew calls everyone back to
## their seats, and the seat belt holds the passenger in theirs until the hottest of the way is over.
## Every seat back has its screen (a passenger's badge, or switched off over an empty seat); Sandbox's weather
## faces the route at the front, the planet's facts are on the rear wall by the game's ration dispenser, worked
## with the crosshair as in the game. The game's play hints are on screen the whole way, whatever the settings.
## Nothing of the cabin is heard until the opening shot has come into it.
##
## Launch it alone (Godot: open the scene, F6; or `godot --path . res://levels/intro_shuttle/intro_shuttle.tscn`).
## After `--` on the command line:
##   --intro-duration=<s>   the whole way (default ShuttleApproach.duration_s, 300 s)
##   --intro-at=<0..1>      start part of the way down
##   --intro-hour=<0..24>   the hour at the village (default: the evening's low sun)
##   --intro-shots=<folder> pictures from fixed points of the way, then quit (SHOTS)
##   --intro-quit           quit at the end instead of going back to the main menu
## The first "Enter the universe" plays it (GameOrchestrator.enter_universe); at the end, or on ui_cancel with the
## mouse free (skipped), it enters the universe (GameOrchestrator.intro_finished).

const ApproachScript := preload("res://levels/intro_shuttle/shuttle_approach.gd")
const WalkerScript := preload("res://levels/intro_shuttle/intro_walker.gd")
const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
const SoundScript := preload("res://levels/intro_shuttle/shuttle_sound.gd")
const FlyInScript := preload("res://levels/intro_shuttle/shuttle_fly_in.gd")
const MenuStageScript := preload("res://levels/menu_stage/menu_stage.gd")
const PlasmaScript := preload("res://levels/intro_shuttle/reentry_plasma.gd")
const EngineFlamesScript := preload("res://levels/intro_shuttle/engine_flames.gd")
const FurnishingScript := preload("res://levels/intro_shuttle/intro_cabin_furnishing.gd")
const PointerScript := preload("res://levels/intro_shuttle/intro_cabin_pointer.gd")
const SeatRulesScript := preload("res://levels/intro_shuttle/intro_seat_rules.gd")
const PromptsScript := preload("res://levels/intro_shuttle/intro_prompts.gd")
const LinesScript := preload("res://levels/intro_shuttle/passenger_lines.gd")
const GazeScript := preload("res://levels/intro_shuttle/passenger_gaze.gd")
const WayPickerScript := preload("res://levels/intro_shuttle/intro_way_picker.gd")
const EngineTrailsScript := preload("res://scenes/_universe/vehicles/spaceship/engine_trails.gd")
const SpaceDustScript := preload("res://levels/intro_shuttle/space_dust.gd")

const WORLD_SCENE := "res://levels/intro_shuttle/intro_world.tscn"
const PLANET_NAME := "tarsis_3"
const PLANET_NODE := ^"Tarsis3"
const STAR_NODE := ^"Star"
const POI_FILE := "res://assets/qgis/export/tarsis_3_poi.json"
const VILLAGE_POI := "M0001"
const VILLAGE_SCENE := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
## How long a frame places the village's pieces, behind the splash (ms): more builds it sooner, the splash less smooth.
const PLACE_BUDGET_MS := 30
## The intro's music, set over the table's choice from the opening shot on: one track, then silence (the
## playlist's gap outlasts the way). Before it, while the intro loads and its title stands, silence.
const MUSIC := "res://assets/_universe/audio/music/playlists/intro.tres"
## Where the shuttle lands from the village's centre (m, degrees from north): clear of its buildings
## (the layout spans ~165 m). It comes in from beyond, so it lands facing the village.
const LANDING_DISTANCE_M := 260.0
const LANDING_BEARING_DEG := 200.0
## The sun's height over the village when no hour is asked (degrees, in the evening): long shadows on the
## ground, the dusk ahead of the way.
const SUN_ELEVATION_DEG := 14.0
## Where the passenger stands at the start, in the shuttle's frame: at the front window, the planet in it.
const START_FEET := Vector3(0.0, 0.05, -23.7)
const START_LOOK := Vector3(-0.1, 1.45, -26.0)
## Longest wait for the first ground before the way starts anyway (s).
const READY_TIMEOUT_S := 20.0
## The opening, on black: the planet's catalogue name held, then dissolved into the name its people give it,
## held in turn; then the picture fades in (s).
const OPENING_NAME_S := 1.8
const OPENING_DISSOLVE_S := 1.4
const OPENING_HOLD_S := 1.6
const OPENING_FADE_S := 4.0
const PLANET_CODE_KEY := "%%INTRO_SHUTTLE_PLANET_CODE"
const PLANET_NAME_KEY := "%%INTRO_SHUTTLE_PLANET_NAME"
## At the bottom of the opening, on black: a white box prototype, everything may change.
const PROTOTYPE_NOTICE_KEY := "%%INTRO_PROTOTYPE_NOTICE"
## The end: the shuttle stands a moment, the fade to black, the village's name, the way back (s).
const LANDED_HOLD_S := 2.5
const FADE_S := 2.5
const TITLE_S := 4.5
## The captions: [part of the way, text key], each shown CAPTION_S (s), fading in and out over CAPTION_FADE_S.
const CAPTIONS: Array = [
	[0.035, "%%INTRO_SHUTTLE_CAPTION_INBOUND"], [0.265, "%%INTRO_SHUTTLE_CAPTION_ORBIT"],
	[0.50, "%%INTRO_SHUTTLE_CAPTION_ENTRY"], [0.775, "%%INTRO_SHUTTLE_CAPTION_FINAL"],
]
const CAPTION_S := 7.0
const CAPTION_FADE_S := 1.2
## The cinema bars: the picture is kept this wide for its height, each bar between these shares of the
## window's height (a tall window would be mostly bars).
const FILM_ASPECT := 2.39
const BAR_MIN_SHARE := 0.05
const BAR_MAX_SHARE := 0.11
## The cabin's ceiling light (share of its full energy) in space, on the hot part of the way down, and
## for the landing; its night lights the same; the altitudes between which the landing's light comes on (m).
const CEILING_SPACE := 0.35
const CEILING_HOT := 0.08
const CEILING_LANDING := 1.0
const NIGHT_SPACE := 1.0
const NIGHT_LANDING := 0.35
const LANDING_LIGHT_FROM_M := 2.0e4
const LANDING_LIGHT_FULL_M := 2.5e3
## The landing gear comes down between these altitudes (m): stowed all the way, down for the touch-down.
const GEAR_DOWN_FROM_M := 900.0
const GEAR_DOWN_FULL_M := 350.0
## The shake of the eye: at the hottest of the way down, in the thickest fast air (the atmosphere's
## buffeting, from the entry to the landing), and at full thrust (degrees), and the bump of the landing
## (degrees, fading over BUMP_S).
const SHAKE_HEAT_DEG := 0.16
const SHAKE_AIR_DEG := 0.12
const SHAKE_THRUST_DEG := 0.05
const BUMP_DEG := 0.7
const BUMP_S := 0.7
## Seconds between two lines of the way's log.
const LOG_EVERY_S := 15.0
## Fixed points of the way for --intro-shots: [name, part of the way, feet, look] (shuttle frame).
const AISLE := Vector3(0.0, 0.05, -12.0)
const AHEAD := Vector3(0.0, 1.4, -26.0)
const SHOTS: Array = [
	["01_opening", 0.0, START_FEET, START_LOOK],
	["02_cabin_far", 0.06, AISLE, AHEAD],
	["03_left_far", 0.17, Vector3(-1.5, 0.05, -18.5), Vector3(-5.0, 1.5, -19.3)],
	["04_orbit_left", 0.27, Vector3(-1.5, 0.05, -18.5), Vector3(-5.0, 1.2, -19.3)],
	["05_roll_over", 0.335, START_FEET, START_LOOK],
	["06_orbit_right", 0.39, Vector3(1.5, 0.05, -18.5), Vector3(5.0, 1.2, -19.3)],
	["07_entry", 0.585, START_FEET, START_LOOK],
	["08_s_turn", 0.655, Vector3(-1.5, 0.05, -18.5), Vector3(-5.0, 1.3, -19.3)],
	["09_around_village", 0.87, Vector3(-1.5, 0.05, -15.9), Vector3(-5.0, 1.0, -16.6)],
	["10_final", 0.95, START_FEET, START_LOOK],
	["11_landed", 1.0, Vector3(-1.5, 0.05, -13.4), Vector3(-5.0, 1.4, -14.2)],
	["12_body", 1.0, AISLE, Vector3(0.0, 0.2, -12.9)],
	["13_rear_wall", 0.3, Vector3(0.0, 0.05, -13.5), Vector3(0.0, 1.2, -9.5)],
	["14_front_screens", 0.3, Vector3(0.0, 0.05, -19.8), Vector3(0.0, 1.9, -23.4)],
	["15_seat_backs", 0.3, Vector3(1.5, 0.05, -14.5), Vector3(3.0, 0.9, -19.5)],
]
## The passengers going back to their seats for --intro-shots: [name, seconds waited before it, feet, look].
const RETURN_SHOTS: Array = [
	["16_return_walking", 5.0, Vector3(0.0, 0.05, -17.0), Vector3(2.0, 0.8, -12.0)],
	["17_return_front", 6.0, Vector3(0.0, 0.05, -19.0), Vector3(-2.3, 0.8, -22.6)],
	["18_return_rear", 1.0, Vector3(0.0, 0.05, -11.2), Vector3(2.3, 0.8, -13.8)],
	["19_call_screen", 1.0, Vector3(0.0, 0.05, -20.5), Vector3(0.0, 2.64, -25.2)],
	["20_middle_screens", 1.0, Vector3(0.0, 0.05, -11.5), Vector3(0.0, 2.3, -16.5)],
]
## Seconds of the way run for the opening's trails shot (--intro-shots).
const SHOT_TRAILS_S := 1.5
## Points of the opening shot for --intro-shots: [name, seconds into it].
const FLY_SHOTS: Array = [["00a_fly_start", 0.0], ["00b_fly_flank", 8.0], ["00c_fly_hull", 13.5],
		["00d_fly_window", 16.0], ["00e_fly_inside", 17.6]]
## For a shot: the longest wait for the ground around it, and the pause after it is built (s).
const SHOT_GROUND_WAIT_S := 25.0
const SHOT_SETTLE_S := 1.5
## The film look over the picture: a vignette (no grain: on the bright planet it read as dust).
const FILM_SHADER := """
shader_type canvas_item;
uniform float vignette = 0.5;
void fragment() {
	vec2 p = (UV - 0.5) * vec2(1.0, 0.82);
	float dark = smoothstep(0.32, 0.86, length(p)) * vignette;
	COLOR = vec4(0.0, 0.0, 0.0, dark);
}
"""

var _session := StageSession.new()
var _probe: TileServiceProbe = null
var _world: Node3D = null
var _planet: Planet = null
var _shuttle: Node3D = null
var _walker: CharacterBody3D = null
var _approach: RefCounted = null
var _sound: Node3D = null
var _fly_in: Camera3D = null
var _plasma: Node3D = null
var _engines: Node3D = null
var _trails: Node3D = null
var _dust: GPUParticles3D = null
var _seats: Node = null
var _pointer: Node = null
var _overlay: CanvasLayer = null
var _village_local: Vector3 = Vector3.ZERO
## The thread of _warm_ground, joined on leaving.
var _ground_thread: Thread = null
var _t: float = 0.0
var _running: bool = false
var _ending: bool = false
## The wait for the first picture's pipelines (_pipelines_compiled), null when none.
var _pipelines: PipelineMarker = null
var _fade: ColorRect = null
var _title: Label = null
var _title_after: Label = null
var _subtitle: Label = null
var _notice: Label = null
var _readback: SubViewport = null
var _caption: Label = null
var _bars: Array[ColorRect] = []
var _next_caption: int = 0
var _caption_age: float = INF
var _since_log: float = INF
var _bump_age: float = INF
var _args: Dictionary = {}
var _prompt: Label = null


func _ready() -> void:
	_args = _parse_args()
	_build_overlay()
	_silence_music()
	_probe = TileServiceProbe.new()
	_probe.start(PLANET_NAME)


func _exit_tree() -> void:
	if _probe != null:
		_probe.wait()
	if _pipelines != null:
		_pipelines.release()
	PerfTasks.wait_thread(_ground_thread, "intro_ground")
	MusicDirector.set_override(null)
	_session.end()


func _process(delta: float) -> void:
	if _probe != null and _probe.is_done():
		_probe.wait()
		var reachable: bool = _probe.ok
		_probe = null
		if not reachable:
			print("[IntroShuttle] terrain tile service unreachable: the ground will be flat.")
		_build()
	_lay_bars()
	if _running:
		_t = minf(_t + delta, _approach.duration_s)
		_update_captions(delta)
		_log_way(delta)
		if _t >= _approach.duration_s and not _ending:
			_end()
	_place_universe()
	_direct(delta)
	_fly(delta)
	_update_prompt()


## The shuttle on its way, and the universe around it so that the shuttle stands at the origin.
func _place_universe() -> void:
	if _shuttle == null:
		return
	_shuttle.transform = _approach.pose_at(_t)
	_world.transform = (_planet.transform * _shuttle.transform).affine_inverse()


## What the way does to the cabin right now: its sounds, its light, the shake of the eye.
func _direct(delta: float) -> void:
	if _sound == null or _approach == null:
		return
	_sound.advance(_t, delta)
	var heat: float = _sound.heat
	_plasma.set_heat(heat)
	_engines.set_thrust(_sound.thrust)
	_trails.set_thrust(_sound.thrust)
	var altitude: float = _approach.altitude_at(_t)
	_dust.set_altitude(altitude)
	var landing: float = 1.0 - smoothstep(LANDING_LIGHT_FULL_M, LANDING_LIGHT_FROM_M, altitude)
	var ceiling: float = lerpf(lerpf(CEILING_SPACE, CEILING_HOT, heat), CEILING_LANDING, landing)
	var now: float = Time.get_ticks_msec() / 1000.0
	# The hot air does not burn steadily: two slow waves and a fast one.
	var flicker: float = 0.72 + 0.16 * sin(now * 5.3) + 0.08 * sin(now * 13.1 + 1.7) + 0.04 * sin(now * 31.0)
	CabinScript.light_cabin(_shuttle, ceiling, lerpf(NIGHT_SPACE, NIGHT_LANDING, landing), heat * flicker)
	CabinScript.set_gear(_shuttle, 1.0 - smoothstep(GEAR_DOWN_FULL_M, GEAR_DOWN_FROM_M, altitude))
	_bump_age += delta
	var shake: float = deg_to_rad(SHAKE_HEAT_DEG * heat + SHAKE_AIR_DEG * sqrt(_sound.air)
			+ SHAKE_THRUST_DEG * maxf(_sound.thrust - 0.5, 0.0) * 2.0)
	var bump: float = 0.0
	if _bump_age < BUMP_S:  # not before the landing: its age is infinite until then, and so would be its cosine
		bump = deg_to_rad(BUMP_DEG) * (1.0 - _bump_age / BUMP_S) * cos(_bump_age * 26.0)
	_walker.view_shake = Vector3(
			shake * (sin(now * 23.1) + 0.6 * sin(now * 37.7 + 1.3)) / 1.6 + bump, 0.0,
			shake * (sin(now * 19.3 + 0.7) + 0.6 * sin(now * 41.9)) / 1.6)


func _build() -> void:
	var scene: PackedScene = await _load_world()
	if scene == null:
		return
	_world = scene.instantiate()
	_session.begin(_world)  # the universe root the sky reads, a frozen clock, the mouse
	_world.visible = false
	add_child(_world)
	_planet = _world.get_node(PLANET_NODE)
	var ground_ready: Array = [false]
	if _planet.planet_terrain != null:
		_planet.planet_terrain.initial_chunks_ready.connect(func() -> void: ground_ready[0] = true, CONNECT_ONE_SHOT)
		_planet.planet_terrain.unseen = true
	var village_dir: Vector3 = _village_dir()
	await _warm_ground(village_dir)
	if not is_inside_tree():
		return
	_village_local = village_dir * _ground(village_dir)
	_set_clock()
	if not await _place_village(village_dir):
		return
	_approach = ApproachScript.new()
	_approach.duration_s = float(_args.get("duration", _approach.duration_s))
	_approach.radius = _planet.planet_data.radius
	_approach.ground = _ground
	var frame := SurfaceFrame.new(_village_local, _planet.planet_data.radius, _ground)
	_approach.landing_dir = frame.dir_at(LANDING_DISTANCE_M, LANDING_BEARING_DEG)
	_approach.approach_bearing_deg = _bearing_from(_approach.landing_dir, village_dir) + 180.0
	# Where it comes from: drawn for each intro on the sunlit side, clear of the moons and the stations (the
	# same draw in shots).
	var rng := RandomNumberGenerator.new()
	if _args.has("shots"):
		rng.seed = 1
	else:
		rng.randomize()
	var sun: float = fposmod(_bearing_from(_approach.landing_dir, _sun_dir()), 360.0)
	var far: float = WayPickerScript.pick(_approach, _planet, _planet.scene_file_path.get_file().get_basename(),
			_session.game_time(), sun, rng)
	print("[IntroShuttle] the shuttle comes from %.0f deg (the sun at %.0f deg)" % [far, sun])
	_shuttle = CabinScript.build()
	if _shuttle == null:
		return
	_planet.add_child(_shuttle)
	_sound = SoundScript.new()
	_sound.name = "Sound"
	_shuttle.add_child(_sound)
	_sound.set_quiet(true)  # silent through the loading and the title on black, until the camera is aboard
	_sound.setup(_approach)
	_plasma = PlasmaScript.new()
	_shuttle.add_child(_plasma)
	_engines = EngineFlamesScript.new()
	_shuttle.add_child(_engines)
	_trails = EngineTrailsScript.new()
	_trails.mouths.assign(EngineFlamesScript.NOZZLES)
	_trails.width_m = EngineFlamesScript.MOUTH_RADIUS_M * 1.6
	_trails.along_axis = true  # its nose is pitched and rolled off its way for the picture
	_shuttle.add_child(_trails)
	_dust = SpaceDustScript.new()
	_shuttle.add_child(_dust)
	_walker = WalkerScript.new()
	_shuttle.add_child(_walker)
	_walker.place(START_FEET, START_LOOK)
	ClientSky.attach(_walker)
	_add_cabin_parts()
	if not _args.has("shots"):
		_seats.sit()
	_hush(true)
	_t = clampf(float(_args.get("at", 0.0)), 0.0, 1.0) * _approach.duration_s
	while _next_caption < CAPTIONS.size() and float(CAPTIONS[_next_caption][0]) * _approach.duration_s < _t:
		_next_caption += 1
	_place_universe()
	var waited: float = 0.0
	while waited < READY_TIMEOUT_S and not ground_ready[0]:
		await get_tree().process_frame
		if not is_inside_tree():
			return
		waited += get_process_delta_time()
	# Hidden until its pipelines are compiled, as the menu stage's world: drawn at once, its first frame waited for
	# every one of them, the splash frozen (38 s on 4 threads at a first launch, 2026-12-16).
	await _pipelines_compiled()
	if not is_inside_tree():
		return
	_world.visible = true
	if _planet.planet_terrain != null:
		_planet.planet_terrain.unseen = false
	_fit_passengers()
	# Opened from the main menu, the intro loaded behind GameOrchestrator's splash: lift it, as the menu stage does.
	LoadingSplash.hide(get_tree())
	LoadingSplash.say(get_tree(), "%%MENU_LOADING")
	print("[IntroShuttle] live after %.1f s (ground %s), landing %.0f m from %s: sun %.0f deg over it, final from %.0f deg, "
			% [waited, "ready" if ground_ready[0] else "late", LANDING_DISTANCE_M, VILLAGE_POI,
			StageClock.sun_elevation(_planet, _village_local), fposmod(_approach.approach_bearing_deg, 360.0)]
			+ "%.0f deg turned around the village, %.0f s, lowest %s" % [_approach.sweep_deg, _approach.duration_s,
			_lowest_clearance()])
	if _args.has("shots"):
		_fade.color.a = 0.0
		_notice.modulate.a = 0.0
		_show_title("", "")
		_take_shots(String(_args["shots"]))
		return
	_open()


## Wait until the pipelines of what the last render met are compiled, the frames going on (PipelineMarker).
func _pipelines_compiled() -> void:
	LoadingSplash.status(get_tree(), "%%LOADING_SHADERS")
	await RenderingServer.frame_post_draw
	_pipelines = PipelineMarker.new("intro_shuttle")
	_pipelines.start()
	while not _pipelines.done():
		await get_tree().process_frame
		if not is_inside_tree():
			return  # _exit_tree waits for the marker
	_pipelines = null


## The opening: the title on black a moment, then the picture comes on the shot from outside, with the
## music; the way starts with the title.
func _open() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_running = true
	_start_fly_in()
	var tween := create_tween()
	tween.tween_interval(OPENING_NAME_S)
	tween.tween_property(_title, "modulate:a", 0.0, OPENING_DISSOLVE_S)
	tween.parallel().tween_property(_title_after, "modulate:a", 1.0, OPENING_DISSOLVE_S)
	tween.tween_interval(OPENING_HOLD_S)
	tween.tween_callback(_on_picture_comes)
	tween.tween_property(_fade, "color:a", 0.0, OPENING_FADE_S)
	tween.parallel().tween_property(_title_after, "modulate:a", 0.0, OPENING_FADE_S * 0.6)
	tween.parallel().tween_property(_subtitle, "modulate:a", 0.0, OPENING_FADE_S * 0.6)
	tween.parallel().tween_property(_notice, "modulate:a", 0.0, OPENING_FADE_S * 0.6)


## The shot from outside, still until the picture comes: the player has no hand on the passenger meanwhile,
## and sees their head.
func _start_fly_in() -> void:
	_fly_in = FlyInScript.new()
	_fly_in.name = "FlyIn"
	_shuttle.add_child(_fly_in)
	_fly_in.begin(_eyes(), _walker.camera.fov)
	_fly_in.make_current()
	_walker.input_enabled = false
	_walker.head_hidden = false
	_fly_in.set_process(false)
	_hush(true)


## Not a sound of the cabin (its hum, its air, its screens) until the camera is in it: from outside the shuttle
## is heard only flying by. The passenger's steps are silent as long as they have no hand on them (IntroWalker).
func _hush(on: bool) -> void:
	_sound.set_quiet(on)
	for hum: Node in _shuttle.find_children(String(ScreenHum.NODE_NAME), "AudioStreamPlayer3D", true, false):
		hum.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
		if on:
			(hum as AudioStreamPlayer3D).stop()


## The passenger's eyes in the shuttle's frame.
func _eyes() -> Transform3D:
	return _shuttle.global_transform.affine_inverse() * _walker.camera.global_transform


func _on_picture_comes() -> void:
	_fit_passengers()  # again: some bodies are dressed only now
	MusicDirector.set_override(load(MUSIC) as MusicPlaylist)
	if _fly_in != null:
		_fly_in.begin(_eyes(), _walker.camera.fov)  # again: the seated eye is in the head, posed only now
		_fly_in.set_process(true)
		_hush(true)  # again: a screen built since (the dispenser's) has its hum now


## The shot from outside goes on; in the eyes, the player takes over.
func _fly(delta: float) -> void:
	if _fly_in == null or not _fly_in.is_processing():
		return
	var done: bool = _fly_in.advance(delta)
	_walker.head_hidden = _fly_in.distance_to_eyes() < FlyInScript.HEAD_HIDE_M
	if not done:
		return
	_walker.camera.make_current()
	_walker.head_hidden = true
	_walker.input_enabled = not _ending
	_fly_in.queue_free()
	_fly_in = null
	_hush(false)
	print("[IntroShuttle] in the passenger's eyes at %.0f s of the way" % _t)


## The seat (IntroSeatRules), the crosshair (IntroCabinPointer), the cabin's screens and dispenser
## (IntroCabinFurnishing) and what the passengers say (PassengerLines), each its own part, handed what it reads
## of the way.
func _add_cabin_parts() -> void:
	_add_pointer(FurnishingScript.furnish(_shuttle, _approach, func() -> float: return _t, _planet, _village_local))
	_seats = SeatRulesScript.new()
	_seats.walker = _walker
	_seats.shuttle = _shuttle
	_seats.way_part = func() -> float: return _t / _approach.duration_s if _running else 0.0
	_seats.heat = func() -> float: return _sound.heat
	_seats.in_control = _in_control
	add_child(_seats)
	PromptsScript.offer_hints(self, _overlay, _on_foot, func() -> bool: return _in_control() and _walker.is_seated())
	var gaze: Node3D = GazeScript.new()
	gaze.camera = _walker.camera
	_shuttle.add_child(gaze)
	var lines: Node3D = LinesScript.new()
	lines.camera = _walker.camera
	lines.active = _in_control
	_shuttle.add_child(lines)


func _add_pointer(dispenser: Node3D) -> void:
	_pointer = PointerScript.new()
	_pointer.camera = _walker.camera
	_pointer.dispenser = dispenser
	_pointer.active = _on_foot
	_pointer.add_dot(_overlay)
	add_child(_pointer)


## The prompt at the bottom (the crosshair's offer first, on foot, then the seat's).
func _update_prompt() -> void:
	if _seats == null:
		_prompt.text = ""
		return
	var offer: String = _pointer.prompt() if _on_foot() else ""
	_prompt.text = offer if offer != "" else _seats.prompt()


## Whether the player has their hand on the passenger, on their feet: the opening shot over, not the end.
func _on_foot() -> bool:
	return _in_control() and not _walker.is_seated()


func _in_control() -> bool:
	return _walker != null and _walker.input_enabled and _fly_in == null and not _ending and not _args.has("shots")


## The passengers' bodies on their seats and the rail (ShuttleCabin.fit_passengers).
func _fit_passengers() -> void:
	print("[IntroShuttle] passengers fitted: %s" % CabinScript.fit_passengers(_shuttle))


## The village's direction from the planet's centre, from the POI data (planet-local, unit).
func _village_dir() -> Vector3:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(POI_FILE))
	if data is Dictionary:
		for poi: Variant in (data as Dictionary).get("pois", []):
			if poi is Dictionary and String((poi as Dictionary).get("name", "")) == VILLAGE_POI:
				return HEALPix.lonlat2vec(float(poi["lon"]), float(poi["lat"])).normalized()
	push_error("[IntroShuttle] %s not found in %s" % [VILLAGE_POI, POI_FILE])
	return Vector3.UP


## The game's mining village, as a local copy: no server sends its apartments, nothing in it simulates.
## Its pieces enter the tree one after the other, PLACE_BUDGET_MS a frame, behind the splash: its 13 900 nodes at once
## held the main thread 3 to 5 s. The game brings them one by one too (PoiVillages). False when left meanwhile.
func _place_village(village_dir: Vector3) -> bool:
	var scene: PackedScene = await _load_scene(VILLAGE_SCENE)
	if scene == null:
		return is_inside_tree()
	var village := scene.instantiate() as Node3D
	await get_tree().process_frame
	if not is_inside_tree():
		village.free()
		return false
	var frame := SurfaceFrame.new(_village_local, _planet.planet_data.radius, _ground)
	village.name = "VillageCopy"
	village.transform = Transform3D(frame.basis_at(village_dir, 0.0), _village_local)
	# The layout's own pads first: a building's pad stands down only if it finds them there (inside_another_pad).
	var pieces: Array[Node] = village.get_children().filter(func(n: Node) -> bool: return n is TerrainPad)
	pieces.append_array(village.get_children().filter(func(n: Node) -> bool: return not n is TerrainPad))
	for piece in pieces:
		village.remove_child(piece)
	# The village at the origin while it is built: frames go by, and at its place on the orbit (1e11 m) the physics
	# engine's boxes, single precision, would all overlap.
	_world.transform = (_planet.transform * village.transform).affine_inverse()
	_planet.add_child(village)
	var frame_start: int = Time.get_ticks_usec()
	for i in pieces.size():
		var piece: Node = pieces[i]
		if piece is SpawnBuilding:
			(piece as SpawnBuilding).build_on_ready = true
		ReplicaDress.prepare(piece, true)
		village.add_child(piece)
		if Time.get_ticks_usec() - frame_start > PLACE_BUDGET_MS * 1000:
			await get_tree().process_frame
			if not is_inside_tree():
				for left: Node in pieces.slice(i + 1):
					left.free()  # in no tree: nothing else frees them
				return false
			frame_start = Time.get_ticks_usec()
	_world.transform = Transform3D.IDENTITY  # what follows reads the universe where it is
	return true


## The clock frozen at the director's hour: the evening's low sun at the village, or --intro-hour.
func _set_clock() -> void:
	Globals.debug_time_offset = _session.game_time()
	_planet.place_now()
	if _args.has("hour"):
		StageClock.set_hour(_planet, _village_local, float(_args["hour"]))
	elif StageClock.set_sun_elevation(_planet, _village_local, SUN_ELEVATION_DEG, false) < 0.0:
		print("[IntroShuttle] the sun never stands %.0f deg over %s: left at noon." % [SUN_ELEVATION_DEG, VILLAGE_POI])


## The star's direction from the planet's centre, planet-local (unit).
func _sun_dir() -> Vector3:
	var star := _world.get_node_or_null(STAR_NODE) as Node3D
	if star == null:
		return Vector3.UP
	return (_planet.transform.affine_inverse() * star.position).normalized()


## Ground distance from the centre along [param dir]: the carved relief and the biome's own (as the menu stage
## queries it before its chunks are drawn).
func _ground(dir: Vector3) -> float:
	var data: PlanetData = _planet.planet_data
	return data.carved_surface_dist(dir) + BiomeRelief.offset(dir, data.radius, data.biome_at(dir))


## Reads the ground at [param dir] a first time on a thread: the tiles and the dune mask it makes (0.2 to 0.4 s) are
## kept for the readings that follow.
func _warm_ground(dir: Vector3) -> void:
	var data: PlanetData = _planet.planet_data
	_ground_thread = PerfTasks.start_thread("intro:ground", func() -> void: data.carved_surface_dist(dir))
	while _ground_thread != null and _ground_thread.is_alive():
		await get_tree().process_frame
		if not is_inside_tree():
			return  # _exit_tree has joined it
	PerfTasks.wait_thread(_ground_thread, "intro_ground")


## Bearing (degrees from north) at [param from_dir] towards [param to_dir].
func _bearing_from(from_dir: Vector3, to_dir: Vector3) -> float:
	var frame := SurfaceFrame.new(from_dir, 1.0, func(_d: Vector3) -> float: return 1.0)
	return frame.bearing_to(to_dir)


## How close to the relief the way comes on its last part, as text: the altitude is counted above the
## landing point, a mountain on the way would not move it.
func _lowest_clearance() -> String:
	var lowest: float = INF
	var at_s: float = 0.0
	var t: float = _approach.duration_s * 0.6
	while t < _approach.duration_s * 0.97:
		var pos: Vector3 = _approach.position_at(t)
		var clearance: float = pos.length() - _ground(pos.normalized())
		if clearance < lowest:
			lowest = clearance
			at_s = t
		t += 1.0
	return "%.0f m over the relief at %.0f s" % [lowest, at_s]


## One line of the way every LOG_EVERY_S: where the shuttle is, what the cabin hears.
func _log_way(delta: float) -> void:
	_since_log += delta
	if _since_log < LOG_EVERY_S:
		return
	_since_log = 0.0
	var bus: int = AudioServer.get_bus_index(Sfx3D.SFX_BUS)
	print("[IntroShuttle] %3.0f s: %.1f km up, %.1f km left, %.0f m/s, roll %+.0f deg, thrust %.2f, heat %.2f, sfx peak %.0f dB"
			% [_t, _approach.altitude_at(_t) / 1000.0, _approach.ground_left_at(_t) / 1000.0, _approach.speed_at(_t),
			_approach.roll_deg_at(_t), _sound.thrust, _sound.heat,
			AudioServer.get_bus_peak_volume_left_db(bus, 0) if bus != -1 else -INF])


## The captions of the way, each at its part of it.
func _update_captions(delta: float) -> void:
	_caption_age += delta
	if _next_caption < CAPTIONS.size() and _t >= float(CAPTIONS[_next_caption][0]) * _approach.duration_s:
		_caption.text = tr(String(CAPTIONS[_next_caption][1])).to_upper()
		_caption_age = 0.0
		_next_caption += 1
	var shown: float = minf(_caption_age, CAPTION_S - _caption_age) / CAPTION_FADE_S
	_caption.modulate.a = clampf(shown, 0.0, 1.0)


## The shuttle stands on its legs: its engines stop, the fade to black, the village's name, the way back.
func _end() -> void:
	_ending = true
	_sound.touch_down()
	_bump_age = 0.0
	var tween := create_tween()
	tween.tween_interval(LANDED_HOLD_S)
	tween.tween_callback(func() -> void: _walker.input_enabled = false)
	tween.tween_property(_fade, "color:a", 1.0, FADE_S)
	tween.tween_callback(_show_title.bind(VILLAGE_POI, tr("%%INTRO_SHUTTLE_ARRIVAL")))
	tween.tween_interval(TITLE_S)
	tween.tween_callback(_finish)


func _finish() -> void:
	print("[IntroShuttle] the way is over")
	if _args.has("quit"):
		get_tree().quit()
		return
	GameOrchestrator.intro_finished()


## Esc with the mouse free (the walker took the first one) skips the intro. The seat's and the crosshair's keys
## are their parts' (IntroSeatRules, IntroCabinPointer).
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and not _args.has("shots"):
		get_viewport().set_input_as_handled()
		_running = false
		GameOrchestrator.intro_finished()


func _take_shots(folder: String) -> void:
	_walker.input_enabled = false
	DirAccess.make_dir_recursive_absolute(folder)
	await _take_fly_shots(folder)
	await _take_seated_shot(folder)
	for shot: Array in SHOTS:
		_t = float(shot[1]) * _approach.duration_s
		_walker.place(shot[2], shot[3])
		_place_universe()
		var waited: float = 0.0
		var terrain: PlanetTerrain = _planet.planet_terrain
		while waited < SHOT_GROUND_WAIT_S:
			await get_tree().process_frame
			waited += get_process_delta_time()
			if waited > 2.0 and terrain != null and terrain.built_fraction() >= 0.98:
				break
		var settle: float = 0.0
		var frames: int = 0
		while settle < SHOT_SETTLE_S:
			await get_tree().process_frame
			settle += get_process_delta_time()
			frames += 1
		await RenderingServer.frame_post_draw
		await _save_shot(folder, String(shot[0]))
		print("[IntroShuttle] shot %s: %.1f km up, %.0f m/s, roll %+.0f deg, turn %+.1f deg/s, heat %.2f, ground %s, %.0f fps"
				% [shot[0], _approach.altitude_at(_t) / 1000.0, _approach.speed_at(_t), _approach.roll_deg_at(_t),
				_approach.turn_rate_deg_at(_t), _sound.heat, terrain.built_text() if terrain != null else "-",
				frames / settle])
	await _take_return_shots(folder)
	print("[IntroShuttle] shots done")
	get_tree().quit()


## The passenger in their seat, looking ahead (the badge, the route screen), then back on their feet.
func _take_seated_shot(folder: String) -> void:
	_seats.sit()
	await _settle(SHOT_SETTLE_S * 2.0)
	await RenderingServer.frame_post_draw
	await _save_shot(folder, "00f_seated")
	print("[IntroShuttle] shot 00f_seated: eye at %s (shuttle frame)" % _eyes().origin.snappedf(0.01))


## The standing passengers called back to their seats: halfway, then sat, seen from the aisle.
func _take_return_shots(folder: String) -> void:
	SeatRulesScript.send_passengers_to_seats(_shuttle)
	for screen: Node in FurnishingScript.announce_screens_of(_shuttle):
		screen.set_call(true)
	for shot: Array in RETURN_SHOTS:
		_walker.place(shot[2], shot[3])
		await _settle(float(shot[1]))
		await RenderingServer.frame_post_draw
		await _save_shot(folder, String(shot[0]))
		print("[IntroShuttle] shot %s" % shot[0])
	# A passenger looks up at the player standing by them (PassengerGaze).
	var seat: Array = [2, 3]
	_walker.place(CabinScript.aisle_beside(seat) + Vector3(0.0, 0.05, -0.7),
			CabinScript.seat_transform(seat).origin + Vector3(0.0, 1.0, 0.0))
	await _settle(2.0)
	await RenderingServer.frame_post_draw
	await _save_shot(folder, "21_gaze")


## The opening shot at its FLY_SHOTS points, the way at its start.
func _take_fly_shots(folder: String) -> void:
	_t = 0.0
	_place_universe()
	_start_fly_in()
	await _settle(SHOT_GROUND_WAIT_S * 0.4)
	_fit_passengers()
	for shot: Array in FLY_SHOTS:
		_fly_in.show_at(float(shot[1]))
		_walker.head_hidden = _fly_in.distance_to_eyes() < FlyInScript.HEAD_HIDE_M
		await _settle(SHOT_SETTLE_S)
		await RenderingServer.frame_post_draw
		await _save_shot(folder, String(shot[0]))
		var sun := _walker.get_node_or_null(^"PlayerSunLight") as DirectionalLight3D
		print("[IntroShuttle] shot %s: %.1f s into the opening, camera at %s, sun %s" % [shot[0], float(shot[1]),
				_fly_in.position, "none" if sun == null else "%s %.2f from %s (shuttle frame)" % [sun.visible,
				sun.light_energy, (_shuttle.global_transform.basis.inverse() * sun.global_transform.basis.z).snappedf(0.01)]])
	# The engine trails need the way to run: a moment of it, seen from the first shot's place.
	_fly_in.show_at(float(FLY_SHOTS[0][1]))
	var ran: float = 0.0
	while ran < SHOT_TRAILS_S:
		await get_tree().process_frame
		_t += get_process_delta_time()
		ran += get_process_delta_time()
	await RenderingServer.frame_post_draw
	await _save_shot(folder, "00g_fly_trails")
	_t = 0.0
	_walker.camera.make_current()
	_walker.head_hidden = true
	_fly_in.queue_free()
	_fly_in = null
	_hush(false)


func _settle(seconds: float) -> void:
	var waited: float = 0.0
	while waited < seconds:
		await get_tree().process_frame
		waited += get_process_delta_time()


## The picture as the player sees it, as the game's capture key (F7, Screenshot) reads it: the window holds
## linear colour, saved raw it comes out far too dark (ScreenReadback).
func _save_shot(folder: String, shot_name: String) -> void:
	if _readback == null:
		_readback = ScreenReadback.new()
		add_child(_readback)
	var image: Image = await _readback.capture(get_tree().root)
	image.convert(Image.FORMAT_RGB8)
	image.save_png(folder.path_join(shot_name + ".png"))


## The scene at [param path], loaded beside the main thread. Null when left meanwhile, or when it does not load.
func _load_scene(path: String) -> PackedScene:
	if ResourceLoader.load_threaded_request(path, "", false) != OK:
		push_error("[IntroShuttle] cannot load %s" % path)
		return null
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await get_tree().process_frame
		if not is_inside_tree():
			return null
	var scene := ResourceLoader.load_threaded_get(path) as PackedScene
	if scene == null:
		push_error("[IntroShuttle] %s did not load" % path)
	return scene


func _load_world() -> PackedScene:
	var scene: PackedScene = await _load_scene(WORLD_SCENE)
	if scene == null:
		return null
	# The planet's data on a thread, as the menu stage does (or what is left of it, the menu having started it).
	var data: PlanetData = MenuStageScript.planet_data_of(scene)
	if data != null:
		data.start_preparing()
		while data.is_preparing():
			await get_tree().process_frame
			if not is_inside_tree():
				return null
	return scene


## Silence from the start of the loading (a playlist with no track): the music comes with the opening shot.
## A lone scene run from the editor never had the music started (GameOrchestrator does it on a real client):
## start it here.
func _silence_music() -> void:
	if not MusicDirector.is_processing():
		MusicDirector.start()
	MusicDirector.set_override(MusicPlaylist.new())


## Over the picture, from the back: the film look, the black of the fades, the cinema bars, the texts.
func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	_overlay = layer
	var look := ColorRect.new()
	var shader := Shader.new()
	shader.code = FILM_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	look.material = material
	_cover(look)
	layer.add_child(look)
	_fade = ColorRect.new()
	_fade.color = Color(0.0, 0.0, 0.0, 1.0)  # the intro opens on black
	_cover(_fade)
	layer.add_child(_fade)
	for i in 2:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(bar)
		_bars.append(bar)
	_title = _label(64, 14, Color(1.0, 1.0, 1.0))
	_title.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title.anchor_bottom = 0.5
	_title.offset_bottom = -4.0
	layer.add_child(_title)
	_title_after = _label(64, 14, Color(1.0, 1.0, 1.0))
	_title_after.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_title_after.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title_after.anchor_bottom = 0.5
	_title_after.offset_bottom = -4.0
	_title_after.text = tr(PLANET_NAME_KEY).to_upper()
	_title_after.modulate.a = 0.0
	layer.add_child(_title_after)
	_subtitle = _label(22, 8, Color(0.78, 0.8, 0.84))
	_subtitle.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_subtitle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_subtitle.anchor_top = 0.5
	_subtitle.offset_top = 14.0
	layer.add_child(_subtitle)
	# Under the title on black: what this is, so that nobody takes it for the finished game.
	_notice = _label(15, 1, Color(0.55, 0.57, 0.6))
	_notice.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_notice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.text = tr(PROTOTYPE_NOTICE_KEY)
	layer.add_child(_notice)
	_caption = _label(18, 6, Color(0.86, 0.88, 0.9))
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_caption.modulate.a = 0.0
	layer.add_child(_caption)
	_prompt = _label(20, 2, Color(0.95, 0.96, 0.98))
	_prompt.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_prompt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_prompt)
	_show_title(tr(PLANET_CODE_KEY).to_upper(), tr("%%INTRO_SHUTTLE_SUBTITLE"))
	_lay_bars()


func _cover(rect: ColorRect) -> void:
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE


## A film title's letters: capitals, spaced out ([param spacing] pixels between glyphs).
func _label(size: int, spacing: int, colour: Color) -> Label:
	var label := Label.new()
	var font := FontVariation.new()
	font.base_font = ThemeDB.fallback_font
	font.spacing_glyph = spacing
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", colour)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


## The big line and the small one under it, in the middle of the picture ("" hides one).
func _show_title(title: String, subtitle: String) -> void:
	_title.text = title
	_title.modulate.a = 1.0
	_title_after.modulate.a = 0.0
	_subtitle.text = subtitle.to_upper()
	_subtitle.modulate.a = 1.0


## The cinema bars for the window as it is now, and the caption just over the lower one.
func _lay_bars() -> void:
	var size: Vector2 = get_viewport().get_visible_rect().size
	var bar: float = clampf((size.y - size.x / FILM_ASPECT) * 0.5, size.y * BAR_MIN_SHARE, size.y * BAR_MAX_SHARE)
	_bars[0].position = Vector2.ZERO
	_bars[0].size = Vector2(size.x, bar)
	_bars[1].position = Vector2(0.0, size.y - bar)
	_bars[1].size = Vector2(size.x, bar)
	_caption.offset_left = size.x * 0.045
	_caption.offset_bottom = -bar - size.y * 0.035
	_prompt.offset_bottom = -bar - size.y * 0.035
	_notice.offset_bottom = -bar - size.y * 0.035
	_notice.offset_left = size.x * 0.15
	_notice.offset_right = -size.x * 0.15


## The --intro-* arguments given after `--`.
static func _parse_args() -> Dictionary:
	var found: Dictionary = {}
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--intro-quit":
			found["quit"] = true
		elif arg.begins_with("--intro-") and arg.contains("="):
			var key: String = arg.trim_prefix("--intro-").get_slice("=", 0)
			found[key] = arg.get_slice("=", 1)
	return found
