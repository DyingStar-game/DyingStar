class_name LightWatch
extends Node
## A RECORDER of the lighting, for a flicker: a development probe (debug_light_watch, Alt+O) started and
## stopped by hand. LightProbe (Alt+P) is a photograph of one instant; a light that flickers needs a film.
## While it records, it samples every rendered frame:
##   - every DirectionalLight3D of the scene (the star, the moons, the sandbox's studio lights) and every
##     other light within WATCH_RADIUS_M of the camera: shown or not, energy, colour, shadow, direction;
##   - the view's exposure: the environment's tonemap exposure and ambient energy, the camera
##     attributes' exposure multiplier and auto exposure;
##   - frames that took longer than SLOW_FRAME_MS.
## It logs only CHANGES, stamped with the time since the start and the frame, as "[LightWatch] ..." lines;
## at the stop, one summary line per light (how many changes, its lowest and highest energy). Then:
## read the log.
##
## Client only, one instance under the local player (PlayerClient.setup), idle when not recording.

## Lights other than directional ones are watched within this distance (m) of the camera.
const WATCH_RADIUS_M := 80.0
## A frame slower than this (ms) is logged: a hitch reads as a flicker too.
const SLOW_FRAME_MS := 40.0
## Changes logged at most per recording (the summary still counts them all).
const MAX_LINES := 600
## Energy and colour changes smaller than this are noise, not a flicker.
const EPSILON := 0.002
## Direction changes (deg) smaller than this are not logged (the star's own crawl).
const ANGLE_EPSILON_DEG := 0.05

## Where a short line is shown (PlayerClient._flash_prompt); empty: the log only.
var show_line: Callable

var _recording: bool = false
var _started_ms: int = 0
var _frame0: int = 0
var _lines: int = 0
## Last value seen per key ("<light>|energy"...), and per light {changes, min, max}.
var _last: Dictionary = {}
var _stats: Dictionary = {}


func _ready() -> void:
	set_process(false)


func is_recording() -> bool:
	return _recording


## Start, or stop and summarise.
func toggle() -> void:
	if _recording:
		_stop()
	else:
		_start()


func _start() -> void:
	_recording = true
	_started_ms = Time.get_ticks_msec()
	_frame0 = Engine.get_frames_drawn()
	_lines = 0
	_last.clear()
	_stats.clear()
	print("[LightWatch] START — every lighting change is logged until Alt+O again")
	_say("[LightWatch] recording… (Alt+O to stop)")
	_sample(true)
	set_process(true)


func _stop() -> void:
	_recording = false
	set_process(false)
	var seconds: float = (Time.get_ticks_msec() - _started_ms) / 1000.0
	print("[LightWatch] STOP after %.1f s, %d frames, %d change line(s)%s" % [
			seconds, Engine.get_frames_drawn() - _frame0, _lines, " (capped)" if _lines >= MAX_LINES else ""])
	var names: Array = _stats.keys()
	names.sort()
	for light_name in names:
		var s: Dictionary = _stats[light_name]
		print("[LightWatch] summary %s: %d change(s), energy %.3f..%.3f, shown %s" % [
				light_name, s["changes"], s["min"], s["max"], s["shown"]])
	_say("[LightWatch] stopped — %d change(s) logged" % _lines)


func _process(delta: float) -> void:
	if delta * 1000.0 > SLOW_FRAME_MS:
		_log("frame took %.0f ms" % (delta * 1000.0))
	_sample(false)


## Read everything watched; log what changed since the last frame ([param first]: record, log the start state).
func _sample(first: bool) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye: Vector3 = camera.global_position
	for light in get_tree().root.find_children("*", "Light3D", true, false):
		var l := light as Light3D
		if not (l is DirectionalLight3D) and l.global_position.distance_to(eye) > WATCH_RADIUS_M:
			continue
		var light_name: String = _name_of(l)
		var shown: bool = l.is_visible_in_tree()
		var energy: float = l.light_energy if shown else 0.0
		_track(light_name, "shown", shown, first)
		_track(light_name, "energy", snappedf(energy, EPSILON), first)
		_track(light_name, "colour", l.light_color.to_html(false), first)
		_track(light_name, "shadow", l.shadow_enabled, first)
		if l is DirectionalLight3D:
			var dir: Vector3 = -l.global_basis.z
			var pitch: float = snappedf(rad_to_deg(asin(clampf(dir.y, -1.0, 1.0))), ANGLE_EPSILON_DEG)
			_track(light_name, "pitch_deg", pitch, first)
		_note_stats(light_name, energy, shown)
	var env: Environment = camera.environment if camera.environment != null else get_viewport().world_3d.environment
	if env != null:
		_track("environment", "exposure", snappedf(env.tonemap_exposure, EPSILON), first)
		_track("environment", "ambient", snappedf(env.ambient_light_energy, EPSILON), first)
		_track("environment", "background", snappedf(env.background_energy_multiplier, EPSILON), first)
	var attributes: CameraAttributes = camera.attributes if camera.attributes != null \
			else (get_viewport().world_3d.camera_attributes if get_viewport().world_3d != null else null)
	if attributes != null:
		_track("camera", "exposure_multiplier", snappedf(attributes.exposure_multiplier, EPSILON), first)
		_track("camera", "auto_exposure", attributes.auto_exposure_enabled, first)


func _track(owner_name: String, what: String, value: Variant, first: bool) -> void:
	var key := "%s|%s" % [owner_name, what]
	if not _last.has(key):
		_last[key] = value
		if first:
			_log("start %s %s = %s" % [owner_name, what, value], true)
		else:
			_log("appeared %s %s = %s" % [owner_name, what, value])
		return
	if _last[key] == value:
		return
	_log("%s %s %s -> %s" % [owner_name, what, _last[key], value])
	_last[key] = value
	if _stats.has(owner_name):
		_stats[owner_name]["changes"] += 1


func _note_stats(light_name: String, energy: float, shown: bool) -> void:
	if not _stats.has(light_name):
		_stats[light_name] = {"changes": 0, "min": energy, "max": energy, "shown": "always" if shown else "never"}
		return
	var s: Dictionary = _stats[light_name]
	s["min"] = minf(s["min"], energy)
	s["max"] = maxf(s["max"], energy)
	if (shown and s["shown"] == "never") or (not shown and s["shown"] == "always"):
		s["shown"] = "sometimes"


func _log(text: String, always: bool = false) -> void:
	if _lines >= MAX_LINES and not always:
		return
	_lines += 1
	print("[LightWatch] +%.3f s f%d %s" % [(Time.get_ticks_msec() - _started_ms) / 1000.0,
			Engine.get_frames_drawn() - _frame0, text])


## A light as the log names it: its node and its owner's (a lamp is "OmniLight3D" in a hundred scenes).
static func _name_of(light: Light3D) -> String:
	var parent: Node = light.get_parent()
	return "%s/%s" % [parent.name if parent != null else "?", light.name]


func _say(text: String) -> void:
	if show_line.is_valid():
		show_line.call(text)
