class_name LookFields
extends RefCounted

## Every field of a look the character creator edits, by a stable key, and the creator's random draws over them:
## a line's die, a menu's "Random", "All random" and "Vary", each leaving the LOCKED fields as they are. (A locked face is
## the same person's: where the sex, the age or the origins change, it goes along as when the creator's own sliders move
## them, FacePopulation.)
##
## Keys: "macro:gender|age|height", "origin:<i>", "mod:<catalogue key>" (a slider), "axis:<id>" (an overall shape
## axis, FaceAxes: kept by its position, its sliders moved back along it), "prop:<property>" (skin, hair colour,
## eyebrows, eyelashes, eye colour), "hair_style" / "beard_style" (the asset and the whole cut it starts),
## "cut:<field>" / "beard_cut:<field>", "garment:<zone>:<layer>" (an outfit picker's garments).
##
## Coherent draws: a draw that does not touch the sex nor the origins takes its values from a random look of the
## same sex and main origin (random_like), and of the same age unless that is drawn too, so a skin, a head of hair or a
## face drawn goes with the character.

const FACE_TABS: Array = ["head", "eyes", "nose", "mouth", "jaw", "ears"]
const FLAME_TAB: String = "flame"
const SKIN_PROPS: Array = ["skin_tone", "skin_warmth", "skin_rose", "freckles", "moles", "wrinkles", "redness", "eye_bags", "unevenness",
	"dimples", "blemishes", "vessels", "scars", "pores", "skin_seed", "foundation", "blush", "lip_colour"]
## The make-up of the eyes: colours of the skin too, but set beside the eyes' own.
const EYE_PROPS: Array = ["eye_colour", "eye_shadow", "shadow_colour", "eye_liner", "eyelashes"]
const HAIR_COLOUR_PROPS: Array = ["hair_eumelanin", "hair_pheomelanin", "hair_grey"]
const CUT_FIELDS: Array = ["length", "sides", "volume", "curl", "density", "fringe", "recession", "crown_bald", "low_line",
	"flyaways", "part", "tie"]
const BEARD_FIELDS: Array = ["length", "moustache", "chin", "cheeks", "neck", "connect", "density", "shape"]
## A catalogue face slider's spread when drawn alone (stored value), where face_stats.json does not measure it.
const FACE_SPREAD: float = 0.2
## "Vary": each field moved by a normal draw of this deviation (stored units); a face slider by VARY_FACE of its spread.
const VARY_FACE: float = 0.3
const VARY_FLAME: float = 0.05
const VARY_BODY: float = 0.08
const VARY_COLOUR: float = 0.04
const VARY_CUT: float = 0.05
## random_like: seeds tried for a look of the asked sex and origin (7 South Asian origins: ~1 in 84).
const LIKE_TRIES: int = 800
const LIKE_STRIDE: int = 1000003
const FACE_STATS_PATH: String = "res://assets/_universe/characters/human/face_stats.json"

static var _spread: Dictionary = {}


## The keys of a creator menu ([param tab], [param subtab]), in the order its lines show them.
static func menu_keys(tab: StringName, subtab: StringName) -> Array:
	var keys: Array = []
	match tab:
		&"body":
			if subtab == &"shape":
				keys.append_array(["macro:gender", "macro:age", "macro:height"])
				keys.append_array(_mod_keys("shape"))
				for i in CharacterAppearance.ORIGINS:
					keys.append("origin:%d" % i)
			else:
				keys.append_array(_mod_keys(String(subtab)))
		&"face":
			if subtab == &"overall":
				for axis: Array in FaceAxes.axes():
					keys.append("axis:%s" % axis[0])
				keys.append_array(_mod_keys(FLAME_TAB))  # what the axes move: drawn and locked with them
			else:
				keys.append_array(_mod_keys(String(subtab)))
		&"skin":
			for p: String in SKIN_PROPS:
				keys.append("prop:" + p)
		&"hair":
			keys.append("hair_style")
			for f: String in CUT_FIELDS:
				keys.append("cut:" + f)
			for p: String in HAIR_COLOUR_PROPS:
				keys.append("prop:" + p)
			keys.append("beard_style")
			for f: String in BEARD_FIELDS:
				keys.append("beard_cut:" + f)
			keys.append_array(["prop:eyebrows", "prop:brow_shade", "prop:brow_density", "prop:brow_thickness"])
		&"eyes":
			for p: String in EYE_PROPS:
				keys.append("prop:" + p)
		&"outfit":
			for zone: Array in CharacterCreator.GARMENT_ZONES:
				for layer in CharacterCreator.GARMENT_LAYERS.size():
					if not garment_choices(String(zone[0]), layer).is_empty():
						keys.append("garment:%s:%d" % [zone[0], layer])
	return keys


## Every key of every menu.
static func all_keys() -> Array:
	var keys: Array = []
	for tab: StringName in CharacterCreator.TABS:
		var subs: Dictionary = CharacterCreator.SUBTABS.get(tab, {&"": ""})
		for sub: StringName in subs:
			for k: String in menu_keys(tab, sub):
				if not keys.has(k):
					keys.append(k)
	return keys


## The garments (catalogue positions) an outfit picker offers: zone [param zone] (a GDD zone's first character),
## layer [param layer].
static func garment_choices(zone: String, layer: int) -> Array[int]:
	var choices: Array[int] = []
	var entries: Array = CharacterAppearance.garment_entries()
	for i in entries.size():
		var e: Dictionary = entries[i]
		var zones: Array = e.get("zones", [])
		if String(e["id"]) == "none" or zones.is_empty() or int(e.get("layer", 1)) != layer:
			continue
		if String(zones[0]).left(1) == zone:
			choices.append(i)
	return choices


## The value of [param key] in [param look] (to compare two looks; a garment key gives its worn positions).
static func value(look: CharacterAppearance, key: String) -> Variant:
	var kind: String = key.get_slice(":", 0)
	var name: String = key.substr(kind.length() + 1)
	match kind:
		"macro":
			return float(look.macros.get(name, 0.0))
		"origin":
			return look.origins[int(name)]
		"mod":
			return float(look.modifiers.get(CharacterAppearance.modifier_id(name), 0.0))
		"axis":
			return FaceAxes.value_of(look, _axis(name))
		"prop":
			return look.get(name)
		"cut":
			return look.cut.get(name)
		"beard_cut":
			return look.beard_cut.get(name)
		"hair_style":
			return look.hair
		"beard_style":
			return look.beard
		"garment":
			var choices: Array[int] = garment_choices(name.get_slice(":", 0), int(name.get_slice(":", 1)))
			var worn: Array = []
			for g: Array in look.garments:
				if choices.has(int(g[0])):
					worn.append(int(g[0]))
			return worn
	return null


## [param key]'s value from [param from] into [param to]. An axis moves [param to] along its direction to
## [param from]'s position; a style brings its whole cut; a garment row its garments (dressed() is for the caller).
static func copy(from: CharacterAppearance, to: CharacterAppearance, key: String) -> void:
	var kind: String = key.get_slice(":", 0)
	var name: String = key.substr(kind.length() + 1)
	match kind:
		"macro":
			to.macros[name] = from.macros.get(name, to.macros.get(name, 0.0))
		"origin":
			to.origins[int(name)] = from.origins[int(name)]
		"mod":
			var id: int = CharacterAppearance.modifier_id(name)
			if from.modifiers.has(id):
				to.modifiers[id] = from.modifiers[id]
			else:
				to.modifiers.erase(id)
		"axis":
			var axis: Array = _axis(name)
			for i in 3:  # (a slider may stop at the end of its travel)
				FaceAxes.move(to, axis, FaceAxes.value_of(from, axis) - FaceAxes.value_of(to, axis))
		"prop":
			to.set(name, from.get(name))
		"cut":
			to.cut.set(name, from.cut.get(name))
		"beard_cut":
			to.beard_cut.set(name, from.beard_cut.get(name))
		"hair_style":
			to.hair = from.hair
			to.cut = HairCut.from_bytes(from.cut.to_bytes())
			to.hair_length = from.hair_length
		"beard_style":
			to.beard = from.beard
			to.beard_cut = BeardCut.from_bytes(from.beard_cut.to_bytes())
			to.beard_length = from.beard_length
		"garment":
			var choices: Array[int] = garment_choices(name.get_slice(":", 0), int(name.get_slice(":", 1)))
			var kept: Array = to.garments.filter(func(g: Array) -> bool: return not choices.has(int(g[0])))
			for g: Array in from.garments:
				if choices.has(int(g[0])):
					kept.push_front([int(g[0]), int(g[1])])
			to.garments = kept


## [param current] with the fields of [param keys] drawn again, the [param locks] ({key: true}) kept: a line's die
## (one key), a menu's "Random" (its keys), "All random" (all_keys). Deterministic for a [param seed_value].
static func draw(current: CharacterAppearance, keys: Array, locks: Dictionary, seed_value: int) -> CharacterAppearance:
	var free: Array = keys.filter(func(k: String) -> bool: return not locks.get(k, false))
	var identity: bool = free.any(func(k: String) -> bool: return k == "macro:gender" or k.begins_with("origin:"))
	var age: float = -1.0 if free.has("macro:age") else float(current.macros["age"])
	var drawn: CharacterAppearance
	if identity:
		drawn = CharacterAppearance.random(seed_value, age)
		# what of the sex and the origins is locked is the character's: drawn again with them
		if locks.get("macro:gender", false) or _origins_locked(locks):
			drawn = random_like(seed_value, int(current.is_female()) if locks.get("macro:gender", false) else -1,
					current.main_origin() if _origins_locked(locks) else -1, age)
	else:
		drawn = random_like(seed_value, int(current.is_female()), current.main_origin(), age)
	var whole: bool = keys.size() >= all_keys().size()
	var out: CharacterAppearance = drawn.duplicate_appearance() if whole else current.duplicate_appearance()
	if not whole:
		for k: String in free:
			copy(drawn, out, k)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([seed_value, "face sliders"])
		for k: String in free:
			if k.begins_with("mod:") and _is_face_slider(k):
				_draw_face_slider(current, out, k, rng)
	_restore(current, out, locks, keys)
	if not whole:
		_carry_face(current, out, free, drawn)
	elif out.macros != drawn.macros or out.origins != drawn.origins or _is_face_locked(locks):
		FacePopulation.wear(out, FacePopulation.own(current if _is_face_locked(locks) else drawn))
	_restore_axes(current, out, locks, keys)
	_finish(out)
	return out


## [param current] with each unlocked field of [param keys] moved a little ("Vary"): sliders and colours by a
## small normal draw, choices kept. Deterministic for a [param seed_value].
static func vary(current: CharacterAppearance, keys: Array, locks: Dictionary, seed_value: int) -> CharacterAppearance:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out: CharacterAppearance = current.duplicate_appearance()
	for k: String in keys:
		if locks.get(k, false):
			continue
		var kind: String = k.get_slice(":", 0)
		var name: String = k.substr(kind.length() + 1)
		match kind:
			"mod":
				if name == FacePopulation.keys()[0]:  # what every face takes, whoever it is
					continue
				var id: int = CharacterAppearance.modifier_id(name)
				var entry: Dictionary = CharacterAppearance.catalogue()["modifiers"][id]
				var tab: String = String(entry["tab"])
				var spread: float = VARY_FLAME if tab == FLAME_TAB \
						else (VARY_FACE * face_spread(name) if FACE_TABS.has(tab) else VARY_BODY)
				_set_slider(out, id, float(out.modifiers.get(id, 0.0)) + rng.randfn(0.0, spread), float(out.modifiers.get(id, 0.0)))
			"macro":
				out.macros[name] = clampf(float(out.macros[name]) + rng.randfn(0.0, VARY_BODY * 0.5), 0.0, 1.0)
			"prop":
				# (A skin without a flaw does not gain one, nor a bare face make-up.)
				var none: bool = name in ["foundation", "blush"] or CharacterAppearance.SKIN_FLAWS.has(StringName(name))
				if out.get(name) is float and not (none and is_zero_approx(out.get(name))):
					out.set(name, clampf(float(out.get(name)) + rng.randfn(0.0, VARY_COLOUR), 0.0, 1.0))
			"cut", "beard_cut":
				var target: Object = out.cut if kind == "cut" else out.beard_cut
				if target.get(name) is float:
					target.set(name, clampf(float(target.get(name)) + rng.randfn(0.0, VARY_CUT), 0.0, 1.0))
	_restore(current, out, locks, keys)
	_carry_face(current, out, keys)
	_restore_axes(current, out, locks, keys)
	_finish(out)
	return out


## The first look random() draws from [param seed_value] on (every LIKE_STRIDE) that is a woman when
## [param female] is 1, a man when 0, and whose main origin is [param origin] (-1: any); of the age [param age] (random()).
static func random_like(seed_value: int, female: int, origin: int, age: float = -1.0) -> CharacterAppearance:
	var s: int = seed_value
	for i in LIKE_TRIES:
		var who: CharacterAppearance = RandomLook.person(s)
		if (female < 0 or int(who.is_female()) == female) and (origin < 0 or who.main_origin() == origin):
			break
		s += LIKE_STRIDE
	return CharacterAppearance.random(s, age)


## A catalogue face slider's spread in real faces (face_stats.json, stored value), else FACE_SPREAD.
static func face_spread(key: String) -> float:
	if _spread.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FACE_STATS_PATH))
		var sliders: Dictionary = parsed.get("sliders", {}) if parsed is Dictionary else {}
		_spread[""] = FACE_SPREAD
		for k: String in sliders:
			_spread[k] = float(sliders[k]["sd"]) / maxf(float(sliders[k]["range"]), 1e-6)
	return float(_spread.get(key, FACE_SPREAD))


static func _mod_keys(tab: String) -> Array:
	var keys: Array = []
	for entry: Dictionary in CharacterAppearance.catalogue()["modifiers"]:
		if String(entry["tab"]) == tab:
			keys.append("mod:" + String(entry["key"]))
	return keys


static func _axis(id: String) -> Array:
	for axis: Array in FaceAxes.axes():
		if String(axis[0]) == id:
			return axis
	return []


static func _is_face_locked(locks: Dictionary) -> bool:
	return locks.get("mod:" + FacePopulation.keys()[0], false)


## The face of [param out] set among the people it is now of (FacePopulation; [param changed]: the keys that were changed). When its
## sex, age or origins were and its face was not: [param current]'s, as the creator's own sliders carry it. When its face was drawn:
## that of [param drawn], the person it comes from, whose mix of origins is another.
static func _carry_face(current: CharacterAppearance, out: CharacterAppearance, changed: Array, drawn: CharacterAppearance = null) -> void:
	var whose: bool = changed.any(func(k: String) -> bool: return k in ["macro:gender", "macro:age"] or k.begins_with("origin:"))
	if drawn != null and changed.has("mod:" + FacePopulation.keys()[0]):
		FacePopulation.wear(out, FacePopulation.own(drawn))
	elif whose and not changed.any(func(k: String) -> bool: return k.begins_with("mod:" + FacePopulation.PREFIX + "Real")):
		FacePopulation.wear(out, FacePopulation.own(current))


static func _origins_locked(locks: Dictionary) -> bool:
	for i in CharacterAppearance.ORIGINS:
		if locks.get("origin:%d" % i, false):
			return true
	return false


static func _is_face_slider(key: String) -> bool:
	var id: int = CharacterAppearance.modifier_id(key.substr(4))
	return id != -1 and FACE_TABS.has(String(CharacterAppearance.catalogue()["modifiers"][id]["tab"]))


## A catalogue face slider drawn around the drawn face's own value (random() leaves most at 0): a normal draw of
## its spread in real faces, kept where the creator would stop a drag from [param current]'s value.
static func _draw_face_slider(current: CharacterAppearance, out: CharacterAppearance, key: String,
		rng: RandomNumberGenerator) -> void:
	var id: int = CharacterAppearance.modifier_id(key.substr(4))
	# A face within the budget is drawn afresh in the room left; one past it (saved before the limits) may only shrink.
	var past: bool = CreatorLimits.load_of(current) > CreatorLimits.budget() + CreatorLimits.EPSILON
	_set_slider(out, id, float(out.modifiers.get(id, 0.0)) + rng.randfn(0.0, face_spread(key.substr(4))),
			float(current.modifiers.get(id, 0.0)) if past else 0.0)


## Slider [param id] of [param out] set to [param v], within its travel and where the creator would stop a drag
## from [param from] (CreatorLimits.max_move: the face's budget, a body slider's cap; a face already past the budget,
## saved before it, may still move back towards 0), on the stored grid.
static func _set_slider(out: CharacterAppearance, id: int, v: float, from: float) -> void:
	var entry: Dictionary = CharacterAppearance.catalogue()["modifiers"][id]
	v = clampf(v, 0.0 if entry["unipolar"] else -1.0, 1.0)
	if is_zero_approx(from):
		out.modifiers.erase(id)
	else:
		out.modifiers[id] = from
	v = CreatorLimits.max_move(out, id, v)
	v = signf(v) * floorf(absf(v) * CreatorLimits.STEPS + 0.5) / CreatorLimits.STEPS
	if not is_zero_approx(v):
		out.modifiers[id] = v


## The locked keys among [param keys] taken back from [param current], after a style, a garment row or an axis moved them
## along with what was drawn; but the axes (_restore_axes).
static func _restore(current: CharacterAppearance, out: CharacterAppearance, locks: Dictionary, keys: Array) -> void:
	for k: String in keys:
		if locks.get(k, false) and not k.begins_with("axis:"):
			copy(current, out, k)


## The locked axes among [param keys], last: on the sliders as everything else left them.
static func _restore_axes(current: CharacterAppearance, out: CharacterAppearance, locks: Dictionary, keys: Array) -> void:
	for i in 3:  # they overlap: what one moves of another is taken back again
		for k: String in keys:
			if locks.get(k, false) and k.begins_with("axis:"):
				copy(current, out, k)


static func _finish(out: CharacterAppearance) -> void:
	out.garments = CharacterAppearance.dressed(out.garments, "female" if out.is_female() else "male")
	out.canonicalise()
