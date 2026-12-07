extends GutTest
## Charpy, layer 4: dents drawn on the meshes (CharpyDents) and the truck's meshes they bend.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"


func _dent(at: Vector3, push: Vector3, radius: float, depth: float) -> Dictionary:
	return {"zone": "cabin", "position": at, "push": push.normalized(), "radius": radius, "depth": depth}


func test_a_dent_is_deepest_at_its_centre_and_gone_at_its_radius() -> void:
	var dents: Array[Dictionary] = [_dent(Vector3.ZERO, Vector3.DOWN, 0.5, 0.1)]
	assert_almost_eq(CharpyDents.displace(Vector3.ZERO, dents)[0], Vector3(0, -0.1, 0), Vector3.ONE * 1e-6,
			"the full depth, along the push")
	var half: Vector3 = CharpyDents.displace(Vector3(0.25, 0, 0), dents)[0]
	assert_almost_eq(half.y, -0.1 * 0.75 * 0.75, 1e-6, "(1 - s^2)^2 halfway out")
	assert_eq(CharpyDents.displace(Vector3(0.5, 0, 0), dents)[0], Vector3.ZERO, "nothing at the radius")
	assert_eq(CharpyDents.displace(Vector3(0, -0.45, 0), dents)[0], Vector3.ZERO,
			"nothing 0.9 radius deeper along the push: the far side of the body stays")
	assert_eq(CharpyDents.displace(Vector3(0, -0.1, 0), dents)[0], Vector3(0, -0.1, 0),
			"whole a little way along the push: the panel's thickness moves together")


func test_the_slope_is_the_exact_gradient() -> void:
	var dents: Array[Dictionary] = [_dent(Vector3(0.1, 0.2, 0), Vector3(0.3, -1, 0.2), 0.6, 0.12)]
	var at := Vector3(0.3, 0.15, 0.1)
	var d := CharpyDents.displace(at, dents)
	var h := 1e-4
	var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	for k in 3:
		var ahead: Vector3 = CharpyDents.displace(at + axes[k] * h, dents)[0]
		var behind: Vector3 = CharpyDents.displace(at - axes[k] * h, dents)[0]
		assert_almost_eq(d[k + 1], (ahead - behind) / (2.0 * h), Vector3.ONE * 1e-5,
				"column %d of the Jacobian against finite differences" % k)


func test_a_flat_panel_tilts_its_normals_into_the_dent() -> void:
	var dents: Array[Dictionary] = [_dent(Vector3.ZERO, Vector3.DOWN, 0.5, 0.1)]
	var bend := CharpyDents.bend_basis(CharpyDents.displace(Vector3(0.2, 0, 0), dents))
	var normal := (bend.inverse().transposed() * Vector3.UP).normalized()
	assert_lt(normal.x, -0.05, "on the dent's slope the surface faces back towards its centre")


func test_paint_scrapes_off_metal_only() -> void:
	var metal := StandardMaterial3D.new()
	metal.resource_name = "mat_metal_yellow_hauling"
	var glass := StandardMaterial3D.new()
	glass.resource_name = "mat_glass_dark_tinted"
	assert_true(CharpyDents.scraped(metal))
	assert_false(CharpyDents.scraped(glass))


## A 2 m square of 21 x 21 vertices with LODs and a metal material, under a frame node.
func _panel() -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = Vector2(2, 2)
	plane.subdivide_width = 19
	plane.subdivide_depth = 19
	var importer := ImporterMesh.new()
	var metal := StandardMaterial3D.new()
	metal.resource_name = "mat_metal_test"
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, plane.surface_get_arrays(0), [], {}, metal)
	importer.generate_lods(25.0, 60.0, [])
	var mi := MeshInstance3D.new()
	mi.mesh = importer.get_mesh()
	var frame := Node3D.new()
	add_child_autofree(frame)
	frame.add_child(mi)
	mi.position = Vector3(0, 1, 0)
	return mi


func _vertex_near(mesh: Mesh, at: Vector3) -> Vector3:
	var best := Vector3.INF
	for p in (mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		if Vector2(p.x - at.x, p.z - at.z).length() < Vector2(best.x - at.x, best.z - at.z).length():
			best = p
	return best


func test_a_mesh_is_dented_on_a_copy_that_keeps_its_lods() -> void:
	var mi := _panel()
	var original := mi.mesh
	var dents_view := CharpyDents.new(mi.get_parent())
	dents_view.set_targets([mi] as Array[MeshInstance3D])
	dents_view.set_dents([_dent(Vector3(0, 1, 0), Vector3.DOWN, 0.6, 0.1)] as Array[Dictionary])
	while dents_view.is_pending():
		dents_view.process()
	assert_ne(mi.mesh, original, "a copy: the original is shared by every copy of the model")
	assert_almost_eq(_vertex_near(mi.mesh, Vector3.ZERO).y, -0.1, 0.005, "the centre pushed in (mesh frame)")
	assert_almost_eq(_vertex_near(mi.mesh, Vector3(0.9, 0, 0.9)).y, 0.0, 1e-4, "the corners untouched")
	var before: Dictionary = (original.get("_surfaces") as Array)[0]
	var after: Dictionary = (mi.mesh.get("_surfaces") as Array)[0]
	assert_eq(after.vertex_count, before.vertex_count)
	assert_eq((after.get("lods", []) as Array).size(), (before.get("lods", []) as Array).size(), "the LODs kept")
	assert_gt((before.get("lods", []) as Array).size(), 0, "the panel had LODs to keep")
	var own := mi.get_surface_override_material(0)
	assert_not_null(own, "the metal got its own material")
	if own != null:
		assert_true(own.next_pass is ShaderMaterial, "with the scrape pass")
	assert_eq((original.surface_get_material(0) as Material).next_pass, null, "the shared material untouched")
	assert_eq(dents_view.cycle_stats.meshes, 1)
	assert_gt(dents_view.cycle_stats.moved, 0)


func test_no_dent_puts_the_original_back() -> void:
	var mi := _panel()
	var original := mi.mesh
	var dents_view := CharpyDents.new(mi.get_parent())
	dents_view.set_targets([mi] as Array[MeshInstance3D])
	dents_view.set_dents([_dent(Vector3(0, 1, 0), Vector3.DOWN, 0.6, 0.1)] as Array[Dictionary])
	while dents_view.is_pending():
		dents_view.process()
	dents_view.clear()
	assert_eq(mi.mesh, original, "a repair shows the model as it was")
	assert_null(mi.get_surface_override_material(0))
	assert_false(mi.has_meta(CharpyDents.ORIGINAL_META))


func test_a_new_dent_elsewhere_leaves_a_dented_mesh_alone() -> void:
	var mi := _panel()
	var dents_view := CharpyDents.new(mi.get_parent())
	dents_view.set_targets([mi] as Array[MeshInstance3D])
	var here := _dent(Vector3(0, 1, 0), Vector3.DOWN, 0.6, 0.1)
	dents_view.set_dents([here] as Array[Dictionary])
	while dents_view.is_pending():
		dents_view.process()
	var dented := mi.mesh
	dents_view.set_dents([here, _dent(Vector3(5, 1, 0), Vector3.DOWN, 0.6, 0.1)] as Array[Dictionary])
	assert_false(dents_view.is_pending(), "its own dents are the same: not rebuilt")
	assert_eq(mi.mesh, dented)
	dents_view.set_dents([here, _dent(Vector3(0.5, 1, 0.5), Vector3.DOWN, 0.4, 0.05)] as Array[Dictionary])
	assert_true(dents_view.is_pending(), "a new dent on it: rebuilt")


func test_a_dent_far_away_leaves_the_mesh_alone() -> void:
	var mi := _panel()
	var original := mi.mesh
	var dents_view := CharpyDents.new(mi.get_parent())
	dents_view.set_targets([mi] as Array[MeshInstance3D])
	dents_view.set_dents([_dent(Vector3(5, 1, 0), Vector3.DOWN, 0.6, 0.1)] as Array[Dictionary])
	assert_false(dents_view.is_pending(), "out of reach: not even queued")
	assert_eq(mi.mesh, original)


func test_the_truck_dents_its_body_not_its_wheels() -> void:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	await wait_physics_frames(2)
	var names: Array[String] = []
	for mi in truck._dent_targets():
		names.append(String(mi.name).to_lower())
	assert_has(names, "carrosserie", "the cab's body")
	for n in names:
		assert_false(n.contains("wheel"), "%s turns on its own: a dent would turn with it" % n)
		assert_false(n.begins_with("col_"), "%s is never drawn" % n)
	var roof := Vector3.INF
	for child in truck.get_children():
		var col := child as CollisionShape3D
		if col != null and str(col.get_meta(Vehicle.CHARPY_ZONE_META, "")) == "cabin":
			var box := col.transform * col.shape.get_debug_mesh().get_aabb()
			roof = Vector3(box.get_center().x, box.end.y, box.get_center().z)
	assert_ne(roof, Vector3.INF, "the cab's collision zone")
	truck.damage.hit("cabin", 30000.0, roof, Vector3.DOWN)  # on its roof, pushed down
	truck._update_dents()
	while truck._dents_view.is_pending():
		truck._update_dents()
	assert_gt(truck._dents_view.cycle_stats.moved, 0, "a 30 kJ blow on the cab's roof bends some of its vertices")
	truck.server_repair()
	truck._update_dents()
	while truck._dents_view.is_pending():
		truck._update_dents()
	for mi in truck._dent_targets():
		assert_false(mi.has_meta(CharpyDents.ORIGINAL_META), "%s as new after a repair" % mi.name)
