extends GutTest

## PhotoSeed: what chance decides of people nobody knows is the photo's, or most people's, on a character made from one.


# A woman of 32 made from her photo had the crow's feet of one of 50: drawn by chance, twice as deep as most people's.
func test_the_lines_of_a_photo_s_character_are_the_photo_s_or_most_people_s() -> void:
	var told := PackedFloat32Array([1.0, 0.0, -0.8, 0.3, 0.0, 0.7, 0.0, 0.0, -0.5])
	for lines: PackedFloat32Array in [PackedFloat32Array(), told]:
		for from: int in [0, 700, 4294967290]:
			for smile: float in [0.0, 0.6]:
				var seed_value: int = PhotoSeed.of(from, smile, 0.0, lines)
				assert_eq(seed_value, PhotoSeed.of(from, smile, 0.0, lines), "the same each time")
				assert_between(seed_value, 0, 0xFFFFFFFF, "a seed a look can keep")
				for zone: int in told.size():
					var asked: float = lines[zone] if zone < lines.size() else 0.0
					assert_almost_eq(log(ComplexionMaps.own_lines(zone, seed_value % ComplexionMaps.SEEDS)), asked, 0.55, "zone %d" % zone)
	var by_chance: float = 0.0
	for zone: int in told.size():
		by_chance = maxf(by_chance, absf(log(ComplexionMaps.own_lines(zone, 700))))
	assert_gt(by_chance, 0.7, "where chance alone goes further")


# One face in seven is given a sad temper, one in eight a stern one: a woman who smiled on her photo could be either.
func test_it_rests_in_the_temper_of_the_photo() -> void:
	for from: int in [3, 911, 123456789]:
		assert_lt(FaceLife.temper_of(PhotoSeed.of(from, 0.0)).length(), 0.06, "no smile, no temper")
		var smiling: Vector3 = FaceLife.temper_of(PhotoSeed.of(from, 0.6))
		assert_almost_eq(smiling.x, 0.12, 0.04, "a smile leaves something")
		assert_eq(Vector2(smiling.y, smiling.z), Vector2.ZERO, "neither sad nor stern")
		assert_gt(FaceLife.temper_of(PhotoSeed.of(from, 2.0)).x, 0.17, "a laugh as much as there is")


# Was (2026-12-27): chance decided of that too: a woman of 20 whose smile is even on her photo had one corner of the mouth 3 mm higher.
func test_it_smiles_as_evenly_as_the_photo() -> void:
	for from: int in [3, 911, 123456789]:
		for uneven: float in [0.0, 0.1, -0.15]:
			var halves: Vector2 = CharacterAppearance.lopsided_of(PhotoSeed.of(from, 0.6, uneven))
			assert_almost_eq(halves.x, uneven, 0.04, "the mouth's, from %d" % from)
			assert_almost_eq(halves.y, 0.0, 0.16, "the brows', from %d" % from)


# Let go, as heads are scanned, the corners of a mouth hang: a face of twenty looked sad, and past forty.
func test_a_face_is_held_without_digging_its_folds() -> void:
	assert_gt(float(FaceLife.HELD[&"smile"]), 0.1)
	assert_lt(float(FaceLife.HELD[&"smile"]), 0.3 * float(FaceLife.EXPRESSIONS[&"smile_shut"][&"smile"]), "far less than a smile")
