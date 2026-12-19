extends GutTest

## Every body draws its ground with one Texture2DArray of detail layers (PlanetData.get_detail_texture_array): they
## read the same PNGs, and their terrain material is one file they share (terrain_biome.tres). One array per body
## used to be pushed into that material in turn, each replacing the last.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_detail_texture_array_shared.gd

const TERRAIN_MATERIAL := "res://assets/_universe/environment/terrain/terrain_biome.tres"


func test_two_bodies_share_one_detail_array() -> void:
	var a := PlanetData.new()
	var b := PlanetData.new()
	var array_a: Texture2DArray = a.get_detail_texture_array()
	var array_b: Texture2DArray = b.get_detail_texture_array()
	assert_not_null(array_a)
	assert_same(array_a, array_b, "one array for every body")
	assert_eq(array_a.get_layers(), PlanetData.DETAIL_TEXTURE_NAMES.size())


func test_the_shared_material_keeps_the_one_array() -> void:
	var material := load(TERRAIN_MATERIAL) as ShaderMaterial
	var a := PlanetData.new()
	a.terrain_material = material
	var b := PlanetData.new()
	b.terrain_material = material
	var array: Texture2DArray = a.get_detail_texture_array()
	b.get_detail_texture_array()
	assert_same(material.get_shader_parameter("detail_textures"), array)
