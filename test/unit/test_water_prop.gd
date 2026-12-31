extends GutTest
## SERVER: a prop let go over water floats on its own (PropSync, WaterProp), stays awake on the waves,
## and is let go by the water once carried.

const BENCH_SEA_M := 1000000.0

var _role: Variant = null


func before_all() -> void:
	PhysicsServer3D.area_set_param(get_viewport().find_world_3d().space, PhysicsServer3D.AREA_PARAM_GRAVITY, 9.8)


func after_all() -> void:
	PlanetWater.bench = null
	PhysicsServer3D.area_set_param(get_viewport().find_world_3d().space, PhysicsServer3D.AREA_PARAM_GRAVITY,
			ProjectSettings.get_setting("physics/3d/default_gravity"))


func before_each() -> void:
	_role = GameOrchestrator.current_network_role
	GameOrchestrator.current_network_role = GameOrchestrator.NetworkRole.SERVER


func after_each() -> void:
	GameOrchestrator.current_network_role = _role


func _crate(mass: float, high: float) -> RigidBody3D:
	var frame := Node3D.new()
	add_child_autofree(frame)
	frame.position = Vector3(0.0, -BENCH_SEA_M, 0.0)
	frame.set_meta(&"sea_m", BENCH_SEA_M)
	PlanetWater.bench = PlanetWater.new(frame, null)
	var body := RigidBody3D.new()
	body.mass = mass
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	body.add_child(mesh)
	var sync := PropSync.new()
	sync.name = "PropSync"
	body.add_child(sync)
	add_child_autofree(body)
	sync.uuid = "crate-%d" % body.get_instance_id()
	body.position = Vector3(0.0, high, 0.0)
	return body


func test_a_light_crate_floats_and_a_heavy_one_sinks() -> void:
	var light := _crate(300.0, 1.0)
	var heavy := _crate(2500.0, 1.0)
	light.position.x = 3.0
	await wait_physics_frames(240)
	assert_almost_eq(light.position.y, 0.2, 0.12, "three tenths of it under the water")
	assert_lt(heavy.position.y, -5.0, "heavier than what it takes the place of")


func test_the_crates_of_the_game_float_with_their_top_dry() -> void:
	const HERE := "res://scenes/_universe/props/containers/"
	var bodies: Array[RigidBody3D] = []
	var first := _crate(300.0, 1.0)
	for name_: String in ["hauling_box", "pallet_crate", "pallet_liquid"]:
		var body := (load(HERE + name_ + ".tscn") as PackedScene).instantiate() as RigidBody3D
		add_child_autofree(body)
		PropSync.of(body).uuid = "%s-%d" % [name_, body.get_instance_id()]
		body.position = first.position + Vector3(4.0 * (bodies.size() + 1), 0.0, 0.0)
		bodies.append(body)
	await wait_physics_frames(300)
	for body in bodies:
		var box := body.global_transform * InteriorGi.local_aabb(body)
		var hull: Vector4 = PropSync.of(body)._water._float.hull()
		var volume := InteriorGi.local_aabb(body).get_volume()
		var said: Array = [body.scene_file_path.get_file(), box.position.y, box.end.y, body.mass, hull.x, volume]
		gut.p("%s : %.2f to %.2f m over the water, %.0f kg, hull %.3f m3 of %.3f" % said)
		assert_gt(box.end.y, 0.05, body.scene_file_path.get_file())


func test_frozen_it_is_let_go_by_the_water() -> void:
	var body := _crate(300.0, 0.0)
	var sync := PropSync.of(body)
	await wait_physics_frames(30)
	assert_true(sync._water != null)
	assert_true(sync._water._float.wet)
	body.freeze = true
	sync._in_the_water(body, 0.0)
	assert_true(sync._water == null, "let go")
	assert_true(body.can_sleep, "free to sleep again")
