extends GutTest
## CrowdGuards: whom ARES's guards deal with.

const GUARDS := preload("res://scenes/_universe/characters/crowd/crowd_guards.gd")


func test_a_guard_who_stands_checks_whoever_stands_by_them_and_the_player_first() -> void:
	var pos := PackedVector3Array([Vector3.ZERO, Vector3(2, 0, 0), Vector3(1, 0, 0), Vector3(20, 0, 0), Vector3(21, 0, 0)])
	var near: Array = range(5).map(func(c: int) -> Array: return [0.0, c])
	var guards := { 0: true, 3: true }
	var still := PackedByteArray([0, 0, 1, 0, 0])
	assert_eq(GUARDS.checks(guards, near, pos, still, Vector3.INF), { 0: 1, 3: 4 }, "not the one who walks by, though nearer")
	assert_eq(GUARDS.checks(guards, near, pos, still, Vector3(0, 0, 3)), { 0: GUARDS.PLAYER, 3: 4 })
	assert_eq(GUARDS.checks(guards, near, pos, PackedByteArray([1, 0, 0, 1, 0]), Vector3.ZERO), { 0: GUARDS.PLAYER }, "on their way: a word only")
	assert_eq(GUARDS.checks({ 0: true, 1: true }, near.slice(0, 2), pos, still, Vector3.INF), {}, "never one another")
	var yaw := PackedFloat32Array([0, 0, 0, 0, 0])
	var activity := PackedInt32Array([2, 3, 3, 2, 3])
	GUARDS.face({ 0: 1 }, pos, yaw, activity, still, Vector3.INF)
	assert_almost_eq(yaw[0], PI / 2.0, 0.001)
	assert_almost_eq(yaw[1], -PI / 2.0, 0.001)
	assert_eq([activity[0], activity[1]], [CrowdPlan.Activity.URGING, 3])


func test_the_curfew_holds_from_its_hour_to_the_morning() -> void:
	assert_true(GUARDS.is_curfew(23.0, 22.0))
	assert_true(GUARDS.is_curfew(2.0, 22.0))
	assert_false(GUARDS.is_curfew(14.0, 22.0))
	assert_false(GUARDS.is_curfew(23.0, 0.0), "no curfew here")


func test_only_the_guards_wear_their_colour() -> void:
	var uniform := CrowdLooks.dye_of(99, 1, true)
	for c in 200:
		assert_eq(CrowdLooks.dye_of(99, c, true), uniform)
		assert_ne(CrowdLooks.dye_of(99, c), uniform)
