extends GutTest
## ARES Infra's repair missions (services ADR 0022): the health a body is reported by, who caused a blow,
## what the game server tells the universe simulator and how it reads its answer.
##
## Run with:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_infra_damages.gd -gexit

const CRATE := "res://scenes/_universe/props/containers/pallet_crate.tscn"
const LAMPPOST := "res://scenes/_universe/props/furniture/furn_lamppost_outdoor_3.4m.tscn"
const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const OBJECT := "0b6c1d52-6a39-4cf4-9a51-3f1f3c1b2a01"
const OTHER := "7f3e9a10-2d4b-4f1e-8c6a-5b9d0e1f2a03"


func before_each() -> void:
	_clear()


func after_each() -> void:
	_clear()


func _clear() -> void:
	InfraDamages._noted.clear()
	InfraDamages._culprits.clear()
	InfraDamages._repaired.clear()
	InfraDamages._gone.clear()
	InfraDamages._open.clear()


func _spawn(path: String) -> Node3D:
	var node := (load(path) as PackedScene).instantiate() as Node3D
	add_child_autofree(node)
	return node


# ── Health ───────────────────────────────────────────────────────────────────

func test_the_health_is_the_worst_zone_detachable_parts_left_out() -> void:
	var damage := VehicleDamage.new()
	assert_eq(CharpyHealth.worst(damage), 1.0, "never hit: as new")
	damage.wear("cabin", damage.zone_energy_j * 0.3)
	damage.wear("wheel_fl", damage.zone_energy_j)
	assert_eq(CharpyHealth.worst(damage), 0.0, "a torn wheel is the worst zone")
	assert_almost_eq(CharpyHealth.worst(damage, {"wheel_fl": true}), 0.7, 0.01, "left out: the cabin is")
	assert_eq(CharpyHealth.zones_to_mend(damage, {"wheel_fl": true}), 1, "the cabin still to repair")
	assert_eq(CharpyHealth.zones_to_mend(damage), 2)


func test_a_mission_opens_under_60_and_closes_at_the_wrench_s_ceiling() -> void:
	assert_eq(CharpyHealth.OPEN_BELOW, 0.6)
	assert_lt(CharpyHealth.OPEN_BELOW, CharpyHealth.REPAIRED_AT, "a gap: no flapping at the edge")
	assert_lte(CharpyHealth.REPAIRED_AT, VehicleRepair.FIELD_CEILING, "the wrench can reach it")
	var damage := VehicleDamage.new()
	damage.wear("body", damage.zone_energy_j * 0.6)
	for i in 40:
		damage.mend("body", Vector3.ZERO, VehicleRepair.HEALTH_STEP, VehicleRepair.FIELD_CEILING, 0.05, 0.3)
	assert_gte(damage.health("body"), CharpyHealth.REPAIRED_AT, "mended as far as the field goes = repaired")
	assert_eq(CharpyHealth.zones_to_mend(damage), 0)


func test_a_prop_s_health_is_its_one_zone_and_the_wrench_mends_it() -> void:
	var crate := _spawn(CRATE)
	await wait_physics_frames(1)
	var charpy := CharpyBody.of(crate)
	assert_eq(CharpyHealth.of(crate), 1.0)
	charpy.damage.wear(charpy.zone, charpy.zone_energy_j * 0.5)
	assert_lt(CharpyHealth.of(crate), CharpyHealth.OPEN_BELOW, "half its energy: under the threshold")
	assert_true(VehicleRepair.mend_target(crate, Vector3.ZERO), "the wrench mends a prop")
	assert_gt(CharpyHealth.of(crate), 0.5)
	assert_string_contains(RepairTool.readout_text(crate, Vector3.ZERO), "%", "its readout gives the health")
	assert_eq(CharpyHealth.of(autofree(Node3D.new())), 1.0, "anything Charpy does not damage is whole")


func test_a_vehicle_s_readout_counts_the_parts_left() -> void:
	var truck := _spawn(TRUCK) as Vehicle
	await wait_physics_frames(2)
	var at := Vector3(0.0, 1.5, 2.0)
	truck.damage.wear(truck.charpy_zone(-1, at), truck.damage_zone_energy_j * 0.5)
	var left := CharpyHealth.zones_to_mend(truck.damage, truck.failures.parts)
	assert_eq(left, 1)
	var line := TranslationServer.translate("%%REPAIR_ZONES_LEFT") % 1
	assert_string_contains(RepairTool.readout_text(truck, at), line, "one part still to repair")
	truck.damage.restore(truck.charpy_zone(-1, at))
	assert_false(RepairTool.readout_text(truck, at).contains(line), "none left: not said")
	assert_eq(InfraDamages.kind_of(truck), "truck")


# ── What the props are named ─────────────────────────────────────────────────

func test_each_damageable_prop_says_what_it_is() -> void:
	assert_eq(InfraDamages.kind_of(_spawn(CRATE)), "pallet")
	var lamppost := _spawn(LAMPPOST)
	assert_not_null(CharpyBody.of(lamppost), "the lamppost takes blows: the first street furniture")
	assert_eq(InfraDamages.kind_of(lamppost), "lamppost")
	var bare := Node3D.new()
	var charpy := CharpyBody.new()
	charpy.name = CharpyBody.NODE_NAME
	bare.add_child(charpy)
	assert_eq(InfraDamages.kind_of(bare), "object", "no kind set: an object")
	bare.free()


func test_every_scene_with_a_charpy_body_names_its_kind() -> void:
	var missing: Array[String] = []
	for path in _scenes_under("res://scenes/_universe/props"):
		var text := FileAccess.get_file_as_string(path)
		if text.contains("charpy_body.gd") and not text.contains("repair_kind = "):
			missing.append(path)
	assert_eq(missing, [] as Array[String], "named in the missions as 'object' otherwise: %s" % [missing])


func _scenes_under(dir: String) -> Array[String]:
	var out: Array[String] = []
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".tscn"):
			out.append(dir.path_join(file))
	for sub in DirAccess.get_directories_at(dir):
		out.append_array(_scenes_under(dir.path_join(sub)))
	return out


# ── Who caused the blow ──────────────────────────────────────────────────────

func test_a_tag_blames_its_player_for_a_while() -> void:
	var crate := Node3D.new()
	add_child_autofree(crate)
	assert_eq(CharpyBlame.recent(crate, 1000), "", "never set moving")
	CharpyBlame.note(crate, "alice", 1000)
	assert_eq(CharpyBlame.recent(crate, 1000 + CharpyBlame.FRESH_MS), "alice", "still fresh")
	assert_eq(CharpyBlame.recent(crate, 1001 + CharpyBlame.FRESH_MS), "", "too old")
	CharpyBlame.note(crate, "", 2000)
	assert_eq(CharpyBlame.recent(crate, 2000), "alice", "nobody does not wipe the tag")


func test_the_driver_comes_first_then_what_hit_then_the_body() -> void:
	var truck := _spawn(TRUCK) as Vehicle
	var crate := Node3D.new()
	var wall := Node3D.new()
	add_child_autofree(crate)
	add_child_autofree(wall)
	assert_eq(CharpyBlame.of_impact({"body": crate, "other": wall}, 0), "", "nobody: no fine")
	CharpyBlame.note(crate, "bob", 0)
	assert_eq(CharpyBlame.of_impact({"body": crate, "other": wall}, 10), "bob", "the crate bob dropped")
	CharpyBlame.note(wall, "carol", 0)
	assert_eq(CharpyBlame.of_impact({"body": crate, "other": wall}, 10), "carol", "what hit it before")
	truck.pilot_uuid = "dave"
	assert_eq(CharpyBlame.of_impact({"body": crate, "other": truck}, 10), "dave", "the truck that hit it")
	assert_eq(CharpyBlame.of_impact({"body": truck, "other": wall}, 10), "dave", "each pays for what they drive")
	assert_eq(CharpyBlame.of_impact({"body": null, "other": null}, 10), "", "no body, no blame")


# ── Who holds the mission ────────────────────────────────────────────────────

func test_the_other_holder_is_paid_the_repairer_is_not_named() -> void:
	var held := [{"playerId": "alice", "status": "active"}]
	assert_eq(RepairMission.other_holder(held, "bob"), "alice", "bob repaired alice's mission")
	assert_eq(RepairMission.other_holder(held, "alice"), "", "her own repair")
	assert_eq(RepairMission.other_holder([{"playerId": "alice", "status": "abandoned"}], "bob"), "", "nobody holds it")
	assert_eq(RepairMission.other_holder(null, "bob"), "")


# ── What the simulator is told ───────────────────────────────────────────────

func _fact(id: String, scene: String) -> Dictionary:
	return {"id": id, "kind": "crate", "position": {"x": 1.0, "y": 2.0, "z": 3.0}, "health": 0.4,
			"vehicle": false, "inUse": false, "scene": scene}


func test_the_listing_groups_by_planet_with_the_culprit() -> void:
	var calls := InfraDamages.listing([_fact(OBJECT, "Tarsis 3")], {OBJECT: "alice"},
			{OTHER: {"scene": "Nova", "playerId": "bob", "holderId": "alice", "mission": ""}},
			{"aaa": "Tarsis 3"}, ["Tarsis 3", "Sandbox"])
	assert_eq(calls.keys().size(), 3, "every planet asked, and the one a repair is on")
	var tarsis: Dictionary = calls["Tarsis 3"]
	assert_eq(tarsis.damages.size(), 1)
	assert_eq(tarsis.damages[0].culprit, "alice")
	assert_false(tarsis.damages[0].has("scene"), "the scene is the call's, not the fact's")
	assert_eq(tarsis.gone, ["aaa"])
	assert_eq(calls["Nova"].repaired, [{"id": OTHER, "playerId": "bob", "holderId": "alice"}])
	assert_eq(calls["Sandbox"].damages, [], "nothing to say: its answer still refreshes what is open")


func test_a_repair_waiting_for_its_confirmation_is_not_said_yet() -> void:
	var calls := InfraDamages.listing([], {}, {OBJECT: {"scene": "Nova", "playerId": "bob", "mission": "m1"}},
			{}, [])
	assert_false(calls.has("Nova"), "the mission's holder is paid first")


func test_the_answer_gives_the_reports_open_planet_by_planet() -> void:
	var data := {"known": 2, "open": [{"objectId": OBJECT, "damageId": "d1", "missionId": "m1"},
			{"objectId": OTHER, "damageId": "d2", "missionId": null}, {"objectId": "", "damageId": "d3"}]}
	var open := InfraDamages.open_of(data, "Nova")
	assert_eq(open.size(), 2, "a row with no object is skipped")
	assert_eq(open[OBJECT], {"damage": "d1", "mission": "m1", "scene": "Nova"})
	assert_eq(open[OTHER].mission, "", "not published yet")
	assert_eq(InfraDamages.open_of(null, "Nova"), {})
	var known := {"x": {"scene": "Tarsis 3"}, "y": {"scene": "Nova"}}
	var merged := InfraDamages.merged(known, "Nova", open)
	assert_true(merged.has("x"), "another planet's report kept")
	assert_false(merged.has("y"), "Nova's answer replaces what was known of Nova")
	assert_true(merged.has(OBJECT))


func test_only_a_passing_failure_is_tried_again() -> void:
	assert_true(InfraDamages.worth_retrying(RepairMission.NO_ANSWER))
	assert_true(InfraDamages.worth_retrying("HTTP_503"))
	assert_false(InfraDamages.worth_retrying("NOT_YOURS"))
	assert_false(InfraDamages.worth_retrying("NO_MISSION"))


func test_a_sync_sends_what_was_noted_and_keeps_what_was_not_answered() -> void:
	InfraDamages._noted[OBJECT] = _fact(OBJECT, "Nova")
	InfraDamages._culprits[OBJECT] = "alice"
	var sent: Array = []
	var down := func(method: int, path: String, body: Dictionary) -> Dictionary:
		sent.append([method, path, body])
		return {"ok": false, "error": "UNREACHABLE"}
	var none := func(_m: String, _o: String, _p: String) -> String:
		return ""
	await InfraDamages.sync(down, none, get_tree())
	assert_eq(sent.size(), 1)
	assert_eq(sent[0][0], HTTPClient.METHOD_PUT)
	assert_eq(sent[0][1], "/damages")
	assert_eq(sent[0][2].damages[0].culprit, "alice", "the culprit goes with the report's making")
	assert_true(InfraDamages.is_known(OBJECT), "no answer: told again next time")
	var up := func(_method: int, _path: String, _body: Dictionary) -> Dictionary:
		return {"ok": true, "data": {"known": 1, "open": [{"objectId": OBJECT, "damageId": "d1", "missionId": "m1"}]}}
	assert_eq(await InfraDamages.sync(up, none, get_tree()), 1)
	assert_false(InfraDamages._noted.has(OBJECT), "answered: the simulator keeps it now")
	assert_false(InfraDamages._culprits.has(OBJECT), "the culprit is said once")
	assert_eq(InfraDamages.mission_of(OBJECT), "m1")


func test_a_repair_is_confirmed_for_its_holder_then_said() -> void:
	InfraDamages._open[OBJECT] = {"damage": "d1", "mission": "m1", "scene": "Nova"}
	InfraDamages._repaired[OBJECT] = {"scene": "Nova", "playerId": "bob", "holderId": "", "mission": "m1", "tries": 0}
	var confirmed: Array = []
	var confirm := func(mission: String, object: String, player: String) -> String:
		confirmed.append([mission, object, player])
		return ""
	var sent: Array = []
	var call := func(_method: int, _path: String, body: Dictionary) -> Dictionary:
		sent.append(body)
		return {"ok": true, "data": {"known": 0, "open": []}}
	await InfraDamages.sync(call, confirm, get_tree())
	assert_eq(confirmed, [["m1", OBJECT, "bob"]], "bob holds it: the mission service pays him")
	assert_eq(sent[0].repaired, [{"id": OBJECT, "playerId": "bob"}], "then the simulator closes the report")
	assert_false(InfraDamages.is_known(OBJECT), "nothing open any more")


func test_a_refused_confirmation_still_says_the_repair() -> void:
	InfraDamages._repaired[OBJECT] = {"scene": "Nova", "playerId": "bob", "holderId": "", "mission": "m1", "tries": 0}
	var refuse := func(_m: String, _o: String, _p: String) -> String:
		return "NOT_YOURS"
	var sent: Array = []
	var call := func(_method: int, _path: String, body: Dictionary) -> Dictionary:
		sent.append(body)
		return {"ok": true, "data": {"open": []}}
	await InfraDamages.sync(call, refuse, get_tree())
	assert_eq(sent[0].repaired.size(), 1, "a refusal will not pass later: the simulator cancels the mission")
	assert_push_warning("was not confirmed")


func test_a_body_deleted_calls_its_repair_off() -> void:
	InfraDamages.note_gone(OBJECT)
	assert_eq(InfraDamages._gone, {}, "never reported: nothing to say")
	InfraDamages._open[OBJECT] = {"damage": "d1", "mission": "", "scene": "Nova"}
	InfraDamages.note_gone(OBJECT)
	assert_eq(InfraDamages._gone, {OBJECT: "Nova"})


# ── The wrench's clank ───────────────────────────────────────────────────────

func test_a_stroke_is_heard_where_the_dent_was_taken_in_a_blow_or_a_repair_is_not() -> void:
	var damage := VehicleDamage.new()
	var at := Vector3(0.0, 1.0, 2.0)
	damage.hit("cabin", 180000.0, at, Vector3.BACK)
	var before := CharpyRepairSound.snapshot(damage)
	damage.mend("cabin", at, VehicleRepair.HEALTH_STEP, VehicleRepair.FIELD_CEILING, 0.05, 0.3)
	var struck: Variant = CharpyRepairSound.stroke_at(before, damage)
	assert_true(struck is Vector3, "a stroke")
	assert_almost_eq((struck as Vector3).distance_to(at), 0.0, 0.05, "heard at the dent")
	before = CharpyRepairSound.snapshot(damage)
	damage.hit("cabin", 60000.0, at, Vector3.BACK)
	assert_null(CharpyRepairSound.stroke_at(before, damage), "a blow is no stroke")
	before = CharpyRepairSound.snapshot(damage)
	damage.restore("cabin")
	assert_null(CharpyRepairSound.stroke_at(before, damage), "a part as new is no stroke")
	before = CharpyRepairSound.snapshot(damage)
	damage.wear("bed", damage.zone_energy_j * 0.5)
	before = CharpyRepairSound.snapshot(damage)
	damage.mend("bed", Vector3(0.0, 0.0, -3.0), VehicleRepair.HEALTH_STEP, VehicleRepair.FIELD_CEILING, 0.05, 0.3)
	assert_eq(CharpyRepairSound.stroke_at(before, damage), Vector3.ZERO, "health back with no dent: at the origin")
