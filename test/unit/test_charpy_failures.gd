extends GutTest
## Charpy, layers 5 to 8: failures read from the damage -- a jammed door, a broken lamp, cracked glass, a wheel
## torn off and lying on the ground, a part knocked out of its bay, smoke, a wreck that no longer starts.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const ENGINE := "res://scenes/_universe/props/vehicles/engine_t1.tscn"


func _truck() -> Vehicle:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	add_child_autofree(truck)
	truck.door_swing_secs = 0.0
	return truck


func _broken(truck: Vehicle, lamp: Node3D) -> bool:
	return truck.failures.is_lamp_broken(truck._relative_transform(lamp).origin)


func test_a_wrecked_door_is_jammed_but_never_shuts_anyone_in() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	assert_false(truck.failures.is_door_jammed("front_l_door"), "a door never hit")
	truck.damage.hit("front_l_door", 200000.0, Vector3.ZERO, Vector3.RIGHT)
	assert_true(truck.failures.is_door_jammed("front_l_door"), "two thirds of its health gone")
	truck.server_toggle_door("front_l_door")
	assert_false(truck.is_door_open("front_l_door"), "from outside, it holds")
	truck.server_toggle_door("front_l_door", true)
	assert_true(truck.is_door_open("front_l_door"), "from inside, a shove opens it")
	truck.server_toggle_door("front_l_door", true)
	assert_true(truck.is_door_open("front_l_door"), "and then it stays open")
	assert_false(truck.failures.is_door_jammed("front_r_door"), "the other door works")
	truck.server_repair()
	truck.server_toggle_door("front_l_door")
	assert_false(truck.is_door_open("front_l_door"), "repaired, it shuts again")


func test_a_lamp_under_a_dent_stays_dark() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var lights: Array = truck._headlights()
	assert_gt(lights.size(), 1, "the truck has head lights")
	if lights.size() < 2:
		return
	var lamp: Node3D = lights[0]
	var at := truck._relative_transform(lamp).origin
	truck.damage.hit("cabin", 30000.0, at, Vector3(0, 0, 1), {"major": 0.3, "minor": 0.3, "axis": Vector3.RIGHT})
	assert_true(_broken(truck, lamp), "a dent right on it")
	truck.set_headlights(false)
	assert_true(truck.headlights_broken, "broken even switched off: the dashboard's fault light")
	truck.set_headlights(true)
	assert_false(lamp.visible, "switched on, it stays dark")
	var others_lit := false
	for light: Node3D in lights:
		if not _broken(truck, light):
			others_lit = others_lit or light.visible
	assert_true(others_lit, "the lamps the dent missed still light")
	truck.server_repair()
	truck.set_headlights(true)
	assert_true(lamp.visible, "repaired, it lights again")
	assert_false(truck.headlights_broken, "and the fault light goes out")


func test_a_shallow_dent_breaks_no_lamp() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var lamp: Node3D = truck._headlights()[0]
	truck.damage.hit("cabin", 1500.0, truck._relative_transform(lamp).origin, Vector3(0, 0, 1))
	assert_false(_broken(truck, lamp), "a knock of a few millimetres")


func test_the_footprint_matches_the_dent() -> void:
	var dent := {"position": Vector3.ZERO, "push": Vector3.DOWN, "radius": 0.5, "depth": 0.1}
	assert_eq(CharpyDents.footprint(Vector3.ZERO, dent), 0.0, "its centre")
	assert_gt(CharpyDents.footprint(Vector3(0.5 * (1.0 + CharpyDents.WARP), 0, 0), dent), 1.0, "past its edge")
	assert_eq(CharpyDents.footprint(Vector3(0, -0.45, 0), dent), INF, "past its reach along the push")


func test_glass_under_a_dent_cracks() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(1, 1)
	var glass := StandardMaterial3D.new()
	glass.resource_name = "mat_glass_test"
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, plane.surface_get_arrays(0))
	mesh.surface_set_material(0, glass)
	var frame := Node3D.new()
	add_child_autofree(frame)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	frame.add_child(mi)
	var view := CharpyDents.new(frame)
	view.set_targets([mi] as Array[MeshInstance3D])
	view.set_dents([{"position": Vector3.ZERO, "push": Vector3.DOWN, "radius": 0.3, "depth": 0.04}]
			as Array[Dictionary])
	while view.is_pending():
		view.process()
	var own := mi.get_surface_override_material(0)
	assert_not_null(own, "the glass got its own material")
	if own != null:
		assert_eq((own.next_pass as ShaderMaterial).shader, CharpyDents.CRACK_SHADER, "with the cracks, not the scrape")


func test_a_wheel_hit_hard_is_torn_off_and_the_corner_drops() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var wheels: Array[VehicleWheel3D] = truck._wheels
	assert_gt(wheels.size(), 3, "the truck has its wheels")
	var wheel := wheels[0]
	var other := wheels[wheels.size() - 1]
	var hub := VehicleFailures.wheel_hub(wheel)
	var reached := truck.failures.charge_wheels(wheels, hub, 100000.0)
	assert_true(reached.has(wheel) and not reached.has(other), "only the wheels near the blow")
	assert_false(truck.failures.is_wheel_torn(wheel), "100 kJ: shaken, still on")
	truck.failures.charge_wheels(wheels, hub, 100000.0)
	assert_true(truck.failures.is_wheel_torn(wheel), "200 kJ: torn off")
	await wait_process_frames(1)  # the vehicle applies it when the damage changes
	assert_eq(wheel.suspension_max_force, 0.0, "it holds nothing up any more")
	assert_gt(other.suspension_max_force, 0.0, "the others still do")
	var visual := truck._wheel_visual(wheel)
	if visual != null:
		assert_false(visual.visible, "and it is no longer drawn")
	truck.server_repair()
	await wait_process_frames(1)
	assert_eq(wheel.suspension_max_force, truck.suspension_max_force, "repaired, it is back")
	if visual != null:
		assert_true(visual.visible)


func test_a_scene_attached_to_the_vehicle_dents_too() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var flatbed := truck.find_child("FlatbedSmallMiniTruck", true, false)
	assert_not_null(flatbed, "the truck carries its flatbed")
	if flatbed == null:
		return
	var targets: Array[MeshInstance3D] = truck._dent_targets()
	var on_flatbed := targets.filter(func(mi: MeshInstance3D) -> bool: return flatbed.is_ancestor_of(mi))
	assert_gt(on_flatbed.size(), 0, "its meshes are dent targets")
	for mi in targets:
		assert_false(mi.name.to_lower().begins_with("col_"), "never a collision mesh: %s" % mi.name)


## A pane of 1 x 1 m, its glass transparent (mat_glass_*), under [param frame].
func _pane(frame: Node3D) -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = Vector2(1, 1)
	plane.subdivide_width = 4
	plane.subdivide_depth = 4
	var glass := StandardMaterial3D.new()
	glass.resource_name = "mat_glass_pane_test"
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, plane.surface_get_arrays(0))
	mesh.surface_set_material(0, glass)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	frame.add_child(mi)
	return mi


func _dent_pane(view: CharpyDents, depth: float) -> void:
	view.set_dents([{"position": Vector3.ZERO, "push": Vector3.DOWN, "radius": 0.4, "depth": depth}]
			as Array[Dictionary])
	while view.is_pending():
		view.process()


func test_a_pane_does_not_bend_it_cracks_then_shatters() -> void:
	var frame := Node3D.new()
	add_child_autofree(frame)
	var mi := _pane(frame)
	var before := mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var view := CharpyDents.new(frame)
	view.set_targets([mi] as Array[MeshInstance3D])
	_dent_pane(view, 0.04)
	var after := mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array
	assert_eq(after, before, "glass does not bend")
	var own := mi.get_surface_override_material(0)
	assert_true(own != null and own.next_pass is ShaderMaterial
			and (own.next_pass as ShaderMaterial).shader == CharpyDents.CRACK_SHADER, "it cracks")
	_dent_pane(view, 0.12)
	assert_eq(mi.get_surface_override_material(0), CharpyDents.gone_material(), "deep enough: it shatters")
	view.set_dents([] as Array[Dictionary])
	while view.is_pending():
		view.process()
	assert_null(mi.get_surface_override_material(0), "repaired: the pane is back")


func test_a_torn_off_wheel_falls_as_a_loose_wheel_once() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var wheel: VehicleWheel3D = truck._wheels[0]
	var hub := VehicleFailures.wheel_hub(wheel)
	_blow(truck, hub, Vector3.UP, 200000.0)
	assert_true(truck.failures.is_wheel_torn(wheel), "200 kJ at the hub: torn off")
	var loose := get_children().filter(func(n: Node) -> bool: return n.name.begins_with("LooseWheel"))
	assert_eq(loose.size(), 1, "it lies beside the truck, a prop of its own")
	if not loose.is_empty():
		var at: Vector3 = truck.to_global(VehicleDebris.born_at(wheel))
		assert_almost_eq((loose[0] as Node3D).global_position.distance_to(at), 0.0, 0.01, "by its hub")
		assert_gt(absf(VehicleDebris.born_at(wheel).x), absf(hub.x), "out from under the body, along the axle")
		autofree(loose[0])
	_blow(truck, hub, Vector3.UP, 200000.0)
	loose = get_children().filter(func(n: Node) -> bool: return n.name.begins_with("LooseWheel"))
	assert_eq(loose.size(), 1, "a wheel already off does not fall twice")
	for n in loose:
		autofree(n)


func test_a_wheel_hit_to_none_at_once_still_falls() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var wheel: VehicleWheel3D = truck._wheels[1]
	_blow(truck, VehicleFailures.wheel_hub(wheel), Vector3.UP, truck.damage_zone_energy_j * 2.0)
	assert_eq(truck.damage.health(VehicleFailures.wheel_zone(wheel)), 0.0, "square on, twice its zone: none left")
	var loose := get_children().filter(func(n: Node) -> bool: return n.name.begins_with("LooseWheel"))
	assert_eq(loose.size(), 1, "it was on its hub before the blow: it falls, it does not vanish")
	for n in loose:
		autofree(n)


func test_a_hard_blow_by_a_bay_knocks_its_part_out() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var slot: Node = truck.bays.all()[0]
	var part: Node = slot.occupant
	if part == null:
		part = (load(ENGINE) as PackedScene).instantiate()
		truck.add_child(part)
		slot.occupant = part
		slot.occupant_uuid = "part-0"
	var at := truck.to_local(slot.global_position)
	_blow(truck, at, Vector3.BACK, 20000.0)
	assert_eq(slot.occupant, part, "20 kJ: the part holds")
	_blow(truck, at + Vector3(0.0, 5.0, 0.0), Vector3.BACK, 200000.0)
	assert_eq(slot.occupant, part, "a blow far from the bay leaves it")
	_blow(truck, at, Vector3.BACK, 200000.0)
	assert_null(slot.occupant, "200 kJ by the bay: knocked out")
	assert_ne(part.get_parent(), truck, "loose in the world")
	assert_false((part as RigidBody3D).freeze, "and dynamic")
	if is_instance_valid(part) and part.get_parent() != truck:
		autofree(part)


func test_a_part_knocked_out_tears_its_hatch_off() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var slot: Node = truck.bays.all()[0]
	var hatch := str(slot.door_id)
	assert_ne(hatch, "", "the truck's bays have hatches")
	if slot.occupant == null:
		var engine := (load(ENGINE) as PackedScene).instantiate()
		truck.add_child(engine)
		slot.occupant = engine
		slot.occupant_uuid = "part-0"
	var part: Node = slot.occupant
	assert_false(truck.is_door_open(hatch), "shut to begin with")
	_blow(truck, truck.to_local(slot.global_position), Vector3.BACK, 200000.0)
	assert_null(slot.occupant, "knocked out")
	assert_true(truck.failures.is_door_torn(hatch), "and its hatch with it")
	assert_true(truck.is_door_open(hatch), "the bay stands open")
	assert_eq(truck.open_doors_wind_kmh().x, 0.0, "no door left open to warn about: the hatch is gone")
	truck.server_toggle_door("front_l_door", true)
	assert_eq(truck.open_doors_wind_kmh().x, 1.0, "a cab door left open still warns")
	truck.server_toggle_door("front_l_door", false)
	truck.server_toggle_door(hatch)
	assert_true(truck.is_door_open(hatch), "nothing left to shut")
	truck._apply_torn_doors()
	await wait_physics_frames(1)
	var door := truck._door_mesh(hatch)
	if door != null:
		assert_false(door.visible, "not drawn")
	var entry: Array = truck._door_shapes.get(hatch, [])
	if not entry.is_empty():
		assert_true((entry[0] as CollisionShape3D).disabled, "no collision")
	assert_ne(truck.charpy_zone(-1, truck.to_local(slot.global_position)), hatch, "the wrench mends no hatch back")
	truck.server_repair()
	assert_false(truck.failures.is_door_torn(hatch), "a full repair puts it back")
	assert_false(truck.is_door_open(hatch), "shut again")
	if is_instance_valid(part) and part.get_parent() != truck:
		autofree(part)


func test_the_damage_makes_smoke_then_a_wreck_that_stalls() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var rules := truck.failures
	assert_eq(rules.smoke_level(), 0.0, "as new: no smoke")
	truck.damage.wear("cabin", truck.damage_zone_energy_j * 0.4)
	assert_eq(rules.smoke_level(), 0.0, "a dent: still no smoke")
	truck.damage.wear("bed", truck.damage_zone_energy_j * 0.9)
	assert_gt(rules.smoke_level(), 0.0, "1.3 zones gone: it smokes")
	assert_false(rules.is_wrecked())
	truck._engine_on = true
	truck.damage.wear("body", truck.damage_zone_energy_j)
	truck.damage.wear("cabin", truck.damage_zone_energy_j)
	assert_true(rules.is_wrecked(), "2.5 zones gone: a wreck")
	assert_eq(rules.smoke_level(), 1.0, "smoking all it can")
	_blow(truck, Vector3(0.0, 50.0, 0.0), Vector3.UP, 1.0)
	assert_false(truck.is_engine_on(), "the motor stalls")
	truck.toggle_engine()
	assert_false(truck.is_engine_on(), "and never starts again")
	truck.server_repair()
	assert_false(rules.is_wrecked(), "until it is repaired")


func test_lost_wheels_and_hatches_make_no_wreck() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	for wheel in truck._wheels:
		truck.damage.wear(VehicleFailures.wheel_zone(wheel), truck.damage_zone_energy_j)
	for id in truck.door_ids():
		truck.damage.wear(id, truck.damage_zone_energy_j)
	assert_eq(truck.failures.total_damage(), 0.0, "parts to put back, not damage to the body")
	assert_false(truck.failures.is_wrecked(), "no wreck")
	assert_eq(truck.failures.smoke_level(), 0.0, "no smoke")


func test_the_smoke_rises_where_the_blow_went_in_even_mended() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	var at := Vector3(0.6, 1.2, -1.5)
	truck.damage.hit("cabin", 80000.0, at, Vector3.BACK)
	var dent: Dictionary = truck.damage.dents()[0]
	assert_almost_eq(truck._smoke_origin().distance_to(dent.position), 0.0, 0.01, "from the dent")
	while truck.damage.mend("cabin", dent.position, 1.0, 1.0, 1.0, 1.0):
		pass
	assert_eq(float(truck.damage.dents()[0].depth), 0.0, "flattened by the wrench")
	assert_almost_eq(truck._smoke_origin().distance_to(dent.position), 0.0, 0.01, "its scar still says where")


func test_the_load_spills_and_parts_fly_only_past_their_energy() -> void:
	var rules := VehicleFailures.new(VehicleDamage.new())
	assert_false(rules.spills_cargo(rules.cargo_spill_j - 1.0))
	assert_true(rules.spills_cargo(rules.cargo_spill_j))
	assert_true(rules.ejects(Vector3.ZERO, Vector3(0.5, 0.0, 0.0), rules.component_eject_j))
	assert_false(rules.ejects(Vector3.ZERO, Vector3(0.5, 0.0, 0.0), rules.component_eject_j - 1.0))
	assert_false(rules.ejects(Vector3.ZERO, Vector3(rules.component_reach_m + 0.1, 0.0, 0.0), 1e9))


func test_a_wheel_and_a_part_come_off_once_their_mount_is_gone() -> void:
	var truck := _truck()
	await wait_physics_frames(2)
	truck._learn_mounts()
	var wheel: VehicleWheel3D = truck._wheels[0]
	var mount := str(truck.failures.mounts.get(VehicleFailures.wheel_zone(wheel), ""))
	assert_ne(mount, "", "the wheel is bolted to a zone")
	assert_ne(mount, "body", "the nearest col_* zone, not the fallback")
	var slot: Node = truck.bays.all()[0]
	var part: Node = slot.occupant
	if part == null:
		part = (load(ENGINE) as PackedScene).instantiate()
		truck.add_child(part)
		slot.occupant = part
		slot.occupant_uuid = "part-0"
	var far := Vector3(0.0, 50.0, 0.0)
	truck.damage.wear(mount, truck.damage_zone_energy_j * 0.7)
	_blow(truck, far, Vector3.UP, 1.0)
	assert_false(truck.failures.is_wheel_torn(wheel), "its mount at 30 %: still on")
	truck.damage.wear(mount, truck.damage_zone_energy_j * 0.1)
	_blow(truck, far, Vector3.UP, 1.0)
	assert_true(truck.failures.is_wheel_torn(wheel), "its mount at 20 %: off, though no blow reached it")
	var fallen := get_children().filter(func(n: Node) -> bool: return n.name.begins_with("LooseWheel"))
	assert_eq(fallen.size(), 1, "and it lies on the ground (the mount broken by the blow's own dent, before)")
	assert_eq(truck.damage.health(VehicleFailures.wheel_zone(wheel)), 0.0, "gone for good: no wheel by magic")
	_blow(truck, far, Vector3.UP, 1.0)
	fallen = get_children().filter(func(n: Node) -> bool: return n.name.begins_with("LooseWheel"))
	assert_eq(fallen.size(), 1, "it falls once")
	var bay_mount := str(truck.failures.mounts[str(slot.name)])
	truck.damage.wear(bay_mount, truck.damage_zone_energy_j)
	_blow(truck, far, Vector3.UP, 1.0)
	assert_null(slot.occupant, "its bay's mount gone: the part falls out")
	for n in get_children():
		if n.name.begins_with("LooseWheel") or n == part:
			autofree(n)


## A blow on [param truck] past its dent: what it knocks loose (Vehicle.charpy_impact, after damage.hit).
func _blow(truck: Vehicle, at: Vector3, push: Vector3, energy_j: float) -> void:
	truck._knock_loose(at, push, energy_j, truck._wheels_on_hubs())
