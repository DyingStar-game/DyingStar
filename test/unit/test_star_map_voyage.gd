extends GutTest
## SandBox's journey on the system chart (StarMapVoyage): the distance travelled, the turns, the arc.

const DAY_S := 86400.0


## SandBox's orbit, the elements of scenes/systems/tarsis/tarsis_3.tscn.
func _sandbox_orbit() -> KeplerOrbit:
	return KeplerOrbit.new(0.5335, 0.5665, deg_to_rad(1.5), deg_to_rad(110.0), deg_to_rad(45.0),
			deg_to_rad(20.0), 1.5088184e30, 0.788 * Planet.MASS_EARTH)


func test_one_turn_is_the_ellipse_perimeter() -> void:
	var orbit := _sandbox_orbit()
	var voyage := StarMapVoyage.new(orbit)
	var a: float = 0.55 * KeplerOrbit.AU_M
	var e: float = 0.033 / 1.1
	var b: float = a * sqrt(1.0 - e * e)
	# Ramanujan's approximation, exact to far better than the chords here for e = 0.03.
	var h: float = pow(a - b, 2.0) / pow(a + b, 2.0)
	var perimeter: float = PI * (a + b) * (1.0 + 3.0 * h / (10.0 + sqrt(4.0 - 3.0 * h)))
	var period: float = orbit.period_seconds()
	var travelled: float = voyage.travelled_m(StarMapVoyage.START_UNIX + period)
	assert_almost_eq(travelled / perimeter, 1.0, 1.0e-6, "one turn: %.0f km" % (travelled / 1000.0))
	assert_almost_eq(voyage.turns(StarMapVoyage.START_UNIX + period), 1.0, 1.0e-9)


func test_measured_bit_by_bit_or_at_once_is_the_same() -> void:
	var t: float = StarMapVoyage.START_UNIX + 170.0 * DAY_S
	var at_once := StarMapVoyage.new(_sandbox_orbit())
	var bit_by_bit := StarMapVoyage.new(_sandbox_orbit())
	for d: int in range(1, 170):
		bit_by_bit.travelled_m(StarMapVoyage.START_UNIX + float(d) * DAY_S + 17.0)
	assert_almost_eq(bit_by_bit.travelled_m(t), at_once.travelled_m(t), 1.0, "metres")
	# Some 514 million km by the end of November 2026, at 35 km/s on average.
	assert_almost_eq(at_once.travelled_m(t) / 1.0e9, 513.9, 1.0, "million km")


func test_nothing_before_the_start_and_the_clock_may_go_back() -> void:
	var voyage := StarMapVoyage.new(_sandbox_orbit())
	assert_eq(voyage.travelled_m(StarMapVoyage.START_UNIX - 10.0), 0.0)
	assert_eq(voyage.turns(StarMapVoyage.START_UNIX - 10.0), 0.0)
	var later: float = voyage.travelled_m(StarMapVoyage.START_UNIX + 20.0 * DAY_S)
	var earlier: float = voyage.travelled_m(StarMapVoyage.START_UNIX + 10.0 * DAY_S)
	var fresh: float = StarMapVoyage.new(_sandbox_orbit()).travelled_m(StarMapVoyage.START_UNIX + 10.0 * DAY_S)
	assert_lt(earlier, later)
	assert_almost_eq(earlier, fresh, 1.0, "back in time: measured again from the start")


func test_the_arc_runs_from_the_start_to_the_body() -> void:
	var orbit := _sandbox_orbit()
	var voyage := StarMapVoyage.new(orbit)
	var t: float = StarMapVoyage.START_UNIX + 100.0 * DAY_S
	var arc: PackedVector3Array = voyage.arc_points(t)
	assert_gt(arc.size(), 2)
	assert_almost_eq(arc[0].distance_to(voyage.start_position()), 0.0, 1.0)
	assert_almost_eq(arc[arc.size() - 1].distance_to(orbit.position_at(t)), 0.0, 1.0)
	assert_eq(voyage.arc_points(StarMapVoyage.START_UNIX).size(), 0, "nothing covered yet")
	var long: PackedVector3Array = voyage.arc_points(StarMapVoyage.START_UNIX + 5000.0 * DAY_S)
	assert_eq(long.size(), StarMapVoyage.ARC_MAX_POINTS + 1, "past a turn and a half: the last stretch only")


func test_decimals_and_plurals_follow_the_language() -> void:
	assert_eq(StarMapVoyage.decimal_text(0.994, "fr"), "0,99")
	assert_eq(StarMapVoyage.decimal_text(0.994, "en"), "0.99")
	assert_false(StarMapVoyage.turns_plural(1.5, "fr"), "1,50 tour")
	assert_true(StarMapVoyage.turns_plural(2.0, "fr_FR"), "2,00 tours")
	assert_true(StarMapVoyage.turns_plural(0.99, "en"), "0.99 orbits")
	assert_false(StarMapVoyage.turns_plural(1.0, "en"), "1.00 orbit")
