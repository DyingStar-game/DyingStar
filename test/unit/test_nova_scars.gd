extends GutTest
## A crash's scar (NovaScars): which trunks it fells, that it travels in little, and that it comes back the same.

const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Crash := preload("res://scenes/planet/nova/nova_crash.gd")
const RADIUS := 6000000.0


func before_each() -> void:
	Scars.clear()


func after_each() -> void:
	Scars.clear()


## A straight way 300 m long over flat ground, the belly on the ground from its middle on.
func test_a_straight_way_keeps_its_ends_and_its_bends() -> void:
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	for i in 21:  # straight, then off to one side from the eleventh on
		points.append(Vector3(maxi(i - 10, 0) * 3.0, 1000.0, i * -8.0))
		belly.append(4.0)
		at.append(i * 0.1)
	var scar := Scars.measured({"half_m": 4.0, "points": points, "belly": belly, "at": at})
	var light := Scars.thinned(scar)
	assert_eq(light.points, PackedVector3Array([points[0], points[10], points[20]]))
	assert_eq(light.at, PackedFloat32Array([at[0], at[10], at[20]]))
	assert_almost_eq(float(light.along[-1]), float(scar.along[-1]), 0.01)
	belly[15] = 1.0  # it dips there
	scar.belly = belly
	assert_true((Scars.thinned(scar).points as PackedVector3Array).has(points[15]))


func _add(keep_s := 0.0) -> Dictionary:
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	for i in 21:
		points.append(_at(i * 15.0, 0.0))
		belly.append(maxf(150.0 - i * 15.0, 0.0) * 0.2)
		at.append(i * 0.15)
	Scars.add({"body": "test", "half_m": 10.0, "keep_s": keep_s, "points": points, "belly": belly, "at": at})
	return Scars.near("test", _at(0.0, 0.0), 1000.0)[0]


func _at(along: float, side: float) -> Vector3:
	return Vector3(along, RADIUS, side).normalized() * RADIUS


func test_only_the_trunks_on_its_way_fall() -> void:
	var scars: Array[Dictionary] = [_add()]
	assert_true(Scars.felled(scars, _at(220.0, 0.0)), "under the wreck")
	assert_true(Scars.felled(scars, _at(220.0, 6.0)), "beside its middle")
	assert_false(Scars.felled(scars, _at(220.0, 14.0)), "past its edge")
	assert_false(Scars.felled(scars, _at(20.0, 0.0)), "the wreck was high over it")
	assert_false(Scars.felled(scars, _at(400.0, 0.0)), "beyond where it stopped")


func test_a_scar_can_grow_again() -> void:
	var scars: Array[Dictionary] = [_add(30.0)]
	assert_true(Scars.felled(scars, _at(220.0, 0.0)))
	Scars.clock += 60.0
	assert_false(Scars.felled(scars, _at(220.0, 0.0)))
	Scars.clock -= 60.0


func test_it_travels_in_little_and_comes_back_the_same() -> void:
	var scar := _add()
	var text := JSON.stringify(Scars.to_data(scar))
	assert_lt(text.length(), 1500, "a crash is about a kilobyte")
	Scars.clear()
	Scars.add(Scars.from_data(JSON.parse_string(text)))
	var back: Dictionary = Scars.near("test", _at(0.0, 0.0), 1000.0)[0]
	var differ := 0
	for i in 60:
		for j in 30:
			var foot := _at(i * 6.0, j - 15.0)
			var one: Array[Dictionary] = [scar]
			var two: Array[Dictionary] = [back]
			differ += int(Scars.felled(one, foot) != Scars.felled(two, foot))
	assert_lt(differ, 4, "the same trunks fall (a centimetre can tip one on the very edge)")


func test_segments_are_told_from_the_anchor() -> void:
	var scars: Array[Dictionary] = [_add()]
	var segs := Scars.segments(scars, _at(0.0, 0.0))
	assert_eq(segs.size(), 20 * 20)
	assert_almost_eq(segs[4], 15.0, 0.1)
	assert_almost_eq(segs[11], 10.0, 0.01)


func test_the_wreck_goes_ahead_and_stops() -> void:
	var last := -INF
	for i in 200:
		var s: float = Crash.way_at(i * 0.05)
		assert_true(s >= last)
		last = s
	assert_almost_eq(last, Crash.SLIDE_M, 0.01)
	for s: float in [-300.0, -20.0, 0.0, 100.0, 240.0]:
		assert_almost_eq(Crash.way_at(Crash.time_at(s)), s, 0.01)
