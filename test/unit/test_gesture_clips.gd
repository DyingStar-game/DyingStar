extends GutTest
## GestureClips: the greeting made from two clips.


func _clip(bone_rotation: Quaternion) -> Animation:
	var clip := Animation.new()
	clip.length = 2.5
	clip.loop_mode = Animation.LOOP_LINEAR
	for bone: String in ["Hips", "RightUpperArm", "LeftUpperArm"]:
		var track := clip.add_track(Animation.TYPE_ROTATION_3D)
		clip.track_set_path(track, NodePath("Armature/GeneralSkeleton:" + bone))
		for key in 26:
			clip.rotation_track_insert_key(track, key * 0.1, bone_rotation)
	return clip


func _angle(clip: Animation, track: int, at: float) -> float:
	return clip.rotation_track_interpolate(track, at).get_angle()


func test_only_the_right_arm_moves_and_it_leaves_and_joins_the_pose_of_the_body() -> void:
	var raised := Quaternion(Vector3.FORWARD, 1.2)
	var wave := GestureClips.with_arm(_clip(Quaternion.IDENTITY), _clip(raised))
	assert_eq(wave.loop_mode, Animation.LOOP_NONE, "played once")
	assert_almost_eq(_angle(wave, 1, 0.0), 0.0, 0.001)
	assert_almost_eq(_angle(wave, 1, 1.2), 1.2, 0.001)
	assert_almost_eq(_angle(wave, 1, 2.5), 0.0, 0.001)
	for other: int in [0, 2]:
		assert_almost_eq(_angle(wave, other, 1.2), 0.0, 0.001, "the rest of the body stays")


func test_the_human_puppet_gets_it_once_and_the_wheel_offers_it() -> void:
	var puppet: Node = load("res://scenes/_universe/characters/humanoids/human_puppet.tscn").instantiate()
	add_child_autofree(puppet)
	var player := puppet.get_node("AnimationPlayer") as AnimationPlayer
	GestureClips.add_to(player)
	GestureClips.add_to(player)
	assert_true(player.has_animation(GestureClips.WAVE))
	assert_eq(EmoteCatalog.get_emote("wave").get("idle"), "emote_wave")
	assert_true(EmoteCatalog.WHEEL.any(func(entry: Dictionary) -> bool: return entry.get("key") == "wave"))
