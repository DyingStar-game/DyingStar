class_name ClientTelemetry
extends Node
## The client's metrics, while the export is on. Obs creates this node when the export starts and frees it
## when it stops, so with the export off it does not exist: no timer, no callback, no cost.
##
## The "light" tier of what ClientPerf measures, built to be left on:
##   - per frame: ONE float appended to a buffer and one comparison (the engine already measured the delta).
##     No timer read, no print, no engine monitor, no node walk. ClientPerf (`debug_perf`) keeps the deep
##     per-frame breakdown, and stays local.
##   - every INTERVAL_S: the frame-time percentiles of the window and a dozen engine monitors, recorded in
##     histograms (the shape over a session is what a dashboard needs), sorted off the hot path in one
##     native call of ~1000 floats.
##   - every SUMMARY_EVERY windows: ONE structured log with the same figures, to read a session in Loki.
## Labels are the resource attributes of Obs.machine_attributes() only (bounded sets): nothing per player,
## per session or per machine model is ever a label.

## Seconds between two readings.
const INTERVAL_S: float = 5.0
## One summary log per this many windows (6 x 5 s = 30 s).
const SUMMARY_EVERY: int = 6
const PREFIX := "dyingstar.client."
## A frame longer than this is a hitch (the same threshold as ClientPerf), a window under LOW_FPS is "low".
const HITCH_MS: float = PerfMath.HITCH_MS
const LOW_FPS: float = 20.0
## Frames kept per window: 5 s at 240 fps is 1200. Beyond it the window is thinned, never grown.
const MAX_FRAMES: int = 2400

## [monitor, metric name, unit, scale]: histograms read once a window.
const MONITORS: Array = [
	[Performance.TIME_PHYSICS_PROCESS, "frame_physics", "ms", 1000.0],
	[Performance.TIME_NAVIGATION_PROCESS, "frame_navigation", "ms", 1000.0],
	[Performance.MEMORY_STATIC, "memory_static", "MiBy", 1.0 / 1048576.0],
	[Performance.RENDER_VIDEO_MEM_USED, "vram", "MiBy", 1.0 / 1048576.0],
	[Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME, "draw_calls", "{call}", 1.0],
	[Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME, "primitives", "{primitive}", 1.0],
	[Performance.OBJECT_NODE_COUNT, "nodes", "{node}", 1.0],
	[Performance.OBJECT_ORPHAN_NODE_COUNT, "orphan_nodes", "{node}", 1.0],
	[Performance.PHYSICS_3D_ACTIVE_OBJECTS, "physics_active", "{object}", 1.0],
]
const FRAME_STATS: Array[String] = ["frame_p50", "frame_p95", "frame_p99", "frame_max", "fps"]

var _frames: PackedFloat32Array = PackedFloat32Array()
var _hitches: int = 0
var _window_hitches: int = 0
var _seen: int = 0
var _windows: int = 0
var _timer: Timer
var _last_dropped: int = 0


func _ready() -> void:
	for entry: Array in MONITORS:
		Obs.create_metric(PREFIX + str(entry[1]), "histogram")
	for stat: String in FRAME_STATS:
		Obs.create_metric(PREFIX + stat, "histogram")
	Obs.create_metric(PREFIX + "hitches", "counter")
	Obs.create_metric(PREFIX + "low_fps_windows", "counter")
	Obs.create_metric(PREFIX + "dropped_logs", "counter")
	_frames.resize(MAX_FRAMES)
	_frames.resize(0)
	_timer = Timer.new()
	_timer.wait_time = INTERVAL_S
	_timer.one_shot = false
	_timer.timeout.connect(_flush)
	add_child(_timer)
	_timer.start()


## The whole per-frame cost. `delta` is the engine's own measure of the frame that just ended.
func _process(delta: float) -> void:
	var ms: float = delta * 1000.0
	if ms > HITCH_MS:
		_window_hitches += 1
	_seen += 1
	if _frames.size() < MAX_FRAMES:
		_frames.append(ms)
	# Full window (a very fast client): keep one frame in two rather than growing without bound.
	elif _seen & 1 == 0:
		_frames[_seen % MAX_FRAMES] = ms


func _flush() -> void:
	var n: int = _frames.size()
	var stats: Dictionary = {}
	if n > 0:
		var sorted: PackedFloat32Array = _frames.duplicate()
		sorted.sort()
		var total: float = 0.0
		for v: float in _frames:
			total += v
		stats = {
			"frame_p50": sorted[int(n * 0.50)],
			"frame_p95": sorted[mini(n - 1, int(n * 0.95))],
			"frame_p99": sorted[mini(n - 1, int(n * 0.99))],
			"frame_max": sorted[n - 1],
			"fps": 1000.0 * float(n) / maxf(total, 0.001),
		}
		for stat: String in FRAME_STATS:
			Obs.add_to_record(PREFIX + stat, float(stats[stat]))
		if float(stats["fps"]) < LOW_FPS:
			Obs.add_to_metric(PREFIX + "low_fps_windows", 1)
	if _window_hitches > 0:
		Obs.add_to_metric(PREFIX + "hitches", _window_hitches)
		_hitches += _window_hitches
	var readings: Dictionary = {}
	for entry: Array in MONITORS:
		var value: float = float(Performance.get_monitor(entry[0])) * float(entry[3])
		readings[str(entry[1])] = value
		Obs.add_to_record(PREFIX + str(entry[1]), value)
	var dropped: int = int(Obs.otel_manager.GDS_DroppedLogs())
	if dropped > _last_dropped:
		Obs.add_to_metric(PREFIX + "dropped_logs", dropped - _last_dropped)
		_last_dropped = dropped
	_windows += 1
	if _windows % SUMMARY_EVERY == 0:
		var tags: Dictionary = {"window.hitches": _hitches, "window.seconds": INTERVAL_S * SUMMARY_EVERY}
		tags.merge(stats)
		for key: String in readings:
			tags[key] = snappedf(float(readings[key]), 0.1)
		Obs.forward_event("client.perf", "performance summary", tags)
		_hitches = 0
	_frames.resize(0)
	_window_hitches = 0
	_seen = 0
