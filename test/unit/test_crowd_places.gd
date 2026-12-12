extends GutTest

## CrowdPlaces: what a village layout offers the crowd, listed the same on every machine.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_places.gd

const MINING_LAYOUT := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"


func test_the_type_of_a_prop_says_what_the_crowd_does_there() -> void:
	assert_eq(CrowdPlaces.kind_of("spawnbuilding"), "home")
	assert_eq(CrowdPlaces.kind_of("cargo_depot"), "work")
	assert_eq(CrowdPlaces.kind_of("mine_portal"), "work")
	assert_eq(CrowdPlaces.kind_of("food_dispenser"), "leisure")
	assert_eq(CrowdPlaces.kind_of("teleporter"), "leisure")
	assert_eq(CrowdPlaces.kind_of("lamppost"), "", "scenery")
	assert_eq(CrowdPlaces.kind_of(""), "")


func test_scenery_is_left_out_and_the_rest_is_in_the_order_of_the_keys() -> void:
	var items: Array = [
		{ "key": "b", "type": "cargo_depot", "pos": Vector3(1, 0, 0) },
		{ "key": "x", "type": "lamppost", "pos": Vector3(9, 9, 9) },
		{ "key": "a", "type": "spawnbuilding", "pos": Vector3(2, 0, 0) },
	]
	var places := CrowdPlaces.from_items(items)
	assert_eq(places, [{ "kind": "home", "pos": Vector3(2, 0, 0) }, { "kind": "work", "pos": Vector3(1, 0, 0) }])


func test_the_order_the_layout_was_read_in_changes_nothing() -> void:
	var items: Array = []
	for i in 20:
		items.append({ "key": "k%02d" % i, "type": ["spawnbuilding", "cargo_depot", "teleporter"][i % 3], "pos": Vector3(i, 0, 0) })
	var reversed := items.duplicate()
	reversed.reverse()
	assert_eq(CrowdPlaces.from_items(items), CrowdPlaces.from_items(reversed), "two machines list the same places")


func test_the_mining_village_layout_has_homes_and_work() -> void:
	# The layout both server and clients hold: M0001 and the other mining villages are built from it.
	var places := CrowdPlaces.of_scene(MINING_LAYOUT)
	var kinds := { "home": 0, "work": 0, "leisure": 0 }
	for place: Dictionary in places:
		kinds[place["kind"]] += 1
	assert_gt(kinds["home"], 0, "habs to live in")
	assert_gt(kinds["work"], 0, "a depot or a mine to work at")
	assert_eq(CrowdPlaces.of_scene(MINING_LAYOUT), places, "read once, the same list")
	gut.p("mining village places: %s" % kinds)
