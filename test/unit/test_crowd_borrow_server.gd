extends GutTest
## CrowdBorrowServer: a lent citizen stays for as long as somebody speaks.

const CROWD_BORROW_SERVER := preload("res://server/crowd_borrow_server.gd")


class Body extends Node3D:
	var client_uuid := ""
	var lines_said := 0
	var is_npc := false
	var player_display_name := ""
	var npc_go_to_position: Variant = null
	var npc_face_position: Variant = null
	func server_teleport_to(to: Node, local: Vector3) -> void:
		reparent(to)
		position = local


class Village extends Node3D:
	var alarm := "off"
	var held := ""
	func server_set_crowd_held(wire: String, _again: bool = false) -> void:
		held = wire


## The citizen's place of the plan is given.
class Lender extends "res://server/crowd_borrow_server.gd":
	var place := Vector3.ZERO
	func _home(_village_id: String, _citizen: int) -> Dictionary:
		return { "local": place, "world": place }


func test_a_line_of_either_side_counts_and_silence_does_not() -> void:
	var server: Node = autofree(CROWD_BORROW_SERVER.new())
	var npc: Body = autofree(Body.new())
	var player: Body = autofree(Body.new())
	player.client_uuid = "p"
	server.body_of = func(uuid: String) -> Node3D: return player if uuid == "p" else null
	var before: int = server._lines_said(npc, ["p", "gone"])
	assert_eq(server._lines_said(npc, ["p", "gone"]), before)
	player.lines_said += 1
	assert_eq(server._lines_said(npc, ["p", "gone"]), before + 1)
	npc.lines_said += 1
	assert_eq(server._lines_said(npc, ["p", "gone"]), before + 2)


func test_the_player_script_counts_its_lines() -> void:
	var names := (load("res://scenes/player/player.gd") as Script).get_script_property_list().map(
			func(p: Dictionary) -> String: return p["name"])
	assert_has(names, "lines_said", "read by name on the bodies: a missing one would read as silence")


func test_the_parleur_arrives_the_way_the_citizen_faced_then_turns_to_the_player() -> void:
	var village: Node3D = add_child_autofree(Node3D.new())
	village.rotation.y = 0.7
	var npc: Body = Body.new()
	add_child_autofree(npc)
	var server: Node = autofree(CROWD_BORROW_SERVER.new())
	server._stand(npc, village, Vector3(1, 0, 2), PI / 2.0, Vector3(5, 0, 2))
	assert_eq(npc.position, Vector3(1, 0, 2))
	var front := village.global_basis.inverse() * -npc.global_basis.z
	assert_almost_eq(front, Vector3(1, 0, 0), Vector3.ONE * 0.001, "a quarter turn from +Z")
	assert_eq(npc.npc_face_position, Vector3(5, 0, 2))


func test_a_parleur_back_before_its_old_body_is_gone_is_still_one() -> void:
	var home: Node3D = add_child_autofree(Node3D.new())
	var old := Body.new()
	old.name = "Parleur A"
	home.add_child(old)
	old.queue_free()
	var back := Body.new()
	back.name = "Parleur A"
	back.player_display_name = "Parleur A"
	back.client_uuid = "a"
	back.is_npc = true
	home.add_child(back)
	assert_false(str(back.name).begins_with("Parleur"), "Godot renamed the node")
	var server: Node = autofree(CROWD_BORROW_SERVER.new())
	server.bodies = func() -> Array: return [back]
	server._sync_parleurs()
	assert_eq(server._table.parleur_count(), 1)


func test_the_day_of_a_citizen_is_the_plans() -> void:
	var places := [{ "kind": "home", "pos": Vector3(1, 0, 2) }, { "kind": "work", "pos": Vector3(40, 0, 2) }]
	var plan := CrowdPlan.profile(77, 5, places)
	var day: Dictionary = CROWD_BORROW_SERVER.day_of(plan)
	assert_eq(day["h"], [1.0, 0.0, 2.0])
	assert_almost_eq(Vector3(day["w"][0], day["w"][1], day["w"][2]).distance_to(Vector3(40, 0, 2)), 0.0, 13.0)
	assert_almost_eq(float(day["t"][2]) - float(day["t"][0]), 16.0, 0.02, "from six to ten")
	assert_eq(CROWD_BORROW_SERVER.day_of(CrowdPlan.profile(77, 5, [])), {})


func test_the_nearest_parleur_is_lent_first() -> void:
	var server: Node = autofree(CROWD_BORROW_SERVER.new())
	var near: Body = add_child_autofree(Body.new())
	var far: Body = add_child_autofree(Body.new())
	near.client_uuid = "z-near"
	far.client_uuid = "a-far"
	far.position = Vector3(900, 0, 0)
	for b: Body in [near, far]:
		b.is_npc = true
		b.player_display_name = "Parleur"
	server.bodies = func() -> Array: return [far, near]
	server.body_of = func(uuid: String) -> Node3D: return near if uuid == "z-near" else far
	server._sync_parleurs()
	var order: Array = server._nearest_first(Vector3.ZERO)
	assert_eq(order, ["z-near", "a-far"])
	assert_eq(server._table.request("p", "v", 3, 0.0, order)["npc"], "z-near")
	assert_eq(server._table.request("q", "v", 4, 0.0, order)["npc"], "a-far")


func test_a_settled_citizen_is_held_until_their_body_leaves() -> void:
	var server: Node = add_child_autofree(CROWD_BORROW_SERVER.new())
	var npc: Body = add_child_autofree(Body.new())
	server.body_of = func(uuid: String) -> Node3D: return npc if uuid == "n" else null
	server.bodies = func() -> Array: return [npc]
	server._table.add_parleur("a")
	server._table.request("p", "v", 9, 0.0)
	server._settled["n"] = { "village": "v", "citizen": 3, "body": npc.get_instance_id() }
	server._settled["gone"] = { "village": "v", "citizen": 5, "body": 1 }
	server._sync_settled()
	assert_eq(Array(server._held("v")), [3, 9], "the one whose body left is of the crowd again")
	assert_eq(Array(server._held("w")), [])


## Its client restarted in the middle of a talk: the citizen stayed hidden until the next talk in the village.
func test_a_citizen_shows_again_when_their_parleur_leaves() -> void:
	var village: Village = add_child_autofree(Village.new())
	village.add_to_group(CrowdBorrowServer.POI_VILLAGES.GROUP)
	var sync := PropSync.new()
	sync.name = "PropSync"
	sync.uuid = "v"
	village.add_child(sync)
	var npc: Body = add_child_autofree(Body.new())
	npc.client_uuid = "a"
	npc.is_npc = true
	npc.player_display_name = "Parleur A"
	var here: Array = [npc]
	var server: Node = add_child_autofree(CROWD_BORROW_SERVER.new())
	server.bodies = func() -> Array: return here
	server._sync_parleurs()
	server._table.request("p", "v", 9, 0.0)
	server._hold(village, "v")
	assert_eq(village.held, "9")
	here.clear()
	server._sync_parleurs()
	assert_eq(village.held, "", "nobody stands for them any more")


func test_nobody_becomes_an_npc_under_a_players_eyes() -> void:
	var server: Node = autofree(CROWD_BORROW_SERVER.new())
	var player: Body = add_child_autofree(Body.new())
	server.bodies = func() -> Array: return [player]
	assert_true(server._is_watched(Vector3(5, 0, 0)))
	assert_false(server._is_watched(Vector3(500, 0, 0)))
	player.is_npc = true
	assert_false(server._is_watched(Vector3(5, 0, 0)), "an NPC sees nothing")


func test_it_walks_back_and_is_exchanged_there_or_out_of_sight() -> void:
	var server := Lender.new()
	autofree(server)
	var npc: Body = Body.new()
	npc.client_uuid = "n"
	npc.is_npc = true
	var player: Body = Body.new()
	player.client_uuid = "p"
	var ground: Node3D = add_child_autofree(Node3D.new())
	ground.add_child(npc)
	ground.add_child(player)
	server.bodies = func() -> Array: return [npc, player]
	server._table.add_parleur("n")
	server._table.request("p", "v", 3, 0.0)
	server.place = Vector3(20, 0, 0)
	player.position = Vector3(-10, 0, 0)
	assert_false(server._unseen("v", 3), "the player would see it")
	server._walk_back("n")
	assert_eq(npc.npc_go_to_position, Vector3(20, 0, 0))
	server.place = Vector3(23, 0, 0)
	server._walk_back("n")
	assert_eq(npc.npc_go_to_position, Vector3(23, 0, 0), "the citizen walks too")
	server._stop_walk(npc)
	assert_null(npc.npc_go_to_position, "spoken to on its way")
	npc.position = Vector3(22.6, 0, 0)
	assert_true(server._unseen("v", 3), "one is where the other is")
	npc.position = Vector3.ZERO
	player.position = Vector3(-200, 0, 0)
	assert_true(server._unseen("v", 3), "nobody near")


func test_an_npc_moved_to_another_frame_still_turns_to_the_same_place() -> void:
	var village: Node3D = add_child_autofree(Node3D.new())
	village.transform = Transform3D(Basis(Vector3.UP, 1.2), Vector3(40, 0, 7))
	var planet: Node3D = add_child_autofree(Node3D.new())
	planet.transform = Transform3D(Basis(Vector3.UP, -0.5), Vector3(-10, 3, 0))
	var turned: Vector3 = Player.same_place(Vector3(5, 0, 2), village, planet)
	assert_almost_eq(planet.to_global(turned), village.to_global(Vector3(5, 0, 2)), Vector3.ONE * 0.001)
	assert_null(Player.same_place(null, village, planet), "nothing to turn to")


func test_the_executives_of_a_village_head_the_companies_that_sit_there() -> void:
	var places := CrowdPlaces.of_scene("scenes/_universe/structures/urban/villages/ares_village_mining.tscn")
	var snapshot := CrowdSnapshot.from_facts({ "villageId": "v", "identitySeed": "heads", "crowd": 2000, "revision": 1,
			"heads": [{ "corporationId": "a", "name": "ARES Mining", "title": "Généralissime" }, { "corporationId": "b", "name": "ARES Energy" }],
			"officers": [{ "entityId": "s", "name": "M0001", "title": "Greffier" }], "workIsShort": true })
	assert_true(snapshot.work_is_short)
	var holders := CROWD_BORROW_SERVER.heads_among(snapshot, places)
	assert_eq(holders.size(), 3, "two companies, then the village's office")
	assert_ne(holders[0], holders[1], "each their own")
	for c in holders:
		assert_true(CROWD_BORROW_SERVER._is(CrowdStatus.EXECUTIVE, snapshot, c, places))
	var clerk := CROWD_BORROW_SERVER._person(snapshot, holders[2], places)
	assert_eq(clerk["c"], holders[2])
	assert_true(clerk["g"] in ["f", "m"] and clerk["k"] != "", "named and found by the others")
	snapshot.heads.clear()
	assert_eq(CROWD_BORROW_SERVER.heads_among(snapshot, places).size(), 0)


func test_a_convoy_is_news_to_all_and_more_to_those_it_moves() -> void:
	var s := CrowdSnapshot.new()
	s.day_s = 90000.0
	s.rules.convoy_at = 1800050000.0
	s.rules.convoy_share = 0.04
	s.convoy_talk_to = 1800400000.0
	s._movers = { 3: null, 4: null }
	s.rules.kept = { 4: 4 }
	var told := func(at: float) -> Array:
		s.set_time(at, at)
		return [3, 4, 5].map(func(c: int) -> Dictionary: return CROWD_BORROW_SERVER.convoy_of(s, c))
	assert_eq(told.call(1799900000.0), [{ "z": true }, {}, {}])
	assert_eq(told.call(1800200000.0), [{ "y": true, "a": true }, { "y": true }, { "y": true }])
	assert_eq(told.call(1800400001.0), [{}, {}, {}])
