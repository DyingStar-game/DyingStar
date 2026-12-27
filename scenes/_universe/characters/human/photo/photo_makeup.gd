class_name PhotoMakeup
extends RefCounted

## The make-up of the eyes a woman's photo shows: how much shadow her lids wear and of which colour, the line and the mascara that go
## with it (CharacterAppearance's eye_shadow, shadow_colour, eye_liner, eyelashes); and the foundation and the blusher that women made up
## so usually wear at her age (skin_with()).
##
## Whether her eyes are made up at all, the photo's network tells (PhotoTraits' "eyes"). How much, the light of her lids over her
## skin's does (lids()): what bare lids have there goes by the skin's lightness and the origin, and what is left is weighed by how 1 554
## made-up women of FFHQ differ from 1 060 bare ones (tools/character/face_survey/lids_measure.py, 2026-12-26), in units of what the
## made-up ones wear on average. One photo tells it to within 0.66 of that, for people who differ by 0.76: it is believed by half, over
## what is usually worn by eyes that the network is as sure of (usual_at()).
## How thick a line is drawn along the lashes no photo of a webcam's size tells: it goes by the whole, of which it is most. That it goes
## on past the eye in a wing is seen: a dark streak beside both outer corners (_wing()).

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
## The bell a place is seen through (its deviation), the skin, and a line past the eye, of the distance between the eyes.
const WIDE: float = 0.0113
const SKIN_WIDE: float = 0.03
const WING_BLUR: float = 0.0032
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
## Made-up eyes wear on average so much for each unit of the logarithm of their odds, and no more than the usual amount (1): next to none
## where the network hesitates (946 women of FFHQ it was never taught, 2026-12-27). It hesitates where the eyes are in the shade, and
## bare lids in the shade read as a shadow worn.
const BY_SURE: float = 0.27
## How much of what one photo's lids tell is believed, over that: where it is worn by none (x), where by the usual amount (y).
const BELIEVED := Vector2(0.4, 0.57)
## A line going on past an eye in a wing, in mm of an eye EYE_LONG wide: a streak from one of WING_RISES over its outer corner along one of
## WING_SLOPES, seen WING_SPAN past it, against the skin WING_BESIDE above and below. Such streaks are that much darker (logarithms: both
## eyes' mean, and each) beside the eyes of one made-up woman of FFHQ in seven, mostly drawn there; one narrower than NARROW (its opening
## over its width) is folded there by a laugh.
const EYE_LONG: float = 25.6
const WING_RISES: Array[float] = [-0.5, 0.5, 1.5]
const WING_SLOPES: Array[float] = [0.0, 0.2, 0.4, 0.6, 0.8]
const WING_SPAN := Vector2(2.9, 6.9)
const WING_BESIDE: float = 2.4
const WING_POINTS: int = 7
const WINGED_FROM := Vector2(-1.0, -0.8)
const NARROW: float = 0.24
## Each eye's outer and inner corner, and the middle of its upper and lower lashes.
const EYES: Array = [[33, 133, 159, 145], [263, 362, 386, 374]]
## What a mascara with no line, a thin one, a full one and a winged one reads as on our faces, drawn and read the same way (2026-12-26);
## and what of CharacterAppearance.eye_shadow's first colour, over them: so many steps read as so much, more of them as this power of it.
const LINES_READ: Array[float] = [0.24, 0.71, 1.01, 1.07]
const STEPS_READ := Vector2(3.0, 0.23)
const STEPS_POWER: float = 0.85
## Without a line, how much of what is left over the mascara is a shadow (the rest: longer lashes, a line too thin to be drawn).
const UNLINED: float = 0.4
## The odds of eye make-up from which some is worn, and the amounts from which a thin line is drawn along the lashes, then a full one.
const WORN_FROM: float = 0.5
const LINED_FROM := Vector2(0.45, 1.25)
## The colour of bare lids' outer half over the skin's: red over green and green over blue (logarithms), told like BARE.
const BARE_HUE: Array[Vector4] = [Vector4(0.061, 0.179, 0.008, -0.093), Vector4(0.080, 0.037, 0.118, -0.126)]
## A light of another colour on the eyes than on the cheeks (the sky under a fringe, a lamp on one side) colours the lids too, and the
## white of the eyes with them: what that white has over the skin, in the same two logarithms, beyond the usual (EYE_WHITE) adds so much
## of its x and of its y to each of the two above. (2026-12-27: of 47 women of FFHQ whose lids were read as blue, 15 had but a blue light.)
const EYE_WHITE := Vector2(-0.283, -0.144)
const BY_EYE_WHITE: Array[Vector2] = [Vector2(0.28, -0.11), Vector2(-0.13, 0.61)]
const HUE_PLACES: Array[int] = [0, 1, 3, 4]
## How that differs with a usual amount of each of CharacterAppearance.SHADOW_TINTS on (our own characters, read the same way), how often
## each is taken to be worn, and how far one photo is read from it.
const HUES_DRAWN: Array[Vector2] = [Vector2(-0.03, -0.06), Vector2(0.06, 0.0), Vector2(-0.02, -0.06), Vector2(0.06, -0.16),
	Vector2(0.21, 0.11), Vector2(0.2, -0.14), Vector2(-0.16, -0.36), Vector2(-0.11, 0.04)]
const OFTEN: Array[float] = [0.34, 0.26, 0.10, 0.07, 0.10, 0.07, 0.03, 0.03]
const HUE_ERROR: float = 0.2
## How much of a shadow as many steps of each colour read as, over the first one's; and the amount from which a grey one is the darkest of
## them (charcoal), whose hue is the first's.
const STRENGTH: Array[float] = [1.0, 1.2, 1.34, 1.25, 0.96, 0.86, 1.07, 1.11]
const DARK_FROM: float = 1.6
const GREY: int = 0
const DARK: int = 2
## The foundation (x, CharacterAppearance.foundation) and the blusher (y, blush) that go with made-up eyes and painted lips, then with
## either alone, up to SKIN_YEARS.x and from SKIN_YEARS.y on: what the skin of FFHQ's women who wear those has over bare ones', in shares
## of what a whole foundation and a whole blusher do to our own heads (tools/character/complexion/foundation.py, 2026-12-27).
const SKIN_WITH_BOTH: Array[Vector2] = [Vector2(0.88, 0.62), Vector2(0.22, 0.62)]
const SKIN_WITH_EYES: Array[Vector2] = [Vector2(0.27, 0.05), Vector2(0.07, 0.4)]
const SKIN_WITH_LIPS: Array[Vector2] = [Vector2(0.45, 0.1), Vector2(0.2, 0.4)]
const SKIN_YEARS := Vector2(24.0, 48.0)


## How light the lids of the face at [param points] (landmarks, pixels of [param image]) are over its skin: { "over": the light of each
## place over the skin's (linear RGB; ROWS, then COLUMNS; both eyes' mean), "skin", "wings": what each eye's outer corner has beside it
## (_wing()) }; {} without the landmarks.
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
	return {"over": over, "skin": skin, "wings": Vector2(_wing(image, points, 0, skin, apart), _wing(image, points, 1, skin, apart))}


## What of CharacterAppearance's a woman's eyes wear whose lids measure [param read] (lids()') on her photo and whose network's
## [param traits] are PhotoTraits.read()'s: { "eye_shadow", "shadow_colour", "eye_liner", "eyelashes" }, nothing (0) of each for bare ones.
static func of(read: Dictionary, traits: Dictionary) -> Dictionary:
	var out: Dictionary = {"eye_shadow": 0, "shadow_colour": 0, "eye_liner": 0, "eyelashes": 0}
	if float(traits.get("eyes", 0.0)) < WORN_FROM:
		return out
	out["eyelashes"] = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	var usual: float = usual_at(float(traits["eyes"]))
	var much: float = amount_of(read, traits["groups"], usual) if not read.is_empty() else usual
	var colour: int = colour_of(read, traits["groups"], much) if not read.is_empty() else GREY
	var drawn: Vector2i = lined_and_shaded(much, colour, winged(read))
	out["eye_liner"] = drawn.x
	out["eye_shadow"] = drawn.y
	out["shadow_colour"] = colour if drawn.y > 0 else 0
	return out


## Whether a line goes on past both eyes that measure [param read] (lids()') in a wing.
static func winged(read: Dictionary) -> bool:
	var wings: Vector2 = read.get("wings", Vector2.ZERO)
	return (wings.x + wings.y) * 0.5 < WINGED_FROM.x and maxf(wings.x, wings.y) < WINGED_FROM.y


## The foundation (x) and the blusher (y) usually worn at [param years] by a woman whose eyes are made up ([param eyes]) and whose lips are
## painted ([param lips]). A photo's light and its compression hide how even a skin is, not that the rest is made up.
static func skin_with(eyes: bool, lips: bool, years: float) -> Vector2:
	if not eyes and not lips:
		return Vector2.ZERO
	var worn: Array[Vector2] = SKIN_WITH_BOTH if eyes and lips else SKIN_WITH_EYES if eyes else SKIN_WITH_LIPS
	return worn[0].lerp(worn[1], clampf(inverse_lerp(SKIN_YEARS.x, SKIN_YEARS.y, years), 0.0, 1.0))


## The line (x, CharacterAppearance.eye_liner) and the steps of a shadow of [param colour] (y, eye_shadow) that, with a mascara, read on
## our faces as [param much], 1 = the usual photo of made-up eyes; [param wing]: whatever line there is goes on past the eye.
static func lined_and_shaded(much: float, colour: int, wing: bool = false) -> Vector2i:
	var line: int = 0 if much < LINED_FROM.x else 3 if wing else 1 if much < LINED_FROM.y else 2
	var over: float = maxf(much - LINES_READ[line], 0.0) * (UNLINED if line == 0 else 1.0) / (STEPS_READ.y * STRENGTH[colour])
	return Vector2i(line, clampi(roundi(STEPS_READ.x * pow(over, STEPS_POWER)), 0, CharacterAppearance.EYE_SHADOW_MOST))


## How much shadow (amount_of()'s) is worn on average by eyes made up with these [param odds].
static func usual_at(odds: float) -> float:
	return clampf(BY_SURE * log(maxf(odds, 1e-4) / maxf(1.0 - odds, 1e-4)), 0.0, 1.0)


## How much shadow made-up lids that measure [param read] wear, 1 = as much as on the usual photo of made-up eyes; [param groups]:
## the odds of the photo's origins (PhotoTraits); [param usual]: usual_at()'s.
static func amount_of(read: Dictionary, groups: PackedFloat32Array, usual: float = 1.0) -> float:
	var by: Vector4 = _told_by(read["skin"], groups)
	var told: float = 0.0
	for i in WEIGHTS.size():
		var light: float = log(maxf(PhotoAppearance.luminance(read["over"][i]), 1e-4))
		told += WEIGHTS[i] * (light - BARE[i].dot(by))
	return maxf(usual + lerpf(BELIEVED.x, BELIEVED.y, usual) * (told - usual), 0.0)


## The likeliest colour (its position in CharacterAppearance.SHADOW_TINTS) of [param much] shadow (amount_of()'s) on the lids that measure
## [param read] (lids()', and "white": the light of the white of the eyes, linear, as far as it was read).
static func colour_of(read: Dictionary, groups: PackedFloat32Array, much: float) -> int:
	var by: Vector4 = _told_by(read["skin"], groups)
	var hue := Vector2.ZERO
	for i in HUE_PLACES:
		var c: Vector3 = (read["over"][i] as Vector3).max(Vector3.ONE * 1e-4)
		hue += Vector2(log(c.x / c.y), log(c.y / c.z)) / HUE_PLACES.size()
	hue -= Vector2(BARE_HUE[0].dot(by), BARE_HUE[1].dot(by))
	var white: Vector3 = read.get("white", Vector3.ZERO)
	if white != Vector3.ZERO:
		var over_skin: Vector3 = (white / (read["skin"] as Vector3)).max(Vector3.ONE * 1e-4)
		var light: Vector2 = Vector2(log(over_skin.x / over_skin.y), log(over_skin.y / over_skin.z)) - EYE_WHITE
		hue -= Vector2(BY_EYE_WHITE[0].dot(light), BY_EYE_WHITE[1].dot(light))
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


## How much darker (a logarithm, below 0) the darkest streak going on past the outer corner of [param eye] (EYES) is than the skin above
## and below it; 0 for an eye narrower than NARROW.
static func _wing(image: Image, points: PackedVector3Array, eye: int, skin: Vector3, apart: float) -> float:
	var outer: Vector2 = _at(points, EYES[eye][0])
	var along: Vector2 = (outer - _at(points, EYES[eye][1])) / EYE_LONG
	if _at(points, EYES[eye][2]).distance_to(_at(points, EYES[eye][3])) < NARROW * EYE_LONG * along.length():
		return 0.0
	var up: Vector2 = along.orthogonal() if along.orthogonal().y < 0.0 else -along.orthogonal()
	var wide: float = maxf(WING_BLUR * apart, 0.5)
	var darkest: float = 0.0
	for slope in WING_SLOPES:
		var beside: Vector2 = (up - along * slope) * WING_BESIDE / sqrt(1.0 + slope * slope)
		for rise in WING_RISES:
			var over: float = 0.0
			for k in WING_POINTS:
				var past: float = lerpf(WING_SPAN.x, WING_SPAN.y, k / (WING_POINTS - 1.0))
				var at: Vector2 = outer + along * past + up * (rise + slope * past)
				over += _light(image, at, wide, skin)
				over -= 0.5 * (_light(image, at + beside, wide, skin) + _light(image, at - beside, wide, skin))
			darkest = minf(darkest, over / WING_POINTS)
	return darkest


## The logarithm of the light of [param image] at the pixel [param at] over the [param skin]'s.
static func _light(image: Image, at: Vector2, wide: float, skin: Vector3) -> float:
	return log(maxf(PhotoAppearance.luminance(_seen(image, at, wide) / skin), 1e-4))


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
