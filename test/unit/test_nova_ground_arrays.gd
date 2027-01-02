extends GutTest
## The ground's texture arrays keep the blocks the import compressed (NovaBody._compressed_layers): worked out again in
## RGBA8, those of tarsis_3 and tarsis_4 took 450 MB of the card (2027-01-02).

const SIDE := NovaBody.TEX_SIZE
const GREY := Color(0.5, 0.5, 0.5)


## A DXT1 image of [param side] pixels with its mipmaps, every byte of a level that level's number.
func _blocks(side: int, format := Image.FORMAT_DXT1) -> Image:
	var empty := Image.create_empty(side, side, true, format)
	var data := empty.get_data()
	for level in empty.get_mipmap_count() + 1:
		var end := empty.get_mipmap_offset(level + 1) if level < empty.get_mipmap_count() else data.size()
		for at in range(empty.get_mipmap_offset(level), end, 4096):
			data[at] = level
	return Image.create_from_data(side, side, true, format, data)


func test_a_layer_of_the_right_size_is_kept_as_it_is() -> void:
	var source := _blocks(SIDE)
	var layers := NovaBody._compressed_layers([source] as Array[Image])
	assert_eq(layers.size(), 1)
	assert_eq(layers[0].get_data(), source.get_data())


func test_a_larger_one_gives_its_mipmap_of_that_size_and_the_next() -> void:
	var source := _blocks(SIDE * 4)
	var layers := NovaBody._compressed_layers([source, _blocks(SIDE * 2), _blocks(SIDE)] as Array[Image])
	assert_eq(layers.size(), 3)
	for layer in layers:
		assert_eq(Vector2i(layer.get_width(), layer.get_height()), Vector2i(SIDE, SIDE))
		assert_eq(layer.get_format(), Image.FORMAT_DXT1)
		assert_true(layer.has_mipmaps())
	assert_eq(layers[0].get_data()[0], 2, "the third level of an image four times as wide")
	assert_eq(layers[1].get_data()[0], 1)
	assert_eq(layers[0].get_data(), source.get_data().slice(source.get_mipmap_offset(2)))


func test_what_cannot_be_kept_is_left_to_the_other_way() -> void:
	var right := _blocks(SIDE)
	var raw := Image.create_empty(SIDE, SIDE, true, Image.FORMAT_RGB8)
	var bare := Image.create_empty(SIDE, SIDE, false, Image.FORMAT_DXT1)
	for odd: Image in [null, raw, bare, _blocks(SIDE, Image.FORMAT_RGTC_RG), _blocks(SIDE >> 1)]:
		assert_eq(NovaBody._compressed_layers([right, odd] as Array[Image]), [] as Array[Image])
	assert_eq(NovaBody._compressed_layers([] as Array[Image]), [] as Array[Image])


func test_an_array_of_two_formats_still_has_all_its_layers() -> void:
	var sand := "res://assets/_universe/_shared/materials/mat_ground_sand_055/tex_ground_sand_055_"
	var made := NovaBody._texture_arrays([["kept", PackedStringArray([sand + "albedo.png", sand + "orh.png"]), GREY],
			["none", PackedStringArray(), GREY], ["mixed", PackedStringArray([sand + "albedo.png", sand + "normal.png"]), GREY]])
	assert_eq((made.kept as Texture2DArray).get_format(), Image.FORMAT_DXT1)
	assert_eq((made.kept as Texture2DArray).get_layers(), 2)
	assert_eq((made.none as Texture2DArray).get_layers(), 1)
	assert_eq((made.mixed as Texture2DArray).get_format(), Image.FORMAT_RGBA8)
	assert_eq((made.mixed as Texture2DArray).get_layers(), 2)


## One raw texture among them, and the whole array is in RGBA8 again: eight times as large.
func test_the_ground_textures_of_the_planets_are_compressed_alike() -> void:
	var shared := _profiles("res://nova/archetypes")
	var keys := {"albedo": NovaBody.ALBEDO_KEYS, "normal": NovaBody.NORMAL_KEYS, "orh": NovaBody.ORH_KEYS}
	for body: String in ["tarsis_3", "tarsis_4"]:
		for kind: String in keys:
			var paths := PackedStringArray()
			for file in _profiles("res://nova/bodies/" + body) + shared:
				var values: Dictionary = (load(file) as NovaProfile).values
				for key: String in keys[kind]:
					var path := str(values.get(key, ""))
					if path != "" and not paths.has(path):
						paths.append(path)
			assert_gt(paths.size(), 0, "%s names its %s" % [body, kind])
			var formats := {}
			for path in paths:
				var image := (load(path) as Texture2D).get_image()
				formats[image.get_format()] = path
				assert_true(image.is_compressed() and image.has_mipmaps(), "%s: import it compressed, with mipmaps" % path)
			assert_eq(formats.size(), 1, "one format for the %s of %s: %s" % [kind, body, formats])


func _profiles(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for file in ResourceLoader.list_directory(dir):
		if file.ends_with("/"):
			out.append_array(_profiles(dir.path_join(file)))
		elif file.ends_with(".tres"):
			out.append(dir.path_join(file))
	return out
