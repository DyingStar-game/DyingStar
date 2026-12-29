class_name PhotoAppearance
extends RefCounted

## A character's colours from a photo (the photo-to-character): the skin's own hue and redness, the eyes', a lipstick's, and how light the
## hair shows over the skin. How dark the skin is and the hair's pigments, which a photo's light hides, the photo's network tells
## (PhotoLook). What is read here is read against what is beside it on the photo:
##   - how pink and how golden the skin is by what it has over what is expected of it under that light, which the white of the eyes
##     tells (own_hue);
##   - its redness by the cheeks' a* over the forehead's (the survey's measure);
##   - the eyes by the iris' colour against the white of the eye beside it (the lids shade both alike): brown, hazel or green, blue or
##     grey first, each as likely as it is among people of the face's origins, then the colour of ours that looks the nearest once drawn;
##   - a woman's lipstick by her lips against her cheek, as likely to be worn as the network says (lip_colour_for).
## A black and white photo tells no hue: the skin's warmth and redness are then left as they are, the eyes told by how light they are.
## Freckles are not read: on photos they come out smoothed away or mistaken for stubble (the survey's spot
## count put a freckled face at the 16th percentile, a stubbled one at the 71st). The photos never leave memory.

## MediaPipe's landmarks: each eye's contour, iris centre and rim; the cheeks', the forehead's.
const EYES: Array = [
	[[33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7], 468, [469, 470, 471, 472]],
	[[263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249], 473, [474, 475, 476, 477]],
]
const CHEEKS: Array[int] = [205, 425]
const FOREHEAD: int = 151
## The lips' outer and inner outlines.
const LIPS_OUTER: Array[int] = [61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185]
const LIPS_INNER: Array[int] = [78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191]
## Patches' radius, over the distance between the irises.
const PATCH: float = 0.22
## Where a beard is read (beard_over_skin). The skin it is told against: the tops of the cheeks, the forehead. The jaw's edge on each
## side, by pairs of landmarks, and how far in towards the mouth. The chin's hairs: down from the lower lip to the chin's tip (x: from,
## y: to) and across it (z: this far each side, over the mouth's width); the moustache's, that far across.
const BEARD_BESIDE: Array[int] = [50, 280, 117, 346, 151, 9]
const BEARD_SIDES: Array = [[172, 136], [136, 150], [150, 149], [397, 365], [365, 379], [379, 378]]
const BEARD_SIDES_IN: Array[float] = [0.12, 0.25, 0.38]
const BEARD_CHIN := Vector3(0.45, 0.95, 0.38)
const BEARD_LIP: float = 0.36
## The radius each point of it is the mean of, over the distance between the irises, and the quantiles its darker part (its coloured hairs)
## and its lighter one are between.
const BEARD_POINT: float = 0.02
const BEARD_DARKER := Vector2(0.05, 0.3)
const BEARD_LIGHTER := Vector2(0.7, 0.95)
const LIP_TOP: int = 0
const LIP_BOTTOM: int = 17
const NOSE_FOOT: int = 2
const MOUTH_CORNERS: Array[int] = [61, 291]
## The segmenter's classes (FaceDetectNative).
const CLASS_HAIR: int = 1
const CLASS_FACE_SKIN: int = 3
## The most pixels of a class whose colours are read (_class_pixels).
const CLASS_PIXELS: float = 8000.0
## The most pixels read across a patch of skin (_patch).
const PATCH_STEPS: float = 50.0
## The skin tone from which the eyes are brown whatever the iris shows (none of 31 dark-skinned photos' were not, and
## 7 of them still read blue: 150 -> 156 of 173 eyes told right). As random() draws them.
const DARK_SKIN_TONE: float = 0.6
## What a skin is expected to show on a photo of red (x: ln of red over green) and of gold (y: ln of green over blue): so much for anyone,
## by how light it is there (ln of its green) and that squared; by the white of the eyes beside it, which the same lamp lights -- its red,
## its gold, how much lighter than the skin it is; by who shows it -- their age (20 years, from 40 on) and that squared, whether they are a
## man, and the odds of each of PhotoTraits' origins but the first. (The white itself reddens and yellows with age.) 2 400 of FFHQ's adults,
## face_survey/skin_hue.py, 2026-12-28.
const SKIN_LAW: Array[Vector2] = [Vector2(0.108, 0.031), Vector2(-0.402, -0.175), Vector2(-0.058, -0.040), Vector2(0.422, -0.031),
		Vector2(0.053, 0.805), Vector2(0.136, 0.038), Vector2(-0.017, -0.017), Vector2(-0.015, -0.011), Vector2(-0.028, -0.026),
		Vector2(-0.061, 0.123), Vector2(0.032, 0.127), Vector2(-0.027, 0.014), Vector2(0.029, 0.104), Vector2(0.014, 0.143),
		Vector2(0.045, 0.094)]
## The share of what a photo's skin has over that which is the person's, the rest being its light still, and the furthest it is taken. On
## 228 people whose true hue is known (Ava-256, one set of lamps for all), what is left over goes with it (0.43 of the red, 0.57 of the
## gold), each unit of it for 0.42 and 0.48; everyday lamps say less. A warm lamp and a cold one moved the hue of one person by 1.7 times
## what people differ by when it was read as it shows.
const SKIN_KEPT := Vector2(0.3, 0.45)
const SKIN_FURTHEST := Vector2(0.12, 0.17)
## The darker the skin on the photo (ln of its green), the less of it is: twice as much is left over, of anybody's, on the darkest (0.22
## against 0.11 of the red). All of SKIN_KEPT down to x, this share (z) of it from y on.
const SKIN_IN_THE_DARK := Vector3(-1.2, -3.0, 0.25)
## So is it the more its lamp is coloured, as the white of the eyes tells it: what is left over goes from 0.12 of the gold under a usual
## lamp to 0.23 under a deep yellow one (the same 2 400 photos). Half of it is, of a white this far from the usual (its red, its gold).
const SKIN_UNDER_A_LAMP := Vector2(0.6, 0.35)
## The usual white of the eyes, for a photo that shows none (the same photos' median: its red, its gold, how much lighter than the skin).
const EYE_WHITE_USUAL := Vector3(0.335, 0.126, 0.0)
## A photo whose cheeks have less colour than this (their Lab chroma) is a black and white one (the least of 49 in colours: 8.7).
const COLOURLESS: float = 3.0
## Redness: the creator's default at this a* difference (cheeks over forehead), and per unit of it (gently: a
## redness of 0.5 already made a photo's pink cheeks too red).
const REDNESS_AT: float = 3.0
const REDNESS_DEFAULT: float = 0.3
const REDNESS_PER_UNIT: float = 0.025
## Eyes: what an iris of each catalogue colour (CharacterAppearance.EYE_TINTS) measures on our own faces drawn in the creator, over the
## cheeks' skin (logarithms): how light it is, how much redder (red over green) and how much bluer (blue over green). measure()'s means on
## four fair faces, 2026-12-27. Over the white beside it, which is pink, veined or in the lids' shade, one iris was any of three colours.
const EYES_DRAWN: Array[Vector3] = [Vector3(-2.77, 0.11, -0.08), Vector3(-2.30, 0.10, -0.15), Vector3(-2.03, -0.27, -0.22),
		Vector3(-1.93, -0.47, 0.00), Vector3(-1.84, -0.56, 0.23), Vector3(-1.60, -0.51, 0.21), Vector3(-2.15, -0.65, 0.31),
		Vector3(-1.81, -0.43, 0.12), Vector3(-1.48, -0.46, 0.16), Vector3(-3.37, 0.11, -0.08), Vector3(-2.15, 0.14, -0.25),
		Vector3(-2.11, -0.13, -0.18)]
## How far a photo is off in each of the three.
const EYES_ERROR := Vector3(0.4, 0.15, 0.15)
## A darker cheek makes the same iris lighter over it: the logarithm of by how much, per unit of the skin's tone past the first.
const CHEEK_DARKER := Vector2(0.25, 1.6)
## The families irises come in: the catalogue's places of the brown, hazel or green, and blue or grey eyes. Which one a photo's is of is
## told first (eye_family), then the nearest of its colours (eye_colour_for). By the nearest of all, the lids' shade made half the brown
## eyes of Africans deep blue.
const EYE_FAMILIES: Array = [[0, 1, 9, 10], [2, 3, 11], [4, 5, 6, 7, 8]]
## What tells the last two from brown (linear discriminants, equal odds per family): what is added first, then by logarithm of the iris'
## lightness over the skin's and over the white's, and of the red over green and blue over green of the iris, of the white and of the
## skin -- those two say what the photo's light is. Fitted on 267 of FFHQ's irises told by eye (face_survey/eye_family.py, 2026-12-28), as
## they are and shrunk to 8 .. 3 pixels of radius and saved as JPEG, each under six other lamps as well: 0.76 of those left out of the fit
## told right full size, 0.70 at 4 pixels (hazel and green ones 0.72 and 0.66), and 0.71 of all under a lamp of any colour where a law of
## the photos alone, the day before, had 0.62.
const EYE_FAMILY_LAW: Array = [[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		[6.201, 1.211, 1.005, -5.048, -1.803, 0.021, -0.765, 2.035, 0.047],
		[8.054, 1.514, 0.836, -7.001, 2.541, 3.089, -2.256, 0.143, 0.169]]
## How much redder (x) and bluer (y) than the cheeks' a white of the eye is, at the least and at the most (all but 3 in 100 on either
## side of the same photos): one further off holds a lid, a lens' edge or a reflection, and says nothing of the light.
const EYE_WHITE_LEAST := Vector2(-0.66, -0.10)
const EYE_WHITE_MOST := Vector2(0.09, 0.43)
## The cheeks' colour over that of the white of the eye (linear, the same photos' mean): theirs on a photo that shows none.
const EYE_SKIN_USUAL := Vector3(1.455, 1.083, 0.946)
## A black and white photo tells the lightness over the white alone: each family's mean, and one over their spread squared. (By the hues
## too, 6 brown eyes of 41 were told blue once their photo had lost its colours: grey is what a blue iris is.)
const EYE_LIGHTNESS := Vector3(-2.446, -1.843, -1.732)
const EYE_LIGHTNESS_SPREAD: float = 3.375
## How often each family's eyes come with each of the seven origins PhotoTraits tells (its order): a brown iris in the shade, beside a
## reddish white, reads blue as easily as not, and two of the seven brown-eyed East Asian faces of 49 photos were given blue eyes. White
## people's: the 260 labelled by eye, and those too dark to be (hazel or green: 0.35, where 0.2 had been taken for granted).
const EYE_FAMILY_ODDS: Array[Vector3] = [Vector3(0.36, 0.35, 0.29), Vector3(0.985, 0.01, 0.005), Vector3(0.85, 0.1, 0.05),
		Vector3(0.985, 0.01, 0.005), Vector3(0.985, 0.01, 0.005), Vector3(0.95, 0.035, 0.015), Vector3(0.85, 0.1, 0.05)]
## How much likelier at most its colour makes one family than another (a logarithm, beside those odds): what a lamp or a window leaves on an
## eye, or on the glass before it, is as blue as no iris is, and said more than its people's odds could ever outweigh. (Of FFHQ's Black and
## Indian people 31 in 100 were given blue eyes behind glasses, none with this. On 484 people without glasses it changes nothing.)
const EYE_FAMILY_SURE: float = 3.0
## How much likelier brown eyes are than they look behind glasses (the same), which put a blue veil over them: of 54 White people's told
## by eye, 40 are then told right in place of 36 (tools/character/face_survey/glasses_law.py, 2026-12-29).
const EYE_BEHIND_GLASSES: float = 1.0
## An iris this dark (linear luminance) is brown whatever its hue, a near-black's being the noise's: in shaded
## sockets, 18 of 31 African-origin faces came out blue-eyed, their irises at 0.002 to 0.009 where the darkest blue
## ones of 59 are at 0.010.
const DARK_IRIS: float = 0.01
## A small iris takes the hue of what is round it, a JPEG's colours being half as sharp as its light: at 4 pixels of radius a blue one is
## 0.6 as far from the skin's hue as it is full size, at 3 pixels 0.4 (the same irises). What is kept of it at a radius: 1 less x over
## it, over y; z at the least.
const IRIS_HUE_KEPT := Vector3(1.7, 0.92, 0.35)
## The hair's amount (PhotoHair's: its pixels over the half face height squared) under which the segmenter's "hair"
## is as much scalp and background as hair (a short cut, a receding head), and from which it is hair alone.
const THIN_AMOUNT := Vector2(1.0, 2.5)
## The quantiles of luminance the hair's colour is the mean of: thick hair's (sheen and deepest shade out, as the
## creator's colours were measured), and thin hair's -- its darker third, the scalp between the hairs and the
## background around them being lighter (short black hair read brown or blond: eumelanin 0.73 where the same
## people's long hair read 0.86; 0.89 with this band).
const HAIR_BAND := Vector2(0.1, 0.8)
const HAIR_BAND_THIN := Vector2(0.05, 0.35)
## An iris under this radius (px) is read on its eye enlarged to it, by IRIS_MAX_ZOOM at most: on a face 90 px high
## the ring between the pupil and the rim is a handful of pixels, each part pupil, lashes or white, and light blue
## eyes read brown. On the 173 FFHQ eyes labelled by eye, the photos shrunk: 135 told right from 112 on faces 65 px
## high, 140 from 132 at 88 px, 142 from 141 at 131 px (150 at their full size: what a small photo lost stays lost,
## light eyes above all).
const IRIS_MIN_RADIUS: float = 6.0
## The most an eye is enlarged by (IRIS_MIN_RADIUS).
const IRIS_MAX_ZOOM: int = 4
## Pixels kept around an eye enlarged (what the resampling reads past its edge).
const IRIS_ZOOM_MARGIN: int = 2
## Lipstick. The lips are measured against the cheek beside them, as an albedo: their colour over the cheek's on this
## skin (linear), less that skin, in Lab -- what the photo's light and exposure leave alone.
const LIP_SKIN := Vector3(0.55, 0.30, 0.22)
## That measure on our renders of each lip colour (CharacterAppearance.lip_colour: bare first, then LIP_TINTS), on a woman of 30
## of skin tone 0.2 in the creator's light, and what a skin of another tone (x) adds to it for every colour worn (y, z, w): the mean of
## four skins each, 2026-12-29. (Along a straight line from the fair skin to the dark one, until then: lips on a brown skin were told six
## points lighter than they show.)
const LIPS_DRAWN: Array[Vector3] = [
	Vector3(-16.8, 10.3, -3.8), Vector3(-20.7, 16.9, -3.2), Vector3(-15.7, 9.8, 0.0), Vector3(-14.2, 14.8, 3.0),
	Vector3(-19.7, 26.6, 8.3), Vector3(-16.4, 26.1, -2.4), Vector3(-21.0, 31.0, -3.1), Vector3(-22.1, 19.0, -5.7),
	Vector3(-30.5, 32.2, 11.1), Vector3(-34.0, 25.8, 6.3), Vector3(-36.1, 18.3, -6.5), Vector3(-35.7, 14.2, -16.1),
	Vector3(-29.8, 12.6, 2.2), Vector3(-26.7, 36.6, -0.9), Vector3(-25.6, 33.7, 19.6), Vector3(-40.4, 4.8, -7.5)]
const LIPS_ON_TONES: Array[Vector4] = [Vector4(0.2, 0.0, 0.0, 0.0), Vector4(0.35, 2.1, 0.4, -1.0), Vector4(0.5, 1.5, -1.2, -3.8),
		Vector4(0.65, -1.8, -3.0, -4.7), Vector4(0.75, -0.9, -3.6, -4.6), Vector4(0.85, 6.6, 0.0, -4.6)]
## The skins on which each lipstick is worn as often as RandomLook.LIPS_FAIR says, and as LIPS_DARK.
const LIPS_TONES := Vector2(0.2, 0.85)
## The same measure on photos' bare lips (y, z, w), by skin tone (x): 300 of FFHQ's women, those the network sees little lipstick
## on. What the lipsticks of photos, glossier than ours, add to that of a colour worn. And how far a photo's lips are read from what they
## are, its light and one mouth's own colour together: when it is asked whether they wear one, then which.
const LIPS_BARE: Array[Vector4] = [Vector4(0.2, -16.7, 8.9, -4.4), Vector4(0.5, -14.0, 9.0, -6.5), Vector4(0.7, -10.4, 5.0, -10.3),
		Vector4(0.85, -6.0, 1.5, -14.0)]
const LIPS_GLOSS := Vector3(3.0, -2.1, -2.1)
const LIPS_ERROR := Vector3(8.0, 7.0, 8.0)
const LIPS_NEAR := Vector3(6.0, 5.5, 6.5)
## The forehead's top and the chin, on the face's outline (the half face height, PhotoHair's unit).
const FACE_TOP: int = 10
const CHIN: int = 152


## The colours measured on a photo ([param image], FaceDetectNative.Detect's [param detection], with its mask):
## { "skin", "forehead", "lips", "sclera", "iris", "hair": linear RGB (Vector3; hair only with enough of it), "iris_radius": in pixels,
## "lids": PhotoMakeup.lids()' }, {} without a face.
static func measure(image: Image, detection: Dictionary) -> Dictionary:
	if not detection.get("found", false):
		return {}
	var img: Image = image.duplicate()
	img.convert(Image.FORMAT_RGB8)
	var points: PackedVector3Array = detection["points"]
	var mask: Image = detection.get("mask", null)
	var iod: float = _xy(points[468]).distance_to(_xy(points[473]))
	var out: Dictionary = {}
	var sclera: Array[Vector3] = []
	var iris: Array[Vector3] = []
	for eye: Array in EYES:
		_eye(img, points, eye, sclera, iris)
	out["sclera"] = _band_mean(sclera, 0.8, 0.98)  # the lit white: the lashes and the lid's shade out
	out["iris"] = _band_mean(iris, 0.1, 0.7)  # the catch-lights and the white's glare out, the lashes' shade too
	out["iris_radius"] = 0.5 * (_iris_radius(points, EYES[0]) + _iris_radius(points, EYES[1]))
	var skin: Array[Vector3] = []
	for c in CHEEKS:
		skin.append_array(_patch(img, mask, _xy(points[c]), PATCH * iod, CLASS_FACE_SKIN))
	out["skin"] = _band_mean(skin, 0.25, 0.75)
	out["forehead"] = _band_mean(_patch(img, mask, _xy(points[FOREHEAD]), PATCH * iod, CLASS_FACE_SKIN), 0.25, 0.75)
	out["lips"] = _band_mean(_lips(img, points), 0.25, 0.75)
	out["lids"] = PhotoMakeup.lids(img, points)
	if not out["lids"].is_empty():
		out["lids"]["white"] = out["sclera"]
	if mask != null:
		var hair: Array[Vector3] = _class_pixels(img, mask, CLASS_HAIR)
		if hair.size() > 50:
			var unit: float = 0.5 * _xy(points[FACE_TOP]).distance_to(_xy(points[CHIN]))
			var amount: float = mask.get_data().count(CLASS_HAIR) / maxf(unit * unit, 1.0)
			var thin: float = 1.0 - clampf((amount - THIN_AMOUNT.x) / (THIN_AMOUNT.y - THIN_AMOUNT.x), 0.0, 1.0)
			var band: Vector2 = HAIR_BAND.lerp(HAIR_BAND_THIN, thin)
			out["hair"] = _band_mean(hair, band.x, band.y)
	return out


## How light the hair of a photo is over its cheek ([param measures]: measure()'s), as a logarithm; NAN where either was not read.
static func hair_over_skin(measures: Dictionary) -> float:
	var hair: float = luminance(measures.get("hair", Vector3.ZERO))
	var skin: float = luminance(measures.get("skin", Vector3.ZERO))
	return log(maxf(hair, 1e-4) / skin) if hair > 0.0 and skin > 1e-3 else NAN


## How a photo's beard looks over the skin beside it: how light its darker part is (x) and how much bluer its lighter part (y: blue over
## red), as logarithms -- white hairs are both. Over the zones it is worn on ([param zones]: the moustache, the chin, the cheeks). NAN for
## none.
static func beard_over_skin(image: Image, points: PackedVector3Array, zones: Array[bool]) -> Vector2:
	if points.size() < 478 or not zones.has(true):
		return Vector2(NAN, NAN)
	var img: Image = image
	if img.is_compressed():
		img = img.duplicate()
		img.decompress()
	var iod: float = _xy(points[EYES[0][1]]).distance_to(_xy(points[EYES[1][1]]))
	var beside: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	for k: int in BEARD_BESIDE:
		var skin: Vector3 = _band_mean(_patch(img, null, _xy(points[k]), 0.06 * iod, CLASS_FACE_SKIN), 0.25, 0.75)
		for c in 3:
			beside[c].append(skin[c])
	var over := Vector3.ONE
	for c in 3:
		beside[c].sort()
		over[c] = maxf(0.5 * (beside[c][2] + beside[c][3]), 1e-4)
	var out := Vector2.ZERO
	var read: int = 0
	for zone in 3:
		if not zones[zone]:
			continue
		var hairs: Array[Vector3] = []
		for at: Vector2 in _beard_points(points, zone):
			var around: Array[Vector3] = _patch(img, null, at, maxf(BEARD_POINT * iod, 1.0), CLASS_FACE_SKIN)  # (a smaller disc has no pixel)
			if not around.is_empty():
				hairs.append(_mean(around) / over)
		if hairs.is_empty():
			continue
		var lighter: Vector3 = _band_mean(hairs, BEARD_LIGHTER.x, BEARD_LIGHTER.y)
		out += Vector2(log(maxf(luminance(_band_mean(hairs, BEARD_DARKER.x, BEARD_DARKER.y)), 1e-3)),
				log(maxf(lighter.z, 1e-3) / maxf(lighter.x, 1e-3)))
		read += 1
	return out / read if read > 0 else Vector2(NAN, NAN)


## The points of a photo a beard's [param zone] is read at: 0 the moustache, 1 the chin, 2 the cheeks.
static func _beard_points(points: PackedVector3Array, zone: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	var lip: Vector2 = _xy(points[LIP_BOTTOM])
	var across: Vector2 = _xy(points[MOUTH_CORNERS[1]]) - _xy(points[MOUTH_CORNERS[0]])
	match zone:
		0:
			var foot: Vector2 = _xy(points[NOSE_FOOT])
			var top: Vector2 = _xy(points[LIP_TOP])
			for i in 21:
				var side: float = BEARD_LIP * (i / 10.0 - 1.0)
				for up: float in [0.23, 0.35, 0.47]:
					out.append(foot.lerp(top, 1.0 - up) + across * side + (lip - top) * 0.5 * absf(side))
		1:
			var down: Vector2 = _xy(points[CHIN]) - lip
			for i in 12:
				for j in 15:
					out.append(lip + down * lerpf(BEARD_CHIN.x, BEARD_CHIN.y, i / 11.0) + across * BEARD_CHIN.z * (j / 7.0 - 1.0))
		2:
			for edge: Array in BEARD_SIDES:
				for i in 6:
					var at: Vector2 = _xy(points[edge[0]]).lerp(_xy(points[edge[1]]), i / 5.0)
					for inwards: float in BEARD_SIDES_IN:
						out.append(at.lerp(lip, inwards))
	return out


static func _mean(colours: Array[Vector3]) -> Vector3:
	var sum := Vector3.ZERO
	for c: Vector3 in colours:
		sum += c
	return sum / maxi(colours.size(), 1)


## The settings the measures of a photo give a skin of [param skin_tone]: { "skin_rose", "skin_warmth", "redness", "eye_colour" }, those it
## can tell. [param who]: whom it shows (PhotoTraits.read's: the seven origins' odds, the years, how likely a man; nobody by default).
static func estimate(measures: Dictionary, skin_tone: float, who: Dictionary = {}) -> Dictionary:
	var out: Dictionary = {}
	var groups: PackedFloat32Array = who.get("groups", PackedFloat32Array())
	var skin: Vector3 = measures.get("skin", Vector3.ZERO)
	var colourless: bool = is_colourless(measures)
	if skin != Vector3.ZERO and not colourless:
		var own: Vector2 = own_hue(measures, who) / CharacterAppearance.SKIN_OWN
		out["skin_rose"] = clampf(0.5 + 0.5 * own.x, 0.0, 1.0)
		out["skin_warmth"] = clampf(0.5 + 0.5 * own.y, 0.0, 1.0)
		var forehead: Vector3 = measures.get("forehead", Vector3.ZERO)
		if forehead != Vector3.ZERO:
			var a: float = lab_of(skin).y - lab_of(forehead).y
			out["redness"] = clampf(REDNESS_DEFAULT + (a - REDNESS_AT) * REDNESS_PER_UNIT, 0.1, 0.5)
	var iris: Vector3 = measures.get("iris", Vector3.ZERO)
	var sclera: Vector3 = measures.get("sclera", Vector3.ZERO)
	if iris != Vector3.ZERO and sclera != Vector3.ZERO:
		var cheek: Vector3 = skin if skin != Vector3.ZERO else sclera * EYE_SKIN_USUAL
		var odds: Vector3 = eye_odds(groups)
		if PhotoLines.wears_glasses(who):
			odds.x *= exp(EYE_BEHIND_GLASSES)
		var family: int = 0 if skin_tone >= DARK_SKIN_TONE else eye_family(iris, sclera, cheek, odds, colourless)
		var seen: Vector3 = _iris_over(iris, cheek, measures.get("iris_radius", INF), colourless)
		seen.x -= CHEEK_DARKER.y * maxf(skin_tone - CHEEK_DARKER.x, 0.0)
		out["eye_colour"] = eye_colour_for(seen, EYE_FAMILIES[family])
	return out


## How much redder (x) and more golden (y: logarithms, CharacterAppearance.own_hue's) than most people's of their kind the skin a photo
## shows is ([param measures]: measure()'s, with a skin; [param who]: PhotoTraits.read's), once the light of the photo is taken off
## (SKIN_LAW).
static func own_hue(measures: Dictionary, who: Dictionary = {}) -> Vector2:
	var skin: Vector3 = measures["skin"]
	var seen: Vector2 = _hue(skin)  # (its red over its green, its blue over its green)
	if measures.get("forehead", Vector3.ZERO) != Vector3.ZERO:
		seen = (seen + _hue(measures["forehead"])) / 2.0
	var light: float = log(maxf(skin.y, 1e-4))
	var white: Vector3 = EYE_WHITE_USUAL
	var sclera: Vector3 = measures.get("sclera", Vector3.ZERO)
	if sclera != Vector3.ZERO:
		white = Vector3(_hue(sclera).x, -_hue(sclera).y, log(maxf(sclera.y, 1e-4)) - light)
	var age: float = (clampf(float(who.get("years", 40.0)), HumanMacros.MIN_YEARS, HumanMacros.MAX_YEARS) - 40.0) / 20.0
	var man: float = 1.0 if float(who.get("male", 0.0)) > 0.5 else 0.0
	var told: Array[float] = [1.0, light, light * light, white.x, white.y, white.z, age, age * age, man]
	var groups: PackedFloat32Array = who.get("groups", PackedFloat32Array())
	var total: float = 0.0
	for odds: float in groups:
		total += odds
	for g in range(1, groups.size()):
		told.append(groups[g] / maxf(total, 1e-3))
	var over := Vector2(seen.x, -seen.y)
	for i in mini(told.size(), SKIN_LAW.size()):
		over -= SKIN_LAW[i] * told[i]
	var dim: float = clampf(inverse_lerp(SKIN_IN_THE_DARK.x, SKIN_IN_THE_DARK.y, light), 0.0, 1.0)
	var lamp: Vector2 = Vector2(white.x - EYE_WHITE_USUAL.x, white.y - EYE_WHITE_USUAL.y) / SKIN_UNDER_A_LAMP
	var sure: float = lerpf(1.0, SKIN_IN_THE_DARK.z, dim) / (1.0 + lamp.length_squared())
	return (over * SKIN_KEPT * sure).clamp(-SKIN_FURTHEST, SKIN_FURTHEST)


## Whether a photo is a black and white one ([param measures]: measure()'s): by its cheeks, or what shows of the rest.
static func is_colourless(measures: Dictionary) -> bool:
	for part: String in ["skin", "forehead", "lips", "sclera", "iris"]:  # a blue iris is nearly grey: it tells last
		var colour: Vector3 = measures.get(part, Vector3.ZERO)
		if colour != Vector3.ZERO:
			var lab: Vector3 = lab_of(colour)
			return Vector2(lab.y, lab.z).length() < COLOURLESS
	return false


## How likely brown, hazel or green, and blue or grey eyes are (EYE_FAMILIES) on a face of the origins [param groups] (the seven odds
## of PhotoTraits); alike for none.
static func eye_odds(groups: PackedFloat32Array) -> Vector3:
	var out := Vector3.ZERO
	for g in mini(groups.size(), EYE_FAMILY_ODDS.size()):
		out += EYE_FAMILY_ODDS[g] * groups[g]
	return out / (out.x + out.y + out.z) if out != Vector3.ZERO else Vector3.ONE / 3.0


## The lips against the cheek beside them ([param lips] and [param skin], linear): their colour over the cheek's
## on LIP_SKIN, less that skin, in Lab.
static func lips_over_skin(lips: Vector3, skin: Vector3) -> Vector3:
	var painted := Vector3(lips.x / maxf(skin.x, 1e-4), lips.y / maxf(skin.y, 1e-4), lips.z / maxf(skin.z, 1e-4)) * LIP_SKIN
	return lab_of(painted) - lab_of(LIP_SKIN)


## The lip colour (CharacterAppearance.lip_colour) a photo's [param measures] (measure()'s) show on a woman of skin tone
## [param tone] whose odds of wearing one are [param worn] (PhotoTraits.read()'s "lips"): lip_colour_of() her lips against her
## cheek, bare (0) where either was not read.
static func lip_colour_for(measures: Dictionary, worn: float, tone: float) -> int:
	var lips: Vector3 = measures.get("lips", Vector3.ZERO)
	var skin: Vector3 = measures.get("skin", Vector3.ZERO)
	if lips == Vector3.ZERO or skin == Vector3.ZERO:
		return 0
	return lip_colour_of(lips_over_skin(lips, skin), worn, tone)


## What our lips of the colour [param colour] (1..) measure over a skin of tone [param tone], as the tables have it.
static func lips_drawn(colour: int, tone: float) -> Vector3:
	return LIPS_DRAWN[colour] + _at_tone(LIPS_ON_TONES, tone)


## What [param table] (x: a skin's tone, in its order) has at [param tone].
static func _at_tone(table: Array[Vector4], tone: float) -> Vector3:
	var at: Vector4 = table[0]
	for i in range(1, table.size()):
		at = at.lerp(table[i], clampf(inverse_lerp(table[i - 1].x, table[i].x, tone), 0.0, 1.0))
	return Vector3(at.y, at.z, at.w)


## The lip colour of lips that measure [param over_skin] on a photo (lips_over_skin()): first whether they are bare or wear one of ours,
## whichever, then which: by what each measures (LIPS_BARE, LIPS_DRAWN), by the odds [param worn] that one is worn, and by how often each
## is (RandomLook.LIPS_FAIR; only its root tells which: by those shares themselves, dark reds and corals came out rosewood, the usual one.
## LIPS_GLOSS and LIPS_NEAR are those that gave 120 made-up mouths the colour an eye does, 2026-12-27). The one worn is the nearest, on the
## whole, to all they may be, each for its share: of a rosewood, a mauve, a plum and a wine as likely, the likeliest by a hair was the wine.
## (By the measure alone, until 2026-12-26: under a lamp's light bare lips passed for plum, and a dark skin wore nothing. Then each colour
## alone against bare lips, until the day after: with the odds of a lipstick shared out among fifteen, one woman in four of those who wore
## one had none.)
static func lip_colour_of(over_skin: Vector3, worn: float, tone: float) -> int:
	var dark: float = clampf(inverse_lerp(LIPS_TONES.x, LIPS_TONES.y, tone), 0.0, 1.0)
	var likely := PackedFloat32Array()
	var any: float = 0.0
	var all: float = 0.0
	for k in RandomLook.LIPS_FAIR.size():
		var often: float = lerpf(RandomLook.LIPS_FAIR[k], RandomLook.LIPS_DARK[k], dark)
		var off: Vector3 = over_skin - lips_drawn(k + 1, tone) - LIPS_GLOSS
		all += often
		any += often * exp(-0.5 * (off / LIPS_ERROR).length_squared())
		likely.append(sqrt(often) * exp(-0.5 * (off / LIPS_NEAR).length_squared()))
	var best := 0
	var least: float = INF
	for k in likely.size():
		var far: float = 0.0
		for j in likely.size():
			far += likely[j] * LIPS_DRAWN[k + 1].distance_to(LIPS_DRAWN[j + 1])
		if far < least:
			least = far
			best = k + 1
	var odds: float = clampf(worn, 0.01, 0.99)
	var unworn: float = exp(-0.5 * ((over_skin - _at_tone(LIPS_BARE, tone)) / LIPS_ERROR).length_squared())
	return best if odds * any / all > (1.0 - odds) * unworn else 0


## The family (EYE_FAMILIES) an iris is most likely of ([param iris], the [param sclera] beside it and the cheeks' [param skin], linear),
## each coming as often as [param odds]: EYE_FAMILY_LAW, as far as it is believed (EYE_FAMILY_SURE). Brown for an iris too dark to have a
## hue (DARK_IRIS); by its lightness alone on a [param colourless] photo.
static func eye_family(iris: Vector3, sclera: Vector3, skin: Vector3, odds: Vector3 = Vector3.ONE / 3.0, colourless: bool = false) -> int:
	var light: float = luminance(iris)
	if light < DARK_IRIS:
		return 0
	var over_white: float = log(light / maxf(luminance(sclera), 1e-4))
	var told: Array[float] = [1.0, log(light / maxf(luminance(skin), 1e-4)), over_white]
	var beside: Vector2 = _hue(skin)
	for hue: Vector2 in [_hue(iris), beside + (_hue(sclera) - beside).clamp(EYE_WHITE_LEAST, EYE_WHITE_MOST), beside]:
		told.append_array([hue.x, hue.y])
	var says := Vector3.ZERO
	for k in 3:
		if colourless:
			says[k] = -0.5 * EYE_LIGHTNESS_SPREAD * pow(over_white - EYE_LIGHTNESS[k], 2.0)
			continue
		for i in told.size():
			says[k] += told[i] * EYE_FAMILY_LAW[k][i]
	var likely := Vector3.ZERO
	for k in 3:
		likely[k] = log(maxf(odds[k], 1e-4)) + maxf(says[k], says[says.max_axis_index()] - EYE_FAMILY_SURE)
	return likely.max_axis_index()


## The eye colour (catalogue index), of [param among], nearest to an iris that is [param seen] over the cheeks as EYES_DRAWN has it (a
## NAN: that is not known).
static func eye_colour_for(seen: Vector3, among: Array) -> int:
	var best: int = among[0]
	var least: float = INF
	for k: int in among:
		var off: float = 0.0
		for i in 3:
			if not is_nan(seen[i]):
				off += pow((seen[i] - EYES_DRAWN[k][i]) / EYES_ERROR[i], 2.0)
		if off < least:
			least = off
			best = k
	return best


## An iris over the cheeks (linear colours) as EYES_DRAWN has ours; the hue of one of a small [param radius] (px) is as far from theirs as
## it is full size (IRIS_HUE_KEPT). A [param colourless] photo tells none: NAN.
static func _iris_over(iris: Vector3, skin: Vector3, radius: float, colourless: bool) -> Vector3:
	var light: float = log(maxf(luminance(iris), 1e-4) / maxf(luminance(skin), 1e-4))
	if colourless:
		return Vector3(light, NAN, NAN)
	var kept: float = clampf((1.0 - IRIS_HUE_KEPT.x / maxf(radius, 0.1)) / IRIS_HUE_KEPT.y, IRIS_HUE_KEPT.z, 1.0)
	var hue: Vector2 = (_hue(iris) - _hue(skin)) / kept
	return Vector3(light, hue.x, hue.y)


## How red (x) and how blue (y) a linear colour is over its green, as logarithms.
static func _hue(c: Vector3) -> Vector2:
	var green: float = maxf(c.y, 1e-4)
	return Vector2(log(maxf(c.x, 1e-4) / green), log(maxf(c.z, 1e-4) / green))


## CIE Lab (D65) of a linear RGB colour.
static func lab_of(c: Vector3) -> Vector3:
	var x: float = (0.4124 * c.x + 0.3576 * c.y + 0.1805 * c.z) / 0.9505
	var y: float = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
	var z: float = (0.0193 * c.x + 0.1192 * c.y + 0.9505 * c.z) / 1.089
	var fx: float = _lab_f(x)
	var fy: float = _lab_f(y)
	return Vector3(116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - _lab_f(z)))


# --- measures ---------------------------------------------------------------------------------------------------

static func _xy(p: Vector3) -> Vector2:
	return Vector2(p.x, p.y)


static func _linear_rgb(img: Image, x: int, y: int) -> Vector3:
	var c: Color = img.get_pixel(x, y).srgb_to_linear()
	return Vector3(c.r, c.g, c.b)


## The radius of an iris (px), [param eye] one of EYES.
static func _iris_radius(points: PackedVector3Array, eye: Array) -> float:
	var radius := 0.0
	for i: int in eye[2]:
		radius += _xy(points[i]).distance_to(_xy(points[eye[1]])) / 4.0
	return radius


## One eye: the sclera's pixels (inside the opening, outside 1.15 iris radii) and the iris' (0.45..0.85 of its radius).
static func _eye(img: Image, points: PackedVector3Array, eye: Array, sclera: Array[Vector3], iris: Array[Vector3]) -> void:
	var polygon := PackedVector2Array()
	for i: int in eye[0]:
		polygon.append(_xy(points[i]))
	var centre: Vector2 = _xy(points[eye[1]])
	var radius: float = _iris_radius(points, eye)
	var box := Rect2(polygon[0], Vector2.ZERO)
	for p in polygon:
		box = box.expand(p)
	var area := Rect2i(box).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var source: Image = img
	var zoom: int = clampi(ceili(IRIS_MIN_RADIUS / maxf(radius, 0.1)), 1, IRIS_MAX_ZOOM)
	if zoom > 1 and area.has_area():
		# A small eye, enlarged: the same rings then hold enough pixels to leave the pupil and the lashes out.
		var kept: Rect2i = area.grow(IRIS_ZOOM_MARGIN).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		source = img.get_region(kept)
		source.resize(kept.size.x * zoom, kept.size.y * zoom, Image.INTERPOLATE_LANCZOS)
		for i in polygon.size():
			polygon[i] = (polygon[i] - Vector2(kept.position)) * zoom
		centre = (centre - Vector2(kept.position)) * zoom
		radius *= zoom
		box = Rect2(polygon[0], Vector2.ZERO)
		for p in polygon:
			box = box.expand(p)
		area = Rect2i(box).intersection(Rect2i(Vector2i.ZERO, source.get_size()))
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var p := Vector2(x + 0.5, y + 0.5)
			if not Geometry2D.is_point_in_polygon(p, polygon):
				continue
			var r: float = p.distance_to(centre) / maxf(radius, 1.0)
			if r > 1.15:
				sclera.append(_linear_rgb(source, x, y))
			elif r > 0.45 and r < 0.85:
				iris.append(_linear_rgb(source, x, y))


## The lips' pixels, every other one each way: inside their outer outline, outside the inner one (an open mouth's
## teeth and shade).
static func _lips(img: Image, points: PackedVector3Array) -> Array[Vector3]:
	var outer := PackedVector2Array()
	for i in LIPS_OUTER:
		outer.append(_xy(points[i]))
	var inner := PackedVector2Array()
	for i in LIPS_INNER:
		inner.append(_xy(points[i]))
	var box := Rect2(outer[0], Vector2.ZERO)
	for p in outer:
		box = box.expand(p)
	var area := Rect2i(box).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var out: Array[Vector3] = []
	for y in range(area.position.y, area.end.y, 2):
		for x in range(area.position.x, area.end.x, 2):
			var p := Vector2(x + 0.5, y + 0.5)
			if Geometry2D.is_point_in_polygon(p, outer) and not Geometry2D.is_point_in_polygon(p, inner):
				out.append(_linear_rgb(img, x, y))
	return out


## A disc's pixels of class [param cls] (all when there is no mask), evenly spread: every one, or fewer on a large photo
## (PATCH_STEPS of them across at most).
static func _patch(img: Image, mask: Image, centre: Vector2, radius: float, cls: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var area := Rect2i(Vector2i(centre - Vector2(radius, radius)), Vector2i(Vector2(radius, radius) * 2.0)).intersection(
			Rect2i(Vector2i.ZERO, img.get_size()))
	var step: int = maxi(1, ceili(2.0 * radius / PATCH_STEPS))
	for y in range(area.position.y, area.end.y, step):
		for x in range(area.position.x, area.end.x, step):
			if Vector2(x, y).distance_to(centre) > radius:
				continue
			if mask != null and mask.get_pixel(x, y).r8 != cls:
				continue
			out.append(_linear_rgb(img, x, y))
	return out


## Pixels of class [param cls], evenly spread (the mask is the photo's size): every other one each way, or fewer for
## CLASS_PIXELS of them at most (a head of long hair on a large photo: a million, and a second to sort them).
static func _class_pixels(img: Image, mask: Image, cls: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var data: PackedByteArray = mask.get_data()
	var w: int = mask.get_width()
	var step: int = maxi(2, ceili(sqrt(float(data.count(cls)) / CLASS_PIXELS)))
	for y in range(0, mask.get_height(), step):
		for x in range(0, w, step):
			if data[y * w + x] == cls:
				out.append(_linear_rgb(img, x, y))
	return out


## The mean of the colours between two quantiles of their luminance.
static func _band_mean(colours: Array[Vector3], low: float, high: float) -> Vector3:
	if colours.is_empty():
		return Vector3.ZERO
	var sorted: Array[Vector3] = colours.duplicate()
	sorted.sort_custom(func(a: Vector3, b: Vector3) -> bool: return luminance(a) < luminance(b))
	var from: int = int(low * sorted.size())
	var to: int = clampi(int(high * sorted.size()), from + 1, sorted.size())
	var sum := Vector3.ZERO
	for i in range(from, to):
		sum += sorted[i]
	return sum / float(to - from)


## The luminance of a linear RGB colour.
static func luminance(c: Vector3) -> float:
	return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z


static func _lab_f(t: float) -> float:
	return pow(t, 1.0 / 3.0) if t > 0.008856 else 7.787 * t + 16.0 / 116.0
