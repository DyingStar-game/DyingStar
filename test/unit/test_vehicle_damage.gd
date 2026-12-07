extends GutTest
## VehicleDamage: what the blows did, kept as STATE -- zone health and at most 16 dents, written by the server,
## the same on every client, cleared by a repair.


func _part() -> VehicleDamage:
	var part := VehicleDamage.new()
	part.crush_force_n = 260000.0
	part.max_dent_m = 0.5
	part.zone_energy_j = 300000.0
	return part


## What Horizon (and the database) hand back: JSON, ints turned to floats.
func _through_json(data: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(data))


func test_a_vehicle_never_hit_sends_nothing() -> void:
	var part := _part()
	var data: Dictionary = {}
	part.write_changes(data)
	assert_false(data.has(VehicleDamage.KEY), "intact objects cost nothing, on the wire or in the database")
	assert_false(part.is_damaged())
	assert_eq(part.health("cab"), 1.0)


func test_a_blow_dents_its_zone_and_takes_its_health() -> void:
	var part := _part()
	var depth := part.hit("cab", 130000.0, Vector3(0.0, 1.2, -1.4), Vector3(0, 0, 1))
	assert_almost_eq(depth, 0.5, 1e-6, "130 kJ / 260 kN = 0.5 m, the cap")
	assert_almost_eq(part.health("cab"), 1.0 - 111.0 / 255.0, 1e-6, "130/300 of 255 = 110.5 -> 111 points")
	assert_eq(part.health("bed"), 1.0, "the other zones are untouched")
	var dents := part.dents()
	assert_eq(dents.size(), 1)
	assert_eq(dents[0].zone, "cab")
	assert_almost_eq(dents[0].position as Vector3, Vector3(0.0, 1.2, -1.4), Vector3.ONE * 1e-6)
	assert_almost_eq(dents[0].push as Vector3, Vector3(0, 0, 1), Vector3.ONE * 1e-6)
	assert_almost_eq(float(dents[0].radius), 0.9, 1e-6, "0.2 + 1.5 * 0.5, capped at 0.9")


func test_a_light_blow_takes_health_but_leaves_no_dent() -> void:
	var part := _part()
	assert_eq(part.hit("bed", 500.0, Vector3.ZERO, Vector3.UP), 0.0, "500 J / 260 kN = 2 mm, under 3 mm")
	assert_eq(part.dents().size(), 0)
	assert_lt(part.health("bed"), 1.0, "every blow over the threshold costs at least one point")
	assert_true(part.is_damaged())


func test_a_second_blow_on_the_same_spot_deepens_the_dent() -> void:
	var part := _part()
	part.hit("cab", 5000.0, Vector3(0.0, 1.0, -1.4), Vector3(0, 0, 1))
	var first: float = part.dents()[0].depth
	part.hit("cab", 5000.0, Vector3(0.02, 1.0, -1.4), Vector3(0, 0, 1))
	assert_eq(part.dents().size(), 1, "same spot: one dent")
	assert_gt(float(part.dents()[0].depth), first)
	part.hit("cab", 5000.0, Vector3(0.8, 0.2, -1.4), Vector3(0, 0, 1))
	assert_eq(part.dents().size(), 2, "elsewhere: a new dent")


func test_past_sixteen_dents_the_closest_merge() -> void:
	var part := _part()
	for i in 20:
		part.hit("bed", 5000.0, Vector3(0.0, 0.0, float(i)), Vector3.UP)
	assert_eq(part.dents().size(), VehicleDamage.MAX_DENTS)
	for d in part.dents():
		assert_lte(float(d.depth), part.max_dent_m + 1e-6, "a merged dent never passes the cap")
		assert_lte(float(d.radius), VehicleDamage.MAX_RADIUS_CM / 100.0 + 1e-6)


func test_health_never_goes_below_zero() -> void:
	var part := _part()
	for i in 5:
		part.hit("cab", 200000.0, Vector3.ZERO, Vector3.FORWARD)
	assert_eq(part.health("cab"), 0.0)


func test_the_state_crosses_the_wire_and_is_the_same_on_the_client() -> void:
	var server := _part()
	server.hit("cab", 46000.0, Vector3(-0.88, 1.7, -1.42), Vector3(0, 0, 1))
	server.hit("bed", 12000.0, Vector3(0.84, 0.64, 2.18), Vector3(0, 0, -1))
	var data: Dictionary = {}
	server.write_changes(data)
	assert_true(data.has(VehicleDamage.KEY))
	var client := _part()
	client.read(_through_json(data))
	assert_eq(client.dents(), server.dents(), "quantised by the server: decoded alike")
	assert_eq(client.health("cab"), server.health("cab"))
	data = {}
	server.write_changes(data)
	assert_false(data.has(VehicleDamage.KEY), "nothing new, nothing sent")


func test_the_same_value_again_changes_nothing() -> void:
	var server := _part()
	server.hit("cab", 46000.0, Vector3(-0.88, 1.7, -1.42), Vector3(0, 0, 1))
	var data: Dictionary = {}
	server.write_changes(data)
	var client := _part()
	client.read(_through_json(data))
	var seen := client.changes
	client.read(_through_json(data))
	assert_eq(client.changes, seen, "a snapshot resent: the dents are not drawn again")
	server.hit("bed", 12000.0, Vector3(0.84, 0.64, 2.18), Vector3(0, 0, -1))
	data = {}
	server.write_changes(data)
	client.read(_through_json(data))
	assert_gt(client.changes, seen, "a new blow is")


func test_a_repair_clears_everything_and_is_sent() -> void:
	var server := _part()
	server.hit("cab", 46000.0, Vector3.ZERO, Vector3.FORWARD)
	server.write_changes({})
	server.repair()
	assert_false(server.is_damaged())
	var data: Dictionary = {}
	server.write_changes(data)
	assert_true(data.has(VehicleDamage.KEY), "the cleared value must replace the stored one")
	var client := _part()
	client.read({VehicleDamage.KEY: {"v": 1, "parts": ["cab"], "hp": [100], "dents": [[0, 0, 0, 0, 0, 0, 127, 50, 80]]}})
	client.read(_through_json(data))
	assert_false(client.is_damaged())
	assert_eq(client.dents().size(), 0)


func test_the_server_carries_on_from_the_database() -> void:
	var server := _part()
	server.read({VehicleDamage.KEY: {"v": 1.0, "parts": ["cab"], "hp": [200.0], "dents": [[0.0, 0.0, 120.0,
			-140.0, 0.0, 0.0, 127.0, 40.0, 30.0]]}})
	server.hit("bed", 10000.0, Vector3(0, 0.5, 2.0), Vector3.DOWN)
	assert_almost_eq(server.health("cab"), 200.0 / 255.0, 1e-6)
	assert_eq(server.dents().size(), 2, "the stored dent stays, the new one is added")


func test_a_value_it_cannot_read_is_left_alone() -> void:
	var part := _part()
	part.hit("cab", 46000.0, Vector3.ZERO, Vector3.FORWARD)
	var before := part.dents()
	part.read({VehicleDamage.KEY: {"v": 2, "parts": [], "hp": [], "dents": []}})
	part.read({VehicleDamage.KEY: {"v": 1, "parts": ["cab"], "hp": [], "dents": []}})
	part.read({VehicleDamage.KEY: "broken"})
	assert_eq(part.dents(), before)


func test_sixteen_dents_fit_in_a_small_value() -> void:
	var part := _part()
	for i in 16:
		part.hit("bed" if i % 2 else "cab", 9000.0, Vector3(-1.0 + 0.13 * i, 0.5, -2.0 + 0.3 * i), Vector3.UP)
	var data: Dictionary = {}
	part.write_changes(data)
	var size := JSON.stringify(data[VehicleDamage.KEY]).length()
	gut.p("damage key, 16 dents: %d characters" % size)
	assert_lt(size, 900, "a few hundred bytes for the worst case")


func test_the_key_is_whitelisted_by_horizon() -> void:
	# A truck never hit sends no damage, so test_vehicle_state cannot see this key.
	var def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/vehicle_def.json"))
	var allowed: Array = []
	for channel in def["channels"]:
		allowed.append_array(channel["properties"])
	assert_has(allowed, VehicleDamage.KEY, "or Horizon drops it in silence, and it never comes back from the database")


func test_every_collision_zone_of_the_truck_is_named() -> void:
	var truck := (load("res://scenes/_universe/vehicles/ground/trucks/truck.tscn") as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	await wait_physics_frames(2)
	var zones: Array[String] = []
	for i in truck._shape_count():
		zones.append(truck.charpy_zone(i))
	zones.sort()
	assert_eq(zones, ["bed", "bed_left", "bed_rear", "bed_right", "cabin"] as Array[String],
			"one zone per col_* piece of the model, named after it")
	assert_eq(truck.charpy_zone(-1), "body", "a blow whose shape is unknown still lands somewhere")
