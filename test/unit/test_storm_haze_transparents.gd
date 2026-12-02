extends GutTest
## Transparent effects lay the air and the storm's dust over themselves (air_between.gdshaderinc): the aerial
## pass hazes only what wrote depth, and in a storm the volcano's smoke, the dust walls and hair stood out crisp
## and bright through a haze that hid the volcano itself (preprod, 2026-12-01).

const PLUME := preload("res://scenes/planet/volcano/volcano_plume.gd")

## The effects that composite the air themselves, and the script that hands their material to share_air.
const USERS := {
	"res://assets/_universe/environment/terrain/volcano/plume.gdshader": "res://scenes/planet/volcano/volcano_plume.gd",
	"res://scenes/planet/weather/dust_wall_volume.gdshader": "res://scenes/planet/weather/weather_phenomena.gd",
	"res://scenes/planet/weather/dust_devil.gdshader": "res://scenes/planet/weather/weather_phenomena.gd",
	"res://scenes/planet/weather/dust_bolt.gdshader": "res://scenes/planet/weather/dust_sparks.gd",
	"res://scenes/_universe/environment/medium.gdshader": "res://scenes/player/medium_pass.gd",
	"res://assets/_universe/characters/human/shaders/human_hair.gdshader":
			"res://scenes/_universe/characters/human/character_materials.gd",
	"res://assets/_universe/characters/human/shaders/human_hair_strands.gdshader":
			"res://scenes/_universe/characters/human/character_materials.gd",
	"res://assets/_universe/characters/human/shaders/human_hair_shell.gdshader":
			"res://scenes/_universe/characters/human/character_materials.gd",
	"res://assets/_universe/characters/human/shaders/human_hair_scalp.gdshader":
			"res://scenes/_universe/characters/human/character_materials.gd",
}


func test_clear_air_leaves_the_smokes_light_alone() -> void:
	var sun := Vector3(1.9, 1.8, 1.65)
	var sky := Vector3(0.6, 0.66, 0.75)
	var lit: Array = PLUME.through_dust(sun, sky, {"beam": 1.0, "overcast": 0.0, "hue": Vector3.ONE})
	assert_eq(lit[0], sun, "the sun as it was")
	assert_eq(lit[1], sky, "the sky as it was")


func test_a_storm_dims_the_sun_and_turns_the_sky_to_the_dusts_glow() -> void:
	var sun := Vector3(1.9, 1.8, 1.65)
	var sky := Vector3(0.6, 0.66, 0.75)
	var hue := Vector3(1.0, 0.8, 0.6)
	var lit: Array = PLUME.through_dust(sun, sky, {"beam": 0.2, "overcast": 1.0, "hue": hue})
	assert_almost_eq((lit[0] as Vector3).x, sun.x * 0.2, 1e-5, "the beam is what the dust lets through")
	var glow: Vector3 = lit[1]
	assert_almost_eq(glow.y / glow.x, hue.y / hue.x, 1e-5, "the sky is in the dust's hue")
	assert_gt(glow.x, (sky.x + sky.y + sky.z) / 3.0, "fed by the sunlight the dust stopped")


func test_a_material_joins_the_air_once() -> void:
	var material := ShaderMaterial.new()
	var before: int = AtmosphereRenderer._air_new.size()
	AtmosphereRenderer.share_air(material)
	AtmosphereRenderer.share_air(material)
	assert_eq(AtmosphereRenderer._air_new.size(), before + 1, "handed twice, listed once")
	AtmosphereRenderer._air_new.resize(before)


func test_every_transparent_effect_lays_the_air_and_shares_it() -> void:
	for shader_path: String in USERS:
		var code: String = FileAccess.get_file_as_string(shader_path)
		assert_string_contains(code, "air_between.gdshaderinc", "%s includes the air" % shader_path.get_file())
		assert_string_contains(code, "air_between(", "%s lays it" % shader_path.get_file())
		var script: String = FileAccess.get_file_as_string(USERS[shader_path])
		assert_string_contains(script, "AtmosphereRenderer.share_air(",
				"%s hands its material to share_air" % USERS[shader_path].get_file())


## A lamp's beam lights the dust a few metres from the eye: the aerial pass lays it over the ground and the sky.
## Laid over a transparent effect as well, the volcano's smoke 40 km away turned grey wherever a torch was lit,
## the sky beside it staying black (2026-12-02). Neither the effects' march nor the table they read takes lamps.
func test_the_effects_air_takes_no_lamps() -> void:
	var code: String = FileAccess.get_file_as_string("res://scenes/_universe/environment/air_between.gdshaderinc")
	assert_string_contains(code, "dust_march_lamps(world_dir, distance, frag_coord, false,", "the march without lamps")
	assert_false(code.contains("dust_march(world_dir"), "never the march that adds them")
	assert_false(code.contains("dust_lamps("), "nor the lamps on their own")
	var renderer: String = FileAccess.get_file_as_string("res://scenes/player/atmosphere_renderer.gd")
	assert_eq(renderer.count("begins_with(\"dust_light\")"), 2, "the table gets no lamps, sent or replayed")
