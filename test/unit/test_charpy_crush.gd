extends GutTest
## Charpy, layer 1b: a slow squeeze (a lift coming down on a body lying on the ground) is measured as the
## work of the body's crush force, though no speed is lost; a driver that pushes the body along, with
## nothing behind it, crushes nothing.

const PRESS_MS := 0.5  # how fast the platform comes down (m/s)

var _floor: StaticBody3D = null
var _box: RigidBody3D = null
var _press: AnimatableBody3D = null
var _got: Array[Dictionary] = []


func before_each() -> void:
	_got.clear()
	_floor = _solid(StaticBody3D.new(), Vector3(10.0, 1.0, 10.0), Vector3(0.0, -0.5, 0.0)) as StaticBody3D
	_box = _solid(RigidBody3D.new(), Vector3(1.0, 1.0, 1.0), Vector3(0.0, 0.5, 0.0)) as RigidBody3D
	_box.mass = 500.0
	_press = _solid(AnimatableBody3D.new(), Vector3(3.0, 0.2, 3.0), Vector3(0.0, 1.15, 0.0)) as AnimatableBody3D
	_press.sync_to_physics = false
	var watch := CharpyWatch.of(get_tree())
	await wait_process_frames(1)  # the watch is added to the root deferred
	watch.watch(_box)
	watch.impact_measured.connect(_on_impact)


func after_each() -> void:
	var watch := CharpyWatch.of(get_tree())
	watch.unwatch(_box)
	if watch.impact_measured.is_connected(_on_impact):
		watch.impact_measured.disconnect(_on_impact)


func _solid(body: PhysicsBody3D, size: Vector3, at: Vector3) -> PhysicsBody3D:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = at
	add_child_autofree(body)
	return body


func _on_impact(impact: Dictionary) -> void:
	_got.append(impact)


func _lower(seconds: float) -> void:
	var step := 1.0 / Engine.physics_ticks_per_second
	for i in int(seconds / step):
		_press.position.y -= PRESS_MS * step
		await wait_physics_frames(1)


func test_a_lift_coming_down_on_a_body_crushes_it_by_the_work_of_its_crush_force() -> void:
	await wait_physics_frames(10)  # the box settles on the floor
	_got.clear()
	await _lower(0.1)  # touches
	await _lower(1.0)
	var crushed := _got.filter(func(i: Dictionary) -> bool: return i.get("crush", false))
	assert_gt(crushed.size(), 0, "a squeeze is measured")
	var total := 0.0
	for i: Dictionary in crushed:
		total += float(i.share_j)
		assert_eq(i.kind, "static", "the lift is a wall to it: it takes it all")
		assert_gt((i.normal as Vector3).dot(Vector3.DOWN), 0.7, "pushed down, from the lift")
	# Up to ~1 s of squeeze at 0.5 m/s with the default crush force: the work of 260 kN over at most 0.5 m.
	var most := CharpyWatch.DEFAULT_STIFFNESS_N * PRESS_MS * 1.1
	assert_between(total, most * 0.2, most, "F x d: %.0f J" % total)


func test_a_driver_pushing_a_free_body_crushes_nothing() -> void:
	_floor.queue_free()  # nothing under the box: the press only carries it along
	_box.gravity_scale = 0.0
	await wait_physics_frames(2)
	_got.clear()
	await _lower(1.0)
	var crushed := _got.filter(func(i: Dictionary) -> bool: return i.get("crush", false))
	assert_eq(crushed.size(), 0, "nothing behind it: not squeezed")


func test_only_what_cannot_be_pushed_back_drives_a_squeeze() -> void:
	assert_true(CharpyCrush.drives(_press))
	assert_false(CharpyCrush.drives(_box), "a dynamic body is pushed back")
	assert_false(CharpyCrush.drives(_floor), "a static one does not move")
	_box.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	_box.freeze = true
	assert_true(CharpyCrush.drives(_box), "a frozen kinematic one does")
