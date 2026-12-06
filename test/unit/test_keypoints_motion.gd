extends GutTest
## The multi-camera keypoints converter turns points back into the rotations that made them. The points are
## built from the rig itself (each rest keypoint carried by its bone through a known pose), so a mapping, a
## sign or a twist reference gone wrong shows as a bone off by tens of degrees.

const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const MocapRig := preload("res://test/animation/mocap_rig.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")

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
	var capture = KeypointsMotion.Capture.new()
	capture.frames = frames
	capture.fps = 30.0
	for frame in frames:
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
	var capture = _capture(globals, frames)
	var prefix: String = String(_body.get_path_to(_skeleton))
	var result = KeypointsMotion.convert(capture, _skeleton, prefix, true, 1.0, 0.0, loop_blend)
	assert_eq(result.error, "", "the conversion runs")
	return result


func test_the_rest_pose_gives_the_rest_pose() -> void:
	var result = _convert(_pose({}))
	var animated: Dictionary = _animated_globals(result.animation)
	for bone in animated:
		var rest: Quaternion = _skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion()
		assert_lt(_angle_deg(animated[bone], rest), 0.5, "%s stays at rest" % _skeleton.get_bone_name(bone))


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
