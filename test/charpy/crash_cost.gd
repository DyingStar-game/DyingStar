extends "res://test/charpy/crash_film.gd"
## What a crash costs the picture: how long each frame took (ms), uncapped, for every take of CHARPY_PLANS; no picture kept.

var _last := 0
var _times: Array[float] = []


func _run() -> void:
	for take in TAKES:
		if OS.get_environment("CHARPY_PLANS").split(",").has(str(take.name)):
			for turn in 2:
				_times.clear()
				_last = 0
				await _shoot(take)
				var sorted := _times.duplicate()
				sorted.sort()
				sorted.reverse()
				var over := 0.0
				for t in _times:
					over += maxf(t - sorted[sorted.size() / 2], 0.0)
				print("[cost] %s run %d: usual frame %.1f ms, the 4 longest %s, extra time %.0f ms" % [take.name, turn + 1,
						sorted[sorted.size() / 2], sorted.slice(0, 4).map(func(t: float) -> String: return "%.1f" % t), over])
	get_tree().quit()


func _save(_take: Dictionary) -> void:
	_picture += 1
	var now := Time.get_ticks_usec()
	if _last > 0:
		_times.append((now - _last) / 1000.0)
	_last = now
