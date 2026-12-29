extends GutTest
## Clips played one after the other: a loop ends on the pose it starts on, the clips between two loops start and end on
## theirs, at the same speed, and no foot slides to get there. The takes are made up, on the real rig.

const ClipSeams := preload("res://test/animation/clip_seams.gd")
const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const MocapRig := preload("res://test/animation/mocap_rig.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")
const FPS := 30.0
const STRIDE_S := 1.2
const ON_GROUND := 0.6  # share of a stride a foot spends on the ground
const BELT := 0.45  # m/s

var _body: Node3D
var _skeleton: Skeleton3D
var _rig: ClipSeams.Rig


func before_each() -> void:
	_body = BODY_SCENE.instantiate()
	add_child_autofree(_body)
	_skeleton = _body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	_rig = ClipSeams.Rig.new(_skeleton)


## A foot flat above (x, z), `lift` over the floor, pointing `out_deg` to the character's left.
func _foot(side: int, x: float, z: float, out_deg: float = 0.0, lift: float = 0.0) -> Transform3D:
	var rest: Transform3D = _skeleton.get_bone_global_rest(_rig.feet[side])
	return Transform3D(Basis(Vector3.UP, deg_to_rad(out_deg)) * rest.basis.orthonormalized(), Vector3(x, rest.origin.y + lift, z))


## A take: `at` (seconds -> Dictionary) says where the "hips" are (from where they are at rest), the "feet" (Transform3D), how
## much the "trunk" leans to its left (deg) and, if they hold something, where the "wrists" are. "knees_with_feet": the knees point
## where the feet do (they do in a take that keypoints_motion.gd made).
func _film(seconds: float, at: Callable) -> ClipSeams.Clip:
	var clip: ClipSeams.Clip = ClipSeams.Clip.new()
	clip.fps = FPS
	clip.frames = int(round(seconds * FPS)) + 1
	for frame in clip.frames:
		var asked: Dictionary = at.call(float(frame) / FPS)
		var hips: Vector3 = MocapRig.bone_origin(_skeleton, &"Hips") + (asked["hips"] as Vector3)
		var turns: Dictionary = {}
		for bone in _rig.order:
			if _skeleton.get_bone_parent(bone) != -1:
				turns[bone] = _skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
		var spine: int = _skeleton.find_bone(&"Spine")
		var axis: Vector3 = _skeleton.get_bone_global_rest(spine).basis.get_rotation_quaternion().inverse() * Vector3.BACK
		turns[spine] = (turns[spine] as Quaternion) * Quaternion(axis.normalized(), deg_to_rad(-float(asked["trunk"])))
		var bones: Array = ClipSeams._bones(hips, turns, _rig)
		var ankles: Array[Vector3] = []
		for side in 2:
			var foot: Transform3D = asked["feet"][side]
			ankles.append(foot.origin - (bones[1][_rig.feet[side]] as Vector3))
			bones[0][_rig.feet[side]] = foot.basis.get_rotation_quaternion()
		if asked.get("knees_with_feet", false):
			KeypointsMotion._point_knees(_skeleton, _rig.order, bones[0])
		KeypointsMotion.reach_for(_skeleton, _rig.order, bones[0], turns, KeypointsMotion.LEG_BONES, ankles, _rig.limits, false)
		if asked.has("wrists"):
			var wrists: Array[Vector3] = []
			for side in 2:
				wrists.append((asked["wrists"][side] as Vector3) - (bones[1][_skeleton.find_bone([&"LeftHand", &"RightHand"][side])] as Vector3))
			KeypointsMotion.reach_for(_skeleton, _rig.order, bones[0], turns, KeypointsMotion.ARM_BONES, wrists, _rig.limits, false)
		clip.hips.append(hips)
		clip.turns.append(turns)
	ClipSeams.measure(clip, _rig)
	return clip


## Standing on legs nearly straight, the feet `apart`, swaying and drifting a little: no two moments are the same. The left foot
## takes a step forward at `step_at` (s), if any.
func _stand(t: float, apart: float = 0.24, step_at: float = INF) -> Dictionary:
	var stepped: float = smoothstep(0.0, 0.4, t - step_at)
	return {
		"hips": Vector3(0.012 * sin(TAU * t / 3.7) + 0.0015 * t, 0.005, 0.006 * sin(TAU * t / 2.9)),
		"feet": [_foot(0, apart * 0.5, 0.04 * stepped, 8.0 + 5.0 * stepped, 0.05 * sin(PI * stepped)), _foot(1, -apart * 0.5, 0.0, -8.0)],
		"trunk": 1.5 * sin(TAU * t / 3.7 + 0.8) + 0.1 * t,
	}


## Walking on a treadmill, the belt `askew_deg` off the way the hips face; they go up and over the foot on the ground.
func _walk(t: float, askew_deg: float = 0.0) -> Dictionary:
	var travel: float = BELT * ON_GROUND * STRIDE_S
	var feet: Array[Transform3D] = []
	for side in 2:
		var phase: float = fposmod(t / STRIDE_S + 0.5 * side, 1.0)
		var swing: float = clampf((phase - ON_GROUND) / (1.0 - ON_GROUND), 0.0, 1.0)
		var z: float = travel * (0.5 - phase / ON_GROUND) if phase < ON_GROUND else travel * (smoothstep(0.0, 1.0, swing) - 0.5)
		var foot: Transform3D = _foot(side, 0.055 if side == 0 else -0.055, z, 0.0, 0.08 * sin(PI * swing))
		feet.append(Transform3D(Basis(Vector3.UP, deg_to_rad(askew_deg)), Vector3.ZERO) * foot)
	return {
		"hips": Vector3(0.03 * sin(TAU * t / STRIDE_S), -0.006 - 0.01 * cos(2.0 * TAU * t / STRIDE_S), 0.0),
		"feet": feet,
		"trunk": 2.0 * sin(TAU * t / STRIDE_S),
	}


## Standing with a box `width` wide between the wrists, `low` under the shoulders.
func _carry(t: float, width: float, low: float) -> Dictionary:
	var asked: Dictionary = _stand(t)
	var height: float = MocapRig.bone_origin(_skeleton, &"LeftUpperArm").y - low
	asked["wrists"] = [Vector3(width * 0.5, height, 0.28), Vector3(-width * 0.5, height, 0.28)]
	return asked


func _chain(takes: Dictionary, wishes: Dictionary) -> Dictionary:
	var chained: Dictionary = ClipSeams.chain(takes, wishes, _rig)
	assert_eq(chained["error"], "", "the clips are joined")
	return chained["clips"]


## The two loops the others are played between.
func _idle_and_walk(more_takes: Dictionary = {}, more_wishes: Dictionary = {}) -> Dictionary:
	var takes: Dictionary = {"idle": _film(6.0, _stand), "walk": _film(5.0, _walk.bind(4.0))}
	var wishes: Dictionary = {"idle": {"loop": true}, "walk": {"loop": "stride", "starts_like": "idle"}}
	takes.merge(more_takes)
	wishes.merge(more_wishes)
	return _chain(takes, wishes)


## To the last digit: played one after the other, nothing at all moves.
func _assert_same_pose(a: ClipSeams.Clip, frame_a: int, b: ClipSeams.Clip, frame_b: int, what: String) -> void:
	assert_eq(a.hips[frame_a], b.hips[frame_b], "%s: the hips are at the same place" % what)
	var turned: PackedStringArray = []
	for bone in a.turns[frame_a]:
		if a.turns[frame_a][bone] != b.turns[frame_b][bone]:
			turned.append(_skeleton.get_bone_name(bone))
	assert_eq(", ".join(turned), "", "%s: every bone is turned the same" % what)


## The most a joint's move changes from the last two frames of a clip to the first two of the next (mm a frame).
func _jerk(before: ClipSeams.Clip, after: ClipSeams.Clip, joints: Array) -> float:
	var worst: float = 0.0
	for joint in joints:
		var i: int = ClipSeams.JOINTS.find(joint)
		var last: Vector3 = before.joints[-1][i] - before.joints[-2][i]
		worst = maxf(worst, last.distance_to(after.joints[1][i] - after.joints[0][i]))
	return worst * 1000.0


## How fast the foot goes over the ground between two frames, seen from above (m/s).
func _slide(clip: ClipSeams.Clip, side: int, frame: int) -> float:
	var step: Vector3 = (clip.feet[side][frame + 1] as Transform3D).origin - (clip.feet[side][frame] as Transform3D).origin
	return Vector2(step.x * FPS - clip.belt.x, step.z * FPS - clip.belt.z).length()


func _is_down(clip: ClipSeams.Clip, side: int, frame: int) -> bool:
	return (clip.feet[side][frame] as Transform3D).origin.y < _rig.ankle + 0.003


func test_a_loop_ends_as_it_starts() -> void:
	var idle: ClipSeams.Clip = _chain({"idle": _film(9.0, _stand)}, {"idle": {"start": 0.5, "end": 8.5, "loop": true}})["idle"]
	_assert_same_pose(idle, idle.frames - 1, idle, 0, "idle")
	assert_between((idle.frames - 1) / FPS, 8.0 * ClipSeams.LOOP_MIN_SHARE, 8.0, "most of the seconds asked for, no more")
	assert_lt(_jerk(idle, idle, ClipSeams.JOINTS), 0.4, "it goes on as it was going (mm a frame)")
	for frame in idle.frames - 1:
		for side in 2:
			if _slide(idle, side, frame) > 0.002:
				fail_test("foot %d slides at %.4f m/s on frame %d" % [side, _slide(idle, side, frame), frame])
				return
	assert_true(idle.loops, "it is marked as a loop")


func test_a_walk_is_one_left_and_one_right_step() -> void:
	var clips: Dictionary = _idle_and_walk()
	var walk: ClipSeams.Clip = clips["walk"]
	assert_almost_eq((walk.frames - 1) / FPS, STRIDE_S, 1.01 / FPS, "one stride (s)")
	_assert_same_pose(walk, walk.frames - 1, walk, 0, "walk")
	var idle: ClipSeams.Clip = clips["idle"]
	var gaps: Array[float] = []  # to idle's pose, all along the stride (m)
	for frame in walk.frames:
		gaps.append(ClipSeams._gap(walk.joints[frame], idle.joints[0], false))
	assert_lt(gaps[0], gaps.min() + 0.002, "it starts where it looks most like standing (m)")
	assert_gt(gaps.max(), gaps[0] * 1.1, "which is not just anywhere")
	var heights: Vector2 = Vector2((walk.feet[0][0] as Transform3D).origin.y, (walk.feet[1][0] as Transform3D).origin.y)
	assert_gt(absf(heights.x - heights.y), 0.02, "one foot in the air, passing by the other (m)")
	var down: int = 0 if heights.x < heights.y else 1
	var idle_foot: Vector3 = (idle.feet[down][0] as Transform3D).origin
	assert_lt((walk.feet[down][0] as Transform3D).origin.distance_to(idle_foot), 0.002, "which is where idle has it (m)")


func test_feet_on_a_treadmill_go_straight_back() -> void:
	var walk: ClipSeams.Clip = _idle_and_walk()["walk"]
	assert_almost_eq(walk.belt.z, -BELT, 0.03, "the ground's speed is found")
	var count: int = 0
	var sideways: float = 0.0
	for side in 2:
		for frame in walk.frames - 1:
			if _is_down(walk, side, frame) and _is_down(walk, side, frame + 1):
				var step: Vector3 = (walk.feet[side][frame + 1] as Transform3D).origin - (walk.feet[side][frame] as Transform3D).origin
				sideways = maxf(sideways, absf(step.x) * FPS)
				count += 1
	assert_gt(count, 20, "feet on the ground were measured")
	assert_lt(sideways, 0.012, "4 deg off, they would go sideways at 0.031 m/s")


func test_a_leg_about_straight_turns_with_its_foot() -> void:
	# Knees that point where the feet do, as every take has them. The feet of "look" point 6 deg further out than idle's: they are
	# turned to stand as those all along, and the knees with them.
	var turned: Callable = func(t: float, out_deg: float) -> Dictionary:
		var asked: Dictionary = _stand(t)
		asked["feet"] = [_foot(0, 0.12, 0.0, out_deg), _foot(1, -0.12, 0.0, -out_deg)]
		asked["knees_with_feet"] = true
		return asked
	var clips: Dictionary = _chain({"idle": _film(6.0, turned.bind(8.0)), "look": _film(7.0, turned.bind(14.0))},
			{"idle": {"loop": true}, "look": {"start": 0.2, "end": 6.8, "from": "idle", "to": "idle"}})
	for side in 2:
		var off: Vector2 = Vector2(INF, -INF)  # which way the thigh faces against the foot (deg): least and most
		for clip: ClipSeams.Clip in [clips["idle"], clips["look"]]:
			for frame in clip.frames:
				var bones: Array = ClipSeams._bones(clip.hips[frame], clip.turns[frame], _rig)
				var ways: Array[Vector3] = []
				for bone in [_rig.joints[ClipSeams.LEGS_FROM + side], _rig.feet[side]]:
					var rest: Quaternion = _skeleton.get_bone_global_rest(bone).basis.get_rotation_quaternion()
					ways.append(((bones[0][bone] as Quaternion) * rest.inverse()) * Vector3.BACK)
				var angle: float = rad_to_deg(wrapf(atan2(ways[0].x, ways[0].z) - atan2(ways[1].x, ways[1].z), -PI, PI))
				off = Vector2(minf(off.x, angle), maxf(off.y, angle))
		assert_lt(off.y - off.x, 2.0, "leg %d: the thigh keeps facing as its foot does (deg)" % side)


func test_a_clip_between_two_loops_starts_and_ends_on_theirs() -> void:
	# Filmed with the feet wider apart, a step in the middle: the poses are centimetres away from idle's.
	var clips: Dictionary = _idle_and_walk({"look": _film(7.0, _stand.bind(0.30, 3.0))},
			{"look": {"start": 0.2, "end": 6.8, "from": "idle", "to": "idle"}})
	var idle: ClipSeams.Clip = clips["idle"]
	var look: ClipSeams.Clip = clips["look"]
	_assert_same_pose(look, 0, idle, 0, "its start")
	_assert_same_pose(look, look.frames - 1, idle, 0, "its end")
	assert_lt(_jerk(idle, look, ClipSeams.JOINTS), 0.5, "idle flows into it (mm a frame)")
	assert_lt(_jerk(look, idle, ClipSeams.JOINTS), 0.5, "and it into idle")
	assert_true(look.loops, "from idle to idle, it may be played again and again")
	var worst: float = 0.0
	for side in 2:
		for frame in look.frames - 1:
			if _is_down(look, side, frame) and _is_down(look, side, frame + 1):
				worst = maxf(worst, _slide(look, side, frame))
	assert_lt(worst, 0.004, "the 4 cm are made up during the step, not by sliding (m/s)")


func test_setting_off_takes_a_step() -> void:
	var clips: Dictionary = _idle_and_walk({"go": _film(5.0, _stand.bind(0.26))}, {"go": {"from": "idle", "to": "walk"}})
	var go: ClipSeams.Clip = clips["go"]
	var walk: ClipSeams.Clip = clips["walk"]
	_assert_same_pose(go, 0, clips["idle"], 0, "its start")
	_assert_same_pose(go, go.frames - 1, walk, 0, "its end")
	assert_false(go.loops, "it is played once")
	var steps: int = 0 if (walk.feet[0][0] as Transform3D).origin.y > (walk.feet[1][0] as Transform3D).origin.y else 1
	var lifts: float = 0.0
	var lowest: float = 0.0
	var worst: float = 0.0
	var heel_up: float = 0.0
	for frame in go.frames - 1:
		var foot: Transform3D = go.feet[steps][frame]
		var toes: Vector3 = foot * _rig.toes[steps]
		var before_end: float = (go.frames - 1 - frame) / FPS
		lowest = minf(lowest, toes.y)
		if toes.y > 0.003:
			lifts = maxf(lifts, before_end)
		if before_end > ClipSeams.STEP_S:
			heel_up = maxf(heel_up, foot.origin.y - _rig.ankle)
		worst = maxf(worst, _slide(go, 1 - steps, frame))
	assert_between(lifts, 0.1, ClipSeams.STEP_S, "the foot leaves the ground at the last moment (s before the end)")
	assert_gt(heel_up, 0.003, "the heel first: the hips are already over the other foot, too far for the leg (m)")
	assert_gt(lowest, -0.003, "and does not go through the floor")
	assert_lt(worst, 0.004, "the other one stays where it is (m/s)")
	assert_lt(_jerk(go, walk, [&"Hips", &"Head", &"LeftHand", &"RightHand"]), 1.5, "the body flows into the walk (mm a frame)")


func test_hands_that_hold_a_box_keep_its_width() -> void:
	var takes: Dictionary = {"carry": _film(5.0, _carry.bind(0.38, 0.20)), "lower": _film(5.0, _carry.bind(0.38, 0.35))}
	var clips: Dictionary = _chain(takes, {"carry": {"loop": true}, "lower": {"from": "carry", "to": "carry"}})
	var lower: ClipSeams.Clip = clips["lower"]
	var left: int = ClipSeams.JOINTS.find(&"LeftHand")
	var deepest: float = INF
	var off: float = 0.0
	for frame in lower.frames:
		deepest = minf(deepest, lower.joints[frame][left].y)
		off = maxf(off, absf(lower.joints[frame][left].distance_to(lower.joints[frame][left + 1]) - 0.38))
	assert_between(lower.joints[0][left].y - deepest, 0.13, 0.17, "the box goes down and up again (m)")
	assert_lt(off, 0.001, "the wrists stay the box's width apart (m)")


func test_a_loop_cut_out_of_a_clip_stands_where_that_clip_ends_up() -> void:
	# Filmed away from idle's place and turned: the clip is brought to idle's, and what is cut out of the same take with it.
	var film: Callable = _film.bind(_stand.bind(0.26))
	var takes: Dictionary = {"idle": _film(6.0, _stand), "take": film.call(8.0), "stay": film.call(8.0)}
	for moved: String in ["take", "stay"]:
		ClipSeams.move(takes[moved], Transform3D(Basis(Vector3.UP, 0.4), Vector3(0.5, 0.0, -0.3)), _rig)
	var clips: Dictionary = _chain(takes, {"idle": {"loop": true}, "take": {"from": "idle", "to": "idle"},
			"stay": {"take": "take", "start": 3.5, "end": 5.5, "loop": true}})
	var stay: ClipSeams.Clip = clips["stay"]
	var nearest: float = INF
	for frame in clips["take"].frames:
		nearest = minf(nearest, ClipSeams.JOINTS.size() * stay.joints[0][0].distance_to(clips["take"].joints[frame][0]))
	assert_lt(nearest / ClipSeams.JOINTS.size(), 0.02, "its hips are where the clip has them at that moment (m)")
	assert_eq(clips["idle"].hips, _chain({"idle": _film(6.0, _stand)}, {"idle": {"loop": true}})["idle"].hips, "and no other clip moves")


func test_a_clip_keeps_its_poses_as_an_animation() -> void:
	var idle: ClipSeams.Clip = _chain({"idle": _film(3.0, _stand)}, {"idle": {"loop": true}})["idle"]
	var animation: Animation = ClipSeams.write(idle, String(_body.get_path_to(_skeleton)), _rig)
	assert_eq(animation.loop_mode, Animation.LOOP_LINEAR, "a loop plays as one")
	var again: ClipSeams.Clip = ClipSeams.read(animation, FPS, _rig)
	assert_eq(again.frames, idle.frames, "as many frames")
	var off: Vector2 = Vector2.ZERO
	for frame in idle.frames:
		off.x = maxf(off.x, again.hips[frame].distance_to(idle.hips[frame]))
		for bone in idle.turns[frame]:
			off.y = maxf(off.y, (again.turns[frame][bone] as Quaternion).angle_to(idle.turns[frame][bone]))
	assert_lt(off.x, 1e-5, "the hips are where they were (m)")
	assert_lt(off.y, 2e-3, "every bone is turned as it was (rad)")


func test_what_cannot_be_joined_is_named() -> void:
	var takes: Dictionary = {"idle": ClipSeams.Clip.new(), "look": ClipSeams.Clip.new()}
	var mistakes: Dictionary = {
		"no take for 'jump'": {"jump": {"loop": true}},
		"\"to\" is 'wlak'": {"idle": {"loop": true}, "look": {"from": "idle", "to": "wlak"}},
		"\"from\" is 'look'": {"idle": {"from": "look"}, "look": {"start": 1.0}},
		"\"take\" 'lokk'": {"idle": {"loop": true, "take": "lokk"}},
	}
	for said in mistakes:
		assert_string_contains(ClipSeams.chain(takes, mistakes[said], _rig)["error"], said)
