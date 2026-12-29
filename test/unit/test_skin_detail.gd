extends GutTest
## The skin's details (CharacterAppearance.SKIN_DETAILS, human_skin_detail.gdshaderinc): they travel in the
## look (version 3), a look of version 2 gets defaults that suit its age and tone, they never rebuild the
## body, and HumanAppearance hands them to the skin's shaders. So do its flaws (SKIN_FLAWS, version 8).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_skin_detail.gd -gexit

const PUPPET := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"


func before_all() -> void:
	HumanBuilder.generate_lods = false


func after_all() -> void:
	HumanBuilder.generate_lods = true


func test_details_travel_in_the_look() -> void:
	var a: CharacterAppearance = CharacterAppearance.preset("default_male")
	var values := [0.8, 0.1, 0.65, 0.4, 0.9, 0.2]
	for i in CharacterAppearance.SKIN_DETAILS.size():
		a.set(CharacterAppearance.SKIN_DETAILS[i], values[i])
	var b: CharacterAppearance = CharacterAppearance.decode(a.encode())
	assert_not_null(b)
	for i in CharacterAppearance.SKIN_DETAILS.size():
		assert_almost_eq(float(b.get(CharacterAppearance.SKIN_DETAILS[i])), values[i], 0.5 / 255.0, String(CharacterAppearance.SKIN_DETAILS[i]))
	assert_eq(a.to_bytes()[0], CharacterAppearance.VERSION)
	var flaws := [0.7, 0.3, 1.0, 0.15]
	for i in CharacterAppearance.SKIN_FLAWS.size():
		a.set(CharacterAppearance.SKIN_FLAWS[i], flaws[i])
	b = CharacterAppearance.decode(a.encode())
	for i in CharacterAppearance.SKIN_FLAWS.size():
		assert_almost_eq(float(b.get(CharacterAppearance.SKIN_FLAWS[i])), flaws[i], 0.5 / 255.0, String(CharacterAppearance.SKIN_FLAWS[i]))
	assert_eq(a.shape_hash(), CharacterAppearance.preset("default_male").shape_hash(), "no new body for a scar")


func test_details_are_colours_not_shape() -> void:
	var a: CharacterAppearance = CharacterAppearance.random(5)
	var b: CharacterAppearance = a.duplicate_appearance()
	b.freckles = 1.0 - a.freckles
	b.wrinkles = 1.0 - a.wrinkles
	assert_eq(a.shape_hash(), b.shape_hash(), "no new body for a freckle")
	assert_ne(a.look_hash(), b.look_hash())


func test_a_version_2_look_gets_details_that_suit_it() -> void:
	var a: CharacterAppearance = CharacterAppearance.random(9)
	a.macros["age"] = HumanMacros.age_of(70.0)
	var v3: PackedByteArray = a.to_bytes()
	# The same look as version 2 wrote it: no skin details, its slider count at byte 30, nothing after the sliders.
	var v2 := PackedByteArray()
	v2.append_array(v3.slice(0, 30))
	v2.append_array(v3.slice(CharacterAppearance.HEADER_BYTES - 1, v3.size() - 1 - 3 * a.garments.size()))  # no garments
	v2[0] = 2
	var old: CharacterAppearance = CharacterAppearance.from_bytes(v2)
	assert_not_null(old, "a version 2 look is still read")
	assert_eq(old.to_bytes().slice(1, 16), a.to_bytes().slice(1, 16), "the same body")
	assert_eq(old.modifiers, a.modifiers)
	assert_gt(old.wrinkles, 0.5, "a 70-year-old gets lines")
	var young: CharacterAppearance = CharacterAppearance.preset("default_female")
	assert_lt(young.wrinkles, 0.2, "a 28-year-old only faint ones")


# Was (2026-12-28): a woman past thirty had the lines of a man up to twelve years older, the forehead's too, which women have fewer of.
func test_a_woman_and_a_man_are_not_lined_alike() -> void:
	var old: float = CharacterAppearance.wrinkles_at(60.0)
	var depths: Array[PackedFloat32Array] = [ComplexionMaps.line_depths(old, 1.0, -1), ComplexionMaps.line_depths(old, -1.0, -1)]
	assert_gt(depths[1][0], depths[0][0] * 1.4, "a man's forehead is more lined")
	assert_gt(depths[0][8], depths[1][8] * 1.5, "a woman's mouth, under its corners")
	# At the same age, lines come later on black, East Asian and South Asian skins.
	var usual: PackedFloat32Array = depths[0]
	for kin: Vector3 in [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]:
		var theirs: PackedFloat32Array = ComplexionMaps.line_depths(old, 1.0, -1, kin)
		assert_lt(theirs[2], usual[2] * 0.75, "fewer at the eyes' corners (%s)" % kin)
		assert_almost_eq(theirs[7], usual[7], 1e-6, "the neck says nothing of it")


func test_random_freckles_go_with_fair_skin() -> void:
	var dark_freckled: int = 0
	var fair: int = 0
	var fair_freckled: int = 0
	for seed_value in 300:
		var a: CharacterAppearance = CharacterAppearance.random(seed_value)
		if a.skin_tone > 0.5 and a.freckles > 0.0:
			dark_freckled += 1
		if a.skin_tone < 0.15:
			fair += 1
			fair_freckled += 1 if a.freckles > 0.0 else 0
	assert_eq(dark_freckled, 0, "no freckles drawn on a dark skin")
	assert_gt(fair_freckled, 0, "some fair people are freckled (%d of %d)" % [fair_freckled, fair])


# The lips' colour was painted 3 mm inside the mouth, and the lids' wet rims were nowhere.
func test_the_regions_map_knows_the_lips_and_the_lids() -> void:
	var map: Image = (load("res://assets/_universe/characters/human/skin/skin_detail_face_regions.webp") as Texture2D).get_image()
	if map.is_compressed():
		map.decompress()
	var at := func(u: float, v: float) -> Color: return map.get_pixel(int(u * map.get_width()), int(v * map.get_height()))
	assert_lt(at.call(0.5, 0.612).a, 0.1, "the upper lip")
	assert_lt(at.call(0.5, 0.665).a, 0.1, "the lower lip")
	for spot: Vector2 in [Vector2(0.32, 0.5), Vector2(0.68, 0.5), Vector2(0.5, 0.25)]:
		assert_gt(at.call(spot.x, spot.y).a, 0.9, "marks may be anywhere at %s" % spot)
		assert_lt(at.call(spot.x, spot.y).b, 0.1, "no lid at %s" % spot)
	assert_between(at.call(0.345, 0.35).b, 0.3, 0.7, "the upper lid's thin skin")
	assert_gt(at.call(0.345, 0.374).b, 0.9, "wet between the lashes")
	# The skin's square is four times narrower than the head behind it: a mole there was a dash two centimetres long.
	for spot: Vector2 in [Vector2(0.03, 0.4), Vector2(0.97, 0.4), Vector2(0.5, 0.8)]:
		assert_between(at.call(spot.x, spot.y).a, 0.45, 0.55, "no mole behind the head nor under the chin, at %s" % spot)


# Was (2026-12-27): the smile of a face of twenty drew the lines of one of fifty from the corners of its mouth to its jaw.
func test_a_smile_folds_the_cheeks_down_to_the_mouth_and_no_lower() -> void:
	var map: Image = (load("res://assets/_universe/characters/human/skin/skin_detail_face_line_zones.webp") as Texture2D).get_image()
	if map.is_compressed():
		map.decompress()
	for u: float in [0.4, 0.62]:
		var at := func(v: float) -> float: return map.get_pixel(int(u * map.get_width()), int(v * map.get_height())).a
		assert_gt(at.call(0.55), 0.9, "from the nose to the mouth's corner")
		assert_almost_eq(at.call(0.67), 0.0, 0.01, "from there to the jaw")
	assert_almost_eq(map.get_pixel(map.get_width() / 2, int(0.64 * map.get_height())).a, 0.0, 0.01, "nor the lips")


func test_the_shaders_get_them() -> void:
	var puppet: Node3D = (load(PUPPET) as PackedScene).instantiate()
	add_child_autofree(puppet)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var a: CharacterAppearance = CharacterAppearance.preset("default_male")
	a.freckles = 0.6
	a.foundation = 0.4
	a.scars = 0.8
	a.modifiers[CharacterAppearance.modifier_id(CharacterAppearance.CHIN_CLEFT)] = 0.7
	looks.set_appearance_now(a)
	for mesh: MeshInstance3D in [looks.body_mesh(), looks.head_mesh()]:
		var detail: Vector4 = mesh.get_instance_shader_parameter(&"skin_detail")
		assert_almost_eq(detail.x, 0.6, 0.01, "freckles")
		assert_almost_eq(detail.z, 0.7, 0.01, "the dimple of their chin")
		var marks: Vector4 = mesh.get_instance_shader_parameter(&"skin_marks")
		assert_almost_eq(marks.x, 0.4, 0.01, "the foundation over their pores")
		assert_between(marks.z, 0.0, 1.0, "the person's seed")
		var flaws: Vector4 = mesh.get_instance_shader_parameter(&"skin_flaws")
		assert_almost_eq(flaws.z, 0.8, 0.01, "scars")
		assert_true((mesh.get_instance_shader_parameter(&"skin_hue") as Vector3).is_equal_approx(a.skin_hue()), "the skin's own hue")
	var face: ShaderMaterial = CharacterMaterials.human_material(&"Face", a) as ShaderMaterial
	assert_not_null(face.get_shader_parameter(&"region_texture"))
	assert_not_null(face.get_shader_parameter(&"line_maps"), "the lines of a face")
	assert_not_null(face.get_shader_parameter(&"line_zone_texture"), "and which of them an expression deepens")
	var far: ShaderMaterial = CharacterMaterials.human_material(&"Face", a, false) as ShaderMaterial
	assert_not_null(far.get_shader_parameter(&"region_texture"), "from afar too: redness, shadows, tone")
