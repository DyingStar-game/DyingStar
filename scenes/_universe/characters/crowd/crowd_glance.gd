extends SkeletonModifier3D

## A citizen close to someone turns their head to them now and then, and some greet them with a nod. Laid over the clip, walking
## or standing: one per puppet of CrowdNear, put to sleep when there is nobody to look at. Used by path (no class_name).

## Someone within this (m) is looked at.
const REACH_M := 4.5
## And within this of straight ahead (degrees): nobody looks behind them.
const SIDE_DEG := 80.0
## The most a head turns, sideways and up or down (degrees).
const TURN_DEG := 60.0
const NOD_DEG := 25.0
## One citizen out of this share never looks up; and one of this share of the others greets.
const SHY := 0.3
const GREETS := 0.4
const GREET_M := 3.0
const GREET_S := 0.9
const GREET_DEG := 14.0
## A look lasts about LOOK_S out of every PERIOD_S (s).
const PERIOD_S := 6.5
const LOOK_S := 2.8
## Of the turn, what the neck takes.
const NECK := 0.4
const _SALT_SHY := 60
const _SALT_GREETS := 61

var _neck := -1
var _head := -1
var _turn := Vector2.ZERO  # yaw to their left, pitch up (rad)
var _nod := 0.0
var _greeted := -1.0
var _shy := false
var _greets := false
var _time := 0.0


static func on(skeleton: Skeleton3D) -> SkeletonModifier3D:
	var made: SkeletonModifier3D = new()
	made._neck = skeleton.find_bone("neck_01") if skeleton.find_bone("neck_01") >= 0 else skeleton.find_bone("Neck")
	made._head = skeleton.find_bone("Head")
	made.name = "Glance"
	made.active = false
	skeleton.add_child(made)
	return made


## The puppet is now citizen [param citizen].
func become(crowd_seed: int, citizen: int) -> void:
	_shy = CrowdPlan.unit(crowd_seed, citizen, _SALT_SHY) < SHY
	_greets = CrowdPlan.unit(crowd_seed, citizen, _SALT_GREETS) < GREETS
	_time = CrowdLooks.phase_of(crowd_seed, citizen) * PERIOD_S
	_turn = Vector2.ZERO
	_nod = 0.0
	_greeted = -1.0
	active = false


## Yaw (to the left) and pitch (up) from a face to [param to], in the puppet's own frame (it faces +Z), or INF when they do not
## look there. Pure.
static func angles(to: Vector3) -> Vector2:
	var flat := Vector2(to.x, to.z).length()
	if flat > REACH_M or flat < 0.3:
		return Vector2.INF
	var yaw := atan2(to.x, to.z)
	if absf(yaw) > deg_to_rad(SIDE_DEG):
		return Vector2.INF
	var most := deg_to_rad(TURN_DEG)
	var up := deg_to_rad(NOD_DEG)
	return Vector2(clampf(yaw, -most, most), clampf(atan2(to.y, flat), -up, up))


## Once a frame: [param to] is the closest face from this one's eyes, in the puppet's frame (Vector3.INF: nobody). Returns
## whether they look at it.
func look(to: Vector3, delta: float) -> bool:
	_time += delta
	var seen := angles(to) if to != Vector3.INF and not _shy else Vector2.INF
	if seen == Vector2.INF:
		_greeted = -1.0 if _greeted > PERIOD_S * 4.0 else _greeted
	var looks := seen != Vector2.INF and fmod(_time, PERIOD_S) < LOOK_S
	_turn = _turn.lerp(seen if looks else Vector2.ZERO, 1.0 - exp(-6.0 * delta))
	if _greeted >= 0.0:
		_greeted += delta
	elif looks and _greets and to.length() < GREET_M and _turn.distance_to(seen) < 0.15:
		_greeted = 0.0
	_nod = sin(PI * _greeted / GREET_S) * deg_to_rad(GREET_DEG) if _greeted >= 0.0 and _greeted < GREET_S else 0.0
	active = _head >= 0 and (_turn.length_squared() > 0.0001 or _nod > 0.0)
	return looks


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	var pitch := _turn.y - _nod
	if _neck >= 0:
		_bend(skeleton, _neck, _turn.x * NECK, pitch * NECK)
		_bend(skeleton, _head, _turn.x * (1.0 - NECK), pitch * (1.0 - NECK))
	else:
		_bend(skeleton, _head, _turn.x, pitch)


## Turn [param bone] in the skeleton's frame, where the body faces +Z and its left is +X.
func _bend(skeleton: Skeleton3D, bone: int, yaw: float, pitch: float) -> void:
	var pose := skeleton.get_bone_global_pose(bone)
	pose.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -pitch) * pose.basis
	skeleton.set_bone_global_pose(bone, pose)
