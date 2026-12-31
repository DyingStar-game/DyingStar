extends GutTest
## A wreck afloat (NovaCrashSea) takes along who stands on it.

const Sea := preload("res://scenes/planet/nova/nova_crash_sea.gd")


func test_a_wreck_that_rolls_takes_along_who_stands_anywhere_on_it() -> void:
	const TICK := 1.0 / 60.0
	var here := Transform3D(Basis(Vector3(0.2, 1.0, 0.1).normalized(), 0.6), Vector3(4.0, 1.0, -7.0))
	var next := Transform3D(Basis(Vector3(0.3, 0.1, 1.0).normalized(), 0.004) * here.basis, here.origin + Vector3(0.01, 0.006, -0.004))
	var solid := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.position = Vector3(0.0, 3.0, 9.0)  # its weight is far from where its place is told
	solid.add_child(shape)
	add_child_autofree(solid)
	solid.global_transform = here
	await wait_physics_frames(2)
	Sea.take_along(solid, Basis.IDENTITY, here, next, TICK)
	await wait_physics_frames(1)
	var state := PhysicsServer3D.body_get_direct_state(solid.get_rid())
	for p: Vector3 in [Vector3.ZERO, Vector3(5.0, 5.0, -6.0), Vector3(-4.0, 2.0, 12.0)]:
		var goes := (next * p - here * p) / TICK
		assert_almost_eq(state.get_velocity_at_local_position(here * p - here.origin), goes, Vector3.ONE * 0.01, "at %s" % p)
