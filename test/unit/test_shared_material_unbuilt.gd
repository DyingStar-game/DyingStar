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


func test_a_built_resource_left_unchanged_is_marked_built() -> void:
	# The builder writes nothing when the resource would come out the same (a manifest whose author changed):
	# mark_built gives it the date of the build, with the same bytes.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	_write(Resolver.resource_path(NAME), "[gd_resource type=\"StandardMaterial3D\" format=3]\n")
	OS.delay_msec(1100)
	_write(Rebuild.manifest_path(NAME), '{"id": "%s", "author": "changed"}' % NAME)
	assert_true(NAME in Rebuild.unbuilt_materials(), "its manifest is newer")
	var before := FileAccess.get_file_as_string(Resolver.resource_path(NAME))
	OS.delay_msec(1100)
	Rebuild.mark_built(PackedStringArray([NAME]))
	assert_false(NAME in Rebuild.unbuilt_materials(), "built, as far as anyone can tell")
	assert_eq(FileAccess.get_file_as_string(Resolver.resource_path(NAME)), before, "the same bytes")


func test_a_material_made_by_hand_in_godot_is_never_waiting_for_a_build() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	_write(Resolver.resource_path(NAME), "[gd_resource type=\"ShaderMaterial\" format=3]\n\n[resource]\n")
	OS.delay_msec(1100)
	_write(Rebuild.manifest_path(NAME), '{"id": "%s", "godot": "handmade"}' % NAME)
	assert_false(NAME in Rebuild.unbuilt_materials(), "its manifest is newer, but nothing is built from it")


func test_the_builder_keeps_a_handmade_resource_and_checks_it_is_there() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	_write(Rebuild.manifest_path(NAME), '{"id": "%s", "godot": "handmade", "maps": {}, "albedo_color": [0.6, 0.5, 0.1]}'
			% NAME)
	var builder := SharedMaterialBuilder.new()
	var missing := SharedMaterialBuilder.Report.new()
	builder._build_material(NAME, missing, false)
	assert_eq(missing.errors.size(), 1, "made by hand, but no resource: said")
	var shader := "[gd_resource type=\"ShaderMaterial\" format=3]\n\n[resource]\nresource_name = \"%s\"\n" % NAME
	_write(Resolver.resource_path(NAME), shader)
	var kept := SharedMaterialBuilder.Report.new()
	builder._build_material(NAME, kept, true)
	assert_eq(kept.errors, PackedStringArray())
	assert_eq(kept.stale, PackedStringArray(), "never compared with a StandardMaterial3D")
	assert_eq(kept.written, PackedStringArray(), "never rewritten")
	assert_eq(FileAccess.get_file_as_string(Resolver.resource_path(NAME)), shader, "left as it is")


func test_a_folder_without_a_manifest_is_not_a_material() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Resolver.MATERIALS_DIR.path_join(NAME)))
	assert_false(NAME in Rebuild.unbuilt_materials())
