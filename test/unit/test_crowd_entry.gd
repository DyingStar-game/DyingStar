extends GutTest

const B := Rect2(Vector2(0, 0), Vector2(10, 6))


func test_street_beside_gives_the_near_wall() -> void:
	var at := CrowdPlaces.entry_toward(B, Vector3(-8, 0, 3), 1.5)
	assert_almost_eq(at.x, -CrowdPlaces.ENTRY_OUT_M, 0.001)
	assert_almost_eq(at.z, 3.0, 0.001)
	assert_eq(at.y, 1.5)


func test_street_at_a_corner() -> void:
	var at := CrowdPlaces.entry_toward(B, Vector3(14, 0, 9), 0.0)
	assert_gt(at.x, 10.0)
	assert_gt(at.z, 6.0)
	assert_lt(at.distance_to(Vector3(10, 0, 6)), CrowdPlaces.ENTRY_OUT_M + 0.001)


func test_street_inside_ground_goes_out_by_nearest_edge() -> void:
	var at := CrowdPlaces.entry_toward(B, Vector3(9, 0, 3), 0.0)
	assert_almost_eq(at.x, 10.0 + CrowdPlaces.ENTRY_OUT_M, 0.001)
	assert_almost_eq(at.z, 3.0, 0.001)


func test_entry_is_never_inside() -> void:
	for x in range(-5, 16):
		for z in range(-5, 12):
			var at := CrowdPlaces.entry_toward(B, Vector3(x, 0, z), 0.0)
			assert_false(B.has_point(Vector2(at.x, at.z)), "%d,%d" % [x, z])


func test_places_keep_bounds() -> void:
	var items := [{ "key": "a", "type": "", "scene": "res://x/cargo_depot.tscn", "pos": Vector3.ZERO, "bounds": B }]
	var places := CrowdPlaces.from_items(items)
	assert_eq(places.size(), 1)
	assert_eq(places[0]["bounds"], B)
