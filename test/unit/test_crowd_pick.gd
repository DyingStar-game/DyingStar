extends GutTest

const FROM := Vector3(0, 1.6, 0)
const AHEAD := Vector3(0, 0, -1)


func _pos(list: Array) -> PackedVector3Array:
	return PackedVector3Array(list)


func test_the_citizen_straight_ahead_is_picked() -> void:
	var pos := _pos([Vector3(0, 0, -5)])
	assert_eq(CrowdPick.along(FROM, AHEAD, 10.0, pos, PackedByteArray([0])), 0)


func test_the_nearest_of_two_in_line_wins() -> void:
	var pos := _pos([Vector3(0, 0, -8), Vector3(0.1, 0, -3)])
	assert_eq(CrowdPick.along(FROM, AHEAD, 10.0, pos, PackedByteArray([0, 0])), 1)


func test_beside_behind_or_too_far_is_nobody() -> void:
	var pos := _pos([Vector3(2, 0, -5), Vector3(0, 0, 5), Vector3(0, 0, -20)])
	assert_eq(CrowdPick.along(FROM, AHEAD, 10.0, pos, PackedByteArray([0, 0, 0])), -1)


func test_a_hidden_citizen_is_not_picked() -> void:
	var pos := _pos([Vector3(0, 0, -5), Vector3(0.2, 0, -9)])
	assert_eq(CrowdPick.along(FROM, AHEAD, 10.0, pos, PackedByteArray([1, 0])), 1)


func test_looking_over_their_head_or_at_their_feet_misses() -> void:
	var pos := _pos([Vector3(0, 0, -5)])
	assert_eq(CrowdPick.along(Vector3(0, 4.0, 0), AHEAD, 10.0, pos, PackedByteArray([0])), -1, "over the head")
	var down := Vector3(0, -0.8, -0.6).normalized()
	assert_eq(CrowdPick.along(FROM, down, 10.0, pos, PackedByteArray([0])), -1, "into the ground before them")
