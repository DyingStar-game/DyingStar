extends GutTest
## The game's daylight numbers (scenes/common/game_look.gd) are read by the running game (AtmosphereRenderer,
## PlayerSunLight) and by the editor's Asset TurnTable, which lights assets as the game would. These checks pin
## what those numbers give, that the game's classes still hand out the same values through them, and that the
## TurnTable's game lighting feeds the sky shader every constant it declares (a uniform added to the sky later
## must be added to the TurnTable too, or listed here as left at its default on purpose).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_game_look.gd -gexit

const GameLook := preload("res://scenes/common/game_look.gd")
const Lighting := preload("res://addons/dyingstar/turntable/turntable_lighting.gd")
const SANDBOX := "res://scenes/planet/atmospheres/tarsis_3.tres"
## Sky uniforms the TurnTable leaves at the shader's default, and why.
const LEFT_AT_DEFAULT := {
	"cubemap_view_steps": "the radiance cubemap's own step count, the game does not push it either",
	"cubemap_light_steps": "same",
	"star_wash": "the game does not push it either",
	"clouds_on": "no clouds in the editor: off",
	"cloud_dome": "read only with clouds_on",
	"transmittance_lut": "no table in the editor: use_transmittance_lut is off",
	"star_limb_u": "the default is Tarsis's star (tarsis_alpha.tres, test_star_view.gd)",
	"star_limb_a": "same",
	"star_planck_k": "same",
	"star_temperature_k": "same",
	"star_granule": "same",
	"star_frame": "a star without spots looks the same from every side",
	"star_spots": "no spots: star_spot_count is 0",
	"star_spot_count": "same",
	"star_clock": "the granules hold still",
	"star_up": "the air's flattening of the disc is off: star_squash is 1",
	"star_squash": "same",
	"star_store": "the solar filter's, never on there",
	"orbit_haze": "whole by default: OrbitView alone lowers it, over a body seen from an orbit",
	"orbit_bounce": "same",
}


func test_the_game_classes_hand_out_the_shared_numbers() -> void:
	assert_eq(AtmosphereRenderer.LOOK_EXPOSURE, GameLook.LOOK_EXPOSURE)
	assert_eq(AtmosphereRenderer.LOOK_SATURATION, GameLook.LOOK_SATURATION)
	assert_eq(AtmosphereRenderer.LOOK_CONTRAST, GameLook.LOOK_CONTRAST)
	assert_eq(PlayerSunLight.star_tint(Color(0.5, 0.4, 0.2)), GameLook.star_tint(Color(0.5, 0.4, 0.2)))
	var to_star := Vector3(0.3, 0.8, -0.5).normalized()
	assert_eq(PlayerSunLight.aim_basis(to_star, Vector3.UP, Vector3.RIGHT), GameLook.aim_basis(to_star, Vector3.UP, Vector3.RIGHT))


func test_apply_look_is_the_teams_agx() -> void:
	var env := Environment.new()
	GameLook.apply_look(env)
	assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_AGX)
	assert_almost_eq(env.tonemap_exposure, GameLook.LOOK_EXPOSURE, 1e-6, "stored as a 32-bit float")
	assert_true(env.adjustment_enabled)


func test_star_tint_keeps_the_hue_and_hands_the_brightness_to_the_energy() -> void:
	var tint := GameLook.star_tint(Color(0.6, 0.3, 0.15))
	assert_almost_eq(tint.r, 1.0, 1e-6)
	assert_almost_eq(tint.g, 0.5, 1e-6)
	assert_eq(GameLook.star_tint(Color.BLACK), Color.WHITE, "no light at all: no hue to keep")


func test_aim_basis_points_the_light_from_the_source() -> void:
	var to_star := Vector3(0.2, 0.9, 0.4).normalized()
	var basis := GameLook.aim_basis(to_star, Vector3.UP, Vector3.RIGHT)
	assert_almost_eq(basis.z.distance_to(to_star), 0.0, 1e-6, "a DirectionalLight shines along -Z")
	var overhead := GameLook.aim_basis(Vector3.UP, Vector3.UP, Vector3.RIGHT)
	assert_almost_eq(overhead.determinant(), 1.0, 1e-5, "straight overhead stays a proper rotation")


func test_the_sun_over_sandbox_dims_and_reddens_toward_the_horizon() -> void:
	var profile: AtmosphereProfile = load(SANDBOX)
	var high: Dictionary = GameLook.sun_light(profile, 5634.0, sin(deg_to_rad(60.0)))
	var low: Dictionary = GameLook.sun_light(profile, 5634.0, sin(deg_to_rad(3.0)))
	var night: Dictionary = GameLook.sun_light(profile, 5634.0, sin(deg_to_rad(-5.0)))
	assert_lt(float(high["energy"]), GameLook.SUN_ENERGY + 1e-4, "the air only takes away")
	assert_gt(float(high["energy"]), float(low["energy"]), "lower star, longer path through the air")
	assert_lt((low["color"] as Color).b, (high["color"] as Color).b, "the low sun is redder")
	assert_almost_eq(float(night["energy"]), 0.0, 1e-4, "below the horizon the planet is in the way")


func test_sky_exposure_maps_the_star_onto_the_light() -> void:
	var profile: AtmosphereProfile = load(SANDBOX)
	assert_almost_eq(GameLook.sky_exposure(profile, 2.0), PI * 2.0 / profile.star_irradiance, 1e-9)


func test_the_turntable_game_lighting_feeds_every_sky_constant() -> void:
	# Kept out of the tree: a headless run renders nothing, and only the material built matters here.
	var stage: SubViewport = autofree(SubViewport.new())
	stage.world_3d = World3D.new()
	var lighting := Lighting.new(stage)
	lighting.mode = Lighting.GAME
	lighting.apply()
	var sky := stage.world_3d.environment.sky
	assert_not_null(sky, "the game lighting draws the game's sky")
	var material := sky.sky_material as ShaderMaterial
	var unset: PackedStringArray = []
	for uniform: Dictionary in material.shader.get_shader_uniform_list():
		var uniform_name := String(uniform["name"])
		if material.get_shader_parameter(uniform_name) == null and not LEFT_AT_DEFAULT.has(uniform_name):
			unset.append(uniform_name)
	assert_eq(unset, PackedStringArray(), "sky uniforms the TurnTable does not set: %s" % ", ".join(unset))
