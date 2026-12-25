class_name PhotoAppearance
extends RefCounted

## A character's colours from a photo (the photo-to-character, no Python): the skin's tone, warmth and redness,
## the eyes' colour, the hair's pigments. The creator's own colours were set from real photos (the face survey on
## FFHQ: hair_colour()'s poles, EYE_TINTS, the skin's tone curve), so a photo is read back on the same scales:
##   - the skin's tone by what a photo's exposure leaves alone, the cheeks against the white of the eye and against
##     the lips (a light skin is as light as the white beside it and less red than its lips; a dark one neither), and
##     where that leaves a doubt by the tone of the origins the player chose;
##   - its warmth by its hue, about the photos' usual hue (a photo's white balance moves it as much as warmth
##     does, so only a little);
##   - its redness by the cheeks' a* over the forehead's (the survey's measure);
##   - the eyes by the iris' colour against the white of the eye beside it (the lids shade both alike), matched to
##     EYE_TINTS mostly by hue; an iris too dark to show one is brown;
##   - the hair by its colour (sheen and deepest shade dropped; on short hair, where the segmenter's "hair" is as
##     much scalp and background, its darker pixels alone), whose pigments hair_colour() is searched for (a render
##     saturates hair 1.27x its albedo, so a photo's chroma is divided by that first): red only at a red hue, grey
##     only where the colour is gone;
##   - a woman's lipstick by her lips against her cheek, where they are far from every bare mouth's (lip_colour_for).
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
## Our skin's albedo on the cheeks (linear), the light and the dark painted skins (vitruvian_face_*.webp, the
## cheeks' median), mixed by tone^TONE_CURVE (human_skin.gdshader).
const SKIN_LIGHT := Vector3(0.578, 0.27, 0.198)
const SKIN_DARK := Vector3(0.061, 0.021, 0.012)
const TONE_CURVE: float = 0.6
## How dark a photo's skin is, told by what its exposure leaves alone: the odds of a dark skin (DARK_TONE) against a
## light one (LIGHT_TONE) are e to the power of x + y * the log of the cheeks' luminance over the white of the eye's +
## z * the lips' a* (Lab) less the cheeks'. Fitted on 88 FFHQ photos whose tone was set by eye against renders of our
## tones (2026-12-13): the lightness of the cheeks alone (their ITA against our albedo's) is the camera's exposure as
## much as the skin, and 16 of 31 African-origin faces came out light, 13 of 153 others dark (2 and 8 with this and the
## origin chosen, the tones' error 0.28 -> 0.10; 12 and 8 over a new character's origin, 0.19).
const DARK_SKIN := Vector3(1.447, -2.04, -0.442)
const LIGHT_TONE: float = 0.2
const DARK_TONE: float = 0.72
## A dark skin is darker than DARK_TONE where the photo is surer of it: by DARK_TONE_PER_ODDS per unit of those odds'
## logarithm over DARK_TONE_ODDS, to DARK_TONE_MAX. Every dark skin came out at DARK_TONE, a brown one like the
## darkest: among the 31 dark-skinned photos the tone set by eye follows those odds (r 0.78), not the cheeks' lightness
## the exposure makes (as much the flash as the skin). The 19 the photo is sure of: error 0.097 -> 0.076 (2026-12-14).
const DARK_TONE_ODDS: float = 2.0
const DARK_TONE_PER_ODDS: float = 0.035
const DARK_TONE_MAX: float = 0.88
## The skin tone from which the eyes are brown whatever the iris shows (none of 31 dark-skinned photos' were not, and
## 7 of them still read blue: 150 -> 156 of 173 eyes told right), and the hair as dark as DARK_SKIN_HAIR at least
## (its eumelanin; its pheomelanin at most .y): a short cut's colour is half the scalp's, and black cropped hair read
## light brown (eumelanin 0.42 and 0.55 on two of them). As random() draws them.
const DARK_SKIN_TONE: float = 0.6
const DARK_SKIN_HAIR := Vector2(0.9, 0.15)
## A photo's skin hue (Lab, degrees) at warmth 0.5, and warmth per degree: photos of four people gave 50-55.
const WARMTH_HUE: float = 50.0
const WARMTH_PER_DEGREE: float = 0.04
## Redness: the creator's default at this a* difference (cheeks over forehead), and per unit of it (gently: a
## redness of 0.5 already made a photo's pink cheeks too red).
const REDNESS_AT: float = 3.0
const REDNESS_DEFAULT: float = 0.3
const REDNESS_PER_UNIT: float = 0.025
## Eyes: an iris' brightness against the white beside it (the tints are albedos, a white about this one), how much
## its hue is strengthened (a photo dulls it), and the weight of its lightness against its hue.
const EYE_WHITE: float = 0.3
const EYE_CHROMA: float = 1.5
const EYE_LIGHTNESS_WEIGHT: float = 0.3
## An iris' family is told first, the catalogue colour then within it (eye_colour_for): EYE_TINTS' indices of the brown,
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
## An iris this dark (linear luminance) is brown whatever its hue, a near-black's being the noise's: in shaded
## sockets, 18 of 31 African-origin faces came out blue-eyed, their irises at 0.002 to 0.009 where the darkest blue
## ones of 59 are at 0.010.
const DARK_IRIS: float = 0.01
## The most the white of an eye may be redder than blue (the log of its red over its blue) for its cast to be taken
## off the iris: past it it is no white (a yellowed or veined one, the lid's shade on it), and taking all of it off
## turned brown eyes blue. With DARK_IRIS: 150 of 173 FFHQ eyes labelled by eye (2026-12-13) told right, from 131
## (brown 84 of 93 from 69, hazel 15 of 21 from 11, blue 51 of 59 as before).
const WHITE_CAST: float = 0.8
## A render's saturation of hair against its albedo (hair_colour()), in the creator's studio: 1.57 on the 184 FFHQ
## photos remade (2026-12-14); 1.27 before that studio's own saturation went from 1.2 to 1.5 (creator_preview.gd).
const HAIR_SATURATION: float = 1.57
## Years from which a photo's colourless hair may be grey, and from which it may be all grey: a dark head's sheen has
## no colour either, and read as a fifth of grey hair at 36. A head all white at 50 is, and must stay so.
const GREY_YEARS := Vector2(35.0, 50.0)
## Grey hair has lost its colour: it may be all grey under the first chroma (Lab, as measured), not at all past the
## second. Told by the age alone, blond women past 35 came out grey (their hair's chroma: 22 to 34; grey heads': 1 to
## 12), 40 of 111 photos of that age read grey past 0.3 where about 22 are.
const GREY_CHROMA := Vector2(10.0, 16.0)
## Red hair is told by its hue (Lab, degrees): it may be all red under the first, and from the second no more than
## GOLDEN_RED, what makes our pale blond a golden one (with none, golden heads came out ash white). Golden blond (hue
## 65 to 85, more vivid than our blond) was matched with red for its chroma alone: 34 of 184 photos read pheomelanin
## past 0.5, where 3 people are red-haired. Under RED_MIN_CHROMA a hue tells nothing (black, grey).
const RED_HUE := Vector2(59.0, 72.0)
const GOLDEN_RED: float = 0.3
const RED_MIN_CHROMA: float = 8.0
## What the red a pigment adds and the photo does not show costs, when the pigments are matched: this times the square
## of the Lab gap that hue makes at the photo's chroma, the hue being how far the pigments' is under both the photo's
## and the same hair's without pheomelanin. Our pigments have no vivid yellow brown, and the nearest colour was the red
## with its chroma: a golden dark blond (hue 65) came out copper (51), dark brown hair a plum red -- on the 184 FFHQ
## photos remade the hair was 0.39 of a spread redder than the photos' (a* 4.8 for 3.5), its yellow and its chroma
## right. A pale blond's gold costs next to nothing (2 degrees). By eye on three photos (2026-12-14): pheomelanin
## 0.15, 0.03 and 0.15, where 0.5, 0.3 and 0.3 were read.
const HAIR_ADDED_RED: float = 12.0
## The hair's amount (PhotoHair's: its pixels over the half face height squared) under which the segmenter's "hair"
## is as much scalp and background as hair (a short cut, a receding head), and from which it is hair alone.
const THIN_AMOUNT := Vector2(1.0, 2.5)
## The quantiles of luminance the hair's colour is the mean of: thick hair's (sheen and deepest shade out, as the
## creator's colours were measured), and thin hair's -- its darker third, the scalp between the hairs and the
## background around them being lighter (short black hair read brown or blond: eumelanin 0.73 where the same
## people's long hair read 0.86; 0.89 with this band).
const HAIR_BAND := Vector2(0.1, 0.8)
const HAIR_BAND_THIN := Vector2(0.05, 0.35)
## On thin hair, red needs a chroma no skin showing through gives: none under the first, any past the second.
const THIN_RED_CHROMA := Vector2(20.0, 30.0)
## What the hair's colour is read at: the photo's light brought to the one that shows our skin's albedo on its cheeks
## (exposure()), over this -- the same ratio's median on the 184 FFHQ photos the hair's colours were set on (well
## exposed ones: 0.62 to 1.24 for nine in ten). Read as it comes, the hair followed the camera: on a high-key studio
## portrait (the cheeks at 0.57 where our skin of that tone is 0.21) dark blond hair came out a pale copper blond,
## as light as the skin it is five times darker than.
const HAIR_EXPOSURE: float = 0.93
## The least and the most a photo's light is corrected by (a face in the shade of its hair, a blown-out one: past
## them the cheeks tell the light no more).
const EXPOSURE_RANGE := Vector2(0.3, 3.0)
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
## That measure on our renders of each lip colour (CharacterAppearance.lip_colour: bare first, then LIP_TINTS), on
## three women's fair faces in the creator's light (measured again on 2026-12-25: the lips' own colour and the
## lipsticks' are set on photos since).
const LIPS_DRAWN: Array[Vector3] = [
	Vector3(-19.9, 10.8, -3.2), Vector3(-19.7, 15.2, -4.1), Vector3(-14.8, 8.7, -0.8), Vector3(-13.5, 13.6, 2.1),
	Vector3(-18.7, 24.5, 6.4), Vector3(-15.8, 24.4, -3.0), Vector3(-19.9, 28.7, -4.0), Vector3(-20.9, 17.1, -6.4),
	Vector3(-29.0, 29.2, 7.4), Vector3(-32.3, 23.0, 3.0), Vector3(-33.7, 15.6, -8.1), Vector3(-33.2, 11.8, -16.3),
	Vector3(-28.2, 10.5, 0.0), Vector3(-25.3, 34.0, -2.6), Vector3(-24.3, 31.0, 15.6), Vector3(-36.5, 2.9, -9.2)]
## The same measure on photos' bare lips: its median on the 166 fair-skinned FFHQ photos remade, and the inverse of its
## spread. A photo's lips are painted only LIPS_AWAY of those spreads from that median or more (a Mahalanobis
## distance), and with the colour of ours nearest what the photo shows, nearer it than bare lips usually are by
## LIPS_MARGIN (Lab) at least. That measure is taken as it is: a lipstick covers the lips (moved by what our bare
## lips show against real ones, corals came out red, and plums wine). At 2.5: 4 of those photos' 72
## women, the four who wear lipstick; of the ten of 2026-12-13 the one in vivid red (6.3 away), and none of the three
## in a discreet rose or peach (1.7 to 2.0, among the bare lips: under 2.0 two bare mouths were painted). Fair skins
## only (the drawn colours were measured on them), and not men's: a moustache's shade read as a dark lipstick on 9
## of 94.
const LIPS_NATURAL := Vector3(-16.7, 8.9, -5.0)
const LIPS_NATURAL_SPREAD := Basis(Vector3(0.0257, 0.0023, 0.0018), Vector3(0.0023, 0.0315, -0.016),
		Vector3(0.0018, -0.016, 0.0576))
const LIPS_AWAY: float = 2.5
const LIPS_MARGIN: float = 3.0
## The forehead's top and the chin, on the face's outline (the half face height, PhotoHair's unit).
const FACE_TOP: int = 10
const CHIN: int = 152


## The colours measured on a photo ([param image], FaceDetectNative.Detect's [param detection], with its mask):
## { "skin", "forehead", "lips", "sclera", "iris", "hair": linear RGB (Vector3; hair only with enough hair), "hair_thin": how
## much of the hair's mask is scalp and background (0 thick hair .. 1 a short cut) }, {} without a face.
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
	if mask != null:
		var hair: Array[Vector3] = _class_pixels(img, mask, CLASS_HAIR)
		if hair.size() > 50:
			# _class_pixels reads every other pixel each way: a quarter of the hair's.
			var unit: float = 0.5 * _xy(points[FACE_TOP]).distance_to(_xy(points[CHIN]))
			var amount: float = 4.0 * hair.size() / maxf(unit * unit, 1.0)
			var thin: float = 1.0 - clampf((amount - THIN_AMOUNT.x) / (THIN_AMOUNT.y - THIN_AMOUNT.x), 0.0, 1.0)
			var band: Vector2 = HAIR_BAND.lerp(HAIR_BAND_THIN, thin)
			out["hair"] = _band_mean(hair, band.x, band.y)
			out["hair_thin"] = thin
	return out


## The settings the measures of a photo give ([param years]: the player's age, for grey hair; [param origin_tone]: the
## skin tone of the origins they chose, CharacterAppearance.origin_tone(), or -1 for the photo alone): { "skin_tone",
## "skin_warmth", "redness", "eye_colour", "hair_eumelanin", "hair_pheomelanin", "hair_grey" }, those it can tell.
static func estimate(measures: Dictionary, years: float = 30.0, origin_tone: float = -1.0) -> Dictionary:
	var out: Dictionary = {}
	var skin: Vector3 = measures.get("skin", Vector3.ZERO)
	if skin != Vector3.ZERO:
		var lab: Vector3 = lab_of(skin)
		out["skin_tone"] = skin_tone_for(measures, origin_tone)
		var hue: float = rad_to_deg(atan2(lab.z, lab.y))
		out["skin_warmth"] = clampf(0.5 + (hue - WARMTH_HUE) * WARMTH_PER_DEGREE, 0.3, 0.7)
		var forehead: Vector3 = measures.get("forehead", Vector3.ZERO)
		if forehead != Vector3.ZERO:
			var a: float = lab.y - lab_of(forehead).y
			out["redness"] = clampf(REDNESS_DEFAULT + (a - REDNESS_AT) * REDNESS_PER_UNIT, 0.1, 0.5)
	var iris: Vector3 = measures.get("iris", Vector3.ZERO)
	var sclera: Vector3 = measures.get("sclera", Vector3.ZERO)
	if iris != Vector3.ZERO and sclera != Vector3.ZERO:
		var family: int = 0 if float(out.get("skin_tone", 0.0)) >= DARK_SKIN_TONE else eye_family(iris, sclera)
		out["eye_colour"] = eye_colour_for(Vector3(iris.x / maxf(sclera.x, 1e-4), iris.y / maxf(sclera.y, 1e-4),
				iris.z / maxf(sclera.z, 1e-4)), EYE_FAMILIES[family])
	if measures.has("hair"):
		var may_grey: float = clampf((years - GREY_YEARS.x) / (GREY_YEARS.y - GREY_YEARS.x), 0.0, 1.0)
		var hair: Vector3 = measures["hair"]
		if out.has("skin_tone"):
			hair *= exposure(skin, float(out["skin_tone"])) / HAIR_EXPOSURE
		out.merge(hair_pigments(hair, may_grey, float(measures.get("hair_thin", 0.0))))
		if float(out.get("skin_tone", 0.0)) >= DARK_SKIN_TONE:
			out["hair_eumelanin"] = maxf(float(out["hair_eumelanin"]), DARK_SKIN_HAIR.x)
			out["hair_pheomelanin"] = minf(float(out["hair_pheomelanin"]), DARK_SKIN_HAIR.y)
	return out


## What a photo's light must be multiplied by for its cheeks ([param skin], linear) to show our skin's albedo at
## [param tone]: under 1 on an overexposed photo, over 1 on a dim one, within EXPOSURE_RANGE.
static func exposure(skin: Vector3, tone: float) -> float:
	return clampf(luminance(skin_albedo(tone)) / maxf(luminance(skin), 1e-4), EXPOSURE_RANGE.x, EXPOSURE_RANGE.y)


## The skin tone a photo's [param measures] (measure()'s) show: between LIGHT_TONE and dark_tone() by dark_skin(), and
## from [param origin_tone] (the chosen origins', if not negative) only as far as the photo is sure -- a photo that
## tells neither a light skin nor a dark one leaves the origins'. Without the white of the eyes or the lips, the
## origins' tone, or the cheeks' lightness as it is (tone_for_ita).
static func skin_tone_for(measures: Dictionary, origin_tone: float = -1.0) -> float:
	var skin: Vector3 = measures.get("skin", Vector3.ZERO)
	var sclera: Vector3 = measures.get("sclera", Vector3.ZERO)
	var lips: Vector3 = measures.get("lips", Vector3.ZERO)
	if sclera == Vector3.ZERO or lips == Vector3.ZERO:
		return origin_tone if origin_tone >= 0.0 else tone_for_ita(ita(lab_of(skin)))
	var odds: float = dark_skin_odds(skin, sclera, lips)
	var dark: float = 1.0 / (1.0 + exp(-odds))
	var seen: float = lerpf(LIGHT_TONE, dark_tone(odds), dark)
	return seen if origin_tone < 0.0 else lerpf(origin_tone, seen, absf(2.0 * dark - 1.0))


## How likely a dark skin is (0 a light one .. 1 a dark one), from the cheeks', the white of the eyes' and the lips'
## colours (linear): DARK_SKIN.
static func dark_skin(skin: Vector3, sclera: Vector3, lips: Vector3) -> float:
	return 1.0 / (1.0 + exp(-dark_skin_odds(skin, sclera, lips)))


## The logarithm of a dark skin's odds against a light one's (0: as likely one as the other), dark_skin()'s.
static func dark_skin_odds(skin: Vector3, sclera: Vector3, lips: Vector3) -> float:
	var over_white: float = log(maxf(luminance(skin), 1e-4) / maxf(luminance(sclera), 1e-4))
	var lips_red: float = lab_of(lips).y - lab_of(skin).y
	return DARK_SKIN.x + DARK_SKIN.y * over_white + DARK_SKIN.z * lips_red


## The tone of a dark skin whose odds' logarithm (dark_skin_odds()) is [param odds]: DARK_TONE, more where the photo
## is surer (DARK_TONE_PER_ODDS).
static func dark_tone(odds: float) -> float:
	return clampf(DARK_TONE + DARK_TONE_PER_ODDS * (odds - DARK_TONE_ODDS), DARK_TONE, DARK_TONE_MAX)


## The skin tone whose albedo has this ITA (degrees), the light end for any fairer skin.
static func tone_for_ita(angle: float) -> float:
	var best := 0.0
	var best_d: float = INF
	for i in 101:
		var t: float = i / 100.0
		var d: float = absf(ita(lab_of(skin_albedo(t))) - angle)
		if d < best_d:
			best_d = d
			best = t
	return best


## Our skin's albedo on the cheeks at [param tone] (warmth 0.5).
static func skin_albedo(tone: float) -> Vector3:
	return SKIN_LIGHT.lerp(SKIN_DARK, pow(tone, TONE_CURVE))


## The lips against the cheek beside them ([param lips] and [param skin], linear): their colour over the cheek's
## on LIP_SKIN, less that skin, in Lab.
static func lips_over_skin(lips: Vector3, skin: Vector3) -> Vector3:
	var painted := Vector3(lips.x / maxf(skin.x, 1e-4), lips.y / maxf(skin.y, 1e-4), lips.z / maxf(skin.z, 1e-4)) * LIP_SKIN
	return lab_of(painted) - lab_of(LIP_SKIN)


## The lip colour (CharacterAppearance.lip_colour) a photo's [param measures] (measure()'s) show on a fair-skinned
## woman: lip_colour_of() her lips against her cheek, bare (0) where either was not read.
static func lip_colour_for(measures: Dictionary) -> int:
	var lips: Vector3 = measures.get("lips", Vector3.ZERO)
	var skin: Vector3 = measures.get("skin", Vector3.ZERO)
	if lips == Vector3.ZERO or skin == Vector3.ZERO:
		return 0
	return lip_colour_of(lips_over_skin(lips, skin))


## The lip colour of lips that measure [param over_skin] on a photo (lips_over_skin()): 0, bare lips, unless they are
## far from every bare mouth's (LIPS_AWAY) and nearer a colour of ours than bare lips' usual one (LIPS_MARGIN).
static func lip_colour_of(over_skin: Vector3) -> int:
	var off: Vector3 = over_skin - LIPS_NATURAL
	if sqrt(maxf(off.dot(LIPS_NATURAL_SPREAD * off), 0.0)) <= LIPS_AWAY:
		return 0
	var best := 0
	var best_d: float = INF
	for k in range(1, LIPS_DRAWN.size()):
		var d: float = over_skin.distance_to(LIPS_DRAWN[k])
		if d < best_d:
			best_d = d
			best = k
	return best if off.length() - best_d > LIPS_MARGIN else 0


## The Individual Typology Angle (degrees) of a Lab colour: high fair, low dark.
static func ita(lab: Vector3) -> float:
	return rad_to_deg(atan2(lab.x - 50.0, maxf(lab.z, 1e-3)))


## The family of an iris ([param iris] and the [param sclera] beside it, linear): brown, hazel/green or blue/grey
## (EYE_FAMILIES' index), the nearest by the linear discriminant of EYE_FAMILY_MEANS; brown for an iris too dark to
## have a hue (DARK_IRIS).
static func eye_family(iris: Vector3, sclera: Vector3) -> int:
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
		var m: float = d.dot(EYE_FAMILY_SPREAD * d)
		if m < best_d:
			best_d = m
			best = k
	return best


## The eye colour (catalogue index) nearest an iris' colour over the white beside it, by its hue mostly, among
## [param among] (catalogue indices; all by default).
static func eye_colour_for(ratio: Vector3, among: Array = []) -> int:
	var want: Array = _split(_log3v(ratio))
	var best := 0
	var best_d: float = INF
	for k in CharacterAppearance.EYE_TINTS.size():
		if not among.is_empty() and not among.has(k):
			continue
		var tint: Color = CharacterAppearance.EYE_TINTS[k].srgb_to_linear()
		var have: Array = _split(_log3v(Vector3(tint.r, tint.g, tint.b) / EYE_WHITE))
		var d: float = ((want[1] as Vector3) * EYE_CHROMA - (have[1] as Vector3)).length_squared() \
				+ EYE_LIGHTNESS_WEIGHT * pow(float(want[0]) - float(have[0]), 2.0)
		if d < best_d:
			best_d = d
			best = k
	return best


## The pigments whose hair_colour() is nearest a photo's hair colour (linear), in Lab, its chroma brought back to an
## albedo's: { "hair_eumelanin", "hair_pheomelanin", "hair_grey" }. Red the photo does not show costs more
## (HAIR_ADDED_RED). Grey at most [param may_grey] (0 on a young head .. 1 on an old one), and only where the colour
## is gone (GREY_CHROMA); red only at a red hue (RED_HUE) and, on [param thin] hair (measure()'s "hair_thin"), at a
## chroma the scalp showing through does not give (THIN_RED_CHROMA).
static func hair_pigments(colour: Vector3, may_grey: float = 0.0, thin: float = 0.0) -> Dictionary:
	var want: Vector3 = lab_of(colour)
	var chroma: float = Vector2(want.y, want.z).length()
	var hue: float = rad_to_deg(atan2(want.z, want.y))
	var max_grey: float = may_grey * clampf((GREY_CHROMA.y - chroma) / (GREY_CHROMA.y - GREY_CHROMA.x), 0.0, 1.0)
	var max_red := 0.0
	if chroma > RED_MIN_CHROMA:
		max_red = maxf(GOLDEN_RED, clampf((RED_HUE.y - hue) / (RED_HUE.y - RED_HUE.x), 0.0, 1.0))
	max_red *= lerpf(1.0, clampf((chroma - THIN_RED_CHROMA.x) / (THIN_RED_CHROMA.y - THIN_RED_CHROMA.x), 0.0, 1.0), thin)
	want = Vector3(want.x, want.y / HAIR_SATURATION, want.z / HAIR_SATURATION)
	var want_chroma: float = Vector2(want.y, want.z).length()
	var a := CharacterAppearance.new()
	var best := Vector3(0.5, 0.5, 0.5)  # the first pass spans the whole cube
	var best_d: float = INF
	for step in [0.1, 0.025]:
		var centre: Vector3 = best
		var span: float = 0.5 if step == 0.1 else 0.1
		for eu in _range(centre.x, span, step, 1.0):
			for gr in _range(centre.z, span, step, max_grey):
				a.hair_eumelanin = eu
				a.hair_grey = gr
				a.hair_pheomelanin = 0.0
				var plain: Color = a.hair_colour().srgb_to_linear()
				var plain_lab: Vector3 = lab_of(Vector3(plain.r, plain.g, plain.b))
				var least_red: float = minf(hue, rad_to_deg(atan2(plain_lab.z, plain_lab.y)))
				for ph in _range(centre.y, span, step, max_red):
					a.hair_pheomelanin = ph
					var c: Color = a.hair_colour().srgb_to_linear()
					var lab: Vector3 = lab_of(Vector3(c.r, c.g, c.b))
					var added_red: float = maxf(least_red - rad_to_deg(atan2(lab.z, lab.y)), 0.0)
					var red_gap: float = 2.0 * want_chroma * sin(deg_to_rad(added_red) * 0.5)
					var d: float = (lab - want).length_squared() + HAIR_ADDED_RED * red_gap * red_gap
					if d < best_d:
						best_d = d
						best = Vector3(eu, ph, gr)
	return {"hair_eumelanin": best.x, "hair_pheomelanin": best.y, "hair_grey": best.z}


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


## A disc's pixels of class [param cls] (all when there is no mask).
static func _patch(img: Image, mask: Image, centre: Vector2, radius: float, cls: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var area := Rect2i(Vector2i(centre - Vector2(radius, radius)), Vector2i(Vector2(radius, radius) * 2.0)).intersection(
			Rect2i(Vector2i.ZERO, img.get_size()))
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			if Vector2(x, y).distance_to(centre) > radius:
				continue
			if mask != null and mask.get_pixel(x, y).r8 != cls:
				continue
			out.append(_linear_rgb(img, x, y))
	return out


## Every other pixel of class [param cls] (the mask is the photo's size).
static func _class_pixels(img: Image, mask: Image, cls: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var data: PackedByteArray = mask.get_data()
	var w: int = mask.get_width()
	for y in range(0, mask.get_height(), 2):
		for x in range(0, w, 2):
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


## The values tried around [param centre], [param step] apart within [param span] of it, none past [param top] (which is
## tried too: the most a pigment may be).
static func _range(centre: float, span: float, step: float, top: float = 1.0) -> Array[float]:
	var out: Array[float] = []
	var v: float = maxf(minf(centre, top) - span, 0.0)
	while v <= minf(centre + span, top) + 1e-6:
		out.append(v)
		v += step
	if out.is_empty() or out[-1] < top - 1e-6 and centre + span >= top:
		out.append(top)
	return out
