class_name GestureClips
extends RefCounted
## Gestures made from the clips we have: the body of one, an arm of another. Made once in the library the avatars share.

## A hand raised to greet: the right arm of a call over a railing, on a body that stands at ease.
const WAVE := &"Wave"
const WAVE_BODY := &"ds_idle"
const WAVE_ARM := &"Idle_Rail_Call"
const ARM_BONES: Array[String] = ["RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand"]
## The arm goes up, and comes down, in this long (s).
const RISE_S := 0.4
const FALL_S := 0.55


## Add the gestures to [param player]'s clips, where the clips they are made of are there and they are not yet.
static func add_to(player: AnimationPlayer) -> void:
	if player == null or player.has_animation(WAVE) or not player.has_animation(WAVE_BODY) or not player.has_animation(WAVE_ARM):
		return
	var body := player.get_animation(WAVE_BODY)
	var library := player.get_animation_library(player.find_animation_library(body))
	library.add_animation(WAVE, with_arm(body, player.get_animation(WAVE_ARM)))


## [param body] played once with the right arm of [param arm], which leaves the body's own pose and comes back to it. Pure.
static func with_arm(body: Animation, arm: Animation) -> Animation:
	var made := body.duplicate(true) as Animation
	made.loop_mode = Animation.LOOP_NONE
	made.length = arm.length
	for track in made.get_track_count():
		var path := made.track_get_path(track)
		if made.track_get_type(track) != Animation.TYPE_ROTATION_3D or not str(path.get_concatenated_subnames()) in ARM_BONES:
			continue
		var from := body.find_track(path, Animation.TYPE_ROTATION_3D)
		var to := arm.find_track(path, Animation.TYPE_ROTATION_3D)
		if to < 0:
			continue
		for key in range(made.track_get_key_count(track) - 1, -1, -1):
			made.track_remove_key(track, key)
		for key in arm.track_get_key_count(to):
			var at := arm.track_get_key_time(to, key)
			var own := body.rotation_track_interpolate(from, fmod(at, body.length))
			var raised: Quaternion = arm.track_get_key_value(to, key)
			made.rotation_track_insert_key(track, at, own.slerp(raised, _raised_at(at, arm.length)))
	return made


## How far up the arm is [param at] seconds into a gesture of [param length]: 0 = the body's own, 1 = the gesture's.
static func _raised_at(at: float, length: float) -> float:
	return smoothstep(0.0, RISE_S, at) * (1.0 - smoothstep(length - FALL_S, length, at))
