class_name RandomLook
extends RefCounted

## A plausible adult drawn from a seed: who a non-player character, or a player without a saved look, appears as
## (CharacterAppearance.random). The same for the same seed on every machine: whole numbers of Godot's generator and plain
## arithmetic, nothing transcendental in what is stored.
##
## What people look like is learnt from real ones, as statistics alone: the face from heads filmed in 3D and from photos
## (FacePopulation), the hair, the beards and the eyebrows from photos (hair_stats.json).
##
## Each theme -- the person, the hair, the beard, the eyebrows, the face, the body, the skin, the garments -- is drawn from
## numbers of its own (Numbers): what is added to one of them, or drawn otherwise, leaves all the others as they were.

## The broad groups of origins, as likely as each other: the first five of the catalogue, and the South Asian ones together.
const GROUPS: int = 6
## Share of people of mixed origins (a little of another one).
const MIXED_CHANCE: float = 0.25

## The eyes' colours (catalogue names), the brown ones and the others, and how often people of each origin (FacePopulation.GROUPS)
## have those; of either kind, how often each colour comes. From the irises of 1 319 FFHQ adults read as a photo's are
## (PhotoAppearance; face_survey/eye_family.py), a European's also from 260 told by eye: 0.36 brown, 0.35 hazel or green, 0.29 blue or
## grey. Where such eyes are rare, photos show too many -- coloured lenses, the sky mirrored in near-black irises -- and the share is
## set lower.
const EYES_BROWN: Array[String] = ["browndark", "brown", "brownlight", "amber"]
const EYES_PALE: Array[String] = ["hazel", "green", "bluegreen", "blue", "lightblue", "deepblue", "grey", "ice"]
const PALE_CHANCE: Array[float] = [0.005, 0.005, 0.64, 0.12, 0.15, 0.03]
const BROWNS_WORN: Array = [[0.54, 0.4, 0.05, 0.01], [0.48, 0.42, 0.08, 0.02], [0.3, 0.38, 0.14, 0.18], [0.37, 0.45, 0.12, 0.06],
		[0.42, 0.32, 0.12, 0.14], [0.58, 0.34, 0.06, 0.02]]
const PALES_WORN: Array[float] = [0.16, 0.09, 0.3, 0.06, 0.07, 0.17, 0.11, 0.04]
## Among Europeans, those go with a pale skin: so much more often per unit of skin tone under PALE_TONE.
const PALE_PER_TONE: float = 1.8
const PALE_TONE: float = 0.16

## How dark the hair of people under 55 is (hair_eumelanin; Numbers.of_people): a European woman's, a man's, and anybody else's. What the
## photos' network reads on 1 028 of FFHQ's, as it is worn (PhotoLook.EUMELANIN_WORN). One European in four is blond; it was one in two.
const DARK_WOMAN: Array[Vector2] = [Vector2(0.0, 0.1), Vector2(0.02, 0.23), Vector2(0.1, 0.42), Vector2(0.25, 0.56), Vector2(0.5, 0.76),
	Vector2(0.75, 0.91), Vector2(0.9, 0.99), Vector2(1.0, 1.0)]
const DARK_MAN: Array[Vector2] = [Vector2(0.0, 0.25), Vector2(0.02, 0.48), Vector2(0.1, 0.62), Vector2(0.25, 0.78), Vector2(0.5, 0.88),
	Vector2(0.75, 0.98), Vector2(0.9, 1.0), Vector2(1.0, 1.0)]
const DARK_ELSEWHERE: Array[Vector2] = [Vector2(0.0, 0.7), Vector2(0.02, 0.8), Vector2(0.1, 0.92), Vector2(0.25, 0.97), Vector2(0.5, 1.0),
	Vector2(1.0, 1.0)]
## And how red (hair_pheomelanin), on the same photos: hardly for most, a lot for a few, more as it is fairer. Over the middle one's: what
## black hair has, what fair hair has more, and how few the reddest are.
const RED_OF_DARK: float = 0.035
const RED_OF_FAIR: float = 0.5
const RED_TAIL: float = 0.4

## How a random person's hair greys, a man's and a woman's (hers is often dyed): from the age x give or take y (one standard
## deviation, years), all white z years later, soon at first then ever slower (to the power w), each at a pace of their own
## (times e to GREY_PACE standard deviations). Set on how light FFHQ's heads of hair are over their foreheads, beside our own
## renders': grey shows (.15 of hair_grey) on 17 % of men at 45-50, 45 % at 50-55, 70 % at 55-60 and 87 % at 60-65; of women
## 14, 30, 53 and 62 %. Hair half as light as the forehead (.33) is that of 3, 11, 29 and 58 % of men, 11, 23, 44 and 43 % of
## women; as light as it (.63), of a man or a woman in four or six past 70.
const GREY_MAN := Vector4(52.6, 6.7, 107.0, 0.41)
const GREY_WOMAN := Vector4(57.0, 11.0, 140.0, 0.33)
const GREY_PACE: float = 0.32
## How many years before a man's hair his beard turns (x) and after it the eyebrows do (y), each give or take z (one standard deviation).
## Of 160 bearded men told by eye (FFHQ), half of the beard is white on 40 % of those of 45 to 50 and half of the hair on 4 %; of 60 men
## with greying hair, of 45 to 85, 8 have white eyebrows and 10 a few white hairs in them, and of as many women hardly one.
const GREY_ELSEWHERE := Vector3(8.0, 20.0, 4.0)
## How often a random head wears a fringe: the chance of one per unit of its family's fringe (hair_stats.json), x, and the share
## of the fringes that come down to the brows, y. The family's number is a mean over heads with a fringe and heads without, and
## HairGroom cuts a fringe from 0.02: worn as drawn, nine random women in ten had a short fringe, a third of them hair down to
## the brows (hair_measure.py: a bare forehead under 0.3 eye distances on the midline) where 15 % of FFHQ's women have, and 11 %
## a fringe that leaves more of the forehead bare (men: 4 % and 9 %). A head whose hair is tied or combed back shows no
## fringe and gets none. To set again when hair_stats.json is made again, on 4 000 heads: what counts is how often one is
## worn, not this number.
const FRINGE_WOMAN := Vector2(1.24, 0.7)
## A man's goes with youth: these up to FRINGE_AGES.x years, and from .y on. Hair leaves less than 3 cm of the forehead bare on
## 20 % of FFHQ's men at 18-25 years and on 4 % past 40, and comes down to the brows of 8 % of the first and of none of the others.
const FRINGE_MAN_YOUNG := Vector2(1.2, 0.5)
const FRINGE_MAN_OLDER := Vector2(0.4, 0.0)
const FRINGE_AGES := Vector2(20.0, 40.0)
## The HairCut.fringe of the ones that come down to the brows, a woman's and a man's, and of the shorter ones (lowest, highest):
## a man's crop may stop anywhere, a woman's stops no higher than the middle of the forehead -- cut right under the hairline, hers
## was a toy's.
const FRINGE_FULL_WOMAN := Vector2(0.7, 1.0)
const FRINGE_FULL := Vector2(0.6, 1.0)
const FRINGE_PARTIAL_WOMAN := Vector2(0.3, 0.5)
const FRINGE_PARTIAL := Vector2(0.05, 0.3)
## Of the bald men of each age band (hair_stats.json's), the share whose head is shaven -- FFHQ's photos show no hair at all on
## them -- and, of the others, the share who clip what is left to a few millimetres (told by eye on 27 of them).
const BALD_SHAVEN: Array[float] = [0.25, 0.36, 0.27, 0.17]
const BALD_CLIPPED: Array[float] = [0.8, 0.7, 0.5, 0.35]
## The longest such a clipped cut (HairCut.length).
const BALD_CLIPPED_LENGTH: float = 0.04
## How far people's skins differ in hue from most of their tone and origins' (one deviation, of the travel of skin_rose and of skin_warmth),
## and how much the redder go with the less golden: 256 people under one set of lamps (CharacterAppearance.SKIN_OWN).
const HUES := Vector3(0.142, 0.144, -0.23)
## Coiled hair for most people of African origin, straight for most of East Asian origin.
const COILED_CHANCE: float = 0.8
const STRAIGHT_CHANCE: float = 0.85

## Fair hair (lighter than FAIR_HAIR of eumelanin) often goes with darker brows: of 166 FFHQ faces of light skin, two in
## five, by four shades at the median (PhotoBrows).
const FAIR_HAIR: float = 0.55
const DARKER_BROWS_CHANCE: float = 0.4
const DARKER_BROWS_BY: int = 4
## At BROWS_AT years, a woman's and a man's eyebrows: how many of their style's hairs they have (CharacterAppearance.brow_density; past 1,
## all of them more often), how thick they are (brow_thickness); how far people differ in each, and how far the two go together. Set on
## 480 random people drawn and read as FFHQ's neutral front photos are (PhotoBrows, 6 523 whose sex and origin are sure; 2026-12-29): the
## median brow weighs what theirs does to within a tenth up to forty-five, a fifth past it (a woman's middle, a quarter more).
const BROWS_AT := Vector4(24.0, 38.0, 52.0, 66.0)
const BROWS_WOMAN: Array[Vector4] = [Vector4(1.1, 0.76, 0.7, 0.62), Vector4(0.55, 0.53, 0.55, 0.57)]
const BROWS_MAN: Array[Vector4] = [Vector4(1.15, 1.05, 0.8, 0.64), Vector4(0.65, 0.65, 0.6, 0.42)]
const BROWS_SPREAD := Vector2(0.2, 0.22)
const BROWS_TOGETHER: float = 0.31
const BROWS_LEAST: float = 0.2
## At BROWS_AT years, how a woman's and a man's eyebrows lie on the mean face of their sex and age, as PhotoBrows.SLIDERS have it (how
## high, how tilted, how arched, how high at the tail), and how far people differ in each. Set on the same 480 people, their brows
## followed as those of 3 119 of FFHQ's: from the head to 24 mm out they run within a millimetre of theirs, over the height at the pupil,
## which is within two. A man's are lower, and a tail falls with age, a man's from thirty on.
const BROWS_LIE_WOMAN: Array[Vector4] = [Vector4(-0.15, -0.45, -0.6, -0.45), Vector4(-0.08, 0.1, -0.1, 0.12),
	Vector4(0.08, 0.08, -0.02, -0.25), Vector4(-0.05, -0.32, -0.12, -0.3)]
const BROWS_LIE_MAN: Array[Vector4] = [Vector4(-0.45, -0.8, -0.6, -0.6), Vector4(-0.45, -0.3, -0.25, -0.5),
	Vector4(-0.3, 0.05, 0.1, -0.3), Vector4(0.0, -0.5, -0.55, -0.4)]
const BROWS_LIE_SPREAD: Array[float] = [0.25, 0.3, 0.35, 0.4]
## How much higher than that they are on a woman and on a man of each of FacePopulation.GROUPS: what 775 of FFHQ who do not smile show
## over the mean faces, which have the brows of South Asian women 3 mm too high.
const BROWS_HIGHER_WOMAN: Array[float] = [0.3, 0.15, 0.15, -0.15, -0.2, -0.75]
const BROWS_HIGHER_MAN: Array[float] = [-0.35, 0.15, 0.0, -0.3, 0.3, -0.25]
## The furthest the sliders take a brow down and up, from its tail to its head (at PhotoBrows.LINE_AT, distances between the pupils): as
## 98 in 100 of 228 people whose photo set theirs. (Lower, the bone of the brows hangs over the root of the nose in a
## step: one random person in ten had it, 2026-12-29.)
const BROWS_LOWEST: Array[float] = [-0.137, -0.106, -0.087, -0.067, -0.062]
const BROWS_HIGHEST: Array[float] = [0.058, 0.056, 0.079, 0.078, 0.085]
## A tilted brow is an arched one, to this correlation.
const TILTED_AND_ARCHED: float = 0.5

## Women who wear a colour on their lips: the share at the first age and at the last, half of FFHQ's (0.73 up to 35, 0.46 at
## 50, 0.02 past 65: people dressed for a picture). Which one, by how often: CharacterAppearance.LIP_TINTS in order, on a fair
## skin and on a dark one; mostly those close to lips, reds now and then, the loud ones seldom.
const LIPS_WORN: Array = [35.0, 68.0, 0.37, 0.02]
const LIPS_FAIR: Array[float] = [3.0, 2.0, 1.0, 0.5, 0.7, 2.0, 0.5, 1.0, 1.0, 0.7, 0.3, 0.7, 0.15, 0.15, 0.05]
const LIPS_DARK: Array[float] = [3.0, 1.0, 0.2, 0.2, 0.15, 0.6, 1.0, 1.0, 1.2, 1.2, 0.7, 2.5, 0.15, 0.2, 0.15]

## Women whose eyes are made up: the share at the first age and at the last of those with bare lips and of those with a colour on
## them. Half of FFHQ's together (0.89 up to 40, 0.71 at 52, 0.51 at 62, 0.29 past 70), and as there seldom one without the other:
## 0.94 of its painted lips go with made-up eyes, 0.63 of its bare ones (13 000 women of 18 to 40).
const EYES_WORN: Array = [45.0, 75.0, [0.2, 0.85], [0.12, 0.7]]
## What those eyes wear besides a mascara, in shares, as PhotoMakeup's network tells it of 6 000 of FFHQ's made-up women: along the upper
## lashes nothing, a thin line, a full one, one going on past the eye, up to LINED_YEARS.x and from LINED_YEARS.y on; then, by that line,
## nothing under the eyes, a line under their outer half, one all along; and bare lids, a light shadow, a medium one, a heavy one (less
## those that only shine, a third of the light ones, which are not drawn).
const LINED_YEARS := Vector2(22.0, 50.0)
const LINED: Array = [[0.22, 0.35, 0.26, 0.17], [0.36, 0.42, 0.18, 0.04]]
const UNDER_LINED: Array = [[0.9, 0.08, 0.02], [0.72, 0.23, 0.05], [0.45, 0.41, 0.14], [0.72, 0.23, 0.05]]
const SHADED: Array = [[0.89, 0.07, 0.02, 0.02], [0.73, 0.14, 0.09, 0.04], [0.52, 0.18, 0.2, 0.1], [0.58, 0.17, 0.17, 0.08]]
## How many steps of CharacterAppearance.eye_shadow each of those is, how far they differ, and how often each of its colours is worn.
const SHADES: Array[float] = [0.0, 2.2, 5.1, 7.0]
const SHADE_SPREAD: float = 0.8
const SHADOWS_WORN: Array[float] = [0.11, 0.24, 0.18, 0.11, 0.08, 0.14, 0.09, 0.05]
## How far the foundation and the blusher that go with them differ from one to the next, over the usual ones (PhotoMakeup.skin_with).
const SKIN_MAKEUP_SPREAD: float = 0.5

## The ears' own sliders, which the heads the faces are learnt from do not tell (hair hid them): each drawn from none to
## about EARS_SPREAD of its travel, one deviation.
const EAR_KEYS: Array[String] = ["Ear_Length", "Ear_Height", "Ears_Lobe", "Ears_Round"]
const EARS_SPREAD: float = 0.35
const EARS_LIMIT: float = 0.9

## How many women (x) and men (y) have a dimple in the chin, faint or plain: of 16,103 of FFHQ's adults without a beard, 0.7 women in
## 100 and 2.5 men have a plain one, 1.8 and 4.5 a faint one (tools/character/face_survey/chins_told.json). Then how deep, from the lowest
## (x) to the deepest (y), most of them near the lowest (z: the power of a uniform draw).
const DIMPLED_CHIN := Vector2(0.025, 0.07)
const DIMPLED_DEEP := Vector3(0.2, 1.0, 1.7)

## Sliders the draw among the body's sliders leaves alone: a cleft chin is DIMPLED_CHIN's; the asymmetry comes with
## the face (FacePopulation's uneven shapes); and the skull's bumps, which a head of hair -- one rigid mesh carried by an
## affine fit (HairStrands.fit) -- cannot follow.
const LEFT_ALONE: Array[String] = ["Generic_Assymetry", "Chin_ChinCleft", "Mouth_NoTeeth", "Head_TopScalpPotrusion",
		"Head_SideScalpPotrusion", "Head_BackScalpPotrusion"]
const BODY_SLIDERS := Vector2i(6, 9)
const BODY_REACH: float = 0.7

## Share of people with cheek dimples.
const DIMPLE_CHANCE: float = 0.25
## What a skin shows, by age: the share of people (at the first age, at the last) and how much when it does (lowest, highest).
## Spots come with youth, the broken vessels with years and fair skin; scars and wide pores are more a man's (his share over
## a woman's: MANS).
const SPOTS: Array = [18.0, 45.0, 0.4, 0.05, 0.1, 0.65]
const VESSELS: Array = [25.0, 65.0, 0.1, 0.55, 0.15, 0.7]
const SCARS: Array = [18.0, 60.0, 0.03, 0.05, 0.3, 1.0]
const PORES: Array = [18.0, 60.0, 0.2, 0.3, 0.1, 0.65]
const MANS: float = 1.8

## Where a random look draws its garments, in order: [GDD zone, the layers drawn there, chance, only when nothing
## worn yet covers the zone]. Clothing on the torso and legs (a suit covers both), shoes, sometimes a jacket or a coat,
## rarely gloves or a hat.
const GARMENT_PLACES: Array = [["3", [1], 1.0, true], ["8", [1], 1.0, true], ["9", [1, 2], 0.97, true],
		["3", [2, 3], 0.25, false], ["5", [1, 2], 0.08, true], ["1", [1, 2, 3], 0.1, true]]


## The body's sliders a draw may move (positions in the catalogue).
static var _body_sliders: Array[int] = []


## The numbers one theme is drawn from.
class Numbers:
	extends RefCounted
	var _rng := RandomNumberGenerator.new()

	func _init(seed_value: int, theme: String) -> void:
		_rng.seed = hash([seed_value, theme])

	## From 0 to 1 (1 left out), each as likely.
	func unit() -> float:
		return float(_rng.randi() & 0xFFFFFF) / 16777216.0

	## True as often as [param share] says (0 never, 1 always).
	func chance(share: float) -> bool:
		return unit() < share

	## From [param lowest] to [param highest], most of them around the middle.
	func bell(lowest: float, highest: float) -> float:
		return lowest + (highest - lowest) * (unit() + unit() + unit()) / 3.0

	## Someone's measure, people's being told by [param quantiles]: (the share of them, what theirs is at most), in order from 0 to 1.
	func of_people(quantiles: Array[Vector2]) -> float:
		var share: float = unit()
		var i: int = 1
		while i < quantiles.size() - 1 and share > quantiles[i].x:
			i += 1
		return remap(share, quantiles[i - 1].x, quantiles[i].x, quantiles[i - 1].y, quantiles[i].y)

	## A normal draw, 0 give or take 1 (four uniform ones: within 3.5).
	func normal() -> float:
		return (unit() + unit() + unit() + unit() - 2.0) * 1.7320508

	## A whole number from 0 to [param count] - 1.
	func one_of(count: int) -> int:
		return _rng.randi() % maxi(count, 1)

	## The index of one of [param weights], as often as it weighs among them; [param otherwise] when they weigh nothing.
	func pick(weights: Array, otherwise: int = 0) -> int:
		var total: float = 0.0
		for w: float in weights:
			total += w
		if total <= 0.0:
			return otherwise
		var roll: float = unit() * total
		for i in weights.size():
			roll -= float(weights[i])
			if roll < 0.0:
				return i
		return weights.size() - 1


## The whole look of [param seed_value]; of the age [param age] (the slider's value) when that is not below 0: the hair, the skin and
## the face that go with it, for the creator to draw somebody of an age it keeps.
static func draw(seed_value: int, age: float = -1.0) -> CharacterAppearance:
	var a: CharacterAppearance = person(seed_value)
	if age >= 0.0:
		a.macros["age"] = age
	var origin: int = a.main_origin()
	_draw_colours(a, origin, Numbers.new(seed_value, "colours"))
	_draw_hair(a, origin, Numbers.new(seed_value, "hair"))
	_draw_beard(a, Numbers.new(seed_value, "beard"))
	_draw_brows(a, origin, Numbers.new(seed_value, "brows"))
	_draw_lips(a, Numbers.new(seed_value, "lips"))
	_draw_eye_makeup(a, Numbers.new(seed_value, "eye make-up"))
	_draw_skin_makeup(a, Numbers.new(seed_value, "foundation"))
	_draw_face(a, Numbers.new(seed_value, "face"))
	_draw_chin(a, Numbers.new(seed_value, "chin"))
	_draw_ears(a, Numbers.new(seed_value, "ears"))
	_draw_body(a, Numbers.new(seed_value, "body"))
	_draw_skin(a, Numbers.new(seed_value, "skin"))
	a.garments = garments(seed_value, "female" if a.is_female() else "male")
	a.canonicalise()
	# Body sliders drawn together may, rarely, sum past the creator's budget (as fitted: strength 1, whatever it is set to
	# now, so that a seed always gives the same look): shown as it would be, and stored so.
	var out: CharacterAppearance = CreatorLimits.limit(a, 1.0)
	out.skin_seed = out.seed_of_shape()
	return out


## Who [param seed_value]'s look is: its sex, age, height, origins and skin tone, and nothing else drawn (draw() starts
## there; to look for people of a kind among many seeds without drawing them whole).
static func person(seed_value: int) -> CharacterAppearance:
	var d := Numbers.new(seed_value, "person")
	var a := CharacterAppearance.new()
	var female: bool = d.chance(0.5)
	# Plainly a woman or a man: the means of real faces are a woman's and a man's, and half way is neither.
	a.macros["gender"] = d.bell(0.0, 0.06) if female else d.bell(0.94, 1.0)
	a.macros["age"] = HumanMacros.age_of(HumanMacros.MIN_YEARS + 55.0 * d.unit() * d.unit() + 4.0 * d.unit())
	a.macros["height"] = d.bell(0.15, 0.7) if female else d.bell(0.35, 0.9)
	# One origin, plainly (its features are what make a face African, East Asian, European...), sometimes with a little of
	# another.
	var main: int = d.one_of(GROUPS)
	if main == GROUPS - 1:
		main += d.one_of(CharacterAppearance.ORIGINS - main)
	a.origins[main] = d.bell(0.8, 1.0)
	var other: int = d.one_of(CharacterAppearance.ORIGINS)
	if d.chance(MIXED_CHANCE) and other != main:
		a.origins[other] = d.bell(0.1, 0.35)
	a.skin_tone = clampf(a.origin_tone() + d.bell(-0.12, 0.12), 0.0, 1.0)
	var rose: float = d.normal()
	a.skin_rose = clampf(0.5 + HUES.x * rose, 0.0, 1.0)
	a.skin_warmth = clampf(0.5 + HUES.y * (HUES.z * rose + sqrt(1.0 - HUES.z * HUES.z) * d.normal()), 0.0, 1.0)
	return a


## The eyes' colour (_draw_eyes) and the hair's: as dark and as red as people's (DARK_WOMAN, RED_OF_FAIR), greying with age.
static func _draw_colours(a: CharacterAppearance, origin: int, d: Numbers) -> void:
	var european: bool = origin == CharacterAppearance.ORIGIN_WHITE
	_draw_eyes(a, origin, d)
	a.hair_eumelanin = d.of_people(DARK_ELSEWHERE if not european else DARK_WOMAN if a.is_female() else DARK_MAN)
	a.hair_pheomelanin = minf((RED_OF_DARK + RED_OF_FAIR * (1.0 - a.hair_eumelanin)) * (pow(1.0 - d.unit(), -RED_TAIL) - 1.0), 1.0)
	var greys: Vector4 = GREY_WOMAN if a.is_female() else GREY_MAN
	var since: float = a.years() - greys.x - greys.y * d.bell(-3.0, 3.0)
	var pace: float = exp(GREY_PACE * d.bell(-3.0, 3.0))
	var grey := func(years: float) -> float: return clampf(pow(maxf(years, 0.0) / greys.z, greys.w) * pace, 0.0, 1.0)
	a.hair_grey = grey.call(since)
	a.beard_grey = a.hair_grey if a.is_female() else grey.call(since + GREY_ELSEWHERE.x + GREY_ELSEWHERE.z * d.bell(-3.0, 3.0))
	a.brow_grey = grey.call(since - GREY_ELSEWHERE.y + GREY_ELSEWHERE.z * d.bell(-3.0, 3.0))


## Brown eyes of some kind, or those of another colour, as often as people of [param origin] have them.
static func _draw_eyes(a: CharacterAppearance, origin: int, d: Numbers) -> void:
	var group: int = mini(origin, FacePopulation.GROUPS.size() - 1)
	var pale: float = PALE_CHANCE[group]
	if origin == CharacterAppearance.ORIGIN_WHITE:
		pale = clampf(pale + (PALE_TONE - a.skin_tone) * PALE_PER_TONE, 0.0, 1.0)
	var is_pale: bool = d.chance(pale)
	var colour: String = EYES_PALE[d.pick(PALES_WORN)] if is_pale else EYES_BROWN[d.pick(BROWNS_WORN[group])]
	a.eye_colour = maxi((CharacterAppearance.catalogue()["eye_colours"] as Array).find(colour), 0)


## A head of hair drawn from the families real people of this sex and age wear (hair_stats.json): one family by how often
## it is worn, its settings around its typical cut, its parting and tie as often as they come. A man's baldness and
## receding hairline with age, as often as in the photos.
static func _draw_hair(a: CharacterAppearance, origin: int, d: Numbers) -> void:
	var worn: Dictionary = CharacterAppearance.hair_stats()
	a.hair = 1
	if worn.is_empty():
		return
	var band: int = _age_band(a.years())
	var by_age: Array = worn["hair"]["female" if a.is_female() else "male"]
	while band > 0 and (by_age[band] as Array).is_empty():
		band -= 1  # too few photos at this age to tell any family: the nearest age's
	var families: Array = by_age[band]
	var family: Dictionary = families[d.pick(families.map(func(f: Dictionary) -> float: return f["weight"]))]
	var fields: Array = worn["fields"]
	var cut := HairCut.new()
	for k in fields.size():
		cut.set(fields[k], clampf(float(family["cut"][k]) + d.bell(-1.5, 1.5) * float(family["spread"][k]), 0.0, 1.0))
	cut.crown_bald = 0.0  # no photo from the front shows the crown: who loses it is _draw_baldness's
	cut.tie = d.pick(family["tie"])
	# A crest goes with a tie: the statistics' crest is the label of a few bun renders (in every family it comes as often as
	# the bun), and no photo matched a crest worn loose. Drawn apart from the tie, one random head in fourteen wore a long
	# mohawk, hair standing a hand high all round. Worn loose, another of the family's partings.
	var parts: Array = (family["part"] as Array).duplicate()
	if cut.tie == HairCut.Tie.LOOSE:
		parts[HairCut.Part.CREST] = 0.0
	cut.part = d.pick(parts, HairCut.Part.BACK)
	if origin == CharacterAppearance.ORIGIN_AFRICAN and d.chance(COILED_CHANCE):
		cut.curl = d.bell(0.75, 1.0)
	elif origin == CharacterAppearance.ORIGIN_EAST_ASIAN and d.chance(STRAIGHT_CHANCE):
		cut.curl = minf(cut.curl, d.bell(0.0, 0.15))
	cut.flyaways = d.unit() * 0.5 if d.chance(0.5) else 0.0  # loose hairs: photos cannot tell them
	_draw_fringe(cut, a, d)
	if not a.is_female():
		_draw_baldness(a, cut, (worn["beard"] as Dictionary).values()[_age_band(a.years())], _age_band(a.years()), d)
	a.cut = cut


## A fringe or none (FRINGE_WOMAN, FRINGE_MAN_YOUNG): the family's fringe is a mean over both.
static func _draw_fringe(cut: HairCut, a: CharacterAppearance, d: Numbers) -> void:
	var female: bool = a.is_female()
	var worn: Vector2 = FRINGE_WOMAN if female \
			else FRINGE_MAN_YOUNG.lerp(FRINGE_MAN_OLDER, smoothstep(FRINGE_AGES.x, FRINGE_AGES.y, a.years()))
	var shows: bool = cut.tie == HairCut.Tie.LOOSE and cut.part < HairCut.Part.BACK
	if not shows or not d.chance(cut.fringe * worn.x):
		cut.fringe = 0.0
		return
	var span: Vector2 = FRINGE_PARTIAL_WOMAN if female else FRINGE_PARTIAL
	if d.chance(worn.y):
		span = FRINGE_FULL_WOMAN if female else FRINGE_FULL
	cut.fringe = lerpf(span.x, span.y, d.unit())
	# A parting throws a fringe aside with the rest of the hair, when it is long enough: short under a parting, it was a patch
	# of cropped hair stuck on top of the forehead.
	if cut.part != HairCut.Part.CROWN and cut.fringe <= FRINGE_PARTIAL.y and cut.top_length() < HairCut.CURTAIN_LENGTH.y:
		cut.fringe = 0.0


## A bald man's hair, or a balding one's, as often as men of age band [param band] have it ([param rates], hair_stats.json).
## What a bald man has left he shaves, or clips to the skin, the more so the younger; else he keeps it short and flat over
## the ears (BALD_SHAVEN, BALD_CLIPPED). Drawn like any other hair of his age, young bald men wore tufts beside a bare dome.
static func _draw_baldness(a: CharacterAppearance, cut: HairCut, rates: Dictionary, band: int, d: Numbers) -> void:
	match d.pick([rates["bald"], rates["balding"], 1.0 - float(rates["bald"]) - float(rates["balding"])]):
		0:
			cut.low_line = 0.0  # a receding line is not a low one
			cut.fringe = 0.0
			cut.recession = d.bell(0.8, 1.0)
			cut.crown_bald = d.bell(0.65, 1.0)
			cut.sides = d.bell(0.85, 1.0)
			var kept: int = d.pick([BALD_SHAVEN[band], (1.0 - BALD_SHAVEN[band]) * BALD_CLIPPED[band],
					(1.0 - BALD_SHAVEN[band]) * (1.0 - BALD_CLIPPED[band])])
			if kept == 2:
				cut.length = minf(cut.length, d.bell(0.06, 0.2))
				cut.volume = minf(cut.volume, 0.1)
				return
			a.hair = mini(a.hair, kept)  # (0: none at all)
			cut.length = d.unit() * BALD_CLIPPED_LENGTH
			cut.volume = 0.0
			cut.density = minf(cut.density, 0.3)
		1:
			cut.recession = maxf(cut.recession, d.bell(0.3, 0.8))
			cut.crown_bald = d.bell(0.0, 0.5)
			cut.low_line = 0.0


## A beard as often as men of this age wear one (hair_stats.json): full, a moustache alone, stubble, or none.
static func _draw_beard(a: CharacterAppearance, d: Numbers) -> void:
	var worn: Dictionary = CharacterAppearance.hair_stats()
	if a.is_female() or worn.is_empty():
		return
	var rates: Dictionary = (worn["beard"] as Dictionary).values()[_age_band(a.years())]
	var shaven: float = 1.0 - float(rates["beard"]) - float(rates["moustache_only"]) - float(rates["stubble"])
	var style: String = ["full", "moustache", "stubble", ""][d.pick([rates["beard"], rates["moustache_only"], rates["stubble"], shaven])]
	if style == "":
		return
	a.beard = CharacterAppearance.slot_of("beard", style)
	a.beard_cut = BeardCut.preset(style)
	match style:
		"full":
			a.beard_cut.length = d.bell(0.15, 0.6)
			a.beard_cut.neck = d.bell(0.0, 1.0)
			a.beard_cut.cheeks = d.bell(0.5, 1.0)
		"moustache":
			a.beard_cut.length = d.bell(0.15, 0.4)
		"stubble":
			a.beard_cut.density = d.bell(0.25, 0.7)


## Eyebrows as people of this sex, age and origin have them (hair_stats.json "brows": the catalogue's styles as often as
## photos show each), of the hair's colour, or darker than fair hair, and as full and as thick as theirs.
static func _draw_brows(a: CharacterAppearance, origin: int, d: Numbers) -> void:
	var brows: Dictionary = CharacterAppearance.hair_stats().get("brows", {})
	if brows.is_empty():
		a.eyebrows = d.one_of(CharacterAppearance.choice_count("eyebrows"))
	else:
		var of_sex: Dictionary = brows["female" if a.is_female() else "male"]
		var weights: Array = (of_sex["by_age"][_age_band(a.years())] as Array).duplicate()
		var often: Array = of_sex["by_origin"][FacePopulation.GROUPS[mini(origin, FacePopulation.GROUPS.size() - 1)]]
		for k in weights.size():
			weights[k] *= float(often[k])
		a.eyebrows = d.pick(weights)
	if a.hair_eumelanin < FAIR_HAIR and a.hair_grey < 0.3 and d.chance(DARKER_BROWS_CHANCE):
		var of_hair: int = roundi(1.0 + (CharacterAppearance.BROW_SHADES - 1) * a.hair_eumelanin)
		a.brow_shade = mini(of_hair + DARKER_BROWS_BY, CharacterAppearance.BROW_SHADES)
	var usual: Array[Vector4] = BROWS_WOMAN if a.is_female() else BROWS_MAN
	var fuller: float = d.normal()
	var thicker: float = BROWS_TOGETHER * fuller + sqrt(1.0 - BROWS_TOGETHER * BROWS_TOGETHER) * d.normal()
	a.brow_density = clampf(_at_years(usual[0], a.years()) + BROWS_SPREAD.x * fuller, BROWS_LEAST, 1.0)
	a.brow_thickness = clampf(_at_years(usual[1], a.years()) + BROWS_SPREAD.y * thicker, 0.0, 1.0)
	var lie: Array[Vector4] = BROWS_LIE_WOMAN if a.is_female() else BROWS_LIE_MAN
	var higher: Array[float] = BROWS_HIGHER_WOMAN if a.is_female() else BROWS_HIGHER_MAN
	var tilted: float = 0.0
	var worn := PackedFloat32Array()
	for j in PhotoBrows.SLIDERS.size():
		var apart: float = d.normal()
		if j == 1:
			tilted = apart
		elif j == 2:
			apart = TILTED_AND_ARCHED * tilted + sqrt(1.0 - TILTED_AND_ARCHED * TILTED_AND_ARCHED) * apart
		var weight: float = _at_years(lie[j], a.years()) + BROWS_LIE_SPREAD[j] * apart
		if j == 0:
			weight += higher[mini(origin, FacePopulation.GROUPS.size() - 1)]
		var reach: float = CharacterAppearance.slider_range(PhotoBrows.SLIDERS[j])
		worn.append(clampf(weight, -reach, reach))
	var kept: float = _brows_kept(worn)
	for j in PhotoBrows.SLIDERS.size():
		var reach: float = CharacterAppearance.slider_range(PhotoBrows.SLIDERS[j])
		a.modifiers[CharacterAppearance.modifier_id(PhotoBrows.SLIDERS[j])] = worn[j] * kept / reach


## The share of [param worn] (PhotoBrows.SLIDERS' weights) that keeps the whole line of a brow within BROWS_LOWEST and BROWS_HIGHEST.
static func _brows_kept(worn: PackedFloat32Array) -> float:
	var out: float = 1.0
	for k in BROWS_LOWEST.size():
		var moved: float = 0.0
		for j in worn.size():
			moved += worn[j] * float(PhotoBrows.SLIDER_MOVES[j][k])
		if moved < BROWS_LOWEST[k]:
			out = minf(out, BROWS_LOWEST[k] / moved)
		elif moved > BROWS_HIGHEST[k]:
			out = minf(out, BROWS_HIGHEST[k] / moved)
	return out


## What of [param usual] (at BROWS_AT) somebody of [param years] has.
static func _at_years(usual: Vector4, years: float) -> float:
	var i: int = 0 if years < BROWS_AT.y else 1 if years < BROWS_AT.z else 2
	return lerpf(usual[i], usual[i + 1], clampf(inverse_lerp(BROWS_AT[i], BROWS_AT[i + 1], years), 0.0, 1.0))


## Bare lips, or a colour worn on them (LIPS_WORN).
static func _draw_lips(a: CharacterAppearance, d: Numbers) -> void:
	if not a.is_female():
		return
	var at: float = clampf(inverse_lerp(LIPS_WORN[0], LIPS_WORN[1], a.years()), 0.0, 1.0)
	if not d.chance(lerpf(LIPS_WORN[2], LIPS_WORN[3], at)):
		return
	var dark: float = clampf(inverse_lerp(0.3, 0.7, a.skin_tone), 0.0, 1.0)
	var often: Array = []
	for k in LIPS_FAIR.size():
		often.append(lerpf(LIPS_FAIR[k], LIPS_DARK[k], dark))
	a.lip_colour = 1 + d.pick(often)


## Bare eyes, or a mascara and what the photos of made-up women have with it (EYES_WORN). Men wear none.
static func _draw_eye_makeup(a: CharacterAppearance, d: Numbers) -> void:
	if not a.is_female():
		return
	var at: float = clampf(inverse_lerp(EYES_WORN[0], EYES_WORN[1], a.years()), 0.0, 1.0)
	var painted: int = 1 if a.lip_colour > 0 else 0
	if not d.chance(lerpf(EYES_WORN[2][painted], EYES_WORN[3][painted], at)):
		return
	a.eyelashes = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	var older: float = clampf(inverse_lerp(LINED_YEARS.x, LINED_YEARS.y, a.years()), 0.0, 1.0)
	var lined: Array = []
	for k in CharacterAppearance.LINER_NAMES.size():
		lined.append(lerpf(LINED[0][k], LINED[1][k], older))
	a.eye_liner = d.pick(lined)
	a.eye_under = d.pick(UNDER_LINED[a.eye_liner])
	var shade: int = d.pick(SHADED[a.eye_liner])
	if shade > 0:
		a.eye_shadow = clampi(roundi(SHADES[shade] + SHADE_SPREAD * d.normal()), 1, CharacterAppearance.EYE_SHADOW_MOST)
		a.shadow_colour = d.pick(SHADOWS_WORN)


## The foundation and the blusher that go with made-up eyes and painted lips, more or less of each.
static func _draw_skin_makeup(a: CharacterAppearance, d: Numbers) -> void:
	var mascara: bool = a.eyelashes == CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	var usual: Vector2 = PhotoMakeup.skin_with(mascara, a.lip_colour > 0, a.years())
	a.foundation = clampf(usual.x * (1.0 + SKIN_MAKEUP_SPREAD * d.normal()), 0.0, 1.0)
	a.blush = clampf(usual.y * (1.0 + SKIN_MAKEUP_SPREAD * d.normal()), 0.0, 1.0)


## A face of their own, drawn whole (FacePopulation).
static func _draw_face(a: CharacterAppearance, d: Numbers) -> void:
	var face: Dictionary = FacePopulation.face(a.origins, a.macros["gender"], a.years(), d.normal)
	for key: String in face:
		a.modifiers[CharacterAppearance.modifier_id(key)] = face[key]


## The dimple of a chin, on who has one: its shape and its place are the skin's seed's.
static func _draw_chin(a: CharacterAppearance, d: Numbers) -> void:
	if d.chance(DIMPLED_CHIN.x if a.is_female() else DIMPLED_CHIN.y):
		a.modifiers[CharacterAppearance.modifier_id(CharacterAppearance.CHIN_CLEFT)] = lerpf(DIMPLED_DEEP.x, DIMPLED_DEEP.y,
				pow(d.unit(), DIMPLED_DEEP.z))


static func _draw_ears(a: CharacterAppearance, d: Numbers) -> void:
	for key in EAR_KEYS:
		a.modifiers[CharacterAppearance.modifier_id(key)] = minf(absf(d.normal()) * EARS_SPREAD, EARS_LIMIT)


## A few of the body's sliders.
static func _draw_body(a: CharacterAppearance, d: Numbers) -> void:
	var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
	if _body_sliders.is_empty():
		for id in sliders.size():
			if not String(sliders[id]["key"]) in LEFT_ALONE and not CharacterAppearance.FACE_TABS.has(sliders[id]["tab"]):
				_body_sliders.append(id)
	for _slider in BODY_SLIDERS.x + d.one_of(BODY_SLIDERS.y - BODY_SLIDERS.x + 1):
		var id: int = _body_sliders[d.one_of(_body_sliders.size())]
		var v: float = d.bell(-BODY_REACH, BODY_REACH)
		a.modifiers[id] = absf(v) if sliders[id]["unipolar"] else v


## The skin: freckles on fair skin, mostly with red hair; lines and shadows that come with age; what a skin lived through.
static func _draw_skin(a: CharacterAppearance, d: Numbers) -> void:
	var fair: float = clampf(1.0 - a.skin_tone / 0.35, 0.0, 1.0)
	var years: float = a.years()
	a.freckles = d.bell(0.2, 0.9) if d.chance(fair * (0.75 if a.hair_pheomelanin > 0.4 else 0.25)) else 0.0
	a.moles = d.bell(0.0, 0.7)
	a.wrinkles = clampf(CharacterAppearance.wrinkles_at(years) + d.bell(-0.15, 0.15), 0.0, 1.0)
	a.redness = d.bell(0.0, 0.75) * (1.0 - a.skin_tone * 0.6)
	a.eye_bags = clampf(CharacterAppearance.eye_bags_at(years) + d.bell(-0.15, 0.25), 0.0, 1.0)
	a.unevenness = d.bell(0.1, 0.6)
	a.dimples = d.bell(0.4, 1.0) if d.chance(DIMPLE_CHANCE) else 0.0
	var man: float = 1.0 if a.is_female() else MANS
	a.blemishes = _flaw(SPOTS, years, 1.0, d)
	a.vessels = _flaw(VESSELS, years, fair, d)
	a.scars = _flaw(SCARS, years, man, d)
	a.pores = _flaw(PORES, years, man, d)


## One of the skin's flaws ([param flaw]: SPOTS...) at [param years], as often as said there times [param often]: 0 or how
## much of it shows.
static func _flaw(flaw: Array, years: float, often: float, d: Numbers) -> float:
	var share: float = remap(clampf(years, flaw[0], flaw[1]), flaw[0], flaw[1], flaw[2], flaw[3])
	var shown: float = d.bell(flaw[4], flaw[5])
	return shown if d.chance(share * often) else 0.0


## Which of hair_stats.json's age bands [param years] falls in.
static func _age_band(years: float) -> int:
	var bands: Array = CharacterAppearance.hair_stats()["age_bands"]
	var band: int = 0
	while band < bands.size() - 1 and years >= float(bands[band][1]):
		band += 1
	return band


## A plausible outfit for [param gender] ("male" / "female"), the same for the same seed: [[position, 0]...].
## Drawn place after place (GARMENT_PLACES), among the garments that suit the gender and go with those already drawn
## (GarmentRules).
static func garments(seed_value: int, gender: String) -> Array:
	var d := Numbers.new(seed_value, "garments")
	var entries: Array = CharacterAppearance.garment_entries()
	var worn: Array = []
	var out: Array = []
	for place: Array in GARMENT_PLACES:
		var zone: Dictionary = {"zones": [place[0]]}
		if not d.chance(place[2]):
			continue
		if place[3] and worn.any(func(w: Dictionary) -> bool: return GarmentRules.overlap(w, zone)):
			continue
		var fits: Array[int] = []
		for i in entries.size():
			var e: Dictionary = entries[i]
			if String(e["id"]) == "none" or not (place[1] as Array).has(int(e.get("layer", 1))):
				continue
			if e.get("gender", "any") != gender and e.get("gender", "any") != "any":
				continue
			if not GarmentRules.overlap(e, zone):
				continue
			if worn.all(func(w: Dictionary) -> bool: return GarmentRules.conflict(w, e) == ""):
				fits.append(i)
		if fits.is_empty():
			continue
		var pick: int = fits[d.one_of(fits.size())]
		worn.append(entries[pick])
		out.append([pick, 0])
	return out
