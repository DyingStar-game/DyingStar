extends GutTest
## CharacterAppearance: the replicated look. Its bytes must survive the trip, stay canonical (so two
## machines hash the same look the same), refuse what is not a look, keep every body adult, and draw the
## same random person from the same seed everywhere -- an NPC is drawn from its uuid on each client.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_character_appearance.gd -gexit


func test_round_trip_is_exact() -> void:
	for seed_value in 30:
		var a: CharacterAppearance = CharacterAppearance.random(seed_value)
		var text: String = a.encode()
		var b: CharacterAppearance = CharacterAppearance.decode(text)
		assert_not_null(b, "seed %d decodes" % seed_value)
		assert_true(a.equals(b), "seed %d: same look after the trip" % seed_value)
		assert_eq(b.encode(), text, "seed %d: same text after the trip" % seed_value)


func test_canonical_form_is_idempotent() -> void:
	var a := CharacterAppearance.new()
	a.macros["height"] = 1.7
	a.origins[0] = 4.0
	a.hair = 999
	a.garments = [[-4, 0], [100000, 3], [0, 999], [0, 1]]
	a.modifiers = {1: 0.0, 5: 2.0, 0: -0.5, 100000: 1.0}
	a.canonicalise()
	var once: PackedByteArray = a.to_bytes()
	a.canonicalise()
	assert_eq(a.to_bytes(), once, "canonicalising twice changes nothing")
	assert_gte(a.years(), 18.0, "adults only")
	assert_eq(a.macros["height"], 1.0)
	assert_eq(a.origins[0], 1.0)
	assert_eq(a.hair, CharacterAppearance.choice_count("hair") - 1)
	assert_eq(a.garments, [[0, 255]], "unknown garments and the second of a pair dropped, tint on a byte")
	assert_eq(a.modifiers.keys(), [0, 5], "zero and unknown sliders dropped, sorted")


func test_garbage_is_refused() -> void:
	for text in ["", "!!!!", "AAAA", "not base64 at all", "AQ", "A".repeat(400)]:
		assert_null(CharacterAppearance.decode(text), "'%s' is not a look" % text.left(20))
	var b: PackedByteArray = CharacterAppearance.random(1).to_bytes()
	b[0] = 99
	assert_null(CharacterAppearance.from_bytes(b), "unknown version refused")
	var short: PackedByteArray = CharacterAppearance.random(1).to_bytes()
	short.resize(short.size() - 1)
	assert_null(CharacterAppearance.from_bytes(short), "truncated slider list refused")


func test_a_version_4_look_still_reads() -> void:
	# Version 4 stored a cut of 10 bytes (no low hairline): the same look without its byte 46, at version 4.
	var a: CharacterAppearance = CharacterAppearance.random(7)
	a.hair = 1
	a.beard = 1
	a.cut.low_line = 0.0  # version 4 had none
	a.cut.flyaways = 0.0
	a.canonicalise()
	var v5: PackedByteArray = _without_garments(a)
	var v4: PackedByteArray = v5.slice(0, CharacterAppearance.HAIR_CUT_AT + HairCut.V4_BYTES) \
			+ v5.slice(CharacterAppearance.HAIR_CUT_AT + HairCut.BYTES)
	v4[0] = 4
	var back: CharacterAppearance = CharacterAppearance.from_bytes(v4)
	assert_not_null(back, "a version 4 look reads")
	assert_eq(back.cut.to_bytes(), a.cut.to_bytes(), "its hair")
	assert_eq(back.beard_cut.to_bytes(), a.beard_cut.to_bytes(), "its beard")
	assert_eq(back.modifiers, a.modifiers, "its sliders")
	assert_eq(back.cut.low_line, 0.0, "no low hairline")


func test_a_version_5_look_still_reads() -> void:
	# Version 5 stored a cut of 11 bytes (no flyaways): the same look without its byte 47, at version 5.
	var a: CharacterAppearance = CharacterAppearance.random(9)
	a.hair = 1
	a.beard = 1
	a.cut.low_line = 0.4
	a.cut.flyaways = 0.0
	a.canonicalise()
	var v6: PackedByteArray = _without_garments(a)
	var v5: PackedByteArray = v6.slice(0, CharacterAppearance.HAIR_CUT_AT + HairCut.V5_BYTES) \
			+ v6.slice(CharacterAppearance.HAIR_CUT_AT + HairCut.BYTES)
	v5[0] = 5
	var back: CharacterAppearance = CharacterAppearance.from_bytes(v5)
	assert_not_null(back, "a version 5 look reads")
	assert_eq(back.cut.to_bytes(), a.cut.to_bytes(), "its hair, its low hairline kept")
	assert_eq(back.beard_cut.to_bytes(), a.beard_cut.to_bytes(), "its beard")
	assert_eq(back.modifiers, a.modifiers, "its sliders")


## [param a]'s bytes as version 7 wrote them (its version byte to set): no seed nor flaws after the beard's settings, and the lengths of its
## hair and of its beard, whole, where their greys are now.
func _before_the_skins_seed(a: CharacterAppearance) -> PackedByteArray:
	var b: PackedByteArray = a.to_bytes()
	b[24] = 255
	b[28] = 255
	return b.slice(0, CharacterAppearance.SKIN_SEED_AT) + b.slice(CharacterAppearance.HEADER_BYTES - 1)


## The same with no garments after the sliders, as versions 6 and before ended.
func _without_garments(a: CharacterAppearance) -> PackedByteArray:
	var b: PackedByteArray = _before_the_skins_seed(a)
	return b.slice(0, b.size() - 1 - 3 * a.garments.size())


func test_a_version_7_look_keeps_its_marks_where_they_were() -> void:
	for s in 20:
		# (as version 7 could show it: brows may lie lower since)
		var a: CharacterAppearance = CreatorLimits.limit(CharacterAppearance.random(s), 1.0, true)
		a.blemishes = 0.6  # which it cannot tell
		a.skin_seed = 12345
		var v7: PackedByteArray = _before_the_skins_seed(a)
		v7[0] = 7
		var back: CharacterAppearance = CharacterAppearance.from_bytes(v7)
		assert_not_null(back, "a version 7 look reads")
		assert_eq(back.modifiers, a.modifiers, "its sliders")
		assert_eq(back.garments, a.garments, "its garments")
		assert_almost_eq(back.brow_density, CharacterAppearance.BROWS_BEFORE, 0.5 / 255.0, "as much brow as it had")
		for flaw in CharacterAppearance.SKIN_FLAWS:
			assert_eq(float(back.get(flaw)), 0.0, "no %s" % flaw)
		# What its marks were laid out by: the hash of its shape, as version 7 worked it out.
		var g_at: int = 57 + 2 * v7[56]
		var shape: PackedByteArray = v7.slice(1, 16) + v7.slice(20, 21) + v7.slice(24, 29) + PackedByteArray([0]) \
				+ v7.slice(36, 56) + v7.slice(56, g_at + 1)
		for k in v7[g_at]:
			shape.append_array(v7.slice(g_at + 1 + 3 * k, g_at + 3 + 3 * k))
		assert_eq(back.skin_seed, CharacterAppearance.fnv1a(shape), "the seed its marks had")


# Was (2026-12-25): a face past the creator's limits, as most read from a photo are, was brought within them when it was
# shown, and it was that face's shape that laid its marks out: read back from its code, its moles went elsewhere.
func test_an_old_look_past_the_limits_keeps_its_marks_too() -> void:
	# (a look read from a photo, and what version 7 of the game laid its marks out by)
	const CODE: String = "B-SLlAAAAAAAAAAAAAAA6YtzAAAB_yQ-_wIAAP8AABrHQ4JWPGQkK44ANRAAAAEA____mU2Z_wA-APsF8h0dHnEgKS" \
			+ "_5PDdJ0kr-WUZgimEwYuFjJGSBZU9mf2cRaD5pgWrma39sE21Bbn9vf3A-cTVypXPXdFl1v3Zld9J4BXlieoF7enyBfR9-An-BgJ" \
			+ "6B74Lygy6EDIUfhg6Hg4jtiQWKooswjBONAo7mj2CQYJM6lJaVCgIDAAAEAAA"
	const SEED: int = 1395996263
	var look: CharacterAppearance = CharacterAppearance.decode(CODE)
	assert_not_null(look)
	assert_gt(CreatorLimits.load_of(look), CreatorLimits.budget(), "past the limits")
	assert_eq(look.skin_seed, SEED, "from its code")
	var document: Dictionary = CharacterDocument.to_document(look)
	(document["skin"] as Dictionary).erase("seed")  # as a document of then
	assert_eq((CharacterDocument.from_document(document)["look"] as CharacterAppearance).skin_seed, SEED, "from its document")


func test_marks_stay_put_when_a_slider_moves() -> void:
	var a: CharacterAppearance = CharacterAppearance.random(31)
	var b: CharacterAppearance = a.duplicate_appearance()
	b.modifiers[CharacterAppearance.modifier_id("Chin_Width")] = 0.4
	b.canonicalise()
	assert_eq(b.skin_seed, a.skin_seed)
	assert_eq(b.lopsided(), a.lopsided(), "nor does it smile otherwise")
	assert_ne(b.shape_hash(), a.shape_hash(), "another body")
	b = a.duplicate_appearance()
	b.skin_seed = a.skin_seed ^ 0xFFFFFFFF
	assert_ne(b.lopsided(), a.lopsided())
	assert_ne(b.shape_hash(), a.shape_hash(), "one side of the face moves otherwise: another live head")
	assert_eq(CharacterAppearance.decode(b.encode()).skin_seed, b.skin_seed, "all 32 bits of it travel")
	assert_ne(CharacterAppearance.random(32).skin_seed, a.skin_seed, "each their own")


func test_wire_size_is_small() -> void:
	for seed_value in 50:
		var text: String = CharacterAppearance.random(seed_value).encode()
		# A face's 60 shapes or so (FacePopulation) and 6 to 9 body sliders, two bytes each.
		assert_lt(text.length(), 340, "a random look stays a short string (%d chars)" % text.length())


func test_past_the_limit_the_smallest_sliders_go() -> void:
	var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
	assert_gt(sliders.size(), CharacterAppearance.MAX_MODIFIERS + 20, "more sliders than a look may move")
	var look := CharacterAppearance.new()
	for id in sliders.size():
		look.modifiers[id] = 0.5 if id % 2 == 0 else 0.1  # the even ones: fewer than the limit
	look.canonicalise()
	assert_eq(look.modifiers.size(), CharacterAppearance.MAX_MODIFIERS)
	for id in sliders.size():
		if id % 2 == 0:
			assert_true(look.modifiers.has(id), "%s moves a lot: kept" % sliders[id]["key"])
	var ids: Array = look.modifiers.keys()
	var sorted: Array = ids.duplicate()
	sorted.sort()
	assert_eq(ids, sorted, "by rising id, as every look")
	assert_eq(CharacterAppearance.decode(look.encode()).encode(), look.encode(), "it travels whole")
	assert_lte(look.encode().length(), 512, "the longest string Horizon takes")
	assert_lte(ceili(CharacterAppearance.MAX_BYTES * 4 / 3.0), 512, "whatever a look wears")


func test_the_lid_slider_changes_what_a_blink_closes() -> void:
	var id: int = CharacterAppearance.modifier_id(CharacterAppearance.LID_OPENING_KEY)
	assert_ne(id, -1, "the lid slider is in the catalogue")
	var plain := CharacterAppearance.new()
	var opened := CharacterAppearance.new()
	opened.modifiers[id] = 1.0
	var lowered := CharacterAppearance.new()
	lowered.modifiers[id] = -1.0
	assert_almost_eq(plain.lid_room(), 1.0 - HumanMacros.lids_at_rest(plain.macros), 1e-6, "untouched: as before the slider")
	assert_gt(opened.lid_room(), plain.lid_room(), "lids opened wider: a blink closes more")
	assert_lt(lowered.lid_room(), plain.lid_room(), "lids lowered: a blink closes less")
	assert_gt(lowered.lid_room(), 0.5, "lowered lids still blink")


func test_random_is_deterministic_and_pinned() -> void:
	assert_eq(CharacterAppearance.random(42).encode(), CharacterAppearance.random(42).encode())
	assert_ne(CharacterAppearance.random(42).encode(), CharacterAppearance.random(43).encode())
	# Pinned: an NPC's face is drawn from its uuid on every client. If this string changes, every NPC and
	# every player without a saved look changes face -- only on purpose.
	assert_eq(CharacterAppearance.from_uuid("npc-0001").encode(), PINNED_NPC_0001)


func test_colours_do_not_change_the_shape() -> void:
	var a: CharacterAppearance = CharacterAppearance.random(5)
	var b: CharacterAppearance = a.duplicate_appearance()
	b.skin_tone = 0.9
	b.hair_eumelanin = 0.0
	b.hair_grey = 1.0
	b.beard_grey = 1.0
	b.brow_grey = 1.0
	b.eye_colour = 3
	b.eye_under = 2
	b.lip_colour = 4
	b.brow_shade = 9
	assert_eq(a.shape_hash(), b.shape_hash(), "colours never rebuild a mesh")
	assert_ne(a.look_hash(), b.look_hash())
	b.garments = a.garments.map(func(g: Array) -> Array: return [g[0], 77])
	b.canonicalise()
	assert_eq(a.shape_hash(), b.shape_hash(), "a garment's tint never rebuilds a mesh")
	var other: String = "mh_male_casualsuit02" if CharacterAppearance.garment_index("mh_male_casualsuit01") in a.garments.map(
			func(g: Array) -> int: return g[0]) else "mh_male_casualsuit01"
	b.garments = [[CharacterAppearance.garment_index(other), 0]]
	b.canonicalise()
	assert_ne(a.shape_hash(), b.shape_hash(), "other garments are another mesh")


# Was (2026-12-14): brows could only be the hair's colour and lips their own -- a face made from the photo of a blonde
# with brown brows wore white ones, and a red lipstick came out a pale pink.
func test_lips_and_brows_wear_colours_of_their_own() -> void:
	assert_eq(CharacterAppearance.LIP_NAMES.size(), CharacterAppearance.LIP_TINTS.size(), "a name per lip colour")
	assert_lte(CharacterAppearance.LIP_TINTS.size(), 15, "the lips' colour travels on four bits")
	assert_lte(CharacterAppearance.BROW_SHADES, 15, "the brows' shade too")
	var a: CharacterAppearance = CharacterAppearance.random(9)
	a.hair_eumelanin = 0.1
	a.hair_grey = 0.0
	a.canonicalise()
	assert_eq(a.lip_colour, 0, "a random look's lips are bare")
	assert_eq(a.brow_shade, 0, "and its brows of its hair's colour")
	assert_eq(a.lip_tint().a, 0.0, "bare lips wear nothing")
	assert_almost_eq(a.brow_colour().srgb_to_linear().get_luminance(), a.hair_colour().srgb_to_linear().get_luminance(), 0.01, "as light")
	var b: CharacterAppearance = a.duplicate_appearance()
	b.lip_colour = 8
	b.brow_shade = CharacterAppearance.BROW_SHADES
	var back: CharacterAppearance = CharacterAppearance.decode(b.encode())
	assert_eq(back.lip_colour, 8, "the lips' colour travels")
	assert_eq(back.brow_shade, CharacterAppearance.BROW_SHADES, "the brows' shade too")
	assert_eq(a.encode().length(), b.encode().length(), "on the byte that was reserved: a look is no longer")
	assert_eq(a.shape_hash(), b.shape_hash(), "they never rebuild a mesh")
	assert_ne(a.look_hash(), b.look_hash(), "and are another look")
	b.skin_tone = 0.2
	assert_true(b.lip_tint().is_equal_approx(Color(CharacterAppearance.LIP_TINTS[7], CharacterAppearance.LIP_COVER)), "as it is on fair lips")
	b.skin_tone = 0.9
	assert_between(b.lip_tint().srgb_to_linear().r / CharacterAppearance.LIP_TINTS[7].srgb_to_linear().r,
			CharacterAppearance.LIP_ON_DARK - 0.02, CharacterAppearance.LIP_ON_DARK + 0.02, "the same colour is darker on dark lips")
	assert_lt(b.brow_colour().get_luminance(), 0.5 * a.brow_colour().get_luminance(), "a blond head's black brows are dark")
	# Was (2026-12-28): a fair head's gold on its brows, which looked like straw stuck on the skin.
	a.hair_eumelanin = 0.2
	a.hair_pheomelanin = 0.0
	a.hair_grey = 0.0
	a.brow_grey = 0.0
	var head: Color = a.hair_colour().srgb_to_linear()
	var brow: Color = a.brow_colour().srgb_to_linear()
	assert_almost_eq(brow.get_luminance(), head.get_luminance(), 0.002)
	assert_gt(brow.b / brow.g, 1.2 * head.b / head.g, "less golden")
	assert_gt(brow.r / brow.g, head.r / head.g, "and no greener")
	b.lip_colour = 99
	b.brow_shade = 99
	b.canonicalise()
	assert_eq(b.lip_colour, CharacterAppearance.LIP_TINTS.size(), "an unknown colour is brought back to a known one")
	assert_eq(b.brow_shade, CharacterAppearance.BROW_SHADES)


# Was (2026-12-28): one grey for the hair, the beard and the brows. A beard turns some eight years before its hair, and brows long after: a
# man with a white beard under grey hair was given a brown one, or white brows.
func test_hair_beard_and_brows_each_have_their_own_grey() -> void:
	var a: CharacterAppearance = CharacterAppearance.random(9)
	a.hair_grey = 0.2
	a.beard_grey = 0.8
	a.brow_grey = 3.0 / CharacterAppearance.BROW_GREYS
	a.eye_under = 2
	a.canonicalise()
	var back: CharacterAppearance = CharacterAppearance.decode(a.encode())
	assert_almost_eq(back.hair_grey, 0.2, 0.5 / 255.0)
	assert_almost_eq(back.beard_grey, 0.8, 0.5 / 255.0)
	assert_almost_eq(back.brow_grey, 3.0 / CharacterAppearance.BROW_GREYS, 1e-6)
	assert_eq(back.eye_under, 2, "the line under the eyes shares the brows' byte")
	assert_gt(back.beard_colour().get_luminance(), back.hair_colour().get_luminance(), "a beard whiter than the hair")
	assert_almost_eq(back.brow_colour(0.0).srgb_to_linear().get_luminance(), CharacterAppearance.pigment_colour(back.hair_eumelanin,
			back.hair_pheomelanin, 0.0).srgb_to_linear().get_luminance(), 1e-5, "the pigment of brows is told without their white hairs")
	assert_gt(back.brow_colour().get_luminance(), back.brow_colour(0.0).get_luminance(), "which make them lighter")


func test_a_version_7_look_keeps_the_greys_it_was_drawn_with() -> void:
	var a: CharacterAppearance = CreatorLimits.limit(CharacterAppearance.random(9), 1.0, true)
	a.hair_grey = 0.6
	a.canonicalise()
	var v7: PackedByteArray = _before_the_skins_seed(a)
	v7[0] = 7
	var back: CharacterAppearance = CharacterAppearance.from_bytes(v7)
	assert_almost_eq(back.beard_grey, back.hair_grey, 0.5 / 255.0, "its beard as grey as its hair")
	assert_almost_eq(back.brow_grey, CharacterAppearance.BROWS_GREY_BEFORE * back.hair_grey, 0.5 / CharacterAppearance.BROW_GREYS + 1e-3,
			"its brows about half as much")
	assert_eq(back.eye_under, 0, "and no line under its eyes")


# Was (2026-12-26): a lipstick was all the make-up there was, where nine young women in ten of FFHQ's have their eyes made up: made from her
# photo, one looked bare and tired beside it.
func test_eyes_wear_a_make_up_of_their_own() -> void:
	assert_eq(CharacterAppearance.SHADOW_NAMES.size(), CharacterAppearance.SHADOW_TINTS.size(), "a name per shadow")
	assert_lte(CharacterAppearance.SHADOW_TINTS.size(), 8, "a shadow's colour travels on three bits")
	assert_lte(CharacterAppearance.EYE_SHADOW_MOST, 7, "how much of it on three more")
	assert_lte(CharacterAppearance.LINER_NAMES.size(), 4, "the line on two")
	assert_lte(CharacterAppearance.UNDER_NAMES.size(), 4, "and that under the eyes on two more")
	var bare: CharacterAppearance = CharacterAppearance.random(9)
	assert_eq([bare.eye_shadow, bare.eye_liner, bare.eye_under, bare.eyelashes], [0, 0, 0, 0], "a random look's eyes are bare")
	assert_eq(bare.eye_paint(), 0.0, "and the skin is told of nothing to paint there")
	for shadow: int in [0, 3, CharacterAppearance.EYE_SHADOW_MOST]:
		for colour in CharacterAppearance.SHADOW_TINTS.size():
			for liner in CharacterAppearance.LINER_NAMES.size():
				var worn: CharacterAppearance = bare.duplicate_appearance()
				worn.eye_shadow = shadow
				worn.shadow_colour = colour
				worn.eye_liner = liner
				worn.eye_under = (liner + colour) % CharacterAppearance.UNDER_NAMES.size()
				var under: int = worn.eye_under
				var back: CharacterAppearance = CharacterAppearance.decode(worn.encode())
				if [back.eye_shadow, back.shadow_colour, back.eye_liner, back.eye_under] != [shadow, colour, liner, under]:
					fail_test("shadow %d of colour %d, lines %d and %d: another one arrives" % [shadow, colour, liner, under])
				var paint: float = back.eye_paint()
				if paint != floorf(paint) or paint >= 16777216.0:
					fail_test("%f is no whole number the shader gets as it is" % paint)
				if ((int(paint) >> 15) & 7) != shadow or ((int(paint) >> 18) & 3) != liner or (int(paint) >> 20) != under:
					fail_test("shadow %d, lines %d and %d: the shader is told of another one" % [shadow, liner, under])
	var made_up: CharacterAppearance = bare.duplicate_appearance()
	made_up.eye_shadow = 3
	made_up.eye_liner = 1
	made_up.eye_under = 2
	assert_eq(made_up.shape_hash(), bare.shape_hash(), "a shadow and a line never rebuild a mesh")
	assert_ne(made_up.look_hash(), bare.look_hash(), "and are another look")
	assert_eq(made_up.encode().length(), bare.encode().length(), "on the byte that was reserved")
	made_up.eyelashes = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	assert_gt(made_up.eyelashes, 0, "a mascara is a style of lashes")
	assert_ne(made_up.shape_hash(), bare.shape_hash(), "of its own hairs")
	made_up.eye_shadow = 99
	made_up.shadow_colour = 99
	made_up.eye_liner = 99
	made_up.eye_under = 99
	made_up.canonicalise()
	assert_eq([made_up.eye_shadow, made_up.shadow_colour, made_up.eye_liner, made_up.eye_under], [CharacterAppearance.EYE_SHADOW_MOST,
			CharacterAppearance.SHADOW_TINTS.size() - 1, CharacterAppearance.LINER_NAMES.size() - 1, CharacterAppearance.UNDER_NAMES.size() - 1],
			"unknown ones are brought back to known ones")


func test_a_foundation_and_a_blusher_travel_in_the_look() -> void:
	var bare := CharacterAppearance.new()
	for worn: String in ["foundation", "blush"]:
		assert_eq(bare.get(worn), 0.0, "nobody wears a %s unasked" % worn)
		for much: float in [0.2, 1.0]:
			var a: CharacterAppearance = bare.duplicate_appearance()
			a.set(worn, much)
			var back: CharacterAppearance = CharacterAppearance.decode(a.encode())
			assert_almost_eq(float(back.get(worn)), much, 0.5 / 255.0)
			back.set(worn, 0.0)
			assert_eq(back.encode(), bare.encode(), "on a byte of its own")
			assert_eq(a.shape_hash(), bare.shape_hash(), "a colour, never another mesh")


# There was one slider, and everybody's skin was nearly one skin: people's differ as much in how pink they are.
func test_a_skin_is_pinker_or_more_golden_than_the_next() -> void:
	var a := CharacterAppearance.new()
	a.canonicalise()
	var usual: Vector3 = a.skin_hue()
	var light := Vector3(0.2126, 0.7152, 0.0722)
	var fair := Vector3(0.55, 0.30, 0.22)
	for hue: String in ["skin_rose", "skin_warmth"]:
		for much: float in [0.2, 0.9]:
			var b: CharacterAppearance = a.duplicate_appearance()
			b.set(hue, much)
			var back: CharacterAppearance = CharacterAppearance.decode(b.encode())
			assert_almost_eq(float(back.get(hue)), much, 0.5 / 255.0, "%s travels in the look" % hue)
			var own: Vector3 = back.skin_hue() / usual
			assert_eq(own.x > own.y, (much > 0.5) if hue == "skin_rose" else (own.x > own.y), "pinker is redder")
			assert_eq(own.y > own.z, (much > 0.5) if hue == "skin_warmth" else (own.y > own.z), "warmer is more golden")
			assert_almost_eq((fair * own).dot(light) / fair.dot(light), 1.0, 0.02, "as light")
			back.set(hue, 0.5)
			assert_eq(back.encode(), a.encode(), "on a byte of its own")
			assert_eq(b.shape_hash(), a.shape_hash(), "a colour, never another mesh")


# The looks saved while there was but the warmth: drawn with it as they were.
func test_an_older_look_keeps_its_skins_colour() -> void:
	for told: float in [0.0, 0.3, 0.5, 0.62, 1.0]:
		var a: CharacterAppearance = CharacterAppearance.random(3)
		a.skin_rose = 0.5
		a.skin_warmth = 0.5
		var w: float = roundf(told * 255.0) / 255.0 - 0.5
		var was: Vector3 = a.skin_hue() * Vector3(1.0 + w * 0.1, 1.0 + w * 0.02, 1.0 - w * 0.3)
		var bytes: PackedByteArray = _before_the_skins_seed(a)
		bytes[0] = 7
		bytes[17] = roundi(told * 255.0)
		var now: Vector3 = CharacterAppearance.from_bytes(bytes).skin_hue()
		for c in 3:
			assert_almost_eq(now[c] / was[c], 1.0, 0.02, "a warmth of %.2f, channel %d" % [told, c])


func test_eyebrows_have_as_many_hairs_as_told() -> void:
	var a: CharacterAppearance = CharacterAppearance.new()
	assert_eq(a.brow_density, 1.0, "whole unless told")
	a.canonicalise()
	assert_eq(a.to_bytes()[CharacterAppearance.BROW_DENSITY_AT], 0, "told by what is missing")
	var b: CharacterAppearance = a.duplicate_appearance()
	b.brow_density = 0.4
	var back: CharacterAppearance = CharacterAppearance.decode(b.encode())
	assert_almost_eq(back.brow_density, 0.4, 0.5 / 255.0)
	assert_eq(a.encode().length(), b.encode().length(), "on a byte that was reserved: a look is no longer")
	assert_eq(a.shape_hash(), b.shape_hash(), "no new body for thinner brows")
	assert_ne(a.look_hash(), b.look_hash())


func test_eyebrows_are_as_thick_as_told() -> void:
	var a: CharacterAppearance = CharacterAppearance.new()
	assert_eq(a.brow_thickness, 0.5, "as usual unless told")
	a.canonicalise()
	assert_almost_eq(CharacterAppearance.decode(a.encode()).brow_thickness, 0.5, 0.5 / 255.0)
	var b: CharacterAppearance = a.duplicate_appearance()
	b.brow_thickness = 0.8
	b.brow_density = 0.4
	b.canonicalise()
	var back: CharacterAppearance = CharacterAppearance.decode(b.encode())
	assert_almost_eq(back.brow_thickness, 0.8, 0.5 / 255.0)
	assert_eq(a.shape_hash(), b.shape_hash(), "no new body for it")
	assert_ne(a.look_hash(), b.look_hash())
	# What the hairs' shader is told: both in one number (human_hair_strands.gdshaderinc).
	for look: CharacterAppearance in [a, b, back]:
		var told: float = HumanAppearance.brow_paint(look).w
		assert_almost_eq((floorf(told) - 1.0) / 255.0, look.brow_density, 1e-4)
		assert_almost_eq((told - floorf(told)) / 0.99, look.brow_thickness, 1e-3)


# Skins were two painted ones, mixed: people's show an East Asian's and a dark one's less red.
# Was (2026-12-28): a woman's was redder than a man's, the more so with age, as everyday photos have it: under one light (256 people)
# neither age nor sex tells, and women of sixty came out orange.
func test_a_skins_hue_goes_by_tone_and_origin() -> void:
	var a: CharacterAppearance = CharacterAppearance.new()
	a.skin_tone = 0.2
	a.macros = {"gender": 0.0, "age": HumanMacros.age_of(40.0), "height": 0.5}
	a.canonicalise()
	var woman: Vector3 = a.skin_hue()
	assert_almost_eq(woman.x, 1.0, 0.12, "most people's is close to the painted ones")
	a.macros["gender"] = 1.0
	a.macros["age"] = HumanMacros.age_of(75.0)
	assert_eq(a.skin_hue(), woman, "an old man's is a young woman's")
	a.origins[CharacterAppearance.ORIGIN_EAST_ASIAN] = 1.0
	assert_lt(a.skin_hue().x / a.skin_hue().y, woman.x / woman.y, "an East Asian's is less red")
	assert_gt(a.skin_hue().y / a.skin_hue().z, woman.y / woman.z, "and more golden")
	a.origins[CharacterAppearance.ORIGIN_EAST_ASIAN] = 0.0
	a.skin_tone = 0.76
	var dark: Vector3 = a.skin_hue()
	assert_lt(dark.x / dark.y, woman.x / woman.y, "and a dark one's")
	a.skin_tone = 1.0
	assert_eq(a.skin_hue(), dark, "no photo tells of darker ones: they take the darkest's")
	# A hue, not a shade: the light a fair skin sends back stays what it was.
	var fair := Vector3(0.55, 0.30, 0.22)
	var light := Vector3(0.2126, 0.7152, 0.0722)
	for hue: Vector3 in [woman, dark]:
		assert_almost_eq((fair * hue).dot(light) / fair.dot(light), 1.0, 0.03)


# Every tone was as golden as the next: brown skins looked grey and their lips mauve. Measured on people, a South Asian skin
# is yellower than a European one, and than an African one.
func test_brown_skins_are_the_most_golden() -> void:
	var a: CharacterAppearance = CharacterAppearance.new()
	var gold: Callable = func(tone: float) -> float:
		a.skin_tone = tone
		return log(a.skin_hue().y / a.skin_hue().z)
	assert_almost_eq(gold.call(0.1), 0.0, 0.001, "a fair skin keeps its yellow")
	assert_almost_eq(gold.call(0.55), 0.105, 0.001, "a brown one has a tenth more")
	assert_between(gold.call(1.0), 0.0, 0.05, "a dark one hardly any")
	var before: float = gold.call(0.0)
	for i in range(1, 101):
		var now: float = gold.call(i / 100.0)
		assert_lt(absf(now - before), 0.005, "no step at tone %.2f" % (i / 100.0))
		before = now


func test_random_looks_are_varied_and_plausible() -> void:
	var women: int = 0
	var bearded_men: int = 0
	var men: int = 0
	for seed_value in 200:
		var a: CharacterAppearance = CharacterAppearance.random(seed_value)
		assert_gte(a.years(), 18.0)
		if a.is_female():
			women += 1
			assert_eq(a.beard, 0, "no beard on women")
		else:
			men += 1
			bearded_men += 1 if a.beard > 0 else 0
	assert_between(women, 70, 130, "about half are women")
	assert_between(bearded_men, int(men * 0.25), int(men * 0.55), "about 40 % of men are bearded")


## Hair greys from an age of each person's own, as in photos (of FFHQ's men and women in their fifties, half show no grey yet, one
## in ten is mostly white): everyone greying from 38 made a crowd where every head past 50 was grey and none before 40.
func test_random_hair_greys_at_an_age_of_each_persons_own() -> void:
	var young: Array = []
	var fifties: Array = []
	var old: Array = []
	for seed_value in 30000:  # few of them are old: forty in 4 000, whose share says nothing to a fifth
		var a: CharacterAppearance = RandomLook.person(seed_value)
		RandomLook._draw_colours(a, a.main_origin(), RandomLook.Numbers.new(seed_value, "colours"))
		if a.years() < 30.0:
			young.append(a.hair_grey)
		elif a.years() >= 50.0 and a.years() < 60.0:
			fifties.append(a.hair_grey)
		elif a.years() >= 68.0:
			old.append(a.hair_grey)
	assert_gt(fifties.size(), 150, "enough people in their fifties to tell")
	assert_gt(old.size(), 200, "and of old ones")
	var share := func(of: Array, from: float, to: float) -> float:
		return float(of.filter(func(g: float) -> bool: return g >= from and g <= to).size()) / of.size()
	assert_lt(share.call(young, 0.1, 1.0), 0.03, "hardly anyone greys before 30")
	assert_between(share.call(fifties, 0.0, 0.15), 0.35, 0.65, "in their fifties half show no grey hair yet")
	assert_between(share.call(fifties, 0.5, 1.0), 0.03, 0.18, "and a few are mostly white")
	assert_between(share.call(old, 0.5, 1.0), 0.3, 0.7, "half of the old people's hair is mostly white")
	assert_lt(share.call(old, 0.999, 1.0), 0.1, "all of it on hardly any head")


## A random head wears a fringe or none, about as often as in photos (FFHQ: a quarter of women, an eighth of men):
## the statistics' fringe is a mean over both, and worn as drawn it gave nine women in ten a short one.
func test_random_heads_wear_a_fringe_or_none() -> void:
	var women: Array = []
	var men: Array = []
	for seed_value in 1500:
		var a: CharacterAppearance = CharacterAppearance.random(seed_value)
		if a.hair > 0:
			(women if a.is_female() else men).append(a.cut.fringe)
	var worn := func(of: Array, from: float) -> float:
		return float(of.filter(func(f: float) -> bool: return f >= from).size()) / of.size()
	gut.p("fringes: women %.2f (to the brows %.2f), men %.2f (%.2f)" % [worn.call(women, 0.01), worn.call(women, 0.45),
			worn.call(men, 0.01), worn.call(men, 0.45)])
	assert_between(worn.call(women, 0.01), 0.18, 0.36, "women with a fringe")
	assert_between(worn.call(women, 0.45), 0.09, 0.24, "women with one down to the brows")
	assert_between(worn.call(men, 0.01), 0.06, 0.2, "men with a fringe")
	assert_lt(worn.call(men, 0.45), 0.08, "few men with one down to the brows")
	for f: float in women + men:
		assert_true(f == 0.0 or f >= RandomLook.FRINGE_PARTIAL.x - 0.01, "no fringe, or one that shows (%f)" % f)


func test_random_heads_wear_no_loose_crest() -> void:
	# The statistics' crest is the label of a few bun renders (in every family it comes as often as the bun). Drawn
	# apart from the tie, it gave random heads a long mohawk worn loose: hair standing a hand high all round.
	var heads: int = 0
	var crests: int = 0
	var loose: int = 0
	var partings: Dictionary = {}
	for seed_value in 1500:
		var a: CharacterAppearance = CharacterAppearance.random(seed_value)
		if a.hair == 0:
			continue
		heads += 1
		if a.cut.tie == HairCut.Tie.LOOSE:
			partings[a.cut.part] = int(partings.get(a.cut.part, 0)) + 1
		if a.cut.part == HairCut.Part.CREST:
			crests += 1
			loose += 1 if a.cut.tie == HairCut.Tie.LOOSE else 0
	gut.p("crests: %d of %d heads, %d of them loose; loose heads by parting %s" % [crests, heads, loose, partings])
	assert_eq(loose, 0, "no random head wears a crest loose")
	for part: int in [HairCut.Part.CROWN, HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT, HairCut.Part.BACK, HairCut.Part.UP]:
		assert_gt(int(partings.get(part, 0)), 5, "loose heads still wear parting %d" % part)


func test_a_look_of_the_first_body_is_refused() -> void:
	# Version 1 described the MakeHuman body: its sliders mean nothing on this one.
	var old := PackedByteArray()
	old.resize(25)
	old[0] = 1
	assert_null(CharacterAppearance.from_bytes(old))


func test_presets_are_a_man_and_a_woman() -> void:
	assert_false(CharacterAppearance.preset("default_male").is_female())
	assert_true(CharacterAppearance.preset("default_female").is_female())
	var woman: CharacterAppearance = CharacterAppearance.preset("default_female")
	assert_false(woman.garments.is_empty(), "dressed")
	for e: Dictionary in woman.worn_garments():
		assert_eq(e["gender"], "female", "%s suits a woman" % e["id"])


func test_garments_travel_with_their_tints() -> void:
	var a: CharacterAppearance = CharacterAppearance.random(3)
	assert_false(a.garments.is_empty(), "a random look is dressed")
	a.garments[0][1] = 200
	var back: CharacterAppearance = CharacterAppearance.decode(a.encode())
	assert_eq(back.garments, a.garments)


func test_a_version_6_look_wears_its_outfit_as_garments() -> void:
	# Version 6 had no garments: its outfit at byte 29, nothing after the sliders.
	var a: CharacterAppearance = CharacterAppearance.random(11)
	var v6: PackedByteArray = _without_garments(a)
	v6[0] = 6
	v6[29] = 4  # female_casual01
	var back: CharacterAppearance = CharacterAppearance.from_bytes(v6)
	assert_not_null(back, "a version 6 look reads")
	var ids: Array = back.worn_garments().map(func(e: Dictionary) -> String: return e["id"])
	assert_eq(ids, ["mh_female_casualsuit01", "mh_shoes04_female"], "the outfit's suit and shoes")
	assert_eq(back.modifiers, a.modifiers, "its sliders")


func test_garments_that_cannot_go_together_are_taken_off() -> void:
	var a := CharacterAppearance.new()
	var suit_a: int = CharacterAppearance.garment_index("mh_male_casualsuit01")
	var suit_b: int = CharacterAppearance.garment_index("mh_male_casualsuit02")
	var shoes: int = CharacterAppearance.garment_index("mh_shoes03")
	a.garments = [[suit_b, 0], [suit_a, 0], [shoes, 0]]
	a.canonicalise()
	var expected: Array = [[suit_b, 0], [shoes, 0]]
	expected.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	assert_eq(a.garments, expected, "two suits on the same place: the first given is kept")


func test_a_look_is_never_naked() -> void:
	var shoes: int = CharacterAppearance.garment_index("mh_shoes03")
	for female in [false, true]:
		var a := CharacterAppearance.new()
		a.macros["gender"] = 0.0 if female else 1.0
		a.garments = [[shoes, 0]]
		a.canonicalise()
		var once: PackedByteArray = a.to_bytes()
		assert_eq(CharacterAppearance.bare_zones(a.garments), [], "torso and legs covered")
		assert_true(a.garments.has([shoes, 0]), "what it wore kept")
		for e: Dictionary in a.worn_garments():
			if e["id"] != "mh_shoes03":
				assert_eq(e["gender"], "female" if female else "male", "%s suits the body" % e["id"])
		a.garments = []
		a.canonicalise()
		assert_eq(a.garments.size(), 1, "nothing worn: one suit put on, no shoes")
		a.garments.append([shoes, 0])
		a.canonicalise()
		assert_eq(a.to_bytes(), once, "the same suit every time")
	var dressed: Array = CharacterAppearance.dressed([[shoes, 0]], "male")
	assert_eq(CharacterAppearance.dressed(dressed, "male"), dressed, "dressing twice changes nothing")


func test_random_garments_suit_the_body() -> void:
	for seed_value in 40:
		var a: CharacterAppearance = CharacterAppearance.random(seed_value)
		var gender: String = "female" if a.is_female() else "male"
		var covered: Dictionary = {}
		for e: Dictionary in a.worn_garments():
			assert_true(e["gender"] == gender or e["gender"] == "any", "seed %d: %s suits the body" % [seed_value, e["id"]])
			for z: String in e["zones"]:
				covered[z] = true
		assert_true(covered.has("3") and covered.has("8"), "seed %d: torso and legs covered" % seed_value)


# 2026-12-25: every theme is drawn from numbers of its own (RandomLook), and the face whole, from those of real people
# (FacePopulation): someone else altogether, a woman of 26. Till then npc-0001 was an East Asian man, whose hair and face had
# been drawn anew seven times since 2026-11-20. 2026-12-26: her lashes are drawn with the make-up of her eyes (none), no longer with
# her brows, which are others for it. 2026-12-27: people's cheekbones came forward (FacePopulation's law), hers with them, and her brows lie
# as those of people of her sex, age and origin do (RandomLook), no longer as the mean face's.
# 2026-12-29: the heads that faces are drawn from were sculpted again after their own photos, a complexion has two hues, and no brow goes
# lower than on photos.
const PINNED_NPC_0001 := "CAoffQAAAN0AAAAAAAAAP36QAAsB_wMAAAUAAAALAEYTRktOsHxFLHX-KgADABIA____mU2Z_wDLyzYwWgAAXkkAZrZBeFIF0AsTDC8PEREP" \
		+ "Fw4s5C37NeQ23TwmP_-T2Jb0lyCYv5nhmjSb-ZzjnQWet5_toCmhCKJao96kAqXrptmnv6jJqfiq6qvdrC-t5K7drw6wG7HtsuKzBLT-tfu26bdEuPy5ILr2ux-86r" \
		+ "08vv6_A8AZwfTC6MP2xPrFVMYLxxvI5skUyvrLEcwszfbOMM8K0NPSENMV1MLVDdb-1yHY_NkM2g_b3QIHAAAKAAA"
