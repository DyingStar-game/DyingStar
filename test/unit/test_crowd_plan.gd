extends GutTest

## CrowdPlan: the background crowd's position is a pure function of (village seed, citizen, hour, places), so the
## client and the server compute the same one.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_plan.gd

const PLACES: Array = [
	{ "kind": "home", "pos": Vector3(0, 0, 0) },
	{ "kind": "home", "pos": Vector3(10, 0, 0) },
	{ "kind": "work", "pos": Vector3(100, 0, 0) },
	{ "kind": "leisure", "pos": Vector3(50, 0, 50) },
]


## The village's hour at which citizen [param citizen] lives hour [param own] of their day (some work at night).
func _at(s: int, citizen: int, own: float) -> float:
	return own - 12.0 if CrowdPlan.works_at_night(s, citizen) else own


func test_some_work_at_night_and_live_the_same_day_half_a_day_later() -> void:
	var night := 0
	for citizen in 1000:
		if CrowdPlan.works_at_night(5, citizen):
			night += 1
			assert_eq(CrowdPlan.plan(5, citizen, 1.0, PLACES)["activity"], CrowdPlan.Activity.WORKING)
	assert_almost_eq(night / 1000.0, CrowdPlan.NIGHT_SHARE, 0.04)


func test_same_inputs_give_the_same_plan() -> void:
	var s := CrowdPlan.seed_of("0f2f6a1e-8c0a-4c43-9d0e-2a3a8f8f0001")
	for citizen in 50:
		for hour in [0.0, 5.9, 7.2, 9.0, 12.5, 17.3, 19.0, 21.7, 23.99]:
			assert_eq(CrowdPlan.plan(s, citizen, hour, PLACES), CrowdPlan.plan(s, citizen, hour, PLACES))


func test_the_seed_comes_from_the_uuid_only() -> void:
	assert_eq(CrowdPlan.seed_of("a"), CrowdPlan.seed_of("a"))
	assert_ne(CrowdPlan.seed_of("a"), CrowdPlan.seed_of("b"))


func test_a_citizen_sleeps_at_night_and_works_by_day() -> void:
	var s := 12345
	for citizen in 30:
		assert_eq(CrowdPlan.plan(s, citizen, _at(s, citizen, 3.0), PLACES)["activity"], CrowdPlan.Activity.SLEEPING)
		assert_eq(CrowdPlan.plan(s, citizen, _at(s, citizen, 13.0), PLACES)["activity"], CrowdPlan.Activity.WORKING)


func test_the_walk_stays_between_its_two_places() -> void:
	var s := 77
	for citizen in 30:
		for step in 48:
			var p := CrowdPlan.plan(s, citizen, step * 0.5, PLACES)
			var slack := CrowdPlan.WORK_SPREAD_M + 0.001  # the widest spot: outdoors at work
			assert_true(p["pos"].x >= -slack and p["pos"].x <= 100.0 + slack, "x within the places, give or take a citizen's own spot")


func test_the_hour_wraps_and_citizens_do_not_all_move_as_one() -> void:
	assert_eq(CrowdPlan.plan(9, 3, 13.0, PLACES), CrowdPlan.plan(9, 3, 37.0, PLACES))
	var starts := {}
	for citizen in 40:
		for step in 96:
			if CrowdPlan.plan(9, citizen, step * 0.25, PLACES)["activity"] == CrowdPlan.Activity.WORKING:
				starts[step] = true
				break
	assert_gt(starts.size(), 2, "shifts spread the start of the day")


func test_a_village_without_home_or_work_does_not_crash() -> void:
	assert_eq(CrowdPlan.plan(1, 1, 12.0, [])["pos"], Vector3.ZERO)
	var only_home := [{ "kind": "home", "pos": Vector3(4, 0, 4) }]
	var near: Vector3 = CrowdPlan.plan(1, 1, 12.0, only_home)["pos"]
	assert_lte(absf(near.x - 4.0), CrowdPlan.WORK_SPREAD_M)
	assert_lte(absf(near.z - 4.0), CrowdPlan.WORK_SPREAD_M)


func test_at_work_most_are_inside_and_the_few_outdoors_are_spread_not_stacked() -> void:
	var s := CrowdPlan.seed_of("0f2f6a1e-8c0a-4c43-9d0e-2a3a8f8f0001")
	var inside := 0
	var spots := {}
	for citizen in 400:
		var p := CrowdPlan.plan(s, citizen, _at(s, citizen, 12.0), PLACES)
		assert_eq(p["activity"], CrowdPlan.Activity.WORKING)
		if p["hidden"]:
			inside += 1
			assert_eq(p["pos"], PLACES[2]["pos"], "inside the workplace itself")
		else:
			assert_lte(absf(p["pos"].x - 100.0), CrowdPlan.WORK_SPREAD_M, "within the spread of the workplace")
			spots[p["pos"]] = true
	assert_gt(inside, 400 * 0.6, "most of a village at work is indoors")
	assert_lt(inside, 400 * 0.9, "but some are outdoors")
	assert_eq(spots.size(), 400 - inside, "each of those outdoors has a spot of their own")
	assert_eq(CrowdPlan.scatter(s, 7), CrowdPlan.scatter(s, 7), "the same on every machine")
	assert_eq(CrowdPlan.plan(s, 7, _at(s, 7, 3.0), PLACES)["pos"], PLACES[CrowdPlan.plan(s, 7, _at(s, 7, 3.0), PLACES)["to"]]["pos"], "asleep: at home itself")


func test_the_evening_is_a_walk_that_spreads_the_citizens_along_the_paths_not_a_gathering() -> void:
	var s := 777
	var seen := {}
	var near_the_dispenser := 0
	for citizen in 300:
		# 19.5 is inside every citizen's leisure window, whatever their shift of up to 1.5 h.
		var p := CrowdPlan.plan(s, citizen, 19.5, PLACES)
		if p["activity"] == CrowdPlan.Activity.LEISURE:
			assert_false(p["hidden"], "strolling outdoors")
			seen[p["pos"]] = true
			if (p["pos"] as Vector3).distance_to(PLACES[3]["pos"]) < 10.0:
				near_the_dispenser += 1
	assert_gt(seen.size(), 100, "each strolls at their own point")
	assert_lt(near_the_dispenser, seen.size() * 0.4, "no pool at the one leisure place")


func test_a_citizen_never_jumps_between_a_walk_and_a_stroll() -> void:
	# Every change from one kind of movement to the next is continuous: a step of 0.01 h (0.6 s) moves under 2 m.
	var s := 91
	for citizen in 40:
		var before := CrowdPlan.plan(s, citizen, 16.0, PLACES)
		var h := 16.0
		while h < 23.0:
			h += 0.01
			var now := CrowdPlan.plan(s, citizen, h, PLACES)
			if not before["hidden"] and not now["hidden"]:
				assert_lte((now["pos"] as Vector3).distance_to(before["pos"]), 2.0, "citizen %d at hour %.2f" % [citizen, h])
			before = now


func test_a_trip_takes_as_long_as_its_length_asks() -> void:
	var near := CrowdPlan.leg_hours(0, Vector3.ZERO, 1, Vector3(20, 0, 0))
	var far := CrowdPlan.leg_hours(0, Vector3.ZERO, 1, Vector3(120, 0, 0))
	assert_gt(far, near)
	assert_almost_eq(far / near, 6.0, 0.05, "six times the way, six times the time: the same pace")
	assert_eq(CrowdPlan.leg_hours(0, Vector3.ZERO, 1, Vector3(5000, 0, 0)), CrowdPlan.MAX_WALK_S / CrowdPlan.hour_s(), "bounded")
	assert_eq(CrowdPlan.leg_hours(0, Vector3.ZERO, 1, Vector3.ZERO), CrowdPlan.MIN_WALK_S / CrowdPlan.hour_s())


const ROOMS_PLACES: Array = [
	{ "kind": "home", "pos": Vector3(1.2, 0.15, 5), "rooms": [
		{ "room": Vector3(-4.75, 0.15, 0.85), "front": Vector3(1.2, 0.15, 1.3) },
		{ "room": Vector3(-4.75, 0.15, 3.45), "front": Vector3(1.2, 0.15, 3.9) },
	] },
	{ "kind": "work", "pos": Vector3(100, 0, 0) },
]


func test_a_citizen_with_a_room_sleeps_in_it_leaves_by_its_door_and_comes_back() -> void:
	var s := 321
	var found := 0
	for citizen in 40:
		var asleep := CrowdPlan.plan(s, citizen, _at(s, citizen, 3.0), ROOMS_PLACES)
		assert_eq(asleep["activity"], CrowdPlan.Activity.SLEEPING)
		var room: Vector3 = asleep["pos"]
		assert_true(room == (ROOMS_PLACES[0]["rooms"][0]["room"] as Vector3) or room == (ROOMS_PLACES[0]["rooms"][1]["room"] as Vector3),
				"asleep in one of the building's rooms, nowhere else")
		# Just after the wake-up they are on the way out: between the room and its door.
		var shift := (CrowdPlan.unit(s, citizen, 4) * 2.0 - 1.0) * CrowdPlan.MAX_SHIFT_HOURS
		var leaving := CrowdPlan.plan(s, citizen, _at(s, citizen, CrowdPlan.WAKE_HOUR + shift + CrowdPlan.DOOR_S / CrowdPlan.hour_s() * 0.5),
				ROOMS_PLACES)
		assert_eq(leaving["activity"], CrowdPlan.Activity.COMMUTING)
		assert_gt((leaving["pos"] as Vector3).x, room.x, "out of the room, towards the door")
		# And before the night they step back in.
		var back := CrowdPlan.plan(s, citizen, _at(s, citizen, CrowdPlan.SLEEP_HOUR + shift - CrowdPlan.DOOR_S / CrowdPlan.hour_s() * 0.5),
				ROOMS_PLACES)
		assert_eq(back["activity"], CrowdPlan.Activity.COMMUTING)
		found += 1
	assert_eq(found, 40)


func test_the_rooms_of_a_building_are_the_places_a_player_would_spawn_in() -> void:
	var data := { "rows": 2, "cols": 2, "x_spacing": -6.1, "z_spacing": 2.6, "spawn_point": Vector3(-4.75, 0.15, 0.85) }
	var rooms := CrowdPlaces.rooms_of(data)
	assert_eq(rooms.size(), 4, "two rows of two, the ground floor")
	assert_eq(rooms[0]["room"], Vector3(-4.75, 0.15, 0.85), "apartment 0-0-0: the spawn point itself")
	assert_almost_eq(rooms[1]["room"], Vector3(-4.75, 0.15, 0.85 + 2.6), Vector3(0.001, 0.001, 0.001), "next column along z")
	# Row 1 is turned half round at 2 x_spacing, and its point mirrored (Horizon: x_spacing - spawn_x, z_spacing - spawn_z).
	assert_almost_eq(rooms[2]["room"], Vector3(-6.1 - -4.75 + -6.1, 0.15, 2.6 - 0.85), Vector3(0.001, 0.001, 0.001))
	assert_gt((rooms[0]["front"] as Vector3).x, 0.0, "row 0's door is at x = 0, out is +x")
	assert_lt((rooms[2]["front"] as Vector3).x, -12.2, "row 1's door is at 2 x_spacing, out is -x")
