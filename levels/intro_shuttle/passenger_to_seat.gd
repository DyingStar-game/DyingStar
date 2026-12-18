extends Node
## A standing passenger of the shuttle going back to their seat at the crew's call: they walk the way the
## cabin gives them (ShuttleCabin.STANDING), turning as they go, then sit down and are fitted to the seat as
## the seated ones are (ShuttleCabin.seat_move). Put under the passenger's Mannequin; played on this machine
## only, like the rest of the intro.

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")

## The walk clip's own pace (m/s, Mannequin.WALK_SPEED: the feet do not slide at it), how fast the body turns
## towards where it goes (per second), the blend between two clips and the time taken to sit down (s).
const WALK_SPEED := 1.0
const TURN_RATE := 6.0
const BLEND_S := 0.3
const SIT_S := 0.6
const CLIP_WALK := &"Walk"

## Seconds before setting off (so that two passengers do not rise as one).
var delay_s: float = 0.0

var _figure: Node3D = null
var _anim: AnimationPlayer = null
var _path: PackedVector3Array = PackedVector3Array()
var _seat: Array = []
var _leg: int = 0
var _set_off: bool = false
var _fit_in_s: float = -1.0


func _ready() -> void:
	_figure = get_parent() as Node3D
	_anim = _figure.get_node_or_null(^"Puppet/AnimationPlayer") as AnimationPlayer
	_path = _figure.get_meta(CabinScript.META_RETURN_PATH, PackedVector3Array())
	_seat = _figure.get_meta(CabinScript.META_RETURN_SEAT, [])
	if _anim == null or _seat.is_empty():
		queue_free()


func _process(delta: float) -> void:
	if not _set_off:
		delay_s -= delta
		if delay_s > 0.0:
			return
		_set_off = true
		_figure.remove_meta(CabinScript.META_ON_RAIL)  # off the rail: fit_passengers leaves them be
		_play(CLIP_WALK)
	if _leg < _path.size():
		_walk(delta)
		return
	if _fit_in_s > 0.0:
		_fit_in_s -= delta
		if _fit_in_s <= 0.0:
			_fit()
			queue_free()


## One step along the way, the body turning towards where it goes; down on the seat at its end.
func _walk(delta: float) -> void:
	var to: Vector3 = _path[_leg] - _figure.position
	to.y = 0.0
	var step: float = WALK_SPEED * delta
	if to.length() <= step:
		_figure.position = _path[_leg]
		_leg += 1
		if _leg == _path.size():
			_sit()
		return
	_figure.position += to.normalized() * step
	# A Mannequin faces its -Z: turned by y, it looks along (-sin y, 0, -cos y).
	_figure.rotation.y = lerp_angle(_figure.rotation.y, atan2(-to.x, -to.z), minf(TURN_RATE * delta, 1.0))


## Down on the seat: back onto it, facing the nose, in one of the seated clips; fitted once the pose is in.
func _sit() -> void:
	var at: Vector3 = CabinScript.seat_transform(_seat).origin
	var tween := _figure.create_tween().set_parallel()
	tween.tween_property(_figure, "position", at, SIT_S).set_trans(Tween.TRANS_SINE)
	tween.tween_property(_figure, "rotation:y", 0.0, SIT_S * 0.5)
	_play(CabinScript.SEATED_CLIPS[randi() % CabinScript.SEATED_CLIPS.size()])
	_figure.set_meta(CabinScript.META_SEAT_Z, CabinScript.row_z(int(_seat[0])))
	_fit_in_s = maxf(SIT_S, BLEND_S) + 0.1


## The hips on the cushion and the back on the backrest, as the passengers seated from the start.
func _fit() -> void:
	var found: Array[Node] = _figure.find_children("*", "Skeleton3D", true, false)
	var shuttle := _figure.get_parent().get_parent() as Node3D
	if found.is_empty() or shuttle == null:
		return
	_figure.position += CabinScript.seat_move(found[0] as Skeleton3D, shuttle.global_transform.affine_inverse(),
			float(_figure.get_meta(CabinScript.META_SEAT_Z)))


## [param clip] from now on, blended in: the Mannequin plays it again at its end and when seen again.
func _play(clip: StringName) -> void:
	if not _anim.has_animation(clip):
		return
	_figure.set(&"_playing", clip)
	_anim.speed_scale = 1.0
	_anim.play(clip, BLEND_S)
