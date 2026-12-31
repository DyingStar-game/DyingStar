extends GutTest
## Nova: a wide model (a dune, a slab) is laid on the ground under its whole footprint, not on the one grid cell under
## its middle (NovaScatter.footprint_fit). A dune of 100 m laid from the cell under its middle stood on a mountain's
## flank as a flat sheet in the air (2026-12-07).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_footprint.gd

const RADIUS := 600000.0
const UP := Vector3(0.0, 1.0, 0.0)


## The ground as a height (m) of the plan position (x east, y north, m) round UP.
func _ground(height_of: Callable) -> Callable:
	return func(dir: Vector3) -> float:
		var d := dir.normalized()
		return float(height_of.call(d.x * RADIUS, d.z * RADIUS))


func test_flat_ground_fits_with_no_gap() -> void:
	var fit := NovaScatter.footprint_fit(_ground(func(_x: float, _y: float) -> float: return 120.0), UP, RADIUS, 60.0)
	assert_false(fit.is_empty())
	assert_almost_eq(float(fit.gap), 0.0, 0.01)
	assert_almost_eq(float(fit.drop), 0.0, 0.01)
	assert_gt((fit.normal as Vector3).dot(UP), 0.9999)


func test_even_slope_gives_its_normal_and_no_gap() -> void:
	# 20 % along x: the plane of the footprint is the ground itself.
	var fit := NovaScatter.footprint_fit(_ground(func(x: float, _y: float) -> float: return 0.2 * x), UP, RADIUS, 60.0)
	assert_false(fit.is_empty())
	assert_almost_eq(float(fit.gap), 0.0, 0.05)
	assert_almost_eq(rad_to_deg(acos((fit.normal as Vector3).dot(UP))), rad_to_deg(atan(0.2)), 0.2)


func test_flank_under_one_side_shows_as_slope_or_gap() -> void:
	# Flat under the middle, a 45 degree flank starting 20 m to one side: the middle's cell says "flat", the
	# footprint says the model would hang over the drop.
	var flank := func(x: float, _y: float) -> float: return -maxf(x - 20.0, 0.0)
	var fit := NovaScatter.footprint_fit(_ground(flank), UP, RADIUS, 60.0)
	assert_false(fit.is_empty())
	var tilt := rad_to_deg(acos((fit.normal as Vector3).dot(UP)))
	assert_true(tilt > 9.0 or float(fit.gap) > 0.035 * 60.0 + 1.0,
			"tilt %.1f deg, gap %.1f m: the footprint must be refused" % [tilt, float(fit.gap)])


func test_no_ground_no_fit() -> void:
	assert_true(NovaScatter.footprint_fit(_ground(func(_x: float, _y: float) -> float: return NAN), UP, RADIUS,
			60.0).is_empty())
