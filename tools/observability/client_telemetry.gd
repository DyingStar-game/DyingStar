class_name ClientTelemetry
extends Node
## The client's metrics, sampled while the export is on. Obs creates this node when the export starts
## and frees it when it stops, so with the export off it does not exist: no timer, no call, no cost.
##
## Never per frame. One reading every INTERVAL_S of a dozen engine monitors (a monitor read is a field
## load), recorded in histograms: the distribution over a session is what a dashboard needs, and the
## per-frame detail stays the job of ClientPerf (`debug_perf`). The bridge hands the numbers to the
## OpenTelemetry SDK, whose own threads batch and send them every 15 s.

## Seconds between two readings.
const INTERVAL_S: float = 5.0
const PREFIX := "dyingstar.client."

## monitor -> [metric name, unit, scale]: histograms.
const MONITORS: Array = [
	[Performance.TIME_FPS, "fps", "{fps}", 1.0],
	[Performance.TIME_PROCESS, "frame_process", "ms", 1000.0],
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

var _timer: Timer


func _ready() -> void:
	for entry: Array in MONITORS:
		Obs.create_metric(PREFIX + str(entry[1]), "histogram")
	# Lines the queue had to drop: a number that should stay at zero.
	Obs.create_metric(PREFIX + "dropped_logs", "counter")
	_timer = Timer.new()
	_timer.wait_time = INTERVAL_S
	_timer.one_shot = false
	_timer.timeout.connect(_sample)
	add_child(_timer)
	_timer.start()
	_sample()


var _last_dropped: int = 0


func _sample() -> void:
	for entry: Array in MONITORS:
		Obs.add_to_record(PREFIX + str(entry[1]), float(Performance.get_monitor(entry[0])) * float(entry[3]))
	var dropped: int = int(Obs.otel_manager.GDS_DroppedLogs())
	if dropped > _last_dropped:
		Obs.add_to_metric(PREFIX + "dropped_logs", dropped - _last_dropped)
		_last_dropped = dropped
