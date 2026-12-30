extends GutTest
## The lakes (MarshCore, a marsh with a depth): the ground dug under them is the same whoever asks, their shores can be walked,
## the land round them is left as it was, and what grows on a marsh's shores does not come there.

const FILE := "res://assets/planets/tarsis_4/rivers/tarsis_4_rivers.bin"
const LAKES := "user://test_lakes.json"
const RADIUS := 5875000.0
const LEVEL := 100.0
const DEEP := 4.0
## Far from any river (lon, lat).
const PLACE := Vector2(37.925, -42.125)

var _net: RefCounted = null
var _dir := Vector3.ZERO
var _east := Vector3.ZERO
var _north := Vector3.ZERO


func before_all() -> void:
	_dir = HEALPix.lonlat2vec(PLACE.x, PLACE.y)
	_north = (Vector3.UP - _dir * _dir.y).normalized()
	_east = _north.cross(_dir).normalized()
	var f := FileAccess.open(LAKES, FileAccess.WRITE)
	f.store_string(JSON.stringify([{"name": "essai", "dir": [_dir.x, _dir.y, _dir.z], "water": 140.0, "level": LEVEL, "rock": 0.0, "seed": 9,
			"stream": [[-60.0, -10.0, 30.0], [10.0, 0.0, 50.0], [60.0, 20.0, 25.0]], "lake": DEEP}], "", true, true))
	f.close()
	var script := NativeScript.load_usable("res://scenes/planet/native/RiverNetNative.cs", ["Load", "LoadMarshes", "Ground", "At", "Bank"])
	assert_not_null(script, "the C# assembly has RiverNetNative")
	if script != null:
		_net = script.new()
		assert_true(_net.Load(FILE) and _net.LoadMarshes(LAKES), "the files open")


func after_all() -> void:
	DirAccess.remove_absolute(LAKES)


func _at(u: float, v: float) -> Vector3:
	return (_dir * RADIUS + _east * u + _north * v).normalized()


## The land before the lake: a gentle slope.
func _land(u: float) -> float:
	return LEVEL + 1.0 + 0.01 * u


func test_the_water_stands_over_a_bed_as_deep_as_asked() -> void:
	var at: PackedFloat64Array = _net.At(_at(0.0, 0.0))
	assert_lt(at[0], -20.0, "its middle is in the water")
	assert_almost_eq(at[2], LEVEL, 0.001)
	assert_lt(at[4], -1.5, "told apart from a marsh by its slope")
	var bed: float = _net.Ground(_at(0.0, 0.0), _land(0.0), 0.0)
	assert_almost_eq(bed, LEVEL - DEEP, DEEP * 0.25)
	assert_almost_eq(at[3], LEVEL - bed, 0.01, "the depth told is the bed's")


func test_the_shore_has_no_step_and_the_land_is_left_alone() -> void:
	for a in 24:
		var way := Vector2.from_angle(TAU * a / 24.0)
		var last := INF
		for k in 520:
			var at := way * (0.5 * k)
			var h: float = _net.Ground(_at(at.x, at.y), _land(at.x), 0.0)
			if last < INF:
				assert_lt(absf(h - last), 0.45, "no step at %s" % at)
			last = h
		var off := way * 260.0
		assert_eq(_net.Ground(_at(off.x, off.y), _land(off.x), 0.0), _land(off.x), "nothing moved out there")


func test_only_a_lakes_own_plants_come_to_its_shores() -> void:
	var found := 0
	for k in 400:
		var d := _at(0.5 * k, 0.0)
		var bank: Vector2 = _net.Bank(d)
		if absf(bank.x) < 3.0:
			found += 1
			assert_eq(bank.y, 3.0, "NovaSchema bank_coarse: 3, the lakes")
			assert_true(_net.Shores(d, 10.0), "its ground is drawn finer there")
			assert_false(_net.Channels(d, 10.0), "as a river's bank, not as a marsh's channels")
	assert_gt(found, 4)
	assert_false(_net.Shores(_at(0.0, 0.0), 10.0), "not in the middle of the water")
