extends GutTest
## The laws of the villages as the game server watches them (LawWatch, service law): what meets a law, when an offence
## begins and ends, what the service is told and what is tried again.
##
## Run with:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_law_watch.gd -gexit

const DEPOT := "res://scenes/_universe/structures/industrial/cargo_depot.tscn"
const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const VILLAGE := "0b6c1d52-6a39-4cf4-9a51-3f1f3c1b2a01"
const NOW := 1_800_000_000.0

var _said: Array = []
var _answer: Dictionary = {}


func before_each() -> void:
	LawWatch.clear()
	_said = []
	_answer = {"ok": true}


func after_each() -> void:
	LawWatch.clear()


func _call(_method: int, path: String, body: Dictionary) -> Dictionary:
	_said.append([path, body])
	return _answer


func _law(act: String, conditions: Array = [], grace: int = 0) -> void:
	LawWatch._laws = {VILLAGE: [{"lineId": "L1", "act": act, "detections": ["auto"], "conditions": conditions, "graceMinutes": grace}]}


func _see(act: String, measures: Dictionary, now: float) -> void:
	LawWatch.note([{"act": act, "player": "P", "object": "O", "village": VILLAGE, "measures": measures}], {}, now)
	await LawWatch.flush(_call)


func _see_nothing(now: float, unseen: Dictionary = {}) -> void:
	LawWatch.note([], unseen, now)
	await LawWatch.flush(_call)


func _paths() -> Array:
	return _said.map(func(said: Array) -> String: return said[0])


func test_the_conditions_are_read_as_the_service_reads_them() -> void:
	var night := [{"attribute": "hour", "op": "between", "from": 22, "to": 6}]
	for hour: float in [22.0, 23.9, 0.0, 5.9]:
		assert_true(LawWatch.meets(night, {"hour": hour}), str(hour))
	for hour: float in [6.0, 12.0, 21.9]:
		assert_false(LawWatch.meets(night, {"hour": hour}), str(hour))
	assert_false(LawWatch.meets(night, {}), "no hour measured: nothing met")
	var depot := [{"attribute": "zone", "op": "one_of", "values": ["depot"]}]
	assert_true(LawWatch.meets(depot, {"zone": "depot"}))
	assert_false(LawWatch.meets(depot, {"zone": ""}))
	assert_true(LawWatch.meets([{"attribute": "zone", "op": "none_of", "values": ["depot"]}], {}), "nowhere named is not the depot")
	var fast := [{"attribute": "speed", "op": "at_least", "value": 50}, {"attribute": "lights", "op": "one_of", "values": ["no"]}]
	assert_true(LawWatch.meets(fast, {"speed": 50.0, "lights": "no"}))
	assert_false(LawWatch.meets(fast, {"speed": 80.0, "lights": "yes"}), "all of them, or none")
	assert_true(LawWatch.meets([], {}))


func test_conditions_put_together_and_values_worked_out() -> void:
	var fast := {"attribute": "speed", "op": "at_least", "value": 90}
	var depot := {"attribute": "zone", "op": "one_of", "values": ["depot"]}
	var slow := {"attribute": "speed", "op": "at_least", "value": 50}
	var storm := {"attribute": "alarm", "op": "one_of", "values": ["during"]}
	var law := [{"op": "any", "of": [fast, {"op": "all", "of": [slow, depot]}]}, {"op": "none", "of": [storm]}]
	assert_true(LawWatch.meets(law, {"speed": 95.0, "zone": "", "alarm": "off"}))
	assert_false(LawWatch.meets(law, {"speed": 60.0, "zone": "", "alarm": "off"}))
	assert_true(LawWatch.meets(law, {"speed": 60.0, "zone": "depot", "alarm": "off"}))
	assert_false(LawWatch.meets(law, {"speed": 95.0, "zone": "depot", "alarm": "during"}), "except in a storm")
	var loaded := [{"attribute": "speed", "op": "at_least", "value": {"attribute": "load", "times": -0.5, "plus": 100.0}}]
	assert_true(LawWatch.meets(loaded, {"speed": 60.0, "load": 80.0}))
	assert_false(LawWatch.meets(loaded, {"speed": 60.0, "load": 20.0}))
	assert_false(LawWatch.meets(loaded, {"speed": 60.0}), "not measured: nothing met")


func test_several_zones_at_once() -> void:
	var bay := [{"attribute": "zone", "op": "one_of", "values": ["poi:bay"]}]
	var not_bay := [{"attribute": "zone", "op": "none_of", "values": ["poi:bay"]}]
	assert_true(LawWatch.meets(bay, {"zone": ["depot", "poi:bay"]}))
	assert_false(LawWatch.meets(bay, {"zone": ["depot"]}))
	assert_false(LawWatch.meets(bay, {"zone": []}))
	assert_false(LawWatch.meets(not_bay, {"zone": ["depot", "poi:bay"]}))
	assert_true(LawWatch.meets(not_bay, {"zone": []}))


func test_a_circle_is_on_the_ground_whatever_the_height() -> void:
	# The square of M0001, on Tarsis 3: 40 m wide.
	var center := Vector3(4450564, 2674090, 3675868)
	var circle := {"code": "poi:a", "x": center.x, "y": center.y, "z": center.z, "radiusM": 40}
	var up := center.normalized()
	var along := up.cross(Vector3.UP).normalized()
	assert_true(LawWatch.in_circle(circle, center + along * 39.0))
	assert_false(LawWatch.in_circle(circle, center + along * 41.0))
	assert_true(LawWatch.in_circle(circle, center + along * 39.0 + up * 60.0), "on a roof, or in a dip")


func test_the_circles_come_with_the_laws() -> void:
	var circle := {"code": "poi:a", "x": 1.0, "y": 0.0, "z": 0.0, "radiusM": 5.0}
	var place := {"zones": [], "circles": [circle], "planet": null, "where": Vector3.ZERO}
	assert_eq(LawWatch._zones_at(place), [] as Array[String], "no planet, no circle")
	var planet := Planet.new()
	add_child_autofree(planet)
	place.planet = planet
	assert_eq(LawWatch._zones_at(place), ["poi:a"] as Array[String])


func test_only_the_laws_the_game_sees_for_itself_are_watched() -> void:
	var laws := [{"act": "driving", "detections": ["auto"]}, {"act": "damage", "detections": ["auto"]},
			{"act": "parking", "detections": ["guard"]}]
	var watched := LawWatch.watchable({"a": laws, "b": [laws[1]]})
	assert_eq(watched.keys(), ["a"])
	assert_eq(watched["a"], [laws[0]])


func test_a_parked_truck_is_reported_once_and_said_gone_when_it_leaves() -> void:
	_law("parking", [], 10)
	for i: int in 5:
		await _see("parking", {"zone": "depot"}, NOW + i)
	assert_eq(_paths(), ["/offences"], "once, whatever the time it stays")
	var body: Dictionary = _said[0][1]
	assert_eq([body.playerId, body.objectId, body.placeId, body.lineId], ["P", "O", VILLAGE, "L1"])
	assert_eq(body.occurredAt, "2027-01-15T08:00:00Z")
	for i: int in 3:
		await _see_nothing(NOW + 5 + i)
	assert_eq(_paths(), ["/offences", "/offences/cleared"])
	await _see("parking", {}, NOW + 20)
	await _see("parking", {}, NOW + 23)
	assert_eq(_paths().size(), 3, "parked again: another offence")
	assert_ne(_said[2][1].key, body.key)


func test_what_does_not_last_is_no_offence() -> void:
	_law("parking", [], 10)
	await _see("parking", {}, NOW)
	await _see_nothing(NOW + 1)
	await _see("parking", {}, NOW + 2)
	await _see_nothing(NOW + 3)
	assert_eq(_said, [])


func test_a_truck_out_of_sight_stays_an_offence() -> void:
	_law("parking", [], 10)
	await _see("parking", {}, NOW)
	await _see("parking", {}, NOW + 3)
	for i: int in 10:
		await _see_nothing(NOW + 10 + i * 60, {"O": true})
	assert_eq(_paths(), ["/offences"], "asleep, nobody near: not driven away")


func test_a_speed_about_the_limit_is_one_offence() -> void:
	_law("driving", [{"attribute": "speed", "op": "at_least", "value": 50}])
	for i: int in 40:
		await _see("driving", {"speed": 52.0 if i % 8 < 5 else 48.0}, NOW + i)
	assert_eq(_paths(), ["/offences"])
	for i: int in 70:
		await _see_nothing(NOW + 40 + i)
	assert_eq(_paths(), ["/offences"], "nothing to put right without a grace")
	await _see("driving", {"speed": 60.0}, NOW + 120)
	await _see("driving", {"speed": 60.0}, NOW + 123)
	assert_eq(_said[1][1].key, _said[0][1].key, "the same few minutes: the service counts it once")


func test_the_fastest_speed_seen_before_it_is_told_is_the_one_reported() -> void:
	_law("driving", [{"attribute": "speed", "op": "at_least", "value": 50}])
	for speed: float in [55.0, 90.0, 60.0]:
		await _see("driving", {"speed": speed}, NOW + _said.size() + speed / 100.0)
	await _see("driving", {"speed": 60.0}, NOW + 3)
	assert_eq(_said[0][1].measures.speed, 90.0)


func test_what_the_service_could_not_take_is_told_again() -> void:
	_law("parking", [], 10)
	_answer = {"ok": false, "status": 502}
	await _see("parking", {}, NOW)
	await _see("parking", {}, NOW + 3)
	for i: int in 3:
		await _see_nothing(NOW + 4 + i)
	assert_eq(_paths(), ["/offences", "/offences", "/offences", "/offences"], "in order: not said over before it was told")
	_answer = {"ok": true}
	await _see_nothing(NOW + 8)
	assert_eq(_paths().slice(4), ["/offences", "/offences/cleared"])
	assert_eq(LawWatch._episodes, {})
	_answer = {"ok": false, "status": 400, "error": "VALIDATION"}
	await _see("parking", {}, NOW + 100)
	await _see("parking", {}, NOW + 103)
	await _see("parking", {}, NOW + 104)
	assert_eq(_said.size(), 7, "refused for good: not asked again")


func test_a_player_who_leaves_ends_what_they_did_not_what_they_left() -> void:
	_law("presence", [], 5)
	await _see("presence", {}, NOW)
	await _see("presence", {}, NOW + 3)
	LawWatch._drivers = {"mine": {"player": "P", "driven": false, "seen": NOW}, "driven": {"player": "P", "driven": true, "seen": NOW}}
	LawWatch.forget_player("P")
	assert_eq(LawWatch._drivers.keys(), ["mine"])
	await _see_nothing(NOW + 4)
	assert_eq(_paths(), ["/offences", "/offences/cleared"])


func test_the_depot_names_its_surroundings() -> void:
	var depot := (load(DEPOT) as PackedScene).instantiate() as Node3D
	add_child_autofree(depot)
	depot.global_transform = Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3(1000.0, 5.0, 0.0))
	var zone := depot.get_node("LawZone") as LawZone
	assert_eq(zone.code, "depot")
	assert_true(zone.is_in_group(LawZone.GROUP))
	assert_true(zone.contains(depot.to_global(Vector3(0, 1, -8))), "before its door")
	assert_true(zone.contains(depot.to_global(Vector3(16, 1, 50))), "along its wall")
	assert_false(zone.contains(depot.to_global(Vector3(30, 1, 50))))
	assert_false(zone.monitoring)


## The whole path with real nodes: a truck left in a village.
func test_a_truck_left_in_a_village_is_seen() -> void:
	var truck := _truck_in_a_village(Vector3(50, 0, 0))
	_law("parking", [{"attribute": "vehicle", "op": "one_of", "values": ["truck"]}], 10)
	LawWatch.watch({}, get_tree(), NOW)
	assert_eq(LawWatch._episodes, {}, "a truck nobody drove is nobody's")
	LawWatch._drivers = {truck.uuid: {"player": "P", "driven": true, "seen": NOW}}
	LawWatch.watch({}, get_tree(), NOW + 1)
	LawWatch.watch({}, get_tree(), NOW + 4)
	await LawWatch.flush(_call)
	assert_eq(_said.size(), 1)
	assert_eq(_said[0][1].measures, {"zone": [], "alarm": "off", "vehicle": "truck", "owner": "nobody"})
	truck.global_position = Vector3(5000, 0, 0)
	LawWatch.watch({}, get_tree(), NOW + 5)
	LawWatch.watch({}, get_tree(), NOW + 7)
	await LawWatch.flush(_call)
	assert_eq(_paths(), ["/offences", "/offences/cleared"])


## Pushed by somebody else, a truck is not where its driver left it: they are not blamed for where it ends.
func test_a_truck_pushed_into_a_zone_is_not_its_drivers_fault() -> void:
	var depot := (load(DEPOT) as PackedScene).instantiate() as Node3D
	add_child_autofree(depot)
	var before_door := depot.to_global(Vector3(0, 1, -8))
	var truck := _truck_in_a_village(Vector3(120, 1, 0))
	_law("parking", [{"attribute": "zone", "op": "one_of", "values": ["depot"]}], 10)
	LawWatch._drivers = {truck.uuid: {"player": "P", "driven": true, "seen": NOW}}
	LawWatch.watch({}, get_tree(), NOW)
	truck.global_position = before_door
	LawWatch.watch({}, get_tree(), NOW + 1)
	LawWatch.watch({}, get_tree(), NOW + 4)
	assert_eq(LawWatch._episodes, {}, "pushed there")
	LawWatch._drivers = {truck.uuid: {"player": "P", "driven": true, "seen": NOW + 5}}
	LawWatch.watch({}, get_tree(), NOW + 5)
	truck.global_position = before_door + Vector3(0.5, 0, 0)
	LawWatch.watch({}, get_tree(), NOW + 8)
	await LawWatch.flush(_call)
	assert_eq(_paths(), ["/offences"], "driven there: a push does not clear it")


func test_a_truck_pushed_into_a_village_is_not_its_drivers_fault() -> void:
	var truck := _truck_in_a_village(Vector3(301, 0, 0))
	_law("parking", [], 10)
	LawWatch._drivers = {truck.uuid: {"player": "P", "driven": true, "seen": NOW}}
	LawWatch.watch({}, get_tree(), NOW)
	truck.global_position = Vector3(299, 0, 0)
	LawWatch.watch({}, get_tree(), NOW + 1)
	assert_eq(LawWatch._episodes, {})


## A village at the origin, 300 m around, and a truck at [param at].
func _truck_in_a_village(at: Vector3) -> Vehicle:
	var village := Node3D.new()
	village.set_script(_village_script())
	var sync := PropSync.new()
	sync.name = "PropSync"
	sync.uuid = VILLAGE
	village.add_child(sync)
	village.add_to_group(&"poi_villages")
	add_child_autofree(village)
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	truck.uuid = "7f3e9a10-2d4b-4f1e-8c6a-5b9d0e1f2a03"
	add_child_autofree(truck)
	truck.global_position = at
	return truck


func _village_script() -> GDScript:
	var script := GDScript.new()
	script.source_code = "extends Node3D\nvar radius_m := 300\nvar alarm := \"off\"\n"
	script.reload()
	return script


func test_what_the_law_says_to_the_player() -> void:
	var was := TranslationServer.get_locale()
	TranslationServer.set_locale("fr")
	var data := {"title": {"en": "Speeding", "fr": "Excès de vitesse"}, "place": "M0001", "currency": "credits", "minutes": 10.0,
			"fine": 200.0, "amount": 150.0, "unpaid": 50.0, "standing": -1.0}
	for type: String in ["law.warning", "law.reminder", "law.fine", "law.pardon"]:
		var text := ChatNetwork.notification_text({"type": type, "data": data})
		assert_string_contains(text, "Excès de vitesse")
		assert_false("%" in text, text)
	TranslationServer.set_locale(was)
	assert_eq(ServiceTypes.in_language({"fr": "Oui"}, "de_DE"), "Oui")
	assert_eq(ServiceTypes.in_language(null, "fr"), "")


func test_what_the_service_still_waits_for_is_taken_up_by_a_server_that_starts() -> void:
	_law("presence", [], 5)
	var waiting := {"act": "presence", "placeId": VILLAGE, "playerId": "P", "objectId": "P", "lineId": "L1"}
	LawWatch.adopt([waiting, {"act": "theft", "objectId": "crate"}], NOW)
	LawWatch.adopt([waiting], NOW + 1.0)
	assert_eq(LawWatch._episodes.size(), 1, "once, and only what is watched here")
	await _see_nothing(NOW + 5.0)
	assert_eq(_said, [], "not told again")
	await _see_nothing(NOW + 11.0)
	assert_eq(_said, [["/offences/cleared", {"act": "presence", "objectId": "P", "lineId": "L1", "endedAt": LawWatch._iso(NOW)}]])


func test_a_law_bears_on_players_unless_it_says_citizens() -> void:
	assert_true(LawWatch.bears_on({}, false))
	assert_false(LawWatch.bears_on({}, true))
	assert_true(LawWatch.bears_on({"subjects": ["npc"]}, true))
	assert_false(LawWatch.bears_on({"subjects": ["npc"]}, false))


func test_the_plate_says_whose_vehicle_it_is() -> void:
	assert_eq(LawWatch.owner_of("kira", "kira"), "self")
	assert_eq(LawWatch.owner_of("kira", "orin"), "other")
	assert_eq(LawWatch.owner_of("", "orin"), "nobody")


func test_what_was_reported_is_kept_until_the_service_takes_it() -> void:
	_law("theft")
	LawWatch.put_right("theft", "crate")
	_answer = {"ok": false, "status": 0}
	await LawWatch.flush(_call)
	assert_eq(LawWatch._reports.size(), 1, "unreachable: kept")
	_answer = {"ok": true}
	await LawWatch.flush(_call)
	assert_eq(LawWatch._reports.size(), 0)
	assert_eq(_said[-1], ["/offences/cleared", {"act": "theft", "objectId": "crate"}])


func test_the_key_of_an_offence_is_one_the_service_takes() -> void:
	var id := VILLAGE  # as long as every id of the game
	var fact := {"act": LawWatch.PARKING, "player": id, "object": id, "village": id, "measures": {}}
	for grace: int in [0, 5]:
		var key: String = LawWatch._open(fact, {"lineId": id, "graceMinutes": grace}, NOW).body.key
		assert_lt(key.length(), 129, key)
