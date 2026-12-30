extends GutTest
## CloudSky's shafts of sunlight: they show in damp air under broken clouds, now and then, the same for all who stand there.

const T := 1.78e9
const JUNGLE := Vector2(71.33, -5.12)
const BROKEN := Vector3(0.6, 0.3, 0.0)
const HIGH := 0.6


func test_the_damp_air_comes_in_spells() -> void:
	var up := HEALPix.lonlat2vec(JUNGLE.x, JUNGLE.y)
	var there := 0
	var last := CloudSky.damp_spell(up, T)
	var worst := 0.0
	for i in range(1, 20000):
		var now := CloudSky.damp_spell(up, T + i * 10.0)
		worst = maxf(worst, absf(now - last))
		last = now
		there += int(now > 0.25)
	assert_between(there / 20000.0, 0.10, 0.35, "now and then, not all the time")
	assert_lt(worst, 0.3, "it comes and goes softly")


func test_two_players_near_each_other_see_the_same() -> void:
	var a := HEALPix.lonlat2vec(JUNGLE.x, JUNGLE.y)
	var b := HEALPix.lonlat2vec(JUNGLE.x + 0.02, JUNGLE.y)
	for i in 200:
		assert_almost_eq(CloudSky.damp_spell(a, T + i * 97.0), CloudSky.damp_spell(b, T + i * 97.0), 0.06)


func test_shafts_want_broken_clouds_the_sun_and_no_rain() -> void:
	assert_almost_eq(CloudSky.damp_air(1.0, 0.0, BROKEN, HIGH, 100.0), 1.0, 0.001)
	assert_eq(CloudSky.damp_air(0.0, 0.0, BROKEN, HIGH, 100.0), 0.0, "dry air")
	assert_eq(CloudSky.damp_air(1.0, 0.0, Vector3(0.05, 0.3, 0.0), HIGH, 100.0), 0.0, "clear sky")
	assert_eq(CloudSky.damp_air(1.0, 0.0, BROKEN, -0.1, 100.0), 0.0, "night")
	assert_lt(CloudSky.damp_air(1.0, 0.0, BROKEN, 0.95, 100.0), 0.5, "the star right above")
	assert_eq(CloudSky.damp_air(1.0, 1.0, Vector3(1.0, 0.9, 8.0), HIGH, 100.0), 0.0, "under the rain")
	assert_eq(CloudSky.damp_air(1.0, 0.0, BROKEN, HIGH, 20000.0), 0.0, "from high up")
	assert_almost_eq(CloudSky.damp_air(0.0, 1.0, BROKEN, HIGH, 100.0), 1.0, 0.001, "the rain is just over")


func test_the_frame_is_as_long_as_its_shaders_say() -> void:
	var text := FileAccess.get_file_as_string("res://scenes/planet/clouds/cloud_frame.glslinc")
	var known := {}
	for m in RegEx.create_from_string("const int (CLOUD_\\w+) = (\\d+)").search_all(text):
		known[m.get_string(1)] = int(m.get_string(2))
	var count := 0
	for m in RegEx.create_from_string("\\n\\tvec4 \\w+(?:\\[(\\w+)\\])?;").search_all(text):
		var many := m.get_string(1)
		count += 1 if many == "" else int(known.get(many, int(many)))
	assert_eq(count, CloudGpu.FRAME_VEC4)
