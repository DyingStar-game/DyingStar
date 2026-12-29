class_name PhotoLook
extends RefCounted

## What settings of ours would draw the person a photo shows -- the haircut, the beard, the colours -- as the photo's network reads
## them (FaceDetectNative.Traits, whose first outputs are PhotoTraits').
##
## It learnt them on 30 000 pictures of our own characters, whose every setting is known (tools/character/face_survey/look_views.gd),
## and at the same time who people are on 33 000 photos, made not to tell the ones from the others (look_train.py): what it learnt
## on the drawn ones holds on the photographed. On 26 photos it never saw, against what an eye tells of them (2026-12-25): the hair's
## length off by a factor 1.30 where the measures of its silhouette (PhotoHair) were by 1.67, a parting that would do on 72 % for
## 39 %, a beard or none right on 96 % for 62 %, the hair's shade off by 0.10 for 0.19. A silhouette does not tell a short cut from a
## long one combed back, nor where the hair is parted; it tells better where the hair ends (PhotoHairFit takes both).

## Where each part starts among its outputs, past PhotoTraits', and how many there are.
const HAIR: int = 0
const CUT: int = 1
const PART: int = 11
const TIE: int = 18
const COLOURS_AT: int = 22
const BEARD: int = 33
const BEARD_CUT: int = 34
const BROWS: int = 41
const SHADE: int = 57
const TIED: int = 58
const OUTPUTS: int = 59
const PARTS: int = 7
const TIES: int = 4
const STYLES: int = 16
const CUT_SETTINGS: Array[StringName] = [&"length", &"sides", &"volume", &"curl", &"density", &"fringe", &"recession", &"crown_bald",
	&"low_line", &"flyaways"]
const COLOURS: Array[StringName] = [&"hair_eumelanin", &"hair_pheomelanin", &"hair_grey", &"skin_tone", &"skin_warmth", &"redness",
	&"brow_density", &"freckles", &"wrinkles", &"eye_bags", &"unevenness"]
const BEARD_SETTINGS: Array[StringName] = [&"moustache", &"chin", &"cheeks", &"neck", &"length", &"density", &"connect"]
## The skin's tone: so much for anyone, a share of what the network reads and a share of the usual one of the photo's origins (in
## PhotoTraits' order), weighed by their odds. On 228 people photographed under one set of lamps (Ava-256), whose tone their lightness
## tells, 0.094 off; it reads 0.08 too much, and by itself makes Indian people 0.06 too dark and white ones too fair by 0.04. (TONE_OVER:
## what is taken off where no origin is told.)
const TONE_LAW := Vector3(-0.028, 0.592, 0.448)
const TONES_USUAL: Array[float] = [0.16, 0.58, 0.26, 0.19, 0.28, 0.36, 0.21]
const TONE_OVER: float = 0.08
## How much darker it reads the skin of whoever wears glasses (500 of FFHQ's people beside 500 of their sexes, ages and origins without;
## tools/character/face_survey/glasses_law.py, 2026-12-29).
const TONE_BEHIND_GLASSES: float = 0.06
## The hair's pigments that look, drawn on our heads, as photographed hair does of which the network reads so much: x read, y to wear. It
## learnt to tell our own characters' hair, which under the creator's light is lighter over the skin than photographed hair of the same
## name: worn as read, hair came out twice as light as its photo's, and black hair brown (4 819 of FFHQ's photos, 2026-12-26: hair read
## at 0.75 is 0.088 of the skin's light on them, and hair drawn at 0.75 0.15). A little red it reads on everybody: that much is none, by
## the hair's hue over the skin's (hair_hue.py, 2026-12-27).
const EUMELANIN_WORN: Array[Vector2] = [Vector2(0.0, 0.12), Vector2(0.1, 0.2), Vector2(0.2, 0.33), Vector2(0.3, 0.46), Vector2(0.4, 0.55),
	Vector2(0.5, 0.67), Vector2(0.6, 0.75), Vector2(0.7, 0.85), Vector2(0.8, 0.93), Vector2(0.85, 0.98), Vector2(0.9, 1.0), Vector2(1.0, 1.0)]
const PHEOMELANIN_WORN: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(0.12, 0.0), Vector2(0.25, 0.2), Vector2(0.5, 0.45), Vector2(1.0, 1.0)]
## The same of the grey: hair read half grey is, on the photos, as light over the skin as ours at 0.3 of it.
const GREY_WORN: float = 0.6
## What tells grey hair from fair, cropped or coldly lit hair (greying): so much for anyone, by the odds of it the network's other reading
## gives (PhotoTraits', learnt on photos: their logarithm against the contrary's), by how grey this one reads it, and by each ten years
## past 40. And how likely it is to be grey for none of it to be drawn, and all that is read. On 102 doubtful photos told by eye
## (2026-12-28), 70 % of the grey heads are drawn grey, 44 % of those half way and 14 % of the others; 47, 11 and 16 % by the odds alone,
## whatever the age (a white beard and its hair came out brown).
const GREY_LAW := Vector4(-3.672, 1.009, 3.777, 1.361)
const GREY_SHOWS := Vector2(0.2, 0.6)
## How grey a beard is: so much for anyone, by each ten years past 45, by how light its darker part is over the skin and how much bluer
## its lighter part (PhotoAppearance.beard_over_skin). And by the years alone, where none is worn. A beard turns some eight years
## before its hair: of 160 bearded men told by eye (2026-12-28), half of it is white on 40 % of those of 45 to 50, half of the
## hair on 4 %. Whether half of it is, this tells right for nine in ten of them.
const BEARD_GREY_LAW := Vector4(-0.472, 1.368, 0.541, 0.775)
const BEARD_GREY_AT_AGE := Vector2(-1.163, 1.702)
## How much of that a stubble's is: z where PhotoTraits tells a beard hardly likelier than x, and of a day's growth (DAYS_GROWTH), all of
## it from y on. White hairs a day old do not show: what shows of such a chin is its dark ones, and a man of 58 who had shaved the day
## before had grains of salt on it. (Of 18 stubbles of men over 40 told by eye, 2026-12-29, the share of white hairs is told 0.12 off, 0.23
## without.)
const STUBBLE_GREY := Vector3(0.1, 0.35, 0.2)
## How much lighter hair looks over the skin (as a logarithm) with a unit more of grey, and with a unit less of eumelanin (our heads drawn
## in the creator with each, the usual part of their ranges). And the grey from which hair is as light as its grey: a doubtful one is not
## added to for the light of a blond's (she came out white).
const GREY_LIGHTER: float = 3.6
const EUMELANIN_DARKER: float = 4.5
const GREY_ENOUGH: float = 0.15
## The eumelanin worn from which how light a photo's hair is over the skin says less of its pigment, and from which nothing: black hair
## shines, its light is what it mirrors, and taken for a pigment's it made black hair brown. (2 316 of FFHQ's photos, by the words of
## ffhq-features: black hair is told from brown 95 times in 100 by what the network reads, 82 once half the photo's light had its say;
## brown from blond, 97 and 98.)
const SHINES := Vector2(0.8, 0.95)
## How much over what an eye sees on photos the network reads the hair's curl: 33 photos, 0.18 off, 0.12 with this taken off.
const CURL_OVER: float = 0.13
## Hair read longer than this (17 cm) is no crest: the wind's work, or hair piled on the head. (Worn as one it stood a forearm high.)
const CREST_LONGEST: float = 0.5
## A way of combing the hair less likely than this is not tried; how much fuller than read a cut is tried too.
const WAY_ODDS: float = 0.03
const MORE_VOLUME: float = 0.25
## Hair is tied from these odds on (tied()'s).
const TIED_FROM: float = 0.5
## What tells tied hair besides what the network reads: how little of it shows (PhotoHair.amount_of(): half of the tied show 1.6 or less,
## nine in ten of the loose 2.6 or more). The amount that says nothing, and what one more takes off the odds' logarithm. (By the network
## alone, from 0.42 on, one woman in eight whose hair is loose or short was given a bun, and seven of the twelve who wore one on 51 photos:
## it bares the forehead and the ears, and ages. So, one in twenty, and 87 % of the tied are told, for 89 %: 403 women told by eye,
## 2026-12-26, 157 of them taken at random and the others among those whose hair reads short.)
const TIED_AMOUNT: float = 2.5
const TIED_LESS: float = 0.6
## The ways it may be tied, and what of it the front of a head does not show. (Not on top of the head: a photo cut over the hair tells
## nothing against one.) How high it stands over the head shows, and is the photo's: at 0.2 for everybody it was a bathing cap.
const TIED_WAYS: Array[int] = [HairCut.Tie.BUN, HairCut.Tie.PONYTAIL]
const TIED_CUT: Dictionary = {&"length": 0.7, &"sides": 1.0, &"fringe": 0.0}
## The hairs that escape from it, too thin for the network to tell: some do from nearly every tied head of hair.
const TIED_FLYAWAYS: float = 0.5
## A beard's length read (x) and worn (y): it says 14 mm of one of 8, 30 of one of 17, 44 of one of 28 and is right about short ones (160
## bearded men of FFHQ, their beards told by eye, 2026-12-28: as worn here off by a third, by 43 % as read).
const BEARD_LENGTH_WORN: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(0.145, 0.145), Vector2(0.24, 0.19), Vector2(0.35, 0.267),
	Vector2(0.42, 0.31), Vector2(0.52, 0.425), Vector2(0.64, 0.57), Vector2(1.0, 0.95)]
## How likely the cheeks of a man who wears more than a stubble are bare (1, the sideburns PhotoTraits tells, as the logarithm of their
## odds, the cheeks read), and how likely he wears a moustache alone (1, the beard PhotoTraits tells, the same way, the chin read), as the
## logarithm of the odds. By the cheeks read alone (under WORN) six goatees out of ten were full beards; so, three are, and one full beard
## in twenty a goatee (the same 160 men; fitted on 80 of them, it was right about 86 % and 96 % of the others). A lip told barer than the
## chin is no moustache alone: thin beards of the chin were lost for it, and one worn under the jaw (2026-12-29; none of those 160).
const BARE_CHEEKS := Vector3(-0.96, -2.83, -4.28)
const MOUSTACHE_ALONE := Vector3(2.13, -3.97, -8.2)
## A beard's density, which it does not tell (0.00 of its spread on renders); a stubble's is the catalogue's.
const BEARD_DENSITY: float = 0.85
## Hairs told on a man are a day's growth where they are short (up to z: BeardCut.length), PhotoTraits hardly tells a beard (under x) and
## neither his lip nor his chin is much darker than his skin (over y: PhotoAppearance.beard_over_skin's x). In a studio's even light, seven
## men of Ava-256's 128 had hairs of 5 to 8 mm told for 1 or 2; none of 240 on everyday photos is touched (2026-12-28).
const DAYS_GROWTH := Vector3(0.3, -0.85, 0.2)
## A zone of the face a beard covers less than this is bare: from the first of BARE_UNDER on it wears some of what is read, all of it from
## the second. (Drawn as it was read, a shaven man had a few white hairs on his chin.)
const WORN: float = 0.25
const BARE_UNDER := Vector2(0.15, 0.35)
## The partings of a mirror image.
const MIRRORED: Dictionary = {HairCut.Part.LEFT: HairCut.Part.RIGHT, HairCut.Part.RIGHT: HairCut.Part.LEFT}


## What the outputs [param face] for a photo and [param mirror] for its mirror image tell (from this class's first on): the mean of both.
## { "hair": 0..1 (bald at 0), "cut": { setting: value }, "parts": PackedFloat32Array (each HairCut.Part's odds), "ties": each
## HairCut.Tie's), "tied": 0..1 (a woman's: tied()), "colours": { field of CharacterAppearance: value }, "beard": 0..1, "beard_cut":
## { setting: value }, "brows": each style's odds, "shade": 0..1 of CharacterAppearance.BROW_SHADES }; {} for too few.
static func of_outputs(face: PackedFloat32Array, mirror: PackedFloat32Array) -> Dictionary:
	if face.size() < OUTPUTS or mirror.size() < OUTPUTS:
		return {}
	var both := PackedFloat32Array()
	both.resize(OUTPUTS)
	for i in OUTPUTS:
		var other: int = i
		if i >= PART and i < PART + PARTS:
			other = PART + int(MIRRORED.get(i - PART, i - PART))
		both[i] = 0.5 * (face[i] + mirror[other])
	var out: Dictionary = {"hair": _odds(both[HAIR]), "beard": _odds(both[BEARD]), "shade": clampf(both[SHADE], 0.0, 1.0),
			"ties": _shares(both.slice(TIE, TIE + TIES)), "tied": _odds(both[TIED]), "brows": _shares(both.slice(BROWS, BROWS + STYLES))}
	out["cut"] = _named(CUT_SETTINGS, both, CUT)
	var parts: PackedFloat32Array = both.slice(PART, PART + PARTS)
	if float(out["cut"][&"length"]) > CREST_LONGEST:
		parts[HairCut.Part.CREST] = -INF
	out["parts"] = _shares(parts)
	out["colours"] = _named(COLOURS, both, COLOURS_AT)
	out["beard_cut"] = _named(BEARD_SETTINGS, both, BEARD_CUT)
	out["beard_cut"][&"length"] = pow(out["beard_cut"][&"length"], 2.0)  # (learnt as its square root: a stubble's millimetres count)
	return out


static func _named(names: Array[StringName], values: PackedFloat32Array, at: int) -> Dictionary:
	var out: Dictionary = {}
	for i in names.size():
		out[names[i]] = clampf(values[at + i], 0.0, 1.0)
	return out


static func _odds(value: float) -> float:
	return 1.0 / (1.0 + exp(-value))


static func _logit(odds: float) -> float:
	var likely: float = clampf(odds, 0.01, 0.99)
	return log(likely / (1.0 - likely))


static func _shares(values: PackedFloat32Array) -> PackedFloat32Array:
	var most: float = -INF
	for v in values:
		most = maxf(most, v)
	var out := PackedFloat32Array()
	var sum: float = 0.0
	for v in values:
		out.append(exp(v - most))
		sum += out[-1]
	for i in out.size():
		out[i] /= sum
	return out


## The odds that the hair [param read] (of_outputs()') tells is tied behind the head, a woman's or not ([param female]), when the photo
## shows [param amount] of it (PhotoHair.amount_of()); none under a hat ([param hat]: its odds), which hides what tells it. From the front
## it shows what short hair combed back does: taught on our own characters alone, the network read nearly every photo of it as short
## ("ties"), and women came out in a man's cut. Its last output learnt it on photos, of women (tools/character/face_survey/look_ties.py).
static func tied(read: Dictionary, female: bool, hat: float = 0.0, amount: float = TIED_AMOUNT) -> float:
	if float(read["hair"]) < 0.5 or hat >= 0.5:
		return 0.0
	var odds: float = clampf(float(read["tied"]) if female else 1.0 - float(read["ties"][HairCut.Tie.LOOSE]), 0.02, 0.98)
	return _odds(log(odds / (1.0 - odds)) - (TIED_LESS * (amount - TIED_AMOUNT) if not is_nan(amount) else 0.0))


## The haircuts [param read] (of_outputs()', its "tied" what tied() says) tells: tied, one per TIED_WAYS; loose, one per way of combing it
## at least WAY_ODDS likely, the likeliest first, each as full as it reads and MORE_VOLUME fuller (what it tells the least surely).
static func cuts_of(read: Dictionary) -> Array[HairCut]:
	if float(read["tied"]) >= TIED_FROM:
		return _tied_cuts_of(read)
	var odds: PackedFloat32Array = read["parts"]
	var ways: Array = range(odds.size()).filter(func(part: int) -> bool: return odds[part] >= WAY_ODDS or part == likeliest(odds))
	ways.sort_custom(func(a: int, b: int) -> bool: return odds[a] > odds[b])
	var out: Array[HairCut] = []
	for part: int in ways:
		for more: float in [0.0, MORE_VOLUME]:
			var cut: HairCut = _cut_of(read, part)
			cut.volume = minf(cut.volume + more, 1.0)
			out.append(cut)
	return out


static func _tied_cuts_of(read: Dictionary) -> Array[HairCut]:
	var out: Array[HairCut] = []
	for tie: int in TIED_WAYS:
		var cut: HairCut = _cut_of(read, likeliest(read["parts"]))
		cut.tie = tie
		for setting: StringName in TIED_CUT:
			cut.set(setting, TIED_CUT[setting])
		cut.flyaways = maxf(cut.flyaways, TIED_FLYAWAYS)
		out.append(cut)
	return out


static func _cut_of(read: Dictionary, part: int) -> HairCut:
	var cut := HairCut.new()
	for setting: StringName in read["cut"]:
		cut.set(setting, read["cut"][setting])
	cut.curl = maxf(cut.curl - CURL_OVER, 0.0)
	cut.part = part
	return cut


static func likeliest(odds: PackedFloat32Array) -> int:
	var best: int = 0
	for i in odds.size():
		if odds[i] > odds[best]:
			best = i
	return best


## Whether the hairs of the beard told [param cut] are a day's growth (DAYS_GROWTH), on a man of whom PhotoTraits tells [param traits] and
## whose lip or chin, the darker of them, is [param dark] over his skin.
static func is_days_growth(cut: BeardCut, traits: Dictionary, dark: float) -> bool:
	return cut.length < DAYS_GROWTH.z and float(traits["beard"]) < DAYS_GROWTH.x and dark > DAYS_GROWTH.y


## The beard [param read] tells on a man of whom PhotoTraits tells [param traits] ({}: nothing): { "slot": the catalogue's style it starts
## from (CharacterAppearance.beard, 0 for none), "cut": BeardCut, null for none }.
static func beard_of(read: Dictionary, traits: Dictionary = {}) -> Dictionary:
	if float(read["beard"]) < 0.5:
		return {"slot": 0, "cut": null}
	var cut := BeardCut.new()
	for setting: StringName in read["beard_cut"]:
		cut.set(setting, read["beard_cut"][setting])
	if not traits.is_empty() and not cut.is_stubble():
		if BARE_CHEEKS.x + BARE_CHEEKS.y * _logit(float(traits["sideburns"])) + BARE_CHEEKS.z * cut.cheeks > 0.0:
			cut.cheeks = 0.0
			cut.neck = 0.0
		if cut.moustache > cut.chin \
				and MOUSTACHE_ALONE.x + MOUSTACHE_ALONE.y * _logit(float(traits["beard"])) + MOUSTACHE_ALONE.z * cut.chin > 0.0:
			for zone: StringName in [&"chin", &"cheeks", &"neck", &"connect"]:
				cut.set(zone, 0.0)
	for zone: StringName in [&"moustache", &"chin", &"cheeks", &"neck"]:
		cut.set(zone, float(cut.get(zone)) * smoothstep(BARE_UNDER.x, BARE_UNDER.y, float(cut.get(zone))))
	cut.length = _worn(BEARD_LENGTH_WORN, cut.length)
	cut.density = BEARD_DENSITY
	var id: String = "full"
	if cut.is_stubble():
		id = "stubble"
		cut.density = BeardCut.preset(id).density
	elif maxf(cut.chin, cut.cheeks) < WORN:
		id = "moustache"
	elif cut.cheeks < WORN:
		id = "goatee"
	return {"slot": CharacterAppearance.slot_of("beard", id), "cut": cut}


## How likely the hair is grey, 0..1, read [param read] grey, on someone of [param years] whose grey hair PhotoTraits gives the odds
## [param odds] (GREY_LAW).
static func greying(read: float, odds: float, years: float) -> float:
	var likely: float = clampf(odds, 0.001, 0.999)
	return _odds(GREY_LAW.x + GREY_LAW.y * log(likely / (1.0 - likely)) + GREY_LAW.z * read + GREY_LAW.w * (years - 40.0) / 10.0)


## How grey the beard of a man of [param years] is, 0..1, which looks [param over] over his skin (PhotoAppearance.beard_over_skin's; NAN:
## he wears none, or it was not read); a stubble's by the odds [param shows] that he wears a beard at all (PhotoTraits'; 1: a grown one's).
static func beard_grey(years: float, over := Vector2(NAN, NAN), shows: float = 1.0) -> float:
	var decades: float = (years - 45.0) / 10.0
	if is_nan(over.x) or is_nan(over.y):
		return _odds(BEARD_GREY_AT_AGE.x + BEARD_GREY_AT_AGE.y * decades)
	return lerpf(STUBBLE_GREY.z, 1.0, smoothstep(STUBBLE_GREY.x, STUBBLE_GREY.y, shows)) \
			* _odds(BEARD_GREY_LAW.x + BEARD_GREY_LAW.y * decades + BEARD_GREY_LAW.z * over.x + BEARD_GREY_LAW.w * over.y)


## The colours [param read] tells: { field of CharacterAppearance: value }, on someone of [param years] whose hair is as likely grey as
## [param grey] and whose origins are [param groups] (PhotoTraits' odds).
static func colours_of(read: Dictionary, grey: float = 1.0, groups := PackedFloat32Array(), years: float = 40.0,
		glasses: bool = false) -> Dictionary:
	var told: Dictionary = read["colours"]
	var told_grey: float = float(told[&"hair_grey"])
	return {
		&"skin_tone": _tone(float(told[&"skin_tone"]) - (TONE_BEHIND_GLASSES if glasses else 0.0), groups),
		&"hair_eumelanin": _worn(EUMELANIN_WORN, told[&"hair_eumelanin"]),
		&"hair_pheomelanin": _worn(PHEOMELANIN_WORN, told[&"hair_pheomelanin"]),
		&"hair_grey": GREY_WORN * told_grey * smoothstep(GREY_SHOWS.x, GREY_SHOWS.y, greying(told_grey, grey, years)),
	}


## The skin's tone, read [param read] on someone of the origins [param groups] (their odds; none told: TONE_OVER).
static func _tone(read: float, groups: PackedFloat32Array) -> float:
	var usual: float = 0.0
	var total: float = 0.0
	for g in mini(groups.size(), TONES_USUAL.size()):
		usual += groups[g] * TONES_USUAL[g]
		total += groups[g]
	if total <= 0.0:
		return clampf(read - TONE_OVER, 0.0, 1.0)
	return clampf(TONE_LAW.x + TONE_LAW.y * read + TONE_LAW.z * usual / total, 0.0, 1.0)


## How much of how light a photo's hair is over the skin its pigments are to answer for, 0..1 ([param told]: colours_of()'s).
static func light_told(told: Dictionary) -> float:
	return 1.0 if float(told[&"hair_grey"]) >= GREY_ENOUGH else 1.0 - smoothstep(SHINES.x, SHINES.y, float(told[&"hair_eumelanin"]))


## The hair of [param look] made to show [param lighter] over the skin than it does (as a logarithm; under 0: darker), by its grey if it
## has some, then by its pigment.
static func lighten_hair(look: CharacterAppearance, lighter: float) -> void:
	if look.hair_grey >= GREY_ENOUGH:
		var grey: float = clampf(look.hair_grey + lighter / GREY_LIGHTER, 0.0, 1.0)
		lighter -= (grey - look.hair_grey) * GREY_LIGHTER
		look.hair_grey = grey
	look.hair_eumelanin = clampf(look.hair_eumelanin - lighter / EUMELANIN_DARKER, 0.0, 1.0)


## What [param table] (x read, y to wear, in x's order) gives for [param read].
static func _worn(table: Array[Vector2], read: float) -> float:
	for i in range(1, table.size()):
		if read <= table[i].x:
			return lerpf(table[i - 1].y, table[i].y, (read - table[i - 1].x) / (table[i].x - table[i - 1].x))
	return table[-1].y
