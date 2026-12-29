extends GutTest
## The multi-camera keypoints converter turns points back into the rotations that made them. The points are
## built from the rig itself (each rest keypoint carried by its bone through a known pose), so a mapping, a
## sign or a twist reference gone wrong shows as a bone off by tens of degrees.

const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const MocapRig := preload("res://test/animation/mocap_rig.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")
const TOES_OUT_DEG := 25.0

var _body: Node3D
var _skeleton: Skeleton3D


func before_each() -> void:
	_body = BODY_SCENE.instantiate()
	add_child_autofree(_body)
	_skeleton = _body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D


## Bone carrying each keypoint (the rest keypoints are placed on these bones).
func _carrier(k: int) -> StringName:
	var sides: Array[String] = ["Left", "Right"]
	if k <= KeypointsMotion.R_EAR:
		return &"Head"
	if k <= KeypointsMotion.R_HIP:
		var parts: Array[String] = ["UpperArm", "LowerArm", "Hand", "UpperLeg"]
		return StringName(sides[(k - 5) % 2] + parts[(k - 5) / 2])
	if k <= KeypointsMotion.R_ANKLE:
		return StringName(sides[(k - 13) % 2] + ("LowerLeg" if k < 15 else "Foot"))
	if k <= KeypointsMotion.R_HEEL:
		return StringName(sides[(k - 17) / 3] + "Foot")
	if k < KeypointsMotion.HAND_BASE[0]:
		return &"Head"
	var side: int = 0 if k < KeypointsMotion.HAND_BASE[1] else 1
	var local: int = k - KeypointsMotion.HAND_BASE[side]
	if local == 0:
		return StringName(sides[side] + "Hand")
	var finger: int = (local - 1) / 4
	var segment: int = mini((local - 1) % 4, 2)
	var bones: Array[String] = KeypointsMotion.THUMB_BONES if finger == 0 else KeypointsMotion.FINGER_BONES
	return StringName(sides[side] + KeypointsMotion.FINGERS[finger] + bones[segment])


## Global transforms of every bone with `deltas` (bone name -> extra local rotation after the rest one).
func _pose(deltas: Dictionary) -> Dictionary:
	var globals: Dictionary = {}
	for bone in MocapRig.parents_first(_skeleton):
		var rest: Transform3D = _skeleton.get_bone_rest(bone)
		var delta: Quaternion = deltas.get(_skeleton.get_bone_name(bone), Quaternion())
		var local: Transform3D = Transform3D(Basis(rest.basis.get_rotation_quaternion() * delta), rest.origin)
		var parent: int = _skeleton.get_bone_parent(bone)
		globals[bone] = local if parent == -1 else (globals[parent] as Transform3D) * local
	return globals


## A capture of `frames` identical frames of the posed rig.
func _capture(globals: Dictionary, frames: int) -> RefCounted:
	var rest_points: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	var rest_axes: PackedVector3Array = KeypointsMotion.rest_finger_axes(rest_points)
	var capture = KeypointsMotion.Capture.new()
	capture.frames = frames
	capture.fps = 30.0
	capture.hand_model = [true, true] as Array[bool]
	for frame in frames:
		for i in rest_axes.size():
			var phalanx: String = KeypointsMotion.SIDES[i / 5] + KeypointsMotion.FINGERS[i % 5] + "Proximal"
			var bone: int = _skeleton.find_bone(phalanx)
			capture.finger_axes.append((globals[bone] as Transform3D).basis * _skeleton.get_bone_global_rest(bone).basis.inverse()
					* rest_axes[i])
		for k in KeypointsMotion.POINT_COUNT:
			var carrier: int = _skeleton.find_bone(_carrier(k))
			var moved: Transform3D = (globals[carrier] as Transform3D) * _skeleton.get_bone_global_rest(carrier).affine_inverse()
			capture.points.append(moved * rest_points[k])
			capture.valid.append(1)
	return capture


## Global rotations the converted animation gives at time 0.
func _animated_globals(animation: Animation) -> Dictionary:
	var locals: Dictionary = {}
	for track in animation.get_track_count():
		if animation.track_get_type(track) != Animation.TYPE_ROTATION_3D:
			continue
		var bone_name: String = String(animation.track_get_path(track)).get_slice(":", 1)
		locals[bone_name] = animation.rotation_track_interpolate(track, 0.0)
	var globals: Dictionary = {}
	for bone in MocapRig.parents_first(_skeleton):
		var bone_name: String = _skeleton.get_bone_name(bone)
		var local: Quaternion = locals.get(bone_name, _skeleton.get_bone_rest(bone).basis.get_rotation_quaternion())
		var parent: int = _skeleton.get_bone_parent(bone)
		globals[bone] = local if parent == -1 else (globals[parent] as Quaternion) * local
	return globals


## Angle between two rotations (deg); q and -q are the same rotation.
func _angle_deg(a: Quaternion, b: Quaternion) -> float:
	return rad_to_deg(2.0 * acos(clampf(absf(a.normalized().dot(b.normalized())), 0.0, 1.0)))


func _convert(globals: Dictionary, frames: int = 2, loop_blend: float = 0.0) -> RefCounted:
	return _convert_capture(_capture(globals, frames), loop_blend)


func _convert_capture(capture: RefCounted, loop_blend: float = 0.0, as_filmed: bool = false) -> RefCounted:
	var prefix: String = String(_body.get_path_to(_skeleton))
	var result = KeypointsMotion.convert(capture, _skeleton, prefix, true, 1.0, 0.0, loop_blend, as_filmed)
	assert_eq(result.error, "", "the conversion runs")
	return result


## Where the converted animation puts the rig's bones at time 0 (bone index -> skeleton space, the root at the origin).
func _animated_origins(result: RefCounted) -> Dictionary:
	return KeypointsMotion._origins(_skeleton, MocapRig.parents_first(_skeleton), _animated_globals(result.animation))


## Makes the arms of the filmed person `ratio` times as long as the rig's, their angles unchanged.
func _lengthen_arms(capture: RefCounted, ratio: float) -> void:
	for frame in capture.frames:
		var b: int = frame * KeypointsMotion.POINT_COUNT
		for side in 2:
			var shoulder: Vector3 = capture.points[b + KeypointsMotion.L_SHOULDER + side]
			var elbow: Vector3 = capture.points[b + KeypointsMotion.L_ELBOW + side]
			var wrist: Vector3 = capture.points[b + KeypointsMotion.L_WRIST + side]
			var new_elbow: Vector3 = shoulder + (elbow - shoulder) * ratio
			var new_wrist: Vector3 = new_elbow + (wrist - elbow) * ratio
			capture.points[b + KeypointsMotion.L_ELBOW + side] = new_elbow
			capture.points[b + KeypointsMotion.L_WRIST + side] = new_wrist
			for k in 21:
				capture.points[b + KeypointsMotion.HAND_BASE[side] + k] += new_wrist - wrist


func test_the_rest_pose_gives_the_rest_pose() -> void:
	var result = _convert(_pose({}))
	var animated: Dictionary = _animated_globals(result.animation)
	for bone in animated:
		var rest: Quaternion = _skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion()
		var bone_name: String = _skeleton.get_bone_name(bone)
		# The rig's knees are 8 mm outside the line from the hip to the ankle: about straight, they are put on it.
		var most: float = 1.5 if bone_name.ends_with("UpperLeg") or bone_name.ends_with("LowerLeg") else 0.5
		assert_lt(_angle_deg(animated[bone], rest), most, "%s stays at rest" % bone_name)


func test_limbs_come_back_with_their_bend_and_twist() -> void:
	# Elbow bent further in its own rest bend plane, forearm twisted along itself, shoulder raised forward,
	# hip flexed with the knee bent, head turned, upper torso twisted.
	var upper: Vector3 = MocapRig.bone_origin(_skeleton, &"LeftLowerArm") - MocapRig.bone_origin(_skeleton, &"LeftUpperArm")
	var fore: Vector3 = MocapRig.bone_origin(_skeleton, &"LeftHand") - MocapRig.bone_origin(_skeleton, &"LeftLowerArm")
	var elbow_axis: Vector3 = upper.cross(fore).normalized()
	var deltas: Dictionary = {
		&"LeftUpperArm": _local_axis_rotation(&"LeftUpperArm", Vector3.RIGHT, -40.0),
		&"LeftLowerArm": _local_axis_rotation(&"LeftLowerArm", elbow_axis, 35.0)
				* _local_axis_rotation(&"LeftLowerArm", fore.normalized(), 30.0),
		&"RightUpperLeg": _local_axis_rotation(&"RightUpperLeg", Vector3.RIGHT, -50.0),
		&"RightLowerLeg": _local_axis_rotation(&"RightLowerLeg", Vector3.RIGHT, 60.0),
		&"Head": _local_axis_rotation(&"Head", Vector3.UP, 35.0),
	}
	var globals: Dictionary = _pose(deltas)
	var animated: Dictionary = _animated_globals(_convert(globals).animation)
	var tolerance: Dictionary = {
		&"LeftUpperArm": 1.0, &"LeftLowerArm": 1.0, &"LeftHand": 1.0, &"RightUpperLeg": 4.0,
		&"RightLowerLeg": 4.0, &"RightFoot": 4.0, &"Head": 1.0, &"Hips": 1.0,
	}
	for bone_name in tolerance:
		var bone: int = _skeleton.find_bone(bone_name)
		var expected: Quaternion = (globals[bone] as Transform3D).basis.get_rotation_quaternion()
		var off: float = _angle_deg(animated[bone], expected)
		assert_lt(off, tolerance[bone_name], "%s within %.0f deg (off by %.2f)" % [bone_name, tolerance[bone_name], off])


func test_fingers_and_thumb_come_back() -> void:
	# An index curled joint by joint, a little finger spread, a thumb folded across the palm: no two fingers alike.
	var axes: PackedVector3Array = KeypointsMotion.rest_finger_axes(KeypointsMotion.rest_keypoints(_skeleton))
	for side in 2:
		var s: String = KeypointsMotion.SIDES[side]
		var out_of_palm: Vector3 = KeypointsMotion.rest_palm(KeypointsMotion.rest_keypoints(_skeleton), side).z
		var spread: float = -12.0 if side == 0 else 12.0
		var deltas: Dictionary = {}
		for joint in [["IndexProximal", 1, 50.0], ["IndexIntermediate", 1, 65.0], ["IndexDistal", 1, 35.0],
				["RingIntermediate", 3, 20.0], ["ThumbProximal", 0, 30.0], ["ThumbDistal", 0, 45.0]]:
			var bone_name: StringName = StringName(s + joint[0])
			deltas[bone_name] = _local_axis_rotation(bone_name, axes[side * 5 + joint[1]], joint[2])
		deltas[StringName(s + "LittleProximal")] = _local_axis_rotation(StringName(s + "LittleProximal"), out_of_palm, spread)
		var globals: Dictionary = _pose(deltas)
		var animated: Dictionary = _animated_globals(_convert(globals).animation)
		for bone in animated:
			var bone_name: String = _skeleton.get_bone_name(bone)
			if not KeypointsMotion._is_finger(bone_name):
				continue
			var off: float = _angle_deg(animated[bone], (globals[bone] as Transform3D).basis.get_rotation_quaternion())
			assert_lt(off, 1.5, "%s comes back (off by %.2f deg)" % [bone_name, off])


func test_a_hand_never_seen_stays_at_rest() -> void:
	var capture = _capture(_pose({}), 2)
	capture.hand_model = [false, true] as Array[bool]
	for k in range(1, 21):  # whatever its points say
		for frame in capture.frames:
			capture.points[frame * KeypointsMotion.POINT_COUNT + KeypointsMotion.HAND_BASE[0] + k] += Vector3(0.05, 0.02, -0.07) * (k % 3)
	var animation: Animation = _convert_capture(capture).animation
	for track in animation.get_track_count():
		var bone_name: String = String(animation.track_get_path(track)).get_slice(":", 1)
		if animation.track_get_type(track) == Animation.TYPE_ROTATION_3D and bone_name.begins_with("Left") \
				and (bone_name == "LeftHand" or KeypointsMotion._is_finger(bone_name)):
			var rest: Quaternion = _skeleton.get_bone_rest(_skeleton.find_bone(bone_name)).basis.get_rotation_quaternion()
			assert_lt(_angle_deg(animation.rotation_track_interpolate(track, 0.0), rest), 0.5, "%s is left at rest" % bone_name)


func test_longer_filmed_arms_keep_their_elbows() -> void:
	# The rig's arms are a quarter shorter than a person's: reaching for the filmed hands would straighten them.
	var upper: Vector3 = MocapRig.bone_origin(_skeleton, &"LeftLowerArm") - MocapRig.bone_origin(_skeleton, &"LeftUpperArm")
	var fore: Vector3 = MocapRig.bone_origin(_skeleton, &"LeftHand") - MocapRig.bone_origin(_skeleton, &"LeftLowerArm")
	var globals: Dictionary = _pose({
		&"LeftLowerArm": _local_axis_rotation(&"LeftLowerArm", upper.cross(fore).normalized(), 25.0),
	})
	var capture = _capture(globals, 2)
	_lengthen_arms(capture, 1.3)
	var animated: Dictionary = _animated_globals(_convert_capture(capture).animation)
	for bone_name in [&"LeftUpperArm", &"LeftLowerArm", &"LeftHand", &"RightLowerArm"]:
		var bone: int = _skeleton.find_bone(bone_name)
		var off: float = _angle_deg(animated[bone], (globals[bone] as Transform3D).basis.get_rotation_quaternion())
		assert_lt(off, 1.0, "%s keeps the filmed angle (off by %.2f deg)" % [bone_name, off])


## A capture of two hands held palm to palm, `gap` apart, by arms `ratio` times the rig's: `at` (up, forward) from the
## shoulders' middle, in front of the chest unless said, the line between them turned by `turned_deg` from the shoulders'.
func _hands_together(gap: float, ratio: float, at: Vector2 = Vector2(-0.12, 0.32), turned_deg: float = 0.0) -> RefCounted:
	var capture = _capture(_pose({}), 2)
	var axes: Basis = KeypointsMotion.level_axes(_skeleton)
	for side in 2:
		var outwards: Vector3 = axes.x if side == 0 else -axes.x
		var wrist: Vector3 = _between_shoulders() + axes.z * at.y + axes.y * at.x
		wrist += (outwards * gap * 0.5).rotated(axes.y.normalized(), deg_to_rad(turned_deg))
		_bend_arm(capture, side, ratio, wrist, -axes.y + outwards * 0.4, axes.y * 0.5, -outwards)
	return capture


func _between_shoulders() -> Vector3:
	var rest: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	return (rest[KeypointsMotion.L_SHOULDER] + rest[KeypointsMotion.R_SHOULDER]) * 0.5


## Bends one arm of a capture, `ratio` times the rig's, to put its wrist there: the elbow towards `aside`, the fingers
## along the forearm and `rise` of its length more, the palm towards `faces`.
func _bend_arm(capture: RefCounted, side: int, ratio: float, wrist: Vector3, aside: Vector3, rise: Vector3, faces: Vector3) -> void:
	var rest: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	var rest_axes: PackedVector3Array = KeypointsMotion.rest_finger_axes(rest)
	var hand: int = KeypointsMotion.HAND_BASE[side]
	var shoulder: Vector3 = rest[KeypointsMotion.L_SHOULDER + side]
	var l1: float = rest[KeypointsMotion.L_ELBOW + side].distance_to(shoulder) * ratio
	var l2: float = rest[KeypointsMotion.L_WRIST + side].distance_to(rest[KeypointsMotion.L_ELBOW + side]) * ratio
	var way: Vector3 = wrist - shoulder
	var along: float = (l1 * l1 - l2 * l2 + way.length_squared()) / (2.0 * way.length())
	var elbow: Vector3 = shoulder + way.normalized() * along
	elbow += aside.slide(way.normalized()).normalized() * sqrt(l1 * l1 - along * along)
	var fingers: Vector3 = ((wrist - elbow).normalized() + rise).normalized()
	var palm: Vector3 = faces.slide(fingers).normalized()
	var thumb: Vector3 = fingers.cross(palm) * (-1.0 if side == 0 else 1.0)
	var turn: Basis = Basis(thumb, fingers, palm) * KeypointsMotion.rest_palm(rest, side).inverse()
	for frame in capture.frames:
		var b: int = frame * KeypointsMotion.POINT_COUNT
		capture.points[b + KeypointsMotion.L_ELBOW + side] = elbow
		capture.points[b + KeypointsMotion.L_WRIST + side] = wrist
		for k in 21:
			capture.points[b + hand + k] = wrist + turn * (rest[hand + k] - rest[hand])
		for finger in 5:
			capture.finger_axes[frame * 10 + side * 5 + finger] = turn * rest_axes[side * 5 + finger]


func test_hands_that_meet_keep_their_distance_and_their_palms() -> void:
	var left: int = _skeleton.find_bone(&"LeftHand")
	var right: int = _skeleton.find_bone(&"RightHand")
	for gap in [0.08, 0.36]:  # a clap, a box carried
		var capture = _hands_together(gap, 1.3)
		var result = _convert_capture(capture)
		var origins: Dictionary = _animated_origins(result)
		var kept: float = (origins[left] as Vector3).distance_to(origins[right])
		assert_almost_eq(kept, gap * result.height_scale, 0.002, "%.0f cm between the wrists" % (gap * 100.0))
		var between: Vector3 = result.capture_to_rig * (capture.points[KeypointsMotion.L_WRIST] - capture.points[KeypointsMotion.R_WRIST])
		var turned: float = rad_to_deg(((origins[left] as Vector3) - (origins[right] as Vector3)).angle_to(between))
		assert_lt(turned, 1.0, "the hands face each other as filmed, %.0f cm apart" % (gap * 100.0))
		var animated: Dictionary = _animated_globals(result.animation)
		var rest_points: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
		for side in 2:
			var bone: int = [left, right][side]
			var hand: int = KeypointsMotion.HAND_BASE[side]
			var rest: Quaternion = _skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion()
			var turn: Quaternion = (animated[bone] as Quaternion) * rest.inverse()
			for k in [5, 9, 17]:  # the knuckles, seen from the wrist: the palm's way and its roll
				var filmed: Vector3 = result.capture_to_rig * (capture.points[hand + k] - capture.points[hand])
				var off: float = rad_to_deg(filmed.angle_to(turn * (rest_points[hand + k] - rest_points[hand])))
				var name: String = KeypointsMotion.SIDES[side]
				assert_lt(off, 1.5, "%s palm as filmed, %.0f cm apart (off by %.1f deg)" % [name, gap * 100.0, off])


func test_a_box_low_in_front_keeps_both_elbows() -> void:
	# Arms nearly straight and the trunk turned from what they hold, as when picking a box up from the floor: with the
	# line between the hands exactly as filmed, one elbow locked and the other folded.
	var capture = _hands_together(0.36, 1.3, Vector2(-0.49, 0.32), 15.0)
	var result = _convert_capture(capture)
	var origins: Dictionary = _animated_origins(result)
	var wrists: Array[Vector3] = []
	for side in 2:
		var name: String = KeypointsMotion.SIDES[side]
		var joints: Array[Vector3] = []
		for bone in ["UpperArm", "LowerArm", "Hand"]:
			joints.append(origins[_skeleton.find_bone(StringName(name + bone))])
		wrists.append(joints[2])
		var filmed: Array[Vector3] = []
		for k in [KeypointsMotion.L_SHOULDER, KeypointsMotion.L_ELBOW, KeypointsMotion.L_WRIST]:
			filmed.append(capture.points[k + side])
		var bend: float = rad_to_deg((joints[1] - joints[0]).angle_to(joints[2] - joints[1]))
		var filmed_bend: float = rad_to_deg((filmed[1] - filmed[0]).angle_to(filmed[2] - filmed[1]))
		assert_between(filmed_bend, 15.0, 60.0, "the %s arm of this capture is nearly straight" % name)
		assert_almost_eq(bend, filmed_bend, 4.0, "%s elbow bent as filmed" % name)
	var between: Vector3 = result.capture_to_rig * (capture.points[KeypointsMotion.L_WRIST] - capture.points[KeypointsMotion.R_WRIST])
	assert_almost_eq(wrists[0].distance_to(wrists[1]), between.length() * result.height_scale, 0.002, "the box keeps its width")
	assert_lt(rad_to_deg((wrists[0] - wrists[1]).angle_to(between)), 6.0, "the box hardly tilts")


## How far a wrist is from an arm given as [shoulder, elbow, wrist].
func _off_arm(wrist: Vector3, arm: Array) -> float:
	var off: float = INF
	for part in 2:
		off = minf(off, wrist.distance_to(Geometry3D.get_closest_point_to_segment(wrist, arm[part], arm[part + 1])))
	return off


func test_folded_arms_keep_each_hand_on_the_other_arm() -> void:
	# The wrists are past each other: kept as far apart as filmed, like hands that hold a box, they went past the
	# opposite elbows (the rig's forearms are shorter), and the fingers came out of the sleeves.
	var capture = _capture(_pose({}), 2)
	var axes: Basis = KeypointsMotion.level_axes(_skeleton)
	for side in 2:  # as measured on the folded arms of the 2026-12-28 session, from the middle of the shoulders and from each
		var wrist: Vector3 = axes * [Vector3(-0.131, -0.224, 0.192), Vector3(0.099, -0.257, 0.228)][side]
		var elbow: Vector3 = axes * [Vector3(-0.031, -0.209, 0.263), Vector3(-0.012, -0.248, 0.231)][side]
		_bend_arm(capture, side, 1.3, _between_shoulders() + wrist, elbow, Vector3.ZERO, -axes.z)
	var result = _convert_capture(capture)
	var origins: Dictionary = _animated_origins(result)
	var arms: Array[Array] = [[], []]
	var filmed: Array[Array] = [[], []]
	for side in 2:
		for part in 3:
			var bone: String = KeypointsMotion.SIDES[side] + ["UpperArm", "LowerArm", "Hand"][part]
			arms[side].append(origins[_skeleton.find_bone(StringName(bone))])
			filmed[side].append(capture.points[[KeypointsMotion.L_SHOULDER, KeypointsMotion.L_ELBOW, KeypointsMotion.L_WRIST][part] + side])
	for side in 2:
		var name: String = KeypointsMotion.SIDES[side]
		var other: Array = arms[1 - side]
		var wanted: float = _off_arm(filmed[side][2], filmed[1 - side]) * result.height_scale
		assert_between(wanted, 0.02, 0.12, "the %s hand of this capture lies on the other arm" % name)
		assert_almost_eq(_off_arm(arms[side][2], other), wanted, 0.015, "the %s hand as far from the other arm as filmed" % name)
		var along: float = (arms[side][2] - other[1]).dot((other[2] - other[1]).normalized())
		assert_gt(along, 0.05, "the %s hand is well before the other elbow" % name)


func test_a_hand_on_the_back_of_the_head_stays_on_it() -> void:
	# A person's arm is longer than the rig's: at its angles, the hand was held above the head.
	var capture = _capture(_pose({}), 2)
	var axes: Basis = KeypointsMotion.level_axes(_skeleton)
	var ears: Vector3 = (capture.points[KeypointsMotion.L_EAR] + capture.points[KeypointsMotion.R_EAR]) * 0.5
	var on_head: Vector3 = axes.x * -0.10 + axes.y * 0.04 - axes.z * 0.09
	_bend_arm(capture, 1, 1.3, ears + on_head, -axes.x + axes.y * 0.3, axes.x * 0.6, axes.z)
	var result = _convert_capture(capture)
	var origins: Dictionary = _animated_origins(result)
	var animated: Dictionary = _animated_globals(result.animation)
	var head: int = _skeleton.find_bone(&"Head")
	var turn: Quaternion = (animated[head] as Quaternion) * _skeleton.get_bone_global_rest(head).basis.get_rotation_quaternion().inverse()
	var rig_ears: Vector3 = axes.y * KeypointsMotion.RIG_EARS_M.x + axes.z * KeypointsMotion.RIG_EARS_M.y
	var kept: Vector3 = turn.inverse() * ((origins[_skeleton.find_bone(&"RightHand")] as Vector3) - (origins[head] as Vector3)) - rig_ears
	assert_lt(kept.distance_to(on_head * result.height_scale), 0.015, "the hand on the head where it was filmed (%s for %s)" % [kept, on_head])


func test_the_person_s_arms_put_the_hands_where_they_were_filmed() -> void:
	var capture = _hands_together(0.2, 1.25)
	var ratio: Vector2 = _convert_capture(capture).arm_ratio
	KeypointsMotion.stretch_arms(capture, _skeleton, ratio)
	var result = _convert_capture(capture, 0.0, true)
	var origins: Dictionary = _animated_origins(result)
	var hips: Vector3 = ((origins[_skeleton.find_bone(&"LeftUpperLeg")] as Vector3)
			+ (origins[_skeleton.find_bone(&"RightUpperLeg")] as Vector3)) * 0.5
	var filmed_hips: Vector3 = (capture.points[KeypointsMotion.L_HIP] + capture.points[KeypointsMotion.R_HIP]) * 0.5
	for side in 2:
		var hand: int = _skeleton.find_bone(StringName(KeypointsMotion.SIDES[side] + "Hand"))
		var filmed: Vector3 = result.capture_to_rig * (capture.points[KeypointsMotion.L_WRIST + side] - filmed_hips) * result.height_scale
		var off: float = ((origins[hand] as Vector3) - hips).distance_to(filmed)
		assert_lt(off, 0.005, "the %s wrist is on the filmed one" % KeypointsMotion.SIDES[side])


## A capture of someone with a person's legs (thighs shorter than the shins, the rig's are longer; wider hips) going from
## standing to `depth` (0 standing, 1 squatting, the trunk bent over the thighs), knees apart above the toes, both feet
## flat and still, TOES_OUT_DEG outwards. `tilt_deg` drops the left hip and leans the trunk to the other side.
func _squatting(frames: int, depth: float, tilt_deg: float = 0.0) -> RefCounted:
	var capture = _capture(_pose({}), frames)
	var axes: Basis = KeypointsMotion.level_axes(_skeleton)
	var rest: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	for frame in frames:
		var b: int = frame * KeypointsMotion.POINT_COUNT
		var down: float = depth * float(frame) / float(maxi(1, frames - 1))
		var middle: Vector3 = axes.y * (0.98 - 0.50 * down) - axes.z * 0.18 * down
		var hip_line: Vector3 = axes.x.rotated(axes.z.normalized(), -deg_to_rad(tilt_deg))
		var trunk: Vector3 = axes.y.rotated(axes.x.normalized(), deg_to_rad(65.0 * down)).rotated(axes.z.normalized(), deg_to_rad(tilt_deg))
		for side in 2:
			var outwards: float = 1.0 if side == 0 else -1.0
			var ankle: Vector3 = axes.x * 0.14 * outwards + axes.y * 0.09
			var hip: Vector3 = middle + hip_line * 0.115 * outwards
			var way: Vector3 = ankle - hip
			var along: float = (0.445 * 0.445 - 0.46 * 0.46 + way.length_squared()) / (2.0 * way.length())
			var aside: Vector3 = (axes.z + axes.x * 0.6 * outwards).slide(way.normalized()).normalized()
			var shoulder: Vector3 = middle + trunk * 0.52 + axes.x * 0.20 * outwards
			var moved: Vector3 = shoulder - rest[KeypointsMotion.L_SHOULDER + side]
			for k in [KeypointsMotion.L_SHOULDER + side, KeypointsMotion.L_ELBOW + side, KeypointsMotion.L_WRIST + side]:
				capture.points[b + k] = rest[k] + moved
			for k in 21:
				capture.points[b + KeypointsMotion.HAND_BASE[side] + k] = rest[KeypointsMotion.HAND_BASE[side] + k] + moved
			capture.points[b + KeypointsMotion.L_HIP + side] = hip
			capture.points[b + KeypointsMotion.L_KNEE + side] = hip + way.normalized() * along \
					+ aside * sqrt(maxf(0.0, 0.445 * 0.445 - along * along))
			capture.points[b + KeypointsMotion.L_ANKLE + side] = ankle
			for k in 3:
				var point: int = KeypointsMotion.L_BIG_TOE + side * 3 + k
				capture.points[b + point] = ankle + (rest[point] - rest[KeypointsMotion.L_ANKLE + side]).rotated(axes.y.normalized(),
						deg_to_rad(TOES_OUT_DEG * outwards))
	return capture


## The converted take on the rig, to be sought frame by frame.
func _played(capture: RefCounted) -> AnimationPlayer:
	var result = KeypointsMotion.convert(capture, _skeleton, String(_body.get_path_to(_skeleton)), false)
	assert_eq(result.error, "", "the conversion runs")
	var player: AnimationPlayer = AnimationPlayer.new()
	add_child_autofree(player)
	player.root_node = player.get_path_to(_body)
	var library: AnimationLibrary = AnimationLibrary.new()
	library.add_animation(&"take", result.animation)
	player.add_animation_library(&"test", library)
	player.play(&"test/take")
	player.pause()
	return player


## Knee bends (deg), the rig's and the filmed ones: [left, right, filmed left, filmed right].
func _knee_bends(capture: RefCounted, frame: int) -> Array[float]:
	var bends: Array[float] = []
	for filmed in [false, true]:
		for side in 2:
			var joints: Array[Vector3] = []
			for i in 3:
				if filmed:
					joints.append(capture.points[frame * KeypointsMotion.POINT_COUNT + KeypointsMotion.L_HIP + i * 2 + side])
				else:
					var bone_name: String = KeypointsMotion.SIDES[side] + KeypointsMotion.LEG_BONES[i]
					joints.append(_skeleton.get_bone_global_pose(_skeleton.find_bone(bone_name)).origin)
			bends.append(rad_to_deg((joints[1] - joints[0]).angle_to(joints[2] - joints[1])))
	return bends


func test_feet_that_stay_put_do_not_slide_in_a_squat() -> void:
	# With the thighs' and shins' angles copied alone, the feet slid by 15 cm: the rig's legs are not a person's.
	var capture = _squatting(16, 1.0)
	var player: AnimationPlayer = _played(capture)
	var start: Array[Vector3] = []
	for frame in capture.frames:
		player.seek(minf(frame / 30.0, player.current_animation_length - 1e-4), true)
		_skeleton.force_update_all_bone_transforms()
		var bends: Array[float] = _knee_bends(capture, frame)
		for side in 2:
			var foot: int = _skeleton.find_bone(StringName(KeypointsMotion.SIDES[side] + "Foot"))
			var pose: Transform3D = _skeleton.get_bone_global_pose(foot)
			if frame == 0:
				start.append(pose.origin)
			var name: String = "%s, frame %d" % [KeypointsMotion.SIDES[side], frame]
			assert_lt(pose.origin.distance_to(start[side]), 0.003, "%s: the foot stays where it stands" % name)
			var flat: Quaternion = Quaternion(Vector3.UP, deg_to_rad(TOES_OUT_DEG * (1.0 if side == 0 else -1.0)))
			var turned: float = _angle_deg(pose.basis.get_rotation_quaternion(),
					flat * _skeleton.get_bone_global_rest(foot).basis.get_rotation_quaternion())
			assert_lt(turned, 1.0, "%s: the foot stays flat (off by %.1f deg)" % [name, turned])
			assert_almost_eq(bends[side], bends[side + 2], 5.0, "%s: the knee bends as filmed" % name)
	assert_gt(_knee_bends(capture, capture.frames - 1)[2], 100.0, "this capture ends in a deep squat")


## Someone who stands, their legs about straight, as the cameras have them: the hips sway by 8 mm either way, the points of the feet
## tremble by 3 mm and those of the knees are 2 cm inside the leg's line, give or take 6 mm.
func _standing(frames: int) -> RefCounted:
	var capture = _squatting(frames, 0.0)
	var axes: Basis = KeypointsMotion.level_axes(_skeleton)
	for frame in frames:
		var b: int = frame * KeypointsMotion.POINT_COUNT
		var t: float = frame / capture.fps
		for k in KeypointsMotion.POINT_COUNT:
			if k >= KeypointsMotion.L_ANKLE and k < KeypointsMotion.HAND_BASE[0] and _carrier(k).ends_with("Foot"):
				var aside: float = sin(TAU * (1.3 + 0.2 * (k % 4)) * t + k)
				capture.points[b + k] += (axes.x * aside + axes.z * sin(TAU * (0.9 + 0.3 * (k % 3)) * t + 2 * k)) * 0.003
			else:
				capture.points[b + k] += axes.y * 0.0125 + axes.x * 0.008 * sin(TAU * 0.4 * t) + axes.z * 0.006 * sin(TAU * 0.27 * t)
		for side in 2:
			var hip: Vector3 = capture.points[b + KeypointsMotion.L_HIP + side]
			var ankle: Vector3 = capture.points[b + KeypointsMotion.L_ANKLE + side]
			var inside: Vector3 = -axes.x * (1.0 if side == 0 else -1.0)
			capture.points[b + KeypointsMotion.L_KNEE + side] = hip.lerp(ankle, 0.49) + inside * (0.02 + 0.006 * sin(TAU * 1.1 * t + side)) \
					+ axes.z * 0.004 * sin(TAU * 1.7 * t + side)
	return capture


func test_someone_standing_keeps_feet_and_knees_still() -> void:
	# Was (2026-12-29): the knees went from side to side by up to 5 cm, over feet that trembled.
	var capture = _standing(90)
	var player: AnimationPlayer = _played(capture)
	for side in 2:
		var places: Array[AABB] = [AABB(), AABB()]  # of the knee, of the foot
		var before: Vector3 = Vector3.ZERO
		var turned: float = 0.0
		var fastest: float = 0.0
		var off: float = 0.0  # how far from where the foot points the knee does (deg)
		var first: Quaternion
		for frame in capture.frames:
			player.seek(minf(frame / 30.0, player.current_animation_length - 1e-4), true)
			_skeleton.force_update_all_bone_transforms()
			var joints: Array[Transform3D] = []
			for bone_name in KeypointsMotion.LEG_BONES:
				joints.append(_skeleton.get_bone_global_pose(_skeleton.find_bone(KeypointsMotion.SIDES[side] + bone_name)))
			if frame == 0:
				first = joints[2].basis.get_rotation_quaternion()
				places = [AABB(joints[1].origin, Vector3.ZERO), AABB(joints[2].origin, Vector3.ZERO)]
			else:
				fastest = maxf(fastest, joints[1].origin.distance_to(before) * 30.0)
			before = joints[1].origin
			places = [places[0].expand(joints[1].origin), places[1].expand(joints[2].origin)]
			turned = maxf(turned, _angle_deg(joints[2].basis.get_rotation_quaternion(), first))
			var along: Vector3 = (joints[2].origin - joints[0].origin).normalized()
			var ahead: Vector3 = KeypointsMotion._foot_ahead(_skeleton, _skeleton.find_bone(KeypointsMotion.SIDES[side] + "Foot"),
					joints[2].basis.get_rotation_quaternion())
			off = maxf(off, rad_to_deg((joints[1].origin - joints[0].origin).slide(along).angle_to(ahead.slide(along))))
		var name: String = KeypointsMotion.SIDES[side]
		assert_lt(places[1].size.length(), 0.002, "%s: the foot does not move (m)" % name)
		assert_lt(turned, 0.5, "%s: nor turn (deg)" % name)
		assert_lt(places[0].size.x, 0.012, "%s: the knee goes from side to side as the hips do, no more (m)" % name)
		assert_lt(fastest, 0.05, "%s: slowly (m/s)" % name)
		assert_lt(off, 5.0, "%s: it points where the foot does (deg)" % name)


func test_a_foot_that_goes_somewhere_is_not_held() -> void:
	var up: Vector3 = KeypointsMotion.level_axes(_skeleton).y
	var walking = _squatting(60, 0.0)
	var tiptoe = _squatting(60, 0.0)
	var base: int = KeypointsMotion.L_BIG_TOE
	var foot: Array[int] = [KeypointsMotion.L_ANKLE, base, base + 1, base + 2]
	for frame in 60:
		var b: int = frame * KeypointsMotion.POINT_COUNT
		var toes: Vector3 = (tiptoe.points[b + base] + tiptoe.points[b + base + 1]) * 0.5
		var across: Vector3 = up.cross(toes - tiptoe.points[b + base + 2]).normalized()
		var rise: float = deg_to_rad(30.0) * smoothstep(20.0, 40.0, float(frame))
		for k in foot:
			walking.points[b + k] -= KeypointsMotion.level_axes(_skeleton).z * 0.45 * frame / 30.0
			tiptoe.points[b + k] = toes + (tiptoe.points[b + k] - toes).rotated(across, rise)
	var belt: PackedVector3Array = walking.points.duplicate()
	KeypointsMotion._hold_standing_foot(belt, 60, 30.0, 0, up)
	assert_eq(belt, walking.points, "a foot goes with the treadmill's belt")
	var stood: PackedVector3Array = tiptoe.points.duplicate()
	KeypointsMotion._hold_standing_foot(stood, 60, 30.0, 0, up)
	var last: int = 59 * KeypointsMotion.POINT_COUNT
	assert_gt((stood[last + base + 2] - stood[base + 2]).dot(up), 0.06, "a heel comes up while the toes stay (m)")
	assert_lt(stood[last + base].distance_to(stood[base]), 0.001, "which are held (m)")


func test_hips_tilted_sideways_leave_the_standing_leg_straight() -> void:
	# Weight on one leg, the other hip dropped, the trunk leaning the other way: hips square to the trunk bent the leg
	# that carries.
	var capture = _squatting(2, 0.0, 6.0)
	var player: AnimationPlayer = _played(capture)
	player.seek(0.0, true)
	_skeleton.force_update_all_bone_transforms()
	var bends: Array[float] = _knee_bends(capture, 0)
	assert_gt(bends[2] - bends[3], 10.0, "one knee of this capture is bent, the other hardly")
	for side in 2:
		assert_almost_eq(bends[side], bends[side + 2], 5.0, "%s knee as filmed" % KeypointsMotion.SIDES[side])


func test_the_neck_leans_to_where_the_head_is() -> void:
	# Head carried forward and to the side, the gaze still level: the head's turn alone says nothing of it.
	var forward: Quaternion = _local_axis_rotation(&"Neck", Vector3.RIGHT, 35.0) * _local_axis_rotation(&"Neck", Vector3.BACK, 20.0)
	var globals: Dictionary = _pose({&"Neck": forward, &"Head": _local_axis_rotation(&"Head", Vector3.BACK, -20.0)
			* _local_axis_rotation(&"Head", Vector3.RIGHT, -35.0)})
	var capture = _capture(globals, 2)
	var filmed: Vector3 = (capture.points[KeypointsMotion.L_EAR] + capture.points[KeypointsMotion.R_EAR]
			- capture.points[KeypointsMotion.L_SHOULDER] - capture.points[KeypointsMotion.R_SHOULDER]) * 0.5
	var result = _convert_capture(capture)
	var animated: Dictionary = _animated_globals(result.animation)
	var origins: Dictionary = _animated_origins(result)
	var rest: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	var head: int = _skeleton.find_bone(&"Head")
	var turn: Quaternion = (animated[head] as Quaternion) * _skeleton.get_bone_global_rest(head).basis.get_rotation_quaternion().inverse()
	var ears: Vector3 = (origins[head] as Vector3) + turn * ((rest[KeypointsMotion.L_EAR] + rest[KeypointsMotion.R_EAR]) * 0.5
			- _skeleton.get_bone_global_rest(head).origin)
	var shoulders: Vector3 = ((origins[_skeleton.find_bone(&"LeftUpperArm")] as Vector3)
			+ (origins[_skeleton.find_bone(&"RightUpperArm")] as Vector3)) * 0.5
	# 15 deg with the neck turned half as much as the head; the neck is but a third of the way from the shoulders to the ears.
	assert_lt(rad_to_deg((ears - shoulders).angle_to(result.capture_to_rig * filmed)), 11.0, "the head is carried towards where it was filmed")
	var expected: Quaternion = (globals[head] as Transform3D).basis.get_rotation_quaternion()
	assert_lt(_angle_deg(animated[head], expected), 1.0, "and looks where it was filmed looking")


func test_an_arm_reaching_far_never_locks() -> void:
	assert_almost_eq(KeypointsMotion.soft_reach(0.3, 0.5), 0.3, 1e-6, "within its reach, it goes there")
	var before: float = 0.0
	for i in range(1, 40):
		var reached: float = KeypointsMotion.soft_reach(i * 0.05, 0.5)
		assert_between(reached, before, 0.4951, "further asked, never less far, never straight")
		before = reached


func test_a_straight_arm_keeps_a_finite_twist() -> void:
	# Elbow opened to straight: the bend plane vanishes, the torso must take over without NaN.
	var upper: Vector3 = MocapRig.bone_origin(_skeleton, &"LeftLowerArm") - MocapRig.bone_origin(_skeleton, &"LeftUpperArm")
	var fore: Vector3 = MocapRig.bone_origin(_skeleton, &"LeftHand") - MocapRig.bone_origin(_skeleton, &"LeftLowerArm")
	var straighten: float = -rad_to_deg(upper.angle_to(fore))
	var deltas: Dictionary = {
		&"LeftLowerArm": _local_axis_rotation(&"LeftLowerArm", upper.cross(fore).normalized(), straighten),
	}
	var globals: Dictionary = _pose(deltas)
	var animated: Dictionary = _animated_globals(_convert(globals).animation)
	for bone_name in [&"LeftUpperArm", &"LeftLowerArm"]:
		var bone: int = _skeleton.find_bone(bone_name)
		var q: Quaternion = animated[bone]
		assert_true(q.is_finite(), "%s rotation is finite" % bone_name)
		var expected: Quaternion = (globals[bone] as Transform3D).basis.get_rotation_quaternion()
		assert_lt(_angle_deg(q, expected), 10.0, "%s close to the straightened arm" % bone_name)


func test_the_loop_blend_closes_the_loop() -> void:
	var capture = _capture(_pose({}), 30)
	var turned: Dictionary = _pose({&"Head": _local_axis_rotation(&"Head", Vector3.UP, 30.0)})
	var last = _capture(turned, 1)
	# The last third of the clip turned (not one frame: the head is smoothed over a few).
	for frame in range(20, 30):
		for k in KeypointsMotion.POINT_COUNT:
			capture.points[frame * KeypointsMotion.POINT_COUNT + k] = last.points[k]
	capture.loop = true
	var prefix: String = String(_body.get_path_to(_skeleton))
	var result = KeypointsMotion.convert(capture, _skeleton, prefix, true, 1.0, 0.0, 0.5)
	assert_gt(result.loop_gap_deg, 10.0, "the head's turn is the gap the blend absorbs")
	var animation: Animation = result.animation
	for track in animation.get_track_count():
		if animation.track_get_type(track) != Animation.TYPE_ROTATION_3D:
			continue
		var first: Quaternion = animation.rotation_track_interpolate(track, 0.0)
		var end: Quaternion = animation.rotation_track_interpolate(track, animation.length)
		assert_lt(_angle_deg(first, end), 0.1, "%s ends where it starts" % animation.track_get_path(track))


func test_impossible_joints_are_brought_back() -> void:
	# A finger bent sideways and backwards, an elbow bent the wrong way, a knee bent forwards: each comes back to
	# the nearest turn a human joint can make, whatever the capture says.
	var axes: Basis = KeypointsMotion.level_axes(_skeleton)
	var joints: Dictionary = KeypointsMotion.joint_frames(_skeleton, KeypointsMotion.rest_keypoints(_skeleton), axes)
	# bone -> [flexion, side swing, twist] (deg)
	var cases: Dictionary = {
		&"LeftIndexIntermediate": [-70.0, 50.0, 0.0],
		&"LeftLowerArm": [-60.0, 0.0, 0.0],
		&"RightLowerLeg": [-45.0, 0.0, 0.0],
		&"Head": [0.0, 0.0, 120.0],
	}
	for bone_name in cases:
		var bone: int = _skeleton.find_bone(bone_name)
		var joint: Dictionary = joints[bone]
		var rest_local: Quaternion = _skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
		var spec: Array = cases[bone_name]
		var turn: Quaternion = Quaternion(joint["flex"], deg_to_rad(spec[0])) * Quaternion(joint["side"], deg_to_rad(spec[1]))
		turn = turn * Quaternion(joint["along"], deg_to_rad(spec[2]))
		var kept: Array = KeypointsMotion.limit_joint(rest_local, rest_local * turn, joint)
		assert_gt(kept[1], 5.0, "%s was outside its joint" % bone_name)
		var again: Array = KeypointsMotion.limit_joint(rest_local, kept[0], joint)
		assert_lt(again[1], 0.5, "%s is now inside its joint (%.1f deg out)" % [bone_name, again[1]])
	# A bend a human makes is left alone.
	var elbow: int = _skeleton.find_bone(&"LeftLowerArm")
	var rest_elbow: Quaternion = _skeleton.get_bone_rest(elbow).basis.get_rotation_quaternion()
	var bent: Quaternion = rest_elbow * Quaternion(joints[elbow]["flex"], deg_to_rad(60.0))
	assert_lt(KeypointsMotion.limit_joint(rest_elbow, bent, joints[elbow])[1], 0.01, "a 60 deg elbow bend is kept")


## Rotation by `degrees` about a SKELETON-space axis, expressed in the bone's rest frame (applied after it).
func _local_axis_rotation(bone_name: StringName, axis: Vector3, degrees: float) -> Quaternion:
	var rest: Quaternion = _skeleton.get_bone_global_rest(_skeleton.find_bone(bone_name)).basis.get_rotation_quaternion()
	return Quaternion(rest.inverse() * axis.normalized(), deg_to_rad(degrees))
