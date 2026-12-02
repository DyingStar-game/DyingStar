extends GutTest
## The medium pass (MediumPass, medium.gdshader) draws the dust walls and a volcano's smoke in one pass where they
## overlap on the screen, from numbers it copies off their own materials: each wall's ground maps go into one band of
## a stacked texture, and the shader reads wall k's band only.

const MediumPassScript := preload("res://scenes/player/medium_pass.gd")


func test_a_wall_s_ground_map_goes_into_its_own_band() -> void:
	var size: Vector2i = MediumPassScript.GROUND_SIZE
	var stack := Image.create_empty(size.x, size.y * MediumPassScript.WALLS, false, Image.FORMAT_RF)
	var map := Image.create_empty(size.x, size.y, false, Image.FORMAT_RF)
	map.fill(Color(1234.0, 0.0, 0.0))
	map.set_pixel(5, 7, Color(42.0, 0.0, 0.0))
	MediumPassScript._band(stack, map, 2, size, Image.FORMAT_RF)
	assert_almost_eq(stack.get_pixel(5, 2 * size.y + 7).r, 42.0, 1e-3, "its texel at the same place in band 2")
	assert_almost_eq(stack.get_pixel(0, 2 * size.y).r, 1234.0, 1e-3, "band 2 starts its rows")
	assert_almost_eq(stack.get_pixel(0, 2 * size.y - 1).r, 0.0, 1e-3, "band 1 untouched")
	assert_almost_eq(stack.get_pixel(0, 3 * size.y).r, 0.0, 1e-3, "band 3 untouched")


func test_a_flat_map_fills_its_band() -> void:
	# Before its ground is read, a wall's map is a single texel (WallGround): the whole band takes it.
	var size: Vector2i = MediumPassScript.GROUND_SIZE
	var stack := Image.create_empty(size.x, size.y * MediumPassScript.WALLS, false, Image.FORMAT_RF)
	var flat := Image.create_empty(1, 1, false, Image.FORMAT_RF)
	flat.fill(Color(1500.0, 0.0, 0.0))
	MediumPassScript._band(stack, flat, 0, size, Image.FORMAT_RF)
	assert_almost_eq(stack.get_pixel(size.x - 1, size.y - 1).r, 1500.0, 1e-3)
	assert_almost_eq(stack.get_pixel(0, size.y).r, 0.0, 1e-3, "the next band untouched")


func test_the_pass_and_its_includes_hold_as_many_walls() -> void:
	var include := FileAccess.get_file_as_string("res://scenes/planet/weather/wall_medium.gdshaderinc")
	assert_string_contains(include, "const int WALLS = %d;" % MediumPassScript.WALLS)
	assert_string_contains(include, "const int WALL_SPARKS = %d;" % MediumPassScript.SPARKS)
	assert_string_contains(include, "uniform vec4 wall_sparks[%d];" % (MediumPassScript.WALLS * MediumPassScript.SPARKS))
	assert_string_contains(include, "const float WALL_GROUND_ROWS = %d.0;" % MediumPassScript.GROUND_SIZE.y)
	assert_string_contains(include, "const float WALL_COLOUR_ROWS = %d.0;" % MediumPassScript.COLOUR_SIZE.y)
	assert_eq(WallGround.SIZE, MediumPassScript.GROUND_SIZE, "a wall's height map, as WallGround reads it")
	assert_eq(WallGround.COLOUR_SIZE, MediumPassScript.COLOUR_SIZE, "a wall's colour map")


func test_the_plume_numbers_it_copies_exist_in_the_pass() -> void:
	var include := FileAccess.get_file_as_string(
			"res://assets/_universe/environment/terrain/volcano/plume_medium.gdshaderinc")
	for key: String in MediumPassScript.PLUME_COPIED:
		assert_string_contains(include, " plume_%s" % key, "plume_%s is declared" % key)
