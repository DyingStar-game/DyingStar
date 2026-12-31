extends GutTest
## What a body plays on its feet (CharacterAnimator): the walk made for the speed nearest to its own, one stride going on from the one
## to the other; standing, the idle and now and then one of its variations, whole; and a crate carried standing still, ahead and back.

const ANIM_SET := preload("res://scenes/_universe/characters/humanoids/ual_animation_set.tres")
const DT: float = 1.0 / 60.0


## What the animator asks of a Player here.
class Body:
	extends Node3D
	var locomotion_sample: Dictionary = {}
	var datapad_raised: bool = false
	var floating: bool = false
	var swimming: int = 0
	var emote_key: String = ""
	var vault_key: String = ""


var _body: Body
var _anim: AnimationPlayer
var _animator: CharacterAnimator


func before_each() -> void:
	var puppet: Node3D = (load("res://scenes/_universe/characters/humanoids/human_puppet.tscn") as PackedScene).instantiate()
	add_child_autofree(puppet)
	_body = autofree(Body.new())
	_anim = puppet.get_node("AnimationPlayer")
	_anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_animator = autofree(CharacterAnimator.new())
	_animator._player = _body
	_animator._anim = _anim
	_animator.anim_set = ANIM_SET
	_animator._warp_max = 3.0
	_animator._idle = _animator._resolve_idle()
	_animator._learn_paces(ANIM_SET.walk_fwd, ANIM_SET.walk_fwd_paces)
	_animator._learn_paces(ANIM_SET.carry_move, ANIM_SET.carry_move_paces)
	_go(0.0)


## The body goes [param speed] (m/s) from now on, ahead, or back when below 0, [param aside] of it to its right.
func _go(speed: float, carrying: bool = false, aside: float = 0.0) -> void:
	_body.locomotion_sample = {"planar_speed": Vector2(speed, aside).length(), "forward": speed, "right": aside, "carrying": carrying}


## A frame goes by, as in CharacterAnimator._process.
func _live() -> void:
	_anim.advance(DT)
	_animator._play(_animator._select_clip(DT))
	_anim.speed_scale = _animator._target_speed_scale


func _live_for(seconds: float) -> void:
	for frame in ceili(seconds / DT) + 1:
		_live()


func _stride() -> float:
	return _anim.current_animation_position / _anim.current_animation_length


func test_the_walk_made_for_that_speed_plays() -> void:
	for case: Array in [[0.5, &"ds_walk"], [1.0, &"ds_walk_100"], [1.5, &"ds_walk_150"], [2.0, &"ds_walk_200"], [2.5, &"ds_walk_250"],
			[3.0, &"ds_walk_300"]]:
		_go(case[0])
		_live()
		assert_eq(_animator._current, case[1], "at %.1f m/s" % case[0])
		assert_almost_eq(_anim.speed_scale, 1.0, 0.02, "at its own pace")
	for speed: float in [0.35, 0.65, 0.8, 1.2, 1.3, 1.7, 1.8, 2.2, 2.3, 2.7, 2.8, 3.2]:
		_go(speed)
		_live_for(CharacterAnimator.PACE_SLOWER_S)
		assert_almost_eq(_animator._made_for(_animator._current) * _anim.speed_scale, speed, 1e-3, "its feet go %.2f m/s" % speed)
		assert_between(_anim.speed_scale, 0.7, 1.4, "neither dragged nor hurried at %.2f m/s" % speed)


func test_a_speed_between_two_walks_does_not_go_back_and_forth() -> void:
	_go(1.0)
	_live()
	var changes: int = 0
	var was: StringName = _animator._current
	for frame in 240:
		_go(sqrt(1.5) * (1.0 + 0.04 * sin(frame * 0.4)))
		_live()
		changes += int(_animator._current != was)
		was = _animator._current
	assert_lt(changes, 2, "a speed that wavers between two walks stays with one")
	_go(1.5)
	_live()
	assert_eq(_animator._current, &"ds_walk_150", "and goes on to the other once it is well past")


func test_the_stride_goes_on_from_one_walk_to_another() -> void:
	_go(1.0)
	for frame in 40:
		_live()
	for next: Array in [[1.5, false, &"ds_walk_150"], [2.0, false, &"ds_walk_200"], [1.0, true, &"ds_walk_with_box_100"],
			[0.5, true, &"ds_walk_with_box"], [0.5, false, &"ds_walk"], [3.0, false, &"ds_walk_300"]]:
		_go(next[0], next[1])
		for frame in ceili(CharacterAnimator.PACE_SLOWER_S / DT) + 2:
			var before: float = _stride()
			_live()
			var gone: float = fposmod(_stride() - before, 1.0)
			assert_lt(gone, 0.04, "%s at %.1f m/s goes on from the same foot: %.2f, then %.2f of the stride" % [_animator._current, next[0],
					before, _stride()])
		assert_eq(_animator._current, next[2])


# Was (2026-12-30): it went by every slower walk within a few frames, each begun a new crossfade, and its feet jumped by 10 cm.
func test_a_body_that_stops_does_not_go_by_every_slower_walk() -> void:
	for frames: int in [3, 15]:  # our own body, and another's as we are told of it
		_go(2.0)
		_live_for(1.0)
		var played: Array[StringName] = [_animator._current]
		for frame in frames + 2:
			_go(maxf(2.0 * (1.0 - float(frame + 1) / frames), 0.0))
			_live()
			if played[-1] != _animator._current:
				played.append(_animator._current)
		assert_eq(played, [&"ds_walk_200", &"ds_idle"] as Array[StringName], "in %d frames" % frames)
	_go(2.0)
	_live_for(1.0)
	_go(1.0)
	_live_for(CharacterAnimator.PACE_SLOWER_S)
	assert_eq(_animator._current, &"ds_walk_100", "one that only slows down comes to it")


func test_a_body_that_rises_from_a_gesture_keeps_the_walk_it_went_off_with() -> void:
	_animator._play(ANIM_SET.carry_pick_up)
	_go(0.5, true)
	_live()
	assert_eq(_animator._current, &"ds_walk_with_box")
	_go(1.0, true)
	for frame in floori(CharacterAnimator.GESTURE_BLEND / DT) - 1:
		_live()
	assert_eq(_animator._current, &"ds_walk_with_box", "until it stands: a crossfade begun again would have it go down")
	_live_for(DT)
	assert_eq(_animator._current, &"ds_walk_with_box_100", "then the walk made for its speed")


func test_a_variation_is_played_once_and_whole() -> void:
	var played: Dictionary = {}
	var since: float = 0.0  # s since the clip under way started
	for frame in int(180.0 / DT):
		var before: StringName = _animator._current
		var at: float = _anim.current_animation_position if _anim.is_playing() else 0.0
		_live()
		since += DT
		if _animator._current == before:
			continue
		if before == &"ds_idle":
			assert_gt(since, CharacterAnimator.IDLE_GAP_MIN, "a variation comes after a while standing (s)")
			assert_gt(at, _anim.get_animation(before).length - 2.0 * DT, "as the idle's loop starts over (s)")
		elif before != &"":
			played[before] = true
			assert_almost_eq(since, _anim.get_animation(before).length, 2.0 * DT, "%s is played from its start to its end (s)" % before)
			assert_eq(_animator._current, &"ds_idle", "and the idle comes back")
		since = 0.0
	assert_gt(played.size(), 1, "variations are played: %s" % [played.keys()])


func test_no_variation_with_the_hands_busy() -> void:
	_body.datapad_raised = true
	for frame in int(40.0 / DT):
		_live()
		if _animator._current != &"ds_idle":
			break
	assert_eq(_animator._current, &"ds_idle", "the DataPad before the eyes, the body stands as it is")
	_body.datapad_raised = false
	_go(0.0, true)
	for frame in int(40.0 / DT):
		_live()
		if _animator._current != &"ds_idle_with_box":
			break
	assert_eq(_animator._current, &"ds_idle_with_box", "so it does with a crate in the arms, its own way")


func test_a_crate_is_carried_back_by_the_same_steps_the_other_way_round() -> void:
	_go(0.75, true)
	for frame in 20:
		_live()
	assert_eq(_animator._current, &"ds_walk_with_box_075")
	assert_almost_eq(_anim.speed_scale, 1.0, 0.01, "ahead")
	_go(-0.75, true)
	var before: float = _stride()
	for frame in 30:
		_live()
	assert_eq(_animator._current, &"ds_walk_with_box_075")
	assert_almost_eq(_anim.speed_scale, -1.0, 0.01, "backwards")
	assert_almost_eq(fposmod(before - _stride(), 1.0), 30.0 * DT / _anim.current_animation_length, 2.0 * DT, "the stride goes back too")


func test_the_feet_are_right_only_as_the_body_goes_the_way_of_its_walk() -> void:
	for case: Array in [[2.0, 0.0, false, true, "ahead, a walk made for that speed"], [0.5, 0.0, false, false, "the filmed walk"],
			[1.0, 1.0, true, false, "aside, a crate in the arms"], [-1.0, 0.0, true, true, "back with it"], [0.0, 0.0, false, false, "standing"],
			[-1.0, 0.0, false, false, "back, a bought walk"]]:
		_go(case[0], case[2], case[1])
		_live_for(CharacterAnimator.PACE_SLOWER_S)
		assert_eq(_animator._feet_are_exact(), case[3], "%s: %s" % [case[4], _animator._current])


func test_a_body_that_turns_on_the_spot_goes_on_standing() -> void:
	_body.locomotion_sample["yaw_rate"] = 3.0
	for frame in 10:
		_live()
	assert_eq(_animator._current, ANIM_SET.idle, "its feet step after it by themselves")
	assert_eq(_animator._stance_now(), 1.0, "as far apart as the clip has them")
	_animator.anim_set = ANIM_SET.duplicate()
	_animator.anim_set.turn_left = &"Turn90_L"
	_live()
	assert_eq(_animator._current, &"Turn90_L", "a set that has a clip for it")
	assert_eq(_animator._stance_now(), _animator.stance_width, "whose feet are too wide apart")


# The emote that walks

const FREE := &"ds_walk_now_we_are_free"


## The server says "emote:walk_now_we_are_free:<n>", and the body goes off.
func _walk_free() -> void:
	_body.emote_key = "walk_now_we_are_free"
	_go(0.0)
	_live()


func test_the_walking_emote_plays_while_the_body_goes() -> void:
	_walk_free()
	assert_eq(_animator._current, FREE, "at once, before it has gone anywhere")
	for speed: float in [0.48, 0.4, 0.55]:  # up a slope, down another
		_go(speed)
		for frame in 90:
			_live()
		assert_eq(_animator._current, FREE)
		assert_almost_eq(_anim.speed_scale * 0.481, speed, 0.01, "its feet go with the ground at %.2f m/s" % speed)


func test_the_walking_emote_ends_when_told() -> void:
	_walk_free()
	_go(0.48)
	_live()
	_body.emote_key = ""  # "emote::<n>"
	_live()
	assert_eq(_animator._current, &"ds_walk", "it goes on walking")


## The end was said while this client was not told (a hitch, another zone): what the body does says it too.
func test_the_walking_emote_ends_when_the_body_does_something_else() -> void:
	for speed: float in [0.0, 1.5]:
		_walk_free()
		_go(0.48)
		_live()
		_go(speed)
		for frame in 30:
			_live()
		assert_eq(_animator._current, FREE, "half a second is a step of a stair")
		for frame in 45:
			_live()
		assert_ne(_animator._current, FREE, "at %.1f m/s" % speed)
		assert_eq(_body.emote_key, "", "asked again, it plays again")


func test_the_other_emotes_end_with_a_step() -> void:
	_body.emote_key = "dance"
	_live()
	assert_eq(_animator._current, ANIM_SET.emote_dance)
	_go(0.48)
	_live()
	assert_eq(_animator._current, &"ds_walk")
