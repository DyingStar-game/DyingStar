extends GutTest
## The biomes are in the chunk cache key (PlanetData.biome_signature, "_bm" in PlanetTerrain's key): a biome
## added or tuned in what a mesh bakes re-keys the cache, a gameplay or audio field does not.


func _with(bd: BiomeDefinition) -> String:
	var data := PlanetData.new()
	data.biome_definitions = [bd]
	return data.biome_signature()


func _biome() -> BiomeDefinition:
	var bd := BiomeDefinition.new()
	bd.biome_type = "test-biome"
	bd.color = Color(0.5, 0.4, 0.3)
	return bd


func test_a_baked_field_re_keys_the_cache() -> void:
	var base := _with(_biome())
	assert_ne(base, "")
	assert_eq(_with(_biome()), base, "the same biome, the same key")
	var tinted := _biome()
	tinted.color = Color(0.5, 0.4, 0.31)
	assert_ne(_with(tinted), base, "its colour is in the vertices")
	var bumpy := _biome()
	bumpy.relief_max_m = 2.0
	assert_ne(_with(bumpy), base, "its relief is in the ground")


func test_gameplay_and_audio_fields_do_not() -> void:
	var base := _with(_biome())
	var other := _biome()
	other.wind_strength = 2.0
	other.movement_speed_factor = 0.5
	other.display_name = "Renamed"
	other.default_vegetation_density = 0.7
	assert_eq(_with(other), base)


func test_a_new_biome_re_keys_the_cache() -> void:
	var data := PlanetData.new()
	var before := data.biome_signature()
	data.biome_definitions = [_biome()]
	assert_ne(data.biome_signature(), before)
