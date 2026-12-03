extends GutTest
## "Open in Blender" in the Asset TurnTable's list (addons/dyingstar/turntable/blender_source.gd): a model opens
## its .blend source from assets_blender/ when the repository has one, or is imported in an empty Blender scene;
## a Godot scene has nothing to open. "Copy path" gives the path on the disk.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_blender_source.gd -gexit

const Blender := preload("res://addons/dyingstar/turntable/blender_source.gd")


func _exists(paths: Array) -> Callable:
	return func(path: String) -> bool: return path in paths


func test_models_open_and_scenes_do_not() -> void:
	assert_true(Blender.can_open("res://assets/x/crate.glb"), "a glb is a model")
	assert_true(Blender.can_open("res://assets/x/crate.GLTF"), "whatever the case of its extension")
	assert_true(Blender.can_open("res://assets/x/rig.blend"), "a .blend in assets/ opens as it is")
	assert_false(Blender.can_open("res://scenes/_universe/mines/crusher.tscn"), "a Godot scene is not a model")


func test_the_source_is_the_blend_at_the_models_path() -> void:
	var source := "res://assets_blender/_universe/props/containers/pallet_crate_120x80x100.blend"
	assert_eq(Blender.source_of("res://assets/_universe/props/containers/pallet_crate_120x80x100.glb",
			_exists([source])), source, "same path under assets_blender/, .blend for the extension")
	assert_eq(Blender.source_of("res://assets/_universe/props/containers/other.glb", _exists([source])), "",
			"no .blend there: no source")
	assert_eq(Blender.source_of("res://scenes/_universe/crate.glb", _exists([source])), "",
			"a model outside assets/ has no place in assets_blender/")
	assert_eq(Blender.source_of("res://assets/rigs/UAL1.blend", _exists([])), "res://assets/rigs/UAL1.blend",
			"a .blend is its own source")


func test_a_source_opens_and_a_model_without_one_is_imported() -> void:
	var opened := Blender.arguments("res://assets/x/crate.glb", "res://assets_blender/x/crate.blend", false)
	assert_eq(opened.size(), 1, "only the .blend")
	assert_true(opened[0].ends_with("/assets_blender/x/crate.blend"), "on the disk: %s" % opened[0])
	var imported := Blender.arguments("res://assets/x/crate.glb", "", false)
	assert_eq(imported[0], "--python-expr", "a script imports it")
	assert_eq(imported[2], "--", "the model's path follows the script's arguments")
	assert_true(imported[3].ends_with("/assets/x/crate.glb"), "on the disk: %s" % imported[3])
	assert_string_contains(imported[1], "bpy.data.objects.remove(o)", "in a scene emptied of its objects")
	assert_false("read_homefile" in imported[1], "not by loading a file: in a window it lost the import")
	assert_string_contains(imported[1], "import_scene.gltf", "glb and gltf go through the glTF importer")


func test_the_path_on_the_disk() -> void:
	var unix := Blender.disk_path("res://assets/x/crate.glb", false)
	assert_false(unix.begins_with("res://"), "not the res:// path: %s" % unix)
	assert_eq(unix, ProjectSettings.globalize_path("res://assets/x/crate.glb"), "where the project is")
	var windows := Blender.disk_path("res://assets/x/crate.glb", true)
	assert_false("/" in windows, "backslashes on Windows: %s" % windows)
	assert_true(windows.ends_with("\\assets\\x\\crate.glb"), windows)


func test_no_blender_set_means_none() -> void:
	assert_eq(Blender.executable(""), "", "nothing set")
	assert_eq(Blender.executable("   "), "", "blanks only")
	assert_eq(Blender.executable("Z:/no/such/blender.exe"), "", "a path that does not exist")
