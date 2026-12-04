extends GutTest
## A library material published from Blender (material.json and its maps) has no Godot resource until it is
## built: the editor plugin builds those on its own (dyingstar.gd build_new_materials). These checks cover how it
## finds them (shared_material_rebuild.gd unbuilt_materials): a manifest without its resource, or newer than it,
## is listed; one whose resource is current is not.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_shared_material_unbuilt.gd -gexit

const Rebuild := preload("res://addons/dyingstar/shared_material_rebuild.gd")
const Resolver := preload("res://addons/dyingstar/shared_material_resolver.gd")
const NAME := "mat_test_unbuilt_probe"


func after_each() -> void:
	var folder := ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME))
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_a_published_material_without_its_resource_is_listed() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	_write(Rebuild.manifest_path(NAME), '{"id": "%s"}' % NAME)
	assert_true(NAME in Rebuild.unbuilt_materials(), "published from Blender, not built yet")


func test_a_material_whose_resource_is_current_is_not_listed() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	_write(Rebuild.manifest_path(NAME), '{"id": "%s"}' % NAME)
	OS.delay_msec(1100)  # file dates count seconds: the resource must come after its manifest
	_write(Resolver.resource_path(NAME), "[gd_resource type=\"StandardMaterial3D\" format=3]\n")
	assert_false(NAME in Rebuild.unbuilt_materials(), "built after its manifest")


func test_a_folder_without_a_manifest_is_not_a_material() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	assert_false(NAME in Rebuild.unbuilt_materials())
