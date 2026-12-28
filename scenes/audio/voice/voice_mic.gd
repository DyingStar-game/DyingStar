class_name VoiceMic
extends RefCounted
## Makes a microphone pleasant for the others, before it is sent: brings a faint headset and a loud one to
## the same level, and in open microphone sends nothing while nobody speaks. Plain arithmetic on the samples,
## no node: feed() takes what was captured and gives what is to be sent.

## The level speech is brought to, and the most it is raised or lowered by (dB).
const TARGET_DB: float = -20.0
const RAISE_MAX_DB: float = 15.0
const LOWER_MAX_DB: float = -9.0
## Speed of that correction (dB/s). Slow: a whisper and a shout stay a whisper and a shout.
const CORRECT_DB_S: float = 3.0
## A sound is speech when it is this far over the background noise, and over the floor (dB).
const SPEECH_OVER_NOISE_DB: float = 10.0
const FLOOR_DB: float = -52.0
## How fast the background noise is found to be louder (dB/s); found quieter at once.
const NOISE_RISE_DB_S: float = 1.5
## Kept sending after the last speech (s): the ends of words, the pauses between them.
const HANG_S: float = 0.6
## Sound from just before the speech, sent with it (s): the start of the first word.
const LEAD_S: float = 0.12
## Over this the peaks are rounded off rather than cut.
const SOFT_FROM: float = 0.8

var gain_db: float = 0.0
var noise_db: float = -60.0
## Peak (0..1) of what the last feed() sent.
var peak: float = 0.0
var _rate: float
var _hang_s: float = 0.0
var _lead := PackedFloat32Array()


func _init(mix_rate: float) -> void:
	_rate = mix_rate


## Forget what was heard, not how loud this microphone is.
func reset() -> void:
	_hang_s = 0.0
	_lead.clear()
	peak = 0.0


## What to send of the [param frames] just captured. [param gated]: only when someone speaks.
func feed(frames: PackedVector2Array, gated: bool) -> PackedFloat32Array:
	var count: int = frames.size()
	peak = 0.0
	if count == 0:
		return PackedFloat32Array()
	var mono := PackedFloat32Array()
	mono.resize(count)
	var energy: float = 0.0
	for i in count:
		var frame: Vector2 = frames[i]
		var sample: float = (frame.x + frame.y) * 0.5
		mono[i] = sample
		energy += sample * sample
	var seconds: float = count / _rate
	var level_db: float = maxf(linear_to_db(sqrt(energy / count)), -90.0)
	noise_db = minf(noise_db + NOISE_RISE_DB_S * seconds, level_db)
	var speech: bool = is_speech(level_db, noise_db)
	if speech:
		_hang_s = HANG_S
		gain_db = move_toward(gain_db, wanted_gain_db(level_db), CORRECT_DB_S * seconds)
	else:
		_hang_s -= seconds
	if gated and _hang_s <= 0.0:
		_lead.append_array(mono)
		var keep: int = int(LEAD_S * _rate)
		if _lead.size() > keep:
			_lead = _lead.slice(_lead.size() - keep)
		return PackedFloat32Array()
	if not _lead.is_empty():
		_lead.append_array(mono)
		mono = _lead
		_lead = PackedFloat32Array()
	var gain: float = db_to_linear(gain_db)
	for i in mono.size():
		var sample: float = mono[i] * gain
		var size: float = absf(sample)
		if size > SOFT_FROM:
			size = SOFT_FROM + (1.0 - SOFT_FROM) * tanh((size - SOFT_FROM) / (1.0 - SOFT_FROM))
			sample = size * signf(sample)
		mono[i] = sample
		if size > peak:
			peak = size
	return mono


static func is_speech(level_db: float, background_db: float) -> bool:
	return level_db > maxf(background_db + SPEECH_OVER_NOISE_DB, FLOOR_DB)


static func wanted_gain_db(level_db: float) -> float:
	return clampf(TARGET_DB - level_db, LOWER_MAX_DB, RAISE_MAX_DB)
