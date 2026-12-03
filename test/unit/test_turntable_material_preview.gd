extends GutTest
## A material on the Asset TurnTable is shown on the preview bust (addons/dyingstar/turntable/
## material_preview.gd): the files a material is saved in are recognised, every surface of the copy is dressed,
## and the meshes themselves keep their own materials.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_material_preview.gd -gexit

const MaterialPreview := preload("res://addons/dyingstar/turntable/material_preview.gd")


func test_material_files_are_recognised() -> void:
	assert_true(MaterialPreview.is_material("res://assets/_universe/_shared/materials/mat_a/mat_a.tres"))
	assert_true(MaterialPreview.is_material("res://props/BustMarble.material"))
	assert_false(MaterialPreview.is_material("res://props/crate.glb"))
	assert_false(MaterialPreview.is_material("res://props/crate.tscn"))


func test_every_surface_is_dressed_and_the_mesh_keeps_its_own() -> void:
	var root: Node3D = autofree(Node3D.new())
	var own := StandardMaterial3D.new()
	var shown := StandardMaterial3D.new()
	var meshes: Array[ArrayMesh] = []
	for index in 2:
		var source := BoxMesh.new()
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, source.get_mesh_arrays())
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, source.get_mesh_arrays())
		mesh.surface_set_material(0, own)
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		(root if index == 0 else root.get_child(0)).add_child(instance)
		meshes.append(mesh)
	assert_eq(MaterialPreview.dress(root, shown), 4, "two meshes of two surfaces, nested")
	var nested := root.get_child(0).get_child(0) as MeshInstance3D
	assert_eq(nested.get_active_material(1), shown, "what the inspector reads is the material on show")
	assert_eq(meshes[0].surface_get_material(0), own, "the mesh itself is untouched")


func test_the_preview_model_is_in_the_project() -> void:
	assert_true(FileAccess.file_exists(MaterialPreview.PREVIEW_MODEL), MaterialPreview.PREVIEW_MODEL)
