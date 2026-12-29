extends GutTest
## FloatSim through WaterFloat and the engine: a body floats as deep as its weight says, a heavy one sinks, a holed one fills.

const BENCH_SEA_M := 1000000.0
const G := 9.8
## Ticks its height is averaged over: it bobs.
const LAST := 105


func before_all() -> void:
	PhysicsServer3D.area_set_param(get_viewport().find_world_3d().space, PhysicsServer3D.AREA_PARAM_GRAVITY, G)


func after_all() -> void:
	PhysicsServer3D.area_set_param(get_viewport().find_world_3d().space, PhysicsServer3D.AREA_PARAM_GRAVITY,
			ProjectSettings.get_setting("physics/3d/default_gravity"))


## A body of [param size] m and [param mass] kg let go on a flat sea: how high its middle is on the whole over
## the last bob of [param seconds], and its WaterFloat.
func _drop(size: Vector3, mass: float, seconds: float, solid: float, hole := 0.0) -> Array:
	var sum := 0.0
	var frame := Node3D.new()
	add_child_autofree(frame)
	frame.position = Vector3(0.0, -BENCH_SEA_M, 0.0)
	frame.set_meta(&"sea_m", BENCH_SEA_M)
	PlanetWater.bench = PlanetWater.new(frame, null)
	var body := RigidBody3D.new()
	body.mass = mass
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = size
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	(mesh.mesh as BoxMesh).size = size
	body.add_child(mesh)
	add_child_autofree(body)
	body.position = Vector3(0.0, size.y * 0.4, 0.0)
	var water := WaterFloat.new("test %s %s" % [size, solid], 0.1, solid)
	PhysicsServer3D.body_set_force_integration_callback(body.get_rid(), func(state: PhysicsDirectBodyState3D) -> void: water.push(state))
	body.can_sleep = false
	for i in roundi(seconds * 60.0):
		water.update(body, 1.0 / 60.0)
		if i == 30 and hole > 0.0:
			water.leak(hole)
		await get_tree().physics_frame
		sum += body.position.y if i >= roundi(seconds * 60.0) - LAST else 0.0
	PlanetWater.bench = null
	return [sum / LAST, water]


func test_a_full_crate_floats_as_deep_as_it_weighs() -> void:
	var end := await _drop(Vector3(1.0, 1.0, 1.0), 500.0, 6.0, 1.0)
	assert_almost_eq(float(end[0]), 0.0, 0.06, "half the weight of its water: half out")


func test_a_heavier_one_sinks() -> void:
	var end := await _drop(Vector3(1.0, 1.0, 1.0), 1500.0, 4.0, 1.0)
	assert_lt(float(end[0]), -2.0)
	assert_gt(float(end[0]), -30.0, "held back by the water")


func test_a_hollow_one_floats() -> void:
	var end := await _drop(Vector3(2.0, 1.0, 2.0), 1000.0, 5.0, 0.05)
	assert_almost_eq(float(end[0]), 0.25, 0.08, "a quarter under")


func test_a_holed_one_fills() -> void:
	var end := await _drop(Vector3(2.0, 1.0, 2.0), 1000.0, 7.0, 0.05, 0.3)
	assert_gt((end[1] as WaterFloat).told().y, 0.5, "the water is in")
	assert_lt(float(end[0]), 0.1, "and it lies lower")
