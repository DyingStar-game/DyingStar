extends GutTest
## A ship that crashes in the open (NovaCrashPlain): its way, its trench, and the grass fire it starts.

const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Plain := preload("res://scenes/planet/nova/nova_crash_plain.gd")
const RADIUS := 6000000.0

var _crash: Node3D


func before_each() -> void:
	Scars.clear()
	_crash = Plain.new()


func after_each() -> void:
	_crash.free()
	Scars.clear()


func test_the_wreck_goes_ahead_and_stops() -> void:
	var last: float = _crash._way_of(0.0)
	for i in range(1, 400):
		var s: float = _crash._way_of(i * 0.05)
		assert_between(s - last, 0.0, 8.0, "no jump at %.2f s" % (i * 0.05))
		last = s
	assert_almost_eq(last, Plain.STOP_M, 0.01)
	for s: float in [-300.0, 0.0, 20.0, 37.0, 120.0, 205.0, 300.0, 440.0]:
		assert_almost_eq(_crash._way_of(_crash._time_of(s)), s, 0.01)


func test_it_leaps_between_its_two_furrows() -> void:
	var middle := (Plain.TOUCH_M + Plain.AGAIN_M) * 0.5
	assert_gt(_crash._belly_at(middle), 2.0)
	assert_almost_eq(Plain.dig(middle), 0.0, 0.001)
	for s: float in [15.0, Plain.AGAIN_M + 50.0]:
		assert_almost_eq(_crash._belly_at(s), 0.0, 0.001)
		assert_gt(Plain.dig(s), 0.6)
		assert_lt(Plain.cut(0.0, s, Plain.dig(s)), -0.8, "a real trench")
		var bank := 0.0
		for i in 40:
			bank += Plain.cut(4.0 + i * 0.15, s, Plain.dig(s)) / 40.0 if Plain.cut(4.0 + i * 0.15, s, Plain.dig(s)) > 0.0 else 0.0
		assert_gt(bank, 0.05, "and a bank beside it")


func test_the_fire_runs_with_the_wind() -> void:
	var burn := 95.0 + 0.25  # the wind blows to the right
	var reached := func(x: float) -> int:
		var n := 0
		for i in 60:
			n += int(Plain.fire_age(Vector2(x, 300.0 + i * 3.0), Vector2(x, 0.0), 60.0, burn) >= 0.0)
		return n
	assert_gt(reached.call(45.0), 45, "down the wind")
	assert_eq(reached.call(-45.0), 0, "against it")
	assert_eq(reached.call(200.0), 0, "it dies out")
	assert_lt(Plain.fire_age(Vector2(20.0, 300.0), Vector2(20.0, 0.0), 0.5, burn), 0.0, "not there yet")


func test_the_fire_travels_with_the_scar() -> void:
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	for i in 5:
		points.append(Vector3(i * 20.0, RADIUS, 0.0).normalized() * RADIUS)
		belly.append(0.0)
		at.append(i * 0.2)
	Scars.add({"body": "test", "points": points, "belly": belly, "at": at, "burn": 95.25, "burn_from": 40.0})
	Scars.add(Scars.from_data(JSON.parse_string(JSON.stringify(Scars.to_data(Scars.near("test", points[0], 100.0)[0])))))
	for scar in Scars.near("test", points[0], 100.0):
		var one: Array[Dictionary] = [scar]
		var segs := Scars.segments(one, points[0])
		assert_eq(segs[19], 0.0, "no fire where it only touched")
		assert_almost_eq(segs[3 * 20 + 19], 95.25, 0.001)
