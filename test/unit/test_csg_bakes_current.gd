extends GutTest
## The machines' CSG blockouts are drawn from meshes baked beside their scenes (CsgBake): a garage's took
## ~90 ms of Godot's CSG work on arrival. A blockout changed without baking again would draw its old shape:
## this test says which one, and the fix is
##   godot --headless --path . res://tools/bake_csg.tscn

const DISPENSER := "res://scenes/_universe/structures/dispenser/component_dispenser.tscn"


func test_every_blockout_is_baked_from_its_current_csg() -> void:
	for path: String in CsgBake.SCENES:
		var root := (load(path) as PackedScene).instantiate()
		var roots := CsgBake.own_roots(root)
		assert_gt(roots.size(), 0, "%s has a blockout to bake" % path)
		for csg in roots:
			var node_path := str(root.get_path_to(csg))
			var baked := CsgBake.baked_path(path, node_path)
			assert_true(ResourceLoader.exists(baked), "%s:%s is baked (%s)" % [path, node_path, baked])
			if ResourceLoader.exists(baked):
				var mesh := load(baked) as Mesh
				assert_eq(str(mesh.get_meta(CsgBake.SIGNATURE_META, "")), CsgBake.signature(csg),
						"%s:%s changed since it was baked: run tools/bake_csg.tscn" % [path, node_path])
		root.free()  # freed before the frame ends: its CSG is never worked out


func test_a_machine_draws_its_baked_blockout() -> void:
	var root := (load(DISPENSER) as PackedScene).instantiate()
	var sprites := root.find_children("*", "Sprite3D", true, false).size()
	CsgBake.swap(root)
	assert_eq(CsgBake.own_roots(root).size(), 0, "no CSG left to work out")
	var blockout := root.get_node("Blockout") as MeshInstance3D
	assert_not_null(blockout, "the blockout is a mesh, under its own name")
	assert_true(blockout.has_meta(CsgBake.BAKED_META))
	assert_not_null(root.get_node_or_null("FlapHinge/Flap") as MeshInstance3D, "the flap too, under its hinge")
	assert_eq(root.find_children("*", "Sprite3D", true, false).size(), sprites, "what hung in the blockout kept")
	root.free()


func test_the_brand_colour_reaches_the_baked_blockout() -> void:
	var root := (load(DISPENSER) as PackedScene).instantiate()
	CsgBake.swap(root)
	AresBrand.wear(root, AresBrand.Subsidiary.CORP)
	var blockout := root.get_node("Blockout") as MeshInstance3D
	var brand: Array = blockout.mesh.get_meta(CsgBake.BRAND_META, [])
	assert_gt(brand.size(), 0, "the brand's faces have a surface of their own")
	for surface: int in brand:
		var painted := blockout.get_surface_override_material(surface) as StandardMaterial3D
		assert_not_null(painted)
		assert_eq(painted.albedo_color, AresBrand.colour(AresBrand.Subsidiary.CORP))
	root.free()


func test_a_terrain_pad_footprint_stays_a_csg_box() -> void:
	var root := (load("res://scenes/_universe/structures/dispenser/food_dispenser.tscn") as PackedScene).instantiate()
	CsgBake.swap(root)
	assert_true(root.get_node_or_null("TerrainPad/Ground") is CSGBox3D, "the pad reads its CSGBox3D")
	root.free()
