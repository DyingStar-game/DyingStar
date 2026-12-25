class_name BodyGaze
extends SkeletonModifier3D
## Turns a character towards who it looks at, as people do: the eyes jump there first (FaceLife looks at the same point), the
## head follows, and past what a neck turns with ease the chest comes along. Speaking, the head moves a little on its own.
## Runs after the feet (BodyIK) and before the arms' rigs, which reach from the shoulders as this one left them.
##
## Someone nobody steers (an NPC, a passenger of the intro) looks at whoever speaks near it, else at who has just come up, else at
## the nearest person before it, for a while, then away, then back. A player's avatar looks where its player looks (the replicated look,
## CharacterAnimator): it only gets the small moves of the head that speaks.
##
## People are told from one another by those present on this client: every rig is one, and the viewer behind the camera
## another. Nothing of this travels the network: two players need not see the same glance.
##
## Everything is in the SKELETON's space (metres, +Y up the body, +Z ahead of it), but for the points people look at,
## which come from the world once a frame: a few micrometres off, on a gaze a metre away and more.

## Someone is looked at from this near (m), or this near when they speak.
const NOTICE_M: float = 2.6
const LISTEN_M: float = 5.0
## And no further aside than this (radians) from straight ahead, standing or sitting, and walking.
const ASIDE_MOST: float = deg_to_rad(100.0)
const ASIDE_WALKING: float = deg_to_rad(45.0)
## Someone right beside counts as this many times further than ahead. Someone who has just come up counts as this much nearer,
## until one is used to them, after so long (s): that is who one looks at, not the neighbour of the next seat.
const BESIDE_FURTHER: float = 3.0
const NEW_NEARER: float = 0.35
const USED_AFTER_S: float = 6.0
## Someone who came up less than this ago (s) is looked at even from a look away.
const NEW_FOR_S: float = 1.0
## How often (s) one looks around for someone, and how long (s, from .. to) a look lasts, at who is there and at who speaks,
## and the look away between two.
const LOOK_AROUND_S: float = 0.25
const LOOK_S := Vector2(2.5, 6.0)
const LISTEN_S := Vector2(5.0, 11.0)
const AWAY_S := Vector2(1.5, 4.5)
## The head goes this share of the way, the eyes the rest; it turns and nods no further than this (radians).
const HEAD_SHARE: float = 0.85
const HEAD_YAW_MOST: float = deg_to_rad(62.0)
const HEAD_PITCH_MOST: float = deg_to_rad(28.0)
## Past this turn (radians) the chest takes a share of the rest, up to so much.
const CHEST_FROM: float = deg_to_rad(32.0)
const CHEST_SHARE: float = 0.5
const CHEST_MOST: float = deg_to_rad(28.0)
## How lively the head and the chest go there (1/s, a critically damped spring): some 0.35 s and 0.7 s to turn.
const HEAD_RATE: float = 9.0
const CHEST_RATE: float = 4.5
## What is left of a turn (radians, squared, and its speed) once the head is back.
const STILL: float = 1e-7
## Seconds after the eyes that the head starts.
const HEAD_AFTER_S: float = 0.09
## How a head moves while its owner speaks, nodding (x), turning (y) and tilting (z): the spread (degrees), and how long a
## movement lasts (s). Median over 768 sentences of 24 actors (RAVDESS).
const SPEAKING_DEG := Vector3(1.9, 1.2, 0.8)
const SPEAKING_S := Vector3(0.4, 0.33, 0.46)
## From the head's joint to between the eyes, in the head's rest frame (m), as FaceLife has it.
const EYES_FROM_HEAD := Vector3(0.0, 0.09, 0.08)
## Shares of the chest's turn taken by each bone of the back, and of the head's by the neck.
const BACK: Array = [["Spine", 0.35], ["Chest", 0.35], ["UpperChest", 0.3]]
const NECK_SHARE: float = 0.4

## Everyone who can be looked at on this client.
static var _present: Array[BodyGaze] = []

## Whether this body is near enough to look, and be looked at (drive). Its rig is active only while its head has something to do.
var present: bool = false
## Whether this one looks at people by itself (an NPC, a passenger); a player's avatar does not.
var looks_around: bool = false
## Whether it walks: it then looks at people only when they are nearly ahead.
var walking: bool = false
## Our own body: the others look at the eye behind the camera, not at this one.
var is_ours: bool = false
## The face whose eyes look with the head, and whose voice makes the head move (may be null). It reads the head's turn here.
var face: FaceLife = null:
	set(value):
		face = value
		if face != null:
			face.body_gaze = self

var _weight: float = 0.0  # as drive last had it
var _head: int = -1
var _neck: int = -1
var _back: Array = []  # [bone, share] of each bone of BACK the rig has
var _rng := RandomNumberGenerator.new()
var _at: BodyGaze = null  # who is looked at (null and _at_viewer: the one behind the camera)
var _at_viewer: bool = false
var _look_for: float = 0.0  # how long this look, or this look away, still lasts (s)
var _away: bool = false
var _around_in: float = 0.0
var _around_since: float = 0.0  # s since it last looked around
var _known: Dictionary = {}  # who is near: instance id (0: the one behind the camera) -> for how long (s)
var _since: float = 0.0  # s since the look began: the head waits a little
var _head_turn := Vector2.ZERO  # yaw and pitch added to the clip's head, now (radians), and their speed
var _head_speed := Vector2.ZERO
var _chest_turn: float = 0.0
var _chest_speed: float = 0.0
var _talk: Array = []  # three FaceLife.Drift: nod, turn, tilt
var _talking: float = 0.0  # 0..1
var _shown_turn: Basis = Basis.IDENTITY  # the head's turn from its rest as last shown
var _shown_eyes: Vector3 = Vector3.ZERO  # and where its eyes were, skeleton's space
var _shown_chest: Basis = Basis.IDENTITY  # and how its chest was
var _measured: bool = false
var _head_from_rest: Basis = Basis.IDENTITY  # what takes the head's rest off its pose, and the chest's
var _chest_from_rest: Basis = Basis.IDENTITY


## Build the rig under [param skeleton]. Null on a rig without a head.
static func attach(skeleton: Skeleton3D) -> BodyGaze:
	if skeleton == null or skeleton.find_bone("Head") == -1:
		return null
	var rig := BodyGaze.new()
	rig.name = "BodyGaze"
	rig._head = skeleton.find_bone("Head")
	rig._neck = skeleton.find_bone("Neck")
	for part: Array in BACK:
		if skeleton.find_bone(part[0]) != -1:
			rig._back.append([skeleton.find_bone(part[0]), part[1]])
	rig._rng.seed = hash(rig.get_instance_id())
	for _k in 3:
		rig._talk.append(FaceLife.Drift.new())
	skeleton.rest_updated.connect(rig._on_rest_updated)
	skeleton.add_child(rig)
	rig.active = false
	return rig


func _enter_tree() -> void:
	if not _present.has(self):
		_present.append(self)


func _exit_tree() -> void:
	_present.erase(self)


## Whether this person speaks now.
func is_speaking() -> bool:
	return face != null and face.is_speaking()


## Where this person's eyes are, in the world.
func eyes_in_world() -> Vector3:
	var skeleton: Skeleton3D = get_skeleton()
	if skeleton == null:
		return Vector3.INF
	return skeleton.global_transform * (_shown_eyes if active and _shown_eyes != Vector3.ZERO
			else skeleton.get_bone_global_pose(_head).origin + EYES_FROM_HEAD)


## The head as last shown, in the skeleton's space: how it is turned from its rest, and between its eyes. A skeleton read
## out of its modifiers gives the clip's head: FaceLife turns the eyes from this one.
func head_shown() -> Transform3D:
	return Transform3D(_shown_turn, _shown_eyes)


## How far (radians, to its left) the head was turned on the chest, as last shown.
func neck_turned() -> float:
	return FaceLife.head_yaw(_shown_chest.orthonormalized() * _chest_from_rest, _shown_turn) if not _back.is_empty() else 0.0


## Once a frame, before the skeleton is posed: [param weight] 0 (the clip alone) .. 1. [param viewer]: the eye behind the
## camera, in the world (INF: none, or its own body's).
func drive(weight: float, viewer: Vector3, delta: float) -> void:
	if weight != _weight:
		_weight = weight
		influence = weight
		present = weight > 0.0
		if not present:
			_known.clear()
			_see(null, false)
			_rest()
	if not present:
		return
	if looks_around:
		_look_around(viewer, delta)
	_since += delta
	var moves: bool = _at != null or _at_viewer or is_speaking() or _talking > 0.0 or _head_turn.length_squared() \
			+ _head_speed.length_squared() + _chest_turn * _chest_turn + _chest_speed * _chest_speed >= STILL
	if moves:
		if not active:
			active = true
	elif active:
		_rest()


## Nobody sees this body any more: its head stays as it is turned, for when they do again (drive), and costs nothing. It can still
## be looked at.
func pause() -> void:
	active = false


## The head is the clip's, and costs nothing.
func _rest() -> void:
	active = false
	_head_turn = Vector2.ZERO
	_head_speed = Vector2.ZERO
	_chest_turn = 0.0
	_chest_speed = 0.0
	_shown_eyes = Vector3.ZERO
	if face != null and looks_around:
		face.has_gaze_point = false


## Choose who to look at: whoever speaks near, else who has just come up, else the nearest ahead; look for a while, then away,
## then back.
func _look_around(viewer: Vector3, delta: float) -> void:
	_look_for -= delta
	_around_in -= delta
	_around_since += delta
	if _around_in > 0.0:
		return
	_around_in = LOOK_AROUND_S * _rng.randf_range(0.8, 1.2)
	var skeleton: Skeleton3D = get_skeleton()
	var from_world: Transform3D = skeleton.global_transform.affine_inverse()
	var eyes: Vector3 = _shown_eyes if _shown_eyes != Vector3.ZERO else skeleton.get_bone_global_pose(_head).origin
	var best: BodyGaze = null
	var best_viewer: bool = false
	var best_far: float = INF
	var best_speaks: bool = false
	if viewer.is_finite():
		best_far = _worth(from_world * viewer - eyes, VoiceMeter.own_level > 0.05, 0)
		best_viewer = best_far < INF
		best_speaks = VoiceMeter.own_level > 0.05
	for other in _present:
		if not is_instance_valid(other) or other == self or other.is_ours or not other.present:
			continue
		var speaks: bool = other.is_speaking()
		var far: float = _worth(from_world * other.eyes_in_world() - eyes, speaks, other.get_instance_id())
		if far < best_far:
			best_far = far
			best = other
			best_viewer = false
			best_speaks = speaks
	_around_since = 0.0
	var same: bool = best_far < INF and best == _at and best_viewer == _at_viewer
	if best_far == INF:
		_see(null, false)
	elif not same and (not _away or _known[best.get_instance_id() if best != null else 0] < NEW_FOR_S):
		_away = false
		_see(best, best_viewer)
		var span: Vector2 = LISTEN_S if best_speaks else LOOK_S
		_look_for = _rng.randf_range(span.x, span.y)
	elif _look_for <= 0.0:
		_away = not _away
		if _away:
			_see(null, false)
		else:
			_see(best, best_viewer)
		var span: Vector2 = AWAY_S if _away else (LISTEN_S if best_speaks else LOOK_S)
		_look_for = _rng.randf_range(span.x, span.y) * (0.5 if _away and best_speaks else 1.0)


func _see(who: BodyGaze, viewer: bool) -> void:
	if who != _at or viewer != _at_viewer:
		_since = 0.0
	_at = who
	_at_viewer = viewer


## How far (m) [param who] (instance id, 0: the one behind the camera), [param to] away (skeleton's space, from the eyes), counts,
## INF when they are not looked at: one who speaks is noticed from further, and before the others.
func _worth(to: Vector3, speaks: bool, who: int) -> float:
	var far: float = to.length()
	var aside: float = absf(atan2(to.x, to.z))
	if far < 0.25 or far > (LISTEN_M if speaks else NOTICE_M) or aside > (ASIDE_WALKING if walking else ASIDE_MOST):
		_known.erase(who)
		return INF
	var known_for: float = _known[who] + _around_since if _known.has(who) else 0.0
	_known[who] = known_for
	return counts_as(far, aside, speaks, known_for)


## How far (m) someone counts who is [param far] (m), [param aside] (radians) from straight ahead, and has been near for
## [param known_for] (s). Pure.
static func counts_as(far: float, aside: float, speaks: bool, known_for: float) -> float:
	var beside: float = aside / (PI / 2.0)
	return far * (1.0 + (BESIDE_FURTHER - 1.0) * beside * beside) * (0.3 if speaks else 1.0) \
			* lerpf(NEW_NEARER, 1.0, minf(known_for / USED_AFTER_S, 1.0))


## What is looked at now, in the world; INF: nothing.
func _looked_at(viewer: Vector3) -> Vector3:
	if _at_viewer:
		return viewer
	return _at.eyes_in_world() if is_instance_valid(_at) and _at.present else Vector3.INF


func _process_modification_with_delta(delta: float) -> void:
	var skeleton: Skeleton3D = get_skeleton()
	if skeleton == null or delta <= 0.0:
		return
	if not _measured:
		_measure(skeleton)
	var head: Transform3D = skeleton.get_bone_global_pose(_head)
	var turn: Basis = head.basis.orthonormalized() * _head_from_rest
	var ahead: Vector3 = turn * Vector3.BACK  # (at rest a face looks along +Z)
	var seen: Vector3 = _looked_at(_viewer_now() if _at_viewer else Vector3.INF)
	var goal := Vector2.ZERO
	var chest_goal: float = 0.0
	if seen.is_finite():
		var to: Vector3 = skeleton.global_transform.affine_inverse() * seen - (head.origin + turn * EYES_FROM_HEAD)
		var goals: Vector3 = turns_towards(to, Vector2(atan2(ahead.x, ahead.z), asin(clampf(ahead.y, -1.0, 1.0))))
		if _since > HEAD_AFTER_S:
			goal = Vector2(goals.x, goals.y)
			chest_goal = goals.z
	_spring(delta, goal, chest_goal)
	_talking = move_toward(_talking, 1.0 if is_speaking() else 0.0, delta * 4.0)
	_shown_turn = _turn_head(skeleton, _turn_back(skeleton) * ahead, delta) * turn
	_shown_eyes = skeleton.get_bone_global_pose(_head).origin + _shown_turn * EYES_FROM_HEAD
	if not _back.is_empty():
		_shown_chest = skeleton.get_bone_global_pose(_back[-1][0]).basis
	if face != null and looks_around:
		face.has_gaze_point = seen.is_finite()
		face.gaze_point = seen


func _on_rest_updated() -> void:
	_measured = false


## The turns that bring the head's and the chest's rest back to the skeleton's axes.
func _measure(skeleton: Skeleton3D) -> void:
	_measured = true
	_head_from_rest = skeleton.get_bone_global_rest(_head).basis.orthonormalized().inverse()
	if not _back.is_empty():
		_chest_from_rest = skeleton.get_bone_global_rest(_back[-1][0]).basis.orthonormalized().inverse()


## The one behind the camera, INF on a client with none.
func _viewer_now() -> Vector3:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return camera.global_position if camera != null else Vector3.INF


## What to add to a head the clip points [param clip] (yaw, pitch, radians) to look [param to] (from the eyes, skeleton's
## space): x its yaw, y its pitch, z the chest's yaw, which the head's comes on top of. Pure.
static func turns_towards(to: Vector3, clip: Vector2) -> Vector3:
	if to.length_squared() < 1e-6:
		return Vector3.ZERO
	var yaw: float = atan2(to.x, to.z)
	var pitch: float = asin(clampf(to.normalized().y, -1.0, 1.0))
	var chest: float = signf(yaw) * clampf((absf(yaw) - CHEST_FROM) * CHEST_SHARE, 0.0, CHEST_MOST)
	var head_yaw: float = clampf((yaw - chest) * HEAD_SHARE, -HEAD_YAW_MOST, HEAD_YAW_MOST) - clip.x
	var head_pitch: float = clampf(pitch * HEAD_SHARE, -HEAD_PITCH_MOST, HEAD_PITCH_MOST) - clip.y
	return Vector3(head_yaw, head_pitch, chest)


## The head and the chest on their way to [param goal] and [param chest_goal], without overshoot.
func _spring(delta: float, goal: Vector2, chest_goal: float) -> void:
	var step: float = minf(delta, 0.05)
	_head_speed += ((goal - _head_turn) * HEAD_RATE * HEAD_RATE - _head_speed * 2.0 * HEAD_RATE) * step
	_head_turn += _head_speed * step
	_chest_speed += ((chest_goal - _chest_turn) * CHEST_RATE * CHEST_RATE - _chest_speed * 2.0 * CHEST_RATE) * step
	_chest_turn += _chest_speed * step


## The back turns about the body's up, each bone its share. Returns that whole turn.
func _turn_back(skeleton: Skeleton3D) -> Basis:
	if absf(_chest_turn) < 1e-4:
		return Basis.IDENTITY
	for part: Array in _back:
		var pose: Transform3D = skeleton.get_bone_global_pose(part[0])
		pose.basis = Basis(Vector3.UP, _chest_turn * float(part[1])) * pose.basis
		skeleton.set_bone_global_pose(part[0], pose)
	return Basis(Vector3.UP, _chest_turn)


## The neck then the head, each its share of the turn and the nod, and what speaking adds, from where the face looks now
## ([param ahead]). Returns the whole turn, the back's included.
func _turn_head(skeleton: Skeleton3D, ahead: Vector3, delta: float) -> Basis:
	var whole := Basis(Vector3.UP, _chest_turn)
	var nod: float = _head_turn.y
	var yaw: float = _head_turn.x
	var tilt: float = 0.0
	if _talking > 0.0:
		var moved := Vector3(_talk[0].step(delta, SPEAKING_S.x, _rng), _talk[1].step(delta, SPEAKING_S.y, _rng),
				_talk[2].step(delta, SPEAKING_S.z, _rng)) * SPEAKING_DEG * (PI / 180.0) * _talking
		nod += moved.x
		yaw += moved.y
		tilt = moved.z
	if absf(nod) + absf(yaw) + absf(tilt) < 1e-4:
		return whole
	for bone: int in [_neck, _head]:
		if bone == -1:
			continue
		var share: float = 1.0 if _neck == -1 else (NECK_SHARE if bone == _neck else 1.0 - NECK_SHARE)
		# The nod about the axis across the face, wherever the head points by now.
		var turned := Basis(Vector3.UP, yaw * share)
		ahead = turned * ahead
		var across: Vector3 = Vector3.UP.cross(ahead)
		across = across.normalized() if across.length_squared() > 1e-6 else Vector3.RIGHT
		turned = Basis(ahead, tilt * share) * Basis(across, -nod * share) * turned
		ahead = Basis(across, -nod * share) * ahead
		var pose: Transform3D = skeleton.get_bone_global_pose(bone)
		pose.basis = turned * pose.basis
		skeleton.set_bone_global_pose(bone, pose)
		whole = turned * whole
	return whole
