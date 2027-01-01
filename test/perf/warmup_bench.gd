extends Node
## The warm-up alone, start to end: how long, how many pipelines, how much memory it leaves taken. With a cold cache it is what a
## first launch does, and the same line again, the folders kept, what the later ones do (this marks the shaders as ready):
##   XDG_DATA_HOME=<empty folder> __GL_SHADER_DISK_CACHE_PATH=<empty folder> godot --path . res://test/perf/warmup_bench.tscn
## The result line is "WARMUP_BENCH ..."; a frame over LONG_MS is named as it comes, with what the warm-up was at.

## Given up after that long, s.
const LIMIT_S := 900.0
const LONG_MS: int = 700

var _started: int = 0
var _pipes: int = 0
var _rss: float = 0.0
var _worst_ms: int = 0
var _last: int = 0
## What the warm-up was at in the frame before.
var _doing: String = ""


func _ready() -> void:
	_pipes = PerfMath.pipeline_total()
	_rss = resident_mib()
	_started = Time.get_ticks_msec()
	_last = _started
	Warmup.start(get_tree())


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	_worst_ms = maxi(_worst_ms, now - _last)
	if now - _last > LONG_MS:
		print("[WarmupBench] %.1f s: %d ms, %s" % [(now - _started) / 1000.0, now - _last, _doing])
	_doing = _state()
	_last = now
	if not Warmup.ran(get_tree()) and now - _started < LIMIT_S * 1000.0:
		return
	set_process(false)
	var seconds := (now - _started) / 1000.0
	await get_tree().create_timer(2.0).timeout
	print("WARMUP_BENCH done=%s s=%.1f pipelines=%d rss_mib=%.0f->%.0f vram_mib=%.0f worst_frame_ms=%d" % [Warmup.ran(get_tree()),
			seconds, PerfMath.pipeline_total() - _pipes, _rss, resident_mib(),
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, _worst_ms])
	_say_heap()
	Warmup.Stage.remember(Warmup.Stage.signature())
	get_tree().quit()


## What of that memory the C allocator holds in use, and what it only has not given back yet (HeapTrim; Linux).
func _say_heap() -> void:
	var trim: RefCounted = load("res://tools/native/HeapTrim.cs").new()
	var in_use: int = trim.UsedBytes()
	if in_use < 0:
		return
	var idle: int = trim.FreeBytes()
	trim.Trim()
	print("WARMUP_BENCH heap in_use_mib=%d idle_mib=%d rss_after_trim_mib=%.0f" % [in_use >> 20, idle >> 20, resident_mib()])


func _state() -> String:
	var warmup := get_tree().root.get_node_or_null(^"Warmup") as Warmup
	if warmup == null:
		return "not started"
	var names: Array = warmup._next.map(func(entry: Array) -> String:
			var what: Variant = entry[1][0] if not (entry[1] as Array).is_empty() else null
			return (what.shader.resource_path as String).get_file() if what is ShaderMaterial and what.shader != null else "-")
	return "%d to load (%s), %d to draw, next %s, person %d, %d pipelines" % [warmup._loading.size(),
			warmup._loading[0].get_file() if not warmup._loading.is_empty() else "", warmup._to_draw.size(), names,
			warmup._person_step, PerfMath.pipeline_total()]


## Memory the process holds (MiB), as the system counts it; 0 where it does not say (Linux only).
static func resident_mib() -> float:
	var out: Array = []
	if OS.get_name() != "Linux" or OS.execute("ps", ["-o", "rss=", "-p", str(OS.get_process_id())], out) != 0:
		return 0.0
	return str(out[0]).strip_edges().to_float() / 1024.0
