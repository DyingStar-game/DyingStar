class_name MediumBench
extends Node
## A repeatable measure of the dust drawn as volumes -- a dust wall, a volcano's smoke, dust devils -- where they
## cross: on the menu stage's Tarsis 3, offline, by the volcano nearest SEED_LONLAT. Four fixed views (VIEWS), each
## measured once per MODES entry in the same run: "none" (the volumes not drawn), then each way of drawing them. A
## way's cost is its GPU time minus "none"'s, at the same pose, under the same sky.
##
## The same wall, devils and moment of the eruption every run: the wall and the devils are data set here
## (ForcedDustWall, DustDevilProp: read offline as in a game), the smoke is taken ERUPTION_S into the first
## eruption after CLOCK_BASE. Each window is boiled down by BenchmarkStats; the report lands in
## user://benchmarks/medium_bench_<stamp>.txt and the game quits.
##
## Launched with `--medium-bench` (after `--`, or anywhere), like VillageBench. `--bench-shots` saves a picture of
## each window (user://benchmarks/shots/medium_<view>_<mode>.png), with the colours the player sees.

const ARG := "--medium-bench"
const SHOTS_ARG := "--bench-shots"
## By path, not by class name: a class added without a re-import is not known by its name yet.
const MediumPassScript := preload("res://scenes/player/medium_pass.gd")
## Where the volcano is looked for, (longitude, latitude) in degrees: the active one nearest it (it was the one
## south-west of the spawn plateau, where a wall was seen drawn over the smoke it ran behind, 2026-12-01).
const SEED_LONLAT := Vector2(-39.79, 24.37)
## The window every run is measured in: borderless, this size, no vsync, no frame cap (VillageBench's).
const WINDOW_SIZE := Vector2i(1920, 1080)
## The stage's clock is frozen (time_scale 0), which leaves the smoke's own clock undefined (a division by it):
## this small a scale keeps the sky still (a microsecond a second) and the smoke's clock running.
const TIME_SCALE := 1e-6
## The smoke's clock starts this long (s) into the first eruption found after CLOCK_BASE (s since the epoch): its
## column and umbrella are full (a puff lives VolcanoPlumeModel.LIFE, 600 s).
const CLOCK_BASE := 1.8e9
const ERUPTION_S := 600.0
const ERUPTION_SCAN_S := 14.0 * 86400.0
## How long the volcano's node is waited for (s) before it is built here: the terrain makes it with the chunk
## that owns its summit, once fine enough.
const VOLCANO_WAIT_S := 25.0
## How long the modifier tiles round SEED_LONLAT are waited for (s): they are streamed, the first read only asks.
const VOLCANO_TILES_WAIT_S := 30.0
## Seconds before anything is measured: the ground under the eye arrives, the wall reads its ground, the
## shaders of the volumes compile.
const SETTLE_S := 12.0
## Each window: seconds to settle at its pose, then seconds measured.
const SHOT_SETTLE_S := 2.5
const SHOT_S := 6.0
## The sun's height (degrees) for each light.
const LIGHTS := {"day": 35.0, "night": -25.0}
## The ways the volumes are drawn, each measured at every view. "old": each its own transparent object; "new": the
## walls and the smoke in one pass (MediumPass), the devils still their own.
const MODES := ["none", "old", "new"]
## The wall: its front WALL_AT (metres from the vent, bearing) away, across the line from the first two views' eyes
## to the vent, running away from the second's (WALL_BEARING_DEG, degrees clockwise from north), standing still
## (speed 0): before the smoke from "wall_plume", behind it from "plume_wall".
const WALL_AT := Vector2(4000.0, 55.0)
const WALL_BEARING_DEG := 55.0
const WALL_LENGTH_M := 30000.0
const WALL_HEIGHT_M := 2200.0
## The devils: DEVIL_COUNT on rings round a place DEVILS_AT (metres from the vent, bearing) away.
const DEVILS_AT := Vector2(9000.0, 150.0)
const DEVIL_COUNT := 12
## The views: [light, wall, devils, eye, look], eye and look as (metres from the vent along the ground, bearing in
## degrees, metres over the ground).
const VIEWS := {
	# The wall crossing the smoke: before it on one side of the screen, behind it on the other.
	"wall_plume": ["day", true, false, Vector3(13000.0, 55.0, 1500.0), Vector3(0.0, 0.0, 2500.0)],
	# The same from the other side and from high (as the bug of 2026-12-01 was seen, a god mode at 10 km): the smoke
	# before the wall behind it, which was drawn over it.
	"plume_wall": ["day", true, false, Vector3(13000.0, 235.0, 8000.0), Vector3(0.0, 0.0, 1500.0)],
	# The eye in the wall's dust, looking along its front toward the smoke.
	"in_wall": ["day", true, false, Vector3(6000.0, 12.0, 150.0), Vector3(0.0, 0.0, 1800.0)],
	# The smoke alone, close under its column.
	"plume_close": ["day", false, false, Vector3(3500.0, 200.0, 500.0), Vector3(0.0, 0.0, 3000.0)],
	# The devils on the plain, the smoke behind them.
	"devils": ["day", false, true, Vector3(9700.0, 152.0, 25.0), Vector3(8200.0, 148.0, 250.0)],
	# By night: the wall and the devils in the vent's glow.
	"night_glow": ["night", true, true, Vector3(7000.0, 60.0, 900.0), Vector3(0.0, 0.0, 1500.0)],
}

const ROW_HEAD := "%-12s %-6s %7s %7s %7s %7s %7s %7s %8s"
const ROW := "%-12s %-6s %7.1f %7.2f %7.2f %7.2f %7.2f %7.2f %8.2f"

var _planet: Planet
var _rig: StageRig
var _volcano: VolcanoRelief.Volcano
var _frame: SurfaceFrame
var _ground: Callable
var _plume: VolcanoPlume
var _wall: ForcedDustWall
var _devils: Array[DustDevilProp] = []
var _readback: ScreenReadback = null
## [view, mode, window] of each window measured.
var _results: Array = []


## True when this run is a bench.
static func wanted() -> bool:
	return ARG in OS.get_cmdline_user_args() or ARG in OS.get_cmdline_args()


## Set up by the stage once it is live: its planet, its camera rig and the ground as the chunks draw it.
func setup(planet: Planet, rig: StageRig, ground: Callable) -> void:
	_planet = planet
	_rig = rig
	_ground = ground


func _ready() -> void:
	ClientPerf.set_process(false)  # its census would land in the windows
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	DisplayServer.window_set_size(WINDOW_SIZE)
	DisplayServer.window_set_position(Vector2i.ZERO)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	Globals.time_scale = TIME_SCALE
	_run.call_deferred()


func _run() -> void:
	var data: PlanetData = _planet.planet_data
	# The volcanoes are in the streamed modifier tiles: a first read asks for a tile and finds nothing yet.
	var waited := 0.0
	_volcano = nearest_volcano(data, SEED_LONLAT)
	while _volcano == null and waited < VOLCANO_TILES_WAIT_S:
		await _wait(0.5)
		waited += 0.5
		_volcano = nearest_volcano(data, SEED_LONLAT)
	if _volcano == null:
		push_error("[MediumBench] no active volcano on the planet")
		get_tree().quit(1)
		return
	_frame = SurfaceFrame.new(_volcano.c * data.radius, data.radius, _ground)
	print("[MediumBench] volcano %s at %s" % [VolcanoFeatures.key_of(_volcano), HEALPix.vec2lonlat(_volcano.c)])
	var first: Array = VIEWS[VIEWS.keys()[0]]
	_rig.frame(_point(first[3]), _point(first[4]))
	StageClock.set_sun_elevation(_planet, _volcano.c * data.radius, float(LIGHTS["day"]))
	await _find_plume()
	_start_eruption()
	await _wait(SETTLE_S)
	var light := ""
	for view: String in VIEWS:
		var spec: Array = VIEWS[view]
		if spec[0] != light:
			light = spec[0]
			StageClock.set_sun_elevation(_planet, _volcano.c * data.radius, float(LIGHTS[light]))
		_set_wall(spec[1])
		_set_devils(spec[2])
		_rig.frame(_point(spec[3]), _point(spec[4]))
		await _wait(SETTLE_S if spec[1] or spec[2] else SHOT_SETTLE_S)  # a wall reads its ground, then rises into view
		for mode: String in MODES:
			await _draw_as(mode)
			await _shot(view, mode)
	await _draw_as(MODES[MODES.size() - 1])
	_write_report()
	get_tree().quit()


## The active volcano nearest [param lonlat] on the whole planet, or null when it has none. Read off the
## modifier pack's level-1 tiles, which hold every volcano (PlanetData.dm_volcano_signature reads them so): the
## finer tiles are streamed and only hold the volcanoes whose relief reaches them.
static func nearest_volcano(data: PlanetData, lonlat: Vector2) -> VolcanoRelief.Volcano:
	var seed_dir := HEALPix.lonlat2vec(lonlat.x, lonlat.y)
	var best: VolcanoRelief.Volcano = null
	for tile in 12:
		for found: Variant in data.get_chunk_volcanoes(1, tile):
			var volcano := found as VolcanoRelief.Volcano
			if volcano.activity == "active" and (best == null or volcano.c.dot(seed_dir) > best.c.dot(seed_dir)):
				best = volcano
	return best


## The planet-local point [param at] names: (metres from the vent along the ground, bearing, metres over the ground).
func _point(at: Vector3) -> Vector3:
	return _frame.point(at.x, at.y, at.z)


## The volcano's smoke: the node the terrain made for it, or one built here when none came in time.
func _find_plume() -> void:
	var key := VolcanoFeatures.key_of(_volcano)
	var waited := 0.0
	while waited < VOLCANO_WAIT_S and _plume == null:
		for plume: VolcanoPlume in VolcanoPlume._alive:
			if plume.model.volcano_key == key:
				_plume = plume
		await get_tree().process_frame
		waited += get_process_delta_time()
	if _plume != null:
		print("[MediumBench] smoke found after %.1f s" % waited)
		return
	var node := VolcanoFeatures.build(_planet.planet_data, _volcano)
	_planet.add_child(node)
	_plume = node.get_node("Plume") as VolcanoPlume
	print("[MediumBench] no smoke from the terrain after %.0f s: built here" % VOLCANO_WAIT_S)


## The smoke's clock put ERUPTION_S into the first eruption after CLOCK_BASE that lasts.
func _start_eruption() -> void:
	var model := _plume.model
	var start := -1.0
	var t := CLOCK_BASE
	while t < CLOCK_BASE + ERUPTION_SCAN_S and start < 0.0:
		if model.activity(t) > 0.5 and model.activity(t + ERUPTION_S) > 0.5 and model.activity(t + 2.0 * ERUPTION_S) > 0.5:
			start = t
		t += 60.0
	if start < 0.0:
		push_warning("[MediumBench] no lasting eruption within %.0f days: the smoke as it is" % (ERUPTION_SCAN_S / 86400.0))
		return
	VolcanoPlume.debug_time_shift = start + ERUPTION_S - Globals.reference_time()
	print("[MediumBench] smoke %.0f s into the eruption of %.0f (activity %.2f)" % [ERUPTION_S, start,
			model.activity(start + ERUPTION_S)])


## The clock a wall or a devil set here is run on: the server's (ClimateWeather.walls_at), which the stage's
## hours (the dev clock's offset) do not move.
static func _data_clock() -> float:
	return ClimateWeather.now() - ClimateWeather.dev_clock_offset()


## The still wall (WALL_AT), there or not.
func _set_wall(there: bool) -> void:
	if there == (_wall != null):
		return
	if not there:
		_wall.free()
		_wall = null
		return
	var front := HEALPix.vec2lonlat(_frame.dir_at(WALL_AT.x, WALL_AT.y))
	var way := deg_to_rad(WALL_BEARING_DEG)
	_wall = ForcedDustWall.new()
	_wall.origin_lon = front.x
	_wall.origin_lat = front.y
	_wall.east = sin(way)
	_wall.north = cos(way)
	_wall.speed_m_s = 0.0
	_wall.length_m = WALL_LENGTH_M
	_wall.height_m = WALL_HEIGHT_M
	# Risen, a fifth into its life: as strong as a wall gets.
	_wall.age0 = WeatherRelief.WALL_RISE_S + 300.0
	_wall.born_at = _data_clock() - 1.0
	_wall.dies_at = _wall.born_at + 1e9
	_planet.add_child(_wall)
	_wall.id = 1


## The devils on their rings, there or not: each at the middle of its life, standing still.
func _set_devils(there: bool) -> void:
	if there == (not _devils.is_empty()):
		return
	for devil: DustDevilProp in _devils:
		devil.free()
	_devils.clear()
	if not there:
		return
	var middle := SurfaceFrame.new(_frame.point(DEVILS_AT.x, DEVILS_AT.y), _frame.radius, _frame.ground)
	for k in DEVIL_COUNT:
		var share := float(k) / float(DEVIL_COUNT - 1)
		var place := HEALPix.vec2lonlat(middle.dir_at(250.0 + 2600.0 * fposmod(share * 3.7, 1.0), 360.0 * share * 2.4))
		var devil := DustDevilProp.new()
		devil.origin_lon = place.x
		devil.origin_lat = place.y
		devil.radius_m = lerpf(15.0, 120.0, fposmod(share * 5.3, 1.0))
		devil.height_m = lerpf(300.0, 2000.0, fposmod(share * 7.1, 1.0))
		devil.wind_m_s = 20.0
		devil.spin = 1.0 if k % 2 == 0 else -1.0
		devil.peak = 1.0
		devil.born_at = _data_clock() - WeatherRelief.DEVIL_LIFE_S * 0.5
		devil.dies_at = devil.born_at + 1e9
		_planet.add_child(devil)
		devil.id = 100 + k
		_devils.append(devil)


## The volumes drawn as [param mode] (MODES): "none" takes the walls and devils (WeatherPhenomena) and the smoke's
## box off the cameras (the stones, the vent's halo and its light stay); "new" hands the walls and the smoke to the
## medium pass, which takes their own drawing off the cameras itself.
func _draw_as(mode: String) -> void:
	MediumPassScript.on = mode == "new"
	# Two frames for the pass to give back (or take) the walls and the smoke before they are set here: process_frame
	# comes before the nodes' _process, the pass's included.
	await get_tree().process_frame
	await get_tree().process_frame
	var old := mode != "none"
	for node: Node in _planet.find_children("*", "WeatherPhenomena", true, false):
		(node as Node3D).visible = old
	for plume: VolcanoPlume in VolcanoPlume._alive:
		var smoke := plume.get_node_or_null("Smoke") as GeometryInstance3D
		if smoke != null:
			smoke.layers = Globals.RENDER_MASK_LOCAL if old else 0


## One window: settle, then measure every frame at the pose.
func _shot(view: String, mode: String) -> void:
	await _wait(SHOT_SETTLE_S)
	if SHOTS_ARG in OS.get_cmdline_user_args():
		await _save_shot("medium_%s_%s" % [view, mode])
	var stats := BenchmarkStats.new()
	var root: RID = get_viewport().get_viewport_rid()
	var elapsed := 0.0
	var last := Time.get_ticks_usec()
	while elapsed < SHOT_S:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var frame_ms := float(now - last) / 1000.0
		last = now
		elapsed += frame_ms / 1000.0
		stats.add_frame(frame_ms, {
			"gpu": RenderingServer.viewport_get_measured_render_time_gpu(root),
			"cpu": RenderingServer.viewport_get_measured_render_time_cpu(root),
			"setup": RenderingServer.get_frame_setup_time_cpu(),
			"proc": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			"phys": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		})
	var window := stats.summary()
	_results.append([view, mode, window])
	print("[MediumBench] %s %s: %.1f fps, p99 %.1f ms, gpu %.2f ms" % [view, mode, window["fps"], window["p99"],
			window["gpu"]])


## The frame on screen, saved as user://benchmarks/shots/<file_name>.png with the colours the player sees
## (ScreenReadback, as VillageBench: the window holds linear colour).
func _save_shot(file_name: String) -> void:
	if _readback == null:
		_readback = ScreenReadback.new()
		add_child(_readback)
	DirAccess.make_dir_recursive_absolute("user://benchmarks/shots")
	var image: Image = await _readback.capture(get_viewport())
	image.save_png("user://benchmarks/shots/%s.png" % file_name)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## One line a window, the last column what the volumes cost there: its GPU time over the same view's "none".
func _write_report() -> void:
	var lines: PackedStringArray = []
	lines.append("MediumBench %s" % Time.get_datetime_string_from_system())
	lines.append("version: %s" % str(BenchmarkFacts.game_version()))
	lines.append("adapter: %s (%s) | window %s" % [RenderingServer.get_video_adapter_name(),
			RenderingServer.get_video_adapter_vendor(), str(DisplayServer.window_get_size())])
	lines.append("volcano: %s | modes: %s" % [VolcanoFeatures.key_of(_volcano), ", ".join(MODES)])
	lines.append(ROW_HEAD % ["view", "mode", "fps", "mean", "p99", "gpu", "gpu95", "cpu", "volumes"])
	var none_gpu := {}
	for entry: Array in _results:
		if entry[1] == "none":
			none_gpu[entry[0]] = float(entry[2]["gpu"])
	for entry: Array in _results:
		var w: Dictionary = entry[2]
		lines.append(ROW % [entry[0], entry[1], w["fps"], w["mean"], w["p99"], w["gpu"], w["gpu_p95"], w["cpu"],
				float(w["gpu"]) - float(none_gpu.get(entry[0], w["gpu"]))])
	var text := "\n".join(lines)
	print(text)
	DirAccess.make_dir_recursive_absolute("user://benchmarks")
	var path := "user://benchmarks/medium_bench_%s.txt" % Time.get_datetime_string_from_system().replace(":", "-")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text + "\n")
	print("[MediumBench] report: %s" % ProjectSettings.globalize_path(path))
