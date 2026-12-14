extends GutTest
## The intro shuttle's way (levels/intro_shuttle/shuttle_approach.gd): it lands on its point, never climbs
## back, turns within its limits and always gives a valid pose (a NaN once blacked the whole screen out).

const ApproachScript := preload("res://levels/intro_shuttle/shuttle_approach.gd")
const STEPS := 600


func _approach(bearing_deg: float) -> RefCounted:
	var approach: RefCounted = ApproachScript.new()
	approach.landing_dir = Vector3(0.3, 0.8, -0.5).normalized()
	approach.approach_bearing_deg = 40.0
	approach.set_far_bearing(bearing_deg)
	return approach


func test_lands_on_its_point() -> void:
	var approach: RefCounted = _approach(200.0)
	var end: float = approach.duration_s
	assert_almost_eq(approach.altitude_at(end), 0.0, 0.01, "no altitude left once landed")
	assert_almost_eq(approach.ground_left_at(end), 0.0, 0.01, "no ground left once landed")
	var landed: Vector3 = approach.landing_dir * (approach.radius + approach.leg_height_m)
	assert_lt(approach.position_at(end).distance_to(landed), 0.05, "standing on the landing point")


func test_starts_far_and_high() -> void:
	var approach: RefCounted = _approach(200.0)
	assert_gt(approach.altitude_at(0.0), 1.0e5, "the planet is seen whole at the start")
	assert_gt(approach.ground_left_at(0.0), 1.0e6, "the start is far from the village")


func test_never_climbs_back() -> void:
	var approach: RefCounted = _approach(310.0)
	var last: float = INF
	for i in STEPS + 1:
		var t: float = approach.duration_s * i / STEPS
		var altitude: float = approach.altitude_at(t)
		assert_true(altitude <= last + 0.001, "altitude at %.1f s: %.3f m after %.3f m" % [t, altitude, last])
		last = altitude


func test_sweep_kept_within_limits() -> void:
	var approach: RefCounted = ApproachScript.new()
	approach.approach_bearing_deg = 0.0
	for bearing: float in [0.0, 10.0, 95.0, 179.0, 181.0, 270.0, 359.0]:
		approach.set_far_bearing(bearing)
		var sweep: float = absf(approach.sweep_deg)
		assert_between(sweep, ApproachScript.SWEEP_MIN_DEG, ApproachScript.SWEEP_MAX_DEG,
				"sweep for a far way at %.0f deg" % bearing)


func test_pose_always_valid() -> void:
	for bearing: float in [0.0, 120.0, 250.0]:
		var approach: RefCounted = _approach(bearing)
		for i in STEPS + 1:
			var t: float = approach.duration_s * i / STEPS
			var pose: Transform3D = approach.pose_at(t)
			assert_true(pose.is_finite(), "finite pose at %.1f s (bearing %.0f)" % [t, bearing])
			assert_almost_eq(absf(pose.basis.determinant()), 1.0, 1e-3,
					"orthonormal basis at %.1f s (bearing %.0f)" % [t, bearing])
