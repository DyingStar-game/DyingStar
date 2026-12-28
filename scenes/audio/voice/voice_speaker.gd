class_name VoiceSpeaker
extends AudioStreamPlayer3D
## The speaker of one voice, on its player's body: plays what LiveKit delivers, the way VoiceAcoustics says
## it reaches us. Each has a mixer bus of its own under VoIP (the slider still holds it): AcousticBus, and after
## it the suit's radio, a band-pass and a grain.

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
## Level of a voice on the radio (dB): the distance does not count, up to VoiceReach.MAX_M. That of someone 4 m away
## (measured aboard the station, where nothing else is heard).
const RADIO_DB: float = -5.0
## Height of the mouth of a standing player above its origin, its feet (m): VoiceAcoustics.mouth_height.
const MOUTH_HEIGHT_M: float = 1.6

var _playback: AudioStreamGeneratorPlayback = null
var _capacity: int = 0
var _acoustics: AcousticBus = null
var _target := SoundPath.new()
var _probed: bool = false
var _lead_s: float = LEAD_S
var _pan: float = 0.0
var _reach: int = VoiceReach.SPEAK


## [param delay_s]: how much later than it can be the voice is heard (a call over a great distance). [param pan]: the ear
## the radio comes to, -1 (left) .. 1.
func _init(mix_rate: float = 48000.0, delay_s: float = 0.0, pan: float = 0.0) -> void:
	_lead_s = LEAD_S + delay_s
	_pan = pan
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = mix_rate
	generator.buffer_length = BUFFER_S + delay_s
	stream = generator
	position = Vector3(0.0, MOUTH_HEIGHT_M, 0.0)
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	max_db = 0.0
	_apply_reach()


func _ready() -> void:
	_acoustics = AcousticBus.new(StringName("%s%d" % [BUS_PREFIX, get_instance_id()]), &"VoIP", _radio_effects(_pan))
	bus = _acoustics.name
	play()
	_playback = get_stream_playback()
	_capacity = _playback.get_frames_available()
	var silence := PackedVector2Array()
	silence.resize(mini(int((stream as AudioStreamGenerator).mix_rate * _lead_s), _capacity))
	_playback.push_buffer(silence)


## The bus lives as long as the speaker, not as long as it is in the tree: a player who boards a vehicle
## changes parent, and leaves the tree for an instant.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or _acoustics == null:
		return
	VoiceMeter.release(self)  # the face's meter plays into our bus: it goes first
	_acoustics.release()


## Move what [param lk_stream] received into the speaker.
func receive(lk_stream: Object) -> void:
	lk_stream.poll(_playback)
	pitch_scale = catch_up((_capacity - _playback.get_frames_available()) / (stream as AudioStreamGenerator).mix_rate,
			_lead_s)


## The speed a speaker with [param waiting_s] seconds of voice waiting plays at, [param lead_s] being what it keeps.
static func catch_up(waiting_s: float, lead_s: float = LEAD_S) -> float:
	return 1.0 + CATCH_UP_MAX * clampf((waiting_s - lead_s) / CATCH_UP_OVER_S, 0.0, 1.0)


## Whether it was found to come through air, not on the radio.
func on_air() -> bool:
	return _probed and _target.carried


## Whether it comes through the suit's radio, not through air.
func on_radio() -> bool:
	return not _target.carried


## From now on this voice carries as far as [param reach] (VoiceReach).
func reach_as(reach: int) -> void:
	if reach == _reach:
		return
	_reach = reach
	_apply_reach()


func _apply_reach() -> void:
	var row: Dictionary = VoiceReach.TABLE[_reach]
	unit_size = row.near_m
	max_distance = VoiceReach.MAX_M if on_radio() else row.range_m
	max_db = 0.0 if on_radio() else row.db  # or a whisper in our ear is as loud as a voice
	volume_db = RADIO_DB if on_radio() else row.db + (_acoustics.level_db() if _acoustics != null else 0.0)


## From now on this voice is heard as [param path]; with no air to carry it, on the radio.
func hear_as(path: SoundPath) -> void:
	var switched: bool = path.carried != _target.carried
	_target = path
	if switched:
		_switch_radio(on_radio())
	_probed = true
	_acoustics.follow(path)


func _process(delta: float) -> void:
	if _acoustics.advance(delta):
		_apply_reach()


func _switch_radio(on: bool) -> void:
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED if on \
			else AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	panning_strength = 0.0 if on else 1.0  # in the helmet, from nowhere
	_acoustics.enable_own(on)
	_apply_reach()


## The band and the grain of a suit's radio, in the ear [param pan] says.
static func _radio_effects(pan: float) -> Array[AudioEffect]:
	var band := AudioEffectBandPassFilter.new()
	band.cutoff_hz = 1500.0
	band.resonance = 0.35
	var grain := AudioEffectDistortion.new()
	grain.mode = AudioEffectDistortion.MODE_OVERDRIVE
	grain.drive = 0.25
	grain.post_gain = 6.0  # what the band takes off
	if pan == 0.0:
		return [band, grain]
	var ear := AudioEffectPanner.new()
	ear.pan = pan
	return [band, grain, ear]
