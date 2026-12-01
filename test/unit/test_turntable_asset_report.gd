extends GutTest
## The Asset TurnTable's report (addons/dyingstar/turntable/asset_report.gd) is what the inspector shows and
## what the quality check reads: counts, size, pivot, scales, materials, maps and textures of the asset on
## show. These checks build small node trees by hand and pin what the report says of them.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_asset_report.gd -gexit

const Report := preload("res://addons/dyingstar/turntable/asset_report.gd")


## A box mesh of [param size] under a MeshInstance3D named [param node_name], with [param material].
func _box(node_name: String, size: Vector3, material: Material = null) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	if material != null:
		box.material = material
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = box
	return instance


func _asset(children: Array[Node]) -> Node3D:
	var root := Node3D.new()
	root.name = "Asset"
	for child in children:
		root.add_child(child)
	return autofree(root)


func test_counts_size_and_pivot_of_a_box() -> void:
	var box := _box("Crate", Vector3(2.0, 1.0, 4.0))
	box.position = Vector3(0.0, 0.5, 0.0)  # standing on the origin
	var report := Report.read(_asset([box]))
	var geometry: Dictionary = report["geometry"]
	assert_eq(geometry["mesh_count"], 1)
	assert_eq(geometry["surfaces"], 1)
	assert_eq(geometry["triangles"], 12, "a box is 6 faces of 2 triangles")
	assert_eq(geometry["polygons"], -1, "glTF keeps no polygons: unknown")
	assert_almost_eq((geometry["size"] as Vector3).distance_to(Vector3(2.0, 1.0, 4.0)), 0.0, 1e-5)
	assert_almost_eq((geometry["pivot_offset"] as Vector3).length(), 0.0, 1e-5, "origin at the middle of the base")


func test_a_floating_pivot_and_an_unapplied_scale_are_reported() -> void:
	var box := _box("Crate", Vector3.ONE)
	box.position = Vector3(0.0, 3.0, 0.0)  # the box hangs 2.5 m above the origin
	box.scale = Vector3(2.0, 2.0, 2.0)
	var report := Report.read(_asset([box]))
	var geometry: Dictionary = report["geometry"]
	assert_almost_eq((geometry["pivot_offset"] as Vector3).y, -2.0, 1e-5, "origin 2 m under the base (scaled box)")
	assert_eq((geometry["odd_scales"] as Array).size(), 1)


func test_materials_are_listed_once_with_their_surfaces_and_maps() -> void:
	var painted := StandardMaterial3D.new()
	painted.resource_name = "paint_yellow"
	painted.albedo_texture = PlaceholderTexture2D.new()
	painted.normal_enabled = true  # switched on, no texture: missing
	var report := Report.read(_asset([_box("A", Vector3.ONE, painted), _box("B", Vector3.ONE, painted)]))
	var materials: Array = report["materials"]
	assert_eq(materials.size(), 1, "one material, used twice")
	var entry: Dictionary = materials[0]
	assert_eq(entry["name"], "paint_yellow")
	assert_eq(entry["surfaces"], 2)
	assert_false(entry["shared"])
	assert_true((entry["maps"] as Dictionary).has("albedo"))
	assert_null(entry["maps"]["normal"], "a normal map switched on with no texture is listed empty")
	var missing: Array = (report["textures"] as Array).filter(func(t: Dictionary) -> bool: return t["missing"])
	assert_eq(missing.size(), 1)


func test_an_emission_without_a_map_is_not_missing() -> void:
	var glowing := StandardMaterial3D.new()
	glowing.emission_enabled = true
	glowing.emission = Color.ORANGE
	var report := Report.read(_asset([_box("Neon", Vector3.ONE, glowing)]))
	assert_true((report["textures"] as Array).is_empty(), "an emission glows in its colour without a map")


func test_a_shared_material_is_recognised_by_name_and_place() -> void:
	var path := "res://assets/_universe/_shared/materials/mat_concrete_wall_smooth/mat_concrete_wall_smooth.tres"
	if not ResourceLoader.exists(path):
		pending("the shared concrete material is not in this checkout")
		return
	var shared: Material = load(path)
	assert_true(Report.is_shared(shared))
	var own := StandardMaterial3D.new()
	own.resource_name = "mat_concrete_wall_smooth"  # the name alone, not the library's resource
	assert_false(Report.is_shared(own))


func test_named_levels_of_detail_are_summed_per_level() -> void:
	var report := Report.read(_asset([_box("Pallet_LOD0", Vector3.ONE), _box("Pallet_LOD1", Vector3.ONE),
			_box("Pallet_LOD1_part", Vector3.ONE)]))
	var lods: Dictionary = report["lods"]
	assert_eq(lods[0], 12)
	assert_eq(lods[1], 24)


func test_skeletons_and_animations_are_listed() -> void:
	var skeleton := Skeleton3D.new()
	skeleton.add_bone("hips")
	skeleton.add_bone("spine")
	var player := AnimationPlayer.new()
	var library := AnimationLibrary.new()
	var walk := Animation.new()
	walk.length = 1.2
	library.add_animation(&"walk", walk)
	player.add_animation_library(&"", library)
	var report := Report.read(_asset([skeleton, player]))
	assert_eq((report["skeletons"] as Array)[0]["bones"], 2)
	assert_eq((report["animations"] as Array).size(), 1)
	assert_almost_eq(float((report["animations"] as Array)[0]["length"]), 1.2, 1e-5)
