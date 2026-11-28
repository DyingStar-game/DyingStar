extends RefCounted

## Turns multi-camera 3D keypoints (.npz written by tools/character/mocap/triangulate.py) into an Animation
## for our humanoid rig, with no body model in between.
##
## The .npz holds the 133 COCO-WholeBody points of every frame, in metres, Y up, floor at Y = 0:
##   keypoints (frames, 133, 3), valid (frames, 133), fps (1,), loop (1,)
##
## Each mapped bone gets a frame built from two directions measured on the points: the bone's own direction
## (towards the next joint) and a second one that fixes its twist (the elbow's bend plane, the palm's width,
## the foot's forward...). The very same construction is run on the rig's REST pose, where the points are the
## bones' rest positions (plus heels, ears, nose and fingertips attached to their bones), so
##   posed global = (capture frame * rest frame^-1) * global rest
## turns each bone by exactly what separates the capture from the rest, whatever axis convention the rig's
## bones follow. Bone lengths stay the character's own; the hips' position is carried, scaled to its legs.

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

## Below this bend (deg) the elbow / knee plane is noise: the twist comes from the torso / the foot instead,
## fully from the plane above ARM_BEND_FULL / LEG_BEND_FULL.
const ARM_BEND_START := 10.0
const ARM_BEND_FULL := 25.0
const LEG_BEND_START := 15.0
const LEG_BEND_FULL := 30.0
## Where the rest pose's nose sits (deg BELOW the line from the ears' middle, horizontal) for a level gaze, as
## RTMW places the points: its "ears" sit low on the head, so a level look puts the nose ABOVE them (-10,
## measured on a 4-camera idle take on 2026-11-28). head_pitch_up_deg corrects a capture that disagrees.
const REST_NOSE_DROP_DEG := -10.0
## No phalanx turns further than this (deg) from its rest: a farther one is a bad triangulation of a 2 cm segment.
const FINGER_MAX_DEG := 100.0
## The middle and end phalanges of the four fingers are hinges: they only turn about the hand's width, from
## this much extension (deg, back) to FINGER_MAX_DEG of flexion (towards the palm).
const FINGER_EXTENSION_DEG := 15.0
## The forearm's and the hand's twist come from the hand's knuckles, a few centimetres apart: their rotations
## are averaged over this many seconds each side so a bad frame does not spin the wrist.
const WRIST_SMOOTH_S := 0.2


## Everything read from the .npz, or an error message.
class Capture extends RefCounted:
	var error: String = ""
	var frames: int = 0
	var fps: float = 30.0
	var loop: bool = false
	var points: PackedVector3Array = []  # frames x 133, metres, Y up
	var valid: PackedByteArray = []  # frames x 133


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
	var capture_to_rig: Basis = Basis()  # turns a capture point into skeleton space (before the scale)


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
	steady_hands: bool = false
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
	var rest_frames: Dictionary = _bone_frames(rest_points, all_seen, axes, true)
	var keyed: Array[StringName] = _keyed_bones(skeleton, finger_strength > 0.0)
	var hinges: Dictionary = _finger_hinges(skeleton, rest_points)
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

	# Per frame: local rotation of every keyed bone, the hips' position.
	var locals: Array = []  # per frame: Dictionary bone index -> Quaternion
	var hips_positions: Array[Vector3] = []
	for frame in capture.frames:
		var frame_points: PackedVector3Array = points.slice(frame * POINT_COUNT, (frame + 1) * POINT_COUNT)
		var turns: Dictionary = _turns(_bone_frames(frame_points, seen, axes, false), rest_frames)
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
			elif bone_name == &"Neck" and head != -1 and turns.has(&"Head"):
				# No point on the neck itself: it takes half the head's turn.
				target = follow.slerp((turns[&"Head"] as Quaternion) * (global_rest[bone] as Quaternion), 0.5)
			var local: Quaternion = (parent_posed.inverse() * target).normalized()
			if _is_finger(bone_name):
				local = _limit_finger(rest_local, local, hinges.get(bone, Vector3.ZERO))
				local = local.slerp(rest_local, 1.0 - finger_strength).normalized()
			posed[bone] = parent_posed * local
			if keyed.has(bone_name):
				frame_locals[bone] = local
		locals.append(frame_locals)

		var mid_hip: Vector3 = _mid(points, frame, L_HIP, R_HIP)
		var moved: Vector3 = mid_hip - start_hip
		moved -= up * moved.dot(up)
		if in_place:
			moved = Vector3.ZERO
		result.travel_m = maxf(result.travel_m, moved.length())
		var lift: float = (mid_hip.dot(up) - ankle_ref) * scale + rig_ankle
		var hip_center: Vector3 = rest_mid_hip - up * rest_mid_hip.dot(up) + up * lift + moved * scale
		var hips_turn: Quaternion = turns.get(&"Hips", Quaternion())
		hips_positions.append(hip_center + hips_turn * hips_offset)

	_smooth_bones(locals, skeleton, [&"LeftLowerArm", &"RightLowerArm", &"LeftHand", &"RightHand"],
			int(round(WRIST_SMOOTH_S * capture.fps)))
	if steady_hands:
		_hold_mean_hands(locals, skeleton)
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
		animation.position_track_insert_key(hips_track, time, parent_rest.affine_inverse() * hips_positions[frame])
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
		var heel: Vector3 = ankle - up * (ankle.dot(up) - sole) - forward * 0.05
		var toe_dir: Vector3 = ball - ankle
		toe_dir = (toe_dir - up * toe_dir.dot(up)).normalized()
		var base: int = L_BIG_TOE + side * 3
		p[base] = ball + toe_dir * 0.06 - outward * 0.02
		p[base + 1] = ball + toe_dir * 0.04 + outward * 0.03
		p[base + 2] = heel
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
static func _bone_frames(p: PackedVector3Array, seen: PackedByteArray, axes: Basis, rest: bool) -> Dictionary:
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
		frames[&"Hips"] = _frame(torso_up, hip_left)
		frames[&"Spine"] = _frame(torso_up, hip_left.lerp(shoulder_left, 1.0 / 3.0))
		frames[&"Chest"] = _frame(torso_up, hip_left.lerp(shoulder_left, 2.0 / 3.0))
		frames[&"UpperChest"] = _frame(torso_up, shoulder_left)
		frames[&"chest_forward"] = shoulder_left.cross(torso_up)
	if ok.call([L_EAR, R_EAR, NOSE]):
		frames[&"Head"] = _frame(p[L_EAR] - p[R_EAR], p[NOSE] - (p[L_EAR] + p[R_EAR]) * 0.5)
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
		if ok.call([shoulder, elbow, wrist]):
			var upper: Vector3 = p[elbow] - p[shoulder]
			var fore: Vector3 = p[wrist] - p[elbow]
			frames[StringName(s + "UpperArm_bend")] = _frame(upper, fore)
			if frames.has(&"chest_forward"):
				frames[StringName(s + "UpperArm_neutral")] = _frame(upper, frames[&"chest_forward"])
			frames[StringName(s + "arm_bend_deg")] = rad_to_deg(upper.angle_to(fore))
			if ok.call([index_mcp, little_mcp]):
				frames[StringName(s + "LowerArm")] = _frame(fore, p[index_mcp] - p[little_mcp])
		if ok.call([hand, index_mcp, middle_mcp, little_mcp]):
			var width: Vector3 = p[index_mcp] - p[little_mcp]
			var palm_normal: Vector3 = (p[index_mcp] - p[hand]).cross(p[little_mcp] - p[hand])
			frames[StringName(s + "Hand")] = _frame(p[middle_mcp] - p[hand], width)
			for finger in FINGERS.size():
				var bones: Array[String] = THUMB_BONES if finger == 0 else FINGER_BONES
				var hint: Vector3 = palm_normal if finger == 0 else width
				for segment in 3:
					var a: int = hand + 1 + finger * 4 + segment
					if ok.call([a, a + 1]):
						frames[StringName(s + FINGERS[finger] + bones[segment])] = _frame(p[a + 1] - p[a], hint)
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


## Per hinge phalanx (bone index): its flexion axis in its own rest frame, signed so that a positive turn
## curls the finger the way the rig's rest hand already curls.
static func _finger_hinges(skeleton: Skeleton3D, rest_points: PackedVector3Array) -> Dictionary:
	var hinges: Dictionary = {}
	for side in 2:
		var hand: int = HAND_BASE[side]
		var width: Vector3 = (rest_points[hand + 5] - rest_points[hand + 17]).normalized()
		# Sign of the rest curl, summed over the four fingers (each bends only 7-21 deg at rest).
		var curl: float = 0.0
		for finger in range(1, 5):
			var a: Vector3 = rest_points[hand + 1 + finger * 4]
			var b: Vector3 = rest_points[hand + 2 + finger * 4]
			var c: Vector3 = rest_points[hand + 3 + finger * 4]
			curl += (b - a).cross(c - b).dot(width)
		var sign_curl: float = 1.0 if curl >= 0.0 else -1.0
		for finger in range(1, 5):
			for segment in ["Intermediate", "Distal"]:
				var bone: int = skeleton.find_bone(StringName(SIDES[side] + FINGERS[finger] + segment))
				if bone == -1:
					continue
				var rest: Quaternion = skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion()
				hinges[bone] = rest.inverse() * (width * sign_curl)
	return hinges


## The phalanx's local rotation brought back within FINGER_MAX_DEG of its rest one; a hinge phalanx
## (`hinge` = its flexion axis, else zero) also loses every turn but its flexion, kept within
## [-FINGER_EXTENSION_DEG, FINGER_MAX_DEG].
static func _limit_finger(rest_local: Quaternion, local: Quaternion, hinge: Vector3) -> Quaternion:
	var delta: Quaternion = (rest_local.inverse() * local).normalized()
	if delta.w < 0.0:
		delta = -delta
	if hinge != Vector3.ZERO:
		var axis: Vector3 = hinge.normalized()
		var flexion: float = 2.0 * atan2(Vector3(delta.x, delta.y, delta.z).dot(axis), delta.w)
		flexion = wrapf(flexion, -PI, PI)
		flexion = clampf(flexion, -deg_to_rad(FINGER_EXTENSION_DEG), deg_to_rad(FINGER_MAX_DEG))
		return (rest_local * Quaternion(axis, flexion)).normalized()
	var angle: float = rad_to_deg(delta.get_angle())
	if angle <= FINGER_MAX_DEG:
		return local
	return rest_local * Quaternion().slerp(delta, FINGER_MAX_DEG / angle)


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


## Quiet hands: every phalanx and both wrists hold their mean rotation over the clip, and the forearms keep
## their elbow bend but their mean twist. The hands' points (knuckles a few cm apart, seen from afar) drive
## exactly those rotations, so this trades their jitter for hands that hang still.
static func _hold_mean_hands(locals: Array, skeleton: Skeleton3D) -> void:
	var first: Dictionary = locals[0]
	for bone in first:
		var bone_name: StringName = skeleton.get_bone_name(bone)
		if _is_finger(bone_name) or bone_name in [&"LeftHand", &"RightHand"]:
			var mean: Quaternion = _mean_rotation(locals, bone)
			for frame_locals in locals:
				frame_locals[bone] = mean
		elif bone_name in [&"LeftLowerArm", &"RightLowerArm"]:
			# Twist axis: the forearm, in the bone's own frame.
			var hand: int = skeleton.find_bone(&"LeftHand" if bone_name == &"LeftLowerArm" else &"RightHand")
			var along: Vector3 = skeleton.get_bone_global_rest(hand).origin - skeleton.get_bone_global_rest(bone).origin
			var axis: Vector3 = (skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion().inverse() * along).normalized()
			var rest: Quaternion = skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
			var swings: Array[Quaternion] = []
			var twists: Array = []
			for frame_locals in locals:
				var delta: Quaternion = rest.inverse() * (frame_locals[bone] as Quaternion)
				var twist: Quaternion = _twist(delta, axis)
				swings.append(delta * twist.inverse())
				twists.append({bone: twist})
			var mean_twist: Quaternion = _mean_rotation(twists, bone)
			for frame in locals.size():
				(locals[frame] as Dictionary)[bone] = (rest * swings[frame] * mean_twist).normalized()


## The part of `q` that turns about `axis` (unit).
static func _twist(q: Quaternion, axis: Vector3) -> Quaternion:
	var along: Vector3 = axis * Vector3(q.x, q.y, q.z).dot(axis)
	var twist: Quaternion = Quaternion(along.x, along.y, along.z, q.w)
	return Quaternion() if twist.length_squared() < 1e-12 else twist.normalized()


## Mean of one bone's rotation over frames (Dictionary bone -> Quaternion each), signs aligned on frame 0.
static func _mean_rotation(locals: Array, bone: int) -> Quaternion:
	var reference: Quaternion = (locals[0] as Dictionary)[bone]
	var sum: Quaternion = Quaternion(0.0, 0.0, 0.0, 0.0)
	for frame_locals in locals:
		var q: Quaternion = frame_locals[bone]
		sum += q if q.dot(reference) >= 0.0 else -q
	return sum.normalized()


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
