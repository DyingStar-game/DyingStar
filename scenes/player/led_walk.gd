extends RefCounted
## A walk the server has a player's body do, as if the player held the key that takes it there: PlayerServer asks for that key at
## every step (key) and puts it over what the owner sends, so the ground, the step-up and every collision act as usual. The body
## goes one way, whatever it looks at (toward), or ahead of it, wherever it turns (ahead); for a distance, or until it is ended; and
## the walk is over as soon as something is in its way.

const HELD_S := 0.1  # a body that has not gone half its way for that long is held by something: a step to climb, or a wall

## How fast the body goes (m/s).
var speed: float = 0.0
## How long (s) the body may go without gaining more than that much ground (m) before it is taken for blocked.
var stall_s: float = 0.5
var stall_m: float = 0.2

var _toward := Vector3.ZERO  # in the frame the body stands in (its parent), level with the ground; zero: ahead of it
var _left_m: float = INF
var _left_s: float = INF
var _frame: Node = null
var _at := Vector3.ZERO  # where the body was at the last step, in that frame
var _gained_m: float = 0.0  # since the last check, and how long ago (s) that was
var _since_s: float = 0.0
var _held_s: float = 0.0


## Start for [param distance] m along the world direction [param dir], levelled with the ground by the body's [param up], and for
## [param most_s] s at most. False when that is no way to go.
func toward(body: Node3D, up: Vector3, dir: Vector3, distance: float, at_speed: float, most_s: float) -> bool:
	var frame := body.get_parent() as Node3D
	return frame != null and along(body, frame.global_basis.inverse() * (dir - up * dir.dot(up)), distance, at_speed, most_s)


## The same along [param way], level, in the frame the body stands in.
func along(body: Node3D, way: Vector3, distance: float, at_speed: float, most_s: float) -> bool:
	if distance <= 0.0 or way.length_squared() < 1.0e-6:
		return false
	speed = at_speed
	_toward = way.normalized()
	_left_m = distance
	_left_s = most_s
	_start(body)
	return true


## Start ahead of the body, wherever it turns, until the walk is ended.
func ahead(body: Node3D, at_speed: float) -> void:
	speed = at_speed
	_start(body)


## The walk key [param body] holds at this physics step of [param delta] s (x right, y back, as its owner's keys are sent); zero: the
## walk is over. Its time is the steps', not the clock's: a server that stalls has not blocked anybody.
func key(body: Node3D, delta: float) -> Vector2:
	var frame := body.get_parent() as Node3D
	_left_s -= delta
	if frame == null or _left_s <= 0.0:
		return Vector2.ZERO
	if frame != _frame:
		if _toward != Vector3.ZERO:
			return Vector2.ZERO  # its way was the other frame's
		_start(body)
	var gone: Vector3 = body.position - _at
	_at = body.position
	var gain: float = gone.length() if _toward == Vector3.ZERO else gone.dot(_toward)
	_gained_m += gain
	_held_s = 0.0 if gain > 0.5 * speed * delta else _held_s + delta
	if _gained_m >= _left_m:
		return Vector2.ZERO
	_since_s += delta
	if _since_s >= stall_s:
		if _gained_m < stall_m:
			return Vector2.ZERO  # against a block, a truck or a wall: as far as it goes
		_left_m -= _gained_m
		_start(body)
	return Vector2(0.0, -1.0) if _toward == Vector3.ZERO else key_toward(body.global_basis, frame.global_basis * _toward)


## Does something hold the body back at the foot of what it walks up to?
func is_held() -> bool:
	return _held_s > HELD_S


func _start(body: Node3D) -> void:
	_frame = body.get_parent()
	_at = body.position
	_gained_m = 0.0
	_since_s = 0.0


## The walk key that takes a body facing [param body_basis] along the world direction [param dir]: unit length, or zero when it points
## up or down.
static func key_toward(body_basis: Basis, dir: Vector3) -> Vector2:
	var local: Vector3 = body_basis.inverse() * dir
	var way := Vector2(local.x, local.z)
	return way.normalized() if way.length_squared() > 1.0e-6 else Vector2.ZERO
