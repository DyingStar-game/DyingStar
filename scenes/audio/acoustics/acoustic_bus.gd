class_name AcousticBus
extends RefCounted
## A mixer bus that makes what plays into it heard the way a SoundPath says: a low-pass (walls), an echo and a
## reverberation (the place). It goes from one way of hearing to the next smoothly, and an effect with nothing
## to do is off: a sound in the open costs a bus and no more.
##
## The level is its owner's to apply (level_db), who may have a distance or a volume of its own to count.
## Call advance() each frame, and release() when done with it.

## Seconds to go from one way of hearing to the next: stepping behind a wall is no switch.
const SMOOTH_S: float = 0.18
## Only bare rock sends a sound back whole: the echo comes in over this hardness, at this level at most (dB).
const ECHO_FROM: float = 0.3
const ECHO_DB: float = -11.0

enum { LOW_PASS, ECHO, REVERB, OWN_EFFECTS }

var name: StringName = &""

var _low_pass := AudioEffectLowPassFilter.new()
var _echo := AudioEffectDelay.new()
var _reverb := AudioEffectReverb.new()
var _target := SoundPath.new()
# What is heard now, on its way to _target: muffle, wet, room, hard, gain, bright, ring.
var _now := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
var _settled: bool = false
var _ringing: bool = false


## A bus called [param bus_name] into [param send]. [param own_effects]: the owner's, after ours, off to begin
## with (enable_own).
func _init(bus_name: StringName, send: StringName, own_effects: Array[AudioEffect] = []) -> void:
	name = bus_name
	AudioServer.add_bus()
	var at: int = AudioServer.bus_count - 1
	AudioServer.set_bus_name(at, name)
	AudioServer.set_bus_send(at, send)
	_reverb.spread = 1.0
	_echo.tap1_delay_ms = 190.0
	_echo.tap1_pan = -0.4
	_echo.tap2_delay_ms = 410.0
	_echo.tap2_pan = 0.4
	var effects: Array[AudioEffect] = [_low_pass, _echo, _reverb]
	effects.append_array(own_effects)
	for i in effects.size():
		AudioServer.add_bus_effect(at, effects[i])
		AudioServer.set_bus_effect_enabled(at, i, false)
	_apply()


func release() -> void:
	var at: int = AudioServer.get_bus_index(name)
	if at != -1:
		AudioServer.remove_bus(at)


## From now on it is heard as [param path].
func follow(path: SoundPath) -> void:
	_target = path
	_settled = false


## Heard as [param path] at once: for a sound that begins.
func snap(path: SoundPath) -> void:
	_target = path
	_now = _goal()
	_settled = true
	_apply()


func enable_own(on: bool) -> void:
	var at: int = AudioServer.get_bus_index(name)
	if at == -1:
		return
	for i in range(OWN_EFFECTS, AudioServer.get_bus_effect_count(at)):
		AudioServer.set_bus_effect_enabled(at, i, on)


## What walls and air take off the level now (dB).
func level_db() -> float:
	return _now[0] * AcousticRules.WALL_DB + _now[4]


## One frame of [param delta] s towards the path followed. False when there was nothing left to do.
func advance(delta: float) -> bool:
	if _settled:
		return false
	var goal: PackedFloat32Array = _goal()
	var step: float = 1.0 - exp(-delta / SMOOTH_S)
	_settled = true
	for i in goal.size():
		if absf(goal[i] - _now[i]) < 0.004:
			_now[i] = goal[i]
		else:
			_now[i] = lerpf(_now[i], goal[i], step)
			_settled = false
	_apply()
	return true


func _goal() -> PackedFloat32Array:
	return PackedFloat32Array([_target.muffle, _target.wet, _target.room, _target.hard, _target.gain_db,
			_target.bright, _target.ring])


## How fast the highs die in a place [param bright] (-1..1), 0..1: 0.2 in bare rock (0.8).
static func damping_of(bright: float) -> float:
	return lerpf(0.65, 0.0875, bright) if bright >= 0.0 else lerpf(0.65, 0.95, -bright)


func _apply() -> void:
	var at: int = AudioServer.get_bus_index(name)
	if at == -1:
		return
	_low_pass.cutoff_hz = AcousticRules.cutoff_hz(_now[0])
	AudioServer.set_bus_effect_enabled(at, LOW_PASS, _now[0] > 0.01)
	var rings: bool = _now[1] > 0.01
	if rings and not _ringing:
		# Switched off they kept the end of an old sound, and would play it now: put back in, they are empty.
		for effect: Array in [[ECHO, _echo], [REVERB, _reverb]]:
			AudioServer.remove_bus_effect(at, effect[0])
			AudioServer.add_bus_effect(at, effect[1], effect[0])
	if rings:
		_reverb.wet = _now[1]
		_reverb.dry = 1.0 - 0.5 * _now[1]
		_reverb.room_size = lerpf(0.2, 0.92, _now[2])
		_reverb.damping = damping_of(_now[5])
		# Between sheets of metal the first returns come close together, again and again: thin and high.
		_reverb.predelay_msec = lerpf(25.0, 14.0, _now[6])
		_reverb.predelay_feedback = 0.55 * _now[6]
		_reverb.hipass = lerpf(0.15, 0.4, _now[6])  # and nowhere do the lows boom
	AudioServer.set_bus_effect_enabled(at, REVERB, rings)
	_ringing = rings
	var echo: float = smoothstep(ECHO_FROM, 1.0, _now[3]) * _now[2] if rings else 0.0
	if echo > 0.01:
		_echo.tap1_level_db = ECHO_DB + linear_to_db(echo)
		_echo.tap2_level_db = _echo.tap1_level_db - 7.0
	AudioServer.set_bus_effect_enabled(at, ECHO, echo > 0.01)
