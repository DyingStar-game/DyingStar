extends GutTest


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
