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
