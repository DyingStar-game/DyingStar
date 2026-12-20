extends GutTest
## ClientColliderRange: a far body leaves the physics space and comes back as the camera nears it, with
## a gap between the two distances so a body at the edge does not flip; a freed body is forgotten.
## LayoutFences.laid_box: the box handed to it for a village's fences.

var _range: ClientColliderRange
var _body: StaticBody3D


func before_each() -> void:
	_range = ClientColliderRange.new()
	_body = StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	_body.add_child(col)
	add_child_autofree(_body)


func _in_space(body: CollisionObject3D) -> bool:
	return PhysicsServer3D.body_get_space(body.get_rid()).is_valid()


## A box of 10 m around the origin.
func _box() -> AABB:
	return AABB(Vector3(-5, -5, -5), Vector3(10, 10, 10))


func _update(cam: Vector3) -> void:
	_range._next_ms = 0  # no wait for the interval in a test
	_range.update(cam)


func test_a_near_body_stays_in_the_space() -> void:
	_range.track(_body, _box(), Vector3(0, 0, 100))
	assert_true(_in_space(_body), "100 m from its box: a query around the player may reach it")
	assert_false(_range.is_out(_body))


func test_a_far_body_leaves_the_space_and_comes_back() -> void:
	_range.track(_body, _box(), Vector3(0, 0, 2000))
	assert_false(_in_space(_body), "2 km away: out of the space at once")
	assert_eq(_range.out_count(), 1)
	_update(Vector3(0, 0, 100))
	assert_true(_in_space(_body), "the camera came near: back in")
	assert_eq(_range.out_count(), 0)


func test_between_the_two_distances_nothing_flips() -> void:
	_range.track(_body, _box(), Vector3.ZERO)
	_update(Vector3(0, 0, 5.0 + (ClientColliderRange.IN_M + ClientColliderRange.OUT_M) * 0.5))
	assert_true(_in_space(_body), "in, and not yet past OUT_M: stays in")
	_update(Vector3(0, 0, 5.0 + ClientColliderRange.OUT_M + 10.0))
	assert_false(_in_space(_body), "past OUT_M: out")
	_update(Vector3(0, 0, 5.0 + (ClientColliderRange.IN_M + ClientColliderRange.OUT_M) * 0.5))
	assert_false(_in_space(_body), "out, and not yet within IN_M: stays out")


func test_an_unknown_camera_keeps_the_body_in() -> void:
	_range.track(_body, _box(), Vector3.ZERO)
	assert_true(_in_space(_body), "no camera yet: nothing is taken out")


func test_a_freed_body_is_forgotten() -> void:
	_range.track(_body, _box(), Vector3(0, 0, 2000))
	_body.free()
	_update(Vector3.ZERO)
	assert_eq(_range.tracked_count(), 0)
	assert_eq(_range.out_count(), 0)


func test_the_distance_is_to_the_box_not_its_centre() -> void:
	assert_almost_eq(ClientColliderRange.distance_to_box(Vector3(0, 0, 15), _box()), 10.0, 0.001)
	assert_eq(ClientColliderRange.distance_to_box(Vector3(1, 2, 3), _box()), 0.0, "inside")


func test_the_fence_box_holds_every_foot_raised_by_the_tallest_fence() -> void:
	var laid: Array = [
		{"fence": {"height": 1.2}, "feet": PackedVector3Array([Vector3(0, 0, 0), Vector3(10, 0, 0)])},
		{"fence": {"height": 2.0}, "feet": PackedVector3Array([Vector3(10, 0, 20)])},
	]
	var box := LayoutFences.laid_box(laid)
	for foot: Vector3 in [Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 0, 20)]:
		assert_true(box.has_point(foot), "foot %s inside" % foot)
	assert_true(box.has_point(Vector3(10, 1.9, 20)), "the top of the tallest post")
