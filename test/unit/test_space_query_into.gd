extends GutTest
## The contract the game relies on since it moved to Godot 4.8's non-allocating physics queries
## (PhysicsDirectSpaceState3D.*_into): each answers exactly what the allocating query answered, and a
## query that finds nothing returns false WITHOUT clearing its result object. A reused result still holds
## the previous hit after a miss, so a caller reads it only when the query returned true.

var _world: SubViewport
var _floor: StaticBody3D


func before_each() -> void:
	_world = SubViewport.new()
	_world.own_world_3d = true
	_world.size = Vector2i(2, 2)
	_world.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(_world)
	_floor = _static_box(Vector3(20.0, 1.0, 20.0), Vector3(0.0, -0.5, 0.0))
	_static_box(Vector3(1.0, 1.0, 1.0), Vector3(3.0, 0.5, 0.0))


func _space() -> PhysicsDirectSpaceState3D:
	return _world.find_world_3d().direct_space_state


func _static_box(size: Vector3, at: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.add_child(cs)
	body.position = at
	_world.add_child(body)
	return body


func test_a_ray_hit_matches_the_dictionary() -> void:
	var query := PhysicsRayQueryParameters3D.create(Vector3(0.2, 5.0, 0.1), Vector3(0.2, -5.0, 0.1))
	var hit: Dictionary = _space().intersect_ray(query)
	var result := PhysicsIntersectRayResult3D.new()
	assert_true(_space().intersect_ray_into(query, result), "the floor is under the ray")
	assert_false(hit.is_empty())
	assert_eq(result.collider, hit["collider"])
	assert_eq(result.collider, _floor)
	assert_eq(result.collider_id, hit["collider_id"])
	assert_eq(result.collider_rid, hit["rid"])
	assert_eq(result.collider_shape, hit["shape"])
	assert_almost_eq(result.position, hit["position"] as Vector3, Vector3.ONE * 1e-5)
	assert_almost_eq(result.normal, hit["normal"] as Vector3, Vector3.ONE * 1e-5)


func test_a_missed_ray_returns_false_and_keeps_the_previous_hit() -> void:
	var result := PhysicsIntersectRayResult3D.new()
	var down := PhysicsRayQueryParameters3D.create(Vector3(0.0, 5.0, 0.0), Vector3(0.0, -5.0, 0.0))
	assert_true(_space().intersect_ray_into(down, result))
	var up := PhysicsRayQueryParameters3D.create(Vector3(0.0, 5.0, 0.0), Vector3(0.0, 50.0, 0.0))
	assert_true(_space().intersect_ray(up).is_empty(), "nothing above")
	assert_false(_space().intersect_ray_into(up, result), "a miss answers false")
	assert_eq(result.collider, _floor, "and leaves the result as the last hit wrote it: read it only on true")


func test_a_shape_query_finds_the_same_colliders() -> void:
	var sphere := SphereShape3D.new()
	sphere.radius = 5.0
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0))
	var expected: Array = []
	for hit: Dictionary in _space().intersect_shape(query, 8):
		expected.append(hit["collider"])
	var result := PhysicsIntersectShapeResult3D.new()
	result.max_intersections = 8
	assert_true(_space().intersect_shape_into(query, result))
	var got: Array = []
	for i in result.get_intersection_count():
		got.append(result.get_collider(i))
	assert_eq(got.size(), 2, "the floor and the small box")
	assert_eq_deep(got, expected)


func test_max_intersections_caps_a_shape_query() -> void:
	var sphere := SphereShape3D.new()
	sphere.radius = 5.0
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0))
	var result := PhysicsIntersectShapeResult3D.new()
	result.max_intersections = 1
	assert_true(_space().intersect_shape_into(query, result))
	assert_eq(result.get_intersection_count(), 1)


func test_a_blocked_sweep_matches_cast_motion() -> void:
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0))
	query.motion = Vector3(5.0, 0.0, 0.0)
	var fractions = _space().cast_motion(query)  # untyped: Packed(Float32|Float64)Array by build
	var result := PhysicsCastMotionResult3D.new()
	assert_true(_space().cast_motion_into(query, result), "the small box is in the way")
	assert_lt(result.unsafe_fraction, 1.0)
	assert_almost_eq(result.safe_fraction, float(fractions[0]), 1e-5)
	assert_almost_eq(result.unsafe_fraction, float(fractions[1]), 1e-5)


func test_a_free_sweep_returns_false_with_both_fractions_at_one() -> void:
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0))
	var result := PhysicsCastMotionResult3D.new()
	query.motion = Vector3(5.0, 0.0, 0.0)
	assert_true(_space().cast_motion_into(query, result))
	query.motion = Vector3(-5.0, 0.0, 0.0)
	assert_false(_space().cast_motion_into(query, result), "nothing that way")
	assert_eq(result.safe_fraction, 1.0, "reset before every sweep, unlike a ray's result")
	assert_eq(result.unsafe_fraction, 1.0)
