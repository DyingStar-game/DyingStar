extends GutTest
## What a body throws up of the water (BodySplash, WaterSplashes): nothing at rest or on dry ground, more the faster and the wider.

const BENCH_SEA_M := 1000000.0
const SIZE := Vector3(1.0, 1.0, 1.0)

var _frame: Node3D


func before_each() -> void:
	_frame = Node3D.new()
	add_child_autofree(_frame)
	_frame.position = Vector3(0.0, -BENCH_SEA_M, 0.0)
	_frame.set_meta(&"sea_m", BENCH_SEA_M)
	PlanetWater.bench = PlanetWater.new(_frame, null)
	var camera := Camera3D.new()
	add_child_autofree(camera)
	camera.current = true


func after_each() -> void:
	PlanetWater.bench = null


func test_faster_and_wider_throws_more() -> void:
	assert_eq(BodySplash.rate(BodySplash.SLOWEST * 0.5, SIZE), 0.0, "drifting along")
	assert_gt(BodySplash.rate(4.0, SIZE), BodySplash.rate(2.0, SIZE))
	assert_gt(BodySplash.rate(4.0, SIZE * 2.0), BodySplash.rate(4.0, SIZE))
	assert_lte(BodySplash.rate(500.0, SIZE * 20.0), BodySplash.MOST_A_SECOND)


## Whether a fall from [param high] to [param low] in a tenth of a second throws drops.
func _falls(high: float, low: float) -> bool:
	var body := Node3D.new()
	add_child_autofree(body)
	var splash := BodySplash.new()
	var threw := false
	for i in 7:
		body.position = Vector3(0.0, lerpf(high, low, i / 6.0), -5.0)
		var before := splash._owed
		splash.update(body, 1.0 / 60.0, SIZE * 0.3, 0.5)
		threw = threw or splash._owed != before
	return threw


func test_a_fall_into_the_water_splashes_and_one_over_it_does_not() -> void:
	assert_true(_falls(1.0, -0.2), "through the surface")
	assert_false(_falls(4.0, 3.0), "over it")
	assert_false(_falls(-3.0, -4.0), "all under it")
