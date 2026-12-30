extends GutTest
## A ship that crashes in a forest (NovaCrashForest): the way of NovaCrash, the trench of NovaCrashPlain.

const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Base := preload("res://scenes/planet/nova/nova_crash.gd")
const Forest := preload("res://scenes/planet/nova/nova_crash_forest.gd")

var _crash: Node3D


func before_each() -> void:
	_crash = Forest.new()


func after_each() -> void:
	_crash.free()


func test_it_goes_the_way_of_a_crash_in_the_jungle() -> void:
	assert_almost_eq(_crash._way_of(60.0), Base.SLIDE_M, 0.01)
	assert_almost_eq(float(_crash.stop_m), _crash._stop_m(), 0.01)
	for s: float in [-300.0, 0.0, 64.0, 200.0]:
		assert_almost_eq(_crash._way_of(_crash._time_of(s)), s, 0.01)
		assert_almost_eq(_crash._belly_at(s), Base.belly(s), 0.001)
	# The ground's shader works out when the wreck passed from these two.
	assert_almost_eq(Base.time_at(200.0) - Base.time_at(0.0),
			(_crash.slide_speed - sqrt(_crash.slide_speed ** 2 - 2.0 * _crash.brake * 200.0)) / _crash.brake, 0.01)


func test_one_trench_under_the_whole_slide() -> void:
	assert_almost_eq(_crash._dig(-10.0), 0.0, 0.001)
	assert_almost_eq(_crash._dig(Base.SLIDE_M + 40.0), 0.0, 0.001)
	for s: float in [20.0, 38.0, 150.0, 270.0]:
		assert_almost_eq(_crash._dig(s), 1.0, 0.001, "no gap at %.0f m" % s)


func test_no_fire_runs_through_a_damp_forest() -> void:
	assert_false(_crash._scar_more().has("burn"))
