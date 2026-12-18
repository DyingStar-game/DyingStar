extends GutTest
## The Asset TurnTable (editor main screen, addons/dyingstar/turntable/) shows lengths in the unit that fits
## their size and draws a grid whose step follows the asset, from a biscuit to a building. These checks pin
## both readings.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_units.gd -gexit

const Units := preload("res://addons/dyingstar/turntable/turntable_units.gd")


func test_length_text_picks_the_unit_that_fits() -> void:
	assert_eq(Units.length_text(0.0045), "4.5 mm")
	assert_eq(Units.length_text(0.078), "7.8 cm")
	assert_eq(Units.length_text(2.584), "2.58 m")
	assert_eq(Units.length_text(149.9), "150 m")


func test_grid_spacing_is_a_round_step_a_few_cells_across_the_asset() -> void:
	# The biscuit (1.7 x 10 cm footprint), the container (12.3 x 3 m), the town hall (50 x 26 m).
	assert_almost_eq(Units.grid_spacing(AABB(Vector3.ZERO, Vector3(0.017, 0.078, 0.101))), 0.05, 1e-6)
	assert_almost_eq(Units.grid_spacing(AABB(Vector3.ZERO, Vector3(12.3, 2.6, 3.0))), 5.0, 1e-6)
	assert_almost_eq(Units.grid_spacing(AABB(Vector3.ZERO, Vector3(49.9, 34.4, 25.9))), 20.0, 1e-6)


func test_grid_spacing_survives_a_flat_or_empty_box() -> void:
	assert_gt(Units.grid_spacing(AABB()), 0.0)
	assert_gt(Units.grid_spacing(AABB(Vector3.ZERO, Vector3(0.5, 0.0, 0.3))), 0.0)
