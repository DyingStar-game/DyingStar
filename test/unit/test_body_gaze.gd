extends GutTest
## A character's gaze (BodyGaze): the head goes to who stands near, the chest helps past what a neck turns with ease, both come
## back; a head that speaks moves as much as actors' do; and the eyes start from the head as it is shown.

const DT: float = 1.0 / 60.0

var _rigs: Array[BodyGaze] = []
var _skeletons: Array[Skeleton3D] = []
var _shown: Dictionary = {}  # each one's head as shown, before the clip's pose came back


class Talker:
	extends FaceLife

	func is_speaking() -> bool:
		return true


func before_each() -> void:
	_rigs.clear()
	_skeletons.clear()


## Someone standing at [param at], turned by [param yaw] degrees to their left from facing +Z; their gaze's rig.
func _someone(at: Vector3, yaw: float) -> BodyGaze:
	var puppet: Node3D = (load("res://scenes/_universe/characters/humanoids/human_puppet.tscn") as PackedScene).instantiate()
	puppet.position = at
	puppet.basis = Basis(Vector3.UP, deg_to_rad(yaw))
	add_child_autofree(puppet)
	var anim: AnimationPlayer = puppet.get_node("AnimationPlayer")
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	anim.play("ds_idle")
	anim.advance(0.5)
	var skeleton: Skeleton3D = puppet.find_children("*", "Skeleton3D", true, false)[0]
	var rig: BodyGaze = BodyGaze.attach(skeleton)
	rig._rng.seed = 7
	_rigs.append(rig)
	_skeletons.append(skeleton)
	return rig


## [param seconds] go by: everyone's rig runs over the pose their clip holds.
func _live(seconds: float) -> void:
	for frame in int(seconds / DT):
		for i in _rigs.size():
			_rigs[i].drive(1.0, Vector3.INF, DT)
			var skeleton: Skeleton3D = _skeletons[i]
			var clip: Array = _pose_of(skeleton)
			_rigs[i]._process_modification_with_delta(DT)
			_shown[i] = skeleton.get_bone_global_pose(_rigs[i]._head)
			_put(skeleton, clip)


func _pose_of(skeleton: Skeleton3D) -> Array:
	return range(skeleton.get_bone_count()).map(func(b: int) -> Quaternion: return skeleton.get_bone_pose_rotation(b))


func _put(skeleton: Skeleton3D, pose: Array) -> void:
	for b in pose.size():
		skeleton.set_bone_pose_rotation(b, pose[b])


## How far (degrees) the head of person [param i] points from the eyes of person [param at].
func _off(i: int, at: int) -> float:
	var skeleton: Skeleton3D = _skeletons[i]
	var turn: Basis = _rigs[i].head_shown().basis
	var to: Vector3 = skeleton.global_transform.affine_inverse() * _rigs[at].eyes_in_world() - _rigs[i].head_shown().origin
	return rad_to_deg((turn * Vector3.BACK).angle_to(to))


func test_the_chest_helps_a_neck_that_turns_far() -> void:
	assert_eq(BodyGaze.turns_towards(Vector3(0, 0, 2), Vector2.ZERO), Vector3.ZERO, "straight ahead: nothing to turn")
	var near: Vector3 = BodyGaze.turns_towards(Vector3(sin(0.4), 0, cos(0.4)), Vector2.ZERO)
	assert_almost_eq(near.x, 0.4 * BodyGaze.HEAD_SHARE, 0.001, "a little aside: the head goes most of the way, the eyes the rest")
	assert_eq(near.z, 0.0, "the chest stays")
	var far: Vector3 = BodyGaze.turns_towards(Vector3(1, 0, 0), Vector2.ZERO)
	assert_almost_eq(far.z, minf((PI / 2 - BodyGaze.CHEST_FROM) * BodyGaze.CHEST_SHARE, BodyGaze.CHEST_MOST), 0.001, "beside: the chest too")
	assert_between(far.x + far.z, deg_to_rad(70.0), PI / 2, "together nearly there")
	assert_almost_eq(BodyGaze.turns_towards(Vector3(-1, 0, 0), Vector2.ZERO).z, -far.z, 0.001, "alike on the other side")
	assert_almost_eq(BodyGaze.turns_towards(Vector3(0, 0, 2), Vector2(0.2, -0.1)).x, -0.2, 0.001, "a clip's own turn is taken off")


func test_looks_at_who_stands_near_then_back() -> void:
	_someone(Vector3.ZERO, 0.0).looks_around = true
	_someone(Vector3(1.0, 0.0, 1.2), 220.0)
	_live(1.5)
	assert_true(_rigs[0]._at == _rigs[1], "looked at")
	assert_lt(_off(0, 1), 9.0, "the head points at them, the eyes do the rest")
	assert_gt(rad_to_deg(_rigs[0].neck_turned()), 15.0, "turned to its left")
	_skeletons[1].owner.position = Vector3(8.0, 0.0, 8.0)
	_live(2.5)
	assert_null(_rigs[0]._at, "gone: nobody to look at")
	assert_almost_eq(_rigs[0]._head_turn.length(), 0.0, 0.02, "and the head is the clip's again")


func test_does_not_look_behind_nor_far() -> void:
	_someone(Vector3.ZERO, 0.0).looks_around = true
	_someone(Vector3(0.3, 0.0, -1.0), 0.0)
	_someone(Vector3(0.0, 0.0, 4.0), 180.0)
	_live(1.0)
	assert_null(_rigs[0]._at)
	_rigs[2].face = autofree(Talker.new())
	_live(1.0)
	assert_true(_rigs[0]._at == _rigs[2], "one who speaks is noticed from further")


func test_who_comes_up_is_looked_at_before_the_neighbour() -> void:
	_someone(Vector3.ZERO, 0.0).looks_around = true
	_someone(Vector3(0.6, 0.0, 0.0), 0.0)  # sitting beside, for a while
	_live(BodyGaze.USED_AFTER_S + 1.0)
	_rigs[0]._away = true  # looking elsewhere just then
	_rigs[0]._see(null, false)
	_rigs[0]._look_for = 60.0
	_live(0.5)
	assert_null(_rigs[0]._at, "the neighbour does not call it back")
	_someone(Vector3(-0.9, 0.0, 1.2), 140.0)
	_live(0.5)
	assert_true(_rigs[0]._at == _rigs[2], "the one who comes up does")
	assert_lt(BodyGaze.counts_as(1.5, 0.6, false, 0.0), BodyGaze.counts_as(0.6, PI / 2, false, 60.0))
	assert_lt(BodyGaze.counts_as(1.2, 0.0, true, 60.0), BodyGaze.counts_as(1.4, 0.6, false, 0.0),
			"but not from one who speaks")


func test_ours_is_not_looked_at() -> void:
	_someone(Vector3.ZERO, 0.0).looks_around = true
	_someone(Vector3(0.0, 0.0, 1.2), 180.0).is_ours = true
	_live(1.0)
	assert_null(_rigs[0]._at, "the others look at the eye behind the camera instead")


func test_a_head_that_speaks_moves_as_actors_heads_do() -> void:
	var rig: BodyGaze = _someone(Vector3.ZERO, 0.0)
	rig.face = autofree(Talker.new())
	_live(0.5)
	var still: Basis = _skeletons[0].get_bone_global_rest(rig._head).basis.orthonormalized()
	var seen: Array[Vector3] = []
	for k in 1500:
		_live(DT * 2.0)
		var turn: Basis = _shown[0].basis.orthonormalized() * still.inverse()
		var ahead: Vector3 = turn * Vector3.BACK
		seen.append(Vector3(asin(ahead.y), atan2(ahead.x, ahead.z), atan2(turn.x.y, turn.y.y)) * (180.0 / PI))
	var mean := Vector3.ZERO
	for v in seen:
		mean += v / seen.size()
	var spread := Vector3.ZERO
	for v in seen:
		spread += (v - mean) * (v - mean) / seen.size()
	for axis in 3:
		assert_between(sqrt(spread[axis]) / BodyGaze.SPEAKING_DEG[axis], 0.45, 1.3, "axis %d: %.2f degrees" % [axis, sqrt(spread[axis])])


func test_the_eyes_start_from_the_head_as_shown() -> void:
	var rig: BodyGaze = _someone(Vector3.ZERO, 0.0)
	rig.looks_around = true
	var face: FaceLife = autofree(FaceLife.new())
	rig.face = face
	assert_true(face.body_gaze == rig, "the face knows the rig that turns its head")
	_someone(Vector3(1.3, 0.0, 1.0), 200.0)
	_live(1.5)
	var clip: Basis = _skeletons[0].get_bone_global_pose(rig._head).basis.orthonormalized() \
			* _skeletons[0].get_bone_global_rest(rig._head).basis.orthonormalized().inverse()
	assert_gt(rad_to_deg((clip * Vector3.BACK).angle_to(rig.head_shown().basis * Vector3.BACK)), 20.0,
			"read outside of its modifiers, the skeleton still has the clip's head")
	assert_true(face.has_gaze_point, "the eyes look at the same person")
	assert_lt(face.gaze_point.distance_to(_rigs[1].eyes_in_world()), 0.05)
