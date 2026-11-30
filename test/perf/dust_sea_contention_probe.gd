extends Node
## Does the dust sea map's worker (DustSeaMap: 32 768 ground colours over the whole planet) slow the main
## thread's ground queries? Preprod log 2026-11-30 19:50: once the sweep ran, dust:eye (ONE ground query)
## took up to 672 ms while the main thread was busy ~12 % of the time. This probe times, on the main
## thread, the queries the game makes there (GroundLook.colour_at, a CaveGround reader, the crack-aware
## surface) at the village, first alone, then every second while the sweep runs: wall time against the
## main thread's own CPU time (/proc/thread-self/stat), so a lock wait shows as wall >> cpu.
##   <godot> --headless --path . res://test/perf/dust_sea_contention_probe.tscn [-- seconds=90]

const BODY := "res://scenes/systems/tarsis/tarsis_3.tscn"
## Player position on Tarsis3 in the log (server reparent -> Tarsis3 at local ...).
const VILLAGE := Vector3(4450481, 2673967, 3676058)
const BATCH: int = 40

var _seconds: float = 90.0
var _data: PlanetData = null
var _dirs: Array[Vector3] = []


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("seconds="):
			_seconds = float(a.get_slice("=", 1))
	_run.call_deferred()


## The main thread's CPU time (utime + stime) in ms.
static func _thread_cpu_ms() -> float:
	var f := FileAccess.open("/proc/thread-self/stat", FileAccess.READ)
	if f == null:
		return 0.0
	var s := f.get_line()  # a /proc file has no length: get_as_text reads nothing
	var fields := s.substr(s.rfind(")") + 2).split(" ")
	# After ")": state(0) ... utime is field 14 of the full line -> index 11 here, stime 12.
	return (float(fields[11]) + float(fields[12])) * 10.0


func _batch(label: String) -> void:
	var colour_us: int = 0
	var reader_us: int = 0
	var surf_us: int = 0
	var worst_us: int = 0
	var cpu0 := _thread_cpu_ms()
	var wall0 := Time.get_ticks_usec()
	for d: Vector3 in _dirs:
		var t := Time.get_ticks_usec()
		GroundLook.colour_at(_data, d, WeatherSky.BLOW_FALLBACK_COLOUR)
		var t1 := Time.get_ticks_usec()
		var reader := CaveGround.reader(_data)
		if reader != null:
			reader.ground_dist(d)
		var t2 := Time.get_ticks_usec()
		_data.crack_aware_surface_dist(d, _data.export_nside)
		var t3 := Time.get_ticks_usec()
		colour_us += t1 - t
		reader_us += t2 - t1
		surf_us += t3 - t2
		worst_us = maxi(worst_us, t3 - t)
	var wall := (Time.get_ticks_usec() - wall0) / 1000.0
	var cpu := _thread_cpu_ms() - cpu0
	print("[DustSeaProbe] %s: %d queries wall %.1f ms cpu %.0f ms | colour %.2f reader %.2f surface %.2f ms/query, worst %.1f ms"
			% [label, _dirs.size(), wall, cpu, colour_us / 1000.0 / _dirs.size(),
			reader_us / 1000.0 / _dirs.size(), surf_us / 1000.0 / _dirs.size(), worst_us / 1000.0])


func _run() -> void:
	var planet := (load(BODY) as PackedScene).instantiate()
	add_child(planet)
	for k in 30:
		await get_tree().process_frame
	_data = planet.get("planet_data")
	print("[DustSeaProbe] planet ready: %s look_signature=%s" % [_data.planet_name, _data.look_signature])
	var centre := VILLAGE.normalized()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in BATCH:
		var jitter := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 300.0
		_dirs.append((VILLAGE + jitter).normalized())
	_dirs[0] = centre
	for k in 3:
		_batch("alone %d" % k)
		await get_tree().process_frame
	var map := DustSeaMap.new()
	var colour: Callable = func(d: Vector3) -> Color:
		return GroundLook.colour_at(_data, d, WeatherSky.BLOW_FALLBACK_COLOUR)
	var t0 := Time.get_ticks_msec()
	map.update(colour, "")  # no cache key: always builds
	var next := 0.0
	while true:
		await get_tree().process_frame
		var s := (Time.get_ticks_msec() - t0) / 1000.0
		if map.update(colour, ""):
			print("[DustSeaProbe] sweep done after %.1f s" % s)
			break
		if s >= next:
			_batch("sweep %3.0f s" % s)
			next = s + 1.0
		if s > _seconds:
			print("[DustSeaProbe] sweep still running after %.0f s, stopping" % s)
			break
	for k in 3:
		_batch("after %d" % k)
		await get_tree().process_frame
	get_tree().quit()
