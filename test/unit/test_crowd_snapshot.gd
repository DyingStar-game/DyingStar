extends GutTest

## CrowdSnapshot / VillageCrowds: every machine that holds the same snapshot draws the same crowd, and the server
## keeps the snapshot the clients are given.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_snapshot.gd

const VILLAGE := "0f2f6a1e-8c0a-4c43-9d0e-2a3a8f8f0001"
const PLACES: Array = [
	{ "kind": "home", "pos": Vector3(0, 0, 0) },
	{ "kind": "home", "pos": Vector3(10, 0, 0) },
	{ "kind": "work", "pos": Vector3(100, 0, 0) },
	{ "kind": "leisure", "pos": Vector3(50, 0, 50) },
]


func _facts(crowd: int, revision: int) -> Dictionary:
	return { "villageId": VILLAGE, "identitySeed": "42:" + VILLAGE, "crowd": crowd, "revision": revision, "total": crowd + 10 }


func test_the_snapshot_reads_the_simulator_facts() -> void:
	var s := CrowdSnapshot.from_facts(_facts(240, 7))
	assert_not_null(s)
	assert_eq([s.village_id, s.identity_seed, s.size, s.revision], [VILLAGE, "42:" + VILLAGE, 240, 7])


func test_what_is_not_the_facts_is_refused() -> void:
	assert_null(CrowdSnapshot.from_facts(null))
	assert_null(CrowdSnapshot.from_facts("x"))
	assert_null(CrowdSnapshot.from_facts({ "villageId": VILLAGE }))
	assert_null(CrowdSnapshot.from_facts(_facts(-1, 0)))
	assert_null(CrowdSnapshot.from_facts({ "villageId": VILLAGE, "identitySeed": "", "crowd": 5, "revision": 0 }))


func test_two_machines_with_the_same_snapshot_draw_the_same_crowd() -> void:
	# The server reads the service and replicates a dictionary; the client rebuilds the snapshot from it.
	var server := CrowdSnapshot.from_facts(_facts(300, 7))
	var client := CrowdSnapshot.from_dict(server.to_dict())
	assert_true(server.same_as(client))
	for citizen in 300:
		for hour in [0.0, 6.5, 8.2, 12.0, 17.6, 21.9]:
			assert_eq(server.plan(citizen, hour, PLACES), client.plan(citizen, hour, PLACES))


func test_a_client_gets_only_the_seed_and_the_size_and_draws_the_same_crowd() -> void:
	var server := CrowdSnapshot.from_facts(_facts(300, 7))
	var wire := server.to_wire()
	assert_eq(wire.keys(), [CrowdSnapshot.PROP_SEED, CrowdSnapshot.PROP_SIZE, CrowdSnapshot.PROP_CAP, CrowdSnapshot.PROP_RULES],
			"four properties, no revision")
	var client := CrowdSnapshot.from_wire(VILLAGE, wire)
	assert_false(client.differs_from_wire(wire))
	for citizen in 300:
		assert_eq(server.plan(citizen, 9.5, PLACES), client.plan(citizen, 9.5, PLACES))
	# A later step with the same crowd says nothing new; a new size does.
	assert_false(client.differs_from_wire(CrowdSnapshot.from_facts(_facts(300, 8)).to_wire()))
	assert_true(client.differs_from_wire(CrowdSnapshot.from_facts(_facts(400, 9)).to_wire()))


func test_when_the_size_changes_only_the_tail_comes_or_goes() -> void:
	var small := CrowdSnapshot.from_facts(_facts(100, 7))
	var large := CrowdSnapshot.from_facts(_facts(140, 8))
	for citizen in 100:
		assert_eq(small.plan(citizen, 9.0, PLACES), large.plan(citizen, 9.0, PLACES), "citizen %d kept its life" % citizen)


func test_a_number_the_crowd_does_not_have_is_nobody() -> void:
	var s := CrowdSnapshot.from_facts(_facts(10, 1))
	assert_eq(s.plan(10, 9.0, PLACES)["pos"], Vector3.ZERO)
	assert_eq(s.plan(-1, 9.0, PLACES)["pos"], Vector3.ZERO)


func test_another_village_or_seed_is_another_crowd() -> void:
	var a := CrowdSnapshot.from_facts(_facts(50, 1))
	var other_facts := _facts(50, 1)
	other_facts["identitySeed"] = "43:" + VILLAGE
	var b := CrowdSnapshot.from_facts(other_facts)
	assert_false(a.same_as(b))
	var differs := false
	for citizen in 50:
		differs = differs or a.plan(citizen, 12.0, PLACES) != b.plan(citizen, 12.0, PLACES)
	assert_true(differs, "a new seed draws other citizens")


func test_the_server_keeps_the_latest_step_and_never_goes_back() -> void:
	var now := CrowdSnapshot.from_facts(_facts(100, 5))
	assert_true(VillageCrowds.taken(null, now))
	assert_true(VillageCrowds.taken(now, CrowdSnapshot.from_facts(_facts(100, 6))))
	assert_true(VillageCrowds.taken(now, CrowdSnapshot.from_facts(_facts(300, 5))), "same step, other figures: a village started over")
	assert_false(VillageCrowds.taken(now, CrowdSnapshot.from_facts(_facts(90, 4))), "a late answer is not taken back")


func test_a_village_started_over_at_the_same_step_is_taken_and_told_once() -> void:
	VillageCrowds.clear()
	var answers := { "n": 0 }
	var call := func(_method: int, _path: String, _body: Dictionary) -> Dictionary:
		answers["n"] += 1
		var size: int = 100 if answers["n"] == 1 else 300
		return { "ok": true, "data": _facts(size, 0) }
	assert_eq(await VillageCrowds.sync(call, [VILLAGE]), [VILLAGE])
	assert_eq(await VillageCrowds.sync(call, [VILLAGE]), [VILLAGE], "same step, another size: told")
	assert_eq(VillageCrowds.of(VILLAGE).size, 300)
	assert_eq(await VillageCrowds.sync(call, [VILLAGE]), [] as Array[String], "same figures: nothing to tell")
	VillageCrowds.clear()


func test_sync_reads_the_service_and_keeps_what_it_had_when_it_does_not_answer() -> void:
	VillageCrowds.clear()
	var answers := { "n": 0 }
	var call := func(_method: int, _path: String, _body: Dictionary) -> Dictionary:
		answers["n"] += 1
		if answers["n"] == 1:
			return { "ok": true, "data": _facts(100, 5) }
		if answers["n"] == 2:
			return { "ok": false, "error": "down" }
		return { "ok": true, "data": _facts(120, 6) }
	var first: Array[String] = await VillageCrowds.sync(call, [VILLAGE])
	assert_eq(first, [VILLAGE])
	assert_eq(VillageCrowds.of(VILLAGE).size, 100)
	var down: Array[String] = await VillageCrowds.sync(call, [VILLAGE])
	assert_eq(down, [] as Array[String], "the simulator did not answer")
	assert_eq(VillageCrowds.of(VILLAGE).size, 100, "the crowd it had is kept")
	var later: Array[String] = await VillageCrowds.sync(call, [VILLAGE])
	assert_eq(later, [VILLAGE])
	assert_eq([VillageCrowds.of(VILLAGE).size, VillageCrowds.of(VILLAGE).revision], [120, 6])
	VillageCrowds.clear()


func test_the_village_definition_replicates_the_crowd_properties_on_both_sides() -> void:
	# The game's definition and Horizon's copy name the same properties, or the crowd never leaves the server.
	var def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/poi_village_def.json"))
	var named: Array = []
	for channel: Dictionary in def["channels"]:
		named.append_array(channel["properties"])
	assert_true(named.has(CrowdSnapshot.PROP_SEED), "crowd_seed is replicated")
	assert_true(named.has(CrowdSnapshot.PROP_SIZE), "crowd_size is replicated")
	assert_true(named.has(CrowdSnapshot.PROP_CAP), "crowd_cap is replicated")


func test_the_villages_a_server_holds_are_the_ones_it_asks_for() -> void:
	assert_eq(VillageCrowds.uuids_of([]), [] as Array[String])
	assert_eq(VillageCrowds.uuids_of([null, Node.new()]), [] as Array[String], "a node with no network identity is skipped")


func test_the_forced_tiers_are_read_from_name_size_pairs() -> void:
	assert_eq(VillageCrowds.parse_forced("M0001=5000,F0001=300"), { "M0001": 5000, "F0001": 300 })
	assert_eq(VillageCrowds.parse_forced(" M0001 = 12 "), { "M0001": 12 })
	assert_eq(VillageCrowds.parse_forced(""), {})
	assert_eq(VillageCrowds.parse_forced("M0001,=5,A=x,B=-1,C=1=2"), {}, "not a name and a size >= 0: left out")


func test_the_simulators_display_budget_travels_with_the_crowd() -> void:
	var facts := _facts(5000, 3)
	facts["drawCap"] = 900
	var server := CrowdSnapshot.from_facts(facts)
	assert_eq(server.draw_cap, 900)
	var client := CrowdSnapshot.from_wire(VILLAGE, server.to_wire())
	assert_eq(client.draw_cap, 900)
	assert_false(client.differs_from_wire(server.to_wire()))
	var raised := _facts(5000, 4)
	raised["drawCap"] = 1500
	assert_true(client.differs_from_wire(CrowdSnapshot.from_facts(raised).to_wire()), "a new budget is told like a new size")
	assert_eq(CrowdSnapshot.from_facts(_facts(10, 1)).draw_cap, 0, "no budget given: the client's default")
	assert_false(CrowdSnapshot.from_facts(facts).same_as(CrowdSnapshot.from_facts(raised)))


func test_the_drawn_count_is_the_budget_else_the_default_never_more_than_the_crowd() -> void:
	assert_eq(CrowdSnapshot.from_facts(_facts(5000, 1)).drawn(), CrowdSnapshot.DEFAULT_DRAW_CAP)
	var capped := _facts(5000, 1)
	capped["drawCap"] = 900
	assert_eq(CrowdSnapshot.from_facts(capped).drawn(), 900)
	assert_eq(CrowdSnapshot.from_facts(_facts(40, 1)).drawn(), 40, "a small crowd is all drawn")


func test_the_hour_of_the_crowd_is_the_shared_clock() -> void:
	assert_eq(CrowdPlan.hour_at(0.0), 0.0)
	assert_almost_eq(CrowdPlan.hour_at(CrowdPlan.DAY_LENGTH_S * 0.5), 12.0, 0.0001)
	assert_almost_eq(CrowdPlan.hour_at(CrowdPlan.DAY_LENGTH_S * 3.25), 6.0, 0.0001, "the day repeats")
