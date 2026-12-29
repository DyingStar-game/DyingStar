extends GutTest

## CharacterDocument (the named JSON a character is kept as) and CharacterMigrations (its versions).

const SAMPLE_V1: String = "res://test/data/character/v1.json"
## Version 2 (garments): the same character as v1.json, written again by the game once garments came.
const SAMPLE_V2: String = "res://test/data/character/v2.json"
## Version 3 (two hues for the skin), written so again.
const SAMPLE_V3: String = "res://test/data/character/v3.json"
## The look test/data/character/v1.json was written from (CharacterAppearance.random(6)), as its replicated string
## (version 6: its outfit, male_casual01, at byte 29).
const SAMPLE_V1_LOOK: String = "BuI4mwAAAADdAAAAAAAAAGl7mwAM5yYA_woAAf8AAChSL0l4gVUlJItRAB8FAhgA___Jh2SZ_wA1COcJ5A0UDy8QExEYFOsZ" \
		+ "LR8wJOcmIygVLOgtJzAgMug1FDYPN_VDfETsRSpKKk3cTuZP21DmURVWIllbWhpcGV7lX9Rg72HqYvVjAmTLZSxmHWcYaOBpO2r7awZsEm3pb" \
		+ "tFvKHABce1yJQ"


func _sample() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(SAMPLE_V1))


func test_the_version_and_the_migrations_agree() -> void:
	assert_eq(CharacterDocument.VERSION, 1 + CharacterMigrations.steps().size(), "one step per version past the first")


func test_a_look_comes_back_exactly_through_its_document() -> void:
	for s in range(1, 501):
		var look: CharacterAppearance = CharacterAppearance.random(s)
		var text: String = CharacterDocument.stringify(CharacterDocument.to_document(look))
		var back: Dictionary = CharacterDocument.parse(text)
		assert_eq(back["error"], "", "seed %d read" % s)
		assert_eq(back["warnings"], [], "seed %d: every name known" % s)
		if back["look"] == null or (back["look"] as CharacterAppearance).encode() != look.encode():
			fail_test("seed %d does not come back the same" % s)
			return
	pass_test("500 random looks come back byte for byte")


func test_the_frozen_version_1_document_still_reads() -> void:
	var back: Dictionary = CharacterDocument.from_document(_sample())
	assert_eq(back["error"], "")
	assert_eq(back["from"], 1)
	assert_eq(back["warnings"], [])
	assert_eq((back["look"] as CharacterAppearance).encode(), CharacterAppearance.decode(SAMPLE_V1_LOOK).encode(),
			"the same character as when it was written")
	assert_eq(_garment_ids(back["look"]), ["mh_male_casualsuit01", "mh_shoes03"], "its outfit, as the garments it became")


func test_the_frozen_version_2_document_still_reads() -> void:
	var back: Dictionary = CharacterDocument.from_document(JSON.parse_string(FileAccess.get_file_as_string(SAMPLE_V2)))
	assert_eq(back["error"], "")
	assert_eq(back["from"], 2)
	assert_eq(back["warnings"], [])
	assert_eq((back["look"] as CharacterAppearance).encode(), CharacterAppearance.decode(SAMPLE_V1_LOOK).encode())


func test_the_frozen_version_3_document_still_reads() -> void:
	var back: Dictionary = CharacterDocument.from_document(JSON.parse_string(FileAccess.get_file_as_string(SAMPLE_V3)))
	assert_eq(back["error"], "")
	assert_eq(back["from"], 3)
	assert_eq(back["warnings"], [])
	assert_eq((back["look"] as CharacterAppearance).encode(), CharacterAppearance.decode(SAMPLE_V1_LOOK).encode())


func test_the_skins_seed_and_flaws_are_kept() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(77)
	look.skin_seed = 0xFEDCBA98
	look.scars = 0.6
	var doc: Dictionary = CharacterDocument.to_document(look)
	assert_eq((CharacterDocument.parse(CharacterDocument.stringify(doc))["look"] as CharacterAppearance).skin_seed, 0xFEDCBA98,
			"a number of 32 bits, whole")
	# A document from before them: a skin with no flaw, its marks where its shape had put them.
	for key: String in ["seed", "blemishes", "vessels", "scars", "pores"]:
		(doc["skin"] as Dictionary).erase(key)
	var old: CharacterAppearance = CharacterDocument.from_document(doc)["look"]
	assert_eq(old.scars, 0.0)
	assert_eq(old.skin_seed, look.seed_of_shape())


func _garment_ids(look: CharacterAppearance) -> Array:
	var ids: Array = look.worn_garments().map(func(e: Dictionary) -> String: return e["id"])
	ids.sort()
	return ids


func test_choices_are_kept_by_name_not_position() -> void:
	var doc: Dictionary = _sample()
	assert_eq(doc["hair"]["style"], "crest")
	assert_eq(doc["outfit"], "male_casual01")
	assert_true((doc["sliders"] as Dictionary).has("Waist_GluteSize"), "a slider by its key")
	assert_true((doc["origins"] as Dictionary).has("Race_MiddleEastern"), "an origin by its name")
	assert_eq(doc["hair"]["cut"]["part"], "CREST", "a parting by its name")


func test_unknown_names_are_skipped_with_a_warning() -> void:
	var doc: Dictionary = _sample()
	doc["sliders"]["Removed_Slider"] = 0.5
	doc["version"] = 2
	doc.erase("outfit")
	doc["garments"] = [{"id": "retired_garment", "tint": 0}]
	doc["hair"]["cut"]["tie"] = "BRAID"
	doc["origins"]["Race_Martian"] = 1.0
	var back: Dictionary = CharacterDocument.from_document(doc)
	assert_eq(back["error"], "", "still read")
	assert_eq((back["warnings"] as Array).size(), 4, str(back["warnings"]))
	var look: CharacterAppearance = back["look"]
	assert_false(_garment_ids(look).has("retired_garment"), "an unknown garment: left off")
	assert_eq(CharacterAppearance.bare_zones(look.garments), [], "and the body dressed all the same")
	assert_eq(look.cut.tie, HairCut.Tie.LOOSE, "an unknown tie: the default one")


func test_lips_and_brows_colours_are_kept_by_name() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(11)
	look.lip_colour = 1 + CharacterAppearance.LIP_NAMES.find("red")
	look.brow_shade = 12
	look.brow_density = 102 / 255.0
	look.brow_thickness = 51 / 255.0
	var doc: Dictionary = CharacterDocument.to_document(look)
	assert_eq(doc["lips"], "red", "the lips' colour by its name")
	assert_almost_eq(float(doc["eyebrow_thickness"]), 0.2, 1e-3)
	assert_eq(doc["eyebrow_shade"], 12)
	var back: Dictionary = CharacterDocument.parse(CharacterDocument.stringify(doc))
	assert_eq(back["warnings"], [])
	assert_eq((back["look"] as CharacterAppearance).encode(), look.encode(), "and back the same")
	assert_eq(CharacterDocument.to_document(CharacterAppearance.new())["lips"], CharacterDocument.BARE_LIPS)
	# A document written before them (no new version): bare lips, brows of the hair's colour.
	doc.erase("lips")
	doc.erase("eyebrow_shade")
	doc.erase("eyebrow_density")
	doc.erase("eyebrow_thickness")
	back = CharacterDocument.from_document(doc)
	assert_eq(back["warnings"], [], "a document without them is read as before")
	assert_eq((back["look"] as CharacterAppearance).lip_colour, 0)
	assert_eq((back["look"] as CharacterAppearance).brow_shade, 0)
	assert_almost_eq((back["look"] as CharacterAppearance).brow_density, CharacterAppearance.BROWS_BEFORE, 0.5 / 255.0,
			"as much brow as it had")
	assert_almost_eq((back["look"] as CharacterAppearance).brow_thickness, 0.5, 0.5 / 255.0, "as thick as usual")
	doc["lips"] = "retired_colour"
	back = CharacterDocument.from_document(doc)
	assert_eq((back["warnings"] as Array).size(), 1, "an unknown colour: bare lips and a warning")
	assert_eq((back["look"] as CharacterAppearance).lip_colour, 0)


func test_the_eyes_make_up_is_kept_by_name() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(11)
	look.eye_shadow = 5
	look.shadow_colour = CharacterAppearance.SHADOW_NAMES.find("plum")
	look.eye_liner = CharacterAppearance.LINER_NAMES.find("winged")
	look.eyelashes = CharacterAppearance.slot_of("eyelashes", CharacterAppearance.MASCARA)
	look.canonicalise()
	var doc: Dictionary = CharacterDocument.to_document(look)
	assert_eq(doc["eyes"]["shadow_colour"], "plum")
	assert_eq(doc["eyes"]["liner"], "winged")
	assert_eq(doc["eyelashes"], CharacterAppearance.MASCARA)
	var back: Dictionary = CharacterDocument.parse(CharacterDocument.stringify(doc))
	assert_eq(back["warnings"], [])
	assert_eq((back["look"] as CharacterAppearance).encode(), look.encode(), "and back the same")
	# A document written before it (no new version): bare eyes.
	for field: String in ["shadow", "shadow_colour", "liner"]:
		(doc["eyes"] as Dictionary).erase(field)
	doc["eyelashes"] = "eyelashes"
	back = CharacterDocument.from_document(doc)
	assert_eq(back["warnings"], [], "a document without it is read as before")
	assert_eq((back["look"] as CharacterAppearance).eye_paint(), 0.0)
	assert_eq((back["look"] as CharacterAppearance).eye_colour, look.eye_colour)
	doc["eyes"]["shadow_colour"] = "retired_colour"
	back = CharacterDocument.from_document(doc)
	assert_eq((back["warnings"] as Array).size(), 1, "an unknown colour: the first one and a warning")


func test_the_greys_of_the_beard_and_of_the_brows_are_kept() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(11)
	look.hair_grey = 0.4
	look.beard_grey = 0.9
	look.brow_grey = 1.0 / CharacterAppearance.BROW_GREYS
	look.eye_under = CharacterAppearance.UNDER_NAMES.find("thin")
	look.canonicalise()
	var doc: Dictionary = CharacterDocument.to_document(look)
	assert_almost_eq(float(doc["beard"]["grey"]), 0.9, 0.003)
	assert_eq(doc["eyes"]["under"], "thin")
	var back: Dictionary = CharacterDocument.parse(CharacterDocument.stringify(doc))
	assert_eq(back["warnings"], [])
	assert_eq((back["look"] as CharacterAppearance).encode(), look.encode(), "and back the same")
	# A document written before them (no new version): one grey for all.
	(doc["beard"] as Dictionary).erase("grey")
	doc.erase("eyebrow_grey")
	(doc["eyes"] as Dictionary).erase("under")
	var before: CharacterAppearance = CharacterDocument.from_document(doc)["look"]
	assert_almost_eq(before.beard_grey, before.hair_grey, 0.003, "its beard as grey as its hair")
	assert_almost_eq(before.brow_grey, CharacterAppearance.BROWS_GREY_BEFORE * before.hair_grey, 0.5 / CharacterAppearance.BROW_GREYS + 1e-3)
	assert_eq(before.eye_under, 0)


func test_the_skin_s_make_up_is_kept_with_it() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(11)
	look.foundation = 0.6
	look.blush = 0.3
	look.canonicalise()
	var doc: Dictionary = CharacterDocument.to_document(look)
	assert_almost_eq(float(doc["skin"]["foundation"]), 0.6, 0.01)
	assert_almost_eq(float(doc["skin"]["blush"]), 0.3, 0.01)
	assert_eq((CharacterDocument.from_document(doc)["look"] as CharacterAppearance).encode(), look.encode(), "and back the same")
	(doc["skin"] as Dictionary).erase("foundation")
	(doc["skin"] as Dictionary).erase("blush")
	var before: CharacterAppearance = CharacterDocument.from_document(doc)["look"]
	assert_eq(Vector2(before.foundation, before.blush), Vector2.ZERO, "a document written before them: none")


func test_a_document_of_one_slider_for_the_skins_hue_keeps_its_colour() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(12)
	var doc: Dictionary = CharacterDocument.to_document(look)
	assert_almost_eq(float(doc["skin"]["rose"]), look.skin_rose, 0.003)
	(doc["skin"] as Dictionary).erase("rose")
	doc["skin"]["warmth"] = 0.9
	doc["version"] = 2
	var before: CharacterAppearance = CharacterDocument.from_document(doc)["look"]
	var as_it_was := CharacterAppearance.new()
	as_it_was.wear_warmth_before(0.9)
	as_it_was.canonicalise()
	assert_eq(Vector2(before.skin_rose, before.skin_warmth), Vector2(as_it_was.skin_rose, as_it_was.skin_warmth))
	assert_lt(before.skin_warmth, 0.9, "the slider goes further than it did")
	assert_eq(doc["skin"]["warmth"], 0.9, "the document given is left as it was")
	# Those of its last days had both already, under its number.
	doc["skin"]["rose"] = 0.3
	var both: CharacterAppearance = CharacterDocument.from_document(doc)["look"]
	assert_almost_eq(both.skin_warmth, 0.9, 0.003)
	assert_almost_eq(both.skin_rose, 0.3, 0.003)
	for skin: Variant in [{}, {"warmth": "?"}, "?"]:
		doc["skin"] = skin
		assert_eq(CharacterDocument.from_document(doc)["error"], "", "whatever it holds")


func test_missing_fields_take_their_defaults() -> void:
	var back: Dictionary = CharacterDocument.from_document({"format": CharacterDocument.FORMAT, "version": 1})
	assert_eq(back["error"], "")
	var plain := CharacterAppearance.new()
	plain.canonicalise()
	plain.skin_seed = plain.seed_of_shape()
	plain.brow_density = CharacterAppearance.BROWS_BEFORE
	assert_eq((back["look"] as CharacterAppearance).encode(), plain.encode(), "an empty document is the default look")


func test_other_formats_and_newer_versions_are_refused() -> void:
	assert_ne(CharacterDocument.from_document({"version": 1})["error"], "", "no format")
	assert_ne(CharacterDocument.from_document([1, 2])["error"], "", "not a dictionary")
	assert_ne(CharacterDocument.from_document({"format": CharacterDocument.FORMAT})["error"], "", "no version")
	var newer: Dictionary = _sample()
	newer["version"] = CharacterDocument.VERSION + 1
	var back: Dictionary = CharacterDocument.from_document(newer)
	assert_string_contains(back["error"], "newer")
	assert_null(back["look"], "never cut down what a newer game wrote")
	assert_ne(CharacterDocument.parse("{not json")["error"], "")
	assert_ne(CharacterDocument.parse("@@@")["error"], "")


func test_old_look_codes_import_as_they_are() -> void:
	var back: Dictionary = CharacterDocument.parse("  %s\n" % SAMPLE_V1_LOOK)
	assert_eq(back["error"], "")
	assert_eq(back["from"], "compact v6")
	assert_eq(_garment_ids(back["look"]), ["mh_male_casualsuit01", "mh_shoes03"], "its outfit, as the garments it became")


func test_a_migration_renames_and_remaps() -> void:
	# A made-up step before the real one (outfit -> garments): a slider renamed, an outfit retired onto another, a
	# field rescaled.
	var to_v2 := func(doc: Dictionary) -> Dictionary:
		var sliders: Dictionary = doc.get("sliders", {})
		if sliders.has("Old_Name"):
			sliders["Waist_GluteSize"] = sliders["Old_Name"]
			sliders.erase("Old_Name")
		if doc.get("outfit") == "gone_outfit":
			doc["outfit"] = "male_casual02"
		doc["skin"]["tone"] = float(doc["skin"]["tone"]) * 0.5
		return doc
	var old: Dictionary = _sample()
	old["sliders"]["Old_Name"] = old["sliders"]["Waist_GluteSize"]
	old["sliders"].erase("Waist_GluteSize")
	old["outfit"] = "gone_outfit"
	old["skin"]["tone"] = 0.8
	var steps: Array[Callable] = [func(doc: Dictionary) -> Dictionary:
			return CharacterMigrations.outfit_to_garments(to_v2.call(doc))]
	var migrated: Dictionary = CharacterMigrations.migrate(old, steps)
	assert_eq(migrated["from"], 1)
	assert_eq(migrated["to"], 2)
	assert_eq(migrated["doc"]["version"], 2)
	assert_eq(old["outfit"], "gone_outfit", "the document given is left as it was")
	var back: Dictionary = CharacterDocument.from_document(old, steps)
	assert_eq(back["warnings"], [], "every name found after the step")
	var look: CharacterAppearance = back["look"]
	assert_eq(_garment_ids(look), ["mh_male_casualsuit02", "mh_shoes01"], "the outfit it was remapped onto")
	assert_almost_eq(look.skin_tone, 0.4, 0.003)
	var ref: CharacterAppearance = CharacterAppearance.decode(SAMPLE_V1_LOOK)
	var glute: int = CharacterAppearance.modifier_id("Waist_GluteSize")
	assert_eq(look.modifiers[glute], ref.modifiers[glute], "the renamed slider's value")
