extends GutTest

## The crowd over the streets of a real village: what the made-up streets of the other tests do not show.
const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const SEED := 4242


func test_nobody_jumps_along_the_streets_of_a_real_village() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var step := 1.0 / 3750.0  # a second of a 90 000 s day
	var worst := 0.0
	var jumps := 0
	for citizen in 14:
		var p := CrowdPlan.profile(SEED, citizen, places, routes, 90000.0)
		var before := CrowdPlan.at(p, 0.0)
		var h := 0.0
		while h < 24.0:
			h += step
			var now := CrowdPlan.at(p, h)
			if not before["hidden"] and not now["hidden"]:
				var moved: float = (now["pos"] as Vector3).distance_to(before["pos"])
				if moved > 4.0:
					jumps += 1
					if jumps < 6:
						gut.p("citizen %d hour %.3f moved %.1f m, %s -> %s" % [citizen, h, moved, before["activity"], now["activity"]])
				worst = maxf(worst, moved)
			before = now
	assert_eq(jumps, 0, "worst step in a second: %.1f m" % worst)


func test_the_evening_groups_stand_clear_of_walls_and_machines() -> void:
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	assert_false(routes.floors.is_empty(), "the slabs of the buildings are read")
	var clear := 0
	for corner in CrowdPlan.CORNERS:
		var node := routes.node_at(CrowdPlan._corner_node(SEED, corner, routes), 0.0)
		if routes.floors.is_free(node + CrowdPlan._corner_middle(SEED, corner, routes), CrowdPlan.GROUP_RADIUS_M):
			clear += 1
	gut.p("%d of %d clear" % [clear, CrowdPlan.CORNERS])
	assert_gte(clear, int(CrowdPlan.CORNERS * 0.95))
