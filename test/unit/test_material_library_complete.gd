extends GutTest
## Every material the game puts on objects is in the shared material library, so the artists find it in Blender's
## library (materials_library.blend) and Godot links it by its name at import: one folder per material under
## Resolver.MATERIALS_DIR, <id>/<id>.tres beside its material.json. A material made by hand in Godot (a shader,
## triplanar mapping...) is there too, with "godot": "handmade": Blender shows a preview of it.
##
## Left out: the planets' ground and caves, put on the procedural terrain by code, never by an artist (OUTSIDE).
## WAITING lists, by name, the materials still to move in, each kept out until its author gives its source and
## licence (CC0 only): the list only shrinks, a material moved in must leave it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_material_library_complete.gd -gexit

const Resolver := preload("res://addons/dyingstar/shared_material_resolver.gd")

const ROOTS: PackedStringArray = ["res://assets", "res://scenes"]
## Materials of the planets' ground and caves, put on the terrain by code, and of the scattered rocks, dunes and
## scree of the biomes (one per model, wired in its .glb.import: its baked textures are its own), and of the crystal
## fields (three for the fourteen models, which read the ground's patches where they stand).
const OUTSIDE: PackedStringArray = ["res://assets/_universe/environment/terrain/", "res://scenes/planet/",
		"res://assets/planets/tarsis_3/environment/rocks/", "res://assets/planets/tarsis_3/environment/sand_desert/",
		"res://assets/planets/tarsis_3/environment/dusty_plain/", "res://assets/planets/tarsis_3/environment/raw_mountain/",
		"res://assets/planets/tarsis_3/environment/crystal_field/", "res://assets/planets/tarsis_4/environment/karst/",
		"res://assets/planets/tarsis_4/environment/kopjes/", "res://assets/planets/tarsis_4/environment/scree/"]
## Waiting for their author's source and licence (CC0 only): who to ask, then the material. Empty since 2026-12-04,
## when the last 25 moved in; a material that cannot come in yet is listed here by its author.
const WAITING := {}


## The material resources under [param folder], by path: the .tres whose type is a material, and every .material
## (Godot's binary material file, which the vehicle lift's materials were saved as before they moved in).
func _materials(folder: String, out: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() == "material":
			out.append(folder.path_join(file))
			continue
		if file.get_extension() != "tres":
			continue
		var path := folder.path_join(file)
		var head := FileAccess.open(path, FileAccess.READ)
		var first := head.get_line() if head != null else ""
		if RegEx.create_from_string("type=\"\\w*Material\\w*\"").search(first) != null:
			out.append(path)
	for sub in DirAccess.get_directories_at(folder):
		_materials(folder.path_join(sub), out)


## Whether [param path] is a library material: <id>/<id>.tres in the library, beside its manifest.
static func in_library(path: String) -> bool:
	var folder := path.get_base_dir()
	return folder.get_base_dir() == Resolver.MATERIALS_DIR and path.get_file().get_basename() == folder.get_file() \
			and FileAccess.file_exists(folder.path_join("material.json"))


func _waiting() -> PackedStringArray:
	var all: PackedStringArray = []
	for author: String in WAITING:
		all.append_array(PackedStringArray(WAITING[author]))
	return all


func test_every_material_is_in_the_library() -> void:
	var found: PackedStringArray = []
	for root in ROOTS:
		_materials(root, found)
	var waiting := _waiting()
	var outside_library: PackedStringArray = []
	for path in found:
		var left_out := Array(OUTSIDE).any(func(prefix: String) -> bool: return path.begins_with(prefix))
		if not in_library(path) and not left_out and not path in waiting:
			outside_library.append(path)
	assert_eq(outside_library, PackedStringArray(),
			"materials outside the library: give each a folder <id>/ with its material.json (\"godot\": \"handmade\" "
			+ "when Godot's is made by hand), Blender's library is rebuilt from them:\n" + "\n".join(outside_library))


func test_the_waiting_list_only_shrinks() -> void:
	if _waiting().is_empty():
		pass_test("nothing waiting: every material is in the library")
		return
	for path in _waiting():
		assert_true(FileAccess.file_exists(path) and not in_library(path),
				"%s moved into the library or is gone: take it off WAITING" % path)


func test_a_library_material_is_its_folder() -> void:
	assert_true(in_library(Resolver.resource_path("mat_metal_yellow_hauling")), "id/id.tres beside material.json")
	assert_false(in_library(Resolver.MATERIALS_DIR.path_join("placeholder_dark.tres")), "loose in the library")
