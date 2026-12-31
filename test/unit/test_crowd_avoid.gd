extends GutTest

## CrowdAvoid: a citizen steps aside for a player instead of walking into them.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_avoid.gd


func test_nobody_near_nobody_moves() -> void:
	assert_eq(CrowdAvoid.offset(Vector3.ZERO, []), Vector3.ZERO)
	assert_eq(CrowdAvoid.offset(Vector3.ZERO, [Vector3(5.0, 0.0, 0.0)]), Vector3.ZERO, "out of reach")


func test_whatever_the_plan_a_citizen_ends_no_nearer_than_the_gap() -> void:
	var player := Vector3(10.0, 0.0, 10.0)
	for step in 40:
		var pos := player + Vector3(step * 0.05 - 1.0, 0.0, 0.0)  # walking right through the player along x
		var at := pos + CrowdAvoid.offset(pos, [player])
		assert_gte(at.distance_to(player), CrowdAvoid.GAP_M - 0.001, "at %s" % pos)


func test_the_step_is_continuous_from_the_edge_of_the_reach() -> void:
	var player := Vector3.ZERO
	var edge := CrowdAvoid.offset(Vector3(CrowdAvoid.REACH_M - 0.001, 0.0, 0.0), [player])
	assert_lt(edge.length(), 0.01, "no jolt where the player starts to be felt")
	var before := Vector3.ZERO
	for step in 100:
		var d := CrowdAvoid.REACH_M - step * 0.016
		var at := Vector3(d, 0.0, 0.0) + CrowdAvoid.offset(Vector3(d, 0.0, 0.0), [player])
		if step > 0:
			assert_lt(absf(at.x - before.x), 0.05, "the citizen's path is smooth")
		before = at


func test_a_player_on_another_floor_is_not_felt() -> void:
	assert_eq(CrowdAvoid.offset(Vector3.ZERO, [Vector3(0.2, 4.0, 0.0)]), Vector3.ZERO)


func test_right_on_the_player_is_the_same_step_for_everyone_and_the_step_is_bounded() -> void:
	assert_eq(CrowdAvoid.offset(Vector3.ZERO, [Vector3.ZERO]), CrowdAvoid.offset(Vector3.ZERO, [Vector3.ZERO]))
	var crowd: Array = []
	for i in 12:
		crowd.append(Vector3(0.1 * i, 0.0, 0.0))
	assert_lte(CrowdAvoid.offset(Vector3.ZERO, crowd).length(), CrowdAvoid.MAX_STEP_M + 0.0001)


func _truck(speed: float) -> Array:
	# Nose to -Z: it drives to -z.
	return CrowdAvoid.car(Transform3D.IDENTITY, AABB(Vector3(-1.1, 0.0, -2.8), Vector3(2.2, 2.2, 5.6)), Vector3(0.0, 0.0, -speed))


func test_nobody_stays_in_the_way_of_a_vehicle() -> void:
	var cars := [_truck(8.0)]
	for x in 41:
		for z in 60:
			var pos := Vector3((x - 20) * 0.2, 0.0, (z - 30) * 0.2)
			var at := pos + CrowdAvoid.cars_offset(pos, cars)
			at += CrowdAvoid.out_of_cars(at, cars)
			assert_false(absf(at.x) < 1.4 and absf(at.z) < 2.8, "%s is in it" % pos)
		if is_failing():
			return


func test_they_make_way_before_it_is_there_and_not_for_one_that_stands() -> void:
	var ahead := Vector3(0.3, 0.0, -14.0)
	assert_gt(CrowdAvoid.cars_offset(ahead, [_truck(8.0)]).x, 0.3)
	assert_eq(CrowdAvoid.cars_offset(ahead, [_truck(0.0)]), Vector3.ZERO)
	assert_eq(CrowdAvoid.cars_offset(Vector3(0.3, 0.0, 14.0), [_truck(8.0)]), Vector3.ZERO, "it has gone by")
	assert_eq(CrowdAvoid.cars_offset(ahead + Vector3.UP * 6.0, [_truck(8.0)]), Vector3.ZERO, "a bridge over the street")


func test_the_way_opens_smoothly() -> void:
	var before := 0.0
	for step in 400:
		var step_aside := CrowdAvoid.cars_offset(Vector3(0.3, 0.0, -26.0 + step * 0.05), [_truck(8.0)]).x
		if step > 0:
			assert_lt(absf(step_aside - before), 0.02)
		before = step_aside
