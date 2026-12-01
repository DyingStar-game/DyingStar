extends GutTest
## The server decides the dust walls and devils the weather draws and networks them (WeatherSeeder): a natural wall
## as a ForcedDustWall (age0 0), a devil as a DustDevilProp. Every machine runs them from the props' numbers, so a
## prop must give back the wall or devil it was made of, now and later.

const RADIUS_M := 6356000.0


## A natural wall as WeatherRelief.walls_near gives one, [param age] s after its birth.
func _wall(age: float) -> Dictionary:
	return {"id": 12345, "lon": -39.5, "lat": 24.8, "east": 0.6, "north": 0.8, "speed_m_s": 14.0,
		"length_m": 30000.0, "height_m": 1500.0,
		"depth_m": WeatherRelief.WALL_DEPTH_M + WeatherRelief.WALL_SPREAD * 14.0 * age,
		"strength": smoothstep(0.0, WeatherRelief.WALL_RISE_S, age) * (1.0 - age / WeatherRelief.WALL_LIFE_S) * 0.9,
		"grown": smoothstep(0.0, WeatherRelief.WALL_RISE_S, age),
		"spent": smoothstep(WeatherRelief.WALL_SPENT_FROM, 1.0, age / WeatherRelief.WALL_LIFE_S),
		"age_s": age, "clear": 0.9}


func test_a_networked_wall_is_the_wall_it_was_made_of() -> void:
	var t := 50000.0
	var seen := _wall(600.0)
	var data := WeatherRelief.natural_wall_data(seen, t, RADIUS_M)
	data["id"] = seen["id"]
	var back := WeatherRelief.forced_wall(data, t, RADIUS_M)
	# Back to its birth and run again on the sphere (WeatherRelief.moved): within a few metres.
	assert_almost_eq(float(back["lon"]), float(seen["lon"]), 1e-4, "its front where it was seen")
	assert_almost_eq(float(back["lat"]), float(seen["lat"]), 1e-4)
	assert_almost_eq(float(back["depth_m"]), float(seen["depth_m"]), 1e-3, "as deep")
	assert_almost_eq(float(back["strength"]), float(seen["strength"]), 1e-4, "as strong (its air's clear kept)")
	assert_almost_eq(float(back["grown"]), float(seen["grown"]), 1e-6)
	assert_almost_eq(float(back["spent"]), float(seen["spent"]), 1e-6)
	# A minute later its front has run its speed for a minute, along its way.
	var later := WeatherRelief.forced_wall(data, t + 60.0, RADIUS_M)
	var moved := WeatherRelief.offset_m(Vector2(seen["lon"], seen["lat"]), Vector2(later["lon"], later["lat"]), RADIUS_M)
	assert_almost_eq(moved.length(), 14.0 * 60.0, 4.0, "its speed held")
	assert_almost_eq(moved.normalized().dot(Vector2(0.6, 0.8)), 1.0, 1e-3, "along its way")
	# Born a little later than it was seen, it was not there yet; past its life, it is gone.
	assert_true(WeatherRelief.forced_wall(data, t - 700.0, RADIUS_M).is_empty(), "not before its birth")
	assert_true(WeatherRelief.forced_wall(data, float(data["dies_at"]) + 1.0, RADIUS_M).is_empty(), "nor after its end")


func test_a_called_in_wall_keeps_its_ways() -> void:
	# A called-in wall's data has no age0 nor clear: born already risen, as strong as before.
	var data := {"id": 1, "origin_lon": 0.0, "origin_lat": 0.0, "east": 1.0, "north": 0.0, "speed_m_s": 15.0,
		"length_m": 20000.0, "height_m": 1500.0, "born_at": 100.0, "dies_at": 2000.0}
	var wall := WeatherRelief.forced_wall(data, 400.0, RADIUS_M)
	var age := WeatherRelief.WALL_RISE_S + 300.0
	assert_almost_eq(float(wall["strength"]), 1.0 - age / WeatherRelief.WALL_LIFE_S, 1e-6)
	assert_eq(float(wall["grown"]), 1.0, "risen from its birth")


func test_a_networked_devil_is_the_devil_it_was_made_of() -> void:
	var t := 9000.0
	var age := 100.0
	var air := Vector2(2.0, -1.0)
	var origin := Vector2(-39.6, 24.9)
	var place := WeatherRelief.moved(origin, air * age, RADIUS_M)
	var peak := 0.8
	var seen := {"id": 777, "lon": place.x, "lat": place.y, "strength": sin(PI * age / WeatherRelief.DEVIL_LIFE_S) * peak,
		"radius_m": 40.0, "height_m": 900.0, "wind_m_s": 18.0, "spin": -1.0, "age_s": age,
		"origin_lon": origin.x, "origin_lat": origin.y, "air_east": air.x, "air_north": air.y, "peak": peak}
	var data := WeatherRelief.natural_devil_data(seen, t)
	var back := WeatherRelief.devil_from(data, t, RADIUS_M)
	assert_almost_eq(float(back["lon"]), place.x, 1e-6, "where it was seen")
	assert_almost_eq(float(back["lat"]), place.y, 1e-6)
	assert_almost_eq(float(back["strength"]), float(seen["strength"]), 1e-6, "as strong")
	assert_eq(float(back["spin"]), -1.0, "turning the same way")
	assert_true(WeatherRelief.devil_from(data, float(data["dies_at"]) + 1.0, RADIUS_M).is_empty(), "gone after its life")


func test_a_prop_s_uuid_is_its_draw_s() -> void:
	assert_eq(ForcedDustWall.natural_uuid("planet-a", 12345), ForcedDustWall.natural_uuid("planet-a", 12345),
			"the same wall, the same prop: seen twice, or after a restart")
	assert_ne(ForcedDustWall.natural_uuid("planet-a", 12345), ForcedDustWall.natural_uuid("planet-b", 12345),
			"another planet's")
	assert_ne(ForcedDustWall.natural_uuid("planet-a", 12345), DustDevilProp.stable_uuid("planet-a", 12345),
			"a devil is not a wall")


func test_the_seeder_makes_a_wall_once() -> void:
	var planet := Planet.new()
	planet.uuid = "planet-test"
	var seeder := WeatherSeeder.new()
	planet.add_child(seeder)
	add_child_autofree(planet)
	seeder._make_wall(_wall(600.0), 50000.0, RADIUS_M)
	seeder._make_wall(_wall(660.0), 50060.0, RADIUS_M)
	assert_eq(seeder._made.size(), 1, "seen twice, made once")
	assert_true(seeder._made.has(ForcedDustWall.natural_uuid("planet-test", 12345)))


func test_offline_each_machine_still_draws_its_own() -> void:
	assert_false(ClimateWeather.networked(), "no game here: the walls and devils are drawn locally (Nova, tests)")


func test_the_spawn_data_carry_what_the_props_and_their_defs_read() -> void:
	var wall := ForcedDustWall.natural_spawn_data("planet-test", _wall(600.0), 50000.0, Vector3.ONE, RADIUS_M)
	var wall_def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/dust_wall_def.json"))
	var devil_seen := {"id": 3, "lon": 0.0, "lat": 0.0, "strength": 0.5, "radius_m": 40.0, "height_m": 900.0,
		"wind_m_s": 18.0, "spin": 1.0, "age_s": 50.0, "origin_lon": 0.0, "origin_lat": 0.0, "air_east": 1.0,
		"air_north": 0.0, "peak": 0.7}
	var devil := DustDevilProp.spawn_data("planet-test", devil_seen, 9000.0, Vector3.ONE)
	var devil_def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/dust_devil_def.json"))
	for pair: Array in [[wall, wall_def], [devil, devil_def]]:
		var listed := []
		for channel: Dictionary in pair[1]["channels"]:
			listed.append_array(channel["properties"])
		for key: String in pair[0]:
			if key in ["type", "uuid"]:
				continue
			assert_has(listed, key, "%s: %s is whitelisted by its def" % [pair[0]["type"], key])
