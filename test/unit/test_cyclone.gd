extends GutTest
## Cyclone: the great storm of a planet with water. One at most, the same for the server and every player; none of its wind in its
## eye, the strongest in the wall round it; and the trees it throws down follow from the wind they have had.

const Cyclone := preload("res://scenes/planet/weather/cyclone.gd")
const RADIUS := 5875000.0
const FIRST := 1470  # the stretch of time the ways are looked at from
const STRETCHES := 24
const LOOKS := 48  # at the rain under a called storm, seven hours apart

var _weather: WaterWeather = null


func before_each() -> void:
	_weather = _fresh()


func _fresh() -> WaterWeather:
	return (load("res://scenes/planet/climates/tarsis_4_weather.tres") as WaterWeather).duplicate()


## A place [param km] east of the eye of [param storm].
func _beside(storm: Cyclone.Storm, km: float) -> Vector3:
	var east := Vector3(storm.eye.z, 0.0, -storm.eye.x).normalized()
	return (storm.eye + east * tan(km * 1000.0 / RADIUS)).normalized()


func _full_grown() -> Cyclone.Storm:
	return Cyclone.state(Cyclone.called(0.0, 70.0, -12.0), 1000.0, RADIUS)


func test_everyone_finds_the_same_storm() -> void:
	var other := _fresh()
	var seen := 0
	for k in 60:
		var t := (FIRST + k * 0.11) * Cyclone.EVERY_S
		var a: Cyclone.Storm = _weather.rule(null, t, 30.0, []).storm
		var b: Cyclone.Storm = other.rule(null, t, 30.0, []).storm
		assert_eq(a == null, b == null)
		if a != null:
			seen += 1
			assert_eq([a.eye, a.strength, a.spin, a.phase], [b.eye, b.strength, b.spin, b.phase])
	assert_between(seen, 10, 45, "there is one some of the time, never always")


func test_they_are_born_at_sea_and_live_a_few_days() -> void:
	var ashore := 0
	for k in STRETCHES:
		var way := _weather.cyclone_way(null, (FIRST + k + 0.5) * Cyclone.EVERY_S)
		assert_false(way.is_empty(), "a storm in each stretch")
		var eyes: PackedVector3Array = way.eyes
		var at := HEALPix.vec2lonlat(eyes[0])
		assert_lt(_weather.climate_at(at.x, at.y, 6.6).z, 0.5, "born over the sea")
		assert_between(absf(at.y), 8.0, 18.0)
		assert_gte(float(way.born), (FIRST + k) * Cyclone.EVERY_S)
		assert_lte(float(way.born) + Cyclone.LIVES_S, (FIRST + k + 1) * Cyclone.EVERY_S + 1.0, "gone before the next one")
		assert_true(Cyclone.state(way, float(way.born) - 1.0, RADIUS) == null)
		assert_true(Cyclone.state(way, float(way.born) + Cyclone.LIVES_S + 1.0, RADIUS) == null)
		var most := 0.0
		for s: float in way.strengths:
			most = maxf(most, s)
		assert_between(most, 0.6, 1.0)
		ashore += int(way.lands)
	gut.p("%d of %d come ashore at their strongest" % [ashore, STRETCHES])
	assert_gt(ashore, 0)


func test_its_eye_is_calm_and_its_wall_blows_hardest() -> void:
	var storm := _full_grown()
	assert_lt(Cyclone.wind(storm, _beside(storm, 5.0), RADIUS).length(), 1.0, "the eye")
	assert_almost_eq(Cyclone.wind(storm, _beside(storm, Cyclone.WALL_KM), RADIUS).length(), Cyclone.PEAK_M_S, 0.5, "the wall")
	var before := INF
	for km: float in [60.0, 120.0, 250.0, 500.0, 850.0]:
		var hard := Cyclone.wind(storm, _beside(storm, km), RADIUS).length()
		assert_lt(hard, before)
		before = hard
	assert_eq(Cyclone.wind(storm, _beside(storm, 1200.0), RADIUS), Vector3.ZERO)
	var d := _beside(storm, 100.0)
	assert_almost_eq(Cyclone.wind(storm, d, RADIUS).normalized().dot(d), 0.0, 0.001, "along the ground")
	assert_lt(Cyclone.wind(storm, d, RADIUS).dot(d - storm.eye), 0.0, "in towards it")


func test_it_pours_under_the_wall_and_the_eye_is_clear() -> void:
	_weather.call_weather(&"eye", 71.33, -5.12)
	assert_eq(_weather.called(), &"eye")
	var rain := 0.0
	var wet := 0
	for k in LOOKS:  # the showers come and go, half a day can be dry: two weeks of them, always the same ones
		var r := _weather.rule(null, FIRST * Cyclone.EVERY_S + k * 25200.0, 30.0, [])
		assert_true(r.storm != null)
		var over_eye := _weather.rule_at(r.storm.eye, r)
		assert_lt(over_eye.x, 0.05)
		assert_eq(over_eye.z, 0.0)
		for turn in 8:
			var d := _beside(r.storm, Cyclone.EYE_KM + 16.0).rotated(r.storm.eye, turn * TAU / 8.0)
			var w := _weather.rule_at(d, r)
			assert_gt(w.x, 0.95, "closed")
			wet += int(w.z > 5.0)
			rain += w.z / (LOOKS * 8.0)
	gut.p("%.1f mm an hour under the wall, over 5 on %d of %d" % [rain, wet, LOOKS * 8])
	assert_gt(rain, 12.0, "mm an hour all round")
	assert_gt(wet, LOOKS * 6, "it pours over most of it")
	_weather.call_weather(&"", 0.0, 0.0)
	assert_eq(_weather.called(), &"")


func test_the_air_there_says_so() -> void:
	_weather.call_weather(&"cyclone", 71.33, -5.12)
	var r := _weather.rule(null, ClimateWeather.now() + 600.0, 30.0, [])
	var at := HEALPix.vec2lonlat(_beside(r.storm, Cyclone.WALL_KM))
	var calm := {"wind_east_m_s": 6.0, "wind_north_m_s": 0.0, "pressure_pa": 1.0e5, "pressure_anomaly_pa": 0.0}
	var out := calm.duplicate()
	_weather._with_cyclone(out, at.x, at.y, r.storm)
	assert_gt(float(out.wind_speed_m_s), 55.0)
	assert_gt(float(out.wind_most_m_s), float(out.wind_speed_m_s), "over the everyday ceiling")
	assert_almost_eq(float(out.cyclone_km), Cyclone.WALL_KM, 0.5)
	assert_almost_eq(float(out.cyclone_to_deg), 270.0, 5.0, "it lies to the west")
	assert_lt(float(out.pressure_pa), 9.7e4)
	out = calm.duplicate()
	at = HEALPix.vec2lonlat(r.storm.eye)
	_weather._with_cyclone(out, at.x, at.y, r.storm)
	assert_lt(float(out.wind_speed_m_s), 1.0, "the eye holds the everyday wind back too")


## The server lays its trunks on workers, which cannot read the shared clock: they are told the time, and find what the main thread does.
func test_a_worker_finds_the_same_trial() -> void:
	_weather.call_weather(&"cyclone", 71.33, -5.12)
	var t := ClimateWeather.now() + 600.0
	var here := HEALPix.lonlat2vec(71.33, -5.12)
	var there := [{}]
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(func() -> void: there[0] = _weather.trial_at(null, here, t)))
	assert_gt(float((there[0] as Dictionary).get("top", 0.0)), 40.0)
	assert_eq(there[0], _weather.trial_at(null, here, t))


## The strongest wind a place has had, against the wind itself looked at every few minutes.
func test_the_strongest_wind_so_far() -> void:
	var way := _weather.cyclone_way(null, (FIRST + 0.5) * Cyclone.EVERY_S)
	var eyes: PackedVector3Array = way.eyes
	for place: float in [0.0, 40.0, 150.0, 400.0]:
		var storm := Cyclone.Storm.new()
		storm.eye = eyes[36]
		var d := _beside(storm, place)
		var most := 0.0
		var kept := 0.0
		var worst := 0.0
		for i in 1440:
			var t := float(way.born) + i * Cyclone.LIVES_S / 1440.0
			var now := Cyclone.state(way, t, RADIUS)
			if now != null:
				most = maxf(most, Cyclone.PEAK_M_S * now.strength * Cyclone.blows(now.eye.distance_to(d) * RADIUS * 0.001))
			if i % 40 == 0:
				var got := Cyclone.strongest(way, d, t, RADIUS)
				worst = maxf(worst, absf(got.x - most))
				assert_gte(got.x, kept - 0.001, "it never goes down")
				kept = got.x
		assert_lt(worst, 1.5, "%d km from its way (%.1f m/s)" % [int(place), most])


func test_the_trial_tells_how_it_changes() -> void:
	var way := Cyclone.called(1000.0, 70.0, -12.0)
	var d := _beside(_full_grown(), 80.0)
	assert_eq(Cyclone.trial(way, _beside(_full_grown(), 1500.0), 2000.0, RADIUS), {}, "too far")
	var rising := Cyclone.trial(way, d, 1030.0, RADIUS)
	assert_gt(float(rising.rate), 0.5)
	assert_eq(float(rising.ago), 0.0)
	assert_almost_eq(Cyclone.trial(way, d, 1040.0, RADIUS).top - rising.top, float(rising.rate) * 10.0, 0.1)
	var after := Cyclone.trial(way, d, 1100.0, RADIUS)
	assert_almost_eq(float(after.rate), float(rising.rate), 0.01, "how fast it rose, not how fast it rises")
	assert_almost_eq(float(after.ago), 40.0, 0.1)
	var east := Vector3(d.z, 0.0, -d.x).normalized()
	var beyond := Cyclone.trial(way, (d + east * (500.0 / RADIUS)).normalized(), 1100.0, RADIUS)
	assert_almost_eq(float(beyond.top), float(after.top) + (after.slope as Vector3).dot(east) * 500.0, 0.05)
	var falls := Cyclone.falls(way, d, RADIUS)
	assert_almost_eq((falls.last as Vector3).dot(d), 0.0, 0.01, "along the ground")
	assert_almost_eq(float(falls.most), float(after.top), 0.1)


## The forest is told of the wind twice a second and works out the frames between: no tree on its way down may leap, nor stand up again.
func test_the_trees_come_down_evenly() -> void:
	var way := Cyclone.called(1000.0, 70.0, -12.0)
	var d := _beside(_full_grown(), 80.0)
	var east := Vector3(d.z, 0.0, -d.x).normalized()
	var most: float = Cyclone.falls(way, d, RADIUS).most
	for hold: float in [27.5, 35.0, 42.0, most - 0.6, most - 0.05, most + 0.2]:
		var asked := {}
		var asked_t := 0.0
		var was := -1.0
		var worst := 0.0
		for i in 80 * 60:
			var t := 1000.0 + i / 60.0
			var off := east * (3.0 * i / 60.0)  # one walks meanwhile
			if t - asked_t > 0.5:
				asked = Cyclone.trial(way, (d + off / RADIUS).normalized(), t, RADIUS)
				asked_t = t
				asked["at"] = off
			if asked.has("top"):
				var told := Cyclone.tried(asked, t - asked_t, off - asked.at, most)
				var over := told.x - (asked.slope as Vector3).dot(off) - hold
				var age := told.y + over / float(asked.rate) if over > 0.0 else 0.0
				if was > 0.0:
					worst = maxf(worst, absf(age - was - 1.0 / 60.0))
				was = age
		assert_lt(worst, 0.004, "the tree that stands up to %.1f m/s" % hold)
		assert_eq(was > 0.0, hold < most)


## The number of a tree, bit for bit what foliage_cull.glsl makes of the same axes (worked out apart, in numpy's float32 and uint32).
func test_every_tree_stands_up_to_a_wind_of_its_own() -> void:
	for one: Array in [[0.731, -0.219, 0.0], [1.0, 1.0, 0.0], [-0.55, 0.834, 0.0]]:
		var axes := Basis(Vector3(one[0], 0, 0), Vector3.UP, Vector3(0, 0, one[1]))
		assert_almost_eq(Cyclone.hold(axes), _by_hand(one[0], one[1]), 1e-4)
	var weak := 0
	var least := INF
	var most := 0.0
	for i in 2000:
		var hold := Cyclone.hold(Basis(Vector3.UP, i * 0.0131).scaled(Vector3.ONE * (0.8 + 0.4 * fmod(i * 0.377, 1.0))))
		least = minf(least, hold)
		most = maxf(most, hold)
		weak += int(hold < Cyclone.PEAK_M_S)
	assert_gte(least, Cyclone.HOLD_LEAST)
	assert_lte(most, Cyclone.HOLD_LEAST + Cyclone.HOLD_MORE)
	assert_between(weak / 2000.0, 0.55, 0.75, "the wall takes two thirds of the forest, not all of it")


func _by_hand(xx: float, zz: float) -> float:
	var f := PackedFloat32Array([xx])
	var g := PackedFloat32Array([zz])
	f[0] = f[0] + 8.0
	g[0] = g[0] + 8.0
	var a := int(f[0] * 4096.0)
	var b := (int(g[0] * 4096.0) * 8192) % 4294967296
	var x := ((a ^ b ^ 0x51ED270B) * 747796405 + 2891336453) % 4294967296
	if x < 0:
		x += 4294967296
	x = ((x >> ((x >> 28) + 4)) ^ x) * 277803737
	x &= 0xFFFFFFFF
	return 27.0 + 56.0 * float((x >> 22) ^ x) / 4294967295.0
