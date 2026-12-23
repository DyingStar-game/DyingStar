extends GutTest
## StarMap.seen_ground: the point the ground scale is measured on stays in front of the camera.
##
## Playtest 2026-12-23: metres above the ground, the point straight under the chart's camera lay on its near
## plane, in front one frame and behind the next; the scale bar jumped between 2 m and 200 m and the
## canyons, the weather and the cursor's figures blinked with it.

const UP := Vector3.UP
const EYE := Vector3(0.0, 2.0, 0.0)
const GROUND := Vector3.ZERO


func test_ground_already_in_front_is_kept() -> void:
	var down := Vector3(0.0, -1.0, -0.2).normalized()
	assert_eq(StarMap.seen_ground(GROUND, UP, EYE, down, 0.05), GROUND)


func test_ground_under_a_camera_looking_ahead_is_slid_in_front() -> void:
	var ahead := Vector3(0.0, -0.05, -1.0).normalized()
	var near := 1.0
	var seen: Vector3 = StarMap.seen_ground(GROUND, UP, EYE, ahead, near)
	assert_almost_eq(ahead.dot(seen - EYE), 2.0 * near, 1.0e-6, "twice the near plane in front")
	assert_almost_eq(seen.y, 0.0, 1.0e-9, "still on the ground")


func test_the_same_view_gives_the_same_point_every_frame() -> void:
	var ahead := Vector3(0.0, -0.05, -1.0).normalized()
	var a: Vector3 = StarMap.seen_ground(GROUND, UP, EYE, ahead, 1.0)
	var b: Vector3 = StarMap.seen_ground(GROUND + Vector3(0.0, 1.0e-9, 0.0), UP, EYE, ahead, 1.0)
	assert_almost_eq(a.distance_to(b), 0.0, 1.0e-6, "no jump from a rounding of the ground")


func test_a_pixel_at_depth_is_the_depth_over_the_focal_length() -> void:
	# 75 degrees, 700 px high: the focal length is 456 px; 150 m down, a pixel covers about 33 cm.
	assert_almost_eq(StarMap.metres_per_pixel(150.0, 75.0, 700.0), 150.0 * 2.0 * tan(deg_to_rad(37.5)) / 700.0, 1.0e-9)
	assert_almost_eq(StarMap.metres_per_pixel(150.0, 75.0, 700.0), 0.329, 0.001)


func test_no_depth_gives_no_scale() -> void:
	assert_eq(StarMap.metres_per_pixel(0.0, 75.0, 700.0), 0.0)
	assert_eq(StarMap.metres_per_pixel(150.0, 75.0, 0.0), 0.0)


func test_a_camera_looking_straight_up_is_left_alone() -> void:
	assert_eq(StarMap.seen_ground(GROUND, UP, EYE, Vector3.UP, 1.0), GROUND)
