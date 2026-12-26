class_name PhotoAppearance
extends RefCounted

## A character's colours from a photo (the photo-to-character): the skin's warmth and redness, the eyes', a lipstick's, and how light the
## hair shows over the skin. How dark the skin is and the hair's pigments, which a photo's light hides, the photo's network tells
## (PhotoLook). What is read here is read against what is beside it on the photo:
##   - the skin's warmth by its hue, about the photos' usual hue (a photo's white balance moves it as much as warmth does, so only a
##     little);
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
## A photo's skin hue (Lab, degrees) at warmth 0.5, and warmth per degree: photos of four people gave 50-55.
const WARMTH_HUE: float = 50.0
const WARMTH_PER_DEGREE: float = 0.04
## A photo whose cheeks have less colour than this (their Lab chroma) is a black and white one (the least of 49 in colours: 8.7).
const COLOURLESS: float = 3.0
## Redness: the creator's default at this a* difference (cheeks over forehead), and per unit of it (gently: a
## redness of 0.5 already made a photo's pink cheeks too red).
const REDNESS_AT: float = 3.0
const REDNESS_DEFAULT: float = 0.3
const REDNESS_PER_UNIT: float = 0.025
## Eyes: what an iris of each catalogue colour (CharacterAppearance.EYE_TINTS) measures on our own faces drawn in the creator, over the
## white beside it (linear), and its luminance over the cheek's: measure()'s means on four fair faces (2026-12-26). A photo's are matched
## to those, the hue over the white (the lids shade both alike) and the lightness over the cheek, which is what one sees: over a white in
## the lids' shade every dark brown iris was a light brown one, and drawn 1.5 times as light as its photo's, 2.4 times on brown skins.
const EYES_DRAWN: Array[Vector3] = [Vector3(0.077, 0.049, 0.039), Vector3(0.131, 0.081, 0.060), Vector3(0.134, 0.121, 0.082),
		Vector3(0.126, 0.140, 0.118), Vector3(0.124, 0.154, 0.163), Vector3(0.170, 0.197, 0.204), Vector3(0.083, 0.109, 0.125),
		Vector3(0.147, 0.156, 0.149), Vector3(0.209, 0.229, 0.225), Vector3(0.045, 0.028, 0.021), Vector3(0.155, 0.094, 0.061)]
const EYES_OVER_CHEEK: Array[float] = [0.052, 0.084, 0.108, 0.120, 0.128, 0.166, 0.095, 0.134, 0.201, 0.030, 0.096]
## A darker cheek makes the same iris lighter over it: the logarithm of by how much, per unit of the skin's tone past the first.
const CHEEK_DARKER := Vector2(0.25, 1.6)
## An iris' family is told first, the catalogue colour then within it (eye_colour_for): the catalogue's places of the brown,
## hazel/green and blue/grey eyes. Matched against the tints alone, by hue, brown eyes came out green or blue more often
## than not (27 of 66 photos right) and a webcam's pink whites made them bluer still.
const EYE_FAMILIES: Array = [[0, 1, 9, 10], [2, 3], [4, 5, 6, 7, 8]]
## The families' means of [log of the iris' lightness over the white's, log of its red over blue over the white's, log of
## the iris' own green over blue], and the inverse of their pooled spread: a linear discriminant, equal odds per family,
## fitted on 66 FFHQ faces whose eyes were labelled by eye (2026-11-16), each also shrunk to a webcam's (an iris ~10 px,
## blurred, JPEG) under a neutral, a warm and a cool cast -- 69 % right whatever the cast (brown 71 %, hazel 66 %, blue
## 66 %), where the tints alone were 29-41 %. The few iris pixels a webcam gives behind glasses' glare stay unreadable.
const EYE_FAMILY_MEANS: Array[Vector3] = [Vector3(-2.54468, 0.53074, 0.32804), Vector3(-1.75885, 0.2729, 0.38895),
		Vector3(-1.82505, -0.04414, 0.08945)]
const EYE_FAMILY_SPREAD := Basis(Vector3(3.99344, 2.44947, -2.22383), Vector3(2.44947, 12.95833, -8.91843),
		Vector3(-2.22383, -8.91843, 12.23052))
## The inverse of the first one's spread alone, all that a black and white photo tells of an iris (by the three, 6 brown eyes of 41 were
## told blue once their photo had lost its colours: grey is what a blue iris is).
const EYE_LIGHTNESS_SPREAD: float = 3.483
## How often each family's eyes come with each of the seven origins PhotoTraits tells (its order): a brown iris in the shade, beside a
## reddish white, reads blue as easily as not, and two of the seven brown-eyed East Asian faces of 49 photos were given blue eyes.
const EYE_FAMILY_ODDS: Array[Vector3] = [Vector3(0.38, 0.2, 0.42), Vector3(0.985, 0.01, 0.005), Vector3(0.85, 0.1, 0.05),
		Vector3(0.985, 0.01, 0.005), Vector3(0.985, 0.01, 0.005), Vector3(0.95, 0.035, 0.015), Vector3(0.85, 0.1, 0.05)]
## An iris this dark (linear luminance) is brown whatever its hue, a near-black's being the noise's: in shaded
## sockets, 18 of 31 African-origin faces came out blue-eyed, their irises at 0.002 to 0.009 where the darkest blue
## ones of 59 are at 0.010.
const DARK_IRIS: float = 0.01
## The most the white of an eye may be redder than blue (the log of its red over its blue) for its cast to be taken
## off the iris: past it it is no white (a yellowed or veined one, the lid's shade on it), and taking all of it off
## turned brown eyes blue. With DARK_IRIS: 150 of 173 FFHQ eyes labelled by eye (2026-12-13) told right, from 131
## (brown 84 of 93 from 69, hazel 15 of 21 from 11, blue 51 of 59 as before).
const WHITE_CAST: float = 0.8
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
## of skin tone LIPS_TONES.x in the creator's light, and what a skin of LIPS_TONES.y adds to it for every colour worn (2026-12-26).
const LIPS_DRAWN: Array[Vector3] = [
	Vector3(-19.9, 11.3, -3.3), Vector3(-20.0, 15.0, -4.0), Vector3(-14.5, 8.7, -0.6), Vector3(-13.1, 13.4, 2.2),
	Vector3(-18.9, 24.5, 6.5), Vector3(-15.8, 24.2, -3.0), Vector3(-20.1, 28.7, -4.0), Vector3(-21.3, 17.0, -6.3),
	Vector3(-29.5, 29.1, 7.3), Vector3(-32.6, 22.5, 2.7), Vector3(-34.3, 15.1, -8.2), Vector3(-33.9, 11.4, -16.3),
	Vector3(-28.5, 10.4, 0.1), Vector3(-25.8, 34.0, -2.6), Vector3(-24.7, 31.0, 15.7), Vector3(-37.3, 2.1, -9.5)]
const LIPS_ON_DARK := Vector3(8.5, 2.0, -3.0)
const LIPS_TONES := Vector2(0.2, 0.85)
## The same measure on photos' bare lips (y, z, w), by skin tone (x): 300 of FFHQ's women, those the network sees little lipstick
## on. And how far a photo's lips are read from what they are, its light and one mouth's own colour together.
const LIPS_BARE: Array[Vector4] = [Vector4(0.2, -16.7, 8.9, -4.4), Vector4(0.5, -14.0, 9.0, -6.5), Vector4(0.7, -10.4, 5.0, -10.3),
		Vector4(0.85, -6.0, 1.5, -14.0)]
const LIPS_ERROR := Vector3(8.0, 7.0, 8.0)
## The forehead's top and the chin, on the face's outline (the half face height, PhotoHair's unit).
const FACE_TOP: int = 10
const CHIN: int = 152


## The colours measured on a photo ([param image], FaceDetectNative.Detect's [param detection], with its mask):
## { "skin", "forehead", "lips", "sclera", "iris", "hair": linear RGB (Vector3; hair only with enough of it), "lids": PhotoMakeup.lids()' },
## {} without a face.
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
	var skin: Array[Vector3] = []
	for c in CHEEKS:
		skin.append_array(_patch(img, mask, _xy(points[c]), PATCH * iod, CLASS_FACE_SKIN))
	out["skin"] = _band_mean(skin, 0.25, 0.75)
	out["forehead"] = _band_mean(_patch(img, mask, _xy(points[FOREHEAD]), PATCH * iod, CLASS_FACE_SKIN), 0.25, 0.75)
	out["lips"] = _band_mean(_lips(img, points), 0.25, 0.75)
	out["lids"] = PhotoMakeup.lids(img, points)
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


## The settings the measures of a photo give a skin of [param skin_tone]: { "skin_warmth", "redness", "eye_colour" }, those it can tell.
## [param groups]: the seven origins' odds (PhotoTraits', none by default).
static func estimate(measures: Dictionary, skin_tone: float, groups := PackedFloat32Array()) -> Dictionary:
	var out: Dictionary = {}
	var skin: Vector3 = measures.get("skin", Vector3.ZERO)
	var colourless: bool = is_colourless(measures)
	if skin != Vector3.ZERO and not colourless:
		var lab: Vector3 = lab_of(skin)
		var hue: float = rad_to_deg(atan2(lab.z, lab.y))
		out["skin_warmth"] = clampf(0.5 + (hue - WARMTH_HUE) * WARMTH_PER_DEGREE, 0.3, 0.7)
		var forehead: Vector3 = measures.get("forehead", Vector3.ZERO)
		if forehead != Vector3.ZERO:
			var a: float = lab.y - lab_of(forehead).y
			out["redness"] = clampf(REDNESS_DEFAULT + (a - REDNESS_AT) * REDNESS_PER_UNIT, 0.1, 0.5)
	var iris: Vector3 = measures.get("iris", Vector3.ZERO)
	var sclera: Vector3 = measures.get("sclera", Vector3.ZERO)
	if iris != Vector3.ZERO and sclera != Vector3.ZERO:
		var family: int = 0 if skin_tone >= DARK_SKIN_TONE else eye_family(iris, sclera, eye_odds(groups), colourless)
		var darker: float = exp(CHEEK_DARKER.y * maxf(skin_tone - CHEEK_DARKER.x, 0.0))
		var ratio := Vector3(iris.x / maxf(sclera.x, 1e-4), iris.y / maxf(sclera.y, 1e-4), iris.z / maxf(sclera.z, 1e-4))
		out["eye_colour"] = eye_colour_for(Vector3.ZERO if colourless else ratio,
				luminance(iris) / maxf(luminance(skin) * darker, 1e-4) if skin != Vector3.ZERO else 0.0, EYE_FAMILIES[family])
	return out


## Whether a photo is a black and white one ([param measures]: measure()'s): by its cheeks, or what shows of the rest.
static func is_colourless(measures: Dictionary) -> bool:
	for part: String in ["skin", "forehead", "iris"]:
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


## The likeliest lip colour of lips that measure [param over_skin] on a photo (lips_over_skin()): bare (0) or one of ours, by what
## each measures (LIPS_BARE, LIPS_DRAWN), by the odds [param worn] that one is worn, and by how often each is (RandomLook.LIPS_FAIR).
## (By the measure alone, until 2026-12-26: under a lamp's light bare lips passed for plum, and a dark skin wore nothing.)
static func lip_colour_of(over_skin: Vector3, worn: float, tone: float) -> int:
	var dark: float = clampf(inverse_lerp(LIPS_TONES.x, LIPS_TONES.y, tone), 0.0, 1.0)
	var bare: Vector4 = LIPS_BARE[0]
	for i in range(1, LIPS_BARE.size()):
		bare = bare.lerp(LIPS_BARE[i], clampf(inverse_lerp(LIPS_BARE[i - 1].x, LIPS_BARE[i].x, tone), 0.0, 1.0))
	var often := PackedFloat32Array()
	var all: float = 0.0
	for k in RandomLook.LIPS_FAIR.size():
		often.append(lerpf(RandomLook.LIPS_FAIR[k], RandomLook.LIPS_DARK[k], dark))
		all += often[k]
	var odds: float = clampf(worn, 0.01, 0.99)
	var best := 0
	var best_score: float = log(1.0 - odds) - 0.5 * ((over_skin - Vector3(bare.y, bare.z, bare.w)) / LIPS_ERROR).length_squared()
	for k in range(1, LIPS_DRAWN.size()):
		var off: Vector3 = over_skin - LIPS_DRAWN[k] - LIPS_ON_DARK * dark
		var score: float = log(odds * often[k - 1] / all) - 0.5 * (off / LIPS_ERROR).length_squared()
		if score > best_score:
			best_score = score
			best = k
	return best


## The family of an iris ([param iris] and the [param sclera] beside it, linear): brown, hazel/green or blue/grey
## (EYE_FAMILIES' index), the likeliest by the linear discriminant of EYE_FAMILY_MEANS where each is as likely as [param odds]; brown for
## an iris too dark to have a hue (DARK_IRIS). By its lightness alone on a [param colourless] photo.
static func eye_family(iris: Vector3, sclera: Vector3, odds: Vector3 = Vector3.ONE / 3.0, colourless: bool = false) -> int:
	if luminance(iris) < DARK_IRIS:
		return 0
	var ratio := Vector3(iris.x / maxf(sclera.x, 1e-4), iris.y / maxf(sclera.y, 1e-4), iris.z / maxf(sclera.z, 1e-4))
	var cast: float = minf(log(maxf(sclera.x, 1e-4) / maxf(sclera.z, 1e-4)), WHITE_CAST)
	var v := Vector3(log(maxf((ratio.x + ratio.y + ratio.z) / 3.0, 1e-4)), log(maxf(iris.x, 1e-4) / maxf(iris.z, 1e-4)) - cast,
			log(maxf(iris.y, 1e-4) / maxf(iris.z, 1e-4)))
	var best := 0
	var best_d: float = INF
	for k in EYE_FAMILY_MEANS.size():
		var d: Vector3 = v - EYE_FAMILY_MEANS[k]
		var m: float = (EYE_LIGHTNESS_SPREAD * d.x * d.x if colourless else d.dot(EYE_FAMILY_SPREAD * d)) - 2.0 * log(maxf(odds[k], 1e-4))
		if m < best_d:
			best_d = m
			best = k
	return best


## The eye colour (catalogue index), of [param among], whose iris drawn (EYES_DRAWN, EYES_OVER_CHEEK) is the nearest one of colour
## [param ratio] over the white beside it and of luminance [param over_cheek] over a fair cheek's: by its hue and its lightness, both as
## logarithms; by one of them where the other is 0 (a photo without colours, a cheek that does not show).
static func eye_colour_for(ratio: Vector3, over_cheek: float, among: Array) -> int:
	var want: Array = _split(_log3v(ratio))
	var best: int = among[0]
	var best_d: float = INF
	for k: int in among:
		var have: Array = _split(_log3v(EYES_DRAWN[k]))
		var d: float = 0.0
		if ratio != Vector3.ZERO:
			d += ((want[1] as Vector3) - (have[1] as Vector3)).length_squared()
		if over_cheek > 0.0:
			d += pow(log(over_cheek / EYES_OVER_CHEEK[k]), 2.0)
		if d < best_d:
			best_d = d
			best = k
	return best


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


## One eye: the sclera's pixels (inside the opening, outside 1.15 iris radii) and the iris' (0.45..0.85 of its radius).
static func _eye(img: Image, points: PackedVector3Array, eye: Array, sclera: Array[Vector3], iris: Array[Vector3]) -> void:
	var polygon := PackedVector2Array()
	for i: int in eye[0]:
		polygon.append(_xy(points[i]))
	var centre: Vector2 = _xy(points[eye[1]])
	var radius := 0.0
	for i: int in eye[2]:
		radius += _xy(points[i]).distance_to(centre) / 4.0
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


static func _log3v(c: Vector3) -> Vector3:
	return Vector3(log(maxf(c.x, 1e-4)), log(maxf(c.y, 1e-4)), log(maxf(c.z, 1e-4)))


## A log colour as [its mean (lightness), what is left (hue and chroma)].
static func _split(l: Vector3) -> Array:
	var mean: float = (l.x + l.y + l.z) / 3.0
	return [mean, l - Vector3(mean, mean, mean)]
