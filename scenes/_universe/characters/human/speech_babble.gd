class_name SpeechBabble
extends Node
## An NPC speaking, until it has a real voice: the rhythm of its words, from their letters (syllables, a breath at a comma, a
## longer one at a full stop), moves its mouth (FaceLife.voice_level) and gives it a sound ([member voice]). A new line follows
## the one being said.

const SYLLABLE_S := 0.16
## Letters of a syllable, about, in the languages of the game.
const LETTERS := 2.6
const COMMA_S := 0.22
const STOP_S := 0.42
## The longest it talks (s), whatever it still has to say: the subtitles are gone by then.
const MOST_S := 14.0

## What is heard of it, null for a mouth that only moves.
var voice: BabbleVoice = null

var _syllables: Array = []  # [starts at (s), lasts (s), how loud 0..1], in order
var _now := 0.0


func _init() -> void:
	set_process(false)


## The syllables of [param text]: [[starts at, lasts, how loud], ...]. The same text is always said the same way. Pure.
static func plan(text: String) -> Array:
	var out: Array = []
	var at := 0.0
	var draw := RandomNumberGenerator.new()
	draw.seed = hash(text)
	for word: String in text.split(" ", false):
		var letters := 0
		for c in word:
			if c.to_lower() != c.to_upper() or (c >= "0" and c <= "9"):
				letters += 1
		for i in ceili(letters / LETTERS):
			var lasts := SYLLABLE_S * draw.randf_range(0.8, 1.25)
			out.append([at, lasts, draw.randf_range(0.55, 0.8) + (0.2 if i == 0 else 0.0)])
			at += lasts
		if word[-1] in [",", ";", ":"]:
			at += COMMA_S
		elif word[-1] in [".", "!", "?", "…"]:
			at += STOP_S
	return out


## How loud (0..1) the mouth is at [param at] in [param syllables] (plan). Pure.
static func level_at(syllables: Array, at: float) -> float:
	for s: Array in syllables:
		if at < s[0]:
			return 0.0
		if at < s[0] + s[1]:
			return s[2] * sin(PI * (at - s[0]) / s[1])
	return 0.0


## How long (s) from [param at] to the next breath in [param syllables] (plan), 0 while breathing. Pure.
static func until_breath(syllables: Array, at: float) -> float:
	var end := at
	for s: Array in syllables:
		if s[0] > end + 0.001:
			break
		end = maxf(end, s[0] + s[1])
	return end - at


## Say [param text], after what is being said.
func say(text: String) -> void:
	var from: float = _now
	if not _syllables.is_empty():
		from = maxf(from, _syllables[-1][0] + _syllables[-1][1] + COMMA_S)
	for s: Array in plan(text):
		if from + s[0] - _now > MOST_S:
			break
		_syllables.append([from + s[0], s[1], s[2]])
	set_process(not _syllables.is_empty())


func is_talking() -> bool:
	return not _syllables.is_empty()


func _process(delta: float) -> void:
	_now += delta
	while not _syllables.is_empty() and _syllables[0][0] + _syllables[0][1] <= _now:
		_syllables.pop_front()
	var face := get_parent().get_node_or_null(^"FaceLife") as FaceLife
	if face != null:
		face.voice_level = level_at(_syllables, _now)
	if voice != null:
		voice.talk(until_breath(_syllables, _now))
	if _syllables.is_empty():
		_now = 0.0
		set_process(false)
