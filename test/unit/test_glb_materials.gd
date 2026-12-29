extends GutTest
## Every material a model (.glb) carries is either a library material, found by its name at import
## (mat_<family>_<description>, its folder in the shared library), or the model's own, named after the model
## (town_hall_glass in town_hall.glb): a material that only this model uses travels inside it with its images
## (the documented "model-specific" flow). A material named neither way (Material.001, Box01_1, a mat_… the
## library does not hold) is a reusable one left out of the library, or a model-specific one nobody named:
## the artists do not find it in Blender, and Godot does not link it.
##
## Left out: the planets' ground, caves and rocks (each rock's baked textures are its own), the characters and
## the animation pack, kept as they came. WAITING lists, by author, the models still to fix: the list only
## shrinks, a model fixed must leave it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_glb_materials.gd -gexit

const Resolver := preload("res://addons/dyingstar/shared_material_resolver.gd")
const MaterialSource := preload("res://addons/dyingstar/turntable/material_source.gd")

const ROOTS: PackedStringArray = ["res://assets", "res://scenes"]
## Models whose materials are their own by nature: baked or procedural rocks and ground, characters, a
## third-party pack.
const OUTSIDE: PackedStringArray = [
	"res://assets/_universe/environment/terrain/",
	"res://scenes/planet/",
	"res://assets/planets/tarsis_3/environment/canyon/",
	"res://assets/planets/tarsis_3/environment/rocks/",
	"res://assets/planets/tarsis_3/environment/sand_desert/",
	"res://assets/planets/tarsis_3/environment/dusty_plain/",
	"res://assets/planets/tarsis_3/environment/raw_mountain/",
	"res://assets/planets/tarsis_3/environment/crystal_field/",
	"res://assets/_universe/characters/",
	"res://assets/Universal Animation Library/",
]
## The models still to fix, by author: their materials go into the library, or are renamed after the model when
## only it uses them. Empty since 2026-12-06: a model added here is one the team chose to fix later, named with its
## author.
const WAITING := {}


## Whether [param material] may be in the model at [param model]: a library material, or one named after the
## model (its file name, case ignored, then "_").
static func is_allowed(material: String, model: String) -> bool:
	var folder := Resolver.MATERIALS_DIR.path_join(material)
	var in_library := FileAccess.file_exists(folder.path_join(material + ".tres")) \
			and FileAccess.file_exists(folder.path_join("material.json"))
	if material.begins_with("mat_") and in_library:
		return true
	return material.to_lower().begins_with(model.get_file().get_basename().to_lower() + "_")


## The names of the materials the glTF JSON [param json] lists.
static func material_names(json: String) -> PackedStringArray:
	var names: PackedStringArray = []
	var parser := JSON.new()
	if parser.parse(json) != OK or not parser.data is Dictionary:
		return names
	for material: Variant in (parser.data as Dictionary).get("materials", []):
		if material is Dictionary:
			names.append(str((material as Dictionary).get("name", "")))
	return names


## The materials of the model at [param path] that break the rule, "" for each one with no name.
static func offending(path: String) -> PackedStringArray:
	var found: PackedStringArray = []
	for name in material_names(MaterialSource.glb_json(FileAccess.get_file_as_bytes(path))):
		if not is_allowed(name, path):
			found.append(name)
	return found


func _models(folder: String, out: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(folder):
		if file.get_extension().to_lower() == "glb":
			out.append(folder.path_join(file))
	for sub in DirAccess.get_directories_at(folder):
		if not sub.begins_with("."):
			_models(folder.path_join(sub), out)


func _waiting() -> PackedStringArray:
	var all: PackedStringArray = []
	for author: String in WAITING:
		all.append_array(PackedStringArray(WAITING[author]))
	return all


func test_every_model_material_is_in_the_library_or_its_own() -> void:
	var models: PackedStringArray = []
	for root in ROOTS:
		_models(root, models)
	var waiting := _waiting()
	var wrong: PackedStringArray = []
	for path in models:
		if Array(OUTSIDE).any(func(prefix: String) -> bool: return path.begins_with(prefix)) or path in waiting:
			continue
		var names := offending(path)
		if not names.is_empty():
			wrong.append("%s: %s" % [path, ", ".join(names)])
	assert_eq(wrong, PackedStringArray(),
			"materials neither in the library nor named after their model: put a reusable one in the library "
			+ "(Add to Library in Blender) and use it by its mat_… name, name one only this model uses "
			+ "<model>_<what>:\n" + "\n".join(wrong))


func test_the_waiting_list_only_shrinks() -> void:
	if _waiting().is_empty():
		pass_test("no model waits")
		return
	for path in _waiting():
		assert_true(FileAccess.file_exists(path) and not offending(path).is_empty(),
				"%s is fixed or gone: take it off WAITING" % path)


func test_the_rule() -> void:
	var model := "res://assets/x/town_hall.glb"
	assert_true(is_allowed("mat_metal_yellow_hauling", model), "a library material")
	assert_true(is_allowed("town_hall_glass", model), "the model's own, named after it")
	assert_true(is_allowed("Town_Hall_Emblem", model), "case ignored")
	assert_false(is_allowed("Material.001", model), "a name nobody chose")
	assert_false(is_allowed("mat_metal_not_in_library", model), "a library name the library does not hold")
	assert_false(is_allowed("town_hallway_floor", model), "another model's name")
	assert_eq(material_names('{"materials": [{"name": "a"}, {}]}'), PackedStringArray(["a", ""]))
	assert_eq(material_names("not json"), PackedStringArray())
