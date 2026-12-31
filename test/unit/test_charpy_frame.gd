extends GutTest
## Charpy, the frame: a body crushed by a blow keeps ONE shape, worked out where the physics runs and read back the same by
## everyone; its metal, its collision and its wheels all follow it, and a repair puts them back exactly.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const BOX := AABB(Vector3(-0.9, -0.2, -1.4), Vector3(1.8, 1.9, 3.4))


## The nose pushed in by [param depth] (m), fading out towards the back.
func _crushed(depth: float) -> CharpyFrame:
	var blank := CharpyFrame.over(BOX, CharpyCrash.CELL_M)
	var shape := blank.moved.duplicate()
	for i in shape.size() / 3:
		var z := blank.origin.z + (i / (blank.size.x * blank.size.y)) * blank.cell
		shape[i * 3 + 2] = roundi(1000.0 * depth * clampf(1.0 - (z + 1.4) / 1.6, 0.0, 1.0))
		shape[i * 3] = (i * 7) % 13 - 6
	return blank.bent(shape)


func _truck() -> Vehicle:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	return truck


## The hulls of [param truck]'s body, the points of each, and where its wheels hang from.
func _built(truck: Vehicle) -> Array:
	var out: Array = []
	for child in truck.get_children():
		var col := child as CollisionShape3D
		if col != null and col.shape is ConvexPolygonShape3D and not col.is_queued_for_deletion():
			out.append((col.shape as ConvexPolygonShape3D).points)
	for wheel in truck.hung_wheels():
		out.append(truck.wheel_mount(wheel))
	return out


func test_the_shape_comes_back_the_same_from_the_wire() -> void:
	var shape := _crushed(0.8)
	var sent := JSON.stringify(shape.to_wire())
	var back := CharpyFrame.from_wire(JSON.parse_string(sent))
	assert_not_null(back)
	assert_eq(back.moved, shape.moved, "to the millimetre")
	assert_eq(back.size, shape.size)
	assert_almost_eq(back.origin, shape.origin, Vector3.ONE * 1e-6)
	assert_lt(sent.length(), 4096, "a wreck is a few KB")


func test_what_is_not_a_shape_is_refused() -> void:
	var good := _crushed(0.5).to_wire()
	assert_null(CharpyFrame.from_wire({}))
	assert_null(CharpyFrame.from_wire("nothing"))
	for broken: Dictionary in [{"n": [2, 2, 5000]}, {"n": [9, 9, 9]}, {"c": 0}, {"o": [1, 2]}]:
		assert_null(CharpyFrame.from_wire(good.merged(broken, true)), "refused with %s" % broken)


func test_a_point_goes_with_the_metal_and_can_be_traced_back() -> void:
	var shape := _crushed(0.6)
	var nose := Vector3(0.3, 0.5, -1.35)
	assert_almost_eq(shape.at(nose).z, 0.58, 0.05)
	assert_almost_eq(shape.at(Vector3(0.0, 0.5, 1.8)).z, 0.0, 0.01, "the tail stays")
	assert_almost_eq(shape.rest_of(nose + shape.at(nose)), nose, Vector3.ONE * 0.01)


func test_the_wrench_straightens_near_itself_only() -> void:
	var shape := _crushed(0.6)
	var left := Vector3(-0.8, 0.5, -1.4)
	var right := Vector3(0.8, 0.5, -1.4)
	var after := shape.straightened(left, 0.8, 0.5)
	assert_lt(after.at(left).length(), shape.at(left).length() * 0.75)
	assert_almost_eq(after.at(right), shape.at(right), Vector3.ONE * 1e-6)


func test_the_damage_carries_the_shape() -> void:
	var server := VehicleDamage.new()
	server.bend(_crushed(0.7))
	var depth := server.hit("cabin", 100000.0, Vector3(0, 0.5, -1.4), Vector3.BACK, {}, true)
	assert_gt(depth, 0.0, "the blow still counts")
	var data := {}
	server.write_changes(data)
	var client := VehicleDamage.new()
	client.read(JSON.parse_string(JSON.stringify(data)))
	assert_eq(client.frame().moved, server.frame().moved)
	assert_eq(float(client.dents()[0].depth), 0.0, "the frame moved the metal: the dent is only its mark")
	assert_gt(float(client.dents()[0].scar), 0.0)
	var seen := client.changes
	client.read(JSON.parse_string(JSON.stringify(data)))
	assert_eq(client.changes, seen, "the same state again changes nothing")
	server.repair()
	data = {}
	server.write_changes(data)
	client.read(JSON.parse_string(JSON.stringify(data)))
	assert_null(client.frame(), "straight again after a repair")


func test_damage_from_before_the_frame_still_reads() -> void:
	var part := VehicleDamage.new()
	part.read({VehicleDamage.KEY: {"v": 4, "parts": ["cabin"], "hp": [100], "dents": [], "sand": [0, 0, 0, 0]}})
	assert_almost_eq(part.health("cabin"), 100.0 / 255.0, 1e-6)
	assert_null(part.frame())


func test_a_blow_takes_no_more_than_it_brings_and_twice_the_same() -> void:
	if not CharpyCrash.available():
		pending("the C# assembly is not built here")
		return
	var body := RigidBody3D.new()
	body.mass = 1400.0
	body.gravity_scale = 0.0
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3(0.0, 0.5, 0.2)
	add_child_autofree(body)
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	(col.shape as BoxShape3D).size = Vector3(8.0, 6.0, 1.0)
	wall.add_child(col)
	wall.position = Vector3(0.0, 0.5, BOX.position.z - 0.5)
	add_child_autofree(wall)
	await wait_physics_frames(2)
	var hull := BoxMesh.new()
	hull.size = BOX.size
	var shape := CharpyFrame.over(BOX, CharpyCrash.CELL_M)
	var sheets: Array[Array] = [CharpyCrash.sheet(hull.get_mesh_arrays(), null, Transform3D(Basis.IDENTITY, BOX.get_center()))]
	CharpyCrash.learn("test_box", sheets, shape, body.mass, 260000.0)
	var found: Array[PackedInt32Array] = []
	for turn in 2:
		var crash := CharpyCrash.new(body)
		crash.begin("test_box", shape, Vector3(0.0, 0.0, -14.0), Vector3.ZERO, Vector3.ZERO, Vector3.BACK, PackedVector3Array(), INF, INF,
				[body.get_rid()] as Array[RID])
		var bent: CharpyFrame = null
		while bent == null and crash.is_running():
			await wait_physics_frames(1)
			bent = crash.take()
		assert_not_null(bent)
		if bent == null:
			return
		found.append(bent.moved)
		assert_between(bent.depth(), 0.15, 1.2, "50 km/h into a wall")
		assert_lt(crash.velocity_after().length(), 5.0, "it does not bounce back as it came")
		assert_lt(0.5 * body.mass * crash.velocity_after().length_squared(), 0.5 * body.mass * 14.0 * 14.0, "energy is lost, never made")
	assert_eq(found[0], found[1], "the same blow, the same wreck")


## How deep (m) a box all of [param family] is crushed by a wall at 40 km/h.
func _depth_of(family: String) -> float:
	var body := RigidBody3D.new()
	body.mass = 1400.0
	body.gravity_scale = 0.0
	add_child_autofree(body)
	var hull := BoxMesh.new()
	hull.size = BOX.size
	var made := StandardMaterial3D.new()
	made.resource_name = "mat_%s_test" % family
	var shape := CharpyFrame.over(BOX, CharpyCrash.CELL_M)
	var sheets: Array[Array] = [CharpyCrash.sheet(hull.get_mesh_arrays(), made, Transform3D(Basis.IDENTITY, BOX.get_center()))]
	CharpyCrash.learn("test_box_" + family, sheets, shape, body.mass, 260000.0)
	var crash := CharpyCrash.new(body)
	crash.begin("test_box_" + family, shape, Vector3(0.0, 0.0, -11.0), Vector3.ZERO, Vector3.ZERO, Vector3.BACK, PackedVector3Array(), INF,
			INF, [body.get_rid()] as Array[RID])
	var bent: CharpyFrame = null
	while bent == null and crash.is_running():
		await wait_physics_frames(1)
		bent = crash.take()
	return bent.depth() if bent != null else 0.0


func test_a_body_is_crushed_as_what_it_is_made_of() -> void:
	if not CharpyCrash.available():
		pending("the C# assembly is not built here")
		return
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	(col.shape as BoxShape3D).size = Vector3(8.0, 6.0, 1.0)
	wall.add_child(col)
	wall.position = Vector3(0.0, 0.5, BOX.position.z - 0.5)
	add_child_autofree(wall)
	await wait_physics_frames(2)
	var steel: float = await _depth_of("metal")
	var plastic: float = await _depth_of("plastic")
	var glass: float = await _depth_of("glass")
	assert_gt(steel, 0.05)
	assert_gt(plastic, steel * 1.5, "a plastic body gives in more than a steel one")
	assert_gt(glass, steel * 1.5, "a glass one breaks")


func test_a_hull_is_cut_where_the_metal_goes_hollow() -> void:
	var box := PackedVector3Array()
	for i in 8:
		box.append(BOX.get_endpoint(i))
	var whole := VehicleFrame.split(box, CharpyFrame.over(BOX, CharpyCrash.CELL_M))
	assert_eq(whole.size(), 1, "a body not bent keeps its one hull")
	# A pole's print: the middle of the nose pushed in by 0.8 m, its sides left where they were.
	var blank := CharpyFrame.over(BOX, CharpyCrash.CELL_M)
	var moved := blank.moved.duplicate()
	for i in moved.size() / 3:
		var x := blank.origin.x + (i % blank.size.x) * blank.cell
		var z := blank.origin.z + (i / (blank.size.x * blank.size.y)) * blank.cell
		moved[i * 3 + 2] = roundi(800.0 * clampf(1.0 - absf(x) / 0.6, 0.0, 1.0) * clampf(1.0 - (z + 1.4) / 1.5, 0.0, 1.0))
	var shape := blank.bent(moved)
	var pieces := VehicleFrame.split(box, shape)
	assert_between(pieces.size(), 2, 16)
	for piece in pieces:
		assert_gte(piece.size(), 4)
		for p in piece:
			assert_true(BOX.grow(0.001).has_point(p), "a cut makes no metal")


func test_the_cut_of_a_box_keeps_both_halves_whole() -> void:
	var box := PackedVector3Array()
	for i in 8:
		box.append(BOX.get_endpoint(i))
	for side: float in [-1.0, 1.0]:
		var half := Vehicle.points_box(VehicleFrame.cut(box, 2, 0.5, side))
		var wanted := Vector3(BOX.size.x, BOX.size.y, 0.5 - BOX.position.z if side < 0.0 else BOX.end.z - 0.5)
		assert_almost_eq(half.size, wanted, Vector3.ONE * 1e-4)


func test_a_client_gets_the_same_body_and_a_repair_gives_it_back() -> void:
	var server := _truck()
	var client := _truck()
	await wait_physics_frames(3)
	var as_new := _built(server)
	var shape := _crushed(0.9)
	server.damage.bend(shape)
	server.crumple.show(false)
	var data := {}
	server.damage.write_changes(data)
	client.damage.read(JSON.parse_string(JSON.stringify(data)))
	client.crumple.show(false)
	var bent := _built(server)
	assert_ne(bent, as_new, "the collision and the wheels moved")
	assert_eq(_built(client), bent, "and the same for a client, who only read the damage")
	server.damage.repair()
	server.crumple.show(false)
	await wait_physics_frames(1)
	assert_eq(_built(server).size(), as_new.size(), "no piece left behind")
	var back := _built(server)
	for i in as_new.size():
		if as_new[i] is Transform3D:
			assert_true((back[i] as Transform3D).is_equal_approx(as_new[i]), "wheel hung where it was")
		else:
			assert_eq(back[i], as_new[i], "hull as built")


func test_the_metal_is_folded_with_the_body_and_comes_back_as_new() -> void:
	if CharpyDents._metal() == null:
		pending("the C# assembly is not built here")
		return
	var truck := _truck()
	await wait_physics_frames(2)
	var body: MeshInstance3D = null
	for mi in truck.dent_targets():
		if String(mi.name).to_lower() == "carrosserie":
			body = mi
	var as_new := body.mesh
	truck.damage.bend(_crushed(0.9))
	truck._update_dents()
	while truck._dents_view.is_pending():
		await wait_process_frames(1)
		truck._update_dents()
	assert_ne(body.mesh, as_new, "the body is drawn crushed")
	assert_gt(body.mesh.get_aabb().position.z, as_new.get_aabb().position.z + 0.4, "its nose went in")
	assert_eq(body.mesh.get_surface_count(), as_new.get_surface_count(), "with the materials it had")
	truck.server_repair()
	truck._update_dents()
	while truck._dents_view.is_pending():
		truck._update_dents()
	assert_eq(body.mesh, as_new, "as new after a repair")


func test_a_vehicle_that_leaves_while_its_metal_is_worked_out_breaks_nothing() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	truck.damage.bend(_crushed(0.9))
	truck._update_dents()
	truck.damage.bend(_crushed(0.4))  # hit again before the first shape is drawn
	truck._update_dents()
	truck.free()
	await wait_process_frames(5)
	assert_false(is_instance_valid(truck))


func test_a_door_pulled_out_of_shape_jams_then_leaves() -> void:
	var rules := VehicleFailures.new(VehicleDamage.new())
	rules.door_tear_m = 0.4
	assert_eq(rules.door_strain(0.0), 0.0)
	assert_almost_eq(rules.door_strain(0.2), 0.5, 1e-6)
	assert_eq(rules.door_strain(0.9), 1.0)
