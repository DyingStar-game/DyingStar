extends GutTest
## The small lakes of tarsis_4 (LakeFile), thousands in one file: each is found from the ground it lies on, by the server and by every
## player alike, without going through all of them; its water stands in its hollow, no wall round it.

const RIVERS := "res://assets/planets/tarsis_4/rivers/tarsis_4_rivers.bin"
const LAKES := "res://assets/planets/tarsis_4/rivers/tarsis_4_lakes.bin"
const RADIUS := 5875000.0
const HEAD := 12
const RECORD := 29

var _net: RefCounted = null
var _alone: RefCounted = null
var _bytes := PackedByteArray()


func before_all() -> void:
	_bytes = FileAccess.get_file_as_bytes(LAKES)
	var script := NativeScript.load_usable("res://scenes/planet/native/RiverNetNative.cs", ["Load", "LoadLakes", "MarshCount", "Ground", "At"])
	assert_not_null(script, "the C# assembly has RiverNetNative")
	if script == null:
		return
	_net = script.new()
	assert_true(_net.Load(RIVERS) and _net.LoadLakes(LAKES), "the files open")
	_alone = script.new()
	_alone.Load(RIVERS)


func _middle(i: int) -> Vector3:
	var at := HEAD + i * RECORD
	return Vector3(_bytes.decode_float(at), _bytes.decode_float(at + 4), _bytes.decode_float(at + 8)).normalized()


func _level(i: int) -> float:
	return _bytes.decode_float(HEAD + i * RECORD + 12)


func test_every_lake_is_found_from_where_it_lies() -> void:
	var count: int = _bytes.decode_s32(8)
	assert_gt(count, 1000)
	assert_eq(_net.MarshCount(), count)
	var wet := 0
	var asked := 0
	for i in range(0, count, maxi(count / 400, 1)):
		var at: PackedFloat64Array = _net.At(_middle(i))
		asked += 1
		assert_eq(at.size(), 9, "lake %d is there" % i)
		assert_almost_eq(at[2], _level(i), 0.001, "lake %d, its own level" % i)
		wet += int(at[0] < 0.0)
	assert_gt(wet, asked * 0.8, "the middle of nearly all of them is in the water")


func test_the_lakes_leave_the_rest_of_the_body_alone() -> void:
	var count: int = _bytes.decode_s32(8)
	var step := maxi(count / 200, 1)
	for i in range(0, count, step):
		var d := _middle(i)
		var east := Vector3.UP.cross(d).normalized()
		var off := (d + east * (900.0 / RADIUS)).normalized()
		assert_eq(_net.Ground(off, 1000.0, 0.0), _alone.Ground(off, 1000.0, 0.0), "900 m from lake %d" % i)
		assert_eq(_net.Ground(d, 1000.0, 100.0), _alone.Ground(d, 1000.0, 100.0), "a coarse grid shows none")


func test_the_same_lakes_are_near_whoever_asks() -> void:
	var count: int = _bytes.decode_s32(8)
	for i in range(0, count, maxi(count / 40, 1)):
		var d := _middle(i)
		var near: Array = _net.Near(d, 22000.0, 0.0)
		var ids: PackedInt32Array = near[0]
		var seen := {}
		for id in ids:
			assert_false(seen.has(id), "told once")
			seen[id] = true
		assert_true(seen.has((1 << 29) + i), "lake %d is near itself" % i)
		# From a few kilometres off, across the cubes the lakes are told by.
		for way: Vector3 in [Vector3.UP.cross(d).normalized(), d.cross(Vector3.UP.cross(d)).normalized()]:
			for m: float in [-9000.0, -2500.0, 2500.0, 9000.0]:
				var from := (d + way * (m / RADIUS)).normalized()
				assert_true((_net.Near(from, absf(m) + 50.0, 0.0)[0] as PackedInt32Array).has((1 << 29) + i), "lake %d from %.0f m" % [i, m])


func test_a_file_cut_short_is_no_lake() -> void:
	var f := FileAccess.open("user://test_lakes_short.bin", FileAccess.WRITE)
	f.store_buffer(_bytes.slice(0, HEAD + RECORD * 3 - 5))
	f.close()
	var script := NativeScript.load_usable("res://scenes/planet/native/RiverNetNative.cs", ["Load", "LoadLakes"])
	var net: RefCounted = script.new()
	net.Load(RIVERS)
	assert_false(net.LoadLakes("user://test_lakes_short.bin"))
	assert_engine_error("cut short")
	assert_eq(net.MarshCount(), 0)
	DirAccess.remove_absolute("user://test_lakes_short.bin")
