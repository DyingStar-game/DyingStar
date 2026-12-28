class_name VoiceSpeaker
extends AudioStreamPlayer3D
## The speaker of one voice, on its player's body: plays what LiveKit delivers, the way VoiceAcoustics says
## it reaches us. Each has a mixer bus of its own under VoIP (the slider still holds it): a low-pass (walls),
## an echo and a reverberation (the place), a band-pass and a grain (the suit's radio). An effect with nothing to do is
## off, so a voice in the open costs a filter and no more.

const BUS_PREFIX: String = "Voice"
## Longest voice kept waiting (s): a stall of the game shorter than this loses nothing.
const BUFFER_S: float = 0.3
## Silence it starts with (s): the delay every voice is heard with, and the longest frame that leaves no
## hole in it.
const LEAD_S: float = 0.1
## With more than its lead waiting it plays a little faster until it has caught up, or each stall would leave
## the voice later than before: the most it speeds up (4 % is not heard as a change of voice), and the voice
## waiting beyond the lead (s) that calls for it.
const CATCH_UP_MAX: float = 0.04
const CATCH_UP_OVER_S: float = 0.1
## Full level within this (m), then half of it each time the distance doubles, down to silence at RANGE_M.
const NEAR_M: float = 2.0
const RANGE_M: float = 150.0
## Level of a voice on the radio (dB): the distance does not count, up to RANGE_M.
const RADIO_DB: float = 0.0
## Seconds to go from one way of hearing to the next: stepping behind a wall is no switch.
const SMOOTH_S: float = 0.18
## Height of the mouth of a standing player above its origin, its feet (m): VoiceAcoustics.mouth_height.
const MOUTH_HEIGHT_M: float = 1.6

## Only bare rock sends words back whole: the echo comes in over this hardness, at this level at most (dB).
const ECHO_FROM: float = 0.3
const ECHO_DB: float = -11.0

enum { LOW_PASS, ECHO, REVERB, RADIO_BAND, RADIO_GRAIN }

var _playback: AudioStreamGeneratorPlayback = null
var _capacity: int = 0
var _bus: StringName = &""
var _low_pass := AudioEffectLowPassFilter.new()
var _echo := AudioEffectDelay.new()
var _reverb := AudioEffectReverb.new()
var _target := VoiceAcoustics.Hearing.new()
# What is heard now, on its way to _target: muffle, wet, room, hard, gain.
var _now := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])
var _settled: bool = false
var _ringing: bool = false
var _probed: bool = false


func _init(mix_rate: float = 48000.0) -> void:
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = mix_rate
	generator.buffer_length = BUFFER_S
	stream = generator
	position = Vector3(0.0, MOUTH_HEIGHT_M, 0.0)
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	unit_size = NEAR_M
	max_distance = RANGE_M
	max_db = 0.0


func _ready() -> void:
	_make_bus()
	play()
	_playback = get_stream_playback()
	_capacity = _playback.get_frames_available()
	var silence := PackedVector2Array()
	silence.resize(mini(int((stream as AudioStreamGenerator).mix_rate * LEAD_S), _capacity))
	_playback.push_buffer(silence)
	_apply()


## The bus lives as long as the speaker, not as long as it is in the tree: a player who boards a vehicle
## changes parent, and leaves the tree for an instant.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _bus == &"":
		return
	VoiceMeter.release(self)  # the face's meter plays into our bus: it goes first
	var at: int = AudioServer.get_bus_index(_bus)
	if at != -1:
		AudioServer.remove_bus(at)


## Move what [param lk_stream] received into the speaker.
func receive(lk_stream: Object) -> void:
	lk_stream.poll(_playback)
	pitch_scale = catch_up((_capacity - _playback.get_frames_available()) / (stream as AudioStreamGenerator).mix_rate)


## The speed a speaker with [param waiting_s] seconds of voice waiting plays at.
static func catch_up(waiting_s: float) -> float:
	return 1.0 + CATCH_UP_MAX * clampf((waiting_s - LEAD_S) / CATCH_UP_OVER_S, 0.0, 1.0)


## Whether it was found to come through air, not on the radio.
func on_air() -> bool:
	return _probed and not _target.radio


## From now on this voice is heard as [param hearing].
func hear_as(hearing: VoiceAcoustics.Hearing) -> void:
	if hearing.radio != _target.radio:
		_switch_radio(hearing.radio)
	_target = hearing
	_probed = true
	_settled = false


func _process(delta: float) -> void:
	if _settled:
		return
	var goal := PackedFloat32Array([_target.muffle, _target.wet, _target.room, _target.hard, _target.gain_db])
	var step: float = 1.0 - exp(-delta / SMOOTH_S)
	_settled = true
	for i in goal.size():
		if absf(goal[i] - _now[i]) < 0.004:
			_now[i] = goal[i]
		else:
			_now[i] = lerpf(_now[i], goal[i], step)
			_settled = false
	_apply()


func _apply() -> void:
	var at: int = AudioServer.get_bus_index(_bus)
	if at == -1:
		return
	_low_pass.cutoff_hz = VoiceAcoustics.cutoff_hz(_now[0])
	AudioServer.set_bus_effect_enabled(at, LOW_PASS, _now[0] > 0.01)
	var rings: bool = _now[1] > 0.01
	if rings and not _ringing:
		# Switched off they kept the end of an old sentence, and would play it now: put back in, they are empty.
		for effect: Array in [[ECHO, _echo], [REVERB, _reverb]]:
			AudioServer.remove_bus_effect(at, effect[0])
			AudioServer.add_bus_effect(at, effect[1], effect[0])
	if rings:
		_reverb.wet = _now[1]
		_reverb.dry = 1.0 - 0.5 * _now[1]
		_reverb.room_size = lerpf(0.2, 0.92, _now[2])
		_reverb.damping = lerpf(0.65, 0.2, _now[3])
	AudioServer.set_bus_effect_enabled(at, REVERB, rings)
	_ringing = rings
	var echo: float = smoothstep(ECHO_FROM, 1.0, _now[3]) * _now[2] if rings else 0.0
	if echo > 0.01:
		_echo.tap1_level_db = ECHO_DB + linear_to_db(echo)
		_echo.tap2_level_db = _echo.tap1_level_db - 7.0
	AudioServer.set_bus_effect_enabled(at, ECHO, echo > 0.01)
	volume_db = RADIO_DB if _target.radio else _now[0] * VoiceAcoustics.WALL_DB + _now[4]


func _switch_radio(on: bool) -> void:
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED if on \
			else AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	panning_strength = 0.0 if on else 1.0  # in the helmet, from nowhere
	var at: int = AudioServer.get_bus_index(_bus)
	if at != -1:
		AudioServer.set_bus_effect_enabled(at, RADIO_BAND, on)
		AudioServer.set_bus_effect_enabled(at, RADIO_GRAIN, on)


func _make_bus() -> void:
	_bus = StringName("%s%d" % [BUS_PREFIX, get_instance_id()])
	AudioServer.add_bus()
	var at: int = AudioServer.bus_count - 1
	AudioServer.set_bus_name(at, _bus)
	AudioServer.set_bus_send(at, &"VoIP")
	_reverb.spread = 1.0
	_reverb.hipass = 0.15  # the lows of a voice do not boom
	_reverb.predelay_feedback = 0.0
	_reverb.predelay_msec = 25.0
	_echo.tap1_delay_ms = 190.0
	_echo.tap1_pan = -0.4
	_echo.tap2_delay_ms = 410.0
	_echo.tap2_pan = 0.4
	var band := AudioEffectBandPassFilter.new()
	band.cutoff_hz = 1500.0
	band.resonance = 0.35
	var grain := AudioEffectDistortion.new()
	grain.mode = AudioEffectDistortion.MODE_OVERDRIVE
	grain.drive = 0.25
	grain.post_gain = 6.0  # what the band takes off
	for effect: AudioEffect in [_low_pass, _echo, _reverb, band, grain]:
		AudioServer.add_bus_effect(at, effect)
	for i in AudioServer.get_bus_effect_count(at):
		AudioServer.set_bus_effect_enabled(at, i, false)
	bus = _bus
