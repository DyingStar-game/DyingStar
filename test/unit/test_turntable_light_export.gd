extends GutTest
## What the Asset TurnTable hands Blender of its game lighting (addons/dyingstar/turntable/light_export.gd): the
## sun as Blender's DyingStar Visual Settings reads it, and nothing written where there is no sky to bake.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_light_export.gd -gexit

const LightExport := preload("res://addons/dyingstar/turntable/light_export.gd")


func test_the_sun_is_described_in_godot_axes_and_linear_colour() -> void:
	var info := LightExport.describe("tarsis_3", 35.0, 130.0, Vector3(0.0, 0.6, -0.8), Color(1.0, 0.5, 0.25), 1.8,
			0.5, 1.0)
	assert_eq(info["planet"], "tarsis_3")
	assert_eq(info["sun"]["to_star"], [0.0, 0.6, -0.8], "toward the star, Y up")
	assert_eq(info["sun"]["energy"], 1.8)
	var linear: Array = info["sun"]["color_linear"]
	assert_almost_eq(float(linear[0]), 1.0, 0.0001)
	assert_almost_eq(float(linear[1]), Color(1.0, 0.5, 0.25).srgb_to_linear().g, 0.0001, "the light's colour, linear")
	assert_eq(info["sky"]["file"], LightExport.SKY_FILE)
	var back: Dictionary = JSON.parse_string(JSON.stringify(info))
	var keys := back.keys()
	keys.sort()
	assert_eq(keys, ["azimuth_deg", "elevation_deg", "planet", "sky", "sun"], "it travels as JSON")
	assert_almost_eq(float(back["sun"]["to_star"][2]), -0.8, 0.0001)


func test_nothing_is_written_without_a_sky() -> void:
	assert_eq(LightExport.write(null, {}), ERR_UNCONFIGURED)
	assert_eq(LightExport.write(Environment.new(), {}), ERR_UNCONFIGURED, "a lighting with no sky has none to give")
