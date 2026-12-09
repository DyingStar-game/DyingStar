@tool
extends RefCounted

## Where a model with no material of its own gets its look. Some models are exported without any material (the
## vehicle lift's: its scenes lay theirs on the meshes, surface_material_override); the TurnTable shows such a
## model white, as the file is. It says so, and names the scenes that dress it, to open one instead: a scene that
## names the model, or a mesh saved from it in its folder (beacon.tscn draws beacon_p01_lod0.mesh, beside
## Beacon.glb), and sets a material on it.
##
## Pure but for scan(), so the rule is unit-tested.

## Where the scenes are looked for.
const SCENE_ROOTS: PackedStringArray = ["res://scenes", "res://assets"]
## The meshes a model's folder may hold, saved from it.
const MESH_EXTENSIONS: PackedStringArray = ["mesh", "res"]
## What a scene writes when it sets a material on a mesh.
const MATERIAL_KEYS: PackedStringArray = ["surface_material_override/", "material_override = ", "material_overlay = "]


## Whether the model at [param path] (.glb or .gltf) holds no material at all: its glTF JSON lists none. (Godot lays a
## default material on such surfaces when it imports them, so what it shows cannot tell.) A collision model never
## counts: it is never drawn in the game.
static func has_no_material(path: String) -> bool:
	if is_collision_model(path):
		return false
	var extension := path.get_extension().to_lower()
	if extension == "gltf":
		return not lists_materials(FileAccess.get_file_as_string(path))
	if extension != "glb":
		return false
	return not lists_materials(glb_json(FileAccess.get_file_as_bytes(path)))


## Whether the model at [param path] is only collision or detection volumes, by its file name: Col_…, or ending
## _Collider(s), _AreaDetection, or Godot's import hints -col / -colonly (the vehicle lift's Platform_Colliders.glb,
## RailHead_Colilder.glb as it is spelled).
static func is_collision_model(path: String) -> bool:
	var pattern := RegEx.new()
	pattern.compile("(?i)(^col_|[-_](coll?iders?|colilders?|areadetection|(conv)?col(only)?)$)")
	return pattern.search(path.get_file().get_basename()) != null


## The JSON chunk of a .glb file's [param bytes] (header, then the JSON chunk's length, type and text), "" when they
## are not a .glb.
static func glb_json(bytes: PackedByteArray) -> String:
	if bytes.size() < 20 or bytes.slice(0, 4).get_string_from_ascii() != "glTF":
		return ""
	var length := bytes.decode_u32(12)
	if bytes.slice(16, 20).get_string_from_ascii() != "JSON" or bytes.size() < 20 + length:
		return ""
	return bytes.slice(20, 20 + length).get_string_from_utf8()


## Whether [param json] (a glTF's JSON text) lists at least one material; true when it cannot be read (nothing is
## said of a file not understood).
static func lists_materials(json: String) -> bool:
	var parser := JSON.new()  # parse() says a malformed text by its result; JSON.parse_string() logs an error
	if json == "" or parser.parse(json) != OK or not parser.data is Dictionary:
		return true
	var materials: Variant = (parser.data as Dictionary).get("materials", [])
	return materials is Array and not (materials as Array).is_empty()


## The scenes among [param scene_texts] (a scene's path -> its text) that dress [param model]: they name it, or a
## mesh of [param folder_meshes] (the .mesh / .res files of the model's folder), and set a material. Sorted.
static func scenes_dressing(model: String, folder_meshes: PackedStringArray, scene_texts: Dictionary) -> PackedStringArray:
	var found: PackedStringArray = []
	var names: PackedStringArray = [model]
	names.append_array(folder_meshes)
	for scene: String in scene_texts:
		var text: String = scene_texts[scene]
		if not Array(MATERIAL_KEYS).any(func(key: String) -> bool: return text.contains(key)):
			continue
		if Array(names).any(func(name: String) -> bool: return text.contains("path=\"%s\"" % name)):
			found.append(scene)
	found.sort()
	return found


## The scenes of the project that dress [param model] (scenes_dressing), read from the disk.
static func scan(model: String) -> PackedStringArray:
	var folder := model.get_base_dir()
	var meshes: PackedStringArray = []
	for file in DirAccess.get_files_at(folder):
		if file.get_extension().to_lower() in MESH_EXTENSIONS:
			meshes.append(folder.path_join(file))
	var texts := {}
	for root in SCENE_ROOTS:
		_read_scenes(root, texts)
	return scenes_dressing(model, meshes, texts)


static func _read_scenes(folder: String, texts: Dictionary) -> void:
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() == "tscn":
			texts[folder.path_join(file)] = FileAccess.get_file_as_string(folder.path_join(file))
	for sub in DirAccess.get_directories_at(folder):
		if not sub.begins_with("."):
			_read_scenes(folder.path_join(sub), texts)
