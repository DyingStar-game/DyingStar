class_name LdCatalog
extends RefCounted
## CLIENT and SERVER: every model of the game the level designers' library offers as a file (its "Files"
## filter), read from ld_catalog.json. That list is written by tools/generate_ld_catalog.py — an exported
## game cannot list its own folders — and rewritten on every pull request that touches a model
## (.github/workflows/ld-catalog.yml). The server takes a placed file only from this list
## (LdDecor.valid_key), so a client cannot have it load any path.

const PATH := "res://scenes/level_design/ld_catalog.json"
## The family a file stands under in the library (LdLibrary's filters).
const CATEGORY := "files"

static var _files: PackedStringArray = PackedStringArray()
static var _known: Dictionary = {}
static var _read: bool = false


## Every model of the list, as res:// paths, sorted.
static func files() -> PackedStringArray:
	_load()
	return _files


## True when [param path] is a model of the list.
static func has(path: String) -> bool:
	_load()
	return _known.has(path)


## A file's name in the library: its base name, as it is ("container_benne_1200x240x240").
static func name_of(path: String) -> String:
	return path.get_file().get_basename()


## What the folder [param folder] (res:// relative, "" = the top) holds among [param paths]: {folders:
## its sub-folders' names, sorted; files: the paths standing right in it}. Pure, for the tests.
static func listing(paths: PackedStringArray, folder: String) -> Dictionary:
	var prefix: String = "res://" + (folder + "/" if folder != "" else "")
	var folders: Dictionary = {}
	var here: Array = []
	for path in paths:
		if not path.begins_with(prefix):
			continue
		var rest: String = path.substr(prefix.length())
		var cut: int = rest.find("/")
		if cut >= 0:
			folders[rest.substr(0, cut)] = true
		else:
			here.append(path)
	var names: Array = folders.keys()
	names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	return {"folders": names, "files": here}


static func _load() -> void:
	if _read:
		return
	_read = true
	var file := FileAccess.open(PATH, FileAccess.READ)
	if file == null:
		push_warning("LdCatalog: %s missing — run tools/generate_ld_catalog.py" % PATH)
		return
	var data: Variant = JSON.parse_string(file.get_as_text())
	if not data is Dictionary or not (data as Dictionary).get("files") is Array:
		push_warning("LdCatalog: %s is not a catalog" % PATH)
		return
	for value: Variant in (data as Dictionary)["files"]:
		var path := str(value)
		if path.begins_with("res://") and path.get_extension().to_lower() in ["glb", "gltf", "tscn"]:
			_files.append(path)
			_known[path] = true
