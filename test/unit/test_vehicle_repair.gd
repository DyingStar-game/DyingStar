extends GutTest
## Charpy, layer 9: the field repair (the wrench takes dents in and gives health back, up to a ceiling) and the
## wheel refit (a loose wheel bolted back on its hub once the mount holds).

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const REPAIR_TOOL := "res://scenes/_universe/props/tools/repair_tool_prop.tscn"


func _truck() -> Vehicle:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	return truck


func test_a_stroke_mends_up_to_the_ceiling_and_takes_the_dent_in() -> void:
	var damage := VehicleDamage.new()
	var at := Vector3(0.0, 1.0, 2.0)
	damage.hit("cabin", 180000.0, at, Vector3.BACK)
	var health := damage.health("cabin")
	assert_lt(health, 0.5, "a hard blow")
	var depth := float(damage.dents()[0].depth)
	assert_true(damage.mend("cabin", at, 0.1, 0.8, 0.05, 0.3), "a stroke changes something")
	assert_almost_eq(damage.health("cabin"), health + 0.1, 0.01, "a tenth back")
	assert_almost_eq(float(damage.dents()[0].depth), depth - 0.05, 0.002, "5 cm shallower")
	for i in 40:
		damage.mend("cabin", at, 0.1, 0.8, 0.05, 0.3)
	assert_almost_eq(damage.health("cabin"), 0.8, 0.01, "never past the field ceiling")
	assert_eq(damage.dents().size(), 1, "the dent pulled out stays, as its scar")
	assert_eq(float(damage.dents()[0].depth), 0.0, "flat")
	assert_almost_eq(float(damage.dents()[0].scar), depth, 0.002, "the paint still scraped as deep as it was")
	assert_false(damage.mend("cabin", at, 0.1, 0.8, 0.05, 0.3), "nothing left to do in the field")


func test_a_stroke_far_from_a_dent_leaves_it() -> void:
	var damage := VehicleDamage.new()
	damage.hit("cabin", 60000.0, Vector3(0.0, 1.0, 2.0), Vector3.BACK)
	var depth := float(damage.dents()[0].depth)
	damage.mend("bed", Vector3(0.0, 1.0, -3.0), 0.1, 0.8, 0.05, 0.3)
	assert_almost_eq(float(damage.dents()[0].depth), depth, 0.001)


func test_restore_makes_one_zone_as_new() -> void:
	var damage := VehicleDamage.new()
	damage.hit("cabin", 60000.0, Vector3(0.0, 1.0, 2.0), Vector3.BACK)
	damage.hit("bed", 60000.0, Vector3(0.0, 1.0, -2.0), Vector3.FORWARD)
	damage.restore("cabin")
	assert_eq(damage.health("cabin"), 1.0)
	assert_lt(damage.health("bed"), 1.0, "the other zone untouched")
	assert_eq(damage.dents().size(), 1, "only the bed's dent left")


func test_a_loose_wheel_goes_back_on_its_hub_once_the_mount_holds() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var wheel: VehicleWheel3D = truck._wheels[0]
	var hub := VehicleFailures.wheel_hub(wheel)
	_blow(truck, hub, Vector3.UP, 200000.0)
	assert_true(truck.failures.is_wheel_torn(wheel))
	var mount := str(truck.failures.mounts.get(VehicleFailures.wheel_zone(wheel), ""))
	if truck.failures.is_mount_gone(mount):
		assert_eq(VehicleRepair.readout(truck, hub), "mount", "its mount broken: mend that first")
		assert_null(VehicleRepair.wheel_to_refit(truck, truck.to_global(hub)))
		truck.damage.restore(mount)
	assert_eq(VehicleRepair.readout(truck, hub), "wheel", "a wheel to put back")
	assert_true(truck.failures.is_wheel_torn(wheel), "its mount mended: still no wheel, none appears by magic")
	assert_null(VehicleRepair.wheel_to_refit(truck, truck.to_global(hub + Vector3(0.0, 3.0, 0.0))), "too far")
	var found: VehicleWheel3D = VehicleRepair.wheel_to_refit(truck, truck.to_global(hub))
	assert_eq(found, wheel, "down on its hub")
	VehicleRepair.refit(truck, wheel)
	assert_false(truck.failures.is_wheel_torn(wheel), "bolted back on")
	for n in get_children():
		if n.name.begins_with("LooseWheel"):
			assert_true(VehicleRepair.is_loose_wheel(n), "the debris is a loose wheel")
			autofree(n)


func test_the_readout_says_what_a_stroke_does() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var at := Vector3(0.0, 1.5, 2.0)
	assert_eq(VehicleRepair.readout(truck, at), "done", "as new: nothing to mend in the field")
	var zone := truck.charpy_zone(-1, at)
	truck.damage.wear(zone, truck.damage_zone_energy_j * 0.5)
	assert_eq(VehicleRepair.readout(truck, at), "mend")
	assert_ne(RepairTool.readout_text(truck, at), "", "a line under the crosshair")
	assert_true(VehicleRepair.mend(truck, at))


func test_the_wrench_is_a_tool_of_its_own_kind() -> void:
	assert_eq(ToolProp.scene_of(ToolProp.REPAIR), REPAIR_TOOL)
	assert_eq(ToolProp.scene_of(ToolProp.MINING), ToolProp.SCENE_PATH)
	var wrench := (load(REPAIR_TOOL) as PackedScene).instantiate()
	autofree(wrench)
	assert_true(wrench is ToolProp)
	assert_eq(wrench.kind, ToolProp.REPAIR)
	assert_eq(wrench.part_name(), tr("%%ITEM_REPAIR_TOOL"), "named as a wrench")
	assert_eq(SpawnCatalog.entry("repair_tool").get("scene"), REPAIR_TOOL, "on the dev spawn wheel")


func test_a_garage_hands_out_the_wrench_and_wheels() -> void:
	var dispenser := ItemDispenser.new()
	autofree(dispenser)
	dispenser.extra_catalogue_dir = "res://scenes/_universe/props/garage_items/"
	var scenes: Array = dispenser.items().map(func(item: Resource) -> String: return str(item.scene_path))
	assert_has(scenes, REPAIR_TOOL, "the wrench")
	assert_has(scenes, VehicleDebris.LOOSE_WHEEL_SCENE, "a spare wheel")
	assert_has(scenes, "res://scenes/_universe/props/vehicles/engine_t1.tscn", "after the parts")
	var wrench: Resource = dispenser.find_item("res://scenes/_universe/props/garage_items/repair_tool.tres")
	assert_not_null(wrench)
	assert_false(ItemDispenser.owns_tool_of(null, wrench), "nobody: nothing owned")


func test_a_refitted_wheel_rests_on_its_hub_before_it_is_deleted() -> void:
	# Deleted in the tick it left the hands, its reparent never reached the clients: the wheel stayed drawn
	# in the carrier's hands (playtest 2026-12-09).
	var wheel := (load(VehicleDebris.LOOSE_WHEEL_SCENE) as PackedScene).instantiate() as RigidBody3D
	add_child(wheel)
	wheel.uuid = "refitted-wheel"
	var agent := Node.new()
	agent.set_script(load("res://test/unit/fixtures/prop_delete_agent.gd"))
	autofree(agent)
	var before = NetworkOrchestrator.network_agent
	NetworkOrchestrator.network_agent = agent
	PlayerServer._park_refitted_wheel(wheel)
	assert_true(wheel.freeze, "still on its hub")
	assert_eq(wheel.collision_layer, 0, "touching nothing in the wheel well")
	assert_true(wheel.carried, "nobody takes it meanwhile")
	PlayerServer._delete_prop_later(wheel, VehicleDebris.LOOSE_WHEEL_TYPE, 0.1)
	assert_eq(agent.deleted.size(), 0, "not in the tick it was put down")
	await wait_seconds(0.25)
	assert_eq(agent.deleted.size(), 1, "then deleted, once")
	assert_eq(agent.deleted[0] if not agent.deleted.is_empty() else "", "refitted-wheel")
	assert_false(is_instance_valid(wheel), "and freed")
	NetworkOrchestrator.network_agent = before


## A blow on [param truck] past its dent: what it knocks loose (Vehicle.charpy_impact, after damage.hit).
func _blow(truck: Vehicle, at: Vector3, push: Vector3, energy_j: float) -> void:
	truck._knock_loose(at, push, energy_j, truck._wheels_on_hubs())
