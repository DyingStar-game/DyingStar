extends RefCounted

## Turns multi-camera 3D keypoints (.npz written by tools/character/mocap/triangulate.py) into an Animation
## for our humanoid rig, with no body model in between.
##
## The .npz holds the 133 COCO-WholeBody points of every frame, in metres, Y up, floor at Y = 0:
##   keypoints (frames, 133, 3), valid (frames, 133), fps (1,), loop (1,), and for the hands, laid on the pictures
##   as jointed models (hand_fit.py): hand_model (2,), finger_axis (frames, 2, 5, 3)
##
## Each mapped bone gets a frame built from two directions measured on the points: the bone's own direction
## (towards the next joint) and a second one that fixes its twist (the elbow's bend plane, the palm's width,
## the foot's forward...). The very same construction is run on the rig's REST pose, where the points are the
## bones' rest positions (plus heels, ears, nose and fingertips attached to their bones), so
##   posed global = (capture frame * rest frame^-1) * global rest
## turns each bone by exactly what separates the capture from the rest, whatever axis convention the rig's
## bones follow. Bone lengths stay the character's own; the hips' position is carried, scaled to its legs, and the
## legs reach for where the feet were filmed (see _stand).

const MocapRig := preload("res://test/animation/mocap_rig.gd")

const POINT_COUNT := 133
const NOSE := 0
const L_EYE := 1
const R_EYE := 2
const L_EAR := 3
const R_EAR := 4
const L_SHOULDER := 5
const R_SHOULDER := 6
const L_ELBOW := 7
const R_ELBOW := 8
const L_WRIST := 9
const R_WRIST := 10
const L_HIP := 11
const R_HIP := 12
const L_KNEE := 13
const R_KNEE := 14
const L_ANKLE := 15
const R_ANKLE := 16
const L_BIG_TOE := 17
const L_SMALL_TOE := 18
const L_HEEL := 19
const R_BIG_TOE := 20
const R_SMALL_TOE := 21
const R_HEEL := 22
## First point of each hand: + 0 wrist, 1..4 thumb (CMC, MCP, IP, tip), then index, middle, ring and
## little finger, 4 points each (MCP, PIP, DIP, tip).
const HAND_BASE: PackedInt32Array = [91, 112]
const FINGERS: Array[String] = ["Thumb", "Index", "Middle", "Ring", "Little"]
const THUMB_BONES: Array[String] = ["Metacarpal", "Proximal", "Distal"]
const FINGER_BONES: Array[String] = ["Proximal", "Intermediate", "Distal"]
const SIDES: Array[String] = ["Left", "Right"]
const ARM_BONES: Array[String] = ["UpperArm", "LowerArm", "Hand"]
const LEG_BONES: Array[String] = ["UpperLeg", "LowerLeg", "Foot"]

## Below this bend (deg) the elbow / knee plane is noise: the twist comes from the torso / the foot instead,
## fully from the plane above ARM_BEND_FULL / LEG_BEND_FULL.
const ARM_BEND_START := 10.0
const ARM_BEND_FULL := 25.0
const LEG_BEND_START := 15.0
const LEG_BEND_FULL := 30.0
## Which way a knee points can be told sooner (deg): from the foot under x, from the captured knee over y.
const KNEE_POINTS_DEG := Vector2(5.0, 15.0)
## Where the rest pose's nose sits (deg BELOW the line from the ears' middle, horizontal) for a level gaze, as
## RTMW places the points: its "ears" sit low on the head, so a level look puts the nose ABOVE them (-10,
## measured on a 4-camera idle take on 2026-11-28). head_pitch_up_deg corrects a capture that disagrees.
const REST_NOSE_DROP_DEG := -10.0
## How far RTMW's heel (the back of it) sits above its toes (their tips) on a foot flat on the floor, seen from the toes:
## 4.2 to 5.6 deg on the eight feet measured on 2026-12-29. Without it the character stood with its toes in the ground.
const REST_HEEL_UP_DEG := 5.0
## Where the thumb's pad faces on the rig's rest hand: (towards the thumb's side, along the fingers, out of the
## palm). Read off the mesh (the thumb is flatter from nail to pad, its last two phalanges agree within 20 deg);
## the thumb bends towards its pad, across the palm, not into it like the fingers.
const THUMB_PAD := Vector3(-0.80, 0.20, 0.57)
## A knee does not bend backwards: within so much (m) of the line from the hip to the ankle, it is brought gently in front of it.
const KNEE_AHEAD_M := 0.008
## The neck and head are smoothed over this many seconds each side: seen from behind (a person turning round),
## RTMW guesses the nose and ears and the head would nod for a few frames.
const HEAD_SMOOTH_S := 0.15

## The arms keep the captured angles: the rig's are a quarter shorter than the person's (48 cm from shoulder to
## wrist, 62 filmed), and reaching for where the hands were filmed locked its elbows straight. Only a palm on the body
## goes where it was filmed (m from the skin: fully under x, not at all over y; hands on the hips, the thighs), and two
## hands near each other keep what lies between them (m between the wrists; a clap, a box carried: see _meet).
const HANDS_TOGETHER_M := Vector2(0.45, 0.65)
const HAND_ON_BODY_M := Vector2(0.02, 0.08)
## Wrists that have crossed each other by this much (m: not at all under x, fully over y) are folded arms: each hand lies
## on the other arm, not against the other hand. It keeps the distance to it it was filmed at, up to this far from it
## (m: fully under x, not at all over y): the copied angles alone bring it nearer, and fingers come out of the sleeve.
const ARMS_CROSSED_M := Vector2(0.0, 0.10)
const HAND_ON_ARM_M := Vector2(0.12, 0.25)
## A hand on the head keeps its place on it, seen from the middle of the ears (m from the palm to the scalp: fully under x,
## not at all over y): at the copied angles, the rig's shorter arm holds it above the head.
const HAND_ON_HEAD_M := Vector2(0.06, 0.14)
## The skull as a ball (m): how far its middle is above the ears' and behind it, its radius.
const SKULL_UP_M := 0.045
const SKULL_BACK_M := 0.01
const SKULL_RADIUS_M := 0.105
## Where RTMW would see the middle of the ears on the rig's head, from the Head bone's joint (m: up, forward): 5 cm under
## the mesh's eyes, as on the person. rest_keypoints has them higher, which only its directions are used for.
const RIG_EARS_M := Vector2(-0.008, -0.011)
## What gives, and by how much, for two hands to keep what lies between them on arms too short: both move together (m),
## the line from one to the other turns (deg), the elbows bend otherwise than filmed (deg).
const MEET_SHIFT_M := 0.05
const MEET_TILT_DEG := 3.0
const MEET_BEND_DEG := 4.0
## What gives, and by how much, for both feet to stand where they were filmed on legs that are not the person's: the hips
## move (m), the knees bend otherwise than filmed (deg).
const STAND_SHIFT_M := 0.03
const STAND_BEND_DEG := 3.0
## A foot that stands is held still, its toes staying within so much (m) of one place, slower than this (m/s), for this long at
## least (s): its points tremble by a few millimetres and turn it by 3 deg, which sent the thigh and the knee over it to and fro.
const STANDS_WITHIN_M := 0.025
const STANDS_MPS := 0.06
const STANDS_S := 0.4
## Its points are read over this many seconds each side, to tell.
const STANDS_SMOOTH_S := 0.1
## It comes to where it is held, and leaves it, in this time (s).
const STANDS_EASE_S := 0.2
## Its heel comes up as filmed (someone who squats), but for these first degrees.
const STANDS_HEEL_DEG := 5.0
## A hand on the body is followed there only as far as the arm goes: fully under x, not at all over y (share of the
## arm's length). An arm hanging along the thigh is past it.
const ON_BODY_REACH := Vector2(0.92, 1.08)
## Reaching further than this share of its length, the arm goes less and less far: it never locks.
const REACH_SOFT := 0.85
## The trunk and thighs a palm can rest on: [point, point, distance (m) from the line between them to the skin].
const BODY_PARTS: Array = [
	[L_SHOULDER, R_HIP, 0.13], [R_SHOULDER, L_HIP, 0.13], [L_HIP, L_KNEE, 0.085], [R_HIP, R_KNEE, 0.085],
]

## What a human joint can do, per bone (its rotation from the rig's rest, relative to its parent), in degrees:
## [flexion min, flexion max, side swing (+-), twist about the bone (+-)]. Flexion turns the bone towards the
## body's front (spine, neck, head, shoulder, hip), the forearm towards the biceps, the shin backwards, the foot's
## toes up, the hand and the phalanges towards the palm. Elbow, knee and phalanges count from the straight limb
## (the rig's rest bend is taken off), the others from the rest pose. A turn outside comes from a bad triangulation (a phalanx
## is a few pixels long in 1080p, a hidden wrist is guessed) and is brought back to the nearest possible one.
## The shoulder's and the hip's side swing and twist are wide: far from the rest pose they do not read as on a body (thighs
## 25 deg apart in a deep squat count for 90), and cut to a narrower limit they folded the knees sideways.
const JOINT_LIMITS: Dictionary = {
	"Spine": [-25.0, 40.0, 30.0, 30.0],
	"Chest": [-20.0, 30.0, 25.0, 25.0],
	"UpperChest": [-15.0, 25.0, 20.0, 20.0],
	"Neck": [-30.0, 40.0, 30.0, 45.0],
	"Head": [-25.0, 35.0, 30.0, 45.0],
	"UpperArm": [-180.0, 180.0, 180.0, 100.0],
	"LowerArm": [-10.0, 150.0, 10.0, 120.0],
	"Hand": [-75.0, 85.0, 35.0, 20.0],
	"UpperLeg": [-35.0, 130.0, 100.0, 100.0],
	"LowerLeg": [-10.0, 150.0, 8.0, 30.0],
	"Foot": [-55.0, 45.0, 30.0, 25.0],
	"ThumbMetacarpal": [-50.0, 50.0, 50.0, 30.0],
	"ThumbProximal": [-25.0, 75.0, 30.0, 20.0],
	"ThumbDistal": [-25.0, 90.0, 10.0, 10.0],
	"Proximal": [-25.0, 95.0, 25.0, 10.0],
	"Intermediate": [-10.0, 110.0, 4.0, 4.0],
	"Distal": [-10.0, 85.0, 4.0, 4.0],
}


## Everything read from the .npz, or an error message.
class Capture extends RefCounted:
	var error: String = ""
	var frames: int = 0
	var fps: float = 30.0
	var loop: bool = false
	var points: PackedVector3Array = []  # frames x 133, metres, Y up
	var valid: PackedByteArray = []  # frames x 133
	# Left, right: whether the hand's points are those of a jointed hand laid on the pictures. The others (never seen
	# well enough, or a file from before hand_fit.py) are left at rest, in line with the forearm.
	var hand_model: Array[bool] = [false, false]
	# frames x 2 hands x 5 fingers: the axis the finger's joints bend about, towards the palm by a positive turn.
	var finger_axes: PackedVector3Array = []


## What the conversion produced, with numbers worth printing.
class Result extends RefCounted:
	var error: String = ""
	var animation: Animation
	var frames: int = 0
	var fps: float = 0.0
	var mapped_bones: int = 0
	var height_scale: float = 1.0
	var travel_m: float = 0.0
	var loop_gap_deg: float = 0.0  # largest rotation the loop blend had to absorb
	var loop_gap_bone: String = ""  # the bone that had to turn that much
	var missing: PackedStringArray = []  # keypoint groups never seen
	# bone name -> [frames brought back within JOINT_LIMITS, largest excess deg, [frames by flexion, side, twist]]
	var limited: Dictionary = {}
	var capture_to_rig: Basis = Basis()  # turns a capture point into skeleton space (before the scale)
	# Capture (calibration world, metres) -> skeleton space, where the hips are put when not in place: a camera of
	# the calibration carried through it films the character from where the real camera filmed the person.
	var capture_to_skeleton: Transform3D = Transform3D()
	# Left, right: from the rig's shoulder to where the wrist was filmed, against the filmed shoulder to wrist (median).
	# RTMW's shoulder sits above the joint, so an arm of the filmed length would be too long for the rig's shoulder.
	var arm_ratio: Vector2 = Vector2.ONE


static func load_capture(path: String) -> Capture:
	var capture: Capture = Capture.new()
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(path) != OK:
		capture.error = "cannot open %s" % path
		return capture
	var points: Dictionary = MocapRig.read_npy(zip, "keypoints.npy")
	var valid: Dictionary = MocapRig.read_npy(zip, "valid.npy")
	var fps: Dictionary = MocapRig.read_npy(zip, "fps.npy")
	var loop: Dictionary = MocapRig.read_npy(zip, "loop.npy")
	var model: Dictionary = MocapRig.read_npy(zip, "hand_model.npy")
	var bend_axes: Dictionary = MocapRig.read_npy(zip, "finger_axis.npy")
	zip.close()
	for array in [points, valid, fps]:
		if array.has("error"):
			capture.error = array["error"]
			return capture
	var shape: Array = points["shape"]
	if shape.size() != 3 or shape[1] != POINT_COUNT or shape[2] != 3:
		capture.error = "keypoints has shape %s, expected (frames, %d, 3)" % [shape, POINT_COUNT]
		return capture
	capture.frames = shape[0]
	capture.fps = float(fps["data"][0])
	capture.loop = not loop.has("error") and loop["data"].size() > 0 and loop["data"][0] > 0.5
	var data: PackedFloat32Array = points["data"]
	var flags: PackedFloat32Array = valid["data"]
	capture.points.resize(capture.frames * POINT_COUNT)
	capture.valid.resize(capture.frames * POINT_COUNT)
	for i in capture.points.size():
		var p: Vector3 = Vector3(data[i * 3], data[i * 3 + 1], data[i * 3 + 2])
		var ok: bool = flags[i] > 0.5 and p.is_finite()
		capture.points[i] = p if ok else Vector3.ZERO
		capture.valid[i] = 1 if ok else 0
	if not model.has("error") and not bend_axes.has("error"):
		var values: PackedFloat32Array = bend_axes["data"]
		for i in capture.frames * 10:
			capture.finger_axes.append(Vector3(values[i * 3], values[i * 3 + 1], values[i * 3 + 2]))
		for side in 2:
			capture.hand_model[side] = model["data"][side] > 0.5
	return capture


## Builds the animation. `prefix` is the skeleton's path from the AnimationPlayer's root node. With
## `in_place`, the hips keep their height and sway but not their travel across the floor. `finger_strength`
## 0 leaves the hands at the character's rest. `loop_blend_s` > 0 on a looping capture eases its last
## seconds into its first frame so the loop has no jump.
static func convert(
	capture: Capture,
	skeleton: Skeleton3D,
	prefix: String,
	in_place: bool,
	finger_strength: float = 1.0,
	head_pitch_up_deg: float = 0.0,
	loop_blend_s: float = 0.0,
	hands_as_filmed: bool = false
) -> Result:
	var result: Result = Result.new()
	result.frames = capture.frames
	result.fps = capture.fps
	if capture.frames < 2:
		result.error = "the capture has %d frame(s)" % capture.frames
		return result
	var hips: int = skeleton.find_bone(&"Hips")
	if hips == -1:
		result.error = "the skeleton has no 'Hips' bone: is the glTF imported with humanoid retargeting?"
		return result

	var axes: Basis = level_axes(skeleton)
	var points: PackedVector3Array = _fill_gaps(capture.points, capture.valid, capture.frames)
	var seen: PackedByteArray = _seen_points(capture.valid, capture.frames)
	result.missing = _missing_groups(seen)
	# Capture -> skeleton space: turn the capture about Y so its hips face the rig's forward, then map its
	# (left, up, forward) on the rig's axes.
	var to_rig: Basis = axes * Basis(Quaternion(Vector3.UP, _heading(points, capture.frames)))
	for i in points.size():
		points[i] = to_rig * points[i]
	var finger_axes: PackedVector3Array = capture.finger_axes.duplicate()
	for i in finger_axes.size():
		finger_axes[i] = to_rig * finger_axes[i]
	result.capture_to_rig = to_rig

	var order: PackedInt32Array = MocapRig.parents_first(skeleton)
	var global_rest: Dictionary = {}
	for bone in order:
		global_rest[bone] = skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion()
	var head: int = skeleton.find_bone(&"Head")
	if head != -1:
		# Turning about the body's left axis by a positive angle lowers the face, so raise it with a negative one.
		var raise: Quaternion = Quaternion(axes.x.normalized(), -deg_to_rad(head_pitch_up_deg))
		global_rest[head] = raise * (global_rest[head] as Quaternion)
	var rest_points: PackedVector3Array = rest_keypoints(skeleton)
	var all_seen: PackedByteArray = []
	all_seen.resize(POINT_COUNT)
	all_seen.fill(1)
	var rest_axes: PackedVector3Array = rest_finger_axes(rest_points)
	var rest_frames: Dictionary = _bone_frames(rest_points, all_seen, axes, true, rest_axes)
	var keyed: Array[StringName] = _keyed_bones(skeleton, finger_strength > 0.0)
	var joints: Dictionary = joint_frames(skeleton, rest_points, axes)
	result.mapped_bones = keyed.size()

	# Scale and ground: capture legs -> rig legs; the capture's floor is Y = 0, the rig's is its ankles' rest
	# height minus the capture's standing ankle height.
	var rig_leg: float = _rig_leg(skeleton)
	var capture_leg: float = _capture_leg(points, capture.frames)
	var scale: float = rig_leg / maxf(capture_leg, 0.01)
	result.height_scale = scale
	var up: Vector3 = axes.y.normalized()
	var ankle_ref: float = _ankle_height(points, capture.frames, up)
	var rig_ankle: float = MocapRig.bone_origin(skeleton, &"LeftFoot").dot(up)
	var rest_mid_hip: Vector3 = (MocapRig.bone_origin(skeleton, &"LeftUpperLeg") + MocapRig.bone_origin(skeleton, &"RightUpperLeg")) * 0.5
	var hips_offset: Vector3 = skeleton.get_bone_global_rest(hips).origin - rest_mid_hip
	var hips_parent: int = skeleton.get_bone_parent(hips)
	var parent_rest: Transform3D = Transform3D()
	if hips_parent != -1:
		parent_rest = skeleton.get_bone_global_rest(hips_parent)
	var start_hip: Vector3 = _mid(points, 0, L_HIP, R_HIP)
	var rest_ground: Vector3 = rest_mid_hip - up * rest_mid_hip.dot(up)
	var start_ground: Vector3 = start_hip - up * start_hip.dot(up)
	var offset: Vector3 = rest_ground - start_ground * scale + up * (rig_ankle - ankle_ref * scale)
	result.capture_to_skeleton = Transform3D(to_rig.scaled(Vector3.ONE * scale), offset)
	for side in 2:
		_hold_standing_foot(points, capture.frames, capture.fps, side, up)
		_put_knee_in_line(points, capture.frames, side, up)

	# Per frame: local rotation of every keyed bone, the hips' position.
	var locals: Array = []  # per frame: Dictionary bone index -> Quaternion
	var arm_ratios: Array = [[], []]  # per side: see Result.arm_ratio
	var hips_positions: Array[Vector3] = []
	for frame in capture.frames:
		var frame_points: PackedVector3Array = points.slice(frame * POINT_COUNT, (frame + 1) * POINT_COUNT)
		var frame_axes: PackedVector3Array = finger_axes.slice(frame * 10, (frame + 1) * 10)
		for side in 2:
			if capture.hand_model[side]:
				_move_thumb_base(frame_points, rest_points, HAND_BASE[side])
			else:
				for finger in frame_axes.size() / 2:
					frame_axes[side * 5 + finger] = Vector3.ZERO
		var turns: Dictionary = _turns(_bone_frames(frame_points, seen, axes, false, frame_axes), rest_frames)
		var posed: Dictionary = {}
		var frame_locals: Dictionary = {}
		for bone in order:
			var parent: int = skeleton.get_bone_parent(bone)
			var parent_posed: Quaternion = posed.get(parent, Quaternion())
			var rest_local: Quaternion = skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
			var follow: Quaternion = parent_posed * rest_local
			var bone_name: StringName = skeleton.get_bone_name(bone)
			var target: Quaternion = follow
			if turns.has(bone_name):
				target = (turns[bone_name] as Quaternion) * (global_rest[bone] as Quaternion)
				if _is_finger(bone_name):
					# The fingers' shape goes with the hand, wherever its own limits left it.
					target = _carried_by_hand(skeleton, bone_name, posed, turns, global_rest) * target
			elif String(bone_name).ends_with("LowerArm") and joints.has(bone):
				# No hand to say how the forearm is turned about itself: the shortest way from the upper arm.
				var side: int = 0 if String(bone_name).begins_with("Left") else 1
				var fore: Vector3 = frame_points[L_WRIST + side] - frame_points[L_ELBOW + side]
				if fore.length_squared() > 1e-8:
					target = Quaternion((follow * (joints[bone]["along"] as Vector3)).normalized(), fore.normalized()) * follow
			elif bone_name == &"Neck" and head != -1 and turns.has(&"Head"):
				# The ears were never seen (see _bone_frames): it takes half the head's turn.
				target = follow.slerp((turns[&"Head"] as Quaternion) * (global_rest[bone] as Quaternion), 0.5)
			var local: Quaternion = (parent_posed.inverse() * target).normalized()
			if joints.has(bone):
				var kept: Array = limit_joint(rest_local, local, joints[bone])
				local = kept[0]
				if kept[1] > 0.5:
					var before: Array = result.limited.get(String(bone_name), [0, 0.0, [0, 0, 0]])
					var by_part: Array = (before[2] as Array).duplicate()
					by_part[kept[2]] += 1
					result.limited[String(bone_name)] = [before[0] + 1, maxf(before[1], kept[1]), by_part]
			if _is_finger(bone_name):
				local = local.slerp(rest_local, 1.0 - finger_strength).normalized()
			posed[bone] = parent_posed * local
			if keyed.has(bone_name):
				frame_locals[bone] = local
		var stand: Array[Vector3] = _stand(skeleton, order, posed, frame_points, scale)
		for side in 2:
			var foot: int = skeleton.find_bone(StringName(SIDES[side] + "Foot"))
			if turns.has(StringName(SIDES[side] + "Foot")):  # as filmed, wherever the shin copied from the person's left it
				posed[foot] = (turns[StringName(SIDES[side] + "Foot")] as Quaternion) * (global_rest[foot] as Quaternion)
		_point_knees(skeleton, order, posed)
		reach_for(skeleton, order, posed, frame_locals, LEG_BONES, [stand[1], stand[2]], joints, false)
		reach_for(skeleton, order, posed, frame_locals, ARM_BONES,
				_wrist_offsets(skeleton, order, posed, frame_points, scale, stand[0], hands_as_filmed, arm_ratios), joints, true)
		locals.append(frame_locals)

		var mid_hip: Vector3 = _mid(points, frame, L_HIP, R_HIP)
		var moved: Vector3 = mid_hip - start_hip
		moved -= up * moved.dot(up)
		if in_place:
			moved = Vector3.ZERO
		result.travel_m = maxf(result.travel_m, moved.length())
		var lift: float = (mid_hip.dot(up) - ankle_ref) * scale + rig_ankle
		var hip_center: Vector3 = rest_mid_hip - up * rest_mid_hip.dot(up) + up * lift + moved * scale + stand[0]
		var hips_turn: Quaternion = turns.get(&"Hips", Quaternion())
		hips_positions.append(hip_center + hips_turn * hips_offset)

	for side in 2:
		(arm_ratios[side] as Array).sort()
		if not (arm_ratios[side] as Array).is_empty():
			result.arm_ratio[side] = arm_ratios[side][arm_ratios[side].size() / 2]
	_smooth_bones(locals, skeleton, [&"Neck", &"Head"], int(round(HEAD_SMOOTH_S * capture.fps)))
	if capture.loop and loop_blend_s > 0.0:
		var gap: Array = _blend_loop(locals, hips_positions, int(round(loop_blend_s * capture.fps)))
		result.loop_gap_deg = gap[0]
		result.loop_gap_bone = skeleton.get_bone_name(gap[1]) if gap[1] != -1 else ""

	var animation: Animation = Animation.new()
	animation.length = float(capture.frames - 1) / capture.fps
	animation.loop_mode = Animation.LOOP_LINEAR
	var tracks: Dictionary = {}
	for bone in (locals[0] as Dictionary):
		var track: int = animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(track, NodePath("%s:%s" % [prefix, skeleton.get_bone_name(bone)]))
		tracks[bone] = track
	var hips_track: int = animation.add_track(Animation.TYPE_POSITION_3D)
	animation.track_set_path(hips_track, NodePath("%s:%s" % [prefix, skeleton.get_bone_name(hips)]))
	for frame in capture.frames:
		var time: float = float(frame) / capture.fps
		var frame_locals: Dictionary = locals[frame]
		for bone in frame_locals:
			animation.rotation_track_insert_key(tracks[bone], time, frame_locals[bone])
		# The skeleton multiplies position tracks by its motion_scale (0.968 on our rig): divide it out, or the hips
		# land 3 % nearer the origin (3 cm low, and further off the further the character walks).
		animation.position_track_insert_key(hips_track, time,
				parent_rest.affine_inverse() * hips_positions[frame] / skeleton.motion_scale)
	result.animation = animation
	return result


## The rig's left / up / forward with up = the skeleton's +Y (the floor's normal), not the hips-to-head line
## that rig_axes() uses: a capture's Y is the true vertical, and the rig's spine leans a few degrees.
static func level_axes(skeleton: Skeleton3D) -> Basis:
	var left: Vector3 = MocapRig.rig_axes(skeleton).x
	left.y = 0.0
	left = left.normalized()
	return Basis(left, Vector3.UP, left.cross(Vector3.UP))


## The rig's rest pose as keypoints, skeleton space: joints at their bones' rest positions; heels, toes,
## ears, eyes, nose and fingertips placed on their bones the way a real body carries them.
static func rest_keypoints(skeleton: Skeleton3D) -> PackedVector3Array:
	var axes: Basis = level_axes(skeleton)
	var left: Vector3 = axes.x.normalized()
	var up: Vector3 = axes.y.normalized()
	var forward: Vector3 = axes.z.normalized()
	var p: PackedVector3Array = []
	p.resize(POINT_COUNT)
	var o: Callable = func(bone: String) -> Vector3: return MocapRig.bone_origin(skeleton, StringName(bone))
	for side in 2:
		var s: String = SIDES[side]
		var outward: Vector3 = left if side == 0 else -left
		p[L_SHOULDER + side] = o.call(s + "UpperArm")
		p[L_ELBOW + side] = o.call(s + "LowerArm")
		p[L_WRIST + side] = o.call(s + "Hand")
		p[L_HIP + side] = o.call(s + "UpperLeg")
		p[L_KNEE + side] = o.call(s + "LowerLeg")
		p[L_ANKLE + side] = o.call(s + "Foot")
		var ankle: Vector3 = o.call(s + "Foot")
		var ball: Vector3 = o.call(s + "Toes")
		var sole: float = ball.dot(up)
		var toe_dir: Vector3 = ball - ankle
		toe_dir = (toe_dir - up * toe_dir.dot(up)).normalized()
		var base: int = L_BIG_TOE + side * 3
		p[base] = ball + toe_dir * 0.06 - outward * 0.02
		p[base + 1] = ball + toe_dir * 0.04 + outward * 0.03
		var heel: Vector3 = ankle - up * (ankle.dot(up) - sole) - forward * 0.05
		p[base + 2] = heel + up * heel.distance_to((p[base] + p[base + 1]) * 0.5) * tan(deg_to_rad(REST_HEEL_UP_DEG))
		var head: Vector3 = o.call("Head")
		var face: Vector3 = forward.rotated(left, deg_to_rad(REST_NOSE_DROP_DEG))
		p[L_EAR + side] = head + up * 0.07 + outward * 0.075
		p[L_EYE + side] = head + up * 0.09 + forward * 0.08 + outward * 0.032
		p[NOSE] = head + up * 0.07 + face * 0.11
		# Hand: wrist, then each finger's joints from its bones, the tip one segment beyond the last joint.
		var hand: int = HAND_BASE[side]
		p[hand] = o.call(s + "Hand")
		for finger in FINGERS.size():
			var bones: Array[String] = THUMB_BONES if finger == 0 else FINGER_BONES
			var joints: PackedVector3Array = []
			for segment in bones:
				joints.append(o.call(s + FINGERS[finger] + segment))
			var last: Vector3 = joints[2] - joints[1]
			joints.append(joints[2] + last.normalized() * maxf(0.015, last.length() * 0.8))
			for k in 4:
				p[hand + 1 + finger * 4 + k] = joints[k]
	return p


## The second rotation of each bone, from capture or rest points. `rest` swaps the knee's bend plane, noise on
## a nearly straight rest leg, for the body's forward.
## `finger_axes` (2 hands x 5 fingers): what each finger bends about; zero or missing leaves a hand and its fingers out.
static func _bone_frames(p: PackedVector3Array, seen: PackedByteArray, axes: Basis, rest: bool,
		finger_axes: PackedVector3Array) -> Dictionary:
	var frames: Dictionary = {}
	var ok: Callable = func(indices: Array) -> bool:
		for i in indices:
			if seen[i] == 0:
				return false
		return true
	if ok.call([L_SHOULDER, R_SHOULDER, L_HIP, R_HIP]):
		var mid_shoulder: Vector3 = (p[L_SHOULDER] + p[R_SHOULDER]) * 0.5
		var mid_hip: Vector3 = (p[L_HIP] + p[R_HIP]) * 0.5
		var torso_up: Vector3 = mid_shoulder - mid_hip
		var hip_left: Vector3 = (p[L_HIP] - p[R_HIP]).normalized()
		var shoulder_left: Vector3 = (p[L_SHOULDER] - p[R_SHOULDER]).normalized()
		# The hips tilt sideways as filmed, whatever the trunk leans: on a hip put 1 cm too high a straight leg bends by 15 deg.
		frames[&"Hips"] = _frame(hip_left, torso_up)
		frames[&"Spine"] = _frame(torso_up, hip_left.lerp(shoulder_left, 1.0 / 3.0))
		frames[&"Chest"] = _frame(torso_up, hip_left.lerp(shoulder_left, 2.0 / 3.0))
		frames[&"UpperChest"] = _frame(torso_up, shoulder_left)
		frames[&"chest_forward"] = shoulder_left.cross(torso_up)
	if ok.call([L_EAR, R_EAR, NOSE]):
		var ears: Vector3 = (p[L_EAR] + p[R_EAR]) * 0.5
		var ears_left: Vector3 = p[L_EAR] - p[R_EAR]
		frames[&"Head"] = _frame(ears_left, p[NOSE] - ears)
		if ok.call([L_SHOULDER, R_SHOULDER]):
			# No point on the neck: it goes from the shoulders to the ears, turned half as much as the head. Someone who
			# bends down looks up from the floor by it, not by the back.
			frames[&"Neck"] = _frame(ears - (p[L_SHOULDER] + p[R_SHOULDER]) * 0.5,
					ears_left.normalized() + (p[L_SHOULDER] - p[R_SHOULDER]).normalized())
	elif ok.call([L_EYE, R_EYE, NOSE]):
		frames[&"Head"] = _frame(p[L_EYE] - p[R_EYE], p[NOSE] - (p[L_EYE] + p[R_EYE]) * 0.5)
	for side in 2:
		var s: String = SIDES[side]
		var shoulder: int = L_SHOULDER + side
		var elbow: int = L_ELBOW + side
		var wrist: int = L_WRIST + side
		var hand: int = HAND_BASE[side]
		var index_mcp: int = hand + 5
		var middle_mcp: int = hand + 9
		var little_mcp: int = hand + 17
		var hand_known: bool = finger_axes.size() == 10 and finger_axes[side * 5] != Vector3.ZERO
		if ok.call([shoulder, elbow, wrist]):
			var upper: Vector3 = p[elbow] - p[shoulder]
			var fore: Vector3 = p[wrist] - p[elbow]
			frames[StringName(s + "UpperArm_bend")] = _frame(upper, fore)
			if frames.has(&"chest_forward"):
				frames[StringName(s + "UpperArm_neutral")] = _frame(upper, frames[&"chest_forward"])
			frames[StringName(s + "arm_bend_deg")] = rad_to_deg(upper.angle_to(fore))
			if hand_known:
				frames[StringName(s + "LowerArm")] = _frame(fore, p[index_mcp] - p[little_mcp])
		if hand_known:
			frames[StringName(s + "Hand")] = _frame(p[middle_mcp] - p[hand], p[index_mcp] - p[little_mcp])
			for finger in FINGERS.size():
				var bones: Array[String] = THUMB_BONES if finger == 0 else FINGER_BONES
				for segment in 3:
					var a: int = hand + 1 + finger * 4 + segment
					frames[StringName(s + FINGERS[finger] + bones[segment])] = _frame(p[a + 1] - p[a], finger_axes[side * 5 + finger])
		var hip: int = L_HIP + side
		var knee: int = L_KNEE + side
		var ankle: int = L_ANKLE + side
		var big_toe: int = L_BIG_TOE + side * 3
		var heel: int = big_toe + 2
		if ok.call([hip, knee, ankle, big_toe, big_toe + 1, heel]):
			var thigh: Vector3 = p[knee] - p[hip]
			var shin: Vector3 = p[ankle] - p[knee]
			var foot_forward: Vector3 = (p[big_toe] + p[big_toe + 1]) * 0.5 - p[heel]
			# Bent, the shin swings back from the thigh, so the opposite of the shin points the knee's forward.
			var bend_forward: Vector3 = axes.z if rest else -shin
			frames[StringName(s + "UpperLeg_bend")] = _frame(thigh, bend_forward)
			frames[StringName(s + "UpperLeg_foot")] = _frame(thigh, foot_forward)
			frames[StringName(s + "leg_bend_deg")] = rad_to_deg(thigh.angle_to(shin))
			frames[StringName(s + "LowerLeg")] = _frame(shin, foot_forward)
			frames[StringName(s + "Foot")] = _frame(foot_forward, p[ankle] - p[heel])
	return frames


## Capture frame x rest frame^-1 per bone; the upper limbs blend their two twist references by the bend.
static func _turns(capture: Dictionary, rest: Dictionary) -> Dictionary:
	var turns: Dictionary = {}
	for key in capture:
		var c = capture[key]
		if not (c is Basis) or not rest.has(key) or not (rest[key] is Basis):
			continue
		turns[key] = ((c as Basis) * (rest[key] as Basis).transposed()).get_rotation_quaternion()
	for s in SIDES:
		var bend_arm: StringName = StringName(s + "UpperArm_bend")
		var neutral_arm: StringName = StringName(s + "UpperArm_neutral")
		if turns.has(bend_arm) and turns.has(neutral_arm):
			var w: float = smoothstep(ARM_BEND_START, ARM_BEND_FULL, capture[StringName(s + "arm_bend_deg")])
			turns[StringName(s + "UpperArm")] = (turns[neutral_arm] as Quaternion).slerp(turns[bend_arm], w)
		elif turns.has(bend_arm):
			turns[StringName(s + "UpperArm")] = turns[bend_arm]
		var bend_leg: StringName = StringName(s + "UpperLeg_bend")
		var foot_leg: StringName = StringName(s + "UpperLeg_foot")
		if turns.has(bend_leg) and turns.has(foot_leg):
			var w: float = smoothstep(LEG_BEND_START, LEG_BEND_FULL, capture[StringName(s + "leg_bend_deg")])
			turns[StringName(s + "UpperLeg")] = (turns[foot_leg] as Quaternion).slerp(turns[bend_leg], w)
	return turns


## Orthonormal frame: Y along `primary`, X along the part of `hint` across it. Null when degenerate.
static func _frame(primary: Vector3, hint: Vector3) -> Variant:
	if primary.length_squared() < 1e-10:
		return null
	var y: Vector3 = primary.normalized()
	var x: Vector3 = hint - y * hint.dot(y)
	if x.length_squared() < 1e-10:
		return null
	x = x.normalized()
	return Basis(x, y, x.cross(y))


## Bones the animation keys: torso, head, limbs, and the fingers when they are wanted.
static func _keyed_bones(skeleton: Skeleton3D, fingers: bool) -> Array[StringName]:
	var names: Array[StringName] = [&"Hips", &"Spine", &"Chest", &"UpperChest", &"Neck", &"Head"]
	for s in SIDES:
		for part in ["UpperArm", "LowerArm", "Hand", "UpperLeg", "LowerLeg", "Foot"]:
			names.append(StringName(s + part))
		if fingers:
			for finger in FINGERS.size():
				for segment in (THUMB_BONES if finger == 0 else FINGER_BONES):
					names.append(StringName(s + FINGERS[finger] + segment))
	var present: Array[StringName] = []
	for bone_name in names:
		if skeleton.find_bone(bone_name) != -1:
			present.append(bone_name)
	return present


## The rig's rest hand as axes: X towards the thumb's side, Y along the fingers, Z out of the palm (the side the
## fingers curl to at rest, 7-21 deg each). Not a rotation on the left hand: its mirror image.
static func rest_palm(rest_points: PackedVector3Array, side: int) -> Basis:
	var hand: int = HAND_BASE[side]
	var y: Vector3 = (rest_points[hand + 9] - rest_points[hand]).normalized()
	var x: Vector3 = rest_points[hand + 5] - rest_points[hand + 17]
	x = (x - y * x.dot(y)).normalized()
	var curl: Vector3 = Vector3.ZERO
	for finger in range(1, 5):
		var a: Vector3 = rest_points[hand + 1 + finger * 4]
		var b: Vector3 = rest_points[hand + 2 + finger * 4]
		var c: Vector3 = rest_points[hand + 3 + finger * 4]
		curl += (c - b).normalized() - (b - a).normalized()
	var z: Vector3 = x.cross(y)
	return Basis(x, y, z if curl.dot(z) >= 0.0 else -z)


## 2 hands x 5 fingers: what each of the rig's fingers bends about, towards the palm by a positive turn; the
## thumb towards its pad (THUMB_PAD).
static func rest_finger_axes(rest_points: PackedVector3Array) -> PackedVector3Array:
	var out: PackedVector3Array = []
	for side in 2:
		var palm: Basis = rest_palm(rest_points, side)
		for finger in FINGERS.size():
			var first: int = HAND_BASE[side] + 1 + finger * 4 + (1 if finger == 0 else 0)
			var along: Vector3 = rest_points[first + 1] - rest_points[first]
			var towards: Vector3 = palm * THUMB_PAD if finger == 0 else palm.z
			out.append(along.cross(towards).normalized())
	return out


## Puts the filmed thumb's first joint where the rig has its own (the two differ by a centimetre): aimed from
## there, the rig's thumb goes where the filmed one is, not merely parallel to it.
static func _move_thumb_base(p: PackedVector3Array, rest_points: PackedVector3Array, hand: int) -> void:
	var filmed = _frame(p[hand + 9] - p[hand], p[hand + 5] - p[hand + 17])
	var rest = _frame(rest_points[hand + 9] - rest_points[hand], rest_points[hand + 5] - rest_points[hand + 17])
	if filmed == null or rest == null:
		return
	var size: float = p[hand].distance_to(p[hand + 9]) / rest_points[hand].distance_to(rest_points[hand + 9])
	p[hand + 1] = p[hand] + (filmed as Basis) * ((rest as Basis).transposed() * (rest_points[hand + 1] - rest_points[hand])) * size


## What separates the rig's hand as posed from the hand as filmed (none unless its limits stopped it).
static func _carried_by_hand(skeleton: Skeleton3D, bone_name: StringName, posed: Dictionary, turns: Dictionary,
		global_rest: Dictionary) -> Quaternion:
	var hand_name: StringName = &"LeftHand" if String(bone_name).begins_with("Left") else &"RightHand"
	var hand: int = skeleton.find_bone(hand_name)
	if hand == -1 or not posed.has(hand) or not turns.has(hand_name):
		return Quaternion()
	var filmed: Quaternion = (turns[hand_name] as Quaternion) * (global_rest[hand] as Quaternion)
	return ((posed[hand] as Quaternion) * filmed.inverse()).normalized()


## Per limited bone (index): its anatomical axes in its own rest frame, and its JOINT_LIMITS entry:
## {"along": the bone towards its child joint, "flex": the axis a flexion turns it about (positive = flexing),
## "side": along x flex, "limits": [flex min, flex max, side, twist] in radians}.
static func joint_frames(skeleton: Skeleton3D, rest_points: PackedVector3Array, axes: Basis) -> Dictionary:
	var left: Vector3 = axes.x.normalized()
	var up: Vector3 = axes.y.normalized()
	var forward: Vector3 = axes.z.normalized()
	var o: Callable = func(bone: String) -> Vector3: return MocapRig.bone_origin(skeleton, StringName(bone))
	var bend_axes: PackedVector3Array = rest_finger_axes(rest_points)
	var out: Dictionary = {}
	# name -> [along (skeleton space), the way the child end moves when the joint flexes(, the parent segment's
	# direction, for the joints whose flexion counts from the straight limb)]
	var spec: Dictionary = {
		"Spine": [o.call("Chest") - o.call("Spine"), forward],
		"Chest": [o.call("UpperChest") - o.call("Chest"), forward],
		"UpperChest": [o.call("Neck") - o.call("UpperChest"), forward],
		"Neck": [o.call("Head") - o.call("Neck"), forward],
		"Head": [up, forward],
	}
	for side in 2:
		var s: String = SIDES[side]
		var hand: int = HAND_BASE[side]
		var along_hand: Vector3 = o.call(s + "MiddleProximal") - o.call(s + "Hand")
		var palm: Vector3 = rest_palm(rest_points, side).z
		spec[s + "UpperArm"] = [o.call(s + "LowerArm") - o.call(s + "UpperArm"), forward]
		var fore: Vector3 = o.call(s + "Hand") - o.call(s + "LowerArm")
		# The forearm flexes towards the biceps: the front of the upper arm, whatever the rest pose.
		var biceps: Vector3 = forward - fore.normalized() * forward.dot(fore.normalized())
		spec[s + "LowerArm"] = [fore, biceps, o.call(s + "LowerArm") - o.call(s + "UpperArm")]
		spec[s + "Hand"] = [along_hand, palm]
		spec[s + "UpperLeg"] = [o.call(s + "LowerLeg") - o.call(s + "UpperLeg"), forward]
		spec[s + "LowerLeg"] = [o.call(s + "Foot") - o.call(s + "LowerLeg"), -forward,
				o.call(s + "LowerLeg") - o.call(s + "UpperLeg")]
		spec[s + "Foot"] = [rest_points[L_BIG_TOE + side * 3] - o.call(s + "Foot"), up]
		for finger in FINGERS.size():
			var bones: Array[String] = THUMB_BONES if finger == 0 else FINGER_BONES
			for segment in 3:
				var a: int = hand + 1 + finger * 4 + segment
				var before: Vector3 = rest_points[a] - rest_points[hand if segment == 0 else a - 1]
				var along: Vector3 = rest_points[a + 1] - rest_points[a]
				spec[s + FINGERS[finger] + bones[segment]] = [along, bend_axes[side * 5 + finger].cross(along), before]
	for bone_name in spec:
		var bone: int = skeleton.find_bone(StringName(bone_name))
		var key: String = _limit_key(bone_name)
		if bone == -1 or key == "":
			continue
		var along: Vector3 = spec[bone_name][0]
		var towards: Vector3 = spec[bone_name][1]
		if along.length_squared() < 1e-10:
			continue
		along = along.normalized()
		var flex: Vector3 = along.cross(towards)
		if flex.length_squared() < 1e-10:
			flex = along.cross(left)
		flex = flex.normalized()
		var to_bone: Quaternion = skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion().inverse()
		var limits: Array = []
		for value in JOINT_LIMITS[key]:
			limits.append(deg_to_rad(value))
		var rest_bend: float = 0.0
		if (spec[bone_name] as Array).size() > 2:
			rest_bend = signed_angle((spec[bone_name][2] as Vector3), along, flex)
			limits[0] -= rest_bend
			limits[1] -= rest_bend
		var along_b: Vector3 = (to_bone * along).normalized()
		var flex_b: Vector3 = (to_bone * flex).normalized()
		out[bone] = {"along": along_b, "flex": flex_b, "side": along_b.cross(flex_b), "limits": limits,
				"rest_bend": rest_bend}
	return out


## Angle (rad) that turns `from` towards `to` about `axis` (positive when it is a positive turn about it).
static func signed_angle(from: Vector3, to: Vector3, axis: Vector3) -> float:
	var a: Vector3 = from - axis * from.dot(axis)
	var b: Vector3 = to - axis * to.dot(axis)
	if a.length_squared() < 1e-12 or b.length_squared() < 1e-12:
		return 0.0
	return atan2(a.cross(b).dot(axis), a.dot(b))


## JOINT_LIMITS key of a bone name ("LeftIndexProximal" -> "Proximal", "RightThumbDistal" -> "ThumbDistal").
static func _limit_key(bone_name: String) -> String:
	var bare: String = bone_name.trim_prefix("Left").trim_prefix("Right")
	if JOINT_LIMITS.has(bare):
		return bare
	for finger in range(1, FINGERS.size()):
		if bare.begins_with(FINGERS[finger]):
			return bare.trim_prefix(FINGERS[finger])
	return ""


## The bone's local rotation brought back within its joint's limits. Its turn from rest splits into a twist
## about the bone and a swing of the bone (flexion about `flex`, side swing about `side`); each is clamped.
## Returns [local rotation, how far outside the limits it was (deg, 0 when inside), which part was furthest out
## (0 flexion, 1 side swing, 2 twist)].
static func limit_joint(rest_local: Quaternion, local: Quaternion, joint: Dictionary) -> Array:
	var delta: Quaternion = (rest_local.inverse() * local).normalized()
	if delta.w < 0.0:
		delta = -delta
	var along: Vector3 = joint["along"]
	var twist: Quaternion = _twist(delta, along)
	var swing: Quaternion = (delta * twist.inverse()).normalized()
	if swing.w < 0.0:
		swing = -swing
	var twist_angle: float = 2.0 * atan2(Vector3(twist.x, twist.y, twist.z).dot(along), twist.w)
	twist_angle = wrapf(twist_angle, -PI, PI)
	var swing_vector: Vector3 = swing.get_axis() * swing.get_angle() if swing.get_angle() > 1e-6 else Vector3.ZERO
	var flex: float = swing_vector.dot(joint["flex"])
	var side: float = swing_vector.dot(joint["side"])
	var limits: Array = joint["limits"]
	var flex_c: float = clampf(flex, limits[0], limits[1])
	var side_c: float = clampf(side, -limits[2], limits[2])
	var twist_c: float = clampf(twist_angle, -limits[3], limits[3])
	var parts: Array[float] = [absf(flex - flex_c), absf(side - side_c), absf(twist_angle - twist_c)]
	var worst: int = parts.find(parts.max())
	var excess: float = parts[worst]
	if excess <= 0.0:
		return [local, 0.0, -1]
	var swing_v: Vector3 = (joint["flex"] as Vector3) * flex_c + (joint["side"] as Vector3) * side_c
	var swing_q: Quaternion = Quaternion() if swing_v.length() < 1e-9 else Quaternion(swing_v.normalized(), swing_v.length())
	var limited: Quaternion = (rest_local * swing_q * Quaternion(along, twist_c)).normalized()
	return [limited, rad_to_deg(excess), worst]


static func _is_finger(bone: StringName) -> bool:
	for finger in FINGERS:
		if String(bone).contains(finger):
			return true
	return false


## Which points were valid on at least one frame.
static func _seen_points(valid: PackedByteArray, frames: int) -> PackedByteArray:
	var seen: PackedByteArray = []
	seen.resize(POINT_COUNT)
	for i in frames * POINT_COUNT:
		if valid[i] == 1:
			seen[i % POINT_COUNT] = 1
	return seen


## The points with every invalid one held at its last (or, before the first, its next) valid value.
static func _fill_gaps(source: PackedVector3Array, valid: PackedByteArray, frames: int) -> PackedVector3Array:
	var points: PackedVector3Array = source.duplicate()
	for k in POINT_COUNT:
		var first: int = -1
		for frame in frames:
			if valid[frame * POINT_COUNT + k] == 1:
				first = frame
				break
		if first == -1:
			continue
		var last: Vector3 = points[first * POINT_COUNT + k]
		for frame in frames:
			var i: int = frame * POINT_COUNT + k
			if valid[i] == 1:
				last = points[i]
			else:
				points[i] = last
	return points


static func _missing_groups(seen: PackedByteArray) -> PackedStringArray:
	var groups: Dictionary = {
		"head (ears / nose)": [L_EAR, R_EAR, NOSE], "left hand": [HAND_BASE[0], HAND_BASE[0] + 9],
		"right hand": [HAND_BASE[1], HAND_BASE[1] + 9], "feet": [L_HEEL, R_HEEL, L_BIG_TOE, R_BIG_TOE],
	}
	var missing: PackedStringArray = []
	for group in groups:
		for k in groups[group]:
			if seen[k] == 0:
				missing.append(group)
				break
	return missing


## Holds a foot still for as long as it stands at one place: all of its points where they are on average then (the median), but
## for the heel, which still comes up. On a treadmill it goes with the belt and none of this touches it.
static func _hold_standing_foot(points: PackedVector3Array, frames: int, fps: float, side: int, up: Vector3) -> void:
	var base: int = L_BIG_TOE + side * 3
	var foot: PackedInt32Array = [L_ANKLE + side, base, base + 1, base + 2]
	var half: int = maxi(1, int(round(STANDS_SMOOTH_S * fps)))
	var toes: PackedVector3Array = []
	var rises: PackedFloat32Array = []  # how steep it is, its heel up (rad)
	for frame in frames:
		toes.append(_steady_mid(points, frames, frame, half, base, base + 1))
		var ahead: Vector3 = toes[frame] - _steady_mid(points, frames, frame, half, base + 2, base + 2)
		rises.append(-asin(clampf(ahead.normalized().dot(up), -1.0, 1.0)))
	var first: int = 0
	while first < frames:
		var last: int = first
		var sum: Vector3 = toes[first]
		while last + 1 < frames and _speed(toes, last + 1) * fps < STANDS_MPS \
				and toes[last + 1].distance_to(sum / (last - first + 1)) < STANDS_WITHIN_M:
			last += 1
			sum += toes[last]
		if last - first >= STANDS_S * fps:
			_hold_foot(points, foot, rises, Vector2i(first, last), Vector2i(0 if first == 0 else 1, 0 if last == frames - 1 else 1) \
					* int(round(STANDS_EASE_S * fps)), up)
		first = last + 1


## Holds the foot's points (ankle, two toes, heel) over the frames `stay`, easing in and out of it over `ease` frames. They are held
## where they are while its heel is down.
static func _hold_foot(points: PackedVector3Array, foot: PackedInt32Array, rises: PackedFloat32Array, stay: Vector2i, ease: Vector2i,
		up: Vector3) -> void:
	var sorted: PackedFloat32Array = rises.slice(stay.x, stay.y + 1)
	sorted.sort()
	var down: float = sorted[sorted.size() / 5] + deg_to_rad(STANDS_HEEL_DEG)
	var held: PackedVector3Array = []
	for k in foot:
		var place: Vector3 = Vector3.ZERO
		for axis in 3:
			var values: PackedFloat32Array = []
			for frame in range(stay.x, stay.y + 1):
				if rises[frame] <= down:
					values.append(points[frame * POINT_COUNT + k][axis])
			values.sort()
			place[axis] = values[values.size() / 2]
		held.append(place)
	var toes: Vector3 = (held[1] + held[2]) * 0.5
	var ahead: Vector3 = toes - held[3]
	var flat: float = -asin(clampf(ahead.normalized().dot(up), -1.0, 1.0))
	var across: Vector3 = up.cross(ahead).normalized()
	for frame in range(stay.x, stay.y + 1):
		var much: float = smoothstep(0.0, 1.0, float(frame - stay.x + 1) / (ease.x + 1)) if ease.x > 0 else 1.0
		if ease.y > 0:
			much *= smoothstep(0.0, 1.0, float(stay.y - frame + 1) / (ease.y + 1))
		var heel_up: float = maxf(rises[frame] - flat - deg_to_rad(STANDS_HEEL_DEG), 0.0)
		for i in foot.size():
			var place: Vector3 = toes + (held[i] - toes).rotated(across, heel_up) if i == 0 or i == 3 else held[i]
			points[frame * POINT_COUNT + foot[i]] = points[frame * POINT_COUNT + foot[i]].lerp(place, much)


## Puts the captured knee where a leg has its own: seen from the front, on the line from the hip to the ankle once the leg is
## straight. RTMW has it a couple of centimetres inside, all along the take (the median of the frames where it is straight), and
## those are all a nearly straight leg has to say which way it bends.
static func _put_knee_in_line(points: PackedVector3Array, frames: int, side: int, up: Vector3) -> void:
	var asides: PackedFloat32Array = []
	var across: PackedVector3Array = []
	for frame in frames:
		var b: int = frame * POINT_COUNT
		var thigh: Vector3 = points[b + L_KNEE + side] - points[b + L_HIP + side]
		var shin: Vector3 = points[b + L_ANKLE + side] - points[b + L_KNEE + side]
		var foot: Vector3 = _mid(points, frame, L_BIG_TOE + side * 3, L_SMALL_TOE + side * 3) - points[b + L_HEEL + side * 3]
		across.append(up.cross(foot).slide((thigh + shin).normalized()).normalized())
		if rad_to_deg(thigh.angle_to(shin)) < LEG_BEND_START:
			asides.append(thigh.dot(across[frame]))
	asides.sort()
	var aside: float = 0.0 if asides.is_empty() else asides[asides.size() / 2]
	for frame in frames:
		var b: int = frame * POINT_COUNT
		var ahead: Vector3 = across[frame].cross(points[b + L_HIP + side] - points[b + L_ANKLE + side]).normalized()
		var bent: float = (points[b + L_KNEE + side] - points[b + L_HIP + side]).dot(ahead)
		points[b + L_KNEE + side] += ahead * (sqrt(bent * bent + KNEE_AHEAD_M * KNEE_AHEAD_M) - bent) * 0.5 - across[frame] * aside


## The middle of two points, on average over `half` frames each side.
static func _steady_mid(points: PackedVector3Array, frames: int, frame: int, half: int, a: int, b: int) -> Vector3:
	var sum: Vector3 = Vector3.ZERO
	var from: int = maxi(frame - half, 0)
	var to: int = mini(frame + half, frames - 1)
	for other in range(from, to + 1):
		sum += _mid(points, other, a, b)
	return sum / (to - from + 1)


## How far a point goes in a frame, there.
static func _speed(places: PackedVector3Array, frame: int) -> float:
	var from: int = maxi(frame - 1, 0)
	var to: int = mini(frame + 1, places.size() - 1)
	return places[to].distance_to(places[from]) / maxi(to - from, 1)


## Yaw (rad, about +Y) that turns the capture's hips to face +Z: the hips' average left axis goes to +X.
static func _heading(points: PackedVector3Array, frames: int) -> float:
	var left: Vector3 = Vector3.ZERO
	for frame in frames:
		left += points[frame * POINT_COUNT + L_HIP] - points[frame * POINT_COUNT + R_HIP]
	left.y = 0.0
	if left.length_squared() < 1e-10:
		return 0.0
	var forward: Vector3 = left.normalized().cross(Vector3.UP)
	return -atan2(forward.x, forward.z)


static func _mid(points: PackedVector3Array, frame: int, a: int, b: int) -> Vector3:
	return (points[frame * POINT_COUNT + a] + points[frame * POINT_COUNT + b]) * 0.5


static func _rig_leg(skeleton: Skeleton3D) -> float:
	var hip: Vector3 = MocapRig.bone_origin(skeleton, &"LeftUpperLeg")
	var knee: Vector3 = MocapRig.bone_origin(skeleton, &"LeftLowerLeg")
	var ankle: Vector3 = MocapRig.bone_origin(skeleton, &"LeftFoot")
	return hip.distance_to(knee) + knee.distance_to(ankle)


## Median over the frames of thigh + shin, both legs averaged.
static func _capture_leg(points: PackedVector3Array, frames: int) -> float:
	var lengths: Array[float] = []
	for frame in frames:
		var b: int = frame * POINT_COUNT
		var total: float = 0.0
		for side in 2:
			total += points[b + L_HIP + side].distance_to(points[b + L_KNEE + side])
			total += points[b + L_KNEE + side].distance_to(points[b + L_ANKLE + side])
		lengths.append(total * 0.5)
	lengths.sort()
	return lengths[lengths.size() / 2]


## Median height of the lower ankle: the ankle's height when the foot stands on the floor.
static func _ankle_height(points: PackedVector3Array, frames: int, up: Vector3) -> float:
	var heights: Array[float] = []
	for frame in frames:
		var b: int = frame * POINT_COUNT
		heights.append(minf(points[b + L_ANKLE].dot(up), points[b + R_ANKLE].dot(up)))
	heights.sort()
	return heights[heights.size() / 2]


## Skeleton-space origin of every bone for the global rotations `posed` (the root at the origin).
static func _origins(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary) -> Dictionary:
	var origins: Dictionary = {}
	for bone in order:
		var parent: int = skeleton.get_bone_parent(bone)
		if parent == -1:
			origins[bone] = Vector3.ZERO
		else:
			origins[bone] = (origins[parent] as Vector3) + (posed[parent] as Quaternion) * skeleton.get_bone_rest(bone).origin
	return origins


## [left, right]: how far to move each of the rig's wrists from where the copied angles put them (zero: an arm that
## is nowhere near anything), the hips being `hips_shift` off where they were filmed. `as_filmed` puts them where they
## were filmed on every frame: for arms stretched to the person's (stretch_arms), to compare with the pictures.
static func _wrist_offsets(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary, p: PackedVector3Array,
		scale: float, hips_shift: Vector3, as_filmed: bool, arm_ratios: Array) -> Array:
	var origins: Dictionary = _origins(skeleton, order, posed)
	var left_leg: int = skeleton.find_bone(&"LeftUpperLeg")
	var right_leg: int = skeleton.find_bone(&"RightUpperLeg")
	if left_leg == -1 or right_leg == -1:
		return [Vector3.ZERO, Vector3.ZERO]
	var mid_rig: Vector3 = ((origins[left_leg] as Vector3) + (origins[right_leg] as Vector3)) * 0.5
	var mid_capture: Vector3 = (p[L_HIP] + p[R_HIP]) * 0.5
	var shoulders: Array[Vector3] = []
	var elbows: Array[Vector3] = []
	var bones: Array[Vector2] = []  # upper arm, forearm: lengths
	var copied: Array[Vector3] = []  # where the copied angles put the wrists
	var filmed: Array[Vector3] = []  # where they were filmed, from the middle of the hips, scaled like the legs
	var alone: Array[Vector3] = []  # where each goes, whatever the other does
	for side in 2:
		var upper: int = skeleton.find_bone(StringName(SIDES[side] + "UpperArm"))
		var lower: int = skeleton.find_bone(StringName(SIDES[side] + "LowerArm"))
		var hand: int = skeleton.find_bone(StringName(SIDES[side] + "Hand"))
		if upper == -1 or lower == -1 or hand == -1:
			return [Vector3.ZERO, Vector3.ZERO]
		shoulders.append(origins[upper])
		elbows.append(origins[lower])
		copied.append(origins[hand])
		filmed.append(mid_rig + (p[L_WRIST + side] - mid_capture) * scale - hips_shift)
		bones.append(Vector2(skeleton.get_bone_rest(lower).origin.length(), skeleton.get_bone_rest(hand).origin.length()))
		var length: float = bones[side].x + bones[side].y
		var way: Vector3 = filmed[side] - shoulders[side]
		(arm_ratios[side] as Array).append(way.length() / maxf(p[L_WRIST + side].distance_to(p[L_SHOULDER + side]) * scale, 0.01))
		var on_body: float = 1.0 - smoothstep(HAND_ON_BODY_M.x, HAND_ON_BODY_M.y, _gap_to_body(p, side))
		on_body *= 1.0 - smoothstep(ON_BODY_REACH.x, ON_BODY_REACH.y, way.length() / length)
		alone.append(copied[side].lerp(shoulders[side] + way.normalized() * soft_reach(way.length(), length), on_body))
		var on_head: Array = _on_the_head(skeleton, origins, posed, p, side, scale)
		way = on_head[0] - shoulders[side]
		alone[side] = alone[side].lerp(shoulders[side] + way.normalized() * soft_reach(way.length(), length), on_head[1])
	if as_filmed:
		return [filmed[0] - copied[0], filmed[1] - copied[1]]
	var crossed: float = smoothstep(ARMS_CROSSED_M.x, ARMS_CROSSED_M.y,
			(p[R_WRIST] - p[L_WRIST]).dot((p[L_SHOULDER] - p[R_SHOULDER]).normalized()))
	if crossed > 0.0:
		for side in 2:
			var other: int = 1 - side
			alone[side] += crossed * _off_the_arm(
					[p[L_SHOULDER + other] * scale, p[L_ELBOW + other] * scale, p[L_WRIST + other] * scale], p[L_WRIST + side] * scale,
					[shoulders[other], elbows[other], copied[other]], copied[side])
	var together: float = 1.0 - smoothstep(HANDS_TOGETHER_M.x, HANDS_TOGETHER_M.y, p[L_WRIST].distance_to(p[R_WRIST]))
	together *= 1.0 - crossed
	if together > 0.0:
		var met: Array[Vector3] = _meet(alone, shoulders, bones, filmed[0] - filmed[1])
		for side in 2:
			alone[side] = alone[side].lerp(met[side], together)
	return [alone[0] - copied[0], alone[1] - copied[1]]


## Where a wrist has to be for the hand to lie on the rig's head as it was filmed on the person's, and how much it did
## (0..1).
static func _on_the_head(skeleton: Skeleton3D, origins: Dictionary, posed: Dictionary, p: PackedVector3Array, side: int,
		scale: float) -> Array:
	var head: int = skeleton.find_bone(&"Head")
	if head == -1:
		return [Vector3.ZERO, 0.0]
	var turn: Quaternion = (posed[head] as Quaternion) * skeleton.get_bone_global_rest(head).basis.get_rotation_quaternion().inverse()
	var axes: Basis = level_axes(skeleton)
	var up: Vector3 = turn * axes.y.normalized()
	var forward: Vector3 = turn * axes.z.normalized()
	var ears: Vector3 = (p[L_EAR] + p[R_EAR]) * 0.5
	var skull: Vector3 = ears + up * SKULL_UP_M - forward * SKULL_BACK_M
	var palm: Vector3 = (p[L_WRIST + side] + p[HAND_BASE[side] + 9]) * 0.5
	var gap: float = palm.distance_to(skull) - SKULL_RADIUS_M
	var rig_ears: Vector3 = (origins[head] as Vector3) + up * RIG_EARS_M.x + forward * RIG_EARS_M.y
	return [rig_ears + (p[L_WRIST + side] - ears) * scale, 1.0 - smoothstep(HAND_ON_HEAD_M.x, HAND_ON_HEAD_M.y, gap)]


## How far to move a wrist for it to be as far from the other arm, and on the same side of it, as it was filmed. Each arm
## is [shoulder, elbow, wrist]. The upper arm and the forearm both have their say, the nearer the more: a hand in the
## crook of the elbow would jump from one to the other.
static func _off_the_arm(filmed_arm: Array, filmed_wrist: Vector3, arm: Array, wrist: Vector3) -> Vector3:
	var move: Vector3 = Vector3.ZERO
	var total: float = 0.0
	var nearest: float = INF
	for part in 2:
		var filmed: Vector3 = filmed_wrist - Geometry3D.get_closest_point_to_segment(filmed_wrist, filmed_arm[part], filmed_arm[part + 1])
		var now: Vector3 = wrist - Geometry3D.get_closest_point_to_segment(wrist, arm[part], arm[part + 1])
		var say: float = 1.0 / maxf(filmed.length_squared(), 1e-4)
		move += (filmed - now) * say
		total += say
		nearest = minf(nearest, filmed.length())
	return move / total * (1.0 - smoothstep(HAND_ON_ARM_M.x, HAND_ON_ARM_M.y, nearest))


## The two wrists brought `between` apart (left minus right, as filmed) from where each arm would put its own (`alone`).
## The distance is kept exactly. How the hands lie to each other nearly so: with that line exactly as filmed, a nearly
## straight arm locks (a centimetre is all it has left) while the other folds. So the least of three evils, weighed by
## MEET_SHIFT_M, MEET_TILT_DEG and MEET_BEND_DEG: a clap keeps its palms face to face (bent elbows hardly notice), a box
## picked up from the floor tilts by a few degrees and the elbows stay as filmed.
static func _meet(alone: Array[Vector3], shoulders: Array[Vector3], bones: Array[Vector2], between: Vector3) -> Array[Vector3]:
	var apart: float = between.length()
	if apart < 1e-3:
		return alone
	var line: Vector3 = between / apart
	var middle: Vector3 = (alone[0] + alone[1]) * 0.5
	var shift: float = MEET_SHIFT_M * MEET_SHIFT_M
	var tilt: float = pow(apart * 0.5 * deg_to_rad(MEET_TILT_DEG), 2.0)
	var reach: Array[float] = []  # shoulder to wrist with the elbow bent as filmed
	var give: Array[float] = []  # what MEET_BEND_DEG more or less changes to it, squared
	for side in 2:
		reach.append(alone[side].distance_to(shoulders[side]))
		give.append(pow(slack(reach[side], bones[side], MEET_BEND_DEG), 2.0))
	# Least squares (shift, tilt and the two bends, each over its own measure), the arms' directions brought up to date.
	var centre: Vector3 = middle
	var half: Vector3 = between * 0.5
	for step in 4:
		var left: Vector3 = centre + half - shoulders[0]
		var right: Vector3 = centre - half - shoulders[1]
		var u: Vector3 = left.normalized()
		var v: Vector3 = right.normalized()
		var tilt_u: Vector3 = u.slide(line) * tilt
		var tilt_v: Vector3 = v.slide(line) * tilt
		var a: float = shift + tilt_u.dot(u) + give[0]
		var b: float = shift + tilt_v.dot(v) + give[1]
		var c: float = shift * u.dot(v) - tilt_u.dot(v)
		var off_u: float = left.length() - reach[0] - u.dot(centre - middle + half - between * 0.5)
		var off_v: float = right.length() - reach[1] - v.dot(centre - middle - half + between * 0.5)
		var pull_u: float = (off_u * b - off_v * c) / (a * b - c * c)
		var pull_v: float = (off_v * a - off_u * c) / (a * b - c * c)
		centre = middle - (u * pull_u + v * pull_v) * shift
		half = between * 0.5 - (tilt_u * pull_u - tilt_v * pull_v)
	half = half.normalized() * apart * 0.5
	return [centre + half, centre - half]


## What `deg` more or less of the elbow's (the knee's) bend changes to a limb now `length` long from end to end (m): next
## to nothing on a straight one.
static func slack(length: float, bones: Vector2, deg: float) -> float:
	var both: float = bones.x * bones.y
	var bend: float = acos(clampf((length * length - bones.length_squared()) / (2.0 * both), -1.0, 1.0))
	return both * sin(maxf(bend, deg_to_rad(12.0))) / maxf(length, 0.01) * deg_to_rad(deg)


## [how far to move the hips from where they were filmed, then the left and the right ankle from where the copied angles
## put them] for both feet to be exactly where they were filmed. The person's thighs and shins are not in the
## character's proportions (44 and 46 cm, against 49 and 41): with the angles alone a planted foot slid by 15 cm while
## the person bent down. The knees keep the filmed bend as nearly as they can, so it is the hips that give way.
static func _stand(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary, p: PackedVector3Array,
		scale: float) -> Array[Vector3]:
	var origins: Dictionary = _origins(skeleton, order, posed)
	var joints: Array = []  # per side: hip, knee, ankle
	for side in 2:
		var leg: Array[Vector3] = []
		for bone_name in LEG_BONES:
			var bone: int = skeleton.find_bone(StringName(SIDES[side] + bone_name))
			if bone == -1:
				return [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
			leg.append(origins[bone])
		joints.append(leg)
	var mid_rig: Vector3 = ((joints[0][0] as Vector3) + (joints[1][0] as Vector3)) * 0.5
	var mid_capture: Vector3 = (p[L_HIP] + p[R_HIP]) * 0.5
	var way: Array[Vector3] = []  # from each hip to where its ankle was filmed
	var reach: Array[float] = []  # how far the ankle is with the knee bent as filmed
	var give: Array[float] = []
	for side in 2:
		var leg: Array[Vector3] = joints[side]
		way.append(mid_rig + (p[L_ANKLE + side] - mid_capture) * scale - leg[0])
		reach.append(leg[0].distance_to(leg[2]))
		give.append(pow(slack(reach[side], Vector2(leg[0].distance_to(leg[1]), leg[1].distance_to(leg[2])), STAND_BEND_DEG), 2.0))
	var shift: Vector3 = give_way(way, reach, give)
	var offsets: Array[Vector3] = [shift]
	for side in 2:
		offsets.append(way[side] - shift - ((joints[side][2] as Vector3) - (joints[side][0] as Vector3)))
	return offsets


## How far to move the hips for both feet to be reached, each `way` from its hip, with the leg `reach` long from hip to ankle
## (the knee bent as filmed). Least squares: the hips' move over STAND_SHIFT_M, each knee's over STAND_BEND_DEG (`give`: what
## that changes to the leg's length, squared).
static func give_way(way: Array[Vector3], reach: Array[float], give: Array[float]) -> Vector3:
	var shift: Vector3 = Vector3.ZERO
	for step in 4:
		var normal: Basis = Basis.from_scale(Vector3.ONE / (STAND_SHIFT_M * STAND_SHIFT_M))
		var pull: Vector3 = Vector3.ZERO
		for side in 2:
			var left: Vector3 = way[side] - shift
			var u: Vector3 = left.normalized()
			normal.x += u * u.x / give[side]
			normal.y += u * u.y / give[side]
			normal.z += u * u.z / give[side]
			pull += u * (left.length() - reach[side] + u.dot(shift)) / give[side]
		shift = normal.inverse() * pull
	return shift


## How far an arm of `length` goes towards something at `distance`: all the way up to REACH_SOFT of its length,
## then ever less, never quite straight.
static func soft_reach(distance: float, length: float) -> float:
	var start: float = REACH_SOFT * length
	if distance <= start:
		return distance
	var room: float = 0.99 * length - start
	return start + room * (1.0 - exp(-(distance - start) / room))


## From a palm (between wrist and middle knuckle) to the skin of the person's own trunk, thighs or head (m).
static func _gap_to_body(p: PackedVector3Array, side: int) -> float:
	var hand: int = HAND_BASE[side]
	var palm: Vector3 = (p[L_WRIST + side] + p[hand + 9]) * 0.5
	var gap: float = INF
	for part in BODY_PARTS:
		var closest: Vector3 = Geometry3D.get_closest_point_to_segment(palm, p[part[0]], p[part[1]])
		gap = minf(gap, palm.distance_to(closest) - part[2])
	return gap


## Gives the rig the person's arms: forearm and hand moved out to the filmed lengths (median over the take, on the
## rig's scale, times the `ratio` a first conversion measured). For comparing with the pictures only: no character
## of the game has these arms.
static func stretch_arms(capture: Capture, skeleton: Skeleton3D, ratio: Vector2) -> void:
	var scale: float = _rig_leg(skeleton) / maxf(_capture_leg(capture.points, capture.frames), 0.01)
	for side in 2:
		for part in [["LowerArm", L_SHOULDER, L_ELBOW], ["Hand", L_ELBOW, L_WRIST]]:
			var bone: int = skeleton.find_bone(StringName(SIDES[side] + part[0]))
			if bone == -1:
				continue
			var lengths: Array[float] = []
			for frame in capture.frames:
				var b: int = frame * POINT_COUNT
				if capture.valid[b + part[1] + side] == 1 and capture.valid[b + part[2] + side] == 1:
					lengths.append(capture.points[b + part[1] + side].distance_to(capture.points[b + part[2] + side]))
			if lengths.is_empty():
				continue
			lengths.sort()
			var rest: Transform3D = skeleton.get_bone_rest(bone)
			rest.origin = rest.origin.normalized() * lengths[lengths.size() / 2] * scale * ratio[side]
			skeleton.set_bone_rest(bone, rest)
	skeleton.reset_bone_poses()


## Two-bone IK on each arm (each leg) towards the rig's wrist (ankle) moved by `offsets` ([left, right]), the elbow (the
## knee) staying in the limb's own (captured) bend plane. The hand (the foot) keeps the way it is turned in space: two
## palms that meet stay face to face, a sole stays on the floor. `roll`: the forearm takes the hand's roll, as a real
## one does.
static func reach_for(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary, frame_locals: Dictionary,
		limb: Array[String], offsets: Array, joints: Dictionary, roll: bool) -> void:
	var origins: Dictionary = _origins(skeleton, order, posed)
	for side in 2:
		var upper: int = skeleton.find_bone(StringName(SIDES[side] + limb[0]))
		var lower: int = skeleton.find_bone(StringName(SIDES[side] + limb[1]))
		var end: int = skeleton.find_bone(StringName(SIDES[side] + limb[2]))
		if upper == -1 or lower == -1 or end == -1 or not frame_locals.has(upper) or not frame_locals.has(lower):
			continue
		var root: Vector3 = origins[upper]
		var middle_now: Vector3 = (origins[lower] as Vector3) - root
		var end_now: Vector3 = (origins[end] as Vector3) - root
		var target: Vector3 = end_now + (offsets[side] as Vector3)
		var l1: float = skeleton.get_bone_rest(lower).origin.length()
		var l2: float = skeleton.get_bone_rest(end).origin.length()
		if target.length_squared() < 1e-8:
			continue
		var reach: float = clampf(target.length(), absf(l1 - l2) + 1e-3, l1 + l2 - 1e-4)
		var along: Vector3 = target.normalized()
		var bend: Vector3 = middle_now - along * middle_now.dot(along)
		if limb[2] == "Foot":
			# About straight, a leg whose ankle moves by a centimetre would say nothing of where its knee was: that goes along.
			bend = Quaternion(end_now.normalized(), along) * middle_now.slide(end_now.normalized())
		if bend.length_squared() < 1e-8:
			continue
		bend = bend.normalized()
		var x: float = (l1 * l1 - l2 * l2 + reach * reach) / (2.0 * reach)
		var middle: Vector3 = along * x + bend * sqrt(maxf(0.0, l1 * l1 - x * x))
		var turn_upper: Quaternion = Quaternion(middle_now.normalized(), middle.normalized())
		var new_upper: Quaternion = turn_upper * (posed[upper] as Quaternion)
		var lower_now: Vector3 = turn_upper * (end_now - middle_now)
		var turn_lower: Quaternion = Quaternion(lower_now.normalized(), (along * reach - middle).normalized())
		var new_lower: Quaternion = turn_lower * turn_upper * (posed[lower] as Quaternion)
		if frame_locals.has(end) and joints.has(end) and joints.has(lower):
			var rest_end: Quaternion = skeleton.get_bone_rest(end).basis.get_rotation_quaternion()
			var local_end: Quaternion = new_lower.inverse() * (posed[end] as Quaternion)
			if roll:
				var taken: Quaternion = _twist((local_end * rest_end.inverse()).normalized(), joints[lower]["along"])
				new_lower = (new_lower * taken).normalized()
				local_end = taken.inverse() * local_end
			frame_locals[end] = limit_joint(rest_end, local_end.normalized(), joints[end])[0]
		var parent_rotation: Quaternion = posed.get(skeleton.get_bone_parent(upper), Quaternion())
		frame_locals[upper] = (parent_rotation.inverse() * new_upper).normalized()
		frame_locals[lower] = (new_upper.inverse() * new_lower).normalized()


## Turns the legs of a pose, hips and ankles staying where they are, so that a knee hardly bent points where its foot does, the whole
## leg turned with it: someone standing has the captured ones wander about the line from the hip to the ankle, and the plane they
## bend in is noise.
static func _point_knees(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary) -> void:
	var origins: Dictionary = _origins(skeleton, order, posed)
	for side in 2:
		var upper: int = skeleton.find_bone(StringName(SIDES[side] + LEG_BONES[0]))
		var lower: int = skeleton.find_bone(StringName(SIDES[side] + LEG_BONES[1]))
		var foot: int = skeleton.find_bone(StringName(SIDES[side] + LEG_BONES[2]))
		if upper == -1 or lower == -1 or foot == -1:
			continue
		var thigh: Vector3 = (origins[lower] as Vector3) - (origins[upper] as Vector3)
		var shin: Vector3 = (origins[foot] as Vector3) - (origins[lower] as Vector3)
		var bent: float = rad_to_deg(thigh.angle_to(shin))
		if bent >= LEG_BEND_FULL:
			continue
		var along: Vector3 = (thigh + shin).normalized()
		var ahead: Vector3 = _foot_ahead(skeleton, foot, posed[foot])
		var points: Vector3 = ahead.slide(along).normalized().lerp(thigh.slide(along).normalized(),
				smoothstep(KNEE_POINTS_DEG.x, KNEE_POINTS_DEG.y, bent)).normalized()
		var knee: Vector3 = along * thigh.dot(along) + points * maxf(thigh.slide(along).length(), 1e-3)
		var swing: Quaternion = Quaternion(thigh.normalized(), knee.normalized())
		var fold: Quaternion = Quaternion((swing * shin).normalized(), (thigh + shin - knee).normalized()) * swing
		var with_it: float = 1.0 - smoothstep(LEG_BEND_START, LEG_BEND_FULL, bent)
		posed[upper] = (swing * (posed[upper] as Quaternion)).slerp(aim(skeleton, upper, lower, knee, ahead), with_it).normalized()
		posed[lower] = (fold * (posed[lower] as Quaternion)).slerp(aim(skeleton, lower, foot, thigh + shin - knee, ahead), with_it).normalized()


## Where a foot turned so points.
static func _foot_ahead(skeleton: Skeleton3D, foot: int, turned: Quaternion) -> Vector3:
	return turned * (skeleton.get_bone_global_rest(foot).basis.get_rotation_quaternion().inverse() * level_axes(skeleton).z)


## The rotation (skeleton space) of a leg's bone that goes along `along` to the `next` one, its front turned to `ahead`.
static func aim(skeleton: Skeleton3D, bone: int, next: int, along: Vector3, ahead: Vector3) -> Quaternion:
	var rest: Transform3D = skeleton.get_bone_global_rest(bone)
	var was: Basis = _frame(skeleton.get_bone_global_rest(next).origin - rest.origin, level_axes(skeleton).z)
	var now: Basis = _frame(along, ahead)
	return (now * was.inverse()).get_rotation_quaternion() * rest.basis.get_rotation_quaternion()


## Moving average (+- `half` frames) of the named bones' local rotations.
static func _smooth_bones(locals: Array, skeleton: Skeleton3D, names: Array, half: int) -> void:
	if half < 1:
		return
	for bone_name in names:
		var bone: int = skeleton.find_bone(bone_name)
		if bone == -1 or not (locals[0] as Dictionary).has(bone):
			continue
		var source: Array[Quaternion] = []
		for frame_locals in locals:
			source.append(frame_locals[bone])
		for frame in locals.size():
			var reference: Quaternion = source[frame]
			var sum: Quaternion = Quaternion(0.0, 0.0, 0.0, 0.0)
			for other in range(maxi(0, frame - half), mini(locals.size(), frame + half + 1)):
				var q: Quaternion = source[other]
				sum += q if q.dot(reference) >= 0.0 else -q
			(locals[frame] as Dictionary)[bone] = sum.normalized()


## The part of `q` that turns about `axis` (unit).
static func _twist(q: Quaternion, axis: Vector3) -> Quaternion:
	var along: Vector3 = axis * Vector3(q.x, q.y, q.z).dot(axis)
	var twist: Quaternion = Quaternion(along.x, along.y, along.z, q.w)
	return Quaternion() if twist.length_squared() < 1e-12 else twist.normalized()


## Eases the last `count` frames into the first so frame (frames - 1) equals frame 0. Returns the largest
## rotation absorbed (deg) and its bone: [deg, bone index or -1].
static func _blend_loop(locals: Array, hips_positions: Array[Vector3], count: int) -> Array:
	var frames: int = locals.size()
	count = clampi(count, 1, frames - 1)
	var first: Dictionary = locals[0]
	var last: Dictionary = locals[frames - 1]
	var gap: float = 0.0
	var gap_bone: int = -1
	var corrections: Dictionary = {}
	for bone in first:
		if not last.has(bone):
			continue
		var c: Quaternion = ((last[bone] as Quaternion).inverse() * (first[bone] as Quaternion)).normalized()
		if c.w < 0.0:
			c = -c  # the same rotation, the short way round
		corrections[bone] = c
		if rad_to_deg(c.get_angle()) > gap:
			gap = rad_to_deg(c.get_angle())
			gap_bone = bone
	var hips_gap: Vector3 = hips_positions[0] - hips_positions[frames - 1]
	for i in range(frames - 1 - count, frames):
		var w: float = smoothstep(0.0, 1.0, float(i - (frames - 1 - count)) / float(count))
		var frame_locals: Dictionary = locals[i]
		for bone in corrections:
			if frame_locals.has(bone):
				frame_locals[bone] = ((frame_locals[bone] as Quaternion) * Quaternion().slerp(corrections[bone], w)).normalized()
		hips_positions[i] += hips_gap * w
	return [gap, gap_bone]
