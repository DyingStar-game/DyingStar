extends GutTest
## Every property the server sends Horizon for a prop is declared in its type's network definition
## (res://items_def/<type>_def.json, copied from horizonserver/ds_genericprops/props).
##
## Horizon keeps in memory only the properties a definition lists (ObjectDefinition::order_data drops the
## rest, logged at debug only). Since the server no longer holds its whole zones (server/server_interest.gd),
## a prop it lets go of comes back from Horizon's memory: an undeclared key would come back missing — a
## shelf without its name, a village without its alarm. Read from the sources: the literal dictionaries
## given to server_prop_update (in the scripts of the scenes carrying a PropSync type_name) and to
## spawn_prop(s)_authoritative (whose "type" names the definition).

const SCAN_DIRS: Array[String] = ["res://scenes", "res://server"]
## Keys of a create that are its identity, not one of its properties.
const IDENTITY_KEYS: Array[String] = ["uuid", "type"]
## Bodies that are worlds, not props: Horizon keeps their own shape (positions, not position).
const WORLD_TYPES: Array[String] = ["planet", "star"]
## PropSync's own script, attached to every networked scene: its pose keys are checked on their own below.
const PROP_SYNC := "res://scenes/globals/prop_sync.gd"

var _defs: Dictionary = {}


func before_all() -> void:
	for f in DirAccess.get_files_at("res://items_def"):
		if not f.ends_with("_def.json"):
			continue
		var json: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/" + f))
		var keys: Dictionary = {}
		for channel in (json as Dictionary).get("channels", []):
			for k in channel.get("properties", []):
				keys[str(k)] = true
		_defs[f.trim_suffix("_def.json")] = keys


func test_definitions_are_there() -> void:
	assert_gt(_defs.size(), 20, "res://items_def holds the network definitions")


## The pose PropSync sends for every prop (position, rotation, parent_id) is in every prop's definition.
func test_every_prop_type_declares_its_pose() -> void:
	var missing: PackedStringArray = []
	for t in _defs:
		if WORLD_TYPES.has(t) or t == "player":
			continue
		for k in ["position", "rotation", "parent_id"]:
			if not (_defs[t] as Dictionary).has(k):
				missing.append("%s.%s" % [t, k])
	assert_eq(missing, PackedStringArray(), "pose keys missing from their definition")


func test_replicated_keys_are_declared() -> void:
	var types_of: Dictionary = _script_types()
	var missing: PackedStringArray = []
	for path in types_of:
		if path == PROP_SYNC:
			continue
		var src: String = FileAccess.get_file_as_string(path)
		var keys: Array = []
		for call in _calls(src, "server_prop_update("):
			keys.append_array(call)
		if keys.is_empty():
			continue
		for t in types_of[path]:
			if not _defs.has(t):
				missing.append("%s: type %s has no definition" % [path, t])
				continue
			for k in keys:
				if not (_defs[t] as Dictionary).has(k):
					missing.append("%s: %s.%s" % [path.get_file(), t, k])
	assert_eq(missing, PackedStringArray(), "replicated keys missing from their type's definition")


func test_spawned_keys_are_declared() -> void:
	var missing: PackedStringArray = []
	var checked: int = 0
	for path in _scripts():
		var src: String = FileAccess.get_file_as_string(path)
		var consts: Dictionary = _string_consts(src)
		for marker in ["spawn_prop_authoritative(", "spawn_props_authoritative("]:
			for body in _dict_bodies(src, marker):
				var type: String = _type_of(body, consts)
				if type == "":
					continue  # built elsewhere (a variable): not a literal we can read
				checked += 1
				if not _defs.has(type):
					missing.append("%s: type %s has no definition" % [path.get_file(), type])
					continue
				for k in _top_keys(body, consts):
					if not IDENTITY_KEYS.has(k) and not (_defs[type] as Dictionary).has(k):
						missing.append("%s: %s.%s" % [path.get_file(), type, k])
	assert_gt(checked, 5, "some literal creates were read")
	assert_eq(missing, PackedStringArray(), "created keys missing from their type's definition")


## Parser self-check: nested dictionaries, comments and constants.
func test_top_keys_reads_only_the_first_level() -> void:
	var src := "{\n\t\"a\": 1, # \"not_a_key\": 2\n\t\"b\": {\"nested\": 3},\n\tKEY: 4,\n}"
	assert_eq(_top_keys(src, {"KEY": "from_const"}), ["a", "b", "from_const"])


# ── Reading the sources ────────────────────────────────────────────────────────────────────────────────

func _scripts() -> PackedStringArray:
	var out: PackedStringArray = []
	for dir in SCAN_DIRS:
		_walk(dir, ".gd", out)
	return out


func _walk(dir: String, ext: String, out: PackedStringArray) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(ext):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_walk(dir.path_join(d), ext, out)


## script path -> {type: true}, from the scenes whose PropSync sets a type_name: every script of such a scene.
func _script_types() -> Dictionary:
	var scenes: PackedStringArray = []
	_walk("res://scenes", ".tscn", scenes)
	var type_re := RegEx.create_from_string("type_name = \"([^\"]+)\"")
	var script_re := RegEx.create_from_string("\\[ext_resource type=\"Script\"[^\\]]*path=\"(res://[^\"]+)\"")
	var out: Dictionary = {}
	for scene in scenes:
		var src: String = FileAccess.get_file_as_string(scene)
		var types: Array = []
		for m in type_re.search_all(src):
			types.append(m.get_string(1))
		if types.is_empty():
			continue
		for m in script_re.search_all(src):
			var by_type: Dictionary = out.get(m.get_string(1), {})
			for t in types:
				by_type[t] = true
			out[m.get_string(1)] = by_type
	return out


static func _string_consts(src: String) -> Dictionary:
	var out: Dictionary = {}
	var re := RegEx.create_from_string("const ([A-Z_][A-Z_0-9]*)\\s*:?=\\s*\"([^\"]*)\"")
	for m in re.search_all(src):
		out[m.get_string(1)] = m.get_string(2)
	return out


## The top-level keys of every literal dictionary given to [param marker] in [param src].
func _calls(src: String, marker: String) -> Array:
	var consts: Dictionary = _string_consts(src)
	var out: Array = []
	for body in _dict_bodies(src, marker):
		out.append(_top_keys(body, consts))
	return out


## The literal dictionaries passed straight to [param marker] ("name(" followed by "{"), with their braces.
static func _dict_bodies(src: String, marker: String) -> Array:
	var out: Array = []
	var at: int = src.find(marker)
	while at >= 0:
		var i: int = at + marker.length()
		while i < src.length() and src[i] in [" ", "\t", "\n"]:
			i += 1
		if i < src.length() and src[i] == "{":
			var end: int = _matching(src, i)
			if end > i:
				out.append(src.substr(i, end - i + 1))
		at = src.find(marker, at + marker.length())
	return out


## Index of the bracket closing the one at [param open], skipping strings and comments; -1 if none.
static func _matching(src: String, open: int) -> int:
	var depth: int = 0
	var i: int = open
	while i < src.length():
		var c: String = src[i]
		if c == "\"" or c == "'":
			i = _string_end(src, i)
		elif c == "#":
			var nl: int = src.find("\n", i)
			i = src.length() if nl < 0 else nl
			continue
		elif c in ["{", "[", "("]:
			depth += 1
		elif c in ["}", "]", ")"]:
			depth -= 1
			if depth == 0:
				return i
		i += 1
	return -1


static func _string_end(src: String, start: int) -> int:
	var q: String = src[start]
	var i: int = start + 1
	while i < src.length():
		if src[i] == "\\":
			i += 2
			continue
		if src[i] == q:
			return i
		i += 1
	return src.length()


## The first-level keys of dictionary [param body] ("{...}"): quoted ones, and constants resolved through
## [param consts] (an unknown constant is skipped).
static func _top_keys(body: String, consts: Dictionary) -> Array:
	var keys: Array = []
	var depth: int = 0
	var i: int = 0
	var key_re := RegEx.create_from_string("^\"([A-Za-z_0-9]+)\"\\s*:")
	var const_re := RegEx.create_from_string("^([A-Z_][A-Z_0-9]*)\\s*:(?!=)")
	while i < body.length():
		var c: String = body[i]
		if c == "#":
			var nl: int = body.find("\n", i)
			i = body.length() if nl < 0 else nl
			continue
		if c == "\"" or c == "'":
			if depth == 1:
				var m := key_re.search(body.substr(i, 80))
				if m != null:
					keys.append(m.get_string(1))
			i = _string_end(body, i) + 1
			continue
		if c in ["{", "[", "("]:
			depth += 1
		elif c in ["}", "]", ")"]:
			depth -= 1
		elif depth == 1 and (i == 0 or body[i - 1] in [" ", "\t", "\n", ",", "{"]):
			var m := const_re.search(body.substr(i, 80))
			if m != null:
				if consts.has(m.get_string(1)):
					keys.append(consts[m.get_string(1)])
				i += m.get_string(0).length()
				continue
		i += 1
	return keys


## The type a create names: its "type" value, a literal or a constant of the script; "" otherwise.
static func _type_of(body: String, consts: Dictionary) -> String:
	var re := RegEx.create_from_string("\"type\"\\s*:\\s*(?:\"([^\"]+)\"|([A-Z_][A-Z_0-9]*)\\b)")
	var m := re.search(body)
	if m == null:
		return ""
	if m.get_string(1) != "":
		return m.get_string(1)
	return str(consts.get(m.get_string(2), ""))
