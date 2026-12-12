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
		assert_eq(CrowdPlan.plan(s, citizen, 3.0, PLACES)["activity"], CrowdPlan.Activity.SLEEPING)
		assert_eq(CrowdPlan.plan(s, citizen, 13.0, PLACES)["activity"], CrowdPlan.Activity.WORKING)


func test_the_walk_stays_between_its_two_places() -> void:
	var s := 77
	for citizen in 30:
		for step in 48:
			var p := CrowdPlan.plan(s, citizen, step * 0.5, PLACES)
			assert_true(p["pos"].x >= -0.001 and p["pos"].x <= 100.001, "x within the places")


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
	assert_eq(CrowdPlan.plan(1, 1, 12.0, only_home)["pos"], Vector3(4, 0, 4))
