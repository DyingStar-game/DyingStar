extends GutTest
## The hands on what is carried or worked (BodyHands): a crate held by its sides, or from under when it is too wide; the palm
## where it is told, facing as told; the clip's arms again once let go; the hands of a seated body on its thighs, not in them; and
## the event that says where a hand goes.

const DT: float = 1.0 / 60.0
## What people hold or touch, as BodyRigs says it to the rig (body's frame): [hand, at, palm, fingers, curl].
const HELD: Dictionary = {
	"a crate's side": [0, Vector3(-0.2, 1.05, -0.36), Vector3.RIGHT, Vector3(0.0, -0.3, -1.0), 0.12],
	"a battery's side": [1, Vector3(0.11, 1.1, -0.3), Vector3.LEFT, Vector3(0.0, -0.3, -1.0), 0.12],
	"a drill's front handle": [0, Vector3(0.12, 1.35, -0.49), Vector3.DOWN, Vector3.FORWARD, 0.85],
	"a drill's rear grip": [1, Vector3(0.14, 1.155, -0.18), Vector3.LEFT, Vector3.FORWARD, 0.85],
	"a door's handle": [1, Vector3(0.28, 1.13, -0.4), Vector3(-0.6, -0.8, 0.0), Vector3(0.1, 0.1, -1.0), 0.25],
}

var _puppet: Node3D
var _skeleton: Skeleton3D
var _rig: BodyHands


func before_each() -> void:
	_puppet = (load("res://scenes/_universe/characters/humanoids/human_puppet.tscn") as PackedScene).instantiate()
	_puppet.basis = Basis(Vector3.UP, PI)  # as player.tscn has it: the body looks along its -Z
	add_child_autofree(_puppet)
	var anim: AnimationPlayer = _puppet.get_node("AnimationPlayer")
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	anim.play("ds_idle")
	anim.advance(0.5)
	_skeleton = _puppet.find_children("*", "Skeleton3D", true, false)[0]
	_rig = BodyHands.attach(_skeleton)


## The body's frame to the skeleton's.
func _to_skeleton() -> Transform3D:
	return (_puppet.transform * LocalFrame.of(_skeleton, _puppet)).affine_inverse()


## Hold [param holds] (BodyHands.on_a_crate's, the body's frame) for [param seconds].
func _hold(holds: Array, seconds: float) -> void:
	var to: Transform3D = _to_skeleton()
	for frame in int(seconds / DT):
		for side in 2:
			if holds.is_empty() or holds[side].is_empty():
				_rig.let_go(side)
			else:
				var h: Array = holds[side]
				_rig.hold(side, to * (h[0] as Vector3), to.basis * (h[1] as Vector3), to.basis * (h[2] as Vector3), h[3], BodyHands.grip_of(h))
		_rig.drive(DT)


## Where the palm of hand [param side] is, and where it faces, in the body's frame.
func _palm(side: int) -> Array:
	var arm: HandsOnWheel.Arm = _rig._arms[side]
	var hand: Transform3D = _skeleton.get_bone_global_pose(arm.hand)
	var turn: Basis = hand.basis.orthonormalized()
	var at: Vector3 = hand.origin + turn * arm.reach * arm.knuckles * BodyHands.PALM_AT + turn * arm.palm * BodyHands.PALM_M
	var to_body: Transform3D = _to_skeleton().affine_inverse()
	return [to_body * at, to_body.basis * (turn * arm.palm), to_body.basis * (turn * arm.reach)]


func test_a_crate_is_held_by_its_sides() -> void:
	var holds: Array = BodyHands.on_a_crate(Vector3(0.0, 1.1, -0.36), Vector3(0.2, 0.15, 0.15))
	assert_almost_eq((holds[0][0] as Vector3).x, -0.2, 0.001, "the left hand on its left side")
	assert_almost_eq((holds[1][0] as Vector3).x, 0.2, 0.001)
	assert_eq(holds[0][1], Vector3.RIGHT, "the palms face each other")
	assert_eq(holds[1][1], Vector3.LEFT)
	assert_lt((holds[0][0] as Vector3).y, 1.1, "a little under its middle")
	_hold(holds, 0.5)
	_rig._process_modification_with_delta(DT)
	for side in 2:
		var palm: Array = _palm(side)
		assert_lt((palm[0] as Vector3).distance_to(holds[side][0]), 0.01, "hand %d on the crate" % side)
		assert_lt(rad_to_deg((palm[1] as Vector3).angle_to(holds[side][1])), 8.0, "its palm against it")
		var elbow: Vector3 = _to_skeleton().affine_inverse() * _skeleton.get_bone_global_pose(_rig._arms[side].lower).origin
		assert_lt(elbow.y, 1.3, "the elbow hangs under the shoulder")
		assert_gt(absf(elbow.x), 0.16, "beside the body, not in it")


## The three joints of finger [param f] (0 the index) of hand [param side], knuckle out, and its tip: the body's frame.
func _finger(side: int, f: int) -> PackedVector3Array:
	var chain: Array = _rig._arms[side].fingers[f]
	var hand: Transform3D = _to_skeleton().affine_inverse() * _skeleton.get_bone_global_pose(_rig._arms[side].hand).orthonormalized()
	var bones: PackedVector3Array = BodyHands._bones_of(_skeleton, chain)
	var out: PackedVector3Array = [hand * bones[0]]
	var turned := Basis.IDENTITY
	var rested := Basis.IDENTITY
	for j in 3:
		turned *= Basis(_skeleton.get_bone_pose_rotation(chain[j]))
		rested *= _skeleton.get_bone_rest(chain[j]).basis.orthonormalized()
		out.append(out[j] + hand.basis * turned * rested.inverse() * bones[j + 1])
	return out


# Was (2026-12-29): flat hands against its sides, the fingers ahead, whatever the clip; people who carry a box have them under it.
func test_a_crate_has_the_fingers_under_it() -> void:
	var half := Vector3(0.1977, 0.2057, 0.202)  # hauling_box.tscn, where it is carried
	var middle := Vector3(0.0, 1.2115, -0.301)
	var bottom: float = middle.y - half.y
	var holds: Array = BodyHands.on_a_crate(middle, half)
	for frame in 60:
		_hold(holds, DT * 1.5)
		_rig._process_modification_with_delta(DT)
	for side in 2:
		assert_eq(BodyHands.grip_of(holds[side]), BodyHands.Grip.EDGE)
		var palm: Array = _palm(side)
		assert_lt((palm[0] as Vector3).distance_to(holds[side][0]), 0.005, "the palm of hand %d is on the crate" % side)
		assert_lt(rad_to_deg((palm[1] as Vector3).angle_to(holds[side][1])), 3.0, "against its side")
		assert_between((palm[0] as Vector3).y - bottom, 0.0, 0.04, "at its bottom edge")
		var arm: HandsOnWheel.Arm = _rig._arms[side]
		var forearm: Vector3 = _skeleton.get_bone_global_pose(arm.hand).origin - _skeleton.get_bone_global_pose(arm.lower).origin
		var reach: Vector3 = _skeleton.get_bone_global_pose(arm.hand).basis.orthonormalized() * arm.reach
		assert_lt(rad_to_deg(forearm.angle_to(reach)), rad_to_deg(BodyHands.EDGE_WRIST) + 2.0, "its wrist bends no further than one does")
		for f in 4:
			var finger: PackedVector3Array = _finger(side, f)
			var said: String = "finger %d of hand %d" % [f, side]
			assert_true(finger[2].is_equal_approx(_to_skeleton().affine_inverse()
					* _skeleton.get_bone_global_pose(arm.fingers[f][2]).origin), "%s: the test measures the finger there is" % said)
			assert_lt(absf(finger[3].x), half.x - 0.01, "%s: its tip is under the crate" % said)
			assert_almost_eq(bottom - finger[3].y, BodyHands.FINGER_M, 0.003, "%s: against it" % said)
			for j in 3:
				for k in 11:
					var at: Vector3 = finger[j].lerp(finger[j + 1], k / 10.0)
					var off := Vector2(maxf(0.0, absf(at.x) - half.x), maxf(0.0, bottom - at.y))
					assert_gt(off.length(), BodyHands.FINGER_M - 0.003, "%s: it does not go through the crate (%d, %d)" % [said, j, k])


func test_what_is_not_a_crate_to_hold_by_its_edges() -> void:
	var middle := Vector3(0.0, 1.2, -0.3)
	assert_eq(BodyHands.grip_of(BodyHands.on_a_crate(middle, Vector3(0.2, 0.2, 0.2))[0]), BodyHands.Grip.EDGE)
	for other: Array in [["a rock", Vector3(0.2, 0.2, 0.2), false], ["a low crate", Vector3(0.2, 0.1, 0.2), true],
			["a tall one", Vector3(0.2, 0.3, 0.2), true], ["a wide one", Vector3(0.3, 0.2, 0.2), true],
			["a narrow one", Vector3(0.06, 0.2, 0.2), true]]:
		var held: Array = BodyHands.on_a_crate(middle, other[1], other[2])
		assert_eq(BodyHands.grip_of(held[0]), BodyHands.Grip.ROUND, "%s is held by its sides alone" % other[0])
		assert_almost_eq((held[0][0] as Vector3).x, -(other[1] as Vector3).x, 0.001)


## Whatever the height of its knuckle, a finger bends little by little, and stays out of the crate: under it, or on its side.
func test_a_finger_goes_round_an_edge_without_a_jump() -> void:
	var bones: PackedVector3Array = [Vector3.ZERO, Vector3.DOWN * 0.034, Vector3.DOWN * 0.027, Vector3.DOWN * 0.022]
	var before: Array[float] = []
	var most: float = 0.0
	for step in range(-60, 401):  # the knuckle a quarter of a millimetre higher over the edge each time, 2 cm away from the side
		var high: float = step * 0.00025
		bones[0] = Vector3(-0.02, high, 0.0)
		var bends: Array[float] = BodyHands.under_an_edge(bones, Vector3.BACK, Vector3.ZERO, Vector3.RIGHT, Vector3.DOWN)
		var reaches: float = 0.083 - high  # how far under the edge, straight
		var at: Vector3 = bones[0]
		var bent: float = 0.0
		for j in 3:
			bent += bends[j]
			var bone: Vector3 = bones[j + 1].rotated(Vector3.BACK, bent)
			var nearest: float = INF
			for k in 11:
				var there: Vector3 = at + bone * k / 10.0
				nearest = minf(nearest, Vector2(maxf(0.0, -there.x), maxf(0.0, -there.y)).length())
			if reaches < BodyHands.ROUND_IT_M.x or reaches > BodyHands.ROUND_IT_M.y:
				assert_gt(nearest, BodyHands.FINGER_M - 0.0025, "a knuckle at %.1f mm: bone %d is not in the crate" % [high * 1000.0, j])
			at += bone
			if not before.is_empty():
				most = maxf(most, rad_to_deg(absf(bends[j] - before[j])))
		before = bends
		if reaches > BodyHands.ROUND_IT_M.y:
			assert_gt(at.x, 0.0, "a knuckle at %.1f mm has its finger under the crate" % (high * 1000.0))
		elif reaches < BodyHands.ROUND_IT_M.x:
			assert_almost_eq(at.x, -BodyHands.FINGER_M, 0.0005, "one at %.1f mm has it on the side" % (high * 1000.0))
	assert_lt(most, 12.0, "none of its joints jumps, in degrees for a quarter of a millimetre")


func test_a_wide_crate_is_held_from_under() -> void:
	var half := Vector3(0.45, 0.2, 0.3)
	var middle: Vector3 = PlayerServer.carry_mount(Vector3(0.0, 1.271, -0.301), 1.617, 1.617, Basis.IDENTITY, Vector3.ZERO, half).origin
	var holds: Array = BodyHands.on_a_crate(middle, half)
	for side in 2:
		assert_eq(holds[side][1], Vector3.UP, "the palms up")
		assert_almost_eq((holds[side][0] as Vector3).y, middle.y - half.y, 0.001, "under it")
		assert_almost_eq(absf((holds[side][0] as Vector3).x), BodyHands.UNDER_HALF_M, 0.001, "within an arm's reach")
	_hold(holds, 0.5)
	_rig._process_modification_with_delta(DT)
	for side in 2:
		assert_lt((_palm(side)[0] as Vector3).distance_to(holds[side][0]), 0.01)


func test_an_arm_bends_as_arms_do() -> void:
	for what: String in HELD:
		var held: Array = HELD[what]
		var side: int = held[0]
		var holds: Array = [[], []]
		holds[side] = held.slice(1)
		_hold(holds, 0.5)
		_rig._process_modification_with_delta(DT)
		var arm: HandsOnWheel.Arm = _rig._arms[side]
		var rest: BodyHands.Rest = _rig._rests[side]
		var upper: Transform3D = _skeleton.get_bone_global_pose(arm.upper).orthonormalized()
		var lower: Transform3D = _skeleton.get_bone_global_pose(arm.lower).orthonormalized()
		var hand: Transform3D = _skeleton.get_bone_global_pose(arm.hand).orthonormalized()
		assert_lt((_palm(side)[0] as Vector3).distance_to(held[1]), 0.01, "the hand is on %s" % what)
		var wrist: float = rad_to_deg((lower.basis * rest.along).angle_to(hand.basis * arm.reach))
		assert_lt(wrist, 50.0, "the wrist on %s bends no further than one does" % what)
		# The elbow is a hinge: the crook of the forearm stays on the side it folds to, whatever the hand does.
		var hinge: Vector3 = (upper.basis * rest.down).cross(lower.basis * rest.along).normalized()
		var forearm: Basis = BodyHands._frame(hand.origin - lower.origin, hinge) * rest.lower
		var turned: float = rad_to_deg(absf(BodyHands._turn_of(forearm, lower.basis * rest.hand, rest)))
		assert_lt(turned, 60.0, "nor does the forearm turn further about itself on %s" % what)
		assert_lt(lower.origin.y, upper.origin.y, "the elbow hangs under its shoulder on %s" % what)
		_hold([], 1.0)


func test_an_elbow_goes_where_its_arm_is_most_at_ease() -> void:
	var to: Transform3D = _to_skeleton()
	for what: String in HELD:
		var held: Array = HELD[what]
		var side: int = held[0]
		var arm: HandsOnWheel.Arm = _rig._arms[side]
		var rest: BodyHands.Rest = _rig._rests[side]
		var out: float = 1.0 if side == 0 else -1.0
		var h := BodyHands.Hold.new()
		h.at = to * (held[1] as Vector3)
		h.palm = to.basis * (held[2] as Vector3)
		h.fingers = to.basis * (held[3] as Vector3)
		var turn: Basis = BodyHands._hand_of(h) * rest.to_bone
		var shoulder: Vector3 = _rig.shoulder(side)
		var wrist: Vector3 = BodyHands._wrist(rest, h, BodyHands._hand_of(h))
		# (What the arm falls short of, the back brings the shoulder nearer to.)
		shoulder = shoulder.move_toward(wrist, maxf(shoulder.distance_to(wrist) - arm.length * BodyHands.STRAIGHTEST, 0.0))
		var easiest: float = BodyHands.easiest_elbow(arm, rest, shoulder, wrist, turn, out, NAN)
		var before: float = easiest
		for k in 8:  # looked for again beside where it is, ten times a second
			before = easiest
			easiest = BodyHands.easiest_elbow(arm, rest, shoulder, wrist, turn, out, easiest)
		assert_almost_eq(easiest, before, deg_to_rad(2.0), "%s: it comes to a stop" % what)
		var least: float = BodyHands.strain(arm, rest, shoulder, wrist, turn, out, easiest)
		for k in range(-12, 13):
			assert_lte(least, BodyHands.strain(arm, rest, shoulder, wrist, turn, out, deg_to_rad(k * 10.0)) + 0.05,
					"%s: no elbow is much more at ease, %d degrees round" % [what, k * 10])
		var posed: Array[Basis] = BodyHands.arm_to(arm, rest, shoulder, wrist, turn, out, easiest)
		var there: Vector3 = shoulder + posed[0] * rest.down * arm.upper_length + posed[1] * rest.along * arm.lower_length
		assert_lt(there.distance_to(wrist), 0.002, "%s: and the wrist is where it was asked" % what)


# Was (2026-12-25): looked for all round the arm at its first hold only, an elbow went to the next things held from there, and stayed
# where the last one had left it more often than not.
func test_each_thing_held_has_its_own_elbow() -> void:
	for what: String in HELD:
		var side: int = HELD[what][0]
		var holds: Array = [[], []]
		holds[side] = HELD[what].slice(1)
		_rig.drop()
		_hold(holds, DT * 1.5)
		_rig._process_modification_with_delta(DT)
		var own: float = _rig._holds[side].elbow
		for other: String in HELD:
			if other == what or HELD[other][0] != side:
				continue
			for apart: bool in [true, false]:
				var before: Array = [[], []]
				before[side] = HELD[other].slice(1)
				_rig.drop()
				for frame in 30:
					_hold(before, DT * 1.5)
					_rig._process_modification_with_delta(DT)
				if apart:
					_hold([], 1.0)
				for frame in (1 if apart else 60):
					_hold(holds, DT * 1.5)
					_rig._process_modification_with_delta(DT)
				assert_almost_eq(rad_to_deg(_rig._holds[side].elbow), rad_to_deg(own), 6.0,
						"%s after %s, %s" % [what, other, "the hand free between" if apart else "straight from it"])


func test_a_hand_let_go_is_the_clip_s_again() -> void:
	var before: Array = range(_skeleton.get_bone_count()).map(
			func(b: int) -> Quaternion: return _skeleton.get_bone_pose_rotation(b))
	assert_false(_rig.active, "nothing held: nothing to do")
	_hold(BodyHands.on_a_crate(Vector3(0.0, 1.1, -0.36), Vector3(0.2, 0.15, 0.15)), 0.5)
	assert_true(_rig.active)
	_hold([], 0.1)
	assert_true(_rig.active, "on its way back")
	_hold([], 0.4)
	assert_false(_rig.active)
	for b in _skeleton.get_bone_count():
		assert_true(before[b].is_equal_approx(_skeleton.get_bone_pose_rotation(b)), _skeleton.get_bone_name(b))


func test_one_hand_alone_leaves_the_other_to_the_clip() -> void:
	var handle := Vector3(0.22, 1.2, -0.38)
	var left: int = _skeleton.find_bone("LeftHand")
	var was: Transform3D = _skeleton.get_bone_global_pose(left)
	_hold([[], [handle, Vector3.FORWARD, Vector3(-0.4, 0.85, -0.3), 0.3]], 0.5)
	_rig._process_modification_with_delta(DT)
	assert_true(was.is_equal_approx(_skeleton.get_bone_global_pose(left)))
	assert_lt((_palm(1)[0] as Vector3).distance_to(handle), 0.01, "the right one at the handle")


## Where the tip of the index of hand [param side] is, in the body's frame: past its last joint.
func _tip(side: int) -> Vector3:
	var index: Array = _rig._arms[side].fingers[0]
	var last: Vector3 = _skeleton.get_bone_global_pose(index[2]).origin
	return _to_skeleton().affine_inverse() * (last + (last - _skeleton.get_bone_global_pose(index[1]).origin) * BodyHands.LAST_PHALANX)


## Hand [param side] pointing at [param point] (the body's frame), as BodyRigs has it touch what is worked.
static func _pointing(point: Vector3, side: int) -> Array:
	return [point, Vector3(-0.6 if side == 1 else 0.6, -0.8, 0.0), Vector3(0.0, -0.15, -1.0), 0.55, BodyHands.Grip.POINTS]


func test_an_index_that_points_has_its_tip_there() -> void:
	for at: Array in [[1, Vector3(0.28, 1.2, -0.5)], [1, Vector3(0.05, 1.45, -0.45)], [0, Vector3(-0.3, 1.0, -0.45)]]:
		var side: int = at[0]
		var point: Vector3 = at[1]
		var held: Array = [[], []]
		held[side] = _pointing(point, side)
		_hold(held, 0.5)
		_rig._process_modification_with_delta(DT)
		assert_lt(_tip(side).distance_to(point), 0.01, "its tip is on it")
		var arm: HandsOnWheel.Arm = _rig._arms[side]
		var bent: Array[float] = []
		for finger: Array in [arm.fingers[0], arm.fingers[2]]:
			var ways: Array[Vector3] = []
			for j in 2:
				ways.append(_skeleton.get_bone_global_pose(finger[j + 1]).origin - _skeleton.get_bone_global_pose(finger[j]).origin)
			bent.append(rad_to_deg(ways[0].angle_to(ways[1])))
		assert_lt(bent[0], 25.0, "the index is straight")
		assert_gt(bent[1], 35.0, "the others half closed")
		_hold([], 1.0)


func test_a_hand_goes_from_one_hold_to_the_next() -> void:
	var crate: Array = BodyHands.on_a_crate(Vector3(0.0, 1.1, -0.36), Vector3(0.2, 0.15, 0.15))
	var button := Vector3(0.4, 1.4, -0.45)
	_hold(crate, 0.5)
	_rig._process_modification_with_delta(DT)
	var hand: int = _rig._arms[1].hand
	var was: Vector3 = _skeleton.get_bone_global_pose(hand).origin
	var gone: float = 0.0
	for holds: Array in [[crate[0], _pointing(button, 1)], crate]:
		for frame in 24:
			_hold(holds, DT * 1.5)
			_rig._process_modification_with_delta(DT)
			var now: Vector3 = _skeleton.get_bone_global_pose(hand).origin
			assert_lt(now.distance_to(was), 0.05, "it does not jump there")
			gone = maxf(gone, now.distance_to(was))
			was = now
		if holds != crate:
			assert_lt(_tip(1).distance_to(button), 0.01, "from the crate to the button")
	assert_gt(gone, 0.01)
	assert_lt((_palm(1)[0] as Vector3).distance_to(crate[1][0]), 0.01, "and back")


func test_the_back_gives_what_an_arm_lacks() -> void:
	var pivot := Vector3(0.0, 1.2, 0.0)
	var shoulders: Array[Vector3] = [Vector3(-0.18, 1.42, 0.0)]
	var reaches: Array[float] = [0.5]
	var across: Vector3 = Vector3.UP.cross(Vector3.BACK)
	var near: Array[Vector3] = [Vector3(-0.18, 1.3, 0.45)]
	assert_eq(BodyHands.back_needed(pivot, across, 0.3, shoulders, near, reaches), 0.0, "within reach: the back stays")
	var away: Array[Vector3] = [Vector3(-0.18, 1.2, 0.52)]
	var bend: float = BodyHands.back_needed(pivot, across, 0.3, shoulders, away, reaches)
	assert_between(bend, 0.05, 0.95, "a little too far: part of what it can")
	var back := Basis(across, BodyHands.LEAN_MOST * bend) * Basis(Vector3.UP, 0.3 * bend)
	assert_almost_eq((pivot + back * (shoulders[0] - pivot)).distance_to(away[0]), 0.5, 0.003, "and no more than it takes")
	var lost: Array[Vector3] = [Vector3(-0.18, 1.2, 1.5)]
	assert_eq(BodyHands.back_needed(pivot, across, 0.3, shoulders, lost, reaches), 1.0, "out of reach: all of it")


# Was (2026-12-29): all of its turn, 30 degrees, for a hand half a millimetre short, when that took the other hand further away.
func test_the_back_does_not_take_a_hand_away_for_the_other() -> void:
	var pivot := Vector3(0.0, 1.2, 0.0)
	var shoulders: Array[Vector3] = [Vector3(-0.17, 1.45, 0.0), Vector3(0.17, 1.45, 0.0)]
	var wrists: Array[Vector3] = [Vector3(-0.22, 1.07, -0.25), Vector3(0.22, 1.07, -0.25)]
	var far: float = shoulders[0].distance_to(wrists[0])
	var before: float = 0.0
	for tenths in range(0, 120):  # the right hand falls short by a tenth of a millimetre more each time, the left has 5 mm to spare
		var reaches: Array[float] = [far + 0.005, far - tenths * 0.0001]
		var bend: float = BodyHands.back_needed(pivot, Vector3.ZERO, BodyHands.TURN_MOST, shoulders, wrists, reaches)
		assert_lt(absf(bend - before), 0.1, "%.1f mm short: the back turns little by little" % (tenths * 0.1))
		before = bend
		var back := Basis(Vector3.UP, BodyHands.TURN_MOST * bend)
		var left: float = (pivot + back * (shoulders[0] - pivot)).distance_to(wrists[0]) - reaches[0]
		var right: float = (pivot + back * (shoulders[1] - pivot)).distance_to(wrists[1]) - reaches[1]
		assert_lt(left, maxf(0.001, right + 0.001), "nor does the other hand fall shorter for it")


func test_a_hand_that_falls_short_brings_its_shoulder() -> void:
	var handle := Vector3(0.2, 1.15, -0.62)
	var head: int = _skeleton.find_bone("Head")
	var looked: Basis = _skeleton.get_bone_global_pose(head).basis
	_hold([[], [handle, Vector3.FORWARD, Vector3(-0.4, 0.85, -0.3), 0.3]], 0.5)
	assert_gt((_to_skeleton() * handle).distance_to(_rig.shoulder(1)), _rig._arms[1].length, "further than the arm alone goes")
	_rig._process_modification_with_delta(DT)
	assert_lt((_palm(1)[0] as Vector3).distance_to(handle), 0.02, "the hand is there all the same")
	assert_true(looked.is_equal_approx(_skeleton.get_bone_global_pose(head).basis), "and the head looks where it did")


func test_the_reach_event_says_where_the_hand_goes() -> void:
	var said: String = BodyHands.reach_action(12, Vector3(0.25, 1.234, -0.5))
	assert_true(said.begins_with("emote:interact:12:"), "with the body's own gesture")
	assert_almost_eq(BodyHands.parse_reach(said), Vector3(0.25, 1.234, -0.5), Vector3.ONE * 0.001)
	assert_ne(said, BodyHands.reach_action(13, Vector3(0.25, 1.234, -0.5)), "each is a new value")
	assert_null(BodyHands.parse_reach(BodyHands.reach_action(3, null)), "no point known: the gesture alone")
	assert_null(BodyHands.parse_reach("emote:wave:3"))
	assert_null(BodyHands.parse_reach("tap:1:0.1:0.2:0.3"))


## Seated in [param clip] for [param seconds], the hands free: the rig works over each frame of the clip, as in the game.
func _sit(clip: StringName, seconds: float) -> void:
	var anim: AnimationPlayer = _puppet.get_node("AnimationPlayer")
	anim.play(clip)
	_rig.on_lap = true
	for frame in int(seconds / DT):
		anim.advance(DT)
		_rig.drive(DT)
		_rig._process_modification_with_delta(DT)


## Over the thigh of leg [param side], in the skeleton's space: how far (m) the palm of that hand is from the top of it (negative
## inside), and how far along it (0 the hip .. 1 the knee).
func _over_thigh(side: int) -> Vector2:
	var hip: Vector3 = _skeleton.get_bone_global_pose(_rig._legs[side][0]).origin
	var knee: Vector3 = _skeleton.get_bone_global_pose(_rig._legs[side][1]).origin
	var at: Vector3 = _to_skeleton() * (_palm(side)[0] as Vector3) - hip
	var share: float = at.dot((knee - hip).normalized()) / hip.distance_to(knee)
	return Vector2(at.dot(Vector3.UP.slide((knee - hip).normalized()).normalized()) - BodyHands.thickness_at(_rig._lap, share), share)


func test_a_seated_body_lays_its_hands_on_its_thighs() -> void:
	var anim: AnimationPlayer = _puppet.get_node("AnimationPlayer")
	for clip: StringName in [&"Sitting_Idle", &"Sitting_Idle02", &"Sitting_Nodding"]:
		anim.play(clip)
		anim.advance(0.5)
		for side in 2:
			assert_lt(_over_thigh(side).x, -0.005, "%s alone has hand %d in the leg" % [clip, side])
		_rig.drop()
		_sit(clip, 1.0)
		for side in 2:
			var over: Vector2 = _over_thigh(side)
			assert_almost_eq(over.x, 0.0, 0.008, "%s: hand %d on the thigh" % [clip, side])
			assert_between(over.y, BodyHands.LAP_NEAREST.x - 0.03, BodyHands.LAP_FARTHEST, "%s: short of the knee" % clip)
			var palm: Array = _palm(side)
			assert_lt(rad_to_deg((palm[1] as Vector3).angle_to(Vector3.DOWN)), 25.0, "%s: its palm on it" % clip)
			assert_gt((palm[2] as Vector3).dot(Vector3.FORWARD), 0.5, "%s: the fingers towards the knee" % clip)


func test_a_hand_the_clip_has_in_the_air_stays_there() -> void:
	_sit(&"Sitting_Talking", 1.0)
	for side in 2:
		assert_eq(_rig._holds[side].weight, 0.0, "hand %d talks" % side)
	_rig.on_lap = false
	_rig.drive(DT)
	assert_false(_rig.active, "standing up, there is nothing left to do")


func test_a_body_that_stands_up_has_its_hands_back() -> void:
	_sit(&"Sitting_Idle", 1.0)
	assert_eq(_rig._holds[0].weight, 1.0)
	assert_eq(_rig._holds[1].weight, 1.0)
	_rig.on_lap = false
	var anim: AnimationPlayer = _puppet.get_node("AnimationPlayer")
	var index: int = _rig._arms[1].fingers[3][0]
	var before := Quaternion.IDENTITY
	for frame in 40:
		anim.advance(DT)
		_rig.drive(DT)
		_rig._process_modification_with_delta(DT)
		var now: Quaternion = _skeleton.get_bone_pose_rotation(index)
		if frame > 0:
			assert_lt(rad_to_deg(now.angle_to(before)), 4.0, "its fingers never jump")
		before = now
	assert_false(_rig.active, "both are the clip's again")


func test_what_a_hand_does_comes_before_the_thigh() -> void:
	_sit(&"Sitting_Idle", 0.5)
	var anim: AnimationPlayer = _puppet.get_node("AnimationPlayer")
	var to: Transform3D = _to_skeleton()
	var button := Vector3(0.2, 1.0, -0.4)
	for frame in 40:
		anim.advance(DT)
		_rig.hold(1, to * button, to.basis * Vector3.DOWN, to.basis * Vector3.FORWARD, 0.5, BodyHands.Grip.POINTS)
		_rig.drive(DT)
		_rig._process_modification_with_delta(DT)
	assert_lt(_tip(1).distance_to(button), 0.01, "the right hand on the button")
	assert_almost_eq(_over_thigh(0).x, 0.0, 0.008, "the left one stays on the thigh")
	_rig.let_go(1)
	_sit(&"Sitting_Idle", 1.2)
	assert_almost_eq(_over_thigh(1).x, 0.0, 0.008, "and the other comes back to its own")


func test_the_place_on_a_thigh() -> void:
	var lap := PackedVector2Array([Vector2(0.4, 0.11), Vector2(0.7, 0.09)])
	assert_almost_eq(BodyHands.thickness_at(lap, 0.2), 0.11, 1e-6, "as at the first measure before it")
	assert_almost_eq(BodyHands.thickness_at(lap, 0.55), 0.1, 1e-6)
	assert_almost_eq(BodyHands.thickness_at(lap, 0.9), 0.09, 1e-6, "and as at the last past it")
	var knee := Vector3(0.0, 0.0, 0.45)
	var inside: Array = BodyHands.on_a_thigh(Vector3.ZERO, knee, lap, Vector3(0.05, 0.04, 0.2), Vector3.BACK, 0.6)
	assert_almost_eq((inside[0] as Vector3).z, 0.6 * 0.45, 1e-5, "no nearer to the hip than it may")
	assert_almost_eq((inside[0] as Vector3).y, BodyHands.thickness_at(lap, 0.6) - BodyHands.LAP_PRESS_M, 0.001, "on top of it")
	assert_lt(absf((inside[0] as Vector3).x), 0.01, "about the middle")
	assert_lt(float(inside[3]), 0.0, "and the clip had it inside")
	var above: Array = BodyHands.on_a_thigh(Vector3.ZERO, knee, lap, Vector3(0.0, 0.3, 0.3), Vector3.BACK, 0.6)
	assert_gt(float(above[3]), BodyHands.LAP_TAKES_M.y, "a hand in the air is over it")
	var across: Array = BodyHands.on_a_thigh(Vector3.ZERO, knee, lap, Vector3(0.0, 0.04, 0.3), Vector3.RIGHT, 0.6)
	assert_almost_eq((across[2] as Vector3).angle_to(Vector3.BACK), BodyHands.LAP_INWARD, 0.06, "the fingers turn little inward")


func test_a_flat_hand_has_its_thumb_beside_it() -> void:
	var arm: HandsOnWheel.Arm = _rig._arms[0]
	var tip: int = _skeleton.find_bone("LeftThumbDistal")
	var hand: Transform3D = _skeleton.get_bone_global_rest(arm.hand)
	var at_rest: float = (_skeleton.get_bone_global_rest(tip).origin - hand.origin).dot(hand.basis.orthonormalized() * arm.palm)
	for curl: float in [0.1, 0.85]:
		_hold([[Vector3(-0.2, 1.05, -0.36), Vector3.RIGHT, Vector3(0.0, -0.3, -1.0), curl], []], 1.0)
		_rig._process_modification_with_delta(DT)
		hand = _skeleton.get_bone_global_pose(arm.hand)
		var out: float = (_skeleton.get_bone_global_pose(tip).origin - hand.origin).dot(hand.basis.orthonormalized() * arm.palm)
		if curl < BodyHands.FLAT_CURL:
			assert_lt(out, at_rest - 0.02, "against a crate, not in it (m out of the palm)")
		else:
			assert_eq(_rig._holds[0].thumb, 0.0, "round a handle it is the clip's")
		_rig.drop()
		(_puppet.get_node("AnimationPlayer") as AnimationPlayer).advance(DT)
