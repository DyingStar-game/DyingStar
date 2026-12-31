extends GutTest
## Swimmer: someone in the water floats with their eyes out, swims at the speed asked, dives where they look, goes where the water goes, and
## finds their feet again; on them, a strong current carries them off.

const G := 9.8
const DT := 1.0 / 60.0
const UP := Vector3.UP


## [param seconds] in still water moving at [param water], from [param deep] m over the feet: [the depth, the velocity].
func _swim(deep: float, v: Vector3, to: Vector3, seconds: float, water := Vector3.ZERO) -> Array:
	var s := Swimmer.new()
	s.depth = deep
	s.water = water
	for i in roundi(seconds / DT):
		v = s.stroke(v, to, Swimmer.SPEED, UP, G, DT)
		s.depth -= v.y * DT
	return [s.depth, v]


func test_a_body_at_rest_floats_with_its_eyes_out() -> void:
	var end := _swim(0.9, Vector3.DOWN * 8.0, Vector3.ZERO, 30.0)
	assert_almost_eq(float(end[0]), Swimmer.FLOATS_M, 0.05, "after a fall it comes back up and stays")
	assert_lt((end[1] as Vector3).length(), 0.05)


func test_the_fall_is_caught() -> void:
	var s := Swimmer.new()
	s.depth = 0.9
	var v := Vector3.DOWN * 30.0
	var deepest := 0.0
	for i in 300:
		v = s.stroke(v, Vector3.ZERO, Swimmer.SPEED, UP, G, DT)
		assert_lt(v.length(), 30.1, "the water never throws a body")
		s.depth -= v.y * DT
		deepest = maxf(deepest, s.depth)
	assert_between(deepest, 2.5, 8.0, "a fall of thirty metres a second goes a few metres down")


func test_a_stroke_reaches_its_speed_and_no_more() -> void:
	var end := _swim(Swimmer.FLOATS_M, Vector3.ZERO, Vector3.RIGHT, 10.0)
	assert_almost_eq((end[1] as Vector3).x, Swimmer.SPEED, 0.12)


func test_the_water_carries() -> void:
	var end := _swim(Swimmer.FLOATS_M, Vector3.ZERO, Vector3.ZERO, 20.0, Vector3.RIGHT * 2.0)
	assert_almost_eq((end[1] as Vector3).x, 2.0, 0.05, "still in a current of two metres a second: carried at its speed")


func test_deep_down_one_hardly_rises() -> void:
	var end := _swim(12.0, Vector3.ZERO, Vector3.ZERO, 3.0)
	assert_between((end[1] as Vector3).y, 0.0, 0.4)
	end = _swim(12.0, Vector3.ZERO, Vector3.DOWN, 3.0)
	assert_lt((end[1] as Vector3).y, -1.0, "and goes down when asked")


func test_from_the_surface_one_goes_down_at_once() -> void:
	var end := _swim(Swimmer.FLOATS_M, Vector3.ZERO, (Vector3.RIGHT + Vector3.DOWN).normalized(), 3.0)
	assert_gt(float(end[0]), 2.6)


func test_one_dives_only_when_one_looks_well_down() -> void:
	var s := Swimmer.new()
	s.depth = Swimmer.FLOATS_M
	var ahead := Vector2(0.0, -1.0)
	assert_almost_eq(s.wish(Basis(Vector3.RIGHT, -0.2), ahead, 0.0, UP).y, 0.0, 1e-6, "a glance down: along the surface")
	assert_lt(s.wish(Basis(Vector3.RIGHT, -0.9), ahead, 0.0, UP).y, -0.7)
	assert_almost_eq(s.wish(Basis(Vector3.RIGHT, 0.6), ahead, 0.0, UP).y, 0.0, 1e-6, "looking up at the surface lifts nobody out")
	s.depth = 6.0
	assert_gt(s.wish(Basis(Vector3.RIGHT, 0.6), ahead, 0.0, UP).y, 0.5, "from below, one swims back up")
	assert_almost_eq(s.wish(Basis.IDENTITY, ahead, 1.0, UP).length(), 1.0, 1e-6, "two keys go no faster than one")


func test_when_one_swims() -> void:
	assert_false(Swimmer.in_it(false, 1.0, true), "to the waist: on foot")
	assert_true(Swimmer.in_it(false, 1.4, true))
	assert_true(Swimmer.in_it(true, 1.2, true), "no flicker between the two")
	assert_false(Swimmer.in_it(true, 1.0, true), "the ground is found again")
	assert_true(Swimmer.in_it(true, 1.0, false), "between two waves one still swims")
	assert_false(Swimmer.in_it(false, -INF, false))


func test_a_current_carries_off_who_stands_in_it() -> void:
	var s := Swimmer.new()
	assert_eq(s.wade(Vector3.RIGHT, UP, G, 75.0), Vector3.RIGHT, "dry: the walk asked for")
	s.depth = 0.3
	s.water = Vector3.RIGHT * 1.0
	assert_almost_eq(s.wade(Vector3.ZERO, UP, G, 75.0).length(), 0.0, 1e-6, "to the calves, a metre a second is held")
	assert_between(s.wade(Vector3.BACK * 2.0, UP, G, 75.0).length(), 1.4, 1.9, "and walked in, slower")
	s.depth = 1.0
	s.water = Vector3.RIGHT * 2.5
	assert_gt(s.wade(Vector3.ZERO, UP, G, 75.0).x, 0.8, "to the chest, a strong river takes one away")


## Two waves, a long one and a short one, met at [param speed] m/s: how much deeper and less deep than at rest one gets (m).
func _ride(to: Vector3) -> Vector2:
	var s := Swimmer.new()
	var v := Vector3.ZERO
	var at := Vector3(0.0, -Swimmer.FLOATS_M, 0.0)
	var worst := Vector2.ZERO
	for i in 1800:
		var wave := 0.0
		var moves := Vector3.ZERO
		for one: Vector2 in [Vector2(0.9, 32.0), Vector2(0.22, 7.0)]:
			var k := TAU / one.y
			var turn := k * at.x + sqrt(G * k) * i * DT
			wave += one.x * cos(turn)
			moves += Vector3(-cos(turn), -sin(turn), 0.0) * one.x * sqrt(G * k)
		s.gains = moves - s.water if i > 0 else Vector3.ZERO
		s.water = moves
		s.depth = wave - at.y
		if i > 300:
			worst = Vector2(maxf(worst.x, s.depth - Swimmer.FLOATS_M), minf(worst.y, s.depth - Swimmer.FLOATS_M))
		v = s.stroke(v, to, Swimmer.SPEED, UP, G, DT)
		at += v * DT
	return worst


func test_one_rides_the_waves_with_the_head_out() -> void:
	for to: Vector3 in [Vector3.ZERO, Vector3.RIGHT, Vector3.LEFT]:
		var worst := _ride(to)
		gut.p("toward %s : %.2f m deeper, %.2f m less" % [to, worst.x, worst.y])
		assert_lt(worst.x, 0.35, "a ripple over the chin, no more")
		assert_gt(worst.y, -0.35)
