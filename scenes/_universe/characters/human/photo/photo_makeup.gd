class_name PhotoMakeup
extends RefCounted

## The make-up of the eyes a woman's photo shows: how much shadow her lids wear and of which colour, the line and the mascara that go
## with it (CharacterAppearance's eye_shadow, shadow_colour, eye_liner, eyelashes).
##
## Whether her eyes are made up at all, the photo's network tells (PhotoTraits' "eyes"). How much, the light of her lids over her
## skin's does (lids()): what bare lids have there goes by the skin's lightness and the origin, and what is left is weighed by how 1 554
## made-up women of FFHQ differ from 1 060 bare ones (tools/character/face_survey/lids_measure.py, 2026-12-26), in units of what the
## made-up ones wear on average. One photo tells it to within 0.66 of that, for people who differ by 0.76: it is believed by half.
## How thick a line is drawn along the lashes no photo of a webcam's size tells: it goes by the shadow.

## Landmarks of each eye, from its outer corner to its inner one: the upper lashes, the fold over the lid, under the brow, the lower
## lashes, just under them.
const LINES: Array = [
	[[246, 161, 160, 159, 158, 157, 173], [466, 388, 387, 386, 385, 384, 398]],
	[[247, 30, 29, 27, 28, 56, 190], [467, 260, 259, 257, 258, 286, 414]],
	[[113, 225, 224, 223, 222, 221, 189], [342, 445, 444, 443, 442, 441, 413]],
	[[7, 163, 144, 145, 153, 154, 155], [249, 390, 373, 374, 380, 381, 382]],
	[[25, 110, 24, 23, 22, 26, 112], [255, 339, 254, 253, 252, 256, 341]],
]
## A place of a lid is so far (z) between two of those lines (x, y), and the mean of these of their points.
const ROWS: Array[Vector3] = [Vector3(0, 1, 0.35), Vector3(0, 1, 0.65), Vector3(1, 2, 0.7), Vector3(3, 4, 0.6), Vector3(3, 4, 1.0)]
const COLUMNS: Array = [[0, 1], [2, 3, 4], [5, 6]]
## The skin the lids are read against: cheeks and forehead.
const SKIN_AT: Array[int] = [50, 280, 101, 330, 36, 266, 205, 425, 151, 108, 337]
## The bell a place is seen through (its deviation), and the skin, of the distance between the eyes.
const WIDE: float = 0.0113
const SKIN_WIDE: float = 0.03
## The light of bare lids over the skin's at each place (a logarithm; rows, then columns): on a skin of USUAL_LIGHT (the logarithm of
## what it sends), then what a unit of that light, an East Asian and an African origin add.
const USUAL_LIGHT: float = -1.044
const BARE: Array[Vector4] = [
	Vector4(-1.54, -0.31, 0.06, -0.31), Vector4(-1.19, -0.09, 0.38, 0.31), Vector4(-1.45, 0.14, 0.18, 0.14),
	Vector4(-1.17, -0.30, 0.31, -0.51), Vector4(-0.91, -0.03, 0.52, 0.01), Vector4(-1.33, 0.13, 0.43, 0.03),
	Vector4(-0.59, -0.31, 0.13, -0.59), Vector4(-0.58, -0.09, 0.30, 0.04), Vector4(-1.04, 0.03, 0.38, -0.08),
	Vector4(-0.79, -0.24, 0.22, -0.38), Vector4(-0.67, 0.04, 0.25, -0.09), Vector4(-0.85, 0.25, 0.16, 0.14),
	Vector4(-0.59, -0.28, 0.15, -0.45), Vector4(-0.56, 0.01, 0.10, -0.28), Vector4(-0.71, 0.22, 0.13, 0.06),
]
## What each place's difference from that weighs in how much shadow is worn.
const WEIGHTS: Array[float] = [-0.51, -0.30, -0.18, -0.07, -0.37, 0.22, 0.25, 0.14, 0.62, -0.74, -0.74, -0.12, 0.50, 0.23, 0.54]
## How much of what one photo tells is believed, over the usual amount (1).
const BELIEVED: float = 0.57
## The steps of CharacterAppearance.eye_shadow a usual amount is, in its first colour, and what a mascara and a thin line read as alone.
const USUAL_STEPS: float = 3.0
const LINE_ALONE: float = 0.27
## The odds of eye make-up from which some is worn, and the amounts from which a thin line is drawn along the lashes, then a full one.
const WORN_FROM: float = 0.5
const LINED_FROM := Vector2(0.45, 1.5)
## The colour of bare lids' outer half over the skin's: red over green and green over blue (logarithms), told like BARE.
const BARE_HUE: Array[Vector4] = [Vector4(0.068, 0.228, 0.020, -0.132), Vector4(0.102, 0.037, 0.096, -0.256)]
const HUE_PLACES: Array[int] = [0, 1, 3, 4]
## How that differs with a usual amount of each of CharacterAppearance.SHADOW_TINTS on (our own characters, read the same way), how often
## each is taken to be worn, and how far one photo is read from it.
const HUES_DRAWN: Array[Vector2] = [Vector2(-0.07, -0.09), Vector2(0.11, 0.03), Vector2(-0.06, -0.11), Vector2(0.12, -0.33),
	Vector2(0.37, 0.27), Vector2(0.33, -0.24), Vector2(-0.35, -0.65), Vector2(-0.28, 0.12)]
const OFTEN: Array[float] = [0.34, 0.26, 0.10, 0.07, 0.10, 0.07, 0.03, 0.03]
const HUE_ERROR: float = 0.22
## How much of a shadow as many steps of each colour read as, over the first one's; and the amount from which a grey one is the darkest of
## them (charcoal), whose hue is the first's.
const STRENGTH: Array[float] = [1.0, 1.28, 1.53, 1.38, 0.96, 0.82, 1.12, 1.14]
const DARK_FROM: float = 1.6
const GREY: int = 0
const DARK: int = 2


## How light the lids of the face at [param points] (landmarks, pixels of [param image]) are over its skin: { "over": the light of each
## place over the skin's (linear RGB; ROWS, then COLUMNS; both eyes' mean), "skin" }; {} without the landmarks.
static func lids(image: Image, points: PackedVector3Array) -> Dictionary:
	if image == null or points.size() < 468:
		return {}
	var apart: float = (_at(points, 33) + _at(points, 133)).distance_to(_at(points, 362) + _at(points, 263)) * 0.5
	if apart < 8.0:
		return {}
	var tones: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	for i in SKIN_AT:
		var c: Vector3 = _seen(image, _at(points, i), SKIN_WIDE * apart)
		for k in 3:
			tones[k].append(c[k])
	var skin := Vector3.ZERO
	for k in 3:
		tones[k].sort()
		skin[k] = maxf(tones[k][SKIN_AT.size() / 2], 1e-4)
	var over: Array[Vector3] = []
	for row in ROWS:
		for columns: Array in COLUMNS:
			var sum := Vector3.ZERO
			for eye in 2:
				for k: int in columns:
					var low: Vector2 = _at(points, LINES[int(row.x)][eye][k])
					sum += _seen(image, low.lerp(_at(points, LINES[int(row.y)][eye][k]), row.z), WIDE * apart)
			over.append(sum / (2.0 * columns.size()) / skin)
	return {"over": over, "skin": skin}


## What of CharacterAppearance's a woman's eyes wear whose lids measure [param read] (lids()') on her photo and whose network's
## [param traits] are PhotoTraits.read()'s: { "eye_shadow", "shadow_colour", "eye_liner", "eyelashes" }, nothing (0) of each for bare ones.
static func of(read: Dictionary, traits: Dictionary) -> Dictionary:
	var out: Dictionary = {"eye_shadow": 0, "shadow_colour": 0, "eye_liner": 0, "eyelashes": 0}
	if float(traits.get("eyes", 0.0)) < WORN_FROM:
		return out
	out["eyelashes"] = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	var much: float = amount_of(read, traits["groups"]) if not read.is_empty() else 1.0
	var colour: int = colour_of(read, traits["groups"], much) if not read.is_empty() else GREY
	var steps: float = USUAL_STEPS * (much - LINE_ALONE) / (1.0 - LINE_ALONE) / STRENGTH[colour]
	out["eye_shadow"] = clampi(roundi(steps), 0, CharacterAppearance.EYE_SHADOW_MOST)
	out["shadow_colour"] = colour if out["eye_shadow"] > 0 else 0
	out["eye_liner"] = 0 if much < LINED_FROM.x else 1 if much < LINED_FROM.y else 2
	return out


## How much shadow made-up lids that measure [param read] wear, 1 = as much as on the usual photo of made-up eyes; [param groups]:
## the odds of the photo's origins (PhotoTraits).
static func amount_of(read: Dictionary, groups: PackedFloat32Array) -> float:
	var by: Vector4 = _told_by(read["skin"], groups)
	var told: float = 0.0
	for i in WEIGHTS.size():
		var light: float = log(maxf(PhotoAppearance.luminance(read["over"][i]), 1e-4))
		told += WEIGHTS[i] * (light - BARE[i].dot(by))
	return maxf(1.0 + BELIEVED * (told - 1.0), 0.0)


## The likeliest colour (its position in CharacterAppearance.SHADOW_TINTS) of [param much] shadow (amount_of()'s) on those lids.
static func colour_of(read: Dictionary, groups: PackedFloat32Array, much: float) -> int:
	var by: Vector4 = _told_by(read["skin"], groups)
	var hue := Vector2.ZERO
	for i in HUE_PLACES:
		var c: Vector3 = (read["over"][i] as Vector3).max(Vector3.ONE * 1e-4)
		hue += Vector2(log(c.x / c.y), log(c.y / c.z)) / HUE_PLACES.size()
	hue -= Vector2(BARE_HUE[0].dot(by), BARE_HUE[1].dot(by))
	var best: int = 0
	var best_score: float = -INF
	for k in HUES_DRAWN.size():
		var score: float = log(OFTEN[k]) - 0.5 * ((hue - HUES_DRAWN[k] * much) / HUE_ERROR).length_squared()
		if score > best_score:
			best_score = score
			best = k
	return DARK if best == GREY and much > DARK_FROM else best


## What bare lids go by: 1, the light of the skin over the usual one, how East Asian and how African the face is.
static func _told_by(skin: Vector3, groups: PackedFloat32Array) -> Vector4:
	var light: float = log(maxf(PhotoAppearance.luminance(skin), 1e-4)) - USUAL_LIGHT
	return Vector4(1.0, light, groups[3] + groups[4], groups[1])


static func _at(points: PackedVector3Array, i: int) -> Vector2:
	return Vector2(points[i].x, points[i].y)


## The light (linear) of [param image] about the pixel [param at], through a bell of deviation [param wide] (pixels).
static func _seen(image: Image, at: Vector2, wide: float) -> Vector3:
	var step: int = maxi(1, int(wide / 2.0))
	var reach: int = maxi(1, ceili(2.0 * wide / step))
	var centre := Vector2i(floori(at.x), floori(at.y))
	var sum := Vector3.ZERO
	var weights: float = 0.0
	for j in range(-reach, reach + 1):
		var y: int = centre.y + j * step
		if y < 0 or y >= image.get_height():
			continue
		for i in range(-reach, reach + 1):
			var x: int = centre.x + i * step
			if x < 0 or x >= image.get_width():
				continue
			var weight: float = exp(-0.5 * Vector2(x + 0.5 - at.x, y + 0.5 - at.y).length_squared() / (wide * wide))
			var c: Color = image.get_pixel(x, y).srgb_to_linear()
			sum += Vector3(c.r, c.g, c.b) * weight
			weights += weight
	return sum / weights if weights > 0.0 else Vector3.ZERO
