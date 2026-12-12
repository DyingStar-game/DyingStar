extends GutTest

## CrowdSeparation: nobody sees the crowd's members inside each other.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_separation.gd

const RIGHT := Vector3(1.0, 0.0, 0.0)
const LEFT := Vector3(-1.0, 0.0, 0.0)


func _eased(pos: Array, dir: Array, hidden: Array = []) -> PackedVector3Array:
	var h := PackedByteArray()
	h.resize(pos.size())
	for i in hidden:
		h[i] = 1
	var out := CrowdSeparation.offsets(PackedVector3Array(pos), PackedVector3Array(dir), h)
	var final := PackedVector3Array()
	for i in pos.size():
		final.append(pos[i] + out[i])
	return final


func test_two_who_meet_head_on_cross_on_opposite_sides_without_touching() -> void:
	# One walks along +x, the other along -x, their plans taking them right through each other.
	var previous_z := 0.0
	for step in 81:
		var x := -2.0 + step * 0.05
		var f := _eased([Vector3(x, 0.0, 0.0), Vector3(-x, 0.0, 0.0)], [RIGHT, LEFT])
		assert_gte(f[0].distance_to(f[1]), 0.5, "never inside each other (two bodies' width) at x = %.2f" % x)
		if step > 0:
			assert_lt(absf(f[0].z - previous_z), 0.1, "no jump as they cross")
		previous_z = f[0].z


func test_two_standing_on_the_same_spot_are_pushed_apart_the_same_way_every_time() -> void:
	var a := _eased([Vector3.ZERO, Vector3.ZERO], [Vector3.ZERO, Vector3.ZERO])
	assert_gte(a[0].distance_to(a[1]), CrowdSeparation.GAP_M - 0.001)
	assert_eq(a, _eased([Vector3.ZERO, Vector3.ZERO], [Vector3.ZERO, Vector3.ZERO]))


func test_far_apart_nobody_moves_and_the_hidden_neither_move_nor_push() -> void:
	var far := _eased([Vector3.ZERO, Vector3(10.0, 0.0, 0.0)], [RIGHT, LEFT])
	assert_eq(far[0], Vector3.ZERO)
	var with_hidden := _eased([Vector3.ZERO, Vector3(0.1, 0.0, 0.0)], [Vector3.ZERO, Vector3.ZERO], [1])
	assert_eq(with_hidden[0], Vector3.ZERO, "someone indoors pushes nobody")
	assert_eq(with_hidden[1], Vector3(0.1, 0.0, 0.0), "and is not moved")


func test_a_whole_crowd_on_one_spot_never_moves_anyone_further_than_the_bound() -> void:
	var pos: Array = []
	var dir: Array = []
	for i in 60:
		pos.append(Vector3(0.01 * i, 0.0, 0.0))
		dir.append(Vector3.ZERO)
	var final := _eased(pos, dir)
	for i in 60:
		assert_lte(final[i].distance_to(pos[i]), CrowdSeparation.MAX_STEP_M + 0.0001)
