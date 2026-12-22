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
	var w := CharpyDents.WARP
	assert_between(half.y, -0.1 * pow(1.0 - pow(0.5 / (1.0 + w), 2), 2), -0.1 * pow(1.0 - pow(0.5 / (1.0 - w), 2), 2),
			"(1 - s^2)^2 halfway out, the outline's waves give or take")
	assert_eq(CharpyDents.displace(Vector3(0.5 * (1.0 + w), 0, 0), dents)[0], Vector3.ZERO,
			"nothing past the radius and its waves")
	assert_eq(CharpyDents.displace(Vector3(0, -0.45, 0), dents)[0], Vector3.ZERO,
			"nothing 0.9 radius deeper along the push: the far side of the body stays")
	assert_eq(CharpyDents.displace(Vector3(0, -0.1, 0), dents)[0], Vector3(0, -0.1, 0),
			"whole a little way along the push: the panel's thickness moves together")


func test_the_slope_is_the_exact_gradient() -> void:
	var long_one := _dent(Vector3(0.1, 0.2, 0), Vector3(0.3, -1, 0.2), 0.4, 0.12)
	long_one.axis = Vector3(1, 0, 0.3)
	long_one.aspect = 1.8
	var dents: Array[Dictionary] = [long_one]
	var at := Vector3(0.3, 0.15, 0.1)
	var d := CharpyDents.displace(at, dents)
	var h := 1e-4
	var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	for k in 3:
		var ahead: Vector3 = CharpyDents.displace(at + axes[k] * h, dents)[0]
		var behind: Vector3 = CharpyDents.displace(at - axes[k] * h, dents)[0]
		assert_almost_eq(d[k + 1], (ahead - behind) / (2.0 * h), Vector3.ONE * 1e-5,
				"column %d of the Jacobian against finite differences" % k)


func test_a_long_dent_reaches_farther_along_its_axis() -> void:
	var dent := _dent(Vector3.ZERO, Vector3.DOWN, 0.3, 0.1)
	dent.axis = Vector3.RIGHT
	dent.aspect = 3.0
	var dents: Array[Dictionary] = [dent]
	assert_lt(float(CharpyDents.displace(Vector3(0.6, 0, 0), dents)[0].y), -0.01, "0.6 m along: still dented")
	assert_eq(CharpyDents.displace(Vector3(0, 0, 0.6), dents)[0], Vector3.ZERO, "0.6 m across: untouched")


func test_the_outline_is_irregular_yet_the_same_for_everyone() -> void:
	var a := CharpyDents.shaped(_dent(Vector3(0.1, 1.2, 2.0), Vector3.BACK, 0.5, 0.1))
	var again := CharpyDents.shaped(_dent(Vector3(0.1, 1.2, 2.0), Vector3.BACK, 0.5, 0.1))
	var b := CharpyDents.shaped(_dent(Vector3(-0.4, 0.9, 2.0), Vector3.BACK, 0.5, 0.1))
	assert_eq(a.phases, again.phases, "drawn from the dent's centre: every client draws the same dent")
	assert_ne(a.phases, b.phases, "two dents, two outlines")
	var dents: Array[Dictionary] = [_dent(Vector3.ZERO, Vector3.DOWN, 0.5, 0.1)]
	var depths: Array[float] = []
	for i in 12:
		var at := Vector3(cos(TAU * i / 12.0), 0, sin(TAU * i / 12.0)) * 0.4
		depths.append(-float(CharpyDents.displace(at, dents)[0].y))
	assert_gt(depths.max() - depths.min(), 0.002, "at the same distance from the centre, not the same depth")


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


## Only the vertices a dent can reach are worked out (_within): none that displace() moves may be missed.
func test_every_vertex_a_dent_moves_is_worked_out() -> void:
	var dents: Array[Dictionary] = [
		CharpyDents.shaped(_dent(Vector3(0.2, 1.0, 0.1), Vector3.DOWN, 0.4, 0.1)),
		CharpyDents.shaped(_dent(Vector3(-0.6, 1.1, -0.4), Vector3(1.0, -1.0, 0.0).normalized(), 0.3, 0.2)),
	]
	var points := PackedVector3Array()
	for x in 25:
		for y in 9:
			for z in 25:
				points.append(Vector3(x - 12, y - 4, z - 12) * 0.1 + Vector3.UP)
	var kept := CharpyDents._within(points, dents)
	var moved := 0
	for v in points.size():
		if CharpyDents.displace(points[v], dents)[0] != Vector3.ZERO:
			moved += 1
			assert_true(v in kept, "vertex %d" % v)
	assert_gt(moved, 50)
	assert_lt(kept.size(), points.size() / 2, "and most of the others are left alone")


func test_two_objects_of_one_model_read_its_mesh_once() -> void:
	var first := _panel()
	var second := MeshInstance3D.new()
	second.mesh = first.mesh
	first.get_parent().add_child(second)
	second.transform = first.transform
	var shared := first.mesh
	var view := CharpyDents.new(first.get_parent())
	view.set_targets([first, second] as Array[MeshInstance3D])
	view.set_dents([_dent(Vector3(0, 1, 0), Vector3.DOWN, 0.6, 0.1)] as Array[Dictionary])
	while view.is_pending():
		view.process()
	var read: Dictionary = shared.get_meta(CharpyDents.READ_META)
	for mi in [first, second]:
		assert_same(mi.get_meta(CharpyDents.ORIGINAL_META).arrays, read.arrays)
	assert_almost_eq(_vertex_near(second.mesh, Vector3.ZERO).y, -0.1, 0.005)
	assert_almost_eq((read.arrays[0][Mesh.ARRAY_VERTEX] as PackedVector3Array)[0].y, 0.0, 1e-4, "the reading untouched")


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
	# On its roof, pushed down, by something 1 m by 0.8 m (as CharpyWatch measures a contact).
	truck.damage.hit("cabin", 30000.0, roof, Vector3.DOWN, {"major": 1.0, "minor": 0.8, "axis": Vector3.RIGHT})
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
