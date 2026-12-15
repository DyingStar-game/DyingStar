extends GutTest
## The corundum crack network painted by the ground shader where a chunk is too coarse to carve it
## (terrain_biome.gdshaderinc, crack_paint; PlanetData.apply_crack_paint, PlanetChunk's CUSTOM0.w).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crack_paint.gd

const SHADER := "res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader"


func _material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHADER)
	return m


func test_a_corundum_body_gives_its_network_to_the_ground() -> void:
	var data := PlanetData.new()
	data.corundum_default_biome = true
	data.radius = 6356000.0
	data.crack_spacing_m = 4000.0
	data.crack_width_m = 250.0
	data.crack_depth_m = 180.0
	var m := _material()
	data.apply_crack_paint(m)
	assert_eq(float(m.get_shader_parameter("crack_paint")), 1.0, "the paint is on")
	assert_eq(float(m.get_shader_parameter("crack_width_m")), 250.0, "the carve's width")
	assert_eq(float(m.get_shader_parameter("crack_spacing_m")), 4000.0, "the carve's spacing")
	assert_eq(int(m.get_shader_parameter("crack_seed")), data.crack_noise().seed_value, "the carve's own noise")


func test_a_body_without_the_network_is_left_alone() -> void:
	var data := PlanetData.new()
	data.corundum_default_biome = false
	var m := _material()
	data.apply_crack_paint(m)
	assert_null(m.get_shader_parameter("crack_paint"), "nothing painted")
