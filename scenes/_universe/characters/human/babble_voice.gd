class_name BabbleVoice
extends AudioStreamPlayer3D
## What an NPC sounds like until it has a real voice: words of no language, from people who mumbled them. One voice and one
## pitch per person, always the same; SpeechBabble tells when to talk and when to breathe.

const CLIPS := "res://assets/_universe/audio/sfx/characters/babble/babble_%s_%02d.ogg"
## Voice -> how many clips it has.
const HERS := { "f01": 16 }
const HIS := { "m02": 4 }
## Pitch of a person, around the recording's: what tells two people of one voice apart; more would sound tampered with.
const PITCH := 0.08
## Loudness (dB) of the voice at UNIT_M from it.
const VOICE_DB := -5.0
const UNIT_M := 2.0
## Not heard past this (m), a little more than a line of speech carries (SayMessage.RANGE_M).
const REACH_M := 10.0
## A clip may last this much more (s) than what is left to say; with less than LEAST_S left none is begun.
const OVER_S := 0.25
const LEAST_S := 0.2

static var _loaded: Dictionary = {}  # path -> AudioStream

var _voice := ""
var _clips := 0
var _last := -1


func _init() -> void:
	name = "BabbleVoice"
	bus = &"SFX"
	volume_db = VOICE_DB
	unit_size = UNIT_M
	max_distance = REACH_M
	attenuation_filter_cutoff_hz = 20500.0


## The voice of the person [param id]: [voice, its number of clips, pitch]. The same id always speaks alike. Pure.
static func voice_of(id: String, hers: bool) -> Array:
	var voices: Dictionary = HERS if hers else HIS
	var draw := RandomNumberGenerator.new()
	draw.seed = hash(id)
	# A voice with many clips is heard more often: it repeats itself less.
	var at := draw.randi_range(1, voices.values().reduce(func(sum: int, n: int) -> int: return sum + n))
	for voice: String in voices:
		at -= voices[voice]
		if at <= 0:
			return [voice, voices[voice], 1.0 + draw.randf_range(-PITCH, PITCH)]
	return []


## Speak as the person [param id], a woman's voice if [param hers].
func be(id: String, hers: bool) -> void:
	var own := voice_of(id, hers)
	_voice = own[0]
	_clips = own[1]
	pitch_scale = own[2]


## Which of the clips that last [param lengths] to play with [param left] s to say: one that fits, not the [param last] one, by
## [param draw] (0..1); the shortest when none fits. Pure.
static func pick(lengths: PackedFloat32Array, left: float, last: int, draw: float) -> int:
	var fit: Array[int] = []
	var shortest := -1
	for i in lengths.size():
		if i == last and lengths.size() > 1:
			continue
		if lengths[i] <= left + OVER_S:
			fit.append(i)
		if shortest < 0 or lengths[i] < lengths[shortest]:
			shortest = i
	return shortest if fit.is_empty() else fit[mini(int(draw * fit.size()), fit.size() - 1)]


## Called while the person talks: [param left] s to the next breath. The clips follow one another without a gap.
func talk(left: float) -> void:
	if playing or left < LEAST_S or _voice == "" or not is_inside_tree():
		return
	var lengths := PackedFloat32Array()
	for i in _clips:
		lengths.append(_clip(i).get_length() / pitch_scale)
	_last = pick(lengths, left, _last, randf())
	stream = _clip(_last)
	play()


func _clip(i: int) -> AudioStream:
	var path := CLIPS % [_voice, i + 1]
	if not _loaded.has(path):
		_loaded[path] = load(path)
	return _loaded[path]
