class_name CharacterDocument
extends RefCounted

## A character's look as a lasting JSON document: what the backend keeps, what a player exports or imports.
## Unlike the replicated string (CharacterAppearance.encode: positions in the catalogue, for the network), every
## choice here is named -- a slider by its key, a hair style, a beard, eyebrows, a garment or an eye colour by its
## catalogue id, an origin by its name, a parting / tie / beard shape by its enum name -- so a reordered or pruned
## catalogue never turns a saved character into someone else.
##
##   {"format": "dyingstar.character", "version": 1, "written_by": "<game version>",
##    "body": {gender, age, height}, "origins": {name: weight}, "skin": {tone, warmth, dimples, freckles, ..., seed},
##    "eyes": {"colour": id, "shadow": 0..1, "shadow_colour": name, "liner": name, "under": name},
##    "hair": {style, eumelanin, pheomelanin, grey, "cut": {..., part, tie}},
##    "eyebrows": id, "eyebrow_shade": 0..15, "eyebrow_density": 0..1, "eyebrow_thickness": 0..1, "eyebrow_grey": 0..1,
##    "eyelashes": id, "lips": name, "beard": {style, grey, "cut": {..., shape}},
##    "garments": [{"id": id, "tint": 0..255}, ...], "sliders": {key: value}}
##
## "eyebrow_shade" (0 = the hair's colour) and "lips" (CharacterAppearance.LIP_NAMES, "bare" for none) came later, with no
## new version: a document without them has brows of the hair's colour and bare lips. So did the skin's flaws (0 without
## them), its "seed" (without one, that of its shape, which placed its marks: CharacterAppearance.seed_before) and
## "eyebrow_density" (without it, brows as full as they were drawn by then: CharacterAppearance.BROWS_BEFORE) and
## "eyebrow_thickness" (0.5, the usual, without it). And so did the eyes' make-up, none without it: "shadow" (a share of the most),
## "shadow_colour" (CharacterAppearance.SHADOW_NAMES), "liner" (LINER_NAMES), "under" (UNDER_NAMES). A document without a "grey" for
## the beard has both it and the eyebrows as grey as they were by then, from the hair's (CharacterAppearance.wear_grey_before). The
## "length" older ones give their hair and their beard is always 1: the cuts have their own.
##
## Version 2 wears garments; version 1 had one "outfit" (CharacterMigrations turns it into its garments).
##
## Values are floats rounded to 1e-3 (every one lives on a byte grid: k / 255 or k / 127, which 1e-3 keeps
## exactly), origins and sliders at 0 are left out. Reading is forgiving: a missing field takes its default, an
## unknown name (a slider or a style since removed) is skipped with a warning; only a document of another format or
## of a NEWER version than this game is refused. An older version goes through CharacterMigrations first.

const FORMAT: String = "dyingstar.character"
## The document's current version: 1 + CharacterMigrations.steps().size() (a test holds them together).
const VERSION: int = 2
## "lips" of a look that wears no colour on them.
const BARE_LIPS: String = "bare"
## Decimals kept on every value.
const DECIMALS: float = 1000.0
const HAIR_CUT_FIELDS: Array[String] = ["length", "sides", "volume", "curl", "density", "fringe", "recession",
		"crown_bald", "low_line", "flyaways"]
const BEARD_CUT_FIELDS: Array[String] = ["moustache", "chin", "cheeks", "neck", "length", "density", "connect"]


## The document of [param look] (canonicalised first).
static func to_document(look: CharacterAppearance) -> Dictionary:
	look.canonicalise()
	var cat: Dictionary = CharacterAppearance.catalogue()
	var body: Dictionary = {}
	for m: String in HumanMacros.MACROS:
		body[m] = _r(look.macros[m])
	var origins: Dictionary = {}
	for i in CharacterAppearance.ORIGINS:
		if look.origins[i] > 0.0 and i < (cat["origins"] as Array).size():
			origins[String(cat["origins"][i])] = _r(look.origins[i])
	var skin: Dictionary = {"tone": _r(look.skin_tone), "warmth": _r(look.skin_warmth), "rose": _r(look.skin_rose),
			"dimples": _r(look.dimples)}
	for detail: StringName in CharacterAppearance.SKIN_DETAILS + CharacterAppearance.SKIN_FLAWS:
		skin[String(detail)] = _r(look.get(detail))
	skin["foundation"] = _r(look.foundation)
	skin["blush"] = _r(look.blush)
	skin["seed"] = look.skin_seed
	var hair_cut: Dictionary = {}
	for field in HAIR_CUT_FIELDS:
		hair_cut[field] = _r(look.cut.get(field))
	hair_cut["part"] = HairCut.Part.keys()[look.cut.part]
	hair_cut["tie"] = HairCut.Tie.keys()[look.cut.tie]
	var beard_cut: Dictionary = {}
	for field in BEARD_CUT_FIELDS:
		beard_cut[field] = _r(look.beard_cut.get(field))
	beard_cut["shape"] = BeardCut.Shape.keys()[look.beard_cut.shape]
	var sliders: Dictionary = {}
	var ids: Array = look.modifiers.keys()
	ids.sort()
	for id: int in ids:
		sliders[String(cat["modifiers"][id]["key"])] = _r(look.modifiers[id])
	return {
		"format": FORMAT, "version": VERSION,
		"written_by": str(ProjectSettings.get_setting("application/config/version", "")),
		"body": body, "origins": origins, "skin": skin,
		"eyes": {"colour": _id(cat["eye_colours"], look.eye_colour),
				"shadow": _r(float(look.eye_shadow) / CharacterAppearance.EYE_SHADOW_MOST),
				"shadow_colour": CharacterAppearance.SHADOW_NAMES[look.shadow_colour],
				"liner": CharacterAppearance.LINER_NAMES[look.eye_liner], "under": CharacterAppearance.UNDER_NAMES[look.eye_under]},
		"hair": {"style": _asset("hair", look.hair), "eumelanin": _r(look.hair_eumelanin),
				"pheomelanin": _r(look.hair_pheomelanin), "grey": _r(look.hair_grey), "cut": hair_cut},
		"eyebrows": _asset("eyebrows", look.eyebrows), "eyelashes": _asset("eyelashes", look.eyelashes),
		"eyebrow_shade": look.brow_shade, "eyebrow_density": _r(look.brow_density), "eyebrow_thickness": _r(look.brow_thickness),
		"eyebrow_grey": _r(look.brow_grey),
		"lips": BARE_LIPS if look.lip_colour == 0 else CharacterAppearance.LIP_NAMES[look.lip_colour - 1],
		"beard": {"style": _asset("beard", look.beard), "grey": _r(look.beard_grey), "cut": beard_cut},
		"garments": _garments(look),
		"sliders": sliders,
	}


## [param doc] read back: {"look": CharacterAppearance or null, "from": the version it was written in,
## "warnings": Array of String (names skipped...), "error": "" or why it was refused}.
## [param with_steps]: CharacterMigrations.migrate's (null: the game's).
static func from_document(doc: Variant, with_steps: Variant = null) -> Dictionary:
	var out: Dictionary = {"look": null, "from": 0, "warnings": [], "error": ""}
	if not doc is Dictionary or String((doc as Dictionary).get("format", "")) != FORMAT:
		out["error"] = "not a %s document" % FORMAT
		return out
	var migrated: Dictionary = CharacterMigrations.migrate(doc, with_steps)
	out["from"] = migrated["from"]
	if migrated["error"] != "":
		out["error"] = migrated["error"]
		return out
	var d: Dictionary = migrated["doc"]
	var warnings: Array = out["warnings"]
	var cat: Dictionary = CharacterAppearance.catalogue()
	var look := CharacterAppearance.new()
	var body: Dictionary = _dict(d, "body")
	for m: String in HumanMacros.MACROS:
		look.macros[m] = _f(body, m, look.macros[m])
	var origins: Dictionary = _dict(d, "origins")
	for origin: Variant in origins:
		var i: int = (cat["origins"] as Array).find(String(origin))
		if i < 0 or i >= CharacterAppearance.ORIGINS:
			warnings.append("unknown origin '%s'" % origin)
			continue
		look.origins[i] = _f(origins, origin, 0.0)
	var skin: Dictionary = _dict(d, "skin")
	look.skin_tone = _f(skin, "tone", look.skin_tone)
	if skin.has("rose"):
		look.skin_warmth = _f(skin, "warmth", look.skin_warmth)
		look.skin_rose = _f(skin, "rose", look.skin_rose)
	else:  # written while there was but one slider for the skin's hue
		look.wear_warmth_before(_f(skin, "warmth", 0.5))
	look.dimples = _f(skin, "dimples", look.dimples)
	for detail: StringName in CharacterAppearance.SKIN_DETAILS + CharacterAppearance.SKIN_FLAWS:
		look.set(detail, _f(skin, String(detail), look.get(detail)))
	look.foundation = _f(skin, "foundation", 0.0)
	look.blush = _f(skin, "blush", 0.0)
	var eyes: Dictionary = _dict(d, "eyes")
	look.eye_colour = _find(cat["eye_colours"], eyes.get("colour"), "eye colour", warnings)
	look.eye_shadow = roundi(_f(eyes, "shadow", 0.0) * CharacterAppearance.EYE_SHADOW_MOST)
	look.shadow_colour = _find(CharacterAppearance.SHADOW_NAMES, eyes.get("shadow_colour"), "eye shadow", warnings)
	look.eye_liner = _find(CharacterAppearance.LINER_NAMES, eyes.get("liner"), "eye liner", warnings)
	look.eye_under = _find(CharacterAppearance.UNDER_NAMES, eyes.get("under"), "line under the eyes", warnings)
	var hair: Dictionary = _dict(d, "hair")
	look.hair = _find_asset("hair", hair.get("style"), warnings)
	look.hair_eumelanin = _f(hair, "eumelanin", look.hair_eumelanin)
	look.hair_pheomelanin = _f(hair, "pheomelanin", look.hair_pheomelanin)
	look.hair_grey = _f(hair, "grey", look.hair_grey)
	var hair_cut: Dictionary = _dict(hair, "cut")
	for field in HAIR_CUT_FIELDS:
		look.cut.set(field, _f(hair_cut, field, look.cut.get(field)))
	look.cut.part = _enum(HairCut.Part, hair_cut.get("part"), look.cut.part, "parting", warnings)
	look.cut.tie = _enum(HairCut.Tie, hair_cut.get("tie"), look.cut.tie, "tie", warnings)
	look.eyebrows = _find_asset("eyebrows", d.get("eyebrows"), warnings)
	look.eyelashes = _find_asset("eyelashes", d.get("eyelashes"), warnings)
	look.brow_shade = int(d.get("eyebrow_shade", 0)) if typeof(d.get("eyebrow_shade")) in [TYPE_INT, TYPE_FLOAT] else 0
	look.brow_density = _f(d, "eyebrow_density", CharacterAppearance.BROWS_BEFORE)
	look.brow_thickness = _f(d, "eyebrow_thickness", 0.5)
	var lips: Variant = d.get("lips", BARE_LIPS)
	if typeof(lips) == TYPE_STRING and String(lips) != BARE_LIPS:
		look.lip_colour = CharacterAppearance.LIP_NAMES.find(String(lips)) + 1
		if look.lip_colour == 0:
			warnings.append("unknown lips colour '%s'" % lips)
	var beard: Dictionary = _dict(d, "beard")
	look.beard = _find_asset("beard", beard.get("style"), warnings)
	if beard.has("grey"):
		look.beard_grey = _f(beard, "grey", look.beard_grey)
		look.brow_grey = _f(d, "eyebrow_grey", look.brow_grey)
	else:
		look.wear_grey_before()
	var beard_cut: Dictionary = _dict(beard, "cut")
	for field in BEARD_CUT_FIELDS:
		look.beard_cut.set(field, _f(beard_cut, field, look.beard_cut.get(field)))
	look.beard_cut.shape = _enum(BeardCut.Shape, beard_cut.get("shape"), look.beard_cut.shape, "beard shape", warnings)
	var worn: Variant = d.get("garments")
	for g: Variant in (worn if worn is Array else []):
		var id: String = String((g as Dictionary).get("id", "")) if g is Dictionary else String(g)
		var i: int = CharacterAppearance.garment_index(id)
		if i == -1:
			warnings.append("unknown garment '%s'" % id)
			continue
		var tint: Variant = (g as Dictionary).get("tint", 0) if g is Dictionary else 0
		look.garments.append([i, int(tint) if tint is int or tint is float else 0])
	var sliders: Dictionary = _dict(d, "sliders")
	for key: Variant in sliders:
		var id: int = CharacterAppearance.modifier_id(String(key))
		if id < 0:
			warnings.append("unknown slider '%s'" % key)
			continue
		look.modifiers[id] = _f(sliders, key, 0.0)
	look.canonicalise()
	var seeded: Variant = skin.get("seed")
	look.skin_seed = int(seeded) & 0xFFFFFFFF if seeded is int or seeded is float else look.seed_before()
	out["look"] = look
	return out


## A look from text a player or the backend gives: a document (JSON), or the replicated string of any version
## CharacterAppearance.decode reads (an old save or a shared code). Same result as from_document; "from" is
## the document version, or "compact v<N>" for a replicated string.
static func parse(text: String) -> Dictionary:
	var trimmed: String = text.strip_edges()
	if trimmed.begins_with("{"):
		var json := JSON.new()
		if json.parse(trimmed) != OK:
			return {"look": null, "from": 0, "warnings": [],
					"error": "not JSON: %s (line %d)" % [json.get_error_message(), json.get_error_line()]}
		return from_document(json.data)
	var look: CharacterAppearance = CharacterAppearance.decode(trimmed)
	if look == null:
		return {"look": null, "from": 0, "warnings": [], "error": "neither a document nor a look code"}
	var version: int = Marshalls.base64_to_raw(_padded(trimmed))[0]
	return {"look": look, "from": "compact v%d" % version, "warnings": [], "error": ""}


## The document as text (keys sorted: the same look always writes the same bytes).
static func stringify(doc: Dictionary) -> String:
	return JSON.stringify(doc, "\t", true)


static func _r(v: Variant) -> float:
	return roundf(float(v) * DECIMALS) / DECIMALS


static func _id(list: Array, slot: int) -> String:
	if slot < 0 or slot >= list.size():
		return ""
	var entry: Variant = list[slot]
	return String(entry["id"]) if entry is Dictionary else String(entry)


static func _garments(look: CharacterAppearance) -> Array:
	var entries: Array = CharacterAppearance.garment_entries()
	var out: Array = []
	for g: Array in look.garments:
		out.append({"id": String(entries[g[0]]["id"]), "tint": int(g[1])})
	return out


static func _asset(kind: String, slot: int) -> String:
	return _id(CharacterAppearance.catalogue()["assets"].get(kind, []), slot)


static func _find(list: Array, name: Variant, what: String, warnings: Array) -> int:
	if name == null:
		return 0
	for i in list.size():
		if _id(list, i) == String(name):
			return i
	warnings.append("unknown %s '%s'" % [what, name])
	return 0


static func _find_asset(kind: String, name: Variant, warnings: Array) -> int:
	return _find(CharacterAppearance.catalogue()["assets"].get(kind, []), name, kind, warnings)


static func _enum(values: Dictionary, name: Variant, fallback: int, what: String, warnings: Array) -> int:
	if name == null:
		return fallback
	if values.has(String(name)):
		return int(values[String(name)])
	warnings.append("unknown %s '%s'" % [what, name])
	return fallback


static func _dict(d: Dictionary, key: String) -> Dictionary:
	var v: Variant = d.get(key)
	return v if v is Dictionary else {}


static func _f(d: Dictionary, key: Variant, fallback: Variant) -> float:
	var v: Variant = d.get(key)
	return float(v) if v is float or v is int else float(fallback)


static func _padded(text: String) -> String:
	var b64: String = text.replace("-", "+").replace("_", "/")
	while b64.length() % 4 != 0:
		b64 += "="
	return b64
