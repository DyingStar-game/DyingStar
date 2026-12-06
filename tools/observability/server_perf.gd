class_name ServerPerf
extends Node
## The dedicated server's health, once every INTERVAL_S.
##
## With the export on (Obs.is_enabled(), set by DS_OBS_COLLECTOR) it records METRICS: histograms of the window's frame time
## and physics step, gauges for the tick rate, the tree and memory. A metric is a number aggregated in memory and sent in a
## batch from another thread: it costs the tick nothing, needs no log parsing, and is kept as long as Prometheus keeps
## series. Without the export it prints ONE line, `[ServerPerf] {json}`, so the dashboard still has something to read.
## (What is NOT done: forwarding the server's prints to the bridge, which would cost tick time.)
##
## Per frame: one float appended to a buffer, one comparison, one engine monitor read. Nothing printed, nothing allocated
## beyond the buffer, no scene tree walk. Everything else happens once per window, outside the hot path.

## Seconds between two lines.
const INTERVAL_S: float = 10.0
## A frame longer than this is a hitch (the same threshold as the client, PerfMath.HITCH_MS).
const HITCH_MS: float = 50.0
## Frames kept per window: 10 s at 240 fps is 2400; beyond it the window is thinned, never grown.
const MAX_FRAMES: int = 4096
const PREFIX := "dyingstar.server."
## Window summaries recorded as histograms, in ms.
const HISTOGRAMS: Array[String] = ["frame_p50", "frame_p95", "frame_p99", "frame_max", "phys_max_ms"]
## Values that go up and down, set as gauges.
const GAUGES: Array[String] = ["tps", "fps", "nodes", "orphans", "mem_mb", "phys_active", "phys_pairs", "phys_islands"]

var _frames: PackedFloat32Array = PackedFloat32Array()
var _hitches: int = 0
var _phys_max_ms: float = 0.0
var _elapsed: float = 0.0
var _seen: int = 0
var _phys_frames_at_start: int = 0


func _ready() -> void:
	for name: String in HISTOGRAMS:
		Obs.create_metric(PREFIX + name, "histogram")
	Obs.create_metric(PREFIX + "hitches", "counter")
	# Recorded by Server.create_player: how long the server takes to build one arrival (label is_npc: two values).
	Obs.create_metric(PREFIX + "player_spawn_seconds", "histogram")
	_frames.resize(MAX_FRAMES)
	_frames.resize(0)
	_phys_frames_at_start = Engine.get_physics_frames()


## The whole per-frame cost. `delta` is the engine's own measure of the frame that just ended.
func _process(delta: float) -> void:
	var ms: float = delta * 1000.0
	if ms > HITCH_MS:
		_hitches += 1
	_seen += 1
	if _frames.size() < MAX_FRAMES:
		_frames.append(ms)
	elif _seen & 1 == 0:
		_frames[_seen % MAX_FRAMES] = ms
	var phys_ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	if phys_ms > _phys_max_ms:
		_phys_max_ms = phys_ms
	_elapsed += delta
	if _elapsed >= INTERVAL_S:
		_report()


func _report() -> void:
	var n: int = _frames.size()
	if n > 0:
		var sorted: PackedFloat32Array = _frames.duplicate()
		sorted.sort()
		var total: float = 0.0
		for v: float in _frames:
			total += v
		var physics_ticks: int = Engine.get_physics_frames() - _phys_frames_at_start
		var line: Dictionary = {
			"window_s": snappedf(_elapsed, 0.1),
			"fps": snappedf(1000.0 * float(n) / maxf(total, 0.001), 0.1),
			"tps": snappedf(float(physics_ticks) / maxf(_elapsed, 0.001), 0.1),
			"frame_p50": snappedf(sorted[int(n * 0.50)], 0.01),
			"frame_p95": snappedf(sorted[mini(n - 1, int(n * 0.95))], 0.01),
			"frame_p99": snappedf(sorted[mini(n - 1, int(n * 0.99))], 0.01),
			"frame_max": snappedf(sorted[n - 1], 0.01),
			"hitches": _hitches,
			"phys_max_ms": snappedf(_phys_max_ms, 0.01),
			"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
			"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
			"mem_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1),
			"phys_active": int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
			"phys_pairs": int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)),
			"phys_islands": int(Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)),
		}
		if Obs.is_enabled():
			_record(line)
		else:
			print("[ServerPerf] ", JSON.stringify(line))
	_frames.resize(0)
	_hitches = 0
	_phys_max_ms = 0.0
	_elapsed = 0.0
	_seen = 0
	_phys_frames_at_start = Engine.get_physics_frames()


## The window as metrics (the export is on): the summaries as histograms, the rest as gauges, hitches as a counter.
func _record(line: Dictionary) -> void:
	for name: String in HISTOGRAMS:
		Obs.add_to_record(PREFIX + name, float(line[name]))
	for name: String in GAUGES:
		Obs.set_gauge(PREFIX + name, float(line[name]))
	if int(line["hitches"]) > 0:
		Obs.add_to_metric(PREFIX + "hitches", int(line["hitches"]))
