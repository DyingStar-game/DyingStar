extends GutTest

const CrowdSound := preload("res://scenes/_universe/characters/crowd/crowd_sound.gd")


func test_only_the_nearest_are_drawn_when_there_are_more_than_the_setting() -> void:
	var pos := PackedVector3Array()
	var hidden := PackedByteArray()
	for c in 100:
		pos.append(Vector3(c, 0, 0))
		hidden.append(1 if c < 10 else 0)
	var reach2 := CrowdFar._reach2(Vector3.ZERO, pos, hidden, 20)
	var kept := 0
	for c in 100:
		if hidden[c] == 0 and pos[c].length_squared() < reach2:
			kept += 1
	assert_eq(kept, 20, "the 20 nearest of those out of doors")
	assert_eq(CrowdFar._reach2(Vector3.ZERO, pos, hidden, 90), INF, "everyone fits")


func test_the_least_a_player_may_choose_holds_all_who_have_a_body() -> void:
	for option: Dictionary in GraphicsOptions.OPTIONS:
		if option["key"] == "crowd_max":
			assert_gte(int(option["choices"][0][0]), CrowdBodies.POOL_MAX, "nobody invisible to bump into")
			return
	fail_test("no crowd_max option")


func test_every_movement_of_the_crowd_is_an_animation_and_its_walk_goes_as_the_clip_does() -> void:
	for clip in CrowdBody.CLIPS + ([CrowdBody.STARTLED] as Array[StringName]) + MineCrowd.STANDING:
		assert_not_null(CrowdBody.Gestures.animation(clip), "%s is there" % clip)
	var walk := CrowdBody.Gestures.animation(CrowdBody.WALK)
	assert_almost_eq(CrowdNear.WALK_SPEED_M, float(walk.get_meta(CharacterAnimationSet.GROUND_SPEED)), 0.001, "feet do not slide")
	assert_almost_eq(CrowdSound.WALK_STEP_S * CrowdFar.WALK_RATE * 2.0, walk.length, 0.001, "a step is heard as a foot lands")
