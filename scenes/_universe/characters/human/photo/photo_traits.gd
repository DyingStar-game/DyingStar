class_name PhotoTraits
extends RefCounted

## Who a photo shows, as far as a character made from nothing needs it: a woman or a man, how old, of which origins, what
## colour of hair, bald or not, bearded or not. A character made from photos starts from this and from nothing else
## (blank()): until 2026-12-25 it started from the one open in the creator, and a man photographed came out over a
## woman's body, her origins, her lips and her moles.
##
## Read by a small network (face_traits.onnx: a MobileNetV3 run by FaceDetectNative.Traits) taught on FFHQ's adults and
## teenagers under films' and webcams' lights (tools/character/face_survey/look_train.py, which has its figures), and what
## settings of ours would draw them by the same one (PhotoLook). The player may put right what it misreads (PhotoDialog): told()
## takes their word over it.

## What Traits() gives, in order: who, then the seven origins FairFace tells apart, the hair's colours, the rest.
const MALE: int = 0
const AGE: int = 1
const GROUPS: int = 2
const HAIR: int = 9
const BALD: int = 15
const MOUSTACHE: int = 16
const BEARD: int = 17
const SIDEBURNS: int = 18
const LIPS: int = 19
const EYES: int = 20
const HAT: int = 21
const OUTPUTS: int = 22
## The hair's colours, in the network's order from HAIR on.
const HAIR_COLOURS: Array[StringName] = [&"black", &"brown", &"blond", &"grey", &"red", &"other"]
## The network's age is in units of this many years.
const AGE_UNIT: float = 50.0
## What each of the seven origins is of ours (CharacterAppearance.catalogue()["origins"]), in the network's order.
const ORIGINS_OF: Array[Dictionary] = [
	{"Race_White": 1.0},
	{"Race_African": 1.0},
	{"Race_Hispanic": 1.0},
	{"Race_EastAsian": 1.0},
	{"Race_EastAsian": 1.0},  # South-East Asian: no key of its own, this is the nearest
	{"Race_Punjabi": 0.25, "Race_Bengali": 0.15, "Race_Marathi": 0.15, "Race_Tamil": 0.15, "Race_Telegu": 0.1,
			"Race_Kannada": 0.1, "Race_Sinhalese": 0.1},
	{"Race_MiddleEastern": 1.0},
]
## An origin less likely than this is the network's doubt, not the face's.
const ORIGIN_FLOOR: float = 0.1
## The origins' weights together, on a look made from a photo.
const ORIGINS_WEIGHT: float = 0.9
## The gender macro of a woman and of a man made from a photo (as plainly one as random looks are), and their usual height's.
const WOMAN: float = 0.03
const MAN: float = 0.97
const WOMAN_HEIGHT: float = 0.4
const MAN_HEIGHT: float = 0.55
## What each wears to begin with (a catalogue's outfit).
const WOMAN_OUTFIT: String = "female_casual02"
const MAN_OUTFIT: String = "male_casual02"
## What years leave on a skin, which the photo's network does not tell, from none at AGED's x to all of it at its y: the lines and the
## shadows under the eyes of somebody that much older, a woman or a man; and on a man the wide pores, the broken vessels (on skin fairer
## than FAIR_SKIN) and the uneven tone random people have by the luck of the draw (RandomLook). Set on 31 women and 8 men of FFHQ of 42
## to 62 (2026-12-26), for as much texture as their photos' skin has (skin_texture_measure.py): without it a man's forehead had 0.88 of
## it at 1.3 to 2.5 mm and 0.68 at 2.5 to 5, his cheeks 0.92 and 0.60, and he was read 7 years younger than his photo; a woman's had
## 0.92 and 0.87, and her cheeks, often under a make-up on the photo, 1.25 and 1.20 already.
const AGED := Vector2(30.0, 50.0)
const WOMAN_LINES: float = 8.0
const MAN_LINES: float = 15.0
const MAN_PORES: float = 0.45
const MAN_VESSELS: float = 0.35
const MAN_UNEVENNESS: float = 0.6
const FAIR_SKIN: float = 0.35


## Who [param image] shows ([param detection]: FaceDetectNative.Detect's): { "male": 0..1, "years", "groups":
## PackedFloat32Array (the seven origins' odds, their sum 1), "hair": { HAIR_COLOURS: 0..1 }, "bald", "moustache", "beard",
## "sideburns", "lips" (lipstick), "eyes" (eye make-up), "hat": 0..1 each, "look": PhotoLook.of_outputs()' }; {} without a face or
## the network.
static func read(image: Image, detection: Dictionary, detector: Object) -> Dictionary:
	if detector == null or image == null or not detection.get("found", false) or not detector.has_method("Traits"):
		return {}
	return of_outputs(detector.call("Traits", image, detection["points"]))


## read()'s traits, of the network's outputs for a photo and for its mirror image, end to end ([param both], logits); {} for none.
static func of_outputs(both: PackedFloat32Array) -> Dictionary:
	var each: int = both.size() / 2
	if each < OUTPUTS:
		return {}
	var raw := PackedFloat32Array()
	for i in OUTPUTS:
		raw.append(0.5 * (both[i] + both[each + i]))
	var odds := func(i: int) -> float: return 1.0 / (1.0 + exp(-raw[i]))
	var groups := PackedFloat32Array()
	var most: float = -INF
	for g in ORIGINS_OF.size():
		most = maxf(most, raw[GROUPS + g])
	var total: float = 0.0
	for g in ORIGINS_OF.size():
		groups.append(exp(raw[GROUPS + g] - most))
		total += groups[g]
	for g in groups.size():
		groups[g] /= total
	var hair: Dictionary = {}
	for c in HAIR_COLOURS.size():
		hair[HAIR_COLOURS[c]] = odds.call(HAIR + c)
	return {
		"male": odds.call(MALE), "years": raw[AGE] * AGE_UNIT, "groups": groups, "hair": hair, "bald": odds.call(BALD),
		"moustache": odds.call(MOUSTACHE), "beard": odds.call(BEARD), "sideburns": odds.call(SIDEBURNS), "lips": odds.call(LIPS),
		"eyes": odds.call(EYES), "hat": odds.call(HAT),
		"look": PhotoLook.of_outputs(both.slice(OUTPUTS, each), both.slice(each + OUTPUTS)),
	}


## [param traits] with what the player says of themselves in [param said] in place of what was read: "female" (bool), "years".
static func told(traits: Dictionary, said: Dictionary) -> Dictionary:
	var out: Dictionary = traits.duplicate()
	if said.has("female"):
		out["male"] = 0.0 if bool(said["female"]) else 1.0
	if said.has("years"):
		out["years"] = float(said["years"])
	return out


static func is_female(traits: Dictionary) -> bool:
	return float(traits.get("male", 0.0)) < 0.5


## The age read, within what a character may have.
static func years(traits: Dictionary) -> float:
	return clampf(float(traits.get("years", 30.0)), HumanMacros.MIN_YEARS, HumanMacros.MAX_YEARS)


## Our twelve origins' weights (the catalogue's order) for the seven groups' odds [param groups]: all of them that are
## more than a doubt (ORIGIN_FLOOR), as much each as it is likely, ORIGINS_WEIGHT together.
static func origins(groups: PackedFloat32Array) -> PackedFloat32Array:
	var names: Array = CharacterAppearance.catalogue()["origins"]
	var out := PackedFloat32Array()
	out.resize(names.size())
	var total: float = 0.0
	for g in mini(groups.size(), ORIGINS_OF.size()):
		if groups[g] < ORIGIN_FLOOR:
			continue
		total += groups[g]
		for origin: String in ORIGINS_OF[g]:
			var at: int = names.find(origin)
			if at != -1:
				out[at] += groups[g] * float(ORIGINS_OF[g][origin])
	for i in out.size():
		out[i] = out[i] / total * ORIGINS_WEIGHT if total > 0.0 else 0.0
	return out


## A new character of [param traits] (read()'s) and nothing else: their sex, their age, their origins, a usual height, a
## plain body, a bare skin of those years, an outfit to begin with. What the photo tells of the rest is the caller's to set.
static func blank(traits: Dictionary) -> CharacterAppearance:
	var female: bool = is_female(traits)
	var out := CharacterAppearance.new()
	out.macros["gender"] = WOMAN if female else MAN
	out.macros["age"] = HumanMacros.age_of(years(traits))
	out.macros["height"] = WOMAN_HEIGHT if female else MAN_HEIGHT
	out.origins = origins(traits.get("groups", PackedFloat32Array()))
	out.skin_tone = out.origin_tone()
	out.skin_defaults()
	_show_years(out)
	for i: int in CharacterAppearance.outfit_garments(CharacterAppearance.slot_of("outfit", WOMAN_OUTFIT if female else MAN_OUTFIT)):
		out.garments.append([i, 0])
	out.canonicalise()
	return out


## Marks the skin of [param look] with its years, as most people's are (AGED).
static func _show_years(look: CharacterAppearance) -> void:
	var years: float = look.years()
	var aged: float = smoothstep(AGED.x, AGED.y, years)
	var lines_of: float = years + aged * (WOMAN_LINES if look.is_female() else MAN_LINES)
	look.wrinkles = CharacterAppearance.wrinkles_at(lines_of)
	look.eye_bags = CharacterAppearance.eye_bags_at(lines_of)
	if look.is_female():
		return
	look.pores = MAN_PORES * aged
	look.vessels = vessels_of(look)
	look.unevenness = lerpf(look.unevenness, MAN_UNEVENNESS, aged)


## The broken vessels the years of [param look] leave on a man's skin, the fairer the more (AGED).
static func vessels_of(look: CharacterAppearance) -> float:
	if look.is_female():
		return 0.0
	return MAN_VESSELS * smoothstep(AGED.x, AGED.y, look.years()) * clampf(1.0 - look.skin_tone / FAIR_SKIN, 0.0, 1.0)
