class_name MouthSpeech
extends RefCounted

## The shapes a talking mouth takes (weights of HumanBuilder.LIFE_SHAPES, in the order of SHAPES): from what a voice
## sounds like (of_bands), or letter by letter from a line that nobody voices (sounds_of, at).
##
## Weighed on the lips of 24 people saying the same two sentences (RAVDESS, tools/character/face_survey/README.md): an
## ordinary voice parts the lips by 2 mm, by 7 on an open vowel, draws the corners in by 7 mm on an "oh", and truly shuts
## the mouth on a "b". What a sound tells of the lips stops there: the rest is each person's own way to speak.

## The life shapes a voice moves.
const SHAPES: Array[StringName] = [&"jaw_open", &"mouth_round", &"mouth_wide", &"mouth_closed", &"teeth_shown", &"lip_bitten"]
enum { JAW, ROUND, WIDE, CLOSED, TEETH, BITTEN }

## What the lips do on each family of sounds, at an ordinary voice, in the order of SHAPES; and how long it lasts (s).
## The vowels as in "part", "bed", "see", "door", "who"; m, b and p; f and v; s, z, t, d and n; ch and j; l; r; k, g and h.
const SOUNDS: Dictionary = {
	"a": [0.4, 0.0, 0.0, 0.0, 0.0, 0.0],
	"e": [0.14, 0.0, 0.25, 0.0, 0.0, 0.0],
	"i": [0.0, 0.0, 0.3, 0.0, 0.15, 0.0],
	"o": [0.28, 0.6, 0.0, 0.0, 0.0, 0.0],
	"u": [0.06, 0.85, 0.0, 0.0, 0.0, 0.0],
	"m": [0.0, 0.0, 0.0, 1.0, 0.0, 0.0],
	"f": [0.0, 0.0, 0.0, 0.0, 0.0, 0.9],
	"s": [0.0, 0.0, 0.0, 0.0, 0.3, 0.0],
	"j": [0.0, 0.5, 0.0, 0.0, 0.35, 0.0],
	"l": [0.1, 0.0, 0.1, 0.0, 0.0, 0.0],
	"r": [0.08, 0.25, 0.0, 0.0, 0.1, 0.0],
	"k": [0.12, 0.0, 0.0, 0.0, 0.0, 0.0],
	" ": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
}
const VOWELS: String = "aeiou"
const VOWEL_S: float = 0.11
const CONSONANT_S: float = 0.065
## A breath at a comma, at the end of a sentence (s).
const COMMA_S: float = 0.18
const STOP_S: float = 0.35
## How letters are said, the longest first; French and English share enough of them for lips.
const LETTERS: Dictionary = {
	"eau": "o", "oeu": "e", "oui": "ui", "tch": "j", "igh": "ai", "our": "ur", "oin": "ues", "ion": "io",
	"au": "o", "aw": "o", "ow": "o", "ou": "u", "oo": "u", "eu": "u", "oi": "ua", "oa": "o", "ai": "e", "ei": "e", "ay": "e",
	"ey": "e", "ee": "i", "ea": "i", "ie": "i", "ch": "j", "sh": "j", "th": "s", "ph": "f", "qu": "k", "gn": "s", "gh": "", "ck": "k",
	"a": "a", "à": "a", "â": "a", "ä": "a", "á": "a", "e": "e", "é": "e", "è": "e", "ê": "e", "ë": "e", "i": "i", "î": "i", "ï": "i",
	"í": "i", "y": "i", "o": "o", "ô": "o", "ö": "o", "ó": "o", "u": "u", "ù": "u", "û": "u", "ü": "u", "ú": "u", "w": "u", "œ": "e",
	"æ": "e", "m": "m", "b": "m", "p": "m", "f": "f", "v": "f", "s": "s", "z": "s", "x": "ks", "c": "s", "ç": "s", "t": "s", "d": "s",
	"n": "s", "ñ": "s", "ß": "s", "j": "j", "l": "l", "r": "r", "k": "k", "g": "k", "q": "k", "h": "",
}
## What stands for a letter of another script, or a digit: the lips move, they cannot be read.
const FOREIGN: Array[String] = ["ka", "si", "mo", "le", "ra", "u", "sa", "fi"]
const PAUSES: String = ",;:.!?…"
## What a voice murmurs whose words are not known, in SOUNDS.
const MURMUR: String = "kalomesarikomelafusemajoli"
## The lips are ahead of the sound they make by this much (s).
const AHEAD_S: float = 0.05

## Where VoiceMeter.BAND_EDGES' bands lie, dB under the voice's loudest: what tells one sound from another.
const _LOUD_DB := Vector2(-34.0, -13.0)  # from silence to a full voice


## The lips' weights (SHAPES) for a voice whose [param bands] (VoiceMeter.bands, dB) are heard now, [param loudest]
## being the loudest it was lately. Phonetics' own rules: an open vowel rings around 900 Hz, "ee" and "eh" past 1.7 kHz,
## rounded lips keep nothing up there; lips shut let a hum through; a hiss goes over the teeth.
static func of_bands(bands: PackedFloat32Array, loudest: float) -> PackedFloat32Array:
	var out := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	if bands.size() != VoiceMeter.BAND_COUNT:
		return out
	var b: PackedFloat32Array = bands.duplicate()
	for k in b.size():
		b[k] = clampf(b[k] - loudest, -60.0, 10.0)
	var voiced: float = _sum_db([b[0], b[1], b[2], b[3]])
	var hiss: float = _sum_db([b[7], b[8]])
	var loud: float = smoothstep(_LOUD_DB.x, _LOUD_DB.y, _sum_db([voiced, b[4], b[5], b[6], hiss]))
	var open: float = smoothstep(-18.0, 3.0, b[3] - _sum_db([b[0], b[1]]))
	var hum: float = smoothstep(6.0, 13.0, b[0] - b[2]) * smoothstep(-30.0, -14.0, b[0]) * smoothstep(22.0, 31.0, -b[3])
	var hissed: float = smoothstep(-6.0, 8.0, hiss - voiced) * smoothstep(-46.0, -30.0, hiss)
	var dark: float = smoothstep(14.0, 26.0, b[2] - b[5])
	var bright: float = smoothstep(2.0, 10.0, _sum_db([b[5], b[6]]) - b[4]) * (1.0 - open)
	var vowel: float = loud * (1.0 - hum) * (1.0 - hissed)
	out[JAW] = vowel * (0.05 + 0.33 * open)
	out[ROUND] = vowel * dark * (0.45 + 0.25 * open)
	out[WIDE] = vowel * bright * 0.4
	out[CLOSED] = hum
	out[TEETH] = 0.35 * hissed
	return out


## The loudness (dB) of [param bands] together.
static func loudness(bands: PackedFloat32Array) -> float:
	return _sum_db(bands)


static func _sum_db(levels: Array) -> float:
	var power: float = 0.0
	for level: float in levels:
		power += pow(10.0, level * 0.1)
	return 10.0 * log(maxf(power, 1e-12)) / log(10.0)


## A line of text as the sounds (SOUNDS) its lips make, in order; a pause is "," or ".".
static func sounds_of(line: String) -> String:
	var out := ""
	for word: String in line.to_lower().replace("'", " ").replace("’", " ").split(" ", false):
		var at: int = 0
		while at < word.length():
			var letter: String = word[at]
			if PAUSES.contains(letter):
				out += "," if letter in [",", ";", ":"] else "."
				at += 1
				continue
			# (an "e" that ends a word is not said: "are", "table")
			if letter == "e" and word.length() > 2 and at > 1 and _ends(word, at + 1):
				at += 1
				continue
			var taken: int = 0
			for length: int in [3, 2, 1]:
				var cluster: String = word.substr(at, length)
				if cluster.length() == length and LETTERS.has(cluster):
					out += LETTERS[cluster]
					taken = length
					break
			if taken == 0:
				var code: int = word.unicode_at(at)
				if code > 127 or (code >= 48 and code <= 57):
					out += FOREIGN[code % FOREIGN.size()]
				taken = 1
			at += taken
	return out


## Whether nothing but punctuation is left of [param word] from [param at].
static func _ends(word: String, at: int) -> bool:
	for k in range(at, word.length()):
		var code: int = word.unicode_at(k)
		if code > 127 or (code >= 97 and code <= 122):
			return false
	return true


static func _lasts(sound: String) -> float:
	match sound:
		",":
			return COMMA_S
		".":
			return STOP_S
	return VOWEL_S if VOWELS.contains(sound) else CONSONANT_S


## How long a line's sounds (sounds_of) take to say (s).
static func duration(sounds: String) -> float:
	var total: float = 0.0
	for sound in sounds:
		total += _lasts(sound)
	return total


## The lips' weights (SHAPES) at [param t] s into a line's sounds; empty once it is said.
static func at(sounds: String, t: float) -> PackedFloat32Array:
	var left: float = t + AHEAD_S
	for sound in sounds:
		left -= _lasts(sound)
		if left < 0.0:
			return PackedFloat32Array(SOUNDS.get(sound, SOUNDS[" "]))
	return PackedFloat32Array()


## The lips' weights (SHAPES) at [param t] s of an endless murmur: a voice of which only the loudness is known.
static func babble(t: float) -> PackedFloat32Array:
	return PackedFloat32Array(SOUNDS[MURMUR[int(t / 0.09) % MURMUR.length()]])
