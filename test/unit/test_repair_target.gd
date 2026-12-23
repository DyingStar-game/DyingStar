extends GutTest
## RepairTarget: what a repair mission sends the player to fix, marked in orange on the chart while held.
##
## Playtest reports 2026-12-10 and 2026-12-18: the truck of an ARES Infra repair (a damaged body, no
## breakdown of its own) stayed white on the chart, with no marker at all.

## An ARES Infra repair as the universe simulator writes it (services, simulation/damages.rs).
func _infra_repair(machine_id: String, status: String = "pending") -> Dictionary:
	return {"type": "manual", "status": status,
		"locationTo": {"name": "F0001", "scene": "Tarsis3", "machineId": machine_id,
			"position": {"x": 1.0, "y": 2.0, "z": 3.0}},
		"payload": {"source": "universesimulator", "machineId": machine_id}}


func after_each() -> void:
	RepairTarget.set_held([])
	RepairTarget.set_located("")


func test_a_repair_names_the_body_to_fix() -> void:
	var ids: Array[String] = RepairTarget.ids_of({"id": "m"}, [_infra_repair("truck-1")])
	assert_eq(ids, ["truck-1"] as Array[String])


func test_a_repair_done_names_nothing_more() -> void:
	assert_eq(RepairTarget.ids_of({}, [_infra_repair("truck-1", "completed")]), [] as Array[String])


func test_a_mission_without_a_repair_names_nothing() -> void:
	var visit := {"type": "visit", "status": "pending",
		"locationTo": {"position": {"x": 1.0, "y": 0.0, "z": 0.0}, "radiusM": 500}}
	assert_eq(RepairTarget.ids_of({}, [visit]), [] as Array[String])


func test_the_repairs_held_are_remembered_until_the_next_list() -> void:
	RepairTarget.set_held(["truck-1"] as Array[String])
	assert_true(RepairTarget.is_held("truck-1"))
	RepairTarget.set_held([] as Array[String])
	assert_false(RepairTarget.is_held("truck-1"), "repaired or given up: no longer marked")


func test_a_located_repair_is_marked_before_it_is_accepted() -> void:
	RepairTarget.set_located("truck-1")
	assert_true(RepairTarget.is_marked("truck-1"), "Locate at a terminal: orange before accepting")
	RepairTarget.set_located("truck-2")
	assert_false(RepairTarget.is_marked("truck-1"), "another located: the first goes back")


func test_a_body_s_own_marker_turns_orange_and_back() -> void:
	var marker := MapMarker.new()
	marker.icon_tint = Color.WHITE
	marker.colour = Color(0.6, 0.6, 0.6, 0.85)
	RepairTarget.paint(marker)
	assert_eq(marker.icon_tint, MachineBreakdown.INK, "the truck's own pictogram, in orange")
	assert_true(marker.on_top)
	RepairTarget.unpaint(marker)
	assert_eq(marker.icon_tint, Color.WHITE)
	assert_eq(marker.colour, Color(0.6, 0.6, 0.6, 0.85))
	assert_false(marker.on_top)
	assert_false(marker.has_meta(RepairTarget.WAS_META))
	marker.free()


func test_a_vehicle_painted_twice_stays_orange_until_both_are_over() -> void:
	var marker := MapMarker.new()
	marker.icon_tint = Color.WHITE
	RepairTarget.paint(marker)  # the repair mission
	RepairTarget.paint(marker)  # a breakdown of its dashboard
	RepairTarget.unpaint(marker)
	assert_eq(marker.icon_tint, MachineBreakdown.INK, "one cause left: still orange")
	RepairTarget.unpaint(marker)
	assert_eq(marker.icon_tint, Color.WHITE)
	marker.free()


func test_a_broken_part_of_a_vehicle_names_the_vehicle() -> void:
	var truck := Node3D.new()
	truck.add_to_group(&"vehicle")
	truck.add_child(MapMarker.new())
	var dashboard := Node3D.new()
	truck.add_child(dashboard)
	assert_eq(RepairTarget.marked_vehicle_of(dashboard), truck, "the dashboard's breakdown paints the truck")
	var kiosk := Node3D.new()
	assert_null(RepairTarget.marked_vehicle_of(kiosk), "a machine outside any vehicle keeps its own marker")
	truck.free()
	kiosk.free()


func test_a_body_s_own_marker_is_found_and_not_the_one_hung() -> void:
	var body := Node3D.new()
	var hung := MapMarker.new()
	hung.name = RepairTarget.MARKER_NAME
	body.add_child(hung)
	assert_null(RepairTarget.own_marker(body))
	var own := MapMarker.new()
	body.add_child(own)
	assert_eq(RepairTarget.own_marker(body), own)
	body.free()


func test_nothing_loaded_is_marked_without_a_crash() -> void:
	RepairTarget.set_held(["nowhere"] as Array[String])
	RepairTarget.mark(get_tree())
	assert_null(RepairTarget.damaged_body(get_tree(), "nowhere"))
