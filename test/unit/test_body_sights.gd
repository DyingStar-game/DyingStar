extends GutTest
## BodySights: the beautiful places of a body, one list for the teleporter and for Nova. Where one stands to see a
## place, its name in the player's language, and none of them offered on a map they were not picked on.

## Looked at from higher than this (m), a place needs a spot of its own on the ground ("land").
const ON_FOOT_M := 3.0


func after_each() -> void:
	StreamChannel.reset()


## The channel serves [param version] of [param planet].
func _serve(planet: String, version: String) -> void:
	var body := JSON.stringify({"planets": {planet: {"data_version": version}}}).to_utf8_buffer()
	StreamChannel.resolve("http://h", func(_url: String) -> Array: return [200, body], planet)


func test_every_place_of_tarsis_3_can_be_stood_in() -> void:
	_assert_places_stood_in("tarsis_3")


func test_every_place_of_tarsis_4_can_be_stood_in() -> void:
	_assert_places_stood_in("tarsis_4")


func _assert_places_stood_in(body: String) -> void:
	var sights := BodySights.of(body)
	assert_gt(sights.size(), 10)
	var names := {}
	var on_foot := {}
	for sight: Dictionary in sights:
		var spot := BodySights.landing(sight)
		assert_between(float(spot["lon"]), -180.0, 180.0, sight["name"])
		assert_between(float(spot["lat"]), -90.0, 90.0, sight["name"])
		assert_true(sight.has("land") or float(sight["above_m"]) <= ON_FOOT_M, "%s is seen from the air: where does one stand?" % sight["name"])
		assert_ne(BodySights.text(sight, "name", "en"), BodySights.text(sight, "name", "fr"), "an English name")
		names[sight["name"]] = true
		on_foot[BodySights.text(sight, "name", "en")] = true
	assert_eq(names.size(), sights.size(), "one name each")
	assert_eq(on_foot.size(), sights.size(), "one name each in the teleporter")


func test_a_body_without_the_file_has_none() -> void:
	assert_eq(BodySights.of("tarsis_1"), [] as Array[Dictionary])


func test_one_stands_where_the_place_says_else_right_there() -> void:
	var high := {"lon": 1.0, "lat": 2.0, "heading_deg": 3.0, "land": {"lon": 4.0, "lat": 5.0, "heading_deg": 6.0}}
	assert_eq(BodySights.landing(high)["lon"], 4.0)
	assert_eq(BodySights.landing({"lon": 1.0, "lat": 2.0})["lon"], 1.0)


func test_a_place_is_named_in_the_players_language() -> void:
	var sight := {"name": "Un lac", "name_en": "A lake", "note": "calme"}
	assert_eq(BodySights.text(sight, "name", "fr_CA"), "Un lac")
	assert_eq(BodySights.text(sight, "name", "en"), "A lake")
	assert_eq(BodySights.text(sight, "note", "en"), "calme", "as written when nobody translated it")
	assert_eq(BodySights.text({}, "note", "fr"), "")


func test_a_place_seen_from_the_air_says_what_one_sees_on_foot() -> void:
	var sight := {"name": "Vue de haut", "name_en": "From above", "note": "au loin", "land": {"name": "Au pied", "name_en": "At the foot"}}
	assert_eq(BodySights.text(sight, "name", "fr"), "Au pied")
	assert_eq(BodySights.text(sight, "name", "en"), "At the foot")
	assert_eq(BodySights.text(sight, "note", "fr"), "au loin", "the place's own, where the spot says nothing")


func test_the_places_go_with_the_map_they_were_picked_on() -> void:
	for planet: String in ["tarsis_3", "tarsis_4"]:
		StreamChannel.reset()
		assert_true(BodySights.fit_map(planet), "no map known yet")
		var map: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(BodySights.MAP_FMT % planet))
		_serve(planet, str(map["data_version"]))
		assert_true(BodySights.fit_map(planet))
		assert_gt(BodySights.of(planet).size(), 0, planet)
		assert_eq(TeleportCatalog.sight_destinations(planet).size(), BodySights.of(planet).size())
		StreamChannel.reset()
		_serve(planet, "an_older_map")
		assert_false(BodySights.fit_map(planet))
		assert_eq(TeleportCatalog.sight_destinations(planet).size(), 0, "their relief is not there")
