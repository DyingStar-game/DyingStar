extends RefCounted
## SERVER: gives the system back the memory the C allocator keeps after the frees (HeapTrim.cs).
##
## A dedicated server's RSS used to follow its own high-water mark: when the players left and the props
## around them went back to sleep, Godot freed them, but glibc kept the freed pages inside its heaps
## and the RSS stayed where the busiest moment had put it (test/perf/server_memory_soak, 2026-12-02:
## 24 players gone, 190-250 MiB given back by one malloc_trim).
##
## What triggers a trim is Godot's object count, read for free every frame: once it has fallen by
## [code][memory] trim_min_freed_objects[/code] (default 5000; 0 turns trimming off) below its peak since the
## last trim, and has then held still for [code]trim_settle_s[/code] (default 30 s), something big was freed
## (players left, a village or a mining field went back to sleep) and one malloc_trim runs on a worker. So
## does letting go of [code]trim_min_released[/code] registry entries (default 1000): Horizon sends this server
## only what lies near its players, and what it lets go of is data the object count does not see.
## Asking the allocator instead (mallinfo2) would be no cheaper than the trim itself: both hold each
## arena's lock while they walk its free chunks, and the main thread, allocating, waits on it — 5-75 ms
## measured on the server for mallinfo2, 10-60 ms for a trim. Hence once per departure, not on a timer.
## One [Mem] line per trim. [code]status_every_s[/code] (default 0 = off) adds a status line with
## malloc's in-use / free split: a debugging aid only, since that mallinfo2 stalls the main thread.

const NATIVE_SCRIPT := "res://tools/native/HeapTrim.cs"
## The object count moving by less than this is not a change (projectiles, timers come and go).
const STILL_OBJECTS := 200

var enabled: bool = false
var min_freed_objects: int = 5000
## Registry entries let go of (GameServer._interest_release_sweep, note_released) that make a trim due too:
## data, not Objects, so the object count never sees them go (~10 KB each). [memory] trim_min_released.
var min_released: int = 1000
var settle_ms: int = 30000
var status_ms: int = 0

var _native: Object = null
var _task: int = -1
## Highest object count since the last trim (or since start).
var _peak: int = 0
## Registry entries let go of since the last trim (note_released), and when the last ones went.
var _released: int = 0
var _released_ms: int = 0
## Object count when it last moved by more than STILL_OBJECTS, and when.
var _last_count: int = 0
var _last_change_ms: int = 0
var _next_status_ms: int = 0
## Written by the worker, read on the main thread once the task is done: [trim usec or -1, rss KiB
## before, rss KiB after, free bytes or -1, in-use bytes or -1, mallinfo usec or -1, objects].
var _result: Array = []


func _init() -> void:
	min_freed_objects = int(SettingsManager._server_ini_number("memory", "trim_min_freed_objects", 5000.0))
	min_released = int(SettingsManager._server_ini_number("memory", "trim_min_released", 1000.0))
	settle_ms = int(SettingsManager._server_ini_number("memory", "trim_settle_s", 30.0) * 1000.0)
	status_ms = int(SettingsManager._server_ini_number("memory", "status_every_s", 0.0) * 1000.0)
	if min_freed_objects <= 0 and status_ms <= 0:
		print("[Mem] heap trim off ([memory] trim_min_freed_objects=0)")
		return
	var script: Script = NativeScript.load_usable(NATIVE_SCRIPT, ["FreeBytes", "UsedBytes", "Trim"])
	if script == null:
		print("[Mem] heap trim off: %s is not usable (assembly not built?)" % NATIVE_SCRIPT)
		return
	_native = script.new()
	if int(_native.call("FreeBytes")) < 0:
		print("[Mem] heap trim off: no glibc here")
		_native = null
		return
	enabled = true
	_next_status_ms = Time.get_ticks_msec() + status_ms
	if min_freed_objects > 0:
		print("[Mem] heap trim once %d objects are freed and the count holds %d s" % [
				min_freed_objects, settle_ms / 1000])


## [param count] registry entries were let go of (their data freed): a trim is due once enough went.
func note_released(count: int) -> void:
	_released += count
	_released_ms = Time.get_ticks_msec()


## Main thread, every frame: collects the last worker job, starts a trim when one is due.
func tick() -> void:
	if not enabled:
		return
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_report()
	var now: int = Time.get_ticks_msec()
	var objects: int = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	_peak = maxi(_peak, objects)
	if absi(objects - _last_count) > STILL_OBJECTS:
		_last_count = objects
		_last_change_ms = now
	var big: bool = _peak - objects >= min_freed_objects or (min_released > 0 and _released >= min_released)
	var trim_due: bool = min_freed_objects > 0 and big and now - _last_change_ms >= settle_ms \
			and now - _released_ms >= settle_ms
	var status_due: bool = status_ms > 0 and now >= _next_status_ms
	if not trim_due and not status_due:
		return
	if trim_due:
		_peak = objects
		_released = 0
	if status_due:
		_next_status_ms = now + status_ms
	_result = []
	_task = WorkerThreadPool.add_task(_work.bind(trim_due, status_due, objects), false, "HeapTrimmer")


func _work(trim: bool, status: bool, objects: int) -> void:
	var free_b: int = -1
	var used_b: int = -1
	var info_usec: int = -1
	if status:
		var t0: int = Time.get_ticks_usec()
		free_b = int(_native.call("FreeBytes"))
		used_b = int(_native.call("UsedBytes"))
		info_usec = Time.get_ticks_usec() - t0
	var rss0: int = rss_kib()
	var usec: int = int(_native.call("Trim")) if trim else -1
	_result = [usec, rss0, rss_kib() if trim else rss0, free_b, used_b, info_usec, objects]


func _report() -> void:
	if _result.size() < 7:
		return
	if int(_result[0]) >= 0:
		print("[Mem] heap trim (%d objects): rss %d -> %d MiB in %.1f ms" % [
			_result[6], int(_result[1]) >> 10, int(_result[2]) >> 10, _result[0] / 1000.0])
	if int(_result[3]) >= 0:
		# rss = malloc in use + the resident part of what is free in the heap + .NET heap, code, stacks.
		print("[Mem] rss %d MiB, %d objects: malloc in use %.0f MiB, %.0f MiB free in the heap (mallinfo %.1f ms)" % [
			int(_result[2]) >> 10, _result[6], float(_result[4]) / 1048576.0, float(_result[3]) / 1048576.0,
			_result[5] / 1000.0])


## The process's resident set (VmRSS), KiB; 0 where /proc is not there.
static func rss_kib() -> int:
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return 0
	while not f.eof_reached():
		var line: String = f.get_line()
		if line.begins_with("VmRSS:"):
			return int(line.substr(6).strip_edges().split(" ")[0])
	return 0
