extends GutTest
## SERVER: a prop put to sleep at rest comes back asleep, one that was falling goes on falling, and what lies on a prop
## that is taken away wakes (PropRest, GameServer's settle-culler). Every rock used to come back awake at a player's
## approach, and a mine's heaps trembled for 16 s (prod, 2026-12-22). Real bodies in the physics world.
##
## godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_prop_rest.gd

const FLOOR_Y := 100.0


class _Server extends GameServer:
	var ground := true

	func _ground_missing_under(_body: Node3D) -> bool:
		return not ground


## A body whose shape is not ready yet, as a rock whose cuts are being replayed.
class _Rock extends RigidBody3D:
	var ready_now := false

	func server_shape_ready() -> bool:
		return ready_now


var _role: Variant = null
var _srv: _Server
var _planet: Planet
var _sent: Array = []


func before_each() -> void:
	_role = GameOrchestrator.current_network_role
	GameOrchestrator.current_network_role = GameOrchestrator.NetworkRole.SERVER
	_srv = _Server.new()  # never enters the tree: no _ready, no network
	_planet = Planet.new()  # planet_data left null: _ready stays inert
	add_child(_planet)
	_planet.uuid = "planet"
	var pull := Area3D.new()
	pull.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	pull.gravity = 9.8
	pull.gravity_direction = Vector3.DOWN
	_box(pull, Vector3(100, 300, 100))
	_planet.add_child(pull)
	var ground := StaticBody3D.new()
	_box(ground, Vector3(50, 1, 50))
	ground.position.y = FLOOR_Y - 0.5
	_planet.add_child(ground)
	_sent = []


func after_each() -> void:
	_planet.free()
	_srv.free()
	GameOrchestrator.current_network_role = _role
	PropSync._parked.clear()


func _box(body: CollisionObject3D, size: Vector3) -> void:
	var node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	node.shape = box
	body.add_child(node)


## A 1 m crate whose underside is [param height] over the floor, as Horizon knows it.
func _crate(height: float, motion: Variant = null, body: RigidBody3D = null) -> RigidBody3D:
	var crate := body if body != null else RigidBody3D.new()
	_box(crate, Vector3.ONE)
	var sync := PropSync.new()
	sync.name = "PropSync"
	crate.add_child(sync)
	crate.position = Vector3(0, FLOOR_Y + height + 0.5, 0)
	_planet.add_child(crate)
	sync.uuid = "crate-%d" % crate.get_instance_id()
	sync.server_last_parent_id = "planet"
	sync.server_last_position = crate.position.snapped(Vector3.ONE * 0.005)
	sync.server_last_rotation = Vector3.ZERO
	sync.server_motion = motion
	sync.hs_server_prop_update.connect(func(_uuid: String, data: Dictionary, _type: String, _has: bool) -> void:
		_sent.append(data))
	return crate


func _steps(count: int) -> void:
	for i in count:
		_srv._release_ground_holds()
		await get_tree().physics_frame


func _sleep_and_wake(crate: RigidBody3D, steps: int = 8) -> void:
	_srv._freeze_culled_body(crate)
	await _steps(3)
	_srv._unfreeze_culled_body(crate)
	await _steps(steps)


func test_a_prop_at_rest_comes_back_asleep() -> void:
	var crate := _crate(0.0, [])
	await _sleep_and_wake(crate)
	assert_false(crate.freeze, "in the physics world: it can be pushed")
	assert_true(crate.sleeping)
	assert_true(_srv._ground_held.is_empty())
	await _steps(30)
	assert_true(crate.sleeping, "and stays so")
	assert_eq(_sent, [], "nothing replicated")


func test_an_unknown_one_is_at_rest_when_something_holds_it() -> void:
	var crate := _crate(0.0)
	await _sleep_and_wake(crate)
	assert_true(crate.sleeping)


func test_one_saved_in_mid_air_falls() -> void:
	for motion: Variant in [null, []]:
		var crate := _crate(3.0, motion)
		await _sleep_and_wake(crate, 20)
		assert_false(crate.freeze)
		assert_lt(crate.position.y, FLOOR_Y + 3.4, "falling (motion %s)" % [motion])
		crate.free()


func test_a_moving_one_goes_on_at_its_speed() -> void:
	var crate := _crate(3.0, [2.0, 0.0, 0.0])
	_srv._freeze_culled_body(crate)
	await _steps(3)
	_srv._unfreeze_culled_body(crate)
	assert_false(crate.freeze, "awake at once")
	assert_almost_eq(crate.linear_velocity.x, 2.0, 1.0e-3)
	await _steps(30)
	assert_gt(crate.position.x, 0.5)


func test_a_moving_one_keeps_its_speed_while_it_waits_for_its_ground() -> void:
	var crate := _crate(3.0, [2.0, 0.0, 0.0])
	_srv.ground = false
	await _sleep_and_wake(crate)
	assert_true(crate.freeze, "no ground yet")
	_srv.ground = true
	_srv._release_ground_holds()
	assert_false(crate.freeze)
	assert_almost_eq(crate.linear_velocity.x, 2.0, 1.0e-3)


func test_one_at_rest_waits_for_its_ground_and_its_shape() -> void:
	var rock := _Rock.new()
	_crate(0.0, [], rock)
	_srv.ground = false
	await _sleep_and_wake(rock)
	assert_true(rock.freeze, "its ground is not built")
	_srv.ground = true
	await _steps(4)
	assert_true(rock.freeze, "its cuts are being replayed")
	rock.ready_now = true
	rock.freeze = false  # as RockMining does, its collider just changed
	(rock.get_child(0) as CollisionShape3D).shape = (rock.get_child(0) as CollisionShape3D).shape.duplicate()
	await _steps(6)
	assert_false(rock.freeze)
	assert_true(rock.sleeping)
	assert_eq(_sent, [], "nothing replicated")


func test_a_block_let_out_of_its_wall_meanwhile_keeps_its_speed() -> void:
	var rock := _Rock.new()
	_crate(3.0, [], rock)
	await _sleep_and_wake(rock)
	assert_true(rock.freeze, "held in the wall")
	rock.ready_now = true
	assert_true(PropRest.move_on(rock, Vector3(1.0, 0.0, 0.0)))
	_srv._release_ground_holds()
	assert_false(rock.freeze)
	assert_almost_eq(rock.linear_velocity.x, 1.0, 1.0e-3)
	assert_true(_srv._ground_held.is_empty())


func test_a_split_meanwhile_leaves_it_dynamic_for_later() -> void:
	var crate := _crate(0.0, [])
	_srv._freeze_culled_body(crate)
	_srv._unfreeze_culled_body(crate)  # on its way to sleep
	_srv._zone_freeze_prop(crate)
	assert_true(_srv._ground_held.is_empty(), "another server simulates it")
	_srv._zone_unfreeze_prop(crate)
	await _steps(6)
	assert_false(crate.freeze, "ours again: not left frozen")
	assert_true(crate.sleeping, "and still at rest")


func test_its_motion_is_said_when_it_starts_and_when_it_stops() -> void:
	var crate := _crate(1.0)
	await _steps(10)
	var said := _sent.filter(func(data: Dictionary) -> bool: return data.has("motion"))
	assert_eq(said.size(), 1, "once as it falls, with a pose")
	assert_true((said[0] as Dictionary).has("position"))
	assert_true(PropRest.is_moving(said[0].motion))
	for i in 300:
		if crate.sleeping:
			break
		await _steps(1)
	await _steps(2)
	assert_true(crate.sleeping, "landed")
	assert_eq(_sent[-1], {"motion": []}, "then at rest")


func test_speeds_are_kept_in_the_parent_s_frame() -> void:
	var parent := Node3D.new()
	parent.rotation.y = PI / 2
	add_child_autofree(parent)
	var motion := PropRest.motion_of(Vector3(3.0, -1.04, 0.0), parent)
	assert_almost_eq(PropRest.velocity_from(motion, parent), Vector3(3.0, -1.0, 0.0), Vector3.ONE * 1.0e-6)
	parent.rotation.y = 0.0
	assert_almost_eq(PropRest.velocity_from(motion, parent), Vector3(0.0, -1.0, 3.0), Vector3.ONE * 1.0e-6)
	assert_eq(PropRest.velocity_from([], parent), Vector3.ZERO)
	assert_eq(PropRest.velocity_from(null, parent), Vector3.ZERO)


func _stack() -> Array[RigidBody3D]:
	var stack: Array[RigidBody3D] = []
	for i in 3:
		stack.append(_crate(float(i), []))
	for crate in stack:
		_srv._freeze_culled_body(crate)
	await _steps(3)
	for crate in stack:
		_srv._unfreeze_culled_body(crate)
	await _steps(10)
	for crate in stack:
		assert_true(crate.sleeping, "asleep on each other")
	return stack


func test_what_lay_on_a_prop_taken_away_falls() -> void:
	var stack := await _stack()
	stack[0].free()
	await _steps(40)
	assert_lt(stack[1].position.y, FLOOR_Y + 1.0, "the one on it")
	assert_lt(stack[2].position.y, FLOOR_Y + 2.0, "and the one on that one")


func test_nothing_wakes_when_the_whole_place_is_unloaded() -> void:
	var stack := await _stack()
	PropSync.of(stack[0]).server_reparenting = true
	stack[0].free()
	await _steps(10)
	assert_true(stack[1].sleeping)


func test_a_push_wakes_the_heap() -> void:
	var stack := await _stack()
	stack[0].apply_central_impulse(Vector3(5, 0, 0))
	await _steps(3)
	assert_false(stack[1].sleeping, "touched")


func test_who_is_created_at_rest_near_a_player() -> void:
	var stored := {"event": "initial_object"}
	var fresh := {"event": "create_object"}
	assert_true(_srv._created_at_rest(_crate(0.0, []), fresh), "said so")
	assert_true(_srv._created_at_rest(_crate(0.0), stored), "from the database")
	assert_false(_srv._created_at_rest(_crate(0.0), fresh), "just made: a cut half, a crate from a machine")
	assert_false(_srv._created_at_rest(_crate(0.0, [1.0, 0.0, 0.0]), stored), "it was moving")
	var stored_on_a_shelf := _crate(0.0, [])
	stored_on_a_shelf.freeze = true
	assert_false(_srv._created_at_rest(stored_on_a_shelf, stored), "frozen by its own design")


func test_the_types_that_can_fall_declare_the_field() -> void:
	for type: String in ["miningrock", "crate_container", "food", "tool", "vehicle_component"]:
		var channels: Array = (JSON.parse_string(FileAccess.get_file_as_string("res://items_def/%s_def.json" % type))
				as Dictionary).channels
		assert_true((channels[0].properties as Array).has("motion"), type)
