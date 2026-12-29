extends RefCounted

## Makes filmed clips follow one another without a jump. A loop ends on the very pose it starts on; a clip played between two
## others starts on the pose the one ends on and ends on the pose the other starts on, moving as fast as they do there.
##
## `chain` does it all from what is asked of each take (the keys of mocap_edit_build.gd's trims.json):
##   "start", "end"    the seconds to keep. The cut is made inside them, where the poses to join are nearest.
##   "loop"            true: as much of them as closes well; "stride": one full cycle of a walk, a left and a right step.
##   "starts_like"     (a loop) the clip whose pose it starts nearest to: a walk starts as one foot passes by the other, which
##                     is where it looks most like standing, and with the foot on the ground where that clip has it.
##   "from", "to"      the loops played before and after it.
##   "take"            (a loop) the clip whose take it is cut from: it stands where that one leaves the body at that moment.
##
## A foot on the ground is never moved to make two poses meet (on a treadmill it goes with the belt): two takes' feet are not
## at the same place, and what separates them is made up while the foot is in the air. One that never leaves the ground is
## where the other clip has it for the whole take, or creeps there over the take, too slowly to be seen. The rest of the body
## eases from one pose to the other in a second or so, and the legs are bent again to reach the feet, the knees as filmed: it is
## the hips that give way (as KeypointsMotion has it). Hands that hold a box keep the box's width between them.

const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const MocapRig := preload("res://test/animation/mocap_rig.gd")

## The joints two poses are compared by; the ankles come last.
const JOINTS: Array[StringName] = [
	&"Hips", &"Chest", &"Neck", &"Head", &"LeftUpperArm", &"RightUpperArm", &"LeftLowerArm", &"RightLowerArm", &"LeftHand",
	&"RightHand", &"LeftUpperLeg", &"RightUpperLeg", &"LeftLowerLeg", &"RightLowerLeg", &"LeftFoot", &"RightFoot",
]
## Of JOINTS, those before this one are the trunk, the head and the arms.
const LEGS_FROM := 10
## A difference of speed counts as this much of a difference of place (m for 1 m/s) when choosing where to cut.
const SPEED_COST := 0.08
## Leaving out a second of what was asked for counts as this much of a gap (m).
const TRIM_COST := 0.02
const LOOP_TRIM_COST := 0.002
## A loop keeps at least this share of the seconds asked for (unless one stride is wanted).
const LOOP_MIN_SHARE := 0.6
## Several strides of a walk may close better than one: that is no reason to keep them, up to this much (m).
const STRIDE_SLACK_M := 0.005
## How far inside the seconds asked for a clip's end is looked for (s): standing, walking (where it takes the right step).
const SEARCH_S := 1.0
const SEARCH_WALK_S := 2.0
## The body is brought from one clip's pose to the other's at this speed (m/s, on average, for the joint furthest off), in
## no less than x and no more than y seconds.
const EASE_SPEED := 0.04
const EASE_S := Vector2(0.8, 1.8)
## A difference of speed between the two clips is made up in this time (s). Over the whole ease, what little a filmed joint
## trembles would send it a centimetre away and back.
const SPEED_S := 0.4
## A foot on the ground in one clip and in the air in the other leaves the ground, or lands, in this time (s), going into the
## other clip at this share of its speed there: a foot swinging at a walk's full speed takes a run-up nobody takes to set off.
const STEP_S := 0.4
const STEP_SPEED := 0.6
## The leg of such a foot does not hold the hips back: once it is this short of straight (m), the heel comes up.
const STEP_SLACK_M := 0.001
## An ankle less than this above where it is on a foot standing flat (m), and slower than this over the ground (m/s): the foot
## is on the ground.
const PLANTED_M := 0.02
const PLANTED_SPEED := 0.3
## A foot makes up for what separates two clips as it moves over the ground faster than x (m/s), y being what a still one counts for.
const MAKE_UP_SPEED := Vector2(0.10, 0.005)
## Two wrists nearer than this (m) in both clips hold something between them.
const HOLDING_M := 0.45
## Feet that travel slower than this (m/s) while on the ground are not on a treadmill.
const BELT_SPEED := 0.15
## What a written animation says of the ground under its feet (m/s): how fast a character that plays it has to go for them not to
## slide. The game reads it (CharacterAnimator).
const GROUND_SPEED := CharacterAnimationSet.GROUND_SPEED
## And of the feet: they are exactly where a flat ground is, on it or above it. The game then leaves them there (BodyIK.grounded).
const GROUNDED := CharacterAnimationSet.GROUNDED


## The character's bones, once.
class Rig extends RefCounted:
	var skeleton: Skeleton3D
	var order: PackedInt32Array  # every bone after its parent
	var hips: int
	var hips_parent: Transform3D = Transform3D()  # at rest, skeleton space
	var joints: PackedInt32Array = []
	var feet: PackedInt32Array = []
	var leg: Vector2  # thigh, shin: lengths (m)
	var toes: PackedVector3Array = []  # left, right: the tip of the foot, on the sole, as the foot's bone has it
	var balls: PackedVector3Array = []  # left, right: where the toes bend: how far ahead of the ankle, how far below (m), which way (rad)
	var limits: Dictionary  # see KeypointsMotion.joint_frames
	var ankle: float  # its height on a foot standing flat (m)

	func _init(of: Skeleton3D) -> void:
		skeleton = of
		order = MocapRig.parents_first(of)
		hips = of.find_bone(&"Hips")
		var parent: int = of.get_bone_parent(hips)
		if parent != -1:
			hips_parent = of.get_bone_global_rest(parent)
		for joint in JOINTS:
			joints.append(of.find_bone(joint))
		feet = joints.slice(JOINTS.size() - 2)
		var points: PackedVector3Array = KeypointsMotion.rest_keypoints(of)
		limits = KeypointsMotion.joint_frames(of, points, KeypointsMotion.level_axes(of))
		for side in 2:
			var tip: Vector3 = (points[KeypointsMotion.L_BIG_TOE + side * 3] + points[KeypointsMotion.L_SMALL_TOE + side * 3]) * 0.5
			tip.y = 0.0
			toes.append(of.get_bone_global_rest(feet[side]).affine_inverse() * tip)
			var ankle_at: Vector3 = of.get_bone_global_rest(feet[side]).origin
			var ball: Vector3 = MocapRig.bone_origin(of, StringName(KeypointsMotion.SIDES[side] + "Toes")) - ankle_at
			balls.append(Vector3(Vector2(ball.x, ball.z).length(), ankle_at.y, atan2(ball.x, ball.z)))
		ankle = MocapRig.bone_origin(of, &"LeftFoot").y
		leg = Vector2(of.get_bone_rest(of.find_bone(&"LeftLowerLeg")).origin.length(), of.get_bone_rest(feet[0]).origin.length())


## A clip as the character's bones, frame by frame, in skeleton space (metres, Y up, the character facing +Z).
class Clip extends RefCounted:
	var fps: float = 30.0
	var frames: int = 0
	var hips: PackedVector3Array = []
	var turns: Array[Dictionary] = []  # per frame: bone -> rotation relative to its parent
	var joints: Array[PackedVector3Array] = []  # per frame: where each of JOINTS is
	var feet: Array = [[], []]  # left, right: per frame, the ankle's place and the foot's rotation (Transform3D)
	var holds: PackedVector3Array = []  # per frame: how much the left knee bends, and the right one (rad), how far apart the wrists are
	var belt: Vector3 = Vector3.ZERO  # what the ground does under the feet (m/s): a treadmill's belt
	var loops: bool = false  # the last frame is the first one
	var grounded: bool = false  # see GROUNDED


## A pose and how it moves: what two clips have in common where they meet.
class Pose extends RefCounted:
	var hips: Vector3
	var hips_speed: Vector3
	var turns: Dictionary = {}
	var spins: Dictionary = {}  # bone -> its rotation per second, about its own axes (rad/s)
	var joints: PackedVector3Array = []
	var speeds: PackedVector3Array = []
	var feet: Array[Transform3D] = []
	var feet_speed: Array[Vector3] = []
	var feet_spin: Array[Vector3] = []  # about the skeleton's axes (rad/s)
	var holds: Vector3  # see Clip.holds
	var holds_speed: Vector3
	var planted: Array[bool] = []


## Cuts and joins the takes (name -> Clip, whole) as `wishes` (name -> Dictionary, see the top) asks. Returns
## {"clips": name -> Clip, "notes": name -> what was done, for the log, "error": ""}.
static func chain(takes: Dictionary, wishes: Dictionary, rig: Rig) -> Dictionary:
	var done: Dictionary = {"clips": {}, "notes": {}, "error": _find_mistake(takes, wishes)}
	if done["error"] != "":
		return done
	var cuts: Dictionary = {}
	for step in 3:  # the loops others start like, the loops that start like another, the clips played between them
		for clip_name in wishes:
			var wish: Dictionary = wishes[clip_name]
			var turn: int = 2 if not is_loop(wish) else (1 if wish.has("starts_like") else 0)
			if turn != step:
				continue
			var take: Clip = takes[clip_name]
			var window: Vector2i = _window(take, wish)
			prepare(take, window, rig)
			var cut: Vector2i
			var like: Pose = _pose_of(done["clips"], wish, "starts_like", rig)
			if step < 2:
				cut = find_loop(take, window, str(wish["loop"]) == "stride", like)
				done["clips"][clip_name] = close_loop(take, cut, rig)
				if like != null:
					_stand_where(done["clips"][clip_name], like, rig)
			else:
				var from: Pose = _pose_of(done["clips"], wish, "from", rig)
				var to: Pose = _pose_of(done["clips"], wish, "to", rig)
				cut = find_ends(take, window, from, to)
				done["clips"][clip_name] = join(take, cut, from, to, rig)
				(done["clips"][clip_name] as Clip).loops = wish.get("from", "") != "" and wish.get("from") == wish.get("to")
			cuts[clip_name] = cut
			done["notes"][clip_name] = _note(take, cut, done["clips"][clip_name], rig)
	for clip_name in wishes:
		if wishes[clip_name].has("take"):
			_stand_as_in(done["clips"][clip_name], cuts[clip_name].x, done["clips"][wishes[clip_name]["take"]], cuts[wishes[clip_name]["take"]], rig)
	_centre(done["clips"], wishes, rig)
	return done


static func is_loop(wish: Dictionary) -> bool:
	return str(wish.get("loop", false)) != "false"


## The first thing asked for that cannot be done, or "".
static func _find_mistake(takes: Dictionary, wishes: Dictionary) -> String:
	for clip_name in wishes:
		var wish: Dictionary = wishes[clip_name]
		if not takes.has(clip_name):
			return "no take for '%s'" % clip_name
		for key in ["starts_like", "from", "to"]:
			if not wish.has(key):
				continue
			var other: Dictionary = wishes.get(wish[key], {})
			if not is_loop(other) or (key == "starts_like" and other.has("starts_like")):
				return "'%s': \"%s\" is '%s', which is not a loop%s" % [clip_name, key, wish[key],
						" of its own" if key == "starts_like" else ""]
		if wish.has("take") and not takes.has(wish["take"]):
			return "'%s': no clip for \"take\" '%s'" % [clip_name, wish["take"]]
	return ""


## A clip read from an animation keyed on every frame (as KeypointsMotion.convert writes them).
static func read(animation: Animation, fps: float, rig: Rig) -> Clip:
	var clip: Clip = Clip.new()
	clip.fps = fps
	clip.frames = int(round(animation.length * fps)) + 1
	for frame in clip.frames:
		clip.turns.append({})
	for track in animation.get_track_count():
		var bone: int = rig.skeleton.find_bone(animation.track_get_path(track).get_concatenated_subnames())
		for frame in clip.frames:
			var time: float = float(frame) / fps
			if animation.track_get_type(track) == Animation.TYPE_ROTATION_3D:
				clip.turns[frame][bone] = animation.rotation_track_interpolate(track, time)
			elif animation.track_get_type(track) == Animation.TYPE_POSITION_3D and bone == rig.hips:
				# The skeleton multiplies position tracks by its motion_scale.
				clip.hips.append(rig.hips_parent * (animation.position_track_interpolate(track, time) * rig.skeleton.motion_scale))
	measure(clip, rig)
	return clip


## The clip as an animation, keyed on every frame. `prefix` is the skeleton's path from the AnimationPlayer's root node.
static func write(clip: Clip, prefix: String, rig: Rig) -> Animation:
	var animation: Animation = Animation.new()
	animation.length = float(clip.frames - 1) / clip.fps
	animation.step = 1.0 / clip.fps
	animation.loop_mode = Animation.LOOP_LINEAR if clip.loops else Animation.LOOP_NONE
	if clip.belt != Vector3.ZERO:
		animation.set_meta(GROUND_SPEED, clip.belt.length())
	if clip.grounded:
		animation.set_meta(GROUNDED, true)
	for bone in clip.turns[0]:
		var track: int = animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(track, NodePath("%s:%s" % [prefix, rig.skeleton.get_bone_name(bone)]))
		for frame in clip.frames:
			animation.rotation_track_insert_key(track, float(frame) / clip.fps, clip.turns[frame][bone])
	var hips_track: int = animation.add_track(Animation.TYPE_POSITION_3D)
	animation.track_set_path(hips_track, NodePath("%s:%s" % [prefix, rig.skeleton.get_bone_name(rig.hips)]))
	for frame in clip.frames:
		animation.position_track_insert_key(hips_track, float(frame) / clip.fps,
				rig.hips_parent.affine_inverse() * clip.hips[frame] / rig.skeleton.motion_scale)
	return animation


## Works out where the joints and the feet are from the bones' rotations.
static func measure(clip: Clip, rig: Rig) -> void:
	clip.joints.clear()
	clip.holds.clear()
	clip.feet = [[], []]
	for frame in clip.frames:
		var bones: Array = _bones(clip.hips[frame], clip.turns[frame], rig)
		clip.joints.append(_places(bones, rig))
		clip.holds.append(_holds(clip.joints[frame]))
		for side in 2:
			clip.feet[side].append(_foot(bones, side, rig))


static func _places(bones: Array, rig: Rig) -> PackedVector3Array:
	var places: PackedVector3Array = []
	for bone in rig.joints:
		places.append(bones[1][bone])
	return places


static func _foot(bones: Array, side: int, rig: Rig) -> Transform3D:
	return Transform3D(Basis(bones[0][rig.feet[side]] as Quaternion), bones[1][rig.feet[side]])


## See Clip.holds.
static func _holds(places: PackedVector3Array) -> Vector3:
	var holds: Vector3 = Vector3(0.0, 0.0, places[LEGS_FROM - 2].distance_to(places[LEGS_FROM - 1]))
	for side in 2:
		var knee: Vector3 = places[LEGS_FROM + 2 + side]
		holds[side] = (knee - places[LEGS_FROM + side]).angle_to(places[LEGS_FROM + 4 + side] - knee)
	return holds


## Every bone's rotation, then its place, in skeleton space: [bone -> Quaternion, bone -> Vector3].
static func _bones(hips: Vector3, turns: Dictionary, rig: Rig) -> Array:
	var posed: Dictionary = {}
	var places: Dictionary = {}
	for bone in rig.order:
		var parent: int = rig.skeleton.get_bone_parent(bone)
		var rest: Transform3D = rig.skeleton.get_bone_rest(bone)
		var local: Quaternion = turns[bone] if turns.has(bone) else rest.basis.get_rotation_quaternion()
		if parent == -1:
			posed[bone] = local
			places[bone] = rest.origin
		else:
			posed[bone] = (posed[parent] as Quaternion) * local
			places[bone] = hips if bone == rig.hips else (places[parent] as Vector3) + (posed[parent] as Quaternion) * rest.origin
	return [posed, places]


## The frames asked for: inside the seconds, never outside.
static func _window(take: Clip, wish: Dictionary) -> Vector2i:
	var first: int = int(ceil(float(wish.get("start", 0.0)) * take.fps - 0.01))
	var last: int = int(floor(float(wish.get("end", 1e9)) * take.fps + 0.01))
	first = clampi(first, 0, take.frames - 2)
	return Vector2i(first, clampi(last, first + 1, take.frames - 1))


## Turns the take to face forward over the frames kept, and finds out whether it was filmed on a treadmill. There the feet go
## straight back, whatever the hips say (RTMW reads them turned by 3 or 4 deg): the legs are turned under the body, or in the
## game, which moves the character straight ahead, every planted foot would slide sideways.
static func prepare(take: Clip, window: Vector2i, rig: Rig) -> void:
	var left: Vector3 = Vector3.ZERO
	var middle: Vector3 = Vector3.ZERO
	for frame in range(window.x, window.y + 1):
		left += take.joints[frame][LEGS_FROM] - take.joints[frame][LEGS_FROM + 1]
		middle += take.hips[frame]
	middle /= float(window.y - window.x + 1)
	middle.y = 0.0
	move(take, _about(middle, atan2(left.z, left.x)), rig)
	take.belt = _find_belt(take, window)
	if take.belt == Vector3.ZERO:
		return
	var straight: Transform3D = _about(middle, -atan2(-take.belt.x, -take.belt.z))
	for frame in take.frames:
		var goals: Array = [straight * (take.feet[0][frame] as Transform3D), straight * (take.feet[1][frame] as Transform3D)]
		take.hips[frame] = _stand_on(goals, take.hips[frame], take.turns[frame], take.holds[frame], Vector2.ONE, rig)
	take.belt = straight.basis * take.belt
	measure(take, rig)


## A turn about the vertical through `middle`.
static func _about(middle: Vector3, angle: float) -> Transform3D:
	var turn: Basis = Basis(Vector3.UP, angle)
	return Transform3D(turn, middle - turn * middle)


## Moves the whole clip across the floor (`by`: a turn about the vertical and a shift).
static func move(clip: Clip, by: Transform3D, rig: Rig) -> void:
	var parent: Quaternion = rig.hips_parent.basis.get_rotation_quaternion()
	var turn: Quaternion = parent.inverse() * by.basis.get_rotation_quaternion() * parent
	for frame in clip.frames:
		clip.hips[frame] = by * clip.hips[frame]
		clip.turns[frame][rig.hips] = (turn * (clip.turns[frame][rig.hips] as Quaternion)).normalized()
		for joint in JOINTS.size():
			clip.joints[frame][joint] = by * clip.joints[frame][joint]
		for side in 2:
			clip.feet[side][frame] = by * (clip.feet[side][frame] as Transform3D)
	clip.belt = by.basis * clip.belt


## The median velocity of a foot while it is on the ground: a treadmill's belt, or nothing.
static func _find_belt(take: Clip, window: Vector2i) -> Vector3:
	var along: Array[Array] = [[], []]
	for side in 2:
		var heights: Array[float] = []
		for frame in range(window.x, window.y + 1):
			heights.append((take.feet[side][frame] as Transform3D).origin.y)
		heights.sort()
		var low: float = heights[heights.size() / 10] + 0.006
		for frame in range(maxi(window.x, 1), mini(window.y, take.frames - 2) + 1):
			var speed: Vector3 = _foot_speed(take, side, frame)
			if (take.feet[side][frame] as Transform3D).origin.y < low and absf(speed.y) < 0.03:
				along[0].append(speed.x)
				along[1].append(speed.z)
	if along[0].is_empty():
		return Vector3.ZERO
	along[0].sort()
	along[1].sort()
	var belt: Vector3 = Vector3(along[0][along[0].size() / 2], 0.0, along[1][along[1].size() / 2])
	return belt if belt.length() > BELT_SPEED else Vector3.ZERO


static func _foot_speed(clip: Clip, side: int, frame: int) -> Vector3:
	var around: Vector2i = _around(clip, frame)
	return ((clip.feet[side][around.y] as Transform3D).origin - (clip.feet[side][around.x] as Transform3D).origin) / _apart(clip, around)


## The frames before and after `frame`; those of a loop go round.
static func _around(clip: Clip, frame: int) -> Vector2i:
	if clip.loops:
		return Vector2i(frame - 1 if frame > 0 else clip.frames - 2, frame + 1 if frame < clip.frames - 1 else 1)
	return Vector2i(maxi(frame - 1, 0), mini(frame + 1, clip.frames - 1))


## Seconds between them.
static func _apart(clip: Clip, around: Vector2i) -> float:
	return float(around.y - around.x if around.y > around.x else 2) / clip.fps


## The clip's pose on a frame, and how it moves there.
static func pose_at(clip: Clip, frame: int, rig: Rig) -> Pose:
	var pose: Pose = Pose.new()
	var around: Vector2i = _around(clip, frame)
	var apart: float = _apart(clip, around)
	pose.hips = clip.hips[frame]
	pose.hips_speed = (clip.hips[around.y] - clip.hips[around.x]) / apart
	pose.turns = clip.turns[frame].duplicate()
	for bone in pose.turns:
		pose.spins[bone] = _turn_vector((clip.turns[around.x][bone] as Quaternion).inverse() * (clip.turns[around.y][bone] as Quaternion)) / apart
	pose.joints = clip.joints[frame].duplicate()
	for joint in JOINTS.size():
		pose.speeds.append((clip.joints[around.y][joint] - clip.joints[around.x][joint]) / apart)
	for side in 2:
		var foot: Transform3D = clip.feet[side][frame]
		pose.feet.append(foot)
		pose.feet_speed.append(_foot_speed(clip, side, frame))
		var turned: Basis = (clip.feet[side][around.y] as Transform3D).basis * (clip.feet[side][around.x] as Transform3D).basis.inverse()
		pose.feet_spin.append(_turn_vector(turned.get_rotation_quaternion()) / apart)
		pose.planted.append(foot.origin.y < rig.ankle + PLANTED_M and (pose.feet_speed[side] - clip.belt).length() < PLANTED_SPEED)
	pose.holds = clip.holds[frame]
	pose.holds_speed = (clip.holds[around.y] - clip.holds[around.x]) / apart
	return pose


## The pose of the clip `wish[key]` names, where the others meet it (null when it names none).
static func _pose_of(clips: Dictionary, wish: Dictionary, key: String, rig: Rig) -> Pose:
	return pose_at(clips[wish[key]], 0, rig) if wish.has(key) else null


## Midway between two poses of the same take.
static func _halfway(a: Pose, b: Pose, rig: Rig) -> Pose:
	var pose: Pose = Pose.new()
	pose.hips = (a.hips + b.hips) * 0.5
	pose.hips_speed = (a.hips_speed + b.hips_speed) * 0.5
	for bone in a.turns:
		pose.turns[bone] = (a.turns[bone] as Quaternion).slerp(b.turns[bone], 0.5).normalized()
		pose.spins[bone] = ((a.spins[bone] as Vector3) + (b.spins[bone] as Vector3)) * 0.5
	var bones: Array = _bones(pose.hips, pose.turns, rig)
	pose.joints = _places(bones, rig)
	pose.holds = _holds(pose.joints)
	pose.holds_speed = (a.holds_speed + b.holds_speed) * 0.5
	for joint in a.speeds.size():
		pose.speeds.append((a.speeds[joint] + b.speeds[joint]) * 0.5)
	for side in 2:
		pose.feet.append(_foot(bones, side, rig))
		pose.feet_speed.append((a.feet_speed[side] + b.feet_speed[side]) * 0.5)
		pose.feet_spin.append((a.feet_spin[side] + b.feet_spin[side]) * 0.5)
		pose.planted.append(a.planted[side])
	return pose


## What it takes, across the floor, to bring the joints `from` onto `onto` as nearly as can be: a shift and, if `turn`, a turn
## about the vertical.
static func _floor_move(from: PackedVector3Array, onto: PackedVector3Array, turn: bool) -> Transform3D:
	var a: Vector3 = Vector3.ZERO
	var b: Vector3 = Vector3.ZERO
	for i in from.size():
		a += from[i]
		b += onto[i]
	a = Vector3(a.x, 0.0, a.z) / from.size()
	b = Vector3(b.x, 0.0, b.z) / from.size()
	var angle: float = 0.0
	if turn:
		var across: float = 0.0
		var along: float = 0.0
		for i in from.size():
			var p: Vector3 = from[i] - a
			var q: Vector3 = onto[i] - b
			across += p.z * q.x - p.x * q.z
			along += p.x * q.x + p.z * q.z
		angle = atan2(across, along)
	var basis: Basis = Basis(Vector3.UP, angle)
	return Transform3D(basis, b - basis * a)


## How far two poses are from each other, wherever they stand on the floor (m), and turned as they like if `turn`. With their
## joints' speeds, a difference of speed counts too, for SPEED_COST.
static func _gap(joints_a: PackedVector3Array, joints_b: PackedVector3Array, turn: bool,
		speeds_a: PackedVector3Array = PackedVector3Array(), speeds_b: PackedVector3Array = PackedVector3Array()) -> float:
	var by: Transform3D = _floor_move(joints_a, joints_b, turn)
	var places: float = 0.0
	var speeds: float = 0.0
	for i in joints_a.size():
		places += (by * joints_a[i]).distance_squared_to(joints_b[i])
	for i in speeds_a.size():
		speeds += (by.basis * speeds_a[i]).distance_squared_to(speeds_b[i])
	return (sqrt(places) + SPEED_COST * sqrt(speeds)) / sqrt(float(joints_a.size()))


static func _speeds(take: Clip, window: Vector2i) -> Dictionary:
	var speeds: Dictionary = {}
	for frame in range(window.x, window.y + 1):
		var around: Vector2i = _around(take, frame)
		var row: PackedVector3Array = []
		for joint in JOINTS.size():
			row.append((take.joints[around.y][joint] - take.joints[around.x][joint]) / _apart(take, around))
		speeds[frame] = row
	return speeds


## The first and last frames of the best loop inside `window`: the two poses nearest each other and moving alike. `stride`:
## the shortest cycle that closes (a left step and a right one), starting where it looks most like `like`; otherwise as long
## a loop as closes well.
static func find_loop(take: Clip, window: Vector2i, stride: bool, like: Pose) -> Vector2i:
	var speeds: Dictionary = _speeds(take, window)
	var room: int = window.y - window.x
	var lengths: Vector2i = Vector2i(int(ceil(room * LOOP_MIN_SHARE)), room)
	if stride:
		var one: int = _stride_length(take, window, speeds)
		lengths = Vector2i(maxi(one - 3, 2), mini(one + 3, room))
	var best: Vector2i = window
	var least: float = INF
	for first in range(window.x, window.y - lengths.x + 1):
		var away: float = 0.0
		if like != null:
			away = _gap(take.joints[first], like.joints, false)
		for last in range(first + lengths.x, mini(first + lengths.y, window.y) + 1):
			var cost: float = away + _gap(take.joints[first], take.joints[last], false, speeds[first], speeds[last])
			if not stride:
				cost += LOOP_TRIM_COST * float(room - last + first) / take.fps
			if cost < least:
				least = cost
				best = Vector2i(first, last)
	return best


## Frames in one cycle: the shortest time after which the pose comes back (half a cycle is its mirror image, far off).
static func _stride_length(take: Clip, window: Vector2i, speeds: Dictionary) -> int:
	var shortest: int = int(0.4 * take.fps)
	var longest: int = mini(int(3.0 * take.fps), window.y - window.x)
	var closest: Dictionary = {}
	var least: float = INF
	for length in range(shortest, longest + 1):
		var closes: float = INF
		for first in range(window.x, window.y - length + 1, 2):
			closes = minf(closes, _gap(take.joints[first], take.joints[first + length], false, speeds[first], speeds[first + length]))
		closest[length] = closes
		least = minf(least, closes)
	for length in range(shortest, longest + 1):
		if closest[length] < least * 1.5 + STRIDE_SLACK_M and closest[length] <= closest.get(length + 1, INF):
			return length
	return longest


## The loop between two frames of the take: both ends are brought to the pose midway between them.
static func close_loop(take: Clip, cut: Vector2i, rig: Rig) -> Clip:
	var meet: Pose = _halfway(pose_at(take, cut.x, rig), pose_at(take, cut.y, rig), rig)
	var loop: Clip = join(take, cut, meet, meet, rig, true)
	loop.loops = true
	return loop


## Puts a loop where the foot it starts on is on the same spot as in `like`.
static func _stand_where(loop: Clip, like: Pose, rig: Rig) -> void:
	var start: Pose = pose_at(loop, 0, rig)
	var side: int = 0 if start.feet[0].origin.y < start.feet[1].origin.y else 1
	move(loop, Transform3D(Basis(), _across(like.feet[side].origin - start.feet[side].origin)), rig)


## Puts a loop cut out of another clip's take (from its frame `first` on) where that clip has the body at that moment.
static func _stand_as_in(loop: Clip, first: int, whole: Clip, cut: Vector2i, rig: Rig) -> void:
	var frame: int = clampi(first - cut.x, 0, whole.frames - 1)
	move(loop, _floor_move(loop.joints[0], whole.joints[frame], true), rig)


## Where to cut a clip played between `from` and `to` (either may be null): the frames nearest their poses, as little inside
## the window as that allows.
static func find_ends(take: Clip, window: Vector2i, from: Pose, to: Pose) -> Vector2i:
	var speeds: Dictionary = _speeds(take, window)
	var walks: bool = take.belt != Vector3.ZERO
	var reach: int = mini(int((SEARCH_WALK_S if walks else SEARCH_S) * take.fps), (window.y - window.x) / 3)
	var cut: Vector2i = window
	for end in 2:
		var meet: Pose = from if end == 0 else to
		if meet == null:
			continue
		var least: float = INF
		for step in reach + 1:
			var frame: int = window.x + step if end == 0 else window.y - step
			var cost: float = _gap(take.joints[frame], meet.joints, not walks, speeds[frame], meet.speeds) + TRIM_COST * step / take.fps
			if cost < least:
				least = cost
				cut[end] = frame
	return cut


## The take between two of its frames, starting on `from` and ending on `to` (null: as filmed). `stay`: where it stands on
## the floor is right already.
static func join(take: Clip, cut: Vector2i, from: Pose, to: Pose, rig: Rig, stay: bool = false) -> Clip:
	var meets: Array[Pose] = [from, to]
	if not stay:
		_put_where_they_meet(take, cut, meets, rig)
	var ends: Array[Pose] = [pose_at(take, cut.x, rig), pose_at(take, cut.y, rig)]
	for end in 2:
		if meets[end] == null:
			meets[end] = ends[end]
	var span: float = float(cut.y - cut.x) / take.fps
	var body: Array = _ease_body(ends, meets, span)
	var feet: Array = []
	for side in 2:
		feet.append(_ease_foot(take, cut, side, ends, meets, body))
	var out: Clip = Clip.new()
	out.fps = take.fps
	out.frames = cut.y - cut.x + 1
	out.belt = take.belt
	for frame in out.frames:
		var since: float = float(frame) / take.fps
		var turns: Dictionary = take.turns[cut.x + frame].duplicate()
		var hips: Vector3 = take.hips[cut.x + frame] + (body[0]["shift"] as Vector3).lerp(body[1]["shift"], since / span)
		for end in 2:
			var ease: Dictionary = body[end]
			var left: Vector2 = _left(since if end == 0 else span - since, ease["time"], end, span)
			if left == Vector2.ZERO:
				continue
			hips += (ease["hips"] as Vector3) * left.x + (ease["hips_speed"] as Vector3) * left.y
			for bone in turns:
				var more: Vector3 = (ease["turns"][bone] as Vector3) * left.x + (ease["spins"][bone] as Vector3) * left.y
				turns[bone] = ((turns[bone] as Quaternion) * _turn(more)).normalized()
		var holds: Vector3 = take.holds[cut.x + frame] + _holds_left(ends, meets, body, since, span)
		var firm: Vector2 = Vector2.ONE
		for end in 2:
			for side in 2:
				if ends[end].planted[side] != meets[end].planted[side]:
					firm[side] -= _left(since if end == 0 else span - since, body[end]["time"], end, span).x
		out.hips.append(_stand_on([feet[0][frame], feet[1][frame]], hips, turns, holds, firm, rig))
		for end in 2:
			if maxf(ends[end].holds.z, meets[end].holds.z) < HOLDING_M and (since if end == 0 else span - since) < float(body[end]["time"]):
				_hold(holds.z, out.hips[-1], turns, rig)
		out.turns.append(turns)
	# To the last digit: nothing at all moves from one clip to the next.
	for end in 2:
		var frame: int = 0 if end == 0 else out.frames - 1
		out.hips[frame] = meets[end].hips
		out.turns[frame] = meets[end].turns.duplicate()
	measure(out, rig)
	return out


## What has to be added to what the take holds (see Clip.holds) `since` seconds after its start: all of what separates it from
## the pose met at each end, then less and less. The knee of a foot that leaves the ground, or lands, changes in that time.
static func _holds_left(ends: Array[Pose], meets: Array[Pose], body: Array, since: float, span: float) -> Vector3:
	var left: Vector3 = Vector3.ZERO
	for end in 2:
		var gap: Vector3 = meets[end].holds - ends[end].holds
		var speed: Vector3 = meets[end].holds_speed - ends[end].holds_speed
		for i in 3:
			var steps: bool = i < 2 and ends[end].planted[i] != meets[end].planted[i]
			var of_it: Vector2 = _left(since if end == 0 else span - since, STEP_S if steps else float(body[end]["time"]), end, span)
			left[i] += gap[i] * of_it.x + speed[i] * of_it.y
	return left


## Whether the two poses stand on the same feet: then the one is the other but for a few centimetres.
static func _same_support(a: Pose, b: Pose) -> bool:
	return a.planted == b.planted


## Moves the take across the floor to where it meets the other clips best, at the ends where it stands on the same feet as
## they do (standing up, it may also turn; on a treadmill the belt already says which way it faces).
static func _put_where_they_meet(take: Clip, cut: Vector2i, meets: Array[Pose], rig: Rig) -> void:
	var from: PackedVector3Array = []
	var onto: PackedVector3Array = []
	for end in 2:
		if meets[end] != null and _same_support(pose_at(take, cut[end], rig), meets[end]):
			from.append_array(take.joints[cut[end]])
			onto.append_array(meets[end].joints)
	if from.is_empty():
		for end in 2:
			if meets[end] != null:
				from.append_array(take.joints[cut[end]])
				onto.append_array(meets[end].joints)
	if not from.is_empty():
		move(take, _floor_move(from, onto, take.belt == Vector3.ZERO), rig)


## Per end, what brings the body to the pose it meets: {"time": how long it takes (s), "shift": what the hips are moved by
## across the floor for the whole clip (from one end's to the other's), "hips", "turns" (bone -> rotation vector), "hips_speed"
## and "spins" (differences of speed): what is left to make up at the very end, and fades away from it (see _left)}.
static func _ease_body(ends: Array[Pose], meets: Array[Pose], span: float) -> Array:
	var same: Array[bool] = [_same_support(ends[0], meets[0]), _same_support(ends[1], meets[1])]
	var shifts: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	for end in 2:
		var other: int = end if same[end] else 1 - end
		if same[other]:
			shifts[end] = _across(meets[other].hips - ends[other].hips)
	var body: Array = []
	for end in 2:
		var hips: Vector3 = meets[end].hips - ends[end].hips - shifts[end]
		var furthest: float = 0.0
		for joint in LEGS_FROM:
			furthest = maxf(furthest, meets[end].joints[joint].distance_to(ends[end].joints[joint] + shifts[end]))
		var time: float = minf(clampf(furthest / EASE_SPEED, EASE_S.x, EASE_S.y), span * 0.5)
		var turns: Dictionary = {}
		var spins: Dictionary = {}
		for bone in ends[end].turns:
			turns[bone] = _turn_vector((ends[end].turns[bone] as Quaternion).inverse() * (meets[end].turns[bone] as Quaternion))
			spins[bone] = (meets[end].spins[bone] as Vector3) - (ends[end].spins[bone] as Vector3)
		body.append({"time": time, "shift": shifts[end], "hips": hips, "turns": turns, "spins": spins,
				"hips_speed": meets[end].hips_speed - ends[end].hips_speed - (shifts[1] - shifts[0]) / span})
	return body


## Per frame, where the foot goes (Transform3D). Its place on the floor and the way it points are moved from where it was filmed
## by what separates it from the pose it meets, at each end where it does the same there (on the ground in both, or in the
## air); the change from one to the other is made while it moves by itself. Its height and its tilt ease to that pose with the
## body. Where it does not do the same (on the ground in one, in the air in the other), it takes a step.
static func _ease_foot(take: Clip, cut: Vector2i, side: int, ends: Array[Pose], meets: Array[Pose], body: Array) -> Array[Transform3D]:
	var shifts: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var turns: Array[float] = [0.0, 0.0]
	for end in 2:
		var other: int = end if ends[end].planted[side] == meets[end].planted[side] else 1 - end
		if ends[other].planted[side] == meets[other].planted[side]:
			shifts[end] = _across(meets[other].feet[side].origin - ends[other].feet[side].origin)
			turns[end] = _turn_vector((meets[other].feet[side].basis * ends[other].feet[side].basis.inverse()).get_rotation_quaternion()).y
	var made_up: PackedFloat32Array = _made_up(take, cut, side)
	var goals: Array[Transform3D] = []
	for frame in cut.y - cut.x + 1:
		var filmed: Transform3D = take.feet[side][cut.x + frame]
		goals.append(Transform3D(Basis(Vector3.UP, lerpf(turns[0], turns[1], made_up[frame])) * filmed.basis,
				filmed.origin + shifts[0].lerp(shifts[1], made_up[frame])))
	var last: int = goals.size() - 1
	for end in 2:
		var at: Transform3D = goals[0 if end == 0 else last]
		var gap: Vector3 = meets[end].feet[side].origin - at.origin
		var turn: Vector3 = _turn_vector((meets[end].feet[side].basis * at.basis.inverse()).get_rotation_quaternion())
		var speed: Vector3 = Vector3.ZERO
		var spin: Vector3 = Vector3.ZERO
		var time: float = body[end]["time"]
		if not (meets[end].planted[side] and ends[end].planted[side]):  # otherwise it goes with the ground, whatever its speed
			var making_up: float = made_up[1] if end == 0 else 1.0 - made_up[last - 1]
			var share: float = 1.0 if meets[end].planted[side] == ends[end].planted[side] else STEP_SPEED
			speed = meets[end].feet_speed[side] * share - ends[end].feet_speed[side] - (shifts[1] - shifts[0]) * making_up * take.fps
			spin = meets[end].feet_spin[side] * share - ends[end].feet_spin[side]
			time = STEP_S
		for frame in goals.size():
			var left: Vector2 = _left(float(frame if end == 0 else last - frame) / take.fps, time, end, last / take.fps)
			if left != Vector2.ZERO:
				goals[frame] = Transform3D(Basis(_turn(turn * left.x + spin * left.y)) * goals[frame].basis,
						goals[frame].origin + gap * left.x + speed * left.y)
	return goals


## The part of a move that lies on the floor.
static func _across(shift: Vector3) -> Vector3:
	return Vector3(shift.x, 0.0, shift.z)


## Per frame, how much of the way from what one end asks of a foot to what the other asks is done (0 to 1): it goes with the
## foot's own moves over the ground.
static func _made_up(take: Clip, cut: Vector2i, side: int) -> PackedFloat32Array:
	var done: PackedFloat32Array = [0.0]
	for frame in range(cut.x + 1, cut.y + 1):
		var step: Vector3 = (take.feet[side][frame] as Transform3D).origin - (take.feet[side][frame - 1] as Transform3D).origin
		var speed: float = (step * take.fps - take.belt).length()
		done.append(done[-1] + maxf(speed - MAKE_UP_SPEED.x, 0.0) + MAKE_UP_SPEED.y)
	var all: float = done[-1]
	for i in done.size():
		done[i] /= all
	return done


## Bends the legs so that the feet are where they have to be (`goals`: left, right), the knees bent as `holds` says or nearly
## (see KeypointsMotion.give_way). `firm` (left, right): how much that counts, down to 0 for the leg of a foot that takes a step:
## it follows the hips, the heel coming up when it is too short. Returns where the hips are then.
static func _stand_on(goals: Array, hips: Vector3, turns: Dictionary, holds: Vector3, firm: Vector2, rig: Rig) -> Vector3:
	var bones: Array = _bones(hips, turns, rig)
	var ways: Array[Vector3] = []
	var lengths: Array[float] = []
	var give: Array[float] = []
	for side in 2:
		ways.append((goals[side] as Transform3D).origin - (bones[1][rig.joints[LEGS_FROM + side]] as Vector3))
		lengths.append(sqrt(rig.leg.length_squared() + 2.0 * rig.leg.x * rig.leg.y * cos(maxf(holds[side], 0.0))))
		give.append(pow(KeypointsMotion.slack(lengths[side], rig.leg, KeypointsMotion.STAND_BEND_DEG) / maxf(firm[side], 0.01), 2.0))
	var shift: Vector3 = KeypointsMotion.give_way(ways, lengths, give)
	var offsets: Array[Vector3] = []
	for side in 2:
		var goal: Transform3D = goals[side]
		if firm[side] < 1.0:
			goal = _heel_up(goal, (bones[1][rig.joints[LEGS_FROM + side]] as Vector3) + shift, side, rig)
		offsets.append(goal.origin - shift - (bones[1][rig.feet[side]] as Vector3))
		_turn_leg(bones, side, goal.basis, rig)
		bones[0][rig.feet[side]] = goal.basis.get_rotation_quaternion()
	KeypointsMotion.reach_for(rig.skeleton, rig.order, bones[0], turns, KeypointsMotion.LEG_BONES, offsets, rig.limits, false)
	return hips + shift


## Turns a leg about the line from its hip to its ankle as much as its foot is about to be (`foot`: how that will be turned), unless
## it is bent enough to say itself where its knee points.
static func _turn_leg(bones: Array, side: int, foot: Basis, rig: Rig) -> void:
	var upper: int = rig.joints[LEGS_FROM + side]
	var lower: int = rig.joints[LEGS_FROM + 2 + side]
	var way: Vector3 = (bones[1][rig.feet[side]] as Vector3) - (bones[1][upper] as Vector3)
	var thigh: Vector3 = (bones[1][lower] as Vector3) - (bones[1][upper] as Vector3)
	var bent: float = rad_to_deg(thigh.angle_to(way - thigh))
	var straight: float = 1.0 - smoothstep(KeypointsMotion.LEG_BEND_START, KeypointsMotion.LEG_BEND_FULL, bent)
	var turn: Quaternion = foot.get_rotation_quaternion() * (bones[0][rig.feet[side]] as Quaternion).inverse()
	var with_it: Quaternion = Quaternion(way.normalized(), -_turn_vector(turn).y * straight)  # `way` goes down
	for bone in [upper, lower]:
		bones[0][bone] = with_it * (bones[0][bone] as Quaternion)


## The foot turned about the tip of its toes, no more than it takes for the ankle to be within the leg's reach of the hip.
static func _heel_up(foot: Transform3D, hip: Vector3, side: int, rig: Rig) -> Transform3D:
	var longest: float = rig.leg.x + rig.leg.y - STEP_SLACK_M
	if foot.origin.distance_to(hip) <= longest:
		return foot
	var tip: Vector3 = foot * rig.toes[side]
	var axis: Vector3 = Vector3.UP.cross(_across(tip - foot.origin)).normalized()
	var least: float = 0.0
	var most: float = PI * 0.25
	for step in 14:
		var angle: float = (least + most) * 0.5
		if (tip + (foot.origin - tip).rotated(axis, angle)).distance_to(hip) > longest:
			least = angle
		else:
			most = angle
	var turn: Basis = Basis(axis, most)
	return Transform3D(turn * foot.basis, tip + turn * (foot.origin - tip))


## Puts the wrists `apart` from each other, each going half of the way.
static func _hold(apart: float, hips: Vector3, turns: Dictionary, rig: Rig) -> void:
	var bones: Array = _bones(hips, turns, rig)
	var between: Vector3 = (bones[1][rig.joints[LEGS_FROM - 2]] as Vector3) - (bones[1][rig.joints[LEGS_FROM - 1]] as Vector3)
	var half: Vector3 = between.normalized() * (apart - between.length()) * 0.5
	KeypointsMotion.reach_for(rig.skeleton, rig.order, bones[0], turns, KeypointsMotion.ARM_BONES, [half, -half], rig.limits, false)


## `away` seconds from the end where a clip meets another, how much is left of what separates them there: a share of the gap,
## which takes `time` to close, and the seconds a difference of speed has to be multiplied by, made up in SPEED_S at most. All
## the gap at 0 and nothing at the end of the ease, with no jerk at either. `end`: 0 for the clip's start, 1 for its end.
static func _left(away: float, time: float, end: int, span: float) -> Vector2:
	time = minf(time, span * 0.5)
	var u: float = minf(away / time, 1.0)
	var left: Vector2 = Vector2(1.0 - u * u * u * (10.0 - u * (15.0 - 6.0 * u)), 0.0)
	time = minf(time, SPEED_S)
	u = minf(away / time, 1.0)
	left.y = (u - u * u * u * (6.0 - u * (8.0 - 3.0 * u))) * time * (1.0 if end == 0 else -1.0)
	return left


## A rotation as its axis times its angle (rad), the short way round, and back.
static func _turn_vector(q: Quaternion) -> Vector3:
	var short: Quaternion = q if q.w >= 0.0 else -q
	var axis: Vector3 = Vector3(short.x, short.y, short.z)
	var sine: float = axis.length()
	return Vector3.ZERO if sine < 1e-9 else axis / sine * 2.0 * atan2(sine, short.w)


static func _turn(vector: Vector3) -> Quaternion:
	var angle: float = vector.length()
	return Quaternion() if angle < 1e-9 else Quaternion(vector / angle, angle)


## Brings the loops' hips, on average, to the middle of the scene (but for those that stand where another clip has them); every
## clip follows, or they would no longer meet.
static func _centre(clips: Dictionary, wishes: Dictionary, rig: Rig) -> void:
	var middle: Vector3 = Vector3.ZERO
	var count: int = 0
	for clip_name in clips:
		if not is_loop(wishes[clip_name]) or wishes[clip_name].has("take"):
			continue
		for place in (clips[clip_name] as Clip).hips:
			middle += place / (clips[clip_name] as Clip).frames
		count += 1
	if count == 0:
		return
	middle = _across(middle) / count
	for clip_name in clips:
		move(clips[clip_name], Transform3D(Basis(), -middle), rig)


## What was kept and how far apart the ends were, for the log.
static func _note(take: Clip, cut: Vector2i, clip: Clip, rig: Rig) -> String:
	var parts: PackedStringArray = ["kept %.2f-%.2f s" % [cut.x / take.fps, cut.y / take.fps]]
	for end in 2:
		var filmed: Pose = pose_at(take, cut[end], rig)
		var now: PackedVector3Array = clip.joints[0 if end == 0 else clip.frames - 1]
		var by: Transform3D = _floor_move(filmed.joints, now, true)
		var worst: int = 0
		var gap: float = 0.0
		for joint in JOINTS.size():
			var off: float = (by * filmed.joints[joint]).distance_to(now[joint])
			if off > gap:
				gap = off
				worst = joint
		parts.append("%s moved by %.1f cm at most (%s)" % ["start" if end == 0 else "end", gap * 100.0, JOINTS[worst]])
	if clip.belt != Vector3.ZERO:
		parts.append("ground at %.2f m/s" % clip.belt.length())
	return ", ".join(parts)
