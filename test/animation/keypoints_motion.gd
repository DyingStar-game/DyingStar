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
## The fingers are driven by one curl each, measured on the chord from the knuckle to the fingertip (7-10 cm; the
## thumb: from its second joint, its metacarpal keeping its own 4 cm segment), not by their phalanges: the middle
## and end phalanges are 1-2 cm long, a dozen pixels in 1080p, and come back from the triangulation pointing
## anywhere. The curl, counted from the rig's rest hand, spreads over the joints as a real hand does: the middle
## joint as much as the knuckle, the end joint FINGER_DIP_RATIO of it (the thumb's two joints alike).
const FINGER_DIP_RATIO := 0.67
## Extra curl from the rest hand (deg): opening (negative) to a closed fist (positive).
const FINGER_CURL_RANGE_DEG := Vector2(-30.0, 90.0)
## Largest sideways spread of a finger from its rest (deg).
const FINGER_SPREAD_DEG := 20.0
## Fingers holding something do not move for seconds on end, but their points do: a fingertip behind a box is
## triangulated on half the frames, and even smoothed its curl drifted 30-50 deg in a few seconds while the real
## hand held still. In 1080p from 2 m only clear, lasting changes (a hand opening, closing) can be trusted. So a
## finger's curl is only read on the frames where its knuckle and tip were triangulated (interpolated between
## them); the four fingers of a hand share one grip, a median over +-FINGER_HOLD_S (a change shorter than that is
## noise) then a mean over +-FINGER_SMOOTH_S; each finger adds its own difference to that grip, and its sideways
## spread, as one value for the whole clip (their median over the frames that saw it), within +-FINGER_OWN_DEG.
## `grip_deg` (left, right; negative = measured) gives a hand's grip instead: the finger points of a hand holding a
## box said "relaxed" give or take 30 deg, the grip is the animator's to set.
## The thumb: its own curl, like the grip; its base (metacarpal) turn, one mean rotation for the clip (it swung
## 0-70 deg in a few seconds, averaged or not, while the real thumb held the box).
const FINGER_HOLD_S := 1.0
const FINGER_SMOOTH_S := 0.3
const FINGER_OWN_DEG := 20.0
## The neck and head are smoothed over this many seconds each side: seen from behind (a person turning round),
## RTMW guesses the nose and ears and the head would nod for a few frames.
const HEAD_SMOOTH_S := 0.15

## A hand turned further than this (deg) outside its wrist's limits is a guess (fingers hidden behind a box, a
## hand seen edge-on): it goes back to the forearm's line rather than to the edge of the limits.
const HAND_TRUST_DEG := 30.0
## The arms keep the captured angles (the elbow's bend is steady when the person's is); only the slow part of the
## gap between where that puts the hands and where they were filmed, smoothed over this many seconds each side,
## is closed by IK. Closing it frame by frame made the elbow fold and unfold by 50 deg within a second.
const WRIST_OFFSET_SMOOTH_S := 0.5

## What a human joint can do, per bone (its rotation from the rig's rest, relative to its parent), in degrees:
## [flexion min, flexion max, side swing (+-), twist about the bone (+-)]. Flexion turns the bone towards the
## body's front (spine, neck, head, shoulder, hip), the forearm towards the biceps, the shin backwards, the foot's
## toes up, the hand and the phalanges towards the palm. Elbow, knee and phalanges count from the straight limb
## (the rig's rest bend is taken off), the others from the rest pose. A turn outside comes from a bad triangulation (a phalanx
## is a few pixels long in 1080p, a hidden wrist is guessed) and is brought back to the nearest possible one.
const JOINT_LIMITS: Dictionary = {
	"Spine": [-25.0, 40.0, 30.0, 30.0],
	"Chest": [-20.0, 30.0, 25.0, 25.0],
	"UpperChest": [-15.0, 25.0, 20.0, 20.0],
	"Neck": [-30.0, 40.0, 30.0, 45.0],
	"Head": [-25.0, 35.0, 30.0, 45.0],
	"UpperArm": [-180.0, 180.0, 180.0, 100.0],
	"LowerArm": [-10.0, 150.0, 10.0, 120.0],
	"Hand": [-75.0, 85.0, 35.0, 20.0],
	"UpperLeg": [-35.0, 130.0, 60.0, 50.0],
	"LowerLeg": [-10.0, 150.0, 8.0, 30.0],
	"Foot": [-55.0, 30.0, 30.0, 25.0],
	"ThumbMetacarpal": [-50.0, 50.0, 50.0, 15.0],
	"ThumbProximal": [-20.0, 70.0, 15.0, 15.0],
	"ThumbDistal": [-20.0, 85.0, 8.0, 8.0],
	"Proximal": [-25.0, 95.0, 25.0, 10.0],
	"Intermediate": [-10.0, 110.0, 4.0, 4.0],
	"Distal": [-10.0, 85.0, 4.0, 4.0],
}
## The forearm's twist and the hand's rotation come from the hand's knuckles, a few centimetres apart and hidden
## whenever the hand holds something: carrying a box, the forearm rolled 105 deg about itself while elbow and
## wrist stayed put, and even on frames where the knuckles were triangulated the twist swung 50 deg within a
## second. Both are read only on the frames where the wrist and the knuckles were triangulated (and the hand was
## plausible), bridged in between, and only their slow trend is kept: a median then a mean over this many seconds
## each side (the hand: WRIST_SMOOTH_S * 2/3). The elbow's bend, from the joints' positions, is kept as is.
const WRIST_SMOOTH_S := 0.75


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
	# bone name -> [frames brought back within JOINT_LIMITS, largest excess deg, [frames by flexion, side, twist]]
	var limited: Dictionary = {}
	var capture_to_rig: Basis = Basis()  # turns a capture point into skeleton space (before the scale)
	# Capture (calibration world, metres) -> skeleton space, where the hips are put when not in place: a camera of
	# the calibration carried through it films the character from where the real camera filmed the person.
	var capture_to_skeleton: Transform3D = Transform3D()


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
	steady_hands: bool = false,
	grip_deg: Vector2 = Vector2(-1.0, -1.0)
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
	var joints: Dictionary = joint_frames(skeleton, rest_points, axes)
	var finger_rest: Dictionary = _finger_rest(skeleton, rest_points)
	var curls: Dictionary = _finger_curls(points, capture.valid, capture.frames, finger_rest, capture.fps, grip_deg)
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

	# Per frame: local rotation of every keyed bone, the hips' position.
	var locals: Array = []  # per frame: Dictionary bone index -> Quaternion
	var hands_seen: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
	var poseds: Array = []  # per frame: Dictionary bone index -> global rotation, before the arms' IK
	var wrist_offsets: Array = []  # per frame: [left, right] captured wrist - the rig's wrist with copied angles
	var hips_positions: Array[Vector3] = []
	for frame in capture.frames:
		var frame_points: PackedVector3Array = points.slice(frame * POINT_COUNT, (frame + 1) * POINT_COUNT)
		var turns: Dictionary = _turns(_bone_frames(frame_points, seen, axes, false), rest_frames)
		var posed: Dictionary = {}
		var frame_locals: Dictionary = {}
		var untrusted_hand: Array[bool] = [false, false]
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
			if curls.has(bone):
				local = _curled_phalanx(rest_local, joints[bone], curls[bone], frame)
			if joints.has(bone):
				var kept: Array = limit_joint(rest_local, local, joints[bone])
				local = kept[0]
				if kept[1] > HAND_TRUST_DEG and (bone_name == &"LeftHand" or bone_name == &"RightHand"):
					local = rest_local
					untrusted_hand[0 if bone_name == &"LeftHand" else 1] = true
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
		poseds.append(posed)
		wrist_offsets.append(_wrist_offsets(skeleton, order, posed, frame_points, scale))
		locals.append(frame_locals)
		for side in 2:
			var b: int = frame * POINT_COUNT
			var hand_points: int = HAND_BASE[side]
			var ok: bool = not untrusted_hand[side]
			for k in [hand_points, hand_points + 5, hand_points + 9, hand_points + 17]:
				ok = ok and capture.valid[b + k] == 1
			hands_seen[side].append(1 if ok else 0)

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

	var offset_half: int = int(round(WRIST_OFFSET_SMOOTH_S * capture.fps))
	for side in 2:
		for axis in 3:
			var values: PackedFloat32Array = []
			for frame in capture.frames:
				values.append((wrist_offsets[frame][side] as Vector3)[axis])
			values = _median_mean(values, offset_half)
			for frame in capture.frames:
				var v: Vector3 = wrist_offsets[frame][side]
				v[axis] = values[frame]
				wrist_offsets[frame][side] = v
	for frame in capture.frames:
		_reach_wrists(skeleton, order, poseds[frame], locals[frame], wrist_offsets[frame])
	_steady_wrists(locals, skeleton, joints, hands_seen, int(round(WRIST_SMOOTH_S * capture.fps)))
	var thumbs: Array = []
	for side in SIDES:
		for segment in THUMB_BONES:
			thumbs.append(StringName(side + "Thumb" + segment))
	for metacarpal in thumbs.slice(0, 1) + thumbs.slice(3, 4):
		var bone: int = skeleton.find_bone(metacarpal)
		if bone != -1 and (locals[0] as Dictionary).has(bone):
			var mean: Quaternion = _mean_rotation(locals, bone)
			for frame_locals in locals:
				frame_locals[bone] = mean
	_smooth_bones(locals, skeleton, [&"Neck", &"Head"], int(round(HEAD_SMOOTH_S * capture.fps)))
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


## Per limited bone (index): its anatomical axes in its own rest frame, and its JOINT_LIMITS entry:
## {"along": the bone towards its child joint, "flex": the axis a flexion turns it about (positive = flexing),
## "side": along x flex, "limits": [flex min, flex max, side, twist] in radians}.
static func joint_frames(skeleton: Skeleton3D, rest_points: PackedVector3Array, axes: Basis) -> Dictionary:
	var left: Vector3 = axes.x.normalized()
	var up: Vector3 = axes.y.normalized()
	var forward: Vector3 = axes.z.normalized()
	var o: Callable = func(bone: String) -> Vector3: return MocapRig.bone_origin(skeleton, StringName(bone))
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
		var width: Vector3 = (rest_points[hand + 5] - rest_points[hand + 17]).normalized()
		# The palm's side: where the fingers curl to at rest (each bends 7-21 deg).
		var palm: Vector3 = Vector3.ZERO
		for finger in range(1, 5):
			var a: Vector3 = rest_points[hand + 1 + finger * 4]
			var b: Vector3 = rest_points[hand + 2 + finger * 4]
			var c: Vector3 = rest_points[hand + 3 + finger * 4]
			palm += (c - b).normalized() - (b - a).normalized()
		var along_hand: Vector3 = o.call(s + "MiddleProximal") - o.call(s + "Hand")
		palm -= along_hand.normalized() * palm.dot(along_hand.normalized())
		if palm.length_squared() < 1e-8:
			palm = along_hand.cross(width)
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
				spec[s + FINGERS[finger] + bones[segment]] = [rest_points[a + 1] - rest_points[a], palm, before]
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


## Per hand side and finger of the rig at rest (key side * 10 + finger, thumb = 0): its chord's points, phalanx
## lengths, rest bends, chord spread, its bones and their share of the curl, and how the palm's normal
## (index knuckle - wrist) x (little knuckle - wrist) relates to the palm's side.
static func _finger_rest(skeleton: Skeleton3D, rest_points: PackedVector3Array) -> Dictionary:
	var out: Dictionary = {}
	for side in 2:
		var hand: int = HAND_BASE[side]
		# The rest fingers curl towards the palm: the side the palm normal must be flipped to, if needed.
		var curl: Vector3 = Vector3.ZERO
		for finger in range(1, 5):
			var a: Vector3 = rest_points[hand + 1 + finger * 4]
			var b: Vector3 = rest_points[hand + 2 + finger * 4]
			var c: Vector3 = rest_points[hand + 3 + finger * 4]
			curl += (c - b).normalized() - (b - a).normalized()
		var palm_sign: float = 1.0 if curl.dot(_hand_frame(rest_points, 0, hand, 1.0)["palm"]) >= 0.0 else -1.0
		var frame: Dictionary = _hand_frame(rest_points, 0, hand, palm_sign)
		for finger in FINGERS.size():
			var thumb: bool = finger == 0
			var first: int = hand + 1 + finger * 4 + (1 if thumb else 0)  # the first driven joint
			var chord: Dictionary = {"from": hand + 1 if thumb else hand, "base": first, "tip": hand + 4 + finger * 4,
					"thumb": thumb}
			var lengths: PackedFloat32Array = []
			var bends: PackedFloat32Array = []
			var previous: Vector3 = rest_points[first] - rest_points[chord["from"]]
			for joint in range(first, chord["tip"]):
				var seg: Vector3 = rest_points[joint + 1] - rest_points[joint]
				lengths.append(seg.length())
				bends.append(signed_angle(previous, seg, previous.cross(frame["palm"]).normalized()))
				previous = seg
			var names: Array[String] = FINGER_BONES
			if thumb:
				names = THUMB_BONES.slice(1)
			var bones: Array[int] = []
			for segment in names:
				bones.append(skeleton.find_bone(StringName(SIDES[side] + FINGERS[finger] + segment)))
			var ratios: PackedFloat32Array = [1.0, 1.0, FINGER_DIP_RATIO]
			if thumb:
				ratios = PackedFloat32Array([1.0, 1.0])
			chord["lengths"] = lengths
			chord["bends"] = bends
			chord["ratios"] = ratios
			chord["bones"] = bones
			chord["palm_sign"] = palm_sign
			chord["spread"] = _chord_angles(rest_points, 0, chord, frame).y
			out[side * 10 + finger] = chord
	return out


## A hand's frame at one frame of `points`: "palm" is the side the fingers curl to, "width" index -> little
## knuckle.
static func _hand_frame(points: PackedVector3Array, frame: int, hand: int, palm_sign: float) -> Dictionary:
	var b: int = frame * POINT_COUNT
	var wrist: Vector3 = points[b + hand]
	var normal: Vector3 = (points[b + hand + 5] - wrist).cross(points[b + hand + 17] - wrist)
	return {"palm": normal.normalized() * palm_sign, "width": (points[b + hand + 17] - points[b + hand + 5]).normalized()}


## The finger's chord (first driven joint -> tip) against the segment before it: x = its bend towards the palm,
## y = its spread across the hand (rad).
static func _chord_angles(points: PackedVector3Array, frame: int, chord: Dictionary, hand_frame: Dictionary) -> Vector2:
	var b: int = frame * POINT_COUNT
	var base: Vector3 = points[b + int(chord["base"])]
	var before: Vector3 = (base - points[b + int(chord["from"])]).normalized()
	var line: Vector3 = points[b + int(chord["tip"])] - base
	var palm: Vector3 = hand_frame["palm"]
	palm = (palm - before * palm.dot(before)).normalized()
	var x: float = line.dot(before)
	var y: float = line.dot(palm)
	var z: float = line.dot(before.cross(palm))
	return Vector2(_unwrap_bend(atan2(y, x)), atan2(z, sqrt(x * x + y * y)))


## A finger's chord bend in [-90, 270) deg rather than atan2's (-180, 180]: a fist folds it past 180 deg.
static func _unwrap_bend(angle: float) -> float:
	return angle + TAU if angle < -PI / 2.0 else angle


## Chord bend (rad) of a finger curled `curl` (rad) beyond its rest: each joint bends its rest bend plus its
## share of the curl.
static func _chord_of_curl(chord: Dictionary, curl: float) -> float:
	var lengths: PackedFloat32Array = chord["lengths"]
	var bends: PackedFloat32Array = chord["bends"]
	var ratios: PackedFloat32Array = chord["ratios"]
	var angle: float = 0.0
	var sum: Vector2 = Vector2.ZERO
	for segment in lengths.size():
		angle += bends[segment] + ratios[segment] * curl
		sum += Vector2(cos(angle), sin(angle)) * lengths[segment]
	return _unwrap_bend(atan2(sum.y, sum.x))


## Per driven finger bone (index): {"curl": its extra bend per frame (rad), "spread": per frame (rad, the four
## fingers' first joint only)}.
static func _finger_curls(points: PackedVector3Array, valid: PackedByteArray, frames: int, rest: Dictionary,
		fps: float, grip_deg: Vector2 = Vector2(-1.0, -1.0)) -> Dictionary:
	var low: float = deg_to_rad(FINGER_CURL_RANGE_DEG.x)
	var high: float = deg_to_rad(FINGER_CURL_RANGE_DEG.y)
	var spread_limit: float = deg_to_rad(FINGER_SPREAD_DEG)
	var half: int = int(round(FINGER_SMOOTH_S * fps))
	var hold: int = int(round(FINGER_HOLD_S * fps))
	# Raw curl and spread of every finger, and the frames that measured it.
	var raw: Dictionary = {}
	for key in rest:
		var side: int = key / 10
		var chord: Dictionary = rest[key]
		var hand: int = HAND_BASE[side]
		var chord_low: float = _chord_of_curl(chord, low)
		var chord_high: float = _chord_of_curl(chord, high)
		var curl: PackedFloat32Array = []
		var spread: PackedFloat32Array = []
		var seen: PackedByteArray = []
		for frame in frames:
			var angles: Vector2 = _chord_angles(points, frame, chord, _hand_frame(points, frame, hand, chord["palm_sign"]))
			var wanted: float = clampf(angles.x, minf(chord_low, chord_high), maxf(chord_low, chord_high))
			var lo: float = low
			var hi: float = high
			for _step in 24:
				var mid: float = (lo + hi) * 0.5
				if _chord_of_curl(chord, mid) < wanted:
					lo = mid
				else:
					hi = mid
			curl.append((lo + hi) * 0.5)
			spread.append(clampf(angles.y - float(chord["spread"]), -spread_limit, spread_limit))
			var b: int = frame * POINT_COUNT
			var ok: bool = valid[b + hand] == 1 and valid[b + int(chord["base"])] == 1 and valid[b + int(chord["tip"])] == 1
			seen.append(1 if ok else 0)
		raw[key] = {"curl": curl, "spread": spread, "seen": seen}
	# Per hand: the grip (the four fingers' mean curl where at least two were measured), then each finger's own part.
	var out: Dictionary = {}
	for side in 2:
		var grip: PackedFloat32Array = []
		var grip_seen: PackedByteArray = []
		for frame in frames:
			var sum: float = 0.0
			var count: int = 0
			for finger in range(1, 5):
				var entry: Dictionary = raw[side * 10 + finger]
				if (entry["seen"] as PackedByteArray)[frame] == 1:
					sum += (entry["curl"] as PackedFloat32Array)[frame]
					count += 1
			grip.append(sum / count if count >= 2 else 0.0)
			grip_seen.append(1 if count >= 2 else 0)
		grip = _median_mean(_bridge(grip, grip_seen), hold, half)
		var forced: float = grip_deg.x if side == 0 else grip_deg.y
		if forced >= 0.0:
			# The animator's grip (a hand holding something): 1080p finger points cannot tell it from a relaxed
			# hand, so it is given, not measured.
			grip.fill(deg_to_rad(forced))
		for finger in FINGERS.size():
			var key: int = side * 10 + finger
			var chord: Dictionary = rest[key]
			var entry: Dictionary = raw[key]
			var curl: PackedFloat32Array
			var spread: PackedFloat32Array = []
			spread.resize(frames)
			spread.fill(_seen_median(entry["spread"], entry["seen"]))
			if chord["thumb"]:
				curl = _median_mean(_bridge(entry["curl"], entry["seen"]), hold, half)
			else:
				var own_values: PackedFloat32Array = []
				for frame in frames:
					own_values.append((entry["curl"] as PackedFloat32Array)[frame] - grip[frame])
				var own_limit: float = deg_to_rad(FINGER_OWN_DEG)
				var own: float = clampf(_seen_median(own_values, entry["seen"]), -own_limit, own_limit)
				curl = []
				for frame in frames:
					curl.append(clampf(grip[frame] + own, low, high))
			var bones: Array = chord["bones"]
			for segment in bones.size():
				if bones[segment] == -1:
					continue
				var joint: PackedFloat32Array = []
				for value in curl:
					joint.append(value * (chord["ratios"] as PackedFloat32Array)[segment])
				var keep_spread: bool = segment == 0 and not chord["thumb"]
				out[bones[segment]] = {"curl": joint, "spread": spread if keep_spread else PackedFloat32Array()}
	return out


## `values` where `seen`, linearly bridged in between (held before the first and after the last); all zero when
## nothing was seen (the rest hand).
static func _bridge(values: PackedFloat32Array, seen: PackedByteArray) -> PackedFloat32Array:
	var out: PackedFloat32Array = []
	out.resize(values.size())
	var previous: int = -1
	for i in values.size():
		if seen[i] == 0:
			continue
		if previous == -1:
			for j in i:
				out[j] = values[i]
		else:
			for j in range(previous + 1, i):
				out[j] = lerpf(values[previous], values[i], float(j - previous) / float(i - previous))
		out[i] = values[i]
		previous = i
	if previous == -1:
		out.fill(0.0)
		return out
	for j in range(previous + 1, values.size()):
		out[j] = values[previous]
	return out


## The phalanx's local rotation: its rest one turned by its share of the curl (and the spread, for the first).
static func _curled_phalanx(rest_local: Quaternion, joint: Dictionary, curl: Dictionary, frame: int) -> Quaternion:
	var turn: Quaternion = Quaternion(joint["flex"], (curl["curl"] as PackedFloat32Array)[frame])
	var spread: PackedFloat32Array = curl["spread"]
	if not spread.is_empty():
		turn = Quaternion(joint["side"], spread[frame]) * turn
	return (rest_local * turn).normalized()


## Median of `values` over the `seen` samples (0 when none).
static func _seen_median(values: PackedFloat32Array, seen: PackedByteArray) -> float:
	var kept: Array = []
	for i in values.size():
		if seen[i] == 1:
			kept.append(values[i])
	if kept.is_empty():
		return 0.0
	kept.sort()
	return kept[kept.size() / 2]


## Median over +-`half` samples, then the mean over +-`mean_half` (default: the same): a change shorter than the
## median's window goes, the rest smooths.
static func _median_mean(values: PackedFloat32Array, half: int, mean_half: int = -1) -> PackedFloat32Array:
	if mean_half < 0:
		mean_half = half
	if half < 1:
		return values
	var median: PackedFloat32Array = []
	for i in values.size():
		var window: Array = Array(values.slice(maxi(0, i - half), mini(values.size(), i + half + 1)))
		window.sort()
		median.append(window[window.size() / 2])
	var out: PackedFloat32Array = []
	for i in median.size():
		var window: PackedFloat32Array = median.slice(maxi(0, i - mean_half), mini(median.size(), i + mean_half + 1))
		var sum: float = 0.0
		for value in window:
			sum += value
		out.append(sum / window.size())
	return out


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


## [left, right]: where the wrist was captured (from the middle of the hips, scaled like the legs: the hips are
## where the capture put them) minus where the copied arm angles put the rig's wrist. RTMW's shoulders sit
## outside and above the rig's joints, and the rig's arms are shorter: two hands holding a box ended up 12 cm
## closer together and 10 cm off.
static func _wrist_offsets(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary, p: PackedVector3Array,
		scale: float) -> Array:
	var origins: Dictionary = _origins(skeleton, order, posed)
	var left_leg: int = skeleton.find_bone(&"LeftUpperLeg")
	var right_leg: int = skeleton.find_bone(&"RightUpperLeg")
	var out: Array = [Vector3.ZERO, Vector3.ZERO]
	if left_leg == -1 or right_leg == -1:
		return out
	var mid_rig: Vector3 = ((origins[left_leg] as Vector3) + (origins[right_leg] as Vector3)) * 0.5
	var mid_capture: Vector3 = (p[L_HIP] + p[R_HIP]) * 0.5
	for side in 2:
		var hand: int = skeleton.find_bone(StringName(SIDES[side] + "Hand"))
		if hand != -1:
			out[side] = mid_rig + (p[L_WRIST + side] - mid_capture) * scale - (origins[hand] as Vector3)
	return out


## Two-bone IK on each arm towards the rig's wrist moved by `offsets` ([left, right]), the elbow staying in the
## arm's own (captured) bend plane. The hand keeps its rotation relative to the forearm.
static func _reach_wrists(skeleton: Skeleton3D, order: PackedInt32Array, posed: Dictionary, frame_locals: Dictionary,
		offsets: Array) -> void:
	var origins: Dictionary = _origins(skeleton, order, posed)
	for side in 2:
		var upper: int = skeleton.find_bone(StringName(SIDES[side] + "UpperArm"))
		var lower: int = skeleton.find_bone(StringName(SIDES[side] + "LowerArm"))
		var hand: int = skeleton.find_bone(StringName(SIDES[side] + "Hand"))
		if upper == -1 or lower == -1 or hand == -1 or not frame_locals.has(upper) or not frame_locals.has(lower):
			continue
		var shoulder: Vector3 = origins[upper]
		var elbow_now: Vector3 = (origins[lower] as Vector3) - shoulder
		var wrist_now: Vector3 = (origins[hand] as Vector3) - shoulder
		var target: Vector3 = wrist_now + (offsets[side] as Vector3)
		var l1: float = skeleton.get_bone_rest(lower).origin.length()
		var l2: float = skeleton.get_bone_rest(hand).origin.length()
		if target.length_squared() < 1e-8:
			continue
		var reach: float = clampf(target.length(), absf(l1 - l2) + 1e-3, l1 + l2 - 1e-4)
		var along: Vector3 = target.normalized()
		var bend: Vector3 = elbow_now - along * elbow_now.dot(along)
		if bend.length_squared() < 1e-8:
			continue
		bend = bend.normalized()
		var x: float = (l1 * l1 - l2 * l2 + reach * reach) / (2.0 * reach)
		var elbow: Vector3 = along * x + bend * sqrt(maxf(0.0, l1 * l1 - x * x))
		var wrist: Vector3 = along * reach
		var turn_upper: Quaternion = Quaternion(elbow_now.normalized(), elbow.normalized())
		var new_upper: Quaternion = turn_upper * (posed[upper] as Quaternion)
		var fore_now: Vector3 = turn_upper * (wrist_now - elbow_now)
		var turn_lower: Quaternion = Quaternion(fore_now.normalized(), (wrist - elbow).normalized())
		var new_lower: Quaternion = turn_lower * turn_upper * (posed[lower] as Quaternion)
		var parent_rotation: Quaternion = posed.get(skeleton.get_bone_parent(upper), Quaternion())
		frame_locals[upper] = (parent_rotation.inverse() * new_upper).normalized()
		frame_locals[lower] = (new_upper.inverse() * new_lower).normalized()


## The forearms' twist and the hands' rotation taken only where the hand was seen (`seen` per side and frame),
## bridged in between and smoothed over +-`half` frames; the forearms keep their bend.
static func _steady_wrists(locals: Array, skeleton: Skeleton3D, joints: Dictionary, seen: Array[PackedByteArray],
		half: int) -> void:
	for side in 2:
		var lower: int = skeleton.find_bone(StringName(SIDES[side] + "LowerArm"))
		var hand: int = skeleton.find_bone(StringName(SIDES[side] + "Hand"))
		if lower != -1 and joints.has(lower) and (locals[0] as Dictionary).has(lower):
			var axis: Vector3 = joints[lower]["along"]
			var rest: Quaternion = skeleton.get_bone_rest(lower).basis.get_rotation_quaternion()
			var swings: Array[Quaternion] = []
			var twists: PackedFloat32Array = []
			for frame_locals in locals:
				var delta: Quaternion = (rest.inverse() * (frame_locals[lower] as Quaternion)).normalized()
				var twist: Quaternion = _twist(delta, axis)
				swings.append((delta * twist.inverse()).normalized())
				twists.append(wrapf(2.0 * atan2(Vector3(twist.x, twist.y, twist.z).dot(axis), twist.w), -PI, PI))
			twists = _median_mean(_bridge(_unwrap(twists, seen[side]), seen[side]), half)
			for frame in locals.size():
				(locals[frame] as Dictionary)[lower] = (rest * swings[frame] * Quaternion(axis, twists[frame])).normalized()
		if hand != -1 and (locals[0] as Dictionary).has(hand):
			var bridged: Array[Quaternion] = _bridge_rotations(locals, hand, seen[side])
			for frame in locals.size():
				(locals[frame] as Dictionary)[hand] = bridged[frame]
			_smooth_bones(locals, skeleton, [skeleton.get_bone_name(hand)], half * 2 / 3)


## Angles (rad) made continuous over the `seen` ones: no jump of 2 pi between one seen angle and the next (the
## others, never read, would carry their noise into whole turns).
static func _unwrap(angles: PackedFloat32Array, seen: PackedByteArray) -> PackedFloat32Array:
	var out: PackedFloat32Array = angles.duplicate()
	var previous: int = -1
	for i in out.size():
		if seen[i] == 0:
			continue
		if previous != -1:
			out[i] = out[previous] + wrapf(angles[i] - out[previous], -PI, PI)
		previous = i
	return out


## One bone's local rotations where `seen`, slerped in between (held at the ends); unchanged if never seen.
static func _bridge_rotations(locals: Array, bone: int, seen: PackedByteArray) -> Array[Quaternion]:
	var out: Array[Quaternion] = []
	for frame_locals in locals:
		out.append(frame_locals[bone])
	var previous: int = -1
	for i in out.size():
		if seen[i] == 0:
			continue
		var start: int = 0 if previous == -1 else previous + 1
		for j in range(start, i):
			out[j] = out[i] if previous == -1 else out[previous].slerp(out[i], float(j - previous) / float(i - previous))
		previous = i
	if previous != -1:
		for j in range(previous + 1, out.size()):
			out[j] = out[previous]
	return out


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
