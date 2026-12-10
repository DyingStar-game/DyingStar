extends GutTest

## A crate kept for a transport, or taken for it, says MISSION on its plate until it is delivered, and the
## crates on their way count for the mission: no other crate is kept for what they already carry
## (playtest 2026-11-09: taking a crate added one on another shelf of the pickup board).
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_mission_crates.gd


const CRATE_DOUBLE := preload("res://test/unit/fixtures/content_holder.gd")


func _crushed() -> Dictionary:
	return CrateContent.crushed("gold", 0.02, 0.04, 108.0, "kira", "kira")


func test_a_kept_or_carried_crate_names_its_mission() -> void:
	var kept := _crushed()
	kept["reserved_for"] = {"mission": "m1", "title": "Transport", "name": "orin", "ids": ["o"]}
	assert_eq(CrateContent.mission_of(kept), {"id": "m1", "title": "Transport", "name": "orin", "ids": ["o"]},
			"the players too: a crate put back is kept for them again")
	var carried := _crushed()
	carried["for_mission"] = {"id": "m2", "title": "Haul", "name": "kira"}
	assert_eq(str(CrateContent.mission_of(carried)["id"]), "m2")
	assert_eq(CrateContent.mission_of(_crushed()), {}, "a crate of nobody's mission")


func test_the_plate_of_a_mission_crate_says_mission_and_still_fits() -> void:
	var content := _crushed()
	content["for_mission"] = {"id": "m1", "title": "Transport 90 kg Gold ingots", "name": "orin"}
	var plate := CratePlate.build_layout(content)
	add_child_autofree(plate)
	var texts := Array(plate.texts())
	assert_true(texts.has(TranslationServer.translate("%%PLATE_MISSION")), "the band, translated")
	assert_true(texts.has("Transport 90 kg Gold ingots"), "its title")
	assert_true(texts.any(func(s: String) -> bool: return s.ends_with("orin")), "whose load")
	assert_lte(plate.content_height(), float(CratePlate.PX), "still on the plate")


func test_a_mission_with_crates_on_their_way_keeps_no_more_for_them() -> void:
	var need := {"depot": "", "good": "ore.gold", "kg": TransportReservations.counted_kg(_crushed()), "name": "orin",
			"ids": ["o"], "title": "T"}
	var crate := _shelved_crate()
	TransportReservations.apply(crate.get_parent().get_parent(), {"m1": need}, {"m1": true})
	assert_true((crate.get("content") as Dictionary).get("reserved_for") is Dictionary, "nothing on its way: kept")
	crate = _shelved_crate()
	TransportReservations.apply(crate.get_parent().get_parent(), {"m1": need}, {"m1": true}, {"m1": need["kg"]})
	assert_false((crate.get("content") as Dictionary).has("reserved_for"), "covered by what is on its way")


func test_a_mission_the_shelves_cannot_cover_is_said_short() -> void:
	# 80 kg asked, one crate on the shelves: its players found too few crates and nothing said why (playtest
	# 2026-12-09).
	var one := TransportReservations.counted_kg(_crushed())
	var need := {"depot": "", "good": "ore.gold", "kg": one + 50.0, "name": "orin", "ids": ["o"], "title": "T"}
	var crate := _shelved_crate()
	TransportReservations.apply(crate.get_parent().get_parent(), {"short-m": need}, {"short-m": true})
	assert_true((crate.get("content") as Dictionary).get("reserved_for") is Dictionary, "the one crate is kept")
	assert_almost_eq(float(TransportReservations._short_said.get("short-m", 0.0)), 50.0, 0.01, "50 kg short, said")
	TransportReservations.apply(crate.get_parent().get_parent(), {"short-m": need}, {"short-m": true}, {"short-m": 50.0})
	assert_false(TransportReservations._short_said.has("short-m"), "covered once the rest is on its way")


func test_a_crate_counts_its_units_whatever_its_ore_weighs_now() -> void:
	# Filled when the rocks weighed five times less: 12 units, an ore volume worth 60 kg today. It counted 60
	# and two of them covered an 80 kg delivery (playtest 2026-12-09).
	var old := _crushed()
	old["units"] = 12
	assert_gt(CrateContent.metal_kg(old), 12.0, "the fixture's ore is worth more than its units")
	assert_eq(TransportReservations.counted_kg(old), 12.0, "counted as the mission counts it")
	assert_eq(TransportReservations.counted_kg(null), 0.0)


## A crate shelved in a depot of its own (no PropSync: the depot's uuid and the crate's mark are both "").
func _shelved_crate() -> Node:
	var depot := Node3D.new()
	add_child_autofree(depot)
	var shelf := Shelf.new()
	depot.add_child(shelf)
	var crate := Node3D.new()
	crate.set_script(CRATE_DOUBLE)
	var content := _crushed()
	content["delivered_to"] = ""
	crate.set("content", content)
	shelf.add_child(crate)
	return crate


func test_the_buffer_rack_is_named_and_kept_last() -> void:
	var depot := Node3D.new()
	add_child_autofree(depot)
	var crates: Array = []
	for shelf_name: String in ["shelf_cargo_temp_zone", "shelf_cargo_row1_1"]:
		var shelf := Shelf.new()
		shelf.name = shelf_name
		depot.add_child(shelf)
		var crate := Node3D.new()
		crate.set_script(CRATE_DOUBLE)
		var content := _crushed()
		content["delivered_to"] = ""
		crate.set("content", content)
		shelf.add_child(crate)
		crates.append(crate)
	var ordered := TransportReservations.crates_of(depot)
	assert_eq(ordered[0], crates[1], "an aisle's crate first")
	assert_eq(ordered[1], crates[0], "the buffer rack's last")
	assert_eq(PickupBoard.shelf_name(crates[0].get_parent()), TranslationServer.translate("%%DEPOT_BUFFER"),
			"the board names the buffer rack")


func test_a_missions_ore_gives_a_missions_ingots() -> void:
	var crate_m3: float = CrateContent.crate_volume()
	var ore := _crushed()
	ore["ore_m3"] = crate_m3
	ore["for_mission"] = {"id": "m1", "title": "Haul", "name": "kira", "ids": ["k"]}
	var own := _crushed()
	own["ore_m3"] = crate_m3
	var stock: Dictionary = {}
	Refinery.add_to_stock(stock, ore)
	Refinery.add_to_stock(stock, own)
	var ingots := Refinery.take_crate(stock, crate_m3)
	assert_eq(str(CrateContent.mission_of(ingots).get("id", "")), "m1", "the mark goes through the refinery")
	assert_eq(CrateContent.mission_of(Refinery.take_crate(stock, crate_m3)), {},
			"the player's own ore, fed into the same stock: not the mission's")
	assert_true(stock.is_empty(), "nothing left")
	assert_eq(CrateContent.mission_of(CrateContent.refined(_crushed())), {}, "no mission in: none out")


func test_a_missions_plate_is_drawn_from_farther() -> void:
	var content := _crushed()
	assert_eq(CratePlate.render_range(content), CratePlate.RENDER_RANGE_M)
	content["for_mission"] = {"id": "m1"}
	assert_eq(CratePlate.render_range(content), CratePlate.MISSION_RENDER_RANGE_M)


class FakePlayer:
	extends Node
	var is_npc := false
	var client_uuid := ""


## The refresh waits on the mission service once per player: it takes their uuids first and keeps no
## player node across those awaits -- a player who quit meanwhile was freed, and reading it crashed the
## server (preprod 2026-12-09). NPCs and players not yet known to the services are left out.
func test_the_refresh_reads_the_players_uuids_before_waiting() -> void:
	var players: Array[Node] = []
	for spec: Array in [["human-1", false], ["", false], ["npc-1", true], ["human-2", false]]:
		var p := FakePlayer.new()
		p.client_uuid = spec[0]
		p.is_npc = spec[1]
		p.add_to_group("player")
		add_child_autofree(p)
		players.append(p)
	var ids := TransportReservations._live_player_ids(get_tree())
	assert_eq(ids, ["human-1", "human-2"] as Array[String])
	players[0].free()
	assert_eq(ids, ["human-1", "human-2"] as Array[String], "plain strings: nothing points at a freed player")


func _row(mission: String, status: String) -> Dictionary:
	return {"assignment": {"missionId": mission, "status": status}}


## Two partners here, one of whom left the mission: whoever is read first, it is still held. The first row
## seen of a mission used to decide, and a partner gone hid the one still holding it.
func test_a_mission_one_partner_left_is_still_held_by_the_other() -> void:
	for order: Array in [["abandoned", "active"], ["active", "abandoned"]]:
		var held: Dictionary = {}
		var dropped: Dictionary = {}
		TransportReservations.note_rows([_row("m1", order[0])], held, dropped)
		TransportReservations.note_rows([_row("m1", order[1]), _row("m2", "completed")], held, dropped)
		assert_true(held.has("m1"), "held, read %s first" % order[0])
		assert_eq(TransportReservations.released(held, dropped, true), {"m2": true}, "only the one nobody holds")


## A player's list that could not be read says nothing: the one still holding a mission may be them.
func test_nothing_is_released_when_a_list_could_not_be_read() -> void:
	assert_eq(TransportReservations.released({}, {"m1": true}, false), {})


## A mission the services could not be read about is in neither `wanted` nor `checked`: its crates keep
## their marks, on the shelf and on their way. One failed request used to lift them all.
func test_a_mission_not_read_keeps_its_marks() -> void:
	var crate := _shelved_crate()
	var need := {"depot": "", "good": "ore.gold", "kg": CrateContent.metal_kg(_crushed()), "name": "orin",
			"ids": ["o"], "title": "T"}
	var depot := crate.get_parent().get_parent()
	TransportReservations.apply(depot, {"m1": need}, {"m1": true})
	assert_true((crate.get("content") as Dictionary).get("reserved_for") is Dictionary, "kept")
	TransportReservations.apply(depot, {}, {})
	assert_true((crate.get("content") as Dictionary).get("reserved_for") is Dictionary, "not read: still kept")
	TransportReservations.apply(depot, {}, {"m1": true})
	assert_false((crate.get("content") as Dictionary).has("reserved_for"), "known to be over: lifted")


## A partner who joins the mission after its crates were kept may take them: the mark follows who holds
## the mission now.
func test_a_kept_crate_follows_who_holds_the_mission() -> void:
	var crate := _shelved_crate()
	var need := {"depot": "", "good": "ore.gold", "kg": CrateContent.metal_kg(_crushed()), "name": "orin",
			"ids": ["o"], "title": "T"}
	var depot := crate.get_parent().get_parent()
	TransportReservations.apply(depot, {"m1": need}, {"m1": true})
	need["ids"] = ["o", "k"]
	TransportReservations.apply(depot, {"m1": need}, {"m1": true})
	assert_eq(((crate.get("content") as Dictionary)["reserved_for"] as Dictionary)["ids"], ["o", "k"])


class RefineryDouble:
	extends Node
	var stock: Dictionary = {}

	func mission_stock() -> Dictionary:
		return stock


## The mission's ore inside a refinery is on its way too: in no crate between the ore going in and the
## ingots coming out, it left the need uncovered and more crates were kept at the source.
func test_the_ore_in_a_refinery_is_on_its_way() -> void:
	var refinery: RefineryDouble = autofree(RefineryDouble.new())
	refinery.stock = {"id": "m1", "kg": 40.0}
	var idle: RefineryDouble = autofree(RefineryDouble.new())
	assert_eq(TransportReservations.on_their_way({"m1": {}}, {}, [refinery, idle]), {"m1": 40.0})
	assert_eq(TransportReservations.on_their_way({}, {}, [refinery]), {}, "a mission nobody needs: not counted")


func test_a_refinery_says_what_it_holds_of_a_mission() -> void:
	var stock: Dictionary = {}
	var ore := _crushed()
	ore["for_mission"] = {"id": "m1", "title": "Haul", "name": "kira", "ids": ["k"]}
	Refinery.add_to_stock(stock, ore)
	Refinery.add_to_stock(stock, _crushed())  # the player's own ore on top: not the mission's
	var held := Refinery.mission_stock_of(stock)
	assert_eq(held["id"], "m1")
	assert_almost_eq(float(held["kg"]), CrateContent.metal_kg(ore), 0.001)
	assert_eq(Refinery.mission_stock_of({}), {})
