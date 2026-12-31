extends GutTest

## CrowdPlaces: what a village layout offers the crowd, listed the same on every machine.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_places.gd

const MINING_LAYOUT := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"


func test_the_scene_of_a_prop_says_what_the_crowd_does_there() -> void:
	# Its scene first: a garage, a mine's portal and the teleporter are all a `simple_building`.
	assert_eq(CrowdPlaces.kind_of("spawnbuilding", "res://scenes/_universe/structures/buildings/spawn_building.tscn"), "home")
	assert_eq(CrowdPlaces.kind_of("cargo_depot", "res://x/cargo_depot.tscn"), "work")
	assert_eq(CrowdPlaces.kind_of("simple_building", "res://x/garage.tscn"), "work")
	assert_eq(CrowdPlaces.kind_of("simple_building", "res://x/mines/mine_portal.tscn"), "work")
	assert_eq(CrowdPlaces.kind_of("", "res://x/dispenser/food_dispenser.tscn"), "leisure")
	assert_eq(CrowdPlaces.kind_of("simple_building", "res://x/teleporter/teleporter.tscn"), "leisure")
	assert_eq(CrowdPlaces.kind_of("simple_building", "res://x/mines/spoil_heap.tscn"), "", "scenery")
	assert_eq(CrowdPlaces.kind_of("crate_container", "res://x/crate_container.tscn"), "")
	assert_eq(CrowdPlaces.kind_of("", ""), "")


func test_a_type_is_enough_when_there_is_no_scene() -> void:
	assert_eq(CrowdPlaces.kind_of("spawnbuilding"), "home")
	assert_eq(CrowdPlaces.kind_of("mine"), "work")
	assert_eq(CrowdPlaces.kind_of("simple_building"), "")


func test_scenery_is_left_out_and_the_rest_is_in_the_order_of_the_keys() -> void:
	var items: Array = [
		{ "key": "b", "type": "cargo_depot", "pos": Vector3(1, 0, 0) },
		{ "key": "x", "type": "lamppost", "pos": Vector3(9, 9, 9) },
		{ "key": "a", "type": "spawnbuilding", "pos": Vector3(2, 0, 0) },
	]
	var places := CrowdPlaces.from_items(items)
	assert_eq(places, [{ "kind": "home", "pos": Vector3(2, 0, 0), "scene": "" }, { "kind": "work", "pos": Vector3(1, 0, 0), "scene": "" }])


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
	assert_gt(kinds["work"], 1, "a depot, a garage, a mine to work at")
	assert_gt(kinds["leisure"], 0, "a dispenser or the teleporter to gather at")
	assert_eq(CrowdPlaces.of_scene(MINING_LAYOUT), places, "read once, the same list")
	gut.p("mining village places: %s" % kinds)


func test_a_village_with_a_dormitory_lodges_its_crowd_there_not_in_the_players_habs() -> void:
	var items: Array = [
		{ "key": "hab", "type": "spawnbuilding", "scene": "res://x/spawn_building.tscn", "pos": Vector3(1, 0, 0) },
		{ "key": "dorm", "type": "simple_building", "scene": "res://x/dormitory.tscn", "pos": Vector3(2, 0, 0) },
		{ "key": "depot", "type": "cargo_depot", "scene": "res://x/cargo_depot.tscn", "pos": Vector3(3, 0, 0) },
	]
	var places := CrowdPlaces.from_items(items)
	var homes := places.filter(func(p: Dictionary) -> bool: return p["kind"] == "home")
	assert_eq(homes.size(), 1)
	assert_eq(homes[0]["pos"], Vector3(2, 0, 0), "the dormitory, not the hab")
	# Without a dormitory the habs are all there is.
	var only_habs := CrowdPlaces.from_items([items[0]])
	assert_eq(only_habs.size(), 1)
	assert_true(CrowdPlaces.is_fallback_home("spawnbuilding", ""))
	assert_false(CrowdPlaces.is_fallback_home("simple_building", "res://x/dormitory.tscn"))
