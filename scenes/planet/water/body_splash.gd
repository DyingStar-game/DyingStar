class_name BodySplash
extends RefCounted
## What one body throws up of the water it meets (WaterSplashes), told from how it moves on the screen of whoever looks. One of these per
## body; it costs a look at the water now and then while there is none near.

## Drops a second for a metre of waterline, for each m/s past the first ones.
const SLOWEST := 1.6
const RATE := 170.0
const MOST_A_SECOND := 3000.0
## Farther than this from the eye (m) nothing of it would be seen.
const SEEN_M := 120.0
## A jump this fast is not a move but another place (m/s).
const TELEPORT := 200.0

var _watch := WaterWatch.new()
var _at := Vector3.INF
var _was := -INF
var _owed := 0.0


## [param body] is [param size] m wide, high and long, its lowest point [param foot] m under its own origin.
func update(body: Node3D, delta: float, size: Vector3, foot: float) -> void:
	var camera := body.get_viewport().get_camera_3d()
	if camera == null or delta <= 0.0 or camera.global_position.distance_to(body.global_position) > SEEN_M:
		_at = Vector3.INF
		return
	_watch.update(body, delta)
	var was := _was
	_was = _watch.depth + foot
	if _watch.place == null:
		_at = Vector3.INF
		return
	var frame := _watch.of.frame
	var at := frame.to_local(body.global_position)
	var before := _at
	_at = at
	if before == Vector3.INF or was == -INF or (_was <= 0.0 and was <= 0.0) or minf(_was, was) >= size.y:
		return
	var speed := (at - before) / delta - Vector3(_watch.wave.y, _watch.wave.z, _watch.wave.w) - _watch.place.current
	if speed.length() > TELEPORT:
		return
	var n := rate(speed.length(), size) * delta
	_owed += n
	if _owed < 1.0:
		return
	var up := at.normalized()
	var splashes := WaterSplashes.of(body)
	if splashes != null:
		splashes.strike(at.normalized() * (_watch.place.level + _watch.wave.x), speed, frame.global_basis.inverse() * -body.global_basis.z,
				size.x, size.z, up,
				int(_owed))
	_owed -= floorf(_owed)


## Drops a second thrown by a body of [param size] m that meets the water at [param speed] m/s.
static func rate(speed: float, size: Vector3) -> float:
	return minf(maxf(speed - SLOWEST, 0.0) * RATE * (size.x + size.z), MOST_A_SECOND)
