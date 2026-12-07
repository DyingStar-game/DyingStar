extends GutTest
## Charpy, layer 5: light failures read from the damage -- a jammed door, a broken lamp, cracked glass.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"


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
