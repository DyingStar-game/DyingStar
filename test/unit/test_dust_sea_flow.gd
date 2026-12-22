extends GutTest
## The dust sea's flow (DustSeaFlow): what the march reads is what is pushed, the pattern keeps its place around the eye
## when the wind turns, and the flow keeps its coordinates when the sea's anchor is laid again.

const Flow := preload("res://scenes/weather/dust_sea_flow.gd")
const SEA := "res://scenes/_universe/environment/dust_sea.gdshaderinc"
const R := 6356000.0


func _flow(up: Vector3) -> Flow:
	var flow := Flow.new()
	flow._follow_anchor(up.normalized() * R)
	return flow


## sea_pattern's coordinates of a point of the plane, for the drift given.
func _pattern_at(w: Vector2, drift: Vector4) -> Vector2:
	return Vector2(w.dot(Vector2(drift.x, drift.y)) - drift.w, w.dot(Vector2(-drift.y, drift.x)) - drift.z)


func test_the_march_declares_what_the_flow_pushes() -> void:
	var shader := FileAccess.get_file_as_string(SEA)
	var code := FileAccess.get_file_as_string("res://scenes/weather/dust_sea_flow.gd")
	var pushed := RegEx.create_from_string("&\"(sea_[a-z_]+)\"")
	var names := {}
	for m: RegExMatch in pushed.search_all(code):
		names[m.get_string(1)] = true
	assert_gt(names.size(), 10, "the flow's uniforms were found")
	for uniform: String in names:
		assert_true(RegEx.create_from_string("uniform \\w+ %s\\b" % uniform).search(shader) != null, "%s is a uniform of the sea" % uniform)


func test_the_planes_nest() -> void:
	for k in range(1, Flow.SPANS.size()):
		assert_eq(Flow.SPANS[k], Flow.SPANS[k - 1] * 4.0, "each plane is four times the one before")
	assert_eq(Flow.SPANS.size(), Flow.CEILING_M.size())
	assert_true(Flow.Shaders.FLOW_GLSL.contains("#include_pattern"), "the open sea's pattern goes in the flow's shader")


func test_a_turning_wind_leaves_the_pattern_at_the_eye() -> void:
	var flow := _flow(Vector3(0.6, 0.3, 0.7))
	var eye := Vector2(5000.0, -3000.0)
	flow._blow(flow._x * 9.0, eye, 0.0)
	var before := _pattern_at(eye, flow._drift())
	for i in 100:
		flow._blow(flow._z * 9.0, eye, 0.1)
	var after := _pattern_at(eye, flow._drift())
	assert_gt(absf(flow._wind.angle()), 0.01, "the wind has turned")
	assert_almost_eq(after.y, before.y, 0.01, "across the wind the pattern has not moved at the eye")
	assert_almost_eq(before.x - after.x, flow._wind.length() * 10.0, 5.0, "along it, it rode the wind")


func test_the_flow_keeps_its_coordinates_when_the_anchor_moves() -> void:
	var up := Vector3(0.6, 0.3, 0.7).normalized()
	var flow := _flow(up)
	var east := flow._x
	var there := up * R + east * 9000.0 + flow._z * 4000.0
	var before := flow._plane_of(there - up * R)
	var anchor := (up * R + east * 20000.0).normalized() * R
	flow._follow_anchor(anchor)
	var after := flow._plane_of(there - anchor)
	assert_almost_eq(after.x, before.x, 60.0, "the same place keeps its coordinates (m, the sphere's own curve apart)")
	assert_almost_eq(after.y, before.y, 60.0)


func test_the_eye_in_a_dry_canal_is_in_the_clear() -> void:
	var sea := DustSea.new()
	sea._on = true
	assert_gt(sea.under_share(3150.0), 0.5, "150 m under the open sea's top: more overcast than sky")
	sea._ebb_m = 400.0
	assert_eq(sea.sea_tau_above(3150.0), 0.0, "in a canal the sea does not reach: nothing of it over the eye")
	assert_eq(sea.under_share(3150.0), 0.0, "the sky's light")
	assert_eq(sea.veil_beta(3150.0), 0.0, "no fog around")


func test_the_sea_is_under_its_top_only() -> void:
	var data := PlanetData.new()
	assert_true(DustSea.in_sea(data, Vector3.UP, 3000.0))
	assert_false(DustSea.in_sea(data, Vector3.UP, 3400.0))


func test_the_way_inland_reaches_the_bed_of_the_deepest_canal() -> void:
	var tarsis_depth := 180.0
	var inlet := RegEx.create_from_string("INLET_M = ([0-9.]+)").search(Flow.Shaders.FLOW_GLSL).get_string(1).to_float()
	var fall := RegEx.create_from_string("INLET_FALL = ([0-9.]+)").search(Flow.Shaders.FLOW_GLSL).get_string(1).to_float()
	var reach := Flow.Shaders.INLAND_STEPS * Flow.SPANS[-1] / Flow.INLAND_TEXELS
	assert_gt((reach - inlet) * fall, tarsis_depth, "past the last step the map says far inland: the sea must be on the bed by then")


func test_the_wind_never_lies_dead() -> void:
	var flow := _flow(Vector3.RIGHT)
	flow._blow(Vector3.ZERO, Vector2.ZERO, 0.1)
	assert_gte(flow._wind.length(), Flow.WIND_MIN - 0.01)
