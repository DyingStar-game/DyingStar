extends GutTest
## The handrails a hand rests on (Handrails), and those of the vehicle lift, told by its railings' layouts.

const LIFT := "res://scenes/_universe/structures/industrial/vehicle_lift/"


func before_each() -> void:
	Handrails._rails.clear()


func after_each() -> void:
	Handrails._rails.clear()


func test_lengths_in_a_row_are_one_rail() -> void:
	var up := Vector3(0.0, 0.9, 0.0)
	var got: Array = Handrails.joined([[up, up + Vector3(0.7, 0, 0)], [up + Vector3(0.7, 0, 0), up + Vector3(1.4, 0, 0)],
			[up + Vector3(1.4, 0, 0), up + Vector3(1.9, 0, 0.5)], [up + Vector3(-0.7, 0, 3), up + Vector3(0.0, 0, 3)]])
	assert_eq(got.size(), 3, "a corner ends a rail, a gap too")
	assert_almost_eq((got[0][1] as Vector3).x, 1.4, 0.001)


func test_a_hand_keeps_off_the_ends() -> void:
	var rail := Handrails.Rail.new()
	rail.from = Vector3(0.0, 0.9, 0.0)
	rail.to = Vector3(2.0, 0.9, 0.0)
	assert_almost_eq(Handrails.nearest_on(rail, Vector3(0.6, 1.2, 0.3), 0.1), Vector3(0.6, 0.9, 0.0), Vector3.ONE * 0.001)
	assert_almost_eq(Handrails.nearest_on(rail, Vector3(-3.0, 1.2, 0.3), 0.1).x, 0.1, 0.001)
	assert_almost_eq(Handrails.nearest_on(rail, Vector3(9.0, 1.2, 0.3), 0.1).x, 1.9, 0.001)
	rail.to = Vector3(0.1, 0.9, 0.0)
	assert_almost_eq(Handrails.nearest_on(rail, Vector3(9.0, 1.2, 0.3), 0.1).x, 0.05, 0.001, "a short one is held in its middle")


func test_a_rail_goes_with_its_node() -> void:
	var node := Node3D.new()
	add_child(node)
	node.position = Vector3(100.0, 0.0, 0.0)
	Handrails.add(node, Vector3(0.0, 0.9, 0.0), Vector3(2.0, 0.9, 0.0))
	assert_eq(Handrails.near(Vector3(101.0, 0.0, 1.0)).size(), 1)
	assert_eq(Handrails.near(Vector3.ZERO).size(), 0, "too far to look at")
	node.position = Vector3.ZERO
	assert_eq(Handrails.near(Vector3.ZERO).size(), 1, "it moved here with its platform")
	node.free()
	assert_eq(Handrails.near(Vector3.ZERO).size(), 0)
	assert_eq(Handrails._rails.size(), 0, "and is forgotten")


# Was (2026-12-25): the platform's system told its rails as it came, before the platform, which is a prop of its own: none was
# ever known in game.
func test_the_platform_that_comes_after_its_system_has_its_rails() -> void:
	var lifts: Array = [[LIFT + "platform/", 2], ["res://scenes/_universe/structures/industrial/truck_elevator/", 0]]
	for case: Array in lifts:
		Handrails._rails.clear()
		var system: Node3D = (load(case[0] + "platform_system.tscn") as PackedScene).instantiate()
		add_child_autofree(system)
		assert_eq(Handrails._rails.size(), 0)
		var platform: Node3D = (load(case[0] + "platform.tscn") as PackedScene).instantiate()
		platform.name = "Platform"
		system.add_child(platform)
		assert_eq(Handrails._rails.size(), case[1], "%s: its rails (this lift has a railing)" % case[0])
		for rail: Handrails.Rail in Handrails._rails:
			assert_eq(rail.node, platform.get_node("Railing"), "they go with it")


func test_the_lift_tells_its_rails() -> void:
	for case: Array in [["platform/railing_datas.json", [3.425, 3.425]], ["landings/lower_landing/railing_datas.json", [6.165, 1.37, 1.37]],
			["landings/upper_landing/railing_datas.json", [4.795, 6.341, 1.37, 6.341, 1.37]]]:
		var node: Node3D = add_child_autofree(Node3D.new())
		VehicleLift.add_handrails(node, LIFT + case[0])
		var mine: Array = Handrails._rails.filter(func(r: Handrails.Rail) -> bool: return r.node == node)
		var lengths: Array = mine.map(func(r: Handrails.Rail) -> float: return r.from.distance_to(r.to))
		assert_eq(lengths.size(), (case[1] as Array).size(), "%s: %s" % [case[0], lengths])
		for k in mini(lengths.size(), (case[1] as Array).size()):
			assert_almost_eq(float(lengths[k]), float(case[1][k]), 0.02, case[0])
		for rail: Handrails.Rail in mine:
			assert_between(rail.from.y, 0.89, 1.1, "at a hand's height over its floor")
			assert_almost_eq(rail.from.y, rail.to.y, 0.001)
