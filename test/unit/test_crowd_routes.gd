extends GutTest

## CrowdRoutes: the crowd walks along the streets of its village, the same on every machine.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_routes.gd

## An L: east along z = 0 to x = 100, then south (z up to 100).
func _l_roads() -> Array:
	return [{ "points": PackedVector2Array([Vector2(0, 0), Vector2(50, 0), Vector2(100, 0)]) },
			{ "points": PackedVector2Array([Vector2(100, 0), Vector2(100, 50), Vector2(100, 100)]) }]


const A := Vector3(2, 0, 3)
const B := Vector3(97, 0, 100)


func test_the_walk_follows_the_streets_not_the_straight_line() -> void:
	var r := CrowdRoutes.from_roads(_l_roads())
	assert_true(r.has_roads())
	var mid := r.point_at(0, A, 1, B, 0.5)
	# The straight line's middle is (49.5, 0, 51.5), nowhere near a street: the walk's is on the L.
	assert_lt(minf(absf(mid.z), absf(mid.x - 100.0)), 4.0, "on the street")
	var start := r.point_at(0, A, 1, B, 0.0)
	var end := r.point_at(0, A, 1, B, 1.0)
	assert_eq(start, A)
	assert_eq(end, B)


func test_a_route_is_longer_than_the_straight_line_and_always_the_same() -> void:
	var r := CrowdRoutes.from_roads(_l_roads())
	var route := r.route(0, A, 1, B)
	var cum: PackedFloat64Array = route["cum"]
	assert_gt(cum[cum.size() - 1], A.distance_to(B))
	var again := CrowdRoutes.from_roads(_l_roads()).route(0, A, 1, B)
	assert_eq(route["points"], again["points"], "two machines, the same route")


func test_a_branch_ending_on_a_road_joins_it() -> void:
	# A road coming from the north ends 0.3 m from the first one's line: it must be a way from one to the other.
	var roads: Array = [{ "points": PackedVector2Array([Vector2(0, 0), Vector2(100, 0)]) },
			{ "points": PackedVector2Array([Vector2(50, -60), Vector2(50, -0.3)]) }]
	var r := CrowdRoutes.from_roads(roads)
	var route := r.route(0, Vector3(50, 0, -58), 1, Vector3(95, 0, 2))
	var cum: PackedFloat64Array = route["cum"]
	assert_lt(cum[cum.size() - 1], 130.0, "down the branch, then along the road: about 60 + 45")


func test_streets_that_do_not_meet_leave_the_straight_line() -> void:
	var roads: Array = [{ "points": PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]) },
			{ "points": PackedVector2Array([Vector2(90, 90), Vector2(100, 90)]) }]
	var r := CrowdRoutes.from_roads(roads)
	var mid := r.point_at(0, Vector3(1, 0, 1), 1, Vector3(99, 0, 91), 0.5)
	assert_almost_eq(mid, Vector3(1, 0, 1).lerp(Vector3(99, 0, 91), 0.5), Vector3(0.01, 0.01, 0.01))


func test_no_road_no_streets_and_the_plan_is_what_it_was() -> void:
	var none := CrowdRoutes.from_roads([])
	assert_false(none.has_roads())
	var places: Array = [{ "kind": "home", "pos": Vector3(0, 0, 0) }, { "kind": "work", "pos": Vector3(100, 0, 0) }]
	assert_eq(CrowdPlan.plan(5, 2, 12.0, places, none), CrowdPlan.plan(5, 2, 12.0, places))


func test_citizens_in_the_plan_walk_on_the_street_and_stand_on_it() -> void:
	var r := CrowdRoutes.from_roads(_l_roads())
	var places: Array = [{ "kind": "home", "pos": A }, { "kind": "work", "pos": B }, { "kind": "leisure", "pos": A }]
	var seed := 4242
	var walkers := 0
	for citizen in 100:
		var p := CrowdPlan.plan(seed, citizen, 7.6, places, r)
		if p["activity"] == CrowdPlan.Activity.COMMUTING:
			walkers += 1
			var d := minf(absf(p["pos"].z), absf(p["pos"].x - 100.0))
			assert_lt(d, CrowdPlan.WORK_SPREAD_M * 1.5 + 8.0, "a commuter is by the street (or in the last stretch to the door)")
	assert_gt(walkers, 0, "at that hour some are on their way")
	for citizen in 50:
		var w := CrowdPlan.plan(seed, citizen, 0.0 if CrowdPlan.works_at_night(seed, citizen) else 12.0, places, r)
		assert_eq(w["activity"], CrowdPlan.Activity.WORKING)
		if w["hidden"]:
			assert_eq(w["pos"], B, "inside the building")
		else:
			assert_lt(w["pos"].distance_to(r.anchor_of(1, B)), CrowdPlan.WORK_SPREAD_M * 1.5, "outdoors, on the street in front of it")
