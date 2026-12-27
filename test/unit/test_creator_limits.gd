extends GutTest
## CreatorLimits: a face's load (the catalogue face sliders, weighted per tab) kept within the fitted budget, and a few
## sliders' caps (the body's Emaciated) -- where a look is shown and where the creator's sliders stop; never in what is
## stored.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_creator_limits.gd -gexit

var _strength: float


func before_each() -> void:
	_strength = CreatorLimits.strength
	CreatorLimits.strength = 1.0


func after_each() -> void:
	CreatorLimits.strength = _strength


func _id(key: String) -> int:
	var id: int = CharacterAppearance.modifier_id(key)
	assert_ne(id, -1, key)
	return id


## A look with every slider of the face tabs at the end of its travel.
func _pushed() -> CharacterAppearance:
	var look: CharacterAppearance = CharacterAppearance.random(5)
	var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
	for id in sliders.size():
		if ["head", "eyes", "nose", "mouth", "jaw", "ears"].has(String(sliders[id]["tab"])):
			look.modifiers[id] = 1.0
	return look


func test_the_mouth_weighs_most_and_flame_nothing() -> void:
	assert_almost_eq(CreatorLimits.weight(_id("Mouth_Lips_UpperAngle"), 1.0), 1.0, 1e-6, "the mouth: the heaviest tab")
	assert_gt(CreatorLimits.weight(_id("Eye_Size"), 1.0), CreatorLimits.weight(_id("Nose_NoseHeight"), 1.0))
	assert_eq(CreatorLimits.weight(_id("FLAME_Identity_00"), 1.0), 0.0, "FLAME's directions are real faces'")
	var corners: int = _id("Mouth_Lips_LowerAngle")
	assert_gt(CreatorLimits.weight(corners, -1.0), 2.0 * CreatorLimits.weight(corners, 1.0),
			"the lower lip's corners pulled down: a weight of their own")
	assert_lt(CreatorLimits.budget(), 1.0)


# Was (2026-12-26): a face made from the photo of someone with narrow eyes was past the limits for them alone, and lost some of
# all that made it theirs.
func test_narrow_eyes_weigh_next_to_nothing_but_on_an_old_look() -> void:
	var lids: int = _id("Eyes_EyelidsOpening")
	assert_lt(CreatorLimits.weight(lids, -1.0), 0.1 * CreatorLimits.budget(), "lids brought down")
	assert_gt(CreatorLimits.weight(lids, 1.0), CreatorLimits.budget(), "not eyes held wide open")
	for side: float in [-1.0, 1.0]:
		assert_lt(CreatorLimits.weight(_id("Eyes_EyebrowsTail"), side), 0.1 * CreatorLimits.budget(), "a brow's tail, at both ends")
	assert_lt(CreatorLimits.weight(_id("Eyes_EyebrowsHeight"), -1.0), 0.3 * CreatorLimits.budget(), "brows brought down")
	var look: CharacterAppearance = CharacterAppearance.preset("default_male")
	look.modifiers[lids] = -1.0
	look.modifiers[_id("Nose_NoseHeight")] = 0.5
	look.canonicalise()
	assert_eq(CreatorLimits.limit(look).encode(), look.encode(), "narrow eyes are within the limits")
	assert_gt(CreatorLimits.limit(look, 1.0, true).modifiers[lids], -1.0, "they were past those an old look was shown within")


func test_random_looks_and_presets_are_untouched() -> void:
	for seed_value in 300:
		var look: CharacterAppearance = CharacterAppearance.random(seed_value)
		assert_eq(CreatorLimits.limit(look).encode(), look.encode(), "seed %d: a random face is within the limits" % seed_value)
	for name: String in ["default_male", "default_female"]:
		var preset: CharacterAppearance = CharacterAppearance.preset(name)
		assert_eq(CreatorLimits.limit(preset).encode(), preset.encode(), name)


func test_limit_shrinks_into_the_budget_and_keeps_the_stored_look() -> void:
	var look: CharacterAppearance = _pushed()
	var stored: String = look.encode()
	var shown: CharacterAppearance = CreatorLimits.limit(look)
	assert_eq(look.encode(), stored, "the look itself is never rewritten")
	assert_lte(CreatorLimits.load_of(shown), CreatorLimits.budget() + CreatorLimits.EPSILON)
	assert_gt(CreatorLimits.load_of(shown), CreatorLimits.budget() * 0.8, "shrunk to the budget, not to nothing")
	assert_eq(CreatorLimits.limit(shown).encode(), shown.encode(), "idempotent")
	assert_eq(CharacterAppearance.decode(shown.encode()).encode(), shown.encode(), "on the stored grid: shown as stored")
	var flame: int = _id("FLAME_Identity_03")
	look.modifiers[flame] = 76.0 / 127.0  # on the stored grid
	assert_eq(CreatorLimits.limit(look).modifiers[flame], 76.0 / 127.0, "FLAME's sliders are left alone")


func test_strength_zero_lifts_the_limits() -> void:
	var look: CharacterAppearance = _pushed()
	CreatorLimits.strength = 0.0
	assert_eq(CreatorLimits.budget(), INF)
	assert_eq(CreatorLimits.limit(look).encode(), look.encode())
	CreatorLimits.strength = 0.5
	assert_almost_eq(CreatorLimits.budget(), 2.0 * CreatorLimits._budget, 1e-6, "half the strength, twice the budget")


func test_a_slider_stops_where_the_budget_ends() -> void:
	var look := CharacterAppearance.new()  # no slider moved: a random look already spends some of the budget
	var mouth: int = _id("Mouth_Lips_Height")
	var reach: float = CreatorLimits.max_move(look, mouth, 1.0)
	assert_between(reach, 0.3, 0.99, "one mouth slider alone stops short of its end")
	assert_almost_eq(reach, sqrt(CreatorLimits.budget()), 1.0 / 127.0)
	assert_eq(CreatorLimits.max_move(look, mouth, -1.0), -reach, "both ways")
	assert_eq(CreatorLimits.max_move(look, mouth, 0.1), 0.1, "within the budget: as asked")
	look.modifiers[mouth] = reach
	var other: int = _id("Mouth_Lips_LowerAngle")
	assert_lt(absf(CreatorLimits.max_move(look, other, -1.0)), 0.1, "the mouth's budget spent: the next one barely moves")
	assert_eq(CreatorLimits.max_move(look, _id("FLAME_Identity_01"), 1.0), 1.0, "a FLAME slider is free")


func test_the_lower_lips_corners_stop_sooner_downwards() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(9)
	var corners: int = _id("Mouth_Lips_LowerAngle")
	var down: float = CreatorLimits.max_move(look, corners, -1.0)
	var up: float = CreatorLimits.max_move(look, corners, 1.0)
	assert_lt(-down, 0.5 * up, "down they stop far sooner than up")
	look.modifiers[corners] = down
	assert_lte(CreatorLimits.load_of(look), CreatorLimits.budget() + CreatorLimits.EPSILON)


func test_a_look_past_the_limits_may_always_come_back() -> void:
	var look: CharacterAppearance = _pushed()
	var mouth: int = _id("Mouth_Lips_Height")
	assert_eq(CreatorLimits.max_move(look, mouth, 0.4), 0.4, "towards 0: allowed")
	assert_eq(CreatorLimits.max_move(look, mouth, 1.0), 1.0, "staying where it was: allowed")
	assert_eq(CreatorLimits.max_move(look, mouth, -0.5), 0.0, "past 0 the other way: no room left")


func test_the_fine_feature_sliders_stop_where_faces_stayed_human() -> void:
	# Swept alone (2026-12-11), brows raised whole and a nose pinched whole each broke 1 face in 7; none at 0.75.
	var plain := CharacterAppearance.new()
	var nose: int = _id("Nose_Width")
	var brows: int = _id("Eyes_EyebrowsHeight")
	assert_between(CreatorLimits.cap(nose, -1.0), 0.7, 0.75, "the nose's wings pinched: capped at 0.75, on the stored grid")
	assert_between(CreatorLimits.cap(brows, 1.0), 0.7, 0.75, "the brows raised: capped at 0.75")
	assert_eq(CreatorLimits.max_move(plain, nose, -1.0), -CreatorLimits.cap(nose, -1.0), "the slider stops at its cap")
	assert_eq(CreatorLimits.max_move(plain, nose, 1.0), 1.0, "the other way is free")
	assert_true(is_inf(CreatorLimits.cap(_id("Eyes_EyelidsOpening"), 1.0)), "the lids' slider has no cap of its own")


func test_an_emaciated_body_stops_at_its_cap() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(9)
	var emaciated: int = _id("BodyType_Emaciated")
	var most: float = CreatorLimits.cap(emaciated, 1.0)
	assert_between(most, 0.75, 0.8, "capped at 0.8, on the stored grid")
	assert_eq(CreatorLimits.max_move(look, emaciated, 1.0), most, "the slider stops at its cap")
	assert_eq(CreatorLimits.max_move(look, emaciated, 0.5), 0.5, "below it: as asked")
	assert_eq(CreatorLimits.max_move(look, _id("BodyType_Fat"), 1.0), 1.0, "an uncapped body slider is free")
	look.modifiers[emaciated] = 1.0
	var shown: CharacterAppearance = CreatorLimits.limit(look)
	assert_eq(float(shown.modifiers[emaciated]), most, "shown at its cap")
	assert_eq(float(look.modifiers[emaciated]), 1.0, "the stored look is left as it was")
	assert_eq(CreatorLimits.limit(shown).encode(), shown.encode(), "idempotent")
	assert_eq(CreatorLimits.max_move(look, emaciated, 0.9), 0.9, "a look past its cap may come back")
	CreatorLimits.strength = 0.0
	assert_eq(CreatorLimits.limit(look).encode(), look.encode(), "strength 0: no cap")
