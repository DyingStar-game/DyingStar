class_name HumanMacros
extends RefCounted

## Which targets a body's macro sliders turn on, and how strongly.
##
## The Vitruvian body has one shape key per trait, each simply weighted (MakeHuman, the first base, mixed
## hundreds of level combinations):
##
##   gender   0 = woman .. 0.5 = the neutral body .. 1 = man     -> Gender_Female / Gender_Male
##   age      0 = 18 years .. 1 = 90 years                        -> AGE_BODY, AGE_FACES, AGE_FEATURES, from 30 years on
##   origins  one weight per origin shape (HumanBank.macro_config "origins"), their sum kept <= 1
##   height   0..1 = MIN_HEIGHT_M..MAX_HEIGHT_M standing (height_m()), soles to crown: HumanBuilder scales the
##            whole body, once its other sliders have shaped it, to that height -- not a target
##
## The other body and face sliders are catalogue sliders, one shape key each (CharacterAppearance).

const MACROS: Array[String] = ["gender", "age", "height"]
## Default slider values: the neutral adult.
const DEFAULTS: Dictionary = {"gender": 0.5, "age": 0.1, "height": 0.5}
const MIN_YEARS: float = 18.0
const MAX_YEARS: float = 90.0
## Age (years) at which the old-age shape starts, and at which it is complete.
const OLD_FROM_YEARS: float = 30.0
const OLD_AT_YEARS: float = 85.0
## The shortest and tallest a character stands (m, soles to crown; ADR 0031): what is sized for a person
## in the world is sized for that range. The other sliders change the body's proportions, never this.
const MIN_HEIGHT_M: float = 1.6
const MAX_HEIGHT_M: float = 1.9
## Height of the base body, no slider moved (m, measured on the bank: HumanBuilder.body_height).
const BASE_HEIGHT_M: float = 1.744
## The base body's scale at height 0 and 1: what a proportion of it (its eye, say) spans across characters.
const MIN_STATURE: float = MIN_HEIGHT_M / BASE_HEIGHT_M
const MAX_STATURE: float = MAX_HEIGHT_M / BASE_HEIGHT_M


## What an origin does to a face, beyond the base model's own origin key -- which is timid (2 to 6 mm at
## most, and seven of the twelve are neighbours): per origin, feature sliders (the catalogue's shape keys)
## and how far each is pushed at full weight. Weights go past a slider's own +-1: a face must say where
## it comes from at a glance. Tendencies of a population, not a rule -- a person's own sliders add to them.
## Except the nose's bridge and the eyelids, kept within their sliders' travel: rated by eye (200 random faces,
## 2026-11-16), pushed past it the bridge sank into a groove between the eyes (African, East Asian: 37-47 % of those
## faces rejected for it) or ran out of the forehead like a beak (Middle Eastern: 42 %), the East Asian lids folded
## shut -- where European and Hispanic faces, within it, had none.
## The lips of the origins no photo set calibrates (Hispanic, Middle Eastern, the South Asian ones) were guesses, at 0.5
## to 1.5: measured as REST_FEATURES was, their plain faces' lips were 1.2 to 2.8 sd thicker than FFHQ's (the
## European's, calibrated, 0) -- a pout on every face. Hence about half.
## The East Asian cheekbone too (2026-12-11): at 1.8, the upper cheek at 1.3, it stood out as a shelf, a hard edge across
## the cheek under the eye.
## The European mouth and nose are measured (MediaPipe, 80 random European faces against 2 236 frontal neutral adults
## of FFHQ, 2026-11-20): a narrow pinched nose (-2 sd), a narrow mouth (-1.1 sd women, -1.8 men) with a thin
## lower lip, pursed (lips rolled in on a quarter of the faces, 5 % of photos) -- no other origin was. Hence an
## open aperture, fuller lips and a wider mouth.
## The African mouth and the East Asian eyes, measured the same way (2026-11-21: 200 random faces of each against
## FFHQ's frontal neutral photos of that origin, 47-165 per sex, beside the European faces' own gap): the African
## mouth was 1.2-2.2 sd too wide and its lips 1.6-2.1 sd too thick (the lengthened mouth, lips at 1.8), the East Asian
## eyes 1.4 sd too narrow and 2 sd too closed (Eye_Size at -0.6). Hence a mouth of its own length, lips at 0.8, and
## eyes of their own size -- the width made up, half the opening: no shape key opens the lids alone.
const ORIGIN_FEATURES: Dictionary = {
	"Race_African": {
		"Nose_NasalBone_AnteriorNasalAperature": 1.9, "Nose_BridgeProminence": -0.8, "Nose_NasalBone": -0.6,
		"Nose_Potrusion": -1.0, "Nose_Tip_Potrusion": -0.6, "Mouth_Lips_Height": 0.8, "Mouth_Lips_UpperLipDepth": 1.2,
		"Mouth_Lips_BottomLipDepth": 1.3, "Face_Maxilla": 1.1, "Face_Zygomatic_Bone": 0.5,
		"Face_FrontalBone_BrowRidge": -0.4, "Head_BackScalpPotrusion": 0.5, "Head_SideScalpPotrusion": -0.3,
		"Chin_Portrusion": -0.5,
	},
	"Race_EastAsian": {
		"Nose_BridgeProminence": -0.9, "Nose_NasalBone": -0.7, "Nose_Potrusion": -1.2, "Nose_Tip_Potrusion": -0.6,
		"Nose_NasalBone_AnteriorNasalAperature": 0.7, "Face_Zygomatic_Bone": 1.0, "Cheeks_UpperCheek_Bone": 0.8,
		"Face_EyeSocket_Potrusion": 1.2, "Eyes_EyelidsAngle": 0.8, "Eyes_EyelidsCrease": -1.0,
		"Face_FrontalBone_BrowRidge": -1.2, "Head_SideScalpPotrusion": 0.6, "Head_BackScalpPotrusion": -0.6,
		"Face_Maxilla": -0.3, "Mouth_Lips_Height": 0.4, "Jaw_Mandible_GonialAngle": 0.4,
	},
	"Race_White": {
		"Nose_BridgeProminence": 1.2, "Nose_NasalBone": 0.9, "Nose_Potrusion": 1.2, "Nose_Tip_Potrusion": 0.5,
		"Mouth_Lips_Height": 0.4, "Mouth_Lips_Length": 0.8, "Face_FrontalBone_BrowRidge": 0.6,
		"Face_Zygomatic_Bone": -0.5, "Face_Maxilla": -0.6, "Chin_Portrusion": 0.6, "Face_EyeSocket_Potrusion": -0.5,
	},
	"Race_Hispanic": {
		"Nose_BridgeProminence": 0.3, "Nose_NasalBone_AnteriorNasalAperature": 0.9, "Face_Zygomatic_Bone": 1.0,
		"Cheeks_UpperCheek_Bone": 0.6, "Mouth_Lips_Height": 0.4, "Face_FrontalBone_BrowRidge": 0.3,
		"Head_SideScalpPotrusion": 0.4, "Eyes_EyelidsAngle": 0.5, "Nose_Potrusion": -0.3,
	},
	"Race_MiddleEastern": {
		"Nose_BridgeProminence": 1.0, "Nose_NasalBone": 0.8, "Nose_NoseHeight": 0.5, "Nose_NasalAngle": 0.8,
		"Nose_Potrusion": 1.0, "Face_FrontalBone_BrowRidge": 0.9, "Mouth_Lips_Height": 0.3, "Chin_Portrusion": 0.3,
		"Eye_Size": 0.4, "Face_Zygomatic_Bone": -0.2,
	},
	"Race_Bengali": {
		"Nose_BridgeProminence": 0.5, "Nose_NasalBone_AnteriorNasalAperature": 0.5, "Mouth_Lips_Height": 0.5,
		"Eye_Size": 0.6, "Jaw_Mandible": -0.5, "Head_SideScalpPotrusion": 0.4, "Chin_Portrusion": -0.3,
	},
	"Race_Tamil": {
		"Nose_BridgeProminence": 0.3, "Nose_NasalBone_AnteriorNasalAperature": 1.2, "Mouth_Lips_Height": 0.6,
		"Mouth_Lips_BottomLipDepth": 0.3, "Face_Maxilla": 0.5, "Eye_Size": 0.6, "Jaw_Mandible": -0.4,
	},
	"Race_Punjabi": {
		"Nose_BridgeProminence": 1.0, "Nose_NasalBone": 0.8, "Nose_NoseHeight": 0.3, "Face_FrontalBone_BrowRidge": 0.6,
		"Mouth_Lips_Height": 0.4, "Eye_Size": 0.4, "Chin_Portrusion": 0.3,
	},
	"Race_Marathi": {
		"Nose_BridgeProminence": 0.7, "Nose_NasalBone_AnteriorNasalAperature": 0.4, "Mouth_Lips_Height": 0.45,
		"Eye_Size": 0.5, "Jaw_Mandible": -0.4, "Face_Zygomatic_Bone": -0.2,
	},
	"Race_Telegu": {
		"Nose_BridgeProminence": 0.4, "Nose_NasalBone_AnteriorNasalAperature": 0.8, "Mouth_Lips_Height": 0.55,
		"Face_Zygomatic_Bone": 0.4, "Eye_Size": 0.5, "Jaw_Mandible": -0.3,
	},
	"Race_Sinhalese": {
		"Nose_BridgeProminence": 0.5, "Nose_NasalBone_AnteriorNasalAperature": 0.6, "Mouth_Lips_Height": 0.6,
		"Eye_Size": 0.8, "Jaw_Mandible": -0.5, "Chin_Portrusion": -0.2,
	},
	"Race_Kannada": {
		"Nose_BridgeProminence": 0.8, "Nose_NasalBone_AnteriorNasalAperature": 0.5, "Mouth_Lips_Height": 0.5,
		"Eye_Size": 0.5, "Chin_Portrusion": 0.3, "Face_Zygomatic_Bone": 0.2,
	},
}
## Scales every weight of ORIGIN_FEATURES: 0 = the base model's origin keys alone, higher = stronger types.
const ORIGIN_FEATURE_GAIN: float = 1.0


## How far every face's upper lids come down at rest (the blink's own shapes, 0 = the base model's eyes, 1 = shut),
## and how much further at full old age. The base model stares: its whole iris shows, where a face at rest hides the
## top of it under the lid -- more with age, as the lid's skin slackens.
const REST_LIDS: float = 0.1
const OLD_LIDS: float = 0.12
## What every face is given at rest besides, whatever its sliders: the base model's own expression taken off, and its
## nose opened. Measured (MediaPipe, 2026-12-11) on the 24 plain faces -- each origin, a man and a woman -- and 60
## random ones, framed as photos are, against FFHQ's 5 195 frontal neutral adults, in their standard deviations: the
## mouth's corners hung 1.0 below its line (a sad mouth), the brows' inner ends stood 1.3 above their outer ends (a
## worried brow), and the nose was 1.0 to 1.7 too narrow in every origin but the African, whose own widening is that
## much less. Each is brought a third to a half of the way: past it the brows turn stern and the mouth smirks (its
## corners lifted by the frown's shape taken backwards, at 0.5 the cheeks bunched over them on random faces).
const REST_FEATURES: Dictionary = {
	"FACS_Frown_Left": -0.35, "FACS_Frown_Right": -0.35, "Eyes_EyebrowsAngle": 0.5, "Nose_NasalBone_AnteriorNasalAperature": 0.5,
}
## What surrounds real eyes -- the lids' edges and fold, the orbit, the inner corner -- a woman's and a man's, in place of
## the base model's, and what a sex's forehead has that the shapes of whole heads miss (keys.py's foreheads()): every face takes them, by
## its sex (tools/character/real_heads: the mean of 256 heads filmed in 3D).
const EYE_SHAPES: Array[String] = ["Eyes_Real_Female", "Eyes_Real_Male"]
## What full old age (OLD_AT_YEARS) does to a face, a woman's and a man's: how those same heads differ with their years,
## carried on past the eldest of them (55 years for most) as straight as it goes.
const AGE_FACES: Array[String] = ["Age_Face_Female", "Age_Face_Male"]
## A woman's face changes fastest between these ages (x to y, years): WOMAN_TURN_YEARS of ageing are added to its shape over them. The
## 256 heads cannot show it, six of their women being over 55. Among 88 people of 26 to 90 years, women's faces changed about twice as
## fast as men's, and up to three times as fast from 50 to 60 (Windhager and others 2019, https://doi.org/10.1002/ajpa.23878). Without
## it, the characters made from photos of women past 50 were read as years younger than the photos.
const WOMAN_TURN := Vector2(45.0, 60.0)
const WOMAN_TURN_YEARS: float = 15.0
## What it does to the body and the neck: the base model's own old-age key, its face taken out.
const AGE_BODY: String = "Age_Body"
## AGE_BODY's weight at OLD_AT_YEARS, for a man and for a woman: half for her, whose neck and shoulders the key, an old
## man's, turned into his.
const OLD_SHAPE_GAIN: float = 1.15
const OLD_SHAPE_GAIN_FEMALE: float = 0.5
## What age does to a face that those heads do not tell, too few of them being old, or hidden by hair: feature shapes (the
## catalogue's sliders) and how far each is pushed at full old age -- bags under the eyes, a nose whose tip drops, the ears
## that never stop growing. Set on what age does to FFHQ's 5 195 frontal neutral adults, by sex, from 22-38 years to 40-54,
## 55-69 and over (MediaPipe, plain faces of ours -- each origin, a man and a woman, at 30, 47, 62 and 77). A person's own
## sliders add to them.
const AGE_FEATURES: Dictionary = {
	"Eyes_EyeBagsProminence": 0.6, "Eyes_EyeBagsSize": 0.3, "Nose_NasalAngle": 0.5, "Nose_NoseHeight": 0.13,
	"Ear_Length": 0.7, "Ears_Lobe": 0.5,
}
## What a man's face is given besides at full old age: AGE_FACES widens his mouth, thins his lips and closes his eyes more
## than the photos show.
const AGE_FEATURES_MALE: Dictionary = {
	"Mouth_Lips_Length": -0.5, "Mouth_Lips_Height": 0.35, "Eyes_EyelidsOpening": 0.7,
}
## The lids' shapes REST_LIDS and OLD_LIDS weigh: a blink's (HumanBuilder.LIFE_SHAPES), so that a blink over them still
## ends shut (FaceLife closes what is left).
const LID_KEYS: Array[String] = ["FACS_Eyes_Closed_Left", "FACS_Eyes_Closed_Right"]
## The neck's own shapes (tools/character/human_bank/neck_keys.py), which no slider moves -- the base body's is a smooth
## tube: how much of each everyone has (x), how much more a man has (y) and full old age gives (z).
const NECK_SHAPES: Dictionary = {
	"Neck_Tendon_Left": Vector3(0.7, 0.3, 0.45), "Neck_Tendon_Right": Vector3(0.7, 0.3, 0.45),
	"Neck_Hollow": Vector3(0.8, 0.0, 0.3), "Neck_Larynx": Vector3(0.12, 0.88, 0.0),
}
## What a fat body hides of them, and what a lean one shows more (share, at the slider's end).
const NECK_LOST_IN_FAT: float = 0.85
const NECK_SHOWN_LEAN: float = 0.4
## The slider that makes a face lopsided, and what one of its units does to the lids beyond its own shape (which
## leaves the eyes alike): one closes by that much of a blink, the other opens as much.
const ASYMMETRY_KEY: String = "Generic_Assymetry"
const ASYMMETRY_LIDS: float = 0.09


## Age in years of an age slider value.
static func years_of(age: float) -> float:
	return lerpf(MIN_YEARS, MAX_YEARS, clampf(age, 0.0, 1.0))


## The age slider value of an age in years.
static func age_of(years: float) -> float:
	return clampf(inverse_lerp(MIN_YEARS, MAX_YEARS, years), 0.0, 1.0)


## How old-aged a body is, 0 (OLD_FROM_YEARS and younger) .. 1 (OLD_AT_YEARS), from its macro sliders.
static func old_of(macros: Dictionary) -> float:
	var years: float = years_of(float(macros.get("age", DEFAULTS["age"])))
	return clampf(inverse_lerp(OLD_FROM_YEARS, OLD_AT_YEARS, years), 0.0, 1.0)


## How aged the shape of a woman's face is: old_of(), and what WOMAN_TURN adds to it.
static func old_woman_of(macros: Dictionary) -> float:
	var years: float = years_of(float(macros.get("age", DEFAULTS["age"])))
	var turned: float = clampf(inverse_lerp(WOMAN_TURN.x, WOMAN_TURN.y, years), 0.0, 1.0)
	return old_of(macros) + turned * WOMAN_TURN_YEARS / (OLD_AT_YEARS - OLD_FROM_YEARS)


## How closed a face's lids are at rest, 0..1 of a blink, from its macro sliders.
static func lids_at_rest(macros: Dictionary) -> float:
	return REST_LIDS + OLD_LIDS * old_of(macros)


## Standing height (m) of a height slider value; a saved value off the slider stays in the range.
static func height_m(height: float) -> float:
	return lerpf(MIN_HEIGHT_M, MAX_HEIGHT_M, clampf(height, 0.0, 1.0))


## [[target key, weight]] for the macro sliders (missing ones take DEFAULTS) and the origin weights (in
## the order of config["origins"]).
static func target_stack(config: Dictionary, macros: Dictionary, origins: PackedFloat32Array) -> Array:
	var out: Array = []
	var gender: float = float(macros.get("gender", DEFAULTS["gender"]))
	var female: float = clampf(1.0 - 2.0 * gender, 0.0, 1.0)
	var male: float = clampf(2.0 * gender - 1.0, 0.0, 1.0)
	if female > 0.0:
		out.append([String(config["female"]), female])
	if male > 0.0:
		out.append([String(config["male"]), male])
	var man: float = clampf(gender, 0.0, 1.0)
	out.append([EYE_SHAPES[0], 1.0 - man])
	out.append([EYE_SHAPES[1], man])
	var old: float = old_of(macros)
	if old > 0.0:
		out.append([AGE_BODY, old * lerpf(OLD_SHAPE_GAIN, OLD_SHAPE_GAIN_FEMALE, female)])
		out.append([AGE_FACES[0], old_woman_of(macros) * (1.0 - man)])
		out.append([AGE_FACES[1], old * man])
		for key: String in AGE_FEATURES:
			out.append([key, AGE_FEATURES[key] * old])
		for key: String in AGE_FEATURES_MALE:
			out.append([key, AGE_FEATURES_MALE[key] * old * man])
	for key in LID_KEYS:
		out.append([key, lids_at_rest(macros)])
	for key: String in REST_FEATURES:
		out.append([key, REST_FEATURES[key]])
	var names: Array = config["origins"]
	var total: float = 0.0
	for w in origins:
		total += maxf(w, 0.0)
	var scale: float = 1.0 / total if total > 1.0 else 1.0
	for i in mini(names.size(), origins.size()):
		if origins[i] > 0.0:
			var w: float = origins[i] * scale
			out.append([String(names[i]), w])
			var features: Dictionary = ORIGIN_FEATURES.get(String(names[i]), {})
			for key: String in features:
				out.append([key, features[key] * w * ORIGIN_FEATURE_GAIN])
	return out


## [[target key, weight]] of the neck's shapes (NECK_SHAPES) for the macro sliders and how fat and how lean the body is.
static func neck_stack(macros: Dictionary, fat: float, lean: float) -> Array:
	var had := Vector3(1.0, clampf(2.0 * float(macros.get("gender", DEFAULTS["gender"])) - 1.0, 0.0, 1.0), old_of(macros))
	var shown: float = (1.0 - NECK_LOST_IN_FAT * clampf(fat, 0.0, 1.0)) * (1.0 + NECK_SHOWN_LEAN * clampf(lean, 0.0, 1.0))
	return NECK_SHAPES.keys().map(func(key: String) -> Array: return [key, (NECK_SHAPES[key] as Vector3).dot(had) * shown])


## [[target key, weight]] of what a lopsided face has beyond its slider's shape, for the slider's value (-1..1).
static func asymmetry_stack(amount: float) -> Array:
	return [[LID_KEYS[0], ASYMMETRY_LIDS * amount], [LID_KEYS[1], -ASYMMETRY_LIDS * amount]]
