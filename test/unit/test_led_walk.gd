extends GutTest
## A walk the server leads (led_walk.gd): the key it holds, and what puts an end to it.

const LED_WALK := preload("res://scenes/player/led_walk.gd")
const DT: float = 1.0 / 60.0
const AHEAD := Vector2(0.0, -1.0)

var _frame: Node3D
var _body: Node3D
var _walk: LED_WALK


func before_each() -> void:
	_frame = Node3D.new()
	add_child_autofree(_frame)
	_frame.rotation.y = 0.8  # a building seldom looks north
	_body = Node3D.new()
	_frame.add_child(_body)
	_walk = LED_WALK.new()


## Goes on for [param seconds] at most, the body doing [param share] of the way its key asks for; how long it lasted.
func _go(seconds: float, share: float = 1.0) -> float:
	var gone: float = 0.0
	while gone < seconds - 1.0e-6:
		var key: Vector2 = _walk.key(_body, DT)
		if key == Vector2.ZERO:
			break
		_body.global_position += _body.global_basis * Vector3(key.x, 0.0, key.y) * _walk.speed * share * DT
		gone += DT
	return gone


func test_it_goes_the_distance_asked_the_way_asked() -> void:
	_body.rotation.y = -2.0  # whatever it looks at
	var way := Vector3(1.0, 0.4, -2.0)  # levelled with the ground
	assert_true(_walk.toward(_body, Vector3.UP, way, 1.3, 2.0, 5.0))
	assert_almost_eq(_go(3.0), 0.65, 0.02, "1.3 m at 2 m/s")
	assert_almost_eq(_body.global_position, Vector3(1.0, 0.0, -2.0).normalized() * 1.3, Vector3.ONE * 0.04)


func test_nowhere_to_go_is_no_walk() -> void:
	assert_false(_walk.toward(_body, Vector3.UP, Vector3.UP, 1.0, 2.0, 5.0), "straight up")
	assert_false(_walk.toward(_body, Vector3.UP, Vector3.RIGHT, 0.0, 2.0, 5.0), "no distance")


func test_ahead_goes_where_the_body_turns() -> void:
	_walk.ahead(_body, 0.48)
	for step in 240:
		_body.rotation.y += deg_to_rad(90.0) * DT
		assert_eq(_walk.key(_body, DT), AHEAD)
		_body.global_position -= _body.global_basis.z * _walk.speed * DT
	assert_lt(_body.global_position.length(), 0.05, "a turn a 4 s: back where it left")


func test_a_wall_ends_it() -> void:
	_walk.ahead(_body, 0.48)
	_walk.stall_s = 1.0
	_walk.stall_m = 0.15
	assert_almost_eq(_go(5.0), 5.0, DT, "nothing in the way")
	assert_between(_go(5.0, 0.05), 0.9, 2.1, "against a wall, however it rubs along it")


func test_it_lasts_no_longer_than_said() -> void:
	assert_true(_walk.toward(_body, Vector3.UP, Vector3.FORWARD, 100.0, 4.0, 1.5))
	assert_almost_eq(_go(9.0), 1.5, 0.05)


func test_another_frame() -> void:
	var truck := Node3D.new()
	add_child_autofree(truck)
	_walk.ahead(_body, 0.48)
	_go(0.3)
	_body.reparent(truck)
	assert_eq(_walk.key(_body, DT), AHEAD, "ahead is ahead there too")
	assert_true(_walk.toward(_body, Vector3.UP, Vector3.FORWARD, 9.0, 4.0, 9.0))
	_go(0.3)
	_body.reparent(_frame)
	assert_eq(_walk.key(_body, DT), Vector2.ZERO, "its way was the truck's")


## Going up a slope is going on; at the foot of a step the body is held.
func test_held_at_the_foot_of_a_step() -> void:
	_walk.ahead(_body, 0.48)
	_walk.stall_s = 1.0
	_walk.stall_m = 0.15
	_go(1.0)
	assert_false(_walk.is_held())
	_go(1.0, 0.8)
	assert_false(_walk.is_held(), "up a slope")
	_go(0.05, 0.0)
	assert_false(_walk.is_held(), "a tick or two is nothing")
	_go(0.1, 0.0)
	assert_true(_walk.is_held())
	_go(2.0 * DT)  # a key asks for a step, the next one sees it done
	assert_false(_walk.is_held(), "it is up there")
