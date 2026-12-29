class_name CharacterAppearance
extends RefCounted

## What a character looks like: body and face shape, skin, eyes, hair, beard and the garments it wears --
## small enough to travel as one replicated string, and the same bytes on every machine.
##
## The wire form is a versioned byte string in base64url (no padding), 71 bytes plus 2 per face / body
## slider moved off its default and 3 per garment worn (version 8: a skin's own seed and its flaws):
##
##   0       version (8)
##   1..3    gender, age, height, u8 (HumanMacros)
##   4..15   origin weights, u8 (HumanMacros: the bank's 12 origin shapes)
##   16..18  skin: tone (0 = lightest .. 1 = darkest), warmth (0.5 = neutral), dimples (0 = none: the byte
##           was reserved and 0 before, so older looks have none)
##   19      eye colour (human_catalogue.json eye_colours)
##   20..23  hair (0 = none, else the style it started from: assets.hair), eumelanin, pheomelanin, grey
##   24      how grey the eyebrows are (low 3 bits: brow_grey, 0 .. BROW_GREYS) and the line under the eyes (the next 2: UNDER_NAMES);
##           the other three are 0. (Until version 7, the hair's length: always whole from version 4 on, whose length is the cut's.)
##   25..26  eyebrows, eyelashes
##   27..28  beard (0 = none, else the style it started from: assets.beard), how grey it is (until version 7, its length, as the hair's)
##   29      the lips' colour (low 4 bits: 0 = bare, else LIP_TINTS) and the eyebrows' shade (high 4 bits: 0 = the
##           hair's, else BROW_SHADES from the lightest); 0 on every look made before them, the byte being reserved
##           (and the outfit until version 6: a suit and its shoes, now garments)
##   30..35  skin details (SKIN_DETAILS order): freckles, moles, wrinkles, redness, eye bags, unevenness
##   36..47  the head of hair's settings (HairCut.to_bytes)
##   48..55  the beard's settings (BeardCut.to_bytes)
##   56..59  the skin's seed, u32 little-endian (skin_seed)
##   60..63  the skin's flaws (SKIN_FLAWS order): blemishes, thread veins, scars, enlarged pores
##   64      how much of its eyebrows is missing (brow_density: 0 = none, 255 = all)
##   65      the eyes' make-up: how much shadow (low 3 bits: 0 = none .. EYE_SHADOW_MOST), its colour (the next 3 bits: its
##           position in SHADOW_TINTS) and the line along the upper lashes (high 2 bits: LINER_NAMES)
##   66      how thick its eyebrows are (brow_thickness: 0.5 = as usual for its sex)
##   67..68  its foundation and its blusher (foundation, blush: 0 = none)
##   69      how pink its skin is (skin_rose: 0.5 = as most people's of its tone)
##   70      N sliders, then N x (slider id u8 = position in the catalogue, value s8 / 127)
##   then    G garments, then G x (garment u16 little-endian = position in the catalogue's "garments", tint u8:
##           0 = its own colours)
##
## Versions 7 (no seed, flaws nor brow density, N at 56: a skin with none, its seed what its marks were laid out by, the
## shape, and BROWS_BEFORE), 6
## (nor garments: the outfit at byte 29, worn as the garments the catalogue lists for it), 5 (a cut of 11 bytes: no
## flyaways, beard at 47, N at 55), 4 (10 bytes: nor a low hairline), 3 (no hair or beard settings, N at 36) and 2 (nor
## skin details, N at 30) are still read: before version 4 the hair and the beard are their style's settings (HairCut /
## BeardCut.PRESETS) at the length they were cut to, the details their defaults.
##
## Every value lives on that byte grid, and an appearance is always kept CANONICAL (canonicalise): values
## quantised and in range, choices that exist, sliders sorted by id with the zeros dropped. So
## decode(encode(a)) == a, and two machines given the same look agree on its hashes -- shape_hash keys
## the baked mesh cache (colours excluded: they never rebuild a mesh), look_hash everything.
##
## Lists are positions in the append-only catalogue (human_catalogue.json, generated with the bank):
## only appending keeps saved characters valid. This class reads that small file, never the bank, so the
## dedicated server can validate appearances. Every body is an adult: the age slider starts at 18 years.

const VERSION: int = 8
const HEADER_BYTES: int = 71
## Garments a look may wear at once (a dozen make a full outfit with gloves, a coat and a helmet).
const MAX_GARMENTS: int = 24
## GDD zones a look always wears something on: the torso and the legs. There is no underwear yet, so a look with
## nothing there would be naked; canonicalise puts on what is missing (dressed). Underwear (layer 0) will meet the
## rule too, and be what a bare look gets: the lowest layer is put on first.
const COVERED_ZONES: Array = ["3", "8"]
## Versions 7 and 6: the slider count right after the beard's settings.
const V7_HEADER_BYTES: int = 57
## Versions 5 and 4: a cut of HairCut.V5_BYTES / V4_BYTES, the beard's settings right after it, the slider count
## at the header's last byte.
const V5_HEADER_BYTES: int = 56
const V4_HEADER_BYTES: int = 55
## Version 3: no hair settings (its slider count is at byte 36).
const V3_HEADER_BYTES: int = 37
## Version 2: nor skin details (its slider count is at byte 30).
const V2_HEADER_BYTES: int = 31
## Where the hair's settings start (HairCut.BYTES of them).
const HAIR_CUT_AT: int = 36
## Where the beard's settings start (BeardCut.BYTES of them).
const BEARD_CUT_AT: int = 48
## Where the skin's seed (four bytes) and its flaws start.
const SKIN_SEED_AT: int = 56
const SKIN_FLAWS_AT: int = 60
## Where what is missing of the eyebrows is, the eyes' make-up, how thick the eyebrows are, the foundation, the blusher, the skin's pink.
const BROW_DENSITY_AT: int = 64
const EYE_MAKEUP_AT: int = 65
const BROW_THICKNESS_AT: int = 66
const FOUNDATION_AT: int = 67
const BLUSH_AT: int = 68
const SKIN_ROSE_AT: int = 69
## brow_density of the looks made before it was told (up to version 7, and the documents without it). Their brows lost the
## hairs that lay under the skin: 138 of those looks, drawn as they were and as they are, have the same brows at this one,
## where their style whole would weigh 1.4 times theirs.
const BROWS_BEFORE: float = 0.66
## How much a beard curls (BeardCut.curl) under straight hair and under the curliest: no man's is quite straight.
const BEARD_CURL := Vector2(0.15, 1.0)
## The skin's details, each 0..1, in their byte order (30..35).
const SKIN_DETAILS: Array[StringName] = [&"freckles", &"moles", &"wrinkles", &"redness", &"eye_bags", &"unevenness"]
## What a skin lived through, each 0..1, in their byte order (SKIN_FLAWS_AT on).
const SKIN_FLAWS: Array[StringName] = [&"blemishes", &"vessels", &"scars", &"pores"]
const ORIGINS: int = 12
## Sliders an appearance may move, of the ~200 there are: a random face takes some 60 (FacePopulation), a body ten, and a
## player's own changes come on top. As many as keep an encoded look under the 512 characters Horizon lets a string have.
const MAX_MODIFIERS: int = 120
## Positions of some origins in the catalogue's list (append-only), which a random look treats apart; those past the last are South Asian.
const ORIGIN_AFRICAN: int = 0
const ORIGIN_EAST_ASIAN: int = 1
const ORIGIN_WHITE: int = 2
const ORIGIN_MIDDLE_EASTERN: int = 4
## Sliders carried over from FLAME 2023 Open (tools/character/flame): each shape key is one standard deviation of
## real faces along one of FLAME's identity directions; a slider's full travel reaches FLAME_RANGE of them.
const FLAME_PREFIX: String = "FLAME_Identity_"
const FLAME_RANGE: float = 3.0
## The slider that opens or lowers the lids at rest, and what a blink gains to close per unit of its shape key (0..1
## of a blink; lost when the slider lowers them): its shape is 0.234 of the bank's closed-eyes key, measured on the
## upper lids' margin (feature_keys.py's mix at its gain; shut, the lids then meet within 0.5 mm over the slider's
## whole travel, 1.7 mm apart or through each other without it).
const LID_OPENING_KEY: String = "Eyes_EyelidsOpening"
const LID_OPENING_ROOM: float = 0.234
## The slider of the chin's dimple.
const CHIN_CLEFT: String = "Chin_ChinCleft"
## How unevenly faces move, from one person to the next (standard deviations of lopsided()).
const LOPSIDED_MOUTH: float = 0.1
const LOPSIDED_BROWS: float = 0.12
const LOPSIDED_MOST := Vector2(0.25, 0.3)
## Expression lines with age: none before WRINKLES_FROM_YEARS, full at WRINKLES_FULL_AT_YEARS, straight between.
## Measured on 4 073 adult faces of FFHQ without make-up (forehead lines and crow's feet, face_survey
## skin_measure.py): their median rises nearly linearly from the mid-twenties and keeps rising past 60.
const WRINKLES_FROM_YEARS: float = 22.0
const WRINKLES_FULL_AT_YEARS: float = 70.0
const MAX_BYTES: int = HEADER_BYTES + 2 * MAX_MODIFIERS + 1 + 3 * MAX_GARMENTS
const CATALOGUE_PATH: String = "res://assets/_universe/characters/human/human_catalogue.json"
## What real faces do with some sliders (tools/character/face_survey/stats.py, from FFHQ's adults): how far
## a slider's full travel reaches, and how faces spread around the neutral per sex.
const FACE_STATS_PATH: String = "res://assets/_universe/characters/human/face_stats.json"
## What hair real people wear (tools/character/face_survey/hair_stats.py, from FFHQ's adults): per sex and
## age band, families of heads of hair and how often each is worn; beard and baldness rates.
const HAIR_STATS_PATH: String = "res://assets/_universe/characters/human/hair_stats.json"
## The catalogue's slider tabs that shape the head; the others shape the body.
const FACE_TABS: Array[String] = ["head", "eyes", "nose", "mouth", "jaw", "ears", "flame"]
## Skin tone a body of each origin tends to (catalogue "origins" order), for random looks.
const ORIGIN_TONES: Array[float] = [0.85, 0.3, 0.12, 0.4, 0.4, 0.6, 0.7, 0.5, 0.55, 0.6, 0.65, 0.6]

var macros: Dictionary = HumanMacros.DEFAULTS.duplicate()
## Weight of each origin shape (catalogue "origins" order), 0..1.
var origins := PackedFloat32Array()
## 0 = the lightest skin .. 1 = the darkest.
var skin_tone: float = 0.25
## How golden the skin is: 0.5 = as most people's of its tone and origins; lower = cooler, bluer, higher = warmer, more olive (own_hue).
var skin_warmth: float = 0.5
## How pink the skin is: 0.5 = as most people's of its tone and origins; lower = sallower, higher = redder (own_hue).
var skin_rose: float = 0.5
var eye_colour: int = 0
var hair: int = 0
var hair_eumelanin: float = 0.6
var hair_pheomelanin: float = 0.1
var hair_grey: float = 0.0
## The head of hair's settings (HairGroom grows it), worn when [member hair] is not 0.
var cut: HairCut = HairCut.new()
var eyebrows: int = 0
var eyelashes: int = 0
var beard: int = 0
## The share of the beard's hairs that are white, 0..1: a man's turn some years before his head's (RandomLook.BEARD_GREYS).
var beard_grey: float = 0.0
## The beard's settings (BeardGroom grows it), worn when [member beard] is not 0.
var beard_cut: BeardCut = BeardCut.new()
## The garments worn: [position in the catalogue's "garments", tint 0..255 (0 = its own colours)] each. Kept
## canonical: known garments that can be worn together (GarmentRules), sorted by position.
var garments: Array = []
## Skin details, 0..1 (human_skin.gdshader): freckles; moles; expression lines (the old-age wrinkles come
## with the age); redness of cheeks, nose and ears; shadows under the eyes; an uneven, blotchy tone.
var freckles: float = 0.0
var moles: float = 0.3
var wrinkles: float = 0.2
var redness: float = 0.3
var eye_bags: float = 0.3
var unevenness: float = 0.3
## Cheek dimples, 0 (none) .. 1 (deep): they show as the face smiles (human_skin_detail, face_motion).
var dimples: float = 0.0
## The skin's flaws, 0 (none) .. 1 (human_skin_flaws.gdshaderinc): spots and the marks they leave; thread veins on the
## cheeks and the nose; scars (one, two or three); enlarged pores.
var blemishes: float = 0.0
var vessels: float = 0.0
var scars: float = 0.0
var pores: float = 0.0
## What places this person's moles, freckles, lines and scars, and decides how their face moves (32 bits). A number of
## its own: laid out by the shape's hash, as they were until version 8, all of them jumped at every move of a slider.
var skin_seed: int = 0
## How much foundation the face wears, 0 (none) .. 1: it hides the skin's colours (redness, the shadows under the eyes), its spots and
## thread veins, and leaves its grain, its pores and its lines (ComplexionMaps).
var foundation: float = 0.0
## How much blusher the cheekbones wear, 0 (none) .. 1.
var blush: float = 0.0
## The lips' colour: 0 = their own, bare; else LIP_TINTS[lip_colour - 1], worn over them (a lipstick, a tint).
var lip_colour: int = 0
## The eyes' make-up: how much shadow the lids wear, 0 (none) .. EYE_SHADOW_MOST, its colour (its position in SHADOW_TINTS), and
## the line drawn along the upper lashes (its position in LINER_NAMES, 0 = none). A mascara is a style of [member eyelashes].
var eye_shadow: int = 0
var shadow_colour: int = 0
var eye_liner: int = 0
## The line drawn along the lower lashes (its position in UNDER_NAMES, 0 = none).
var eye_under: int = 0
## The eyebrows' shade: 0 = the hair's; else their own, 1 (the lightest blond) .. BROW_SHADES (black). Dyed or bleached
## hair leaves the brows their colour, and many brows are darker than the head's hair.
var brow_shade: int = 0
## The share of the eyebrows' hairs that are white, 0..1 (in BROW_GREYS steps): long after the head's, and on many people never.
var brow_grey: float = 0.0
## How many of their style's hairs the eyebrows have, 0 (none) .. 1 (all): thin brows, plucked ones, those age empties.
## BROWS_BEFORE in a look made before it.
var brow_density: float = 1.0
## How thick the band of their hairs is, 0 (half the usual for the sex) .. 0.5 (the usual) .. 1 (twice): plucked round its edges,
## or grown.
var brow_thickness: float = 0.5
## Slider id -> value (-1..1, or 0..1 for a one-sided slider).
var modifiers: Dictionary = {}

static var _catalogue: Dictionary = {}
static var _modifier_ids: Dictionary = {}  # slider key -> id
static var _face_stats: Dictionary = {}
static var _hair_stats: Dictionary = {}


func _init() -> void:
	origins.resize(ORIGINS)


# --- catalogue -----------------------------------------------------------------------------------------

## The runtime catalogue (sliders, asset choices, eye colours, origins), read once.
static func catalogue() -> Dictionary:
	if _catalogue.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOGUE_PATH))
		_catalogue = parsed if parsed is Dictionary else {"modifiers": [], "assets": {}, "eye_colours": [], "origins": []}
		for i in (_catalogue["modifiers"] as Array).size():
			_modifier_ids[_catalogue["modifiers"][i]["key"]] = i
	return _catalogue


## Per slider key, what real faces do with it: {range, sd, female, male} (face_stats.json); empty when unknown.
static func face_stats() -> Dictionary:
	if _face_stats.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FACE_STATS_PATH)) \
				if FileAccess.file_exists(FACE_STATS_PATH) else null
		_face_stats = parsed["sliders"] if parsed is Dictionary and parsed.has("sliders") else {"": {}}
	return _face_stats


## hair_stats.json, or {} without it (random looks then keep their style's settings).
static func hair_stats() -> Dictionary:
	if _hair_stats.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(HAIR_STATS_PATH)) \
				if FileAccess.file_exists(HAIR_STATS_PATH) else null
		_hair_stats = parsed if parsed is Dictionary and parsed.has("hair") else {"none": true}
	return {} if _hair_stats.has("none") else _hair_stats


## How far a slider's full travel reaches, in its shape key's units: real faces go past what one shape key
## at full weight makes for some features (the mouth's width, the jaw's angle...).
static func slider_range(key: String) -> float:
	if key.begins_with(FLAME_PREFIX):
		return FLAME_RANGE
	if key.begins_with(FacePopulation.PREFIX) and FacePopulation.keys().has(key):
		return FacePopulation.RANGE
	return float((face_stats().get(key, {}) as Dictionary).get("range", 1.0))


## Number of choices of an asset kind (hair, eyebrows, eyelashes...).
static func choice_count(kind: String) -> int:
	return (catalogue()["assets"].get(kind, []) as Array).size()


## The position of [param id] in a kind's list ("hair", "beard", "outfit"...), 0 when it is not there.
static func slot_of(kind: String, id: String) -> int:
	var entries: Array = catalogue()["assets"].get(kind, [])
	return maxi(entries.find_custom(func(e: Dictionary) -> bool: return e["id"] == id), 0)


## The catalogue's garments: {id, zones, support, layer, access, hides, material, gender} each, in their
## append-only order (a look stores positions in it).
static func garment_entries() -> Array:
	return catalogue().get("garments", [])


## Position of a garment in the catalogue from its id, or -1.
static func garment_index(id: String) -> int:
	var entries: Array = garment_entries()
	for i in entries.size():
		if String(entries[i]["id"]) == id:
			return i
	return -1


## The garments an outfit of version 6 and before is worn as (assets.outfit[slot].garments), as positions.
static func outfit_garments(slot: int) -> Array:
	var outfits: Array = catalogue()["assets"].get("outfit", [])
	var out: Array = []
	if slot < 0 or slot >= outfits.size():
		return out
	for id: Variant in (outfits[slot] as Dictionary).get("garments", []):
		var i: int = garment_index(String(id))
		if i != -1:
			out.append(i)
	return out


## Id of a slider from its catalogue key, or -1.
static func modifier_id(key: String) -> int:
	catalogue()
	return _modifier_ids.get(key, -1)


# --- wire form -----------------------------------------------------------------------------------------

func to_bytes() -> PackedByteArray:
	canonicalise()
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out[0] = VERSION
	for i in HumanMacros.MACROS.size():
		out[1 + i] = _u8(macros[HumanMacros.MACROS[i]])
	for i in ORIGINS:
		out[4 + i] = _u8(origins[i])
	out[16] = _u8(skin_tone)
	out[17] = _u8(skin_warmth)
	out[18] = _u8(dimples)
	out[19] = eye_colour
	out[20] = hair
	out[21] = _u8(hair_eumelanin)
	out[22] = _u8(hair_pheomelanin)
	out[23] = _u8(hair_grey)
	out[24] = roundi(brow_grey * BROW_GREYS) | (eye_under << 3)
	out[25] = eyebrows
	out[26] = eyelashes
	out[27] = beard
	out[28] = _u8(beard_grey)
	out[29] = lip_colour | (brow_shade << 4)
	for i in SKIN_DETAILS.size():
		out[30 + i] = _u8(get(SKIN_DETAILS[i]))
	var cut_bytes: PackedByteArray = cut.to_bytes()
	for i in HairCut.BYTES:
		out[HAIR_CUT_AT + i] = cut_bytes[i]
	var beard_bytes: PackedByteArray = beard_cut.to_bytes()
	for i in BeardCut.BYTES:
		out[BEARD_CUT_AT + i] = beard_bytes[i]
	out.encode_u32(SKIN_SEED_AT, skin_seed)
	for i in SKIN_FLAWS.size():
		out[SKIN_FLAWS_AT + i] = _u8(get(SKIN_FLAWS[i]))
	out[BROW_DENSITY_AT] = 255 - _u8(brow_density)
	out[EYE_MAKEUP_AT] = eye_shadow | (shadow_colour << 3) | (eye_liner << 6)
	out[BROW_THICKNESS_AT] = _u8(brow_thickness)
	out[FOUNDATION_AT] = _u8(foundation)
	out[BLUSH_AT] = _u8(blush)
	out[SKIN_ROSE_AT] = _u8(skin_rose)
	var ids: Array = modifiers.keys()
	ids.sort()
	out[HEADER_BYTES - 1] = ids.size()
	for id: int in ids:
		out.append(id)
		out.append(_s8(modifiers[id]) & 0xFF)
	out.append(garments.size())
	for g: Array in garments:
		out.append(int(g[0]) & 0xFF)
		out.append((int(g[0]) >> 8) & 0xFF)
		out.append(int(g[1]))
	return out


## The appearance as its replicated string (base64url, no padding).
func encode() -> String:
	return Marshalls.raw_to_base64(to_bytes()).replace("+", "-").replace("/", "_").trim_suffix("=").trim_suffix("=")


## An appearance from its bytes, canonicalised; null when they are not a valid appearance (another
## version included: a look of the first body does not describe this one).
static func from_bytes(data: PackedByteArray) -> CharacterAppearance:
	if data.size() < V2_HEADER_BYTES or data.size() > MAX_BYTES or not data[0] in [VERSION, 7, 6, 5, 4, 3, 2]:
		return null
	var header: int = {VERSION: HEADER_BYTES, 7: V7_HEADER_BYTES, 6: V7_HEADER_BYTES, 5: V5_HEADER_BYTES,
			4: V4_HEADER_BYTES, 3: V3_HEADER_BYTES, 2: V2_HEADER_BYTES}[data[0]]
	if data.size() < header:
		return null
	var n: int = data[header - 1]
	var g_at: int = header + 2 * n
	if data[0] >= 7:
		if data.size() < g_at + 1 or data.size() != g_at + 1 + 3 * data[g_at]:
			return null
	elif data.size() != g_at:
		return null
	var a := CharacterAppearance.new()
	for i in HumanMacros.MACROS.size():
		a.macros[HumanMacros.MACROS[i]] = data[1 + i] / 255.0
	for i in ORIGINS:
		a.origins[i] = data[4 + i] / 255.0
	a.skin_tone = data[16] / 255.0
	a.skin_warmth = data[17] / 255.0
	a.dimples = data[18] / 255.0
	a.eye_colour = data[19]
	a.hair = data[20]
	a.hair_eumelanin = data[21] / 255.0
	a.hair_pheomelanin = data[22] / 255.0
	a.hair_grey = data[23] / 255.0
	a.eyebrows = data[25]
	a.eyelashes = data[26]
	a.beard = data[27]
	if data[0] >= 7:
		a.lip_colour = data[29] & 0x0F
		a.brow_shade = data[29] >> 4
		for k in data[g_at]:
			var at: int = g_at + 1 + 3 * k
			a.garments.append([data[at] | (data[at + 1] << 8), data[at + 2]])
	else:  # the outfit, as the garments it is now
		for i: int in outfit_garments(data[29]):
			a.garments.append([i, 0])
	if data[0] >= 3:
		for i in SKIN_DETAILS.size():
			a.set(SKIN_DETAILS[i], data[30 + i] / 255.0)
	else:
		a.skin_defaults()
	if data[0] >= 4:
		var cut_bytes: int = {5: HairCut.V5_BYTES, 4: HairCut.V4_BYTES}.get(data[0], HairCut.BYTES)
		var beard_at: int = HAIR_CUT_AT + cut_bytes
		a.cut = HairCut.from_bytes(data.slice(HAIR_CUT_AT, HAIR_CUT_AT + cut_bytes))
		a.beard_cut = BeardCut.from_bytes(data.slice(beard_at, beard_at + BeardCut.BYTES))
	else:  # the styles it wore, as long as they were cut
		a.cut = a.style_cut(a.hair, data[24] / 255.0)
		a.beard_cut = a.beard_style_cut(a.beard, data[28] / 255.0)
	for k in n:
		var raw: int = data[header + 2 * k + 1]
		a.modifiers[int(data[header + 2 * k])] = (raw - 256 if raw > 127 else raw) / 127.0
	if data[0] >= 8:
		a.brow_grey = (data[24] & 0x07) / float(BROW_GREYS)
		a.eye_under = (data[24] >> 3) & 0x03
		a.beard_grey = data[28] / 255.0
		a.skin_seed = data.decode_u32(SKIN_SEED_AT)
		for i in SKIN_FLAWS.size():
			a.set(SKIN_FLAWS[i], data[SKIN_FLAWS_AT + i] / 255.0)
		a.brow_density = (255 - data[BROW_DENSITY_AT]) / 255.0
		a.eye_shadow = data[EYE_MAKEUP_AT] & 0x07
		a.shadow_colour = (data[EYE_MAKEUP_AT] >> 3) & 0x07
		a.eye_liner = data[EYE_MAKEUP_AT] >> 6
		a.brow_thickness = data[BROW_THICKNESS_AT] / 255.0
		a.foundation = data[FOUNDATION_AT] / 255.0
		a.blush = data[BLUSH_AT] / 255.0
		a.skin_rose = data[SKIN_ROSE_AT] / 255.0
	else:
		a.brow_density = BROWS_BEFORE
		a.wear_grey_before()
		a.wear_warmth_before(a.skin_warmth)
	a.canonicalise()
	if data[0] < 8:
		a.skin_seed = a.seed_before()
	return a


## An appearance from its replicated string; null when it is not one (bad characters, size, version).
static func decode(text: String) -> CharacterAppearance:
	# Unpadded base64 is never 1 more than a multiple of 4 long; refused here, the engine's decoder would
	# log an error for it -- for every hostile request a server gets.
	if text.is_empty() or text.length() > (MAX_BYTES * 4 + 2) / 3 + 1 or text.length() % 4 == 1:
		return null
	for c in text:
		if not (c >= "A" and c <= "Z" or c >= "a" and c <= "z" or c >= "0" and c <= "9" or c == "-" or c == "_"):
			return null
	var b64: String = text.replace("-", "+").replace("_", "/")
	while b64.length() % 4 != 0:
		b64 += "="
	return from_bytes(Marshalls.base64_to_raw(b64))


## Put every value on the byte grid and in range: choices that exist, sliders known, sorted, non-zero
## and within their side. Idempotent.
func canonicalise() -> void:
	var cat: Dictionary = catalogue()
	for m in HumanMacros.MACROS:
		macros[m] = _q(float(macros.get(m, HumanMacros.DEFAULTS[m])))
	origins.resize(ORIGINS)
	for i in ORIGINS:
		origins[i] = _q(origins[i])
	skin_tone = _q(skin_tone)
	skin_warmth = _q(skin_warmth)
	skin_rose = _q(skin_rose)
	dimples = _q(dimples)
	foundation = _q(foundation)
	blush = _q(blush)
	lip_colour = clampi(lip_colour, 0, LIP_TINTS.size())
	eye_shadow = clampi(eye_shadow, 0, EYE_SHADOW_MOST)
	shadow_colour = clampi(shadow_colour, 0, SHADOW_TINTS.size() - 1)
	eye_liner = clampi(eye_liner, 0, LINER_NAMES.size() - 1)
	eye_under = clampi(eye_under, 0, UNDER_NAMES.size() - 1)
	brow_shade = clampi(brow_shade, 0, BROW_SHADES)
	brow_grey = roundf(clampf(brow_grey, 0.0, 1.0) * BROW_GREYS) / BROW_GREYS
	brow_density = _q(brow_density)
	brow_thickness = _q(brow_thickness)
	eye_colour = _slot(eye_colour, (cat["eye_colours"] as Array).size())
	hair = _slot(hair, choice_count("hair"))
	hair_eumelanin = _q(hair_eumelanin)
	hair_pheomelanin = _q(hair_pheomelanin)
	hair_grey = _q(hair_grey)
	cut = HairCut.from_bytes(cut.to_bytes()) if cut != null else HairCut.new()
	beard_cut = BeardCut.from_bytes(beard_cut.to_bytes()) if beard_cut != null else BeardCut.new()
	eyebrows = _slot(eyebrows, choice_count("eyebrows"))
	eyelashes = _slot(eyelashes, choice_count("eyelashes"))
	beard = _slot(beard, choice_count("beard"))
	beard_grey = _q(beard_grey)
	garments = dressed(garments, "female" if is_female() else "male")
	for detail in SKIN_DETAILS + SKIN_FLAWS:
		set(detail, _q(float(get(detail))))
	skin_seed &= 0xFFFFFFFF
	var sliders: Array = cat["modifiers"]
	var clean: Dictionary = {}
	var ids: Array = modifiers.keys()
	ids.sort()
	for id in ids:
		if typeof(id) != TYPE_INT or id < 0 or id >= sliders.size() or id > 255:
			continue
		var value: float = clampf(float(modifiers[id]), 0.0 if sliders[id]["unipolar"] else -1.0, 1.0)
		var s: int = _s8(value)
		if s != 0:
			clean[id] = s / 127.0
	modifiers = _largest(clean)


## [param values] (slider id -> value, by rising id) with no more than MAX_MODIFIERS of them: those that move the most. A
## face made of many small shapes loses the smallest of them, which nobody sees, and not the last of the catalogue.
static func _largest(values: Dictionary) -> Dictionary:
	if values.size() <= MAX_MODIFIERS:
		return values
	var by_size: Array = values.keys()
	by_size.sort_custom(func(x: int, y: int) -> bool:
		var of_x: float = absf(values[x])
		var of_y: float = absf(values[y])
		return of_x > of_y if of_x != of_y else x < y)
	for id: int in by_size.slice(MAX_MODIFIERS):
		values.erase(id)
	return values


func duplicate_appearance() -> CharacterAppearance:
	return from_bytes(to_bytes())


func equals(other: CharacterAppearance) -> bool:
	return other != null and to_bytes() == other.to_bytes()


# --- hashes --------------------------------------------------------------------------------------------

## Hash of everything that changes the baked mesh: shape sliders, origins, the worn meshes (hair and its length,
## eyebrows, eyelashes, beard and its length, the garments) and the seed, which makes one side of a face move more than
## the other (lopsided). Colours are left out -- the skin's, the hair's, the garments' tints: they never rebuild a mesh.
func shape_hash() -> int:
	var shape: PackedByteArray = _shape_bytes()
	shape.resize(shape.size() + 4)
	shape.encode_u32(shape.size() - 4, skin_seed)
	return fnv1a(shape)


## The seed of a look that has none of its own (made before version 8): what its marks were laid out by, the look as it was
## shown, within the creator's limits (a face read from a photo is nearly always past them).
func seed_before() -> int:
	return CreatorLimits.limit(self, 1.0, true).seed_of_shape()


## A seed that is its shape's: the same for the same body, whatever its marks were laid out by.
func seed_of_shape() -> int:
	return fnv1a(_shape_bytes())


func _shape_bytes() -> PackedByteArray:
	var b: PackedByteArray = to_bytes()
	var shape := PackedByteArray()
	shape.append_array(b.slice(1, 16))
	shape.append(b[20])
	# (Bytes 24, 28 and 29 as they were when the hash was made, always: the lengths of the hair and of the beard, whole, and one kept free.
	# They are colours since: the brows' and the beard's grey, the line under the eyes, the lips' and the brows' shades.)
	shape.append_array([255, b[25], b[26], b[27], 255, 0])
	shape.append_array(b.slice(HAIR_CUT_AT, BEARD_CUT_AT + BeardCut.BYTES))
	# the sliders (the skin details are colours: no new mesh), then the garments without their tints
	var g_at: int = HEADER_BYTES + 2 * b[HEADER_BYTES - 1]
	shape.append_array(b.slice(HEADER_BYTES - 1, g_at + 1))
	for k in b[g_at]:
		shape.append_array(b.slice(g_at + 1 + 3 * k, g_at + 3 + 3 * k))
	return shape


## Hash of the whole look.
func look_hash() -> int:
	return fnv1a(to_bytes())


## 32-bit FNV-1a: the same on every platform (plain integer arithmetic inside 64 bits).
static func fnv1a(data: PackedByteArray) -> int:
	var h: int = 0x811C9DC5
	for byte in data:
		h = ((h ^ byte) * 0x01000193) & 0xFFFFFFFF
	return h


# --- what the builder reads ----------------------------------------------------------------------------

## What a blink has left to close, in the blink shape's units: 1, less what the lids already rest down with age
## (HumanMacros.lids_at_rest), more or less what the lid slider opens or lowers them (LID_OPENING_KEY).
func lid_room() -> float:
	return 1.0 - HumanMacros.lids_at_rest(macros) + LID_OPENING_ROOM * slider(LID_OPENING_KEY)


## How much more one half of this person's face moves than the other when it expresses something, as a share: at the mouth
## (x) and at the brows (y). Nobody smiles evenly; a face that does looks made.
func lopsided() -> Vector2:
	return lopsided_of(skin_seed)


## lopsided() of whoever has [param skin].
static func lopsided_of(skin: int) -> Vector2:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([skin, "lopsided"])
	return Vector2(rng.randfn(0.0, LOPSIDED_MOUTH), rng.randfn(0.0, LOPSIDED_BROWS)).clamp(-LOPSIDED_MOST, LOPSIDED_MOST)


## The weight a face or body slider gives its shape key now; 0 when it was not touched.
func slider(key: String) -> float:
	return float(modifiers.get(modifier_id(key), 0.0)) * slider_range(key)


## How deep the dimple of their chin is, 0 (none) .. 1 (human_skin_cleft.gdshaderinc: the head has too few points there to fold).
func chin_cleft() -> float:
	return clampf(float(modifiers.get(modifier_id(CHIN_CLEFT), 0.0)), 0.0, 1.0)


## [[target key, weight]] of the face and body sliders: each is one shape key, weighted by its value.
func modifier_stack() -> Array:
	var sliders: Array = catalogue()["modifiers"]
	var out: Array = []
	var ids: Array = modifiers.keys()
	ids.sort()
	for id: int in ids:
		if id < sliders.size():
			var key := String(sliders[id]["key"])
			out.append([key, float(modifiers[id]) * slider_range(key)])
			if key == HumanMacros.ASYMMETRY_KEY:
				out.append_array(HumanMacros.asymmetry_stack(float(modifiers[id])))
	return out


## Age in years.
func years() -> float:
	return HumanMacros.years_of(macros["age"])


func is_female() -> bool:
	return macros["gender"] < 0.5


## How far skin_rose and skin_warmth go either way (own_hue): three and a half deviations of people's. Of 256 people photographed under one
## set of lamps (Ava-256), skins of a same lightness and origins vary by 0.051 in red over green and by 0.075 in green over blue; the
## redder, the less golden (their correlation is -0.23). With the one slider there was, nearly everybody wore the same skin.
const SKIN_OWN := Vector2(0.18, 0.26)


## How much redder (x: ln of red over green) and more golden (y: ln of green over blue) this person's skin is than most people's of its
## tone and origins: what skin_rose and skin_warmth say.
func own_hue() -> Vector2:
	return (Vector2(skin_rose, skin_warmth) - Vector2(0.5, 0.5)) * 2.0 * SKIN_OWN


## Sets the skin's two hues to what a warmth of [param warmth] was while there was but that one slider (up to version 7, and the documents
## of that time): less blue, and a little redder.
func wear_warmth_before(warmth: float) -> void:
	var w: float = _q(warmth) - 0.5  # (as a look's byte has it, whatever a document rounds it to)
	var green: float = 1.0 + w * 0.02
	skin_rose = clampf(0.5 + 0.5 * log((1.0 + w * 0.1) / green) / SKIN_OWN.x, 0.0, 1.0)
	skin_warmth = clampf(0.5 + 0.5 * log(green / (1.0 - w * 0.3)) / SKIN_OWN.y, 0.0, 1.0)


## Sets the beard's grey and the eyebrows' to what they were while the hair's was the only one (up to version 7, and the documents of that
## time).
func wear_grey_before() -> void:
	beard_grey = hair_grey
	brow_grey = BROWS_GREY_BEFORE * hair_grey


## How much redder than the two painted skins, mixed by the tone, people's skin is (ln of red over green): for anyone, by tone (0.56 of it,
## from 0.2 on, up to SKIN_RED_TONE) and by its square. The foreheads of 256 people photographed under one set of lamps (Ava-256), from fair
## to dark, against ours in the creator's light. A black man's skin was a fifth too red, a brick, when the painted skins alone told it.
## Neither age nor sex: learnt on everyday photos (FFHQ), both reddened it -- a woman of sixty was orange beside her own photo.
const SKIN_RED := Vector3(-0.045, -0.094, -0.017)
const SKIN_RED_TONE: float = 0.76
## How much more golden (ln of green over blue; y) than the two painted skins mixed by the tone (x) people's skin is, straight
## between these: brown skins are the most golden of all, fair and dark ones much less. Mixed alone, every tone was nearly as
## golden: brown skins came out greyish, and their lips mauve. How far a South Asian skin is from a European one measured
## by a spectrophotometer (Leeds-Liverpool database, Wang et al. 2015: hue angles of 60 and 54 degrees, 53 for African skins),
## which FFHQ's photos show too, whatever their light.
const SKIN_GOLD: Array[Vector2] = [Vector2(0.15, 0.0), Vector2(0.35, 0.025), Vector2(0.55, 0.105), Vector2(0.76, 0.036)]
## How much redder (x) and more golden (y) than that the skin of people of African, East Asian and South Asian origin is, at the same tone
## (the same 256: East Asian skins came out too pink, as European ones are).
const SKIN_OF_KIN: Array[Vector2] = [Vector2(0.0, 0.03), Vector2(-0.11, 0.1), Vector2(-0.07, 0.05)]


## How much of someone is of African, of East Asian and of South Asian origin, 0..1 each (the kinds SKIN_OF_KIN and
## ComplexionMaps.LINES_OF_KIN tell apart).
func kin() -> Vector3:
	var total: float = 0.0
	var south: float = 0.0
	for i in origins.size():
		total += origins[i]
		south += origins[i] if i > ORIGIN_MIDDLE_EASTERN else 0.0
	return Vector3(origins[ORIGIN_AFRICAN], origins[ORIGIN_EAST_ASIAN], south) / maxf(total, 1.0)


## What the painted skins are multiplied by (linear), all over the body, for them to be this person's (SKIN_RED, SKIN_GOLD,
## SKIN_OF_KIN, own_hue): as light.
func skin_hue() -> Vector3:
	var tone: float = (minf(skin_tone, SKIN_RED_TONE) - 0.2) / 0.56
	var gold: float = SKIN_GOLD[0].y
	for i in range(1, SKIN_GOLD.size()):
		gold = lerpf(gold, SKIN_GOLD[i].y, clampf(inverse_lerp(SKIN_GOLD[i - 1].x, SKIN_GOLD[i].x, skin_tone), 0.0, 1.0))
	var hue: Vector2 = Vector2(SKIN_RED.x + SKIN_RED.y * tone + SKIN_RED.z * tone * tone, gold) + own_hue()
	var of: Vector3 = kin()
	for k in SKIN_OF_KIN.size():
		hue += SKIN_OF_KIN[k] * of[k]
	var green: float = exp(-0.27 * hue.x + 0.06 * hue.y)  # (ComplexionNative's: red and blue count for that much of the light)
	return Vector3(green * exp(hue.x), green, green * exp(-hue.y))


## The colours lips may wear (sRGB albedos), lip_colour - 1 their position: append only, a look stores the position.
## From natural shades darker or pinker than the bare lips' to lipsticks; LIP_NAMES names them in a character's document.
const LIP_TINTS: Array[Color] = [
	Color(0.50, 0.28, 0.29), Color(0.54, 0.35, 0.32), Color(0.59, 0.35, 0.32), Color(0.56, 0.25, 0.24),
	Color(0.61, 0.29, 0.33), Color(0.56, 0.22, 0.29), Color(0.49, 0.26, 0.29), Color(0.43, 0.04, 0.09),
	Color(0.36, 0.03, 0.07), Color(0.30, 0.07, 0.14), Color(0.28, 0.11, 0.20), Color(0.36, 0.19, 0.16),
	Color(0.50, 0.09, 0.22), Color(0.50, 0.13, 0.09), Color(0.15, 0.06, 0.07),
]
const LIP_NAMES: Array[String] = ["rosewood", "nude", "peach", "coral", "pink", "rose", "mauve", "red", "deep_red", "wine",
		"plum", "brown", "fuchsia", "orange_red", "dark"]
## How much of the lips a colour worn covers, 0..1: their own shows through a little, with their creases.
const LIP_COVER: float = 0.85
## On the darkest skins (LIP_DARK_SKIN: from this tone on, whole at that one) a colour worn is as much darker (its light): it
## lets through some of the lips under it. Painted lips are 0.5 (ln) darker than the cheek on photos, black women's as the
## others'; one paint on every skin was 0.1 lighter than a black woman's cheek, and shone like a toy.
const LIP_ON_DARK: float = 0.55
const LIP_DARK_SKIN := Vector2(0.3, 0.8)
## How much shadow the lids may wear (eye_shadow), and its colours (sRGB albedos), shadow_colour their position: append only, eight at
## most. Over bare lids they are as those of FFHQ's women who wear one of that colour (told by eye: PhotoMakeup.SHADOW_HUES), drawn in the
## creator's light. SHADOW_NAMES and LINER_NAMES name them, and the lines, in a character's document.
const EYE_SHADOW_MOST: int = 7
const SHADOW_TINTS: Array[Color] = [
	Color(0.335, 0.315, 0.315), Color(0.31, 0.222, 0.205), Color(0.11, 0.14, 0.175), Color(0.22, 0.17, 0.27),
	Color(0.47, 0.31, 0.25), Color(0.55, 0.34, 0.36), Color(0.215, 0.275, 0.365), Color(0.16, 0.285, 0.215),
]
## What a channel of a tint is in the skin's shader when it is 1 (linear): lighter tints would not fit.
const SHADOW_WHITEST: float = 0.3
const SHADOW_NAMES: Array[String] = ["taupe", "brown", "charcoal", "plum", "copper", "rose", "blue", "green"]
const LINER_NAMES: Array[String] = ["none", "thin", "full", "winged"]
## The lines along the lower lashes (eye_under): under the outer half of the eye, or all along it.
const UNDER_NAMES: Array[String] = ["none", "thin", "full"]
## The catalogue's eyelashes under a mascara.
const MASCARA: String = "mascara"
## How many shades eyebrows may have of their own (brow_shade 1..BROW_SHADES: eumelanin 0 .. 1).
const BROW_SHADES: int = 15
## In how many steps they may be grey (brow_grey), and how much of the hair's grey they took before they had their own (version 7).
const BROW_GREYS: int = 7
const BROWS_GREY_BEFORE: float = 0.55
## Times redder (x, fair ones alone) and bluer (y) than a head's hair of the same pigment the eyebrows are. A head's gold comes of the many
## hairs light goes through; a brow is one layer of them on the skin. Coloured as the head, the brows of fair people were straw, olive over
## their skin, where those of 700 fair people of FFHQ's are a grey brown (2026-12-28).
const BROW_HUE := Vector2(1.1, 1.3)
## Hair without its pigments (sRGB).
const WHITE_HAIR := Color(0.72, 0.71, 0.69)

## The iris colour of each catalogue eye colour (sRGB), in "eye_colours" order: an albedo, as dark as an iris
## is. From 2 582 FFHQ eyes (face_survey/eye_measure.py): irises gather in a few families -- dark brown, amber,
## hazel, grey-blue, blue -- far less saturated than painted eyes; drawn, they are as light and as coloured over the cheeks as
## people's (PhotoAppearance.EYES_DRAWN), 0.06 (brown) to 0.15 (blue) times the skin.
const EYE_TINTS: Array[Color] = [
	Color(0.225, 0.125, 0.085),
	Color(0.305, 0.185, 0.115),
	Color(0.280, 0.253, 0.150),
	Color(0.247, 0.279, 0.251),
	Color(0.240, 0.294, 0.337),
	Color(0.304, 0.342, 0.381),
	Color(0.168, 0.242, 0.300),
	Color(0.286, 0.296, 0.305),
	Color(0.352, 0.370, 0.392),
	Color(0.145, 0.070, 0.036),
	Color(0.342, 0.203, 0.078),
	Color(0.297, 0.229, 0.143),
]


## The iris colour (sRGB).
func eye_tint() -> Color:
	return EYE_TINTS[clampi(eye_colour, 0, EYE_TINTS.size() - 1)]


## The head of hair as HairGroom grows it, or null for none.
func hair_cut() -> HairCut:
	if hair == 0:
		return null
	var grown := HairCut.from_bytes(cut.to_bytes())
	grown.round_line = is_female()
	return grown


## The beard as BeardGroom grows it, or null for none.
func beard_grown() -> BeardCut:
	if beard <= 0:
		return null
	var grown := BeardCut.from_bytes(beard_cut.to_bytes())
	grown.curl = snappedf(lerpf(BEARD_CURL.x, BEARD_CURL.y, cut.curl), 0.125)
	return grown


## The settings of beard style [param slot] (assets.beard: BeardCut.PRESETS) with [param kept] of its
## length kept (0.4 at 0 .. all at 1: as looks told it before version 4).
func beard_style_cut(slot: int, kept: float = 1.0) -> BeardCut:
	var styles: Array = catalogue()["assets"].get("beard", [])
	if slot <= 0 or slot >= styles.size():
		return BeardCut.new()
	var out: BeardCut = BeardCut.preset(String(styles[slot]["id"]))
	var metres: float = out.hair_length() * lerpf(0.4, 1.0, kept)
	out.length = clampf(pow(maxf(metres - 0.0015, 0.0) / 0.12, 1.0 / 1.6), 0.0, 1.0)
	return out


## The settings of hair style [param slot] (assets.hair: HairCut.PRESETS) with [param kept] of its length
## kept (0.4 at 0 .. all at 1: as looks told it before version 4).
func style_cut(slot: int, kept: float = 1.0) -> HairCut:
	var styles: Array = catalogue()["assets"].get("hair", [])
	if slot <= 0 or slot >= styles.size():
		return HairCut.new()
	var out: HairCut = HairCut.preset(String(styles[slot]["id"]))
	out.set_top_length(out.top_length() * lerpf(0.4, 1.0, kept))
	return out


## Hair colour from its pigments: eumelanin (blond -> black), pheomelanin (red), grey (age).
func hair_colour() -> Color:
	return pigment_colour(hair_eumelanin, hair_pheomelanin, hair_grey)


## The beard's: the hair's pigments, and a grey of its own.
func beard_colour() -> Color:
	return pigment_colour(hair_eumelanin, hair_pheomelanin, beard_grey)


## The eyebrows' colour (sRGB) before their own darkening (CharacterMaterials): the hair's pigments, or their own shade's
## (brow_shade: its eumelanin, with the hair's red), as light as it but less golden (BROW_HUE), and a grey of their own. With a
## [param grey] of 0, their pigment alone, among which the white hairs are drawn (human_hair_strands.gdshaderinc): taken back out of the
## mixed colour, a white head's was lost, and its brows were slate.
func brow_colour(grey: float = brow_grey) -> Color:
	var own: float = hair_eumelanin if brow_shade == 0 else float(brow_shade - 1) / float(BROW_SHADES - 1)
	var hair_like: Color = pigment_colour(own, hair_pheomelanin, 0.0).srgb_to_linear()
	var hue := Color(hair_like.r * lerpf(BROW_HUE.x, 1.0, smoothstep(0.3, 0.7, own)), hair_like.g, hair_like.b * BROW_HUE.y)
	var as_light: Color = hue * (hair_like.get_luminance() / hue.get_luminance())
	return Color(as_light.r, as_light.g, as_light.b).linear_to_srgb().lerp(WHITE_HAIR, grey)


## The lips' colour worn (sRGB, an albedo) and how much of the lips it covers (alpha); alpha 0 for bare lips.
func lip_tint() -> Color:
	if lip_colour == 0:
		return Color(0.0, 0.0, 0.0, 0.0)
	var kept: float = _worn_on_skin()
	return Color((LIP_TINTS[lip_colour - 1].srgb_to_linear() * kept).linear_to_srgb(), LIP_COVER)


## How light a colour worn is on this skin, over the lightest ones (LIP_ON_DARK).
func _worn_on_skin() -> float:
	return lerpf(1.0, LIP_ON_DARK, smoothstep(LIP_DARK_SKIN.x, LIP_DARK_SKIN.y, skin_tone))


## The eyes' make-up in one number, as the skin's shader takes it (human_skin_detail, face_motion.w): 0 for none; else five bits for
## each of its colour's three channels (the square root of what it reflects, over SHADOW_WHITEST), three for how much shadow, two for the
## line, two for that under the eye. A whole number a 32-bit float holds.
func eye_paint() -> float:
	if eye_shadow == 0 and eye_liner == 0 and eye_under == 0:
		return 0.0
	var tint: Color = SHADOW_TINTS[shadow_colour].srgb_to_linear() * _worn_on_skin() / SHADOW_WHITEST
	return float(_five_bits(tint.r) | (_five_bits(tint.g) << 5) | (_five_bits(tint.b) << 10) | (eye_shadow << 15) | (eye_liner << 18)
			| (eye_under << 20))


static func _five_bits(channel: float) -> int:
	return clampi(roundi(31.0 * sqrt(channel)), 0, 31)


## The colour (sRGB) of hair of these pigments.
static func pigment_colour(hair_eumelanin: float, hair_pheomelanin: float, hair_grey: float) -> Color:
	# By the hue of hair over that of the skin beside it, which no photo's light changes, on FFHQ's photos of hair read so dark and so red
	# (hair_hue.py): golden, then chestnut. Told by how light the hair of a photo is, whatever its pigment, hair in the sun and grey hair
	# were counted among the fair: blond was a pink beige and brown a mauve, 30 % too blue.
	var blond := Color(0.718, 0.628, 0.5)
	var dark := Color(0.047, 0.028, 0.022)
	var red := Color(0.467, 0.276, 0.12).lerp(Color(0.326, 0.157, 0.122), hair_eumelanin)
	var c: Color = blond.lerp(dark, pow(hair_eumelanin, 0.7))
	c = c.lerp(red, hair_pheomelanin * (1.0 - hair_eumelanin * 0.4))
	return c.lerp(WHITE_HAIR, hair_grey)


## The expression lines of a typical face of [param age] years (0..1): where a woman's are deeper than a man's, or less so, and how fast
## each comes, is ComplexionMaps' to say.
static func wrinkles_at(age: float) -> float:
	return clampf((age - WRINKLES_FROM_YEARS) / (WRINKLES_FULL_AT_YEARS - WRINKLES_FROM_YEARS), 0.0, 1.0)


## The shadows under the eyes of a typical face of [param age] years (0..1): they deepen from 30 to 70.
static func eye_bags_at(age: float) -> float:
	return 0.2 + 0.4 * clampf((age - 30.0) / 40.0, 0.0, 1.0)


## Skin details that suit the body as it is (age, tone): a look made before they existed, a preset.
func skin_defaults() -> void:
	var age: float = years()
	freckles = 0.0
	moles = 0.3
	wrinkles = wrinkles_at(age)
	redness = 0.35 * (1.0 - skin_tone * 0.7)
	eye_bags = eye_bags_at(age)
	unevenness = 0.3


## The look's sliders of the body (those of no FACE_TABS tab): { id: value }. What a face made from a photo keeps of
## the character it is made over.
func body_modifiers() -> Dictionary:
	var sliders: Array = catalogue()["modifiers"]
	var out: Dictionary = {}
	for id: int in modifiers:
		if id >= 0 and id < sliders.size() and not FACE_TABS.has(sliders[id]["tab"]):
			out[id] = modifiers[id]
	return out


## The origin the look has most of (a position in the catalogue's list).
func main_origin() -> int:
	var most: int = 0
	for i in ORIGINS:
		if origins[i] > origins[most]:
			most = i
	return most


## The skin tone the look's origins tend to (ORIGIN_TONES, by their weights; a middle one with no origin chosen).
func origin_tone() -> float:
	var tone: float = 0.0
	var weight: float = 0.0
	for i in ORIGINS:
		tone += origins[i] * ORIGIN_TONES[i]
		weight += origins[i]
	return lerpf(0.2, tone / maxf(weight, 0.001), clampf(weight, 0.0, 1.0))


# --- random looks --------------------------------------------------------------------------------------

## A plausible adult, the same for the same seed on every machine (RandomLook): who a non-player character or a player
## without a saved look appears as. [param age] (its slider's value, 0..1): of that age whoever it is, below 0 of their own.
static func random(seed_value: int, age: float = -1.0) -> CharacterAppearance:
	return RandomLook.draw(seed_value, age)


## [param list] ([[position, tint]...]) made canonical: garments the catalogue has, each once, tints on 0..255,
## each left out when it cannot be worn with one kept before it (GarmentRules), at most MAX_GARMENTS, sorted.
static func _canonical_garments(list: Array) -> Array:
	var entries: Array = garment_entries()
	var kept: Array = []
	var seen: Dictionary = {}
	for g: Variant in list:
		if not g is Array or (g as Array).size() < 2:
			continue
		var i: int = int(g[0])
		if i < 0 or i >= entries.size() or seen.has(i) or String(entries[i]["id"]) == "none":
			continue
		var compatible: bool = true
		for k: Array in kept:
			if GarmentRules.conflict(entries[k[0]], entries[i]) != "":
				compatible = false
				break
		if not compatible or kept.size() >= MAX_GARMENTS:
			continue
		seen[i] = true
		kept.append([i, clampi(int(g[1]), 0, 255)])
	kept.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	return kept


## [param list] made canonical (_canonical_garments), then never naked: for each of the COVERED_ZONES it leaves
## bare, the garment covering that zone that goes with what is worn -- of the lowest layer, suiting
## [param gender] ("male" / "female") when one does, the first in the catalogue -- put on.
static func dressed(list: Array, gender: String) -> Array:
	var out: Array = _canonical_garments(list)
	var added: bool = false
	for zone: String in COVERED_ZONES:
		if not bare_zones(out).has(zone):  # worn, or covered by what the zone before got (a suit)
			continue
		var pick: int = _cover_for(out, zone, gender)
		if pick < 0:
			pick = _cover_for(out, zone, "")
		if pick >= 0:
			out.push_front([pick, 0])  # first: kept by _canonical_garments even with MAX_GARMENTS worn
			added = true
	return _canonical_garments(out) if added else out


## The COVERED_ZONES nothing in [param list] ([[position, tint]...]) covers.
static func bare_zones(list: Array) -> Array:
	var entries: Array = garment_entries()
	return COVERED_ZONES.filter(func(zone: String) -> bool:
		return not list.any(func(g: Array) -> bool:
			return int(g[0]) >= 0 and int(g[0]) < entries.size() and covers(entries[g[0]], zone)))


## Whether the garment [param entry] covers the whole GDD zone [param zone] (or the whole body): one side of
## it does not (a holster on the right leg, "8D").
static func covers(entry: Dictionary, zone: String) -> bool:
	return (entry.get("zones", []) as Array).any(func(z: Variant) -> bool: return str(z) == zone or str(z) == "0")


## The garment that covers [param zone] and goes with [param worn], of the lowest layer, suiting [param gender]
## (any garment when ""), the first in the catalogue; -1 when none does.
static func _cover_for(worn: Array, zone: String, gender: String) -> int:
	var entries: Array = garment_entries()
	var best: int = -1
	for i in entries.size():
		var e: Dictionary = entries[i]
		if String(e["id"]) == "none" or not covers(e, zone):
			continue
		if gender != "" and e.get("gender", "any") != gender and e.get("gender", "any") != "any":
			continue
		if not worn.all(func(g: Array) -> bool: return GarmentRules.conflict(entries[g[0]], e) == ""):
			continue
		if best < 0 or int(e.get("layer", 1)) < int(entries[best].get("layer", 1)):
			best = i
	return best


## The catalogue entries of the garments worn, inside out (GarmentRules.stack_order): the order they are drawn in.
func worn_garments() -> Array:
	var entries: Array = garment_entries()
	var out: Array = []
	for g: Array in garments:
		if int(g[0]) < entries.size():
			out.append(entries[g[0]])
	return GarmentRules.stack_order(out)


## Whether a garment worn hides [param what] ("hair", "beard", "face").
func garments_hide(what: String) -> bool:
	for e: Dictionary in worn_garments():
		if (e.get("hides", []) as Array).has(what):
			return true
	return false


## A random look seeded by a text (a player or NPC uuid): the same text, the same person everywhere.
static func from_uuid(uuid: String) -> CharacterAppearance:
	return random(fnv1a(uuid.to_utf8_buffer()))


# --- presets -------------------------------------------------------------------------------------------

## A named starting look: "default_male", "default_female" (anything else is the man).
static func preset(preset_name: String) -> CharacterAppearance:
	var a := CharacterAppearance.new()
	a.origins[2] = 0.6
	a.skin_tone = 0.15
	a.hair_eumelanin = 0.75
	var female: bool = preset_name == "default_female"
	a.macros["gender"] = 0.0 if female else 1.0
	a.macros["age"] = HumanMacros.age_of(28.0)
	a.macros["height"] = 0.4 if female else 0.55
	a.hair = slot_of("hair", "bob" if female else "swept_back")
	a.cut = a.style_cut(a.hair)
	a.eyebrows = slot_of("eyebrows", "eyebrows007" if female else "eyebrows002")
	a.brow_density = 0.75
	for i: int in outfit_garments(slot_of("outfit", "female_casual02" if female else "male_casual02")):
		a.garments.append([i, 0])
	a.skin_defaults()
	var face: Dictionary = FacePopulation.mean_face(a.origins, a.macros["gender"], a.years())
	for key: String in face:
		a.modifiers[modifier_id(key)] = face[key]
	a.canonicalise()
	a.skin_seed = a.seed_of_shape()
	return a


# --- helpers -------------------------------------------------------------------------------------------

static func _q(v: float) -> float:
	return roundf(clampf(v, 0.0, 1.0) * 255.0) / 255.0


static func _u8(v: float) -> int:
	return int(roundf(clampf(v, 0.0, 1.0) * 255.0))


static func _s8(v: float) -> int:
	return int(roundf(clampf(v, -1.0, 1.0) * 127.0))


static func _slot(value: int, count: int) -> int:
	return clampi(value, 0, maxi(count - 1, 0))
