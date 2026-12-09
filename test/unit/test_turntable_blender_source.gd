extends GutTest
## "Open in Blender" in the Asset TurnTable's list (addons/dyingstar/turntable/blender_source.gd): a model opens
## its .blend source from this machine's sources folder (3D-Assets on the team's Nextcloud, which mirrors
## res://assets/; no .blend is kept in the repository) when there is one, or is imported in an empty Blender
## scene; a Godot scene has nothing to open. "Copy path" gives the path on the disk.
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


func test_the_source_is_the_blend_at_the_models_path_in_the_sources_folder() -> void:
	var sources := "D:/Nextcloud/3D-Assets"
	var source := "D:/Nextcloud/3D-Assets/_universe/props/containers/pallet_crate_120x80x100.blend"
	var model := "res://assets/_universe/props/containers/pallet_crate_120x80x100.glb"
	assert_eq(Blender.source_of(model, sources, _exists([source])), source,
			"same path under the sources folder, .blend for the extension")
	assert_eq(Blender.source_of(model, sources + "/", _exists([source])), source, "a trailing slash changes nothing")
	assert_eq(Blender.source_of("res://assets/_universe/props/containers/other.glb", sources, _exists([source])), "",
			"no .blend there: no source")
	assert_eq(Blender.source_of("res://scenes/_universe/crate.glb", sources, _exists([source])), "",
			"a model outside assets/ has no place in the sources")
	assert_eq(Blender.source_of(model, "", _exists([source])), "", "a machine that never said where its sources are")
	assert_eq(Blender.source_of("res://assets/rigs/UAL1.blend", "", _exists([])), "res://assets/rigs/UAL1.blend",
			"a .blend is its own source")


func test_no_source_is_looked_for_in_the_repository() -> void:
	var old_place := "res://assets_blender/_universe/props/containers/crate.blend"
	assert_eq(Blender.source_of("res://assets/_universe/props/containers/crate.glb", "D:/Nextcloud/3D-Assets",
			_exists([old_place])), "", "a .blend left under assets_blender/ is not a model's source")


func test_a_source_opens_and_a_model_without_one_is_imported() -> void:
	var opened := Blender.arguments("res://assets/x/crate.glb", "D:/Nextcloud/3D-Assets/x/crate.blend", false)
	assert_eq(opened.size(), 1, "only the .blend")
	assert_eq(opened[0], "D:/Nextcloud/3D-Assets/x/crate.blend", "where it is on the disk")
	var on_windows := Blender.arguments("res://assets/x/crate.glb", "D:/Nextcloud/3D-Assets/x/crate.blend", true)
	assert_eq(on_windows[0], "D:\\Nextcloud\\3D-Assets\\x\\crate.blend", "with backslashes on Windows")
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


func test_the_nextcloud_folder_or_its_3d_assets_folder_will_do() -> void:
	var has := func(path: String) -> bool: return path == "D:/Nextcloud/3D-Assets"
	assert_eq(Blender.models_folder("D:/Nextcloud", has), "D:/Nextcloud/3D-Assets", "the Nextcloud's own folder picked")
	assert_eq(Blender.models_folder("D:/Nextcloud/3D-Assets", has), "D:/Nextcloud/3D-Assets", "3D-Assets picked")
