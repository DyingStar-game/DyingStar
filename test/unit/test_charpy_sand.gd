extends GutTest
## Charpy, layer 10: the wind's sand wears what is left out in a storm (CharpySand, CharpyWeathering), the
## wear is kept and sent with the damage (VehicleDamage "sand") and drawn over the meshes (CharpySandView).

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"


func test_calm_air_and_breezes_wear_nothing_a_storm_does() -> void:
	assert_eq(CharpySand.wear_per_s(0.0, 6.0, 1.0, 7200.0), 0.0, "calm air")
	assert_eq(CharpySand.wear_per_s(3.0, 6.0, 1.0, 7200.0, 8.0), 0.0, "dusty air with no wind to drive it: nothing")
	assert_eq(CharpySand.wear_per_s(3.0, 6.0, 1.0, 7200.0), 0.0, "a breeze under the threshold lifts no sand")
	assert_almost_eq(CharpySand.wear_per_s(12.0, 6.0, 1.0, 7200.0), 1.0 / 7200.0, 1e-7,
			"a full storm (twice the threshold) wears it out in full_wear_s")
	assert_eq(CharpySand.wear_per_s(12.0, 6.0, 0.0, 7200.0), 0.0, "under a roof, out of the wind: nothing")
	assert_lt(CharpySand.wear_per_s(12.0, 6.0, 0.5, 7200.0), CharpySand.wear_per_s(12.0, 6.0, 1.0, 7200.0),
			"in a lee: less")


func test_the_sand_hits_the_side_the_wind_comes_from() -> void:
	var side := CharpySand.from_side(Vector3(10.0, 0.0, 0.0), Basis.IDENTITY)
	assert_almost_eq(side.distance_to(Vector3.LEFT), 0.0, 1e-5, "a wind blowing to +X hits the -X side")
	var turned := CharpySand.from_side(Vector3(10.0, 0.0, 0.0), Basis(Vector3.UP, PI / 2.0))
	assert_almost_eq(turned.distance_to(Vector3.FORWARD), 0.0, 1e-5, "in the body's own frame")
	assert_eq(CharpySand.from_side(Vector3.ZERO, Basis.IDENTITY), Vector3.ZERO, "no wind, no side")


func test_the_wear_is_kept_to_the_percent_and_sent_with_the_damage() -> void:
	var damage := VehicleDamage.new()
	assert_false(damage.sandblast(0.004, Vector3.LEFT), "under half a percent: nothing the clients would see")
	assert_eq(damage.sand(), 0.0)
	assert_true(damage.sandblast(0.1, Vector3.LEFT), "ten percent more")
	assert_almost_eq(damage.sand(), 0.1, 0.006)
	assert_almost_eq(damage.sand_from().distance_to(Vector3.LEFT), 0.0, 0.02, "from the left")
	assert_true(damage.is_damaged(), "sand-worn is damaged")
	var data := {}
	damage.write_changes(data)
	assert_true((data[VehicleDamage.KEY] as Dictionary).has("sand"), "sent with the damage")
	var client := VehicleDamage.new()
	client.read(JSON.parse_string(JSON.stringify(data)))  # through the JSON, ints back as floats
	assert_almost_eq(client.sand(), damage.sand(), 1e-6, "every client gets the same percent")
	assert_almost_eq(client.sand_from().distance_to(damage.sand_from()), 0.0, 1e-6, "and the same side")


func test_older_damage_reads_as_no_sand_and_only_a_workshop_clears_it() -> void:
	var old := VehicleDamage.new()
	old.read({VehicleDamage.KEY: {"v": 3, "parts": ["cabin"], "hp": [200], "dents": []}})
	assert_almost_eq(old.health("cabin"), 200.0 / VehicleDamage.FULL_HP, 1e-6, "a version 3 value is read")
	assert_eq(old.sand(), 0.0, "with no sand")
	var damage := VehicleDamage.new()
	damage.sandblast(0.3, Vector3.FORWARD)
	damage.hit("cabin", 50000.0, Vector3(0.0, 1.0, -2.0), Vector3.BACK)
	damage.mend("cabin", Vector3(0.0, 1.0, -2.0), 1.0, 1.0, 1.0, 1.0)
	assert_almost_eq(damage.sand(), 0.3, 0.006, "the wrench mends no paint")
	damage.repair()
	assert_eq(damage.sand(), 0.0, "a workshop's repair does")
	assert_false(damage.is_damaged())


func test_the_wear_wears_out_at_full() -> void:
	var damage := VehicleDamage.new()
	damage.sandblast(0.9, Vector3.UP)
	damage.sandblast(0.9, Vector3.UP)
	assert_eq(damage.sand(), 1.0, "worn out, no further")
	assert_false(damage.sandblast(0.1, Vector3.UP), "and nothing changes any more")


func test_the_view_lays_its_pass_over_the_meshes_and_takes_it_back() -> void:
	var frame := Node3D.new()
	add_child_autofree(frame)
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.position = Vector3(1.0, 2.0, 3.0)
	frame.add_child(mi)
	var before := StandardMaterial3D.new()
	mi.material_overlay = before
	var view := CharpySandView.new(frame)
	view.set_targets([mi] as Array[MeshInstance3D])
	view.show_wear(0.4, Vector3.LEFT)
	var pass_mat := mi.material_overlay as ShaderMaterial
	assert_not_null(pass_mat, "a sand pass over the mesh")
	assert_almost_eq(float(pass_mat.get_shader_parameter("sand_amount")), 0.4, 1e-6)
	var to_frame: Projection = pass_mat.get_shader_parameter("mesh_to_frame")
	assert_almost_eq(Vector3(to_frame.w.x, to_frame.w.y, to_frame.w.z).distance_to(mi.position), 0.0, 1e-6,
			"in the object's frame")
	view.show_wear(0.6, Vector3.LEFT)
	assert_eq(mi.material_overlay, pass_mat, "a new amount only changes the parameters")
	view.show_wear(0.0, Vector3.ZERO)
	assert_eq(mi.material_overlay, before, "no wear: the mesh as it was")


func test_a_truck_takes_the_sand_and_is_weathered_where_it_simulates() -> void:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	await wait_physics_frames(2)
	assert_true(CharpyWeathering.of(get_tree()).is_exposed(truck), "a bench truck is weathered")
	truck.charpy_weather(0.2, Vector3.RIGHT)
	assert_almost_eq(truck.damage.sand(), 0.2, 0.006, "worn")
	assert_eq(CharpyWeathering.weather_one(truck, 60.0), 0.0, "off a planet: no weather, no wear")
	truck.server_repair()
	assert_eq(truck.damage.sand(), 0.0, "repaired")


func test_a_dust_wall_crossing_wears_about_a_third() -> void:
	# ~3 min of the wall's thick part (tau 8) in a wind at twice the threshold, out in the open.
	var crossing := CharpySand.wear_per_s(12.0, 6.0, 1.0, 7200.0, 8.0) * 180.0
	assert_between(crossing, 0.2, 0.4, "one wall leaves the paint visibly pitted, a few take it off")
	var clear := CharpySand.wear_per_s(12.0, 6.0, 1.0, 7200.0) * 180.0
	assert_lt(clear, 0.05, "the same wind without the wall's dust: barely a trace")


func test_a_body_freed_while_exposed_is_dropped_quietly() -> void:
	var weathering := CharpyWeathering.new()
	add_child_autofree(weathering)
	var body := Node3D.new()
	add_child(body)
	weathering.expose(body)
	body.free()  # torn down at once, never unexposed
	weathering.weather_all(10.0)
	assert_eq(weathering._bodies.size(), 0, "forgotten, with no engine error (GUT fails on one)")
