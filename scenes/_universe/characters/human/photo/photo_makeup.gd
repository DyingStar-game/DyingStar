class_name PhotoMakeup
extends RefCounted

## The make-up of the eyes a woman's photo shows: the line drawn along her upper lashes and the one under her eyes, how much shadow her lids
## wear and of which colour, the mascara that goes with them (CharacterAppearance's eye_liner, eye_under, eye_shadow, shadow_colour,
## eyelashes); and the foundation and the blusher that women made up so usually wear at her age (skin_with()).
##
## A line drawn along the lashes is told from bare lashes by neither how dark nor how wide they are: on photos a bare eye's are as black,
## and two millimetres of them. A shadow is told from the shade of an eye that is set deep, or lit from above, no better. So all of it is
## told by a network that sees the pair of eyes (PhotoLines' "eyes"; tools/character/face_survey/makeup_read.py), which learnt it on 384
## women of FFHQ told by eye. Of those it was not shown (each fifth in turn), it finds a line on 86 in 100 of the women who wear one and
## on 11 in 100 of the bare ones, nearly always the thinnest; by the light of the lids alone, 13 bare women in 34 were given one.
## A shadow's colour it tells no better than the lids' own hue over the cheeks' does: the two are read together (colour_of()).

## What the network gives (FaceDetectNative.Lines' "eyes_told"), in order, as odds (their logarithm): that the eyes are made up; that the
## line along the upper lashes is a thin one at least, a full one, one going on past the eye; that there is one under the eye, and all
## along it; that the shadow is a light one at least, a medium one, a heavy one. Then the shares (logarithms) of the colours it is told
## by: CharacterAppearance.SHADOW_TINTS' eight, and a light one, which only shines.
const TOLD: int = 18
const LINE_TOLD: int = 1
const UNDER_TOLD: int = 4
const SHADOW_TOLD: int = 6
const COLOUR_TOLD: int = 9
const COLOURS_TOLD: int = 9
## The odds (0..1) from which each step of the two lines is drawn: those that keep what is drawn the nearest to what the women told by
## eye wear, a line on bare lashes counted worse than one that is missed (makeup_read.py law; the constants below too).
const LINE_FROM: Array[float] = [0.75, 0.5, 0.35]
const UNDER_FROM: Array[float] = [0.45, 0.4]
## The same for a shadow; and the steps of CharacterAppearance.eye_shadow each of its own steps adds, by its odds: drawn, 2.2 of them are
## as dark over bare lids as the photos' light shadows, 5.1 as the medium ones, 7 as the heavy ones.
const SHADOW_FROM: float = 0.5
const SHADOW_ADDS: Array[float] = [2.2, 2.9, 1.9]
## The odds of make-up from which some is worn: a mascara, whatever else.
const WORN_FROM: float = 0.5
## What a pair of glasses takes off what the network gives of the first six (their logarithms; it learnt on eyes that wore none): with it
## put back, as many women are told made up behind glasses as without. Of 65 told by eye behind theirs (tools/character/face_survey/
## glasses_law.py, 2026-12-29), it finds a line on 6 in 10 of those who wear one, 2 in 10 without this; a shadow it does not tell there.
const GLASSES_TAKE: Array[float] = [1.0, 1.7, 1.4, 0.9, 1.2, 1.0]
## The line made-up eyes are given where only PhotoTraits' network saw them: the usual one, thin.
const LINE_UNTOLD: int = 1

## Where a lid's hue is read: landmarks of each eye from its outer corner to its middle, along the upper lashes, then along the fold
## over the lid; so far from the first to the second.
const LASHES_AT: Array = [[246, 161, 160, 159, 158], [466, 388, 387, 386, 385]]
const FOLD_AT: Array = [[247, 30, 29, 27, 28], [467, 260, 259, 257, 258]]
const LID_AT: Array[float] = [0.35, 0.65]
## Of those, the ones of its outer third, which count together for as much as the others.
const OUTER: int = 2
## The skin the lids are read against: cheeks and forehead.
const SKIN_AT: Array[int] = [50, 280, 101, 330, 36, 266, 205, 425, 151, 108, 337]
## The bell a place is seen through (its deviation), and the skin, of the distance between the eyes.
const WIDE: float = 0.0113
const SKIN_WIDE: float = 0.03
## The hue of bare lids over the skin's: red over green (x) and green over blue (y), logarithms, on a skin of USUAL_LIGHT (the logarithm
## of what it sends), then what a unit of that light, an East Asian and an African origin add (1 060 of FFHQ's women; lids_measure.py).
const USUAL_LIGHT: float = -1.044
const BARE_HUE: Array[Vector2] = [Vector2(0.061, 0.080), Vector2(0.179, 0.037), Vector2(0.008, 0.118), Vector2(-0.093, -0.126)]
## A light of another colour on the eyes than on the cheeks (the sky under a fringe, a lamp on one side) colours the lids too, and the
## white of the eyes with them: what that white has over the skin, in the same two logarithms, beyond the usual (EYE_WHITE) adds so much
## of its x and of its y to each of the two above. (2026-12-27: of 47 women of FFHQ whose lids were read as blue, 15 had but a blue light.)
const EYE_WHITE := Vector2(-0.283, -0.144)
const BY_EYE_WHITE: Array[Vector2] = [Vector2(0.28, -0.11), Vector2(-0.13, 0.61)]
## How that differs under a shadow of each of CharacterAppearance.SHADOW_TINTS, on the women told by eye; how far one photo is read from it
## (the inverse of the covariance: x's, both's, y's); and how much the network's shares count beside it. (Two wore a green one: half way
## between theirs and ours.)
const SHADOW_HUES: Array[Vector2] = [Vector2(-0.15, -0.18), Vector2(0.05, -0.08), Vector2(-0.27, -0.25), Vector2(-0.22, -0.45),
	Vector2(0.04, 0.02), Vector2(0.26, -0.19), Vector2(-0.36, -0.45), Vector2(-0.5, 0.07)]
const HUE_SURE := Vector3(12.1, -5.6, 11.5)
const SHARES_COUNT: float = 0.75
## A shadow told as one that only shines with this share or more is not drawn: ours darken.
const LIGHT_FROM: float = 0.45

## The foundation (x, CharacterAppearance.foundation) and the blusher (y, blush) that go with made-up eyes and painted lips, then with
## either alone, up to SKIN_YEARS.x and from SKIN_YEARS.y on: what the skin of FFHQ's women who wear those has over bare ones', in shares
## of what a whole foundation and a whole blusher do to our own heads (tools/character/complexion/foundation.py, 2026-12-27).
const SKIN_WITH_BOTH: Array[Vector2] = [Vector2(0.88, 0.62), Vector2(0.22, 0.62)]
const SKIN_WITH_EYES: Array[Vector2] = [Vector2(0.27, 0.05), Vector2(0.07, 0.4)]
const SKIN_WITH_LIPS: Array[Vector2] = [Vector2(0.45, 0.1), Vector2(0.2, 0.4)]
const SKIN_YEARS := Vector2(24.0, 48.0)


## The light of the lids of the face at [param points] (landmarks, pixels of [param image]), and of the skin they are read against (linear):
## { "over": the lids' over the skin's, "skin" }; {} without the landmarks.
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
	# (The mean of four places' logarithms: outer third and middle, low and high.)
	var over := Vector3.ZERO
	for share in LID_AT:
		for outer: bool in [true, false]:
			var sum := Vector3.ZERO
			var places: int = 0
			for eye in 2:
				for k in (range(OUTER) if outer else range(OUTER, (LASHES_AT[eye] as Array).size())):
					sum += _seen(image, _at(points, LASHES_AT[eye][k]).lerp(_at(points, FOLD_AT[eye][k]), share), WIDE * apart)
					places += 1
			var c: Vector3 = (sum / places / skin).max(Vector3.ONE * 1e-4)
			over += Vector3(log(c.x), log(c.y), log(c.z)) * 0.25
	return {"over": Vector3(exp(over.x), exp(over.y), exp(over.z)), "skin": skin}


## What of CharacterAppearance's a woman's eyes wear: { "eye_liner", "eye_under", "eye_shadow", "shadow_colour", "eyelashes" }, nothing
## (0) of each for bare ones. [param told]: what the eyes' network gives (TOLD numbers; empty without it), [param read]: lids()' (and
## "white": the light of the white of the eyes, linear, as far as it was read; {} where nothing was), [param traits]: PhotoTraits.read()'s
## (and "glasses", PhotoLines': GLASSES_TAKE).
static func of(told: PackedFloat32Array, read: Dictionary, traits: Dictionary) -> Dictionary:
	var out: Dictionary = {"eye_liner": 0, "eye_under": 0, "eye_shadow": 0, "shadow_colour": 0, "eyelashes": 0}
	var worn: bool = float(traits.get("eyes", 0.0)) >= WORN_FROM
	if told.size() == TOLD:
		if PhotoLines.wears_glasses(traits):
			told = told.duplicate()
			for k in GLASSES_TAKE.size():
				told[k] += GLASSES_TAKE[k]
		out["eye_liner"] = _steps(told, LINE_TOLD, LINE_FROM)
		out["eye_under"] = _steps(told, UNDER_TOLD, UNDER_FROM)
		var colour: int = colour_of(told, read, traits["groups"])
		if colour >= 0 and _odds(told[SHADOW_TOLD]) >= SHADOW_FROM:
			var much: float = 0.0
			for k in SHADOW_ADDS.size():
				much += SHADOW_ADDS[k] * _odds(told[SHADOW_TOLD + k])
			out["eye_shadow"] = clampi(roundi(much), 1, CharacterAppearance.EYE_SHADOW_MOST)
			out["shadow_colour"] = colour
		worn = _odds(told[0]) >= WORN_FROM or out["eye_liner"] > 0 or out["eye_under"] > 0 or out["eye_shadow"] > 0
	elif worn:
		out["eye_liner"] = LINE_UNTOLD
	if worn:
		out["eyelashes"] = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	return out


## The likeliest colour (its position in CharacterAppearance.SHADOW_TINTS) of the shadow worn by the eyes the network gives [param told]
## of, on the lids that measure [param read] (lids()', and "white"); -1 for one that only shines. [param groups]: the odds of the photo's
## origins.
static func colour_of(told: PackedFloat32Array, read: Dictionary, groups: PackedFloat32Array) -> int:
	var all: float = 0.0
	for k in COLOURS_TOLD:
		all += exp(told[COLOUR_TOLD + k])
	if exp(told[COLOUR_TOLD + COLOURS_TOLD - 1]) / all >= LIGHT_FROM:
		return -1
	var hue: Vector2 = hue_over_bare(read, groups) if not read.is_empty() else Vector2.ZERO
	var best: int = 0
	var best_score: float = -INF
	for k in SHADOW_HUES.size():
		var score: float = told[COLOUR_TOLD + k]
		if not read.is_empty():
			var off: Vector2 = hue - SHADOW_HUES[k]
			score = SHARES_COUNT * score - 0.5 * (HUE_SURE.x * off.x * off.x + 2.0 * HUE_SURE.y * off.x * off.y + HUE_SURE.z * off.y * off.y)
		if score > best_score:
			best_score = score
			best = k
	return best


## The hue of the lids that measure [param read] over bare ones' on such a skin, in such a light: red over green, green over blue
## (logarithms).
static func hue_over_bare(read: Dictionary, groups: PackedFloat32Array) -> Vector2:
	var hue: Vector2 = _hue(read["over"])
	var light: float = log(maxf(PhotoAppearance.luminance(read["skin"]), 1e-4)) - USUAL_LIGHT
	hue -= BARE_HUE[0] + BARE_HUE[1] * light + BARE_HUE[2] * (groups[3] + groups[4]) + BARE_HUE[3] * groups[1]
	var white: Vector3 = read.get("white", Vector3.ZERO)
	if white != Vector3.ZERO:
		var lamp: Vector2 = _hue(white / (read["skin"] as Vector3)) - EYE_WHITE
		hue -= Vector2(BY_EYE_WHITE[0].dot(lamp), BY_EYE_WHITE[1].dot(lamp))
	return hue


## The foundation (x) and the blusher (y) usually worn at [param years] by a woman whose eyes are made up ([param eyes]) and whose lips are
## painted ([param lips]). A photo's light and its compression hide how even a skin is, not that the rest is made up.
static func skin_with(eyes: bool, lips: bool, years: float) -> Vector2:
	if not eyes and not lips:
		return Vector2.ZERO
	var worn: Array[Vector2] = SKIN_WITH_BOTH if eyes and lips else SKIN_WITH_EYES if eyes else SKIN_WITH_LIPS
	return worn[0].lerp(worn[1], clampf(inverse_lerp(SKIN_YEARS.x, SKIN_YEARS.y, years), 0.0, 1.0))


## How many steps in a row, from [param first] on, [param told] gives the odds [param from] of.
static func _steps(told: PackedFloat32Array, first: int, from: Array[float]) -> int:
	for k in from.size():
		if _odds(told[first + k]) < from[k]:
			return k
	return from.size()


static func _odds(logit: float) -> float:
	return 1.0 / (1.0 + exp(-logit))


static func _hue(light: Vector3) -> Vector2:
	var c: Vector3 = light.max(Vector3.ONE * 1e-4)
	return Vector2(log(c.x / c.y), log(c.y / c.z))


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
