extends GutTest
## WaterWeather and StormFlashes: the weather of a planet with water is a rule, the same for everyone at the same instant; it rains
## where its climate says, and the lightning everyone sees is the same.

const T := 1.78e9
const JUNGLE := Vector2(71.33, -5.12)
const DESERT := Vector2(1.28, -19.48)

var _weather: WaterWeather = null


func before_each() -> void:
	_weather = (load("res://scenes/planet/climates/tarsis_4_weather.tres") as WaterWeather).duplicate()


func _sky(at: Vector2, t: float) -> Vector4:
	return _weather.rule_at(HEALPix.lonlat2vec(at.x, at.y), _weather.rule(null, t, 30.0, _weather.systems(null)))


func test_the_rule_is_the_same_for_everyone() -> void:
	var other: WaterWeather = (load("res://scenes/planet/climates/tarsis_4_weather.tres") as WaterWeather).duplicate()
	var d := HEALPix.lonlat2vec(JUNGLE.x, JUNGLE.y)
	for i in 20:
		var t := T + i * 5000.0
		assert_eq(_weather.rule_at(d, _weather.rule(null, t, 30.0, [])), other.rule_at(d, other.rule(null, t, 30.0, [])))


func test_the_rule_stays_in_its_range() -> void:
	for i in 200:
		var w := _sky(Vector2(fmod(i * 77.7, 360.0) - 180.0, fmod(i * 31.3, 170.0) - 85.0), T + i * 900.0)
		assert_between(w.x, 0.0, 1.0)
		assert_between(w.y, 0.0, 1.0)
		assert_between(w.w, 0.0, 1.0)
		assert_between(w.z, 0.0, 120.0)


func test_it_rains_more_on_the_jungle_than_on_the_dunes() -> void:
	var wet := 0.0
	var dry := 0.0
	for i in 600:
		wet += _sky(JUNGLE, T + i * 3600.0).z
		dry += _sky(DESERT, T + i * 3600.0).z
	assert_gt(wet, 5.0 * dry)
	assert_gt(wet / 600.0 * 24.0, 1.0, "mm a day")


func test_a_weather_called_in_comes_and_goes() -> void:
	var before := _sky(JUNGLE, T)
	_weather.call_weather(&"thunder", JUNGLE.x, JUNGLE.y)
	assert_eq(_weather.called(), &"thunder")
	var w := _sky(JUNGLE, T)
	assert_gt(w.x, 0.95)
	assert_gt(w.z, 5.0)
	assert_gt(WaterWeather.storm_of(w), 0.5)
	assert_almost_eq(_sky(DESERT, T).z, 0.0, 5.0, "somewhere else nothing changes much")
	_weather.call_weather(&"clear", JUNGLE.x, JUNGLE.y)
	assert_lt(_sky(JUNGLE, T).x, 0.05)
	_weather.call_weather(&"", JUNGLE.x, JUNGLE.y)
	assert_eq(_sky(JUNGLE, T), before)


func test_the_lightning_is_the_same_for_everyone_and_only_in_storms() -> void:
	var all := func(_lon: float, _lat: float) -> float: return 1.0
	var none := func(_lon: float, _lat: float) -> float: return 0.0
	var seen := 0
	for slot in range(1000, 1020):
		var a := StormFlashes.strikes_of(slot, JUNGLE, 5875000.0, all)
		assert_eq(a, StormFlashes.strikes_of(slot, JUNGLE, 5875000.0, all))
		assert_eq(StormFlashes.strikes_of(slot, JUNGLE, 5875000.0, none).size(), 0)
		seen += a.size()
		for s in a:
			assert_between(float(s["t"]), slot * StormFlashes.SLOT_S, (slot + 1) * StormFlashes.SLOT_S)
	assert_gt(seen, 20)


func test_two_players_apart_see_the_same_strikes_between_them() -> void:
	var all := func(_lon: float, _lat: float) -> float: return 1.0
	var near := JUNGLE + Vector2(0.2, 0.1)
	var a := StormFlashes.strikes_of(1000, JUNGLE, 5875000.0, all).map(func(s: Dictionary) -> int: return s["h"])
	var b := StormFlashes.strikes_of(1000, near, 5875000.0, all).map(func(s: Dictionary) -> int: return s["h"])
	var both := a.filter(func(h: int) -> bool: return b.has(h))
	assert_gt(both.size(), roundi(a.size() * 0.6))


func test_a_flash_flickers_and_dies() -> void:
	assert_eq(StormFlashes.brightness(-0.01, 5), 0.0)
	assert_almost_eq(StormFlashes.brightness(0.0, 5), 1.0, 1e-6)
	assert_eq(StormFlashes.brightness(StormFlashes.LASTS_S + 0.01, 5), 0.0)


func test_the_air_is_stirred_and_stays_on_the_planet() -> void:
	var r := _weather.rule(null, T, 30.0, _weather.systems(null))
	assert_eq(r.wave.size(), WaterWeather.WAVES)
	assert_eq(r.run.size(), WaterWeather.PATCH_M.size())
	var gone := 0.0
	for i in 50:
		var d := HEALPix.lonlat2vec(fmod(i * 77.7, 360.0) - 180.0, fmod(i * 31.3, 170.0) - 85.0)
		var was := _weather._stirred(d, r)
		assert_eq(was.size(), 3)
		for p in was:
			assert_almost_eq(p.length(), 1.0, 1e-4)
		assert_lte(d.distance_to(was[0]), d.distance_to(was[2]) + 0.05, "the longer ago, the farther")
		gone = maxf(gone, d.distance_to(was[2]))
	assert_between(gone * _weather.profile.radius_m, 2.0e5, 6.0e6)


func test_the_maps_hold_all_that_is_in_sight() -> void:
	const R := 5875000.0
	var last := [0.0, 0.0, 0.0]
	for h: float in [0.0, 2000.0, 60000.0, 400000.0, 1.5e6]:
		var halves := CloudSky.map_halves(h, R)
		assert_true(halves[0] < halves[1] and halves[1] < halves[2], "each wider than the one before at %d m" % h)
		var seen := acos(R / (R + h + CloudSky.TOP_M)) + acos(R / (R + CloudSky.TOP_M))
		assert_lt(2.0 * tan(seen * 0.5) * R, float(halves[2]) * 0.81, "at %d m" % h)
		for i in 3:
			assert_gte(float(halves[i]), float(last[i]))
		last = halves
	assert_eq(CloudSky.map_halves(2.0e7, R)[2], CloudSky.MAP_MOST_M)
