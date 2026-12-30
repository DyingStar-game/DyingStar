extends GutTest
## A crate taken off the ground, or laid on it, with the whole body (crate_gesture.gd), as each client shows it: it lies there until the
## hands are on it, goes with them, and ends exactly where the server has it, whatever the player does meanwhile and in whatever order
## the server's words arrive.

const CrateGesture := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")
const FILE := "res://assets/_universe/characters/humanoids/animations/%s.res"
const CLIPS := {CrateGesture.LIFT: &"ds_lift_box_floor", CrateGesture.PLACE: &"ds_place_box_floor"}
const DT: float = 1.0 / 60.0
const SIZE := Vector3(0.4, 0.4, 0.4)
const HALF: float = 0.2
## Where the server has it when it is carried, and where it lies, right where the hands take it (the body's frame).
const ARMS := Vector3(0.0, 1.2, -0.3)
## How high the clip has the wrists on a crate on the ground, and with one in the arms (m).
const LOW := 0.13
const HIGH := 1.1
const AT_THE_FEET := Vector3(0.0, HALF, -0.5)


## What the gesture asks of a Player.
class Body:
	extends Node3D
	var datapad_raised: bool = false


class Crate:
	extends RigidBody3D
	var picked_up: int = 0

	func on_carry_changed(carried: bool) -> void:
		picked_up += int(carried)


var _ground: Node3D
var _body: Body
var _crate: Crate
var _sync: PropSync
var _anim: AnimationPlayer
var _skeleton: Skeleton3D
var _gesture: CrateGesture
var _clip: StringName
var _time: float
var _speed: float  # the body's (m/s)
var _fastest: float  # of the crate over the ground (m/s), but for the body's own steps


func before_each() -> void:
	_ground = Node3D.new()
	add_child_autofree(_ground)
	_body = Body.new()
	_ground.add_child(_body)
	_body.transform = Transform3D(Basis(Vector3.UP, 0.7), Vector3(3.0, 0.5, -2.0))
	_anim = autofree(AnimationPlayer.new())
	var clips := AnimationLibrary.new()
	for clip: StringName in CLIPS.values():
		clips.add_animation(clip, load(FILE % clip))
	_anim.add_animation_library(&"", clips)
	_crate = Crate.new()
	_crate.freeze = true
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = SIZE
	_crate.add_child(shape)
	_sync = PropSync.new()
	_sync.name = "PropSync"
	_crate.add_child(_sync)
	_ground.add_child(_crate)
	_skeleton = Skeleton3D.new()
	_skeleton.add_bone("LeftHand")
	_skeleton.add_bone("RightHand")
	_body.add_child(_skeleton)
	_gesture = CrateGesture.new(_body, _anim, _skeleton, CLIPS[CrateGesture.LIFT], CLIPS[CrateGesture.PLACE])
	_clip = &""
	_time = 0.0
	_speed = 0.0
	_fastest = 0.0


## Where the server says the crate is, in its parent's frame: what PropSync keeps of it.
func _server_has_it_at(pose: Transform3D) -> void:
	_sync._ride_local_pos = pose.origin
	_sync._ride_local_rot = pose.basis.get_euler()


func _lies(at: Vector3 = AT_THE_FEET, turn: float = 0.0) -> void:
	_crate.transform = _body.transform * Transform3D(Basis(Vector3.UP, turn), at)
	_server_has_it_at(_crate.transform)


## The server puts it in the arms, as PropSync.client_parent_change learns it; whether it is to be heard later.
func _taken(held := Basis.IDENTITY) -> bool:
	_crate.reparent(_body)
	var later: bool = _gesture.taken(_sync)
	_server_has_it_at(Transform3D(held, ARMS))
	return later


func _is_carried() -> void:
	_crate.reparent(_body)
	_crate.transform = Transform3D(Basis.IDENTITY, ARMS)
	_server_has_it_at(_crate.transform)


func _laid(at: Vector3 = AT_THE_FEET, turn: float = 0.0) -> void:
	var held: Transform3D = _crate.transform
	_crate.reparent(_ground)
	_gesture.left(_sync, held)
	_server_has_it_at(_body.transform * Transform3D(Basis(Vector3.UP, turn), at))


## That many seconds go by, as CharacterAnimator has them, [param each] called after each frame.
## The clip has the wrists that high (m).
func _hands_at(height: float) -> void:
	for bone in 2:
		_skeleton.set_bone_pose_position(bone, Vector3(0.2 - 0.4 * bone, height, -0.35))


func _live(seconds: float, each := Callable()) -> void:
	for frame in roundi(seconds / DT):
		var was: Vector3 = _crate.global_position
		_clip = _gesture.update(DT, _speed)
		if _gesture.starts_at() >= 0.0:
			_time = _gesture.starts_at()
		elif _clip != &"":
			_time += DT
		_gesture.follow(_time)
		_fastest = maxf(_fastest, _crate.global_position.distance_to(was) / DT)
		if each.is_valid():
			each.call()


func _clip_of(kind: StringName) -> Animation:
	return _anim.get_animation(CLIPS[kind])


## Nothing is left of the gesture, and the crate is where the server has it once PropSync has it back.
func _assert_over(what: String) -> void:
	assert_eq(_gesture._phase, CrateGesture.Phase.NONE, what)
	await wait_process_frames(4)
	assert_almost_eq(_crate.position, _sync._ride_local_pos, Vector3.ONE * 1.0e-4, "%s: where the server has it" % what)
	assert_almost_eq(_crate.basis.get_rotation_quaternion().angle_to(Quaternion.from_euler(_sync._ride_local_rot)), 0.0, 0.002, what)


func test_the_clips_say_what_the_server_and_the_crate_need() -> void:
	for kind: StringName in CLIPS:
		var clip: Animation = _clip_of(kind)
		var times := Vector3(clip.get_marker_time(CrateGesture.START), clip.get_marker_time(CrateGesture.HANDS),
				clip.get_marker_time(CrateGesture.END))
		assert_almost_eq(times.z - times.x, float(CrateGesture.LASTS[kind]), 0.06, "%s: the server watches it as long as it lasts" % kind)
		var path: PackedVector2Array = clip.get_meta(CrateGesture.PATH)
		var up: bool = kind == CrateGesture.LIFT
		assert_eq(CrateGesture.share_at(path, times, times.y, up), Vector2.ZERO, "%s: on the ground with the hands" % kind)
		assert_almost_eq(CrateGesture.share_at(path, times, times.z if up else times.x, up), Vector2.ONE, Vector2.ONE * 0.001, "in the arms")
		var was: Vector2 = CrateGesture.share_at(path, times, times.x, up)
		var time: float = times.x
		while time < times.z:
			time += DT
			var share: Vector2 = CrateGesture.share_at(path, times, time, up)
			assert_lt(share.distance_to(was), 0.08, "%s at %.2f s: no jump" % [kind, time])
			was = share


func test_what_is_taken_with_the_whole_body() -> void:
	var box := func(at: Vector3, size := SIZE) -> AABB: return AABB(at - size * 0.5, size)
	assert_almost_eq(CrateGesture.way_to(box.call(AT_THE_FEET)), Vector3.ZERO, Vector3.ONE * 0.001, "right there")
	assert_almost_eq(CrateGesture.way_to(box.call(Vector3(-0.2, HALF, -0.9))), Vector3(-0.2, 0.0, -0.4), Vector3.ONE * 0.001, "a step to it")
	for refused: Array in [
		["on a shelf", box.call(Vector3(0.0, 0.8, -0.5))], ["behind", box.call(Vector3(0.0, HALF, 0.5))],
		["too far", box.call(Vector3(0.0, HALF, -1.6))], ["on one side", box.call(Vector3(1.0, HALF, -0.5))],
		["a ration", box.call(Vector3(0.0, 0.05, -0.5), Vector3(0.1, 0.1, 0.1))],
		["a pallet", box.call(Vector3(0.0, 0.1, -0.8), Vector3(1.2, 0.2, 1.0))]]:
		assert_eq(CrateGesture.way_to(refused[1]), Vector3.INF, refused[0])


func test_a_crate_is_turned_by_the_least_that_has_it_square() -> void:
	for turn: Array in [[0.0, 0.0], [20.0, 0.0], [50.0, 90.0], [-100.0, -90.0], [170.0, 180.0]]:
		var square: Basis = CrateGesture.squared(Basis(Vector3.UP, deg_to_rad(turn[0])), true)
		assert_true(square.is_equal_approx(Basis(Vector3.UP, deg_to_rad(turn[1]))), "%s degrees" % turn[0])
	var rock := Basis(Vector3(1.0, 2.0, 0.5).normalized(), 1.1)
	assert_true(CrateGesture.squared(rock, false).is_equal_approx(rock), "a rock has no face to turn")
	var on_its_side: Basis = Basis(Vector3.UP, 0.3) * Basis(Vector3.BACK, PI * 0.5)
	assert_true(CrateGesture.squared(on_its_side, true).is_equal_approx(Basis(Vector3.BACK, PI * 0.5)), "one on its side stays on it")


func test_it_lies_there_until_the_hands_take_it() -> void:
	_lies()
	var lay: Vector3 = _crate.global_position
	var hands: float = _clip_of(CrateGesture.LIFT).get_marker_time(CrateGesture.HANDS)
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	assert_true(_taken(), "its pick-up is heard once it is up")
	_live(CrateGesture.LASTS[CrateGesture.LIFT] + 0.1, func() -> void:
		if _time <= hands:
			assert_almost_eq(_crate.global_position, lay, Vector3.ONE * 1.0e-4, "at %.2f s" % _time)
			assert_eq(_crate.picked_up, 0)
		elif _clip != &"":
			assert_eq(_clip, CLIPS[CrateGesture.LIFT]))
	_live(CrateGesture.JOIN_S + 0.05)
	assert_eq(_crate.picked_up, 1, "heard once")
	assert_lt(_fastest, 2.5, "it goes up with the hands")
	await _assert_over("in the arms")


func test_it_is_laid_from_the_arms() -> void:
	_is_carried()
	var clip: Animation = _clip_of(CrateGesture.PLACE)
	_gesture.begin(CrateGesture.word(CrateGesture.PLACE, 0.0, 1))
	_laid()
	assert_almost_eq(_crate.global_position, _body.to_global(ARMS), Vector3.ONE * 1.0e-4, "still in the arms")
	assert_true(_gesture.carries(false), "and the arms still up")
	var there: Vector3 = _body.to_global(AT_THE_FEET)
	_live(CrateGesture.LASTS[CrateGesture.PLACE] + 0.1, func() -> void:
		if _clip != &"" and _time < clip.get_marker_time(CrateGesture.HANDS) - 0.3:
			assert_gt(_crate.global_position.y, there.y + 0.02, "in the hands at %.2f s" % _time)
		elif _time > clip.get_marker_time(CrateGesture.HANDS) + DT:
			assert_almost_eq(_crate.global_position, there, Vector3.ONE * 1.0e-3, "laid at %.2f s" % _time))
	_live(CrateGesture.JOIN_S + 0.05)
	assert_lt(_fastest, 2.5)
	assert_eq(_crate.picked_up, 0)
	await _assert_over("on the ground")


func test_on_the_way_to_it_the_crate_stays_where_it_is_seen() -> void:
	_lies(AT_THE_FEET + Vector3.FORWARD * 0.4)
	var lay: Vector3 = _crate.global_position
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.4, 1))
	_taken()
	var walk := func() -> void:
		_body.position -= _body.basis.z * DT  # moved after the clip has posed it: PlayerClient has it so
		_gesture.moved()
	_live(0.35, func() -> void:
		walk.call()
		assert_true(_gesture.walks())
		assert_almost_eq(_crate.global_position, lay, Vector3.ONE * 1.0e-4, "on the ground"))
	_gesture.drop()
	_is_carried()
	_gesture.begin(CrateGesture.word(CrateGesture.PLACE, 0.4, 2))
	_laid(AT_THE_FEET + Vector3.FORWARD * 0.4)
	_live(0.35, func() -> void:
		walk.call()
		assert_almost_eq(_body.to_local(_crate.global_position), ARMS, Vector3.ONE * 1.0e-4, "in the arms"))


func test_the_crate_comes_before_the_word_or_after() -> void:
	_lies()
	_taken()
	_live(0.1)
	assert_eq(_gesture._phase, CrateGesture.Phase.WALK, "kept there: the word may be on its way")
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_live(DT)
	assert_eq(_clip, CLIPS[CrateGesture.LIFT])
	_gesture.drop()
	_crate.reparent(_ground)
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 2))
	_live(0.4)
	assert_eq(_clip, CLIPS[CrateGesture.LIFT], "the body goes for it")
	assert_true(_taken())
	_live(0.2)
	assert_eq(_clip, CLIPS[CrateGesture.LIFT], "and has it")
	assert_almost_eq(_crate.global_position, _body.to_global(AT_THE_FEET), Vector3.ONE * 1.0e-4)


func test_without_a_word_it_goes_at_once() -> void:
	for word_first: bool in [true, false]:
		_lies()
		if word_first:
			_gesture.answered()
		assert_true(_taken())
		if not word_first:
			_gesture.answered()
		assert_eq(_gesture._phase, CrateGesture.Phase.JOIN, "taken by one who walks: no gesture")
		_live(CrateGesture.JOIN_S + DT)
		assert_eq(_clip, &"")
		await _assert_over("in the arms")
		if word_first:
			_gesture.answered()
		_laid(Vector3(0.0, 0.8, -0.6))
		if not word_first:
			_gesture.answered()
		_live(CrateGesture.JOIN_S + DT)
		await _assert_over("on a shelf")


func test_a_word_that_comes_too_late_is_nothing_any_more() -> void:
	_lies()
	_taken()
	_live(CrateGesture.WORD_S + CrateGesture.JOIN_S + 0.1)
	await _assert_over("in the arms without it")
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_live(0.1)
	assert_eq(_clip, &"", "the body does not bend for a crate it holds")
	_laid()
	_gesture.begin(CrateGesture.word(CrateGesture.PLACE, 0.0, 2))
	_live(0.1)
	assert_eq(_clip, CLIPS[CrateGesture.PLACE], "the next one is listened to")


func test_anything_else_they_do_sends_it_where_the_server_has_it() -> void:
	for kind: StringName in CLIPS:
		for after: float in [0.1, 1.0, 2.9]:
			var what: String = "%s after %.1f s" % [kind, after]
			if kind == CrateGesture.LIFT:
				_crate.reparent(_ground)
				_lies()
			else:
				_is_carried()
			_gesture.begin(CrateGesture.word(kind, 0.0, 1))
			if kind == CrateGesture.LIFT:
				_taken()
			else:
				_laid()
			_live(after)
			assert_true(_gesture.is_on(), what)
			var seen: Vector3 = _crate.global_position
			_gesture.begin(CrateGesture.word(&"", 0.0, 2))
			_speed = 0.5
			_live(DT)
			_speed = 0.0
			assert_eq(_clip, &"", "%s: the body is free as soon as it goes" % what)
			assert_lt(_crate.global_position.distance_to(seen), 0.1, "%s: it does not jump" % what)
			_live((CrateGesture.RISE_S if kind == CrateGesture.LIFT else CrateGesture.JOIN_S) + DT)
			await _assert_over(what)


# Was (2026-12-30): the crate was in the arms before the body, bent down to it, stood again: through the head, and before the eye.
func test_cut_short_the_crate_comes_up_with_the_body_in_its_hands() -> void:
	for pace: float in [1.0, 1.5]:
		_crate.reparent(_ground)
		_lies()
		_hands_at(LOW)
		_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
		_taken()
		_live(2.4)
		assert_almost_eq(_body.to_local(_crate.global_position).y, HALF, 0.01, "still on the ground, the hands on it")
		_gesture.interrupt()
		_anim.speed_scale = pace  # of the steps it takes: the crossfade out of the clip goes as fast
		_hands_at(lerpf(LOW, HIGH, 0.4))
		_live(2 * DT)
		assert_almost_eq(_body.to_local(_crate.global_position).y, lerpf(HALF, ARMS.y, 0.4), 0.01, "as far up as the hands")
		assert_eq(_gesture.holds().size(), 2, "in them")
		_hands_at(HIGH)
		_live(CharacterAnimator.GESTURE_BLEND / pace)
		await _assert_over("in the arms of a body that stands")
		_anim.speed_scale = 1.0


# Was (2026-12-30): the hands took a crate that goes up fast for another one at every frame, and stayed on their way to it.
func test_the_hands_go_with_the_crate() -> void:
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	_live(3.3)
	_gesture.holds()
	var was: Vector3 = _crate.position
	_live(0.2)
	_gesture.holds()
	assert_gt(_gesture.went.y, 0.05, "it goes up")
	assert_almost_eq(_gesture.went, _crate.position - was, Vector3.ONE * 0.001)
	_gesture.interrupt()
	_live(CrateGesture.RISE_S + DT)
	_gesture.holds()
	assert_eq(_gesture.went, Vector3.ZERO, "nothing any more")


# Was (2026-12-30): the key ended the clip a frame before the steps began, and the body, a frame standing in between, jumped up.
func test_cut_short_the_clip_goes_on_until_the_body_is_seen_to_go() -> void:
	for goes: bool in [true, false]:
		_crate.reparent(_ground)
		_lies()
		_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
		_taken()
		_live(2.0)
		_gesture.cut()
		_live(2 * DT)
		assert_eq(_clip, CLIPS[CrateGesture.LIFT], "it does not go yet")
		_speed = 0.4 if goes else 0.0
		_live(DT if goes else CrateGesture.CUT_S)
		assert_eq(_clip, &"", "it goes" if goes else "it stays: the gesture was over all the same")
		_speed = 0.0
		_live(CrateGesture.RISE_S + DT)
		await _assert_over("in the arms")


func test_asked_again_it_goes_back_from_where_it_is_seen() -> void:
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	_live(3.8)
	var seen: Vector3 = _crate.global_position
	assert_gt(seen.y, _body.to_global(AT_THE_FEET).y + 0.3, "well off the ground")
	_laid()
	_gesture.begin(CrateGesture.word(&"", 0.0, 2))
	_live(DT)
	assert_lt(_crate.global_position.distance_to(seen), 0.1)
	_live(CrateGesture.JOIN_S + DT)
	await _assert_over("back on the ground")


func test_the_body_stays_turned_to_it_while_the_look_goes_elsewhere() -> void:
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	_live(0.2)
	var faced: Vector3 = _body.basis.z
	_live(1.0, func() -> void:
		_body.rotate_y(deg_to_rad(40.0) * DT)
		_gesture.moved())
	_live(DT)
	assert_almost_eq(_body.basis.rotated(Vector3.UP, _gesture.turned()).z, faced, Vector3.ONE * 0.02, "the body")
	assert_almost_eq(rad_to_deg(_gesture.turned()), -40.0, 1.0)
	_live(CrateGesture.LASTS[CrateGesture.LIFT] - 1.3)
	assert_almost_eq(_gesture.turned(), 0.0, 0.02, "round to the look as it stands up")
	_gesture.drop()
	_crate.reparent(_ground)
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 2))
	_taken()
	_live(0.2)
	_body.rotate_y(CrateGesture.LOOK_MOST + 0.05)
	_live(DT)
	assert_false(_gesture.is_on(), "no further than the neck goes")


func test_the_hands_are_on_its_sides() -> void:
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	_live(DT)
	assert_eq(_gesture.holds().size(), 0, "not on it yet: the clip has them")
	var held: Array[int] = [0]
	_live(CrateGesture.LASTS[CrateGesture.LIFT] - 0.1, func() -> void:
		var hands: Array = _gesture.holds()
		if hands.is_empty():
			assert_eq(held[0], 0, "they do not let go of it")
			return
		held[0] += 1
		for side in 2:
			var from_middle: Vector3 = (hands[side][0] as Vector3) - _crate.position
			assert_almost_eq(from_middle.x, HALF * (1.0 if side == 1 else -1.0), 0.005, "at its side")
			assert_between(from_middle.y, -HALF - 0.01, HALF))
	assert_gt(held[0] * DT, 2.0)
	var at_last: Array = BodyHands.on_a_crate(ARMS, SIZE * 0.5, true)
	_live(0.05)
	for side in 2:
		assert_almost_eq(_gesture.holds()[side][0] as Vector3, at_last[side][0] as Vector3, Vector3.ONE * 0.02, "as when it is carried")


func test_one_that_lies_turned_is_held_by_its_corners_and_comes_square() -> void:
	_lies(AT_THE_FEET, deg_to_rad(40.0))
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	var first: Array[bool] = [true]
	_live(CrateGesture.LASTS[CrateGesture.LIFT] - 0.05, func() -> void:
		var hands: Array = _gesture.holds()
		if not hands.is_empty() and first[0]:
			first[0] = false
			for side in 2:
				var on_it: Vector3 = _crate.transform.affine_inverse() * (hands[side][0] as Vector3)
				assert_almost_eq(Vector2(absf(on_it.x), absf(on_it.z)), Vector2(HALF, HALF), Vector2.ONE * 0.01, "hand %d at a corner" % side))
	assert_false(first[0])
	assert_almost_eq(rad_to_deg(CrateGesture.turn_between(Basis.IDENTITY, _crate.basis)), 0.0, 1.0, "square in the arms")


func test_the_eye_stays_over_what_is_lifted() -> void:
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	_live(1.5)
	assert_almost_eq(_gesture.clear_of(Vector3(0.0, 0.3, -0.5)).y, HALF * 2.0 + CrateGesture.EYE_OVER_M, 0.01)
	assert_eq(_gesture.clear_of(Vector3(0.0, 0.9, -0.5)).y, 0.9, "one that is over it is left there")
	assert_eq(_gesture.clear_of(Vector3(0.0, 0.3, 0.2)).y, 0.3, "and one beside it")
	_gesture.drop()
	assert_eq(_gesture.clear_of(Vector3(0.0, 0.3, -0.5)).y, 0.3)


func test_a_body_nobody_sees_has_it_at_once() -> void:
	_lies()
	_anim.active = false
	assert_false(_taken(), "heard at once too")
	assert_eq(_gesture._phase, CrateGesture.Phase.NONE)
	_anim.active = true
	_crate.reparent(_ground)
	_lies()
	_gesture.begin(CrateGesture.word(CrateGesture.LIFT, 0.0, 1))
	_taken()
	_live(1.0)
	_gesture.drop()  # off the screen now
	assert_eq(_gesture.turned(), 0.0)
	await _assert_over("left alone")


func test_the_owner_waits_for_the_answer() -> void:
	_lies()
	_gesture.expect(CrateGesture.LIFT)
	assert_true(_gesture.takes_hands(), "the tool on the belt at once")
	assert_false(_gesture.carries(true), "the arms not up yet, whatever was guessed")
	_live(CrateGesture.ANSWER_S * 0.5)
	assert_true(_gesture.takes_hands())
	_gesture.answered()
	assert_false(_gesture.takes_hands())
	assert_true(_gesture.carries(true))
	_gesture.expect(CrateGesture.PLACE)
	_live(CrateGesture.ANSWER_S + DT)
	assert_false(_gesture.takes_hands(), "no answer: not for ever")
