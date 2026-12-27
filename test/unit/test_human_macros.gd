extends GutTest
## HumanMacros: which targets the macro sliders of a body turn on. The Vitruvian body has one shape key
## per trait, so this is a small table -- but a wrong sign here makes every woman a man.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_human_macros.gd -gexit

const CONFIG := {"female": "Gender_Female", "male": "Gender_Male", "origins": ["A", "B", "C"]}


func _stack(macros: Dictionary, origins: Array = [0.0, 0.0, 0.0]) -> Dictionary:
	var out: Dictionary = {}
	for pair: Array in HumanMacros.target_stack(CONFIG, macros, PackedFloat32Array(origins)):
		out[pair[0]] = pair[1]
	return out


## What each target weighs in all, a key the stack names twice counted twice (as the builder adds them).
func _summed(macros: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for pair: Array in HumanMacros.target_stack(CONFIG, macros, PackedFloat32Array([0.0, 0.0, 0.0])):
		out[pair[0]] = float(out.get(pair[0], 0.0)) + float(pair[1])
	return out


func test_gender_goes_from_woman_through_neutral_to_man() -> void:
	assert_almost_eq(float(_stack({"gender": 0.0})["Gender_Female"]), 1.0, 1e-6)
	assert_false(_stack({"gender": 0.0}).has("Gender_Male"))
	assert_false(_stack({"gender": 0.5}).has("Gender_Female"), "the neutral body")
	assert_false(_stack({"gender": 0.5}).has("Gender_Male"))
	assert_almost_eq(float(_stack({"gender": 0.75})["Gender_Male"]), 0.5, 1e-6)


func test_age_is_adult_and_old_age_comes_late() -> void:
	assert_almost_eq(HumanMacros.years_of(0.0), 18.0, 1e-6, "the youngest body is an adult")
	assert_almost_eq(HumanMacros.years_of(HumanMacros.age_of(47.0)), 47.0, 1e-4)
	var young: Dictionary = _stack({"age": HumanMacros.age_of(25.0)})
	for key: String in [HumanMacros.AGE_BODY] + HumanMacros.AGE_FACES:
		assert_false(young.has(key), key)
	var old_man: Dictionary = _stack({"age": HumanMacros.age_of(85.0), "gender": 1.0})
	var old_woman: Dictionary = _stack({"age": HumanMacros.age_of(85.0), "gender": 0.0})
	assert_almost_eq(float(old_man[HumanMacros.AGE_BODY]), HumanMacros.OLD_SHAPE_GAIN, 1e-4)
	assert_almost_eq(float(old_woman[HumanMacros.AGE_BODY]), HumanMacros.OLD_SHAPE_GAIN_FEMALE, 1e-4,
			"the old-age key is an old man's: lighter on a woman")


func test_age_shapes_the_features_and_youth_leaves_them() -> void:
	var young: Dictionary = _stack({"age": HumanMacros.age_of(25.0)})
	var old: Dictionary = _stack({"age": HumanMacros.age_of(85.0), "gender": 1.0})
	var midway: Dictionary = _stack({"age": HumanMacros.age_of(57.5), "gender": 1.0})
	for key: String in HumanMacros.AGE_FEATURES:
		if HumanMacros.REST_FEATURES.has(key):
			continue
		assert_false(young.has(key), "%s is age's alone" % key)
		assert_almost_eq(float(old[key]), HumanMacros.AGE_FEATURES[key], 1e-4, key)
		assert_almost_eq(float(midway[key]), 0.5 * HumanMacros.AGE_FEATURES[key], 1e-4, "%s grows with the years" % key)
	assert_almost_eq(float(_stack({"age": HumanMacros.age_of(85.0), "gender": 0.5})["Mouth_Lips_Length"]),
			0.5 * HumanMacros.AGE_FEATURES_MALE["Mouth_Lips_Length"], 1e-4, "a man's, as much as one is a man")


func test_a_woman_and_a_man_have_eyes_and_an_old_age_of_their_own() -> void:
	for gender: float in [0.0, 0.25, 0.5, 1.0]:
		var face: Dictionary = _stack({"age": HumanMacros.age_of(57.5), "gender": gender})
		var aged: float = 0.5  # 57.5 years: half of old age, and more on a woman's face
		var aged_woman: float = HumanMacros.old_woman_of({"age": HumanMacros.age_of(57.5)})
		for shape: Array in [[HumanMacros.EYE_SHAPES, 1.0, 1.0], [HumanMacros.AGE_FACES, aged_woman, aged]]:
			assert_almost_eq(float(face[shape[0][0]]), shape[1] * (1.0 - gender), 1e-4, "%s at gender %.2f" % [shape[0][0], gender])
			assert_almost_eq(float(face[shape[0][1]]), shape[2] * gender, 1e-4, "%s at gender %.2f" % [shape[0][1], gender])
	var young: Dictionary = _summed({"age": HumanMacros.age_of(25.0), "gender": 0.0})
	var old: Dictionary = _summed({"age": HumanMacros.age_of(85.0), "gender": 0.0})
	for key: String in HumanMacros.AGE_FEATURES_MALE:
		assert_almost_eq(float(old.get(key, 0.0)), float(young.get(key, 0.0)), 1e-6, "%s: what age does of it is a man's" % key)


func test_a_womans_face_ages_fastest_from_her_mid_forties_to_sixty() -> void:
	var old_at := func(years: float) -> Vector2:
		var macros: Dictionary = {"age": HumanMacros.age_of(years)}
		return Vector2(HumanMacros.old_of(macros), HumanMacros.old_woman_of(macros))
	for years: float in [20.0, 30.0, 40.0, HumanMacros.WOMAN_TURN.x]:
		assert_almost_eq((old_at.call(years) as Vector2).y, (old_at.call(years) as Vector2).x, 1e-4, "no more than anybody at %.0f" % years)
	var span: float = HumanMacros.OLD_AT_YEARS - HumanMacros.OLD_FROM_YEARS
	for years: float in [HumanMacros.WOMAN_TURN.y, 75.0]:
		var at: Vector2 = old_at.call(years)
		assert_almost_eq((at.y - at.x) * span, HumanMacros.WOMAN_TURN_YEARS, 1e-3, "all of it from 60 on, at %.0f" % years)
	var before: float = -INF
	for years in range(18, 91):
		var now: float = (old_at.call(float(years)) as Vector2).y
		assert_true(now >= before, "never younger with the years: %d" % years)
		before = now


func test_every_face_rests_with_its_lids_part_way_down() -> void:
	var young: Dictionary = _stack({"age": HumanMacros.age_of(25.0)})
	var old: Dictionary = _stack({"age": HumanMacros.age_of(85.0)})
	for key in HumanMacros.LID_KEYS:
		assert_almost_eq(float(young[key]), HumanMacros.REST_LIDS, 1e-4, "the base model stares")
		assert_almost_eq(float(old[key]), HumanMacros.REST_LIDS + HumanMacros.OLD_LIDS, 1e-4, "lids slacken with age")
	assert_almost_eq(HumanMacros.lids_at_rest({"age": HumanMacros.age_of(85.0)}), float(old[HumanMacros.LID_KEYS[0]]), 1e-6)
	for key: String in HumanMacros.REST_FEATURES:
		assert_almost_eq(float(young[key]), HumanMacros.REST_FEATURES[key], 1e-6, "%s: whatever the sliders" % key)


func test_a_lopsided_face_has_one_lid_lower_than_the_other() -> void:
	var one: Dictionary = {}
	for pair: Array in HumanMacros.asymmetry_stack(0.5):
		one[pair[0]] = pair[1]
	assert_almost_eq(float(one[HumanMacros.LID_KEYS[0]]), 0.5 * HumanMacros.ASYMMETRY_LIDS, 1e-6)
	assert_almost_eq(float(one[HumanMacros.LID_KEYS[0]]) + float(one[HumanMacros.LID_KEYS[1]]), 0.0, 1e-6,
			"what one lid closes the other opens")
	assert_lt(HumanMacros.ASYMMETRY_LIDS, HumanMacros.REST_LIDS, "never opened past the base model's eyes")


func test_the_height_slider_is_a_height_between_160_and_190_cm() -> void:
	# ADR 0031. HumanBuilder scales each body to it, whatever its other sliders (test_human_appearance).
	assert_almost_eq(HumanMacros.height_m(0.0), 1.6, 1e-6, "the shortest")
	assert_almost_eq(HumanMacros.height_m(1.0), 1.9, 1e-6, "the tallest")
	assert_almost_eq(HumanMacros.height_m(0.5), 1.75, 1e-6)
	assert_almost_eq(HumanMacros.height_m(-3.0), 1.6, 1e-6, "a saved value off the slider stays in")
	assert_almost_eq(HumanMacros.height_m(3.0), 1.9, 1e-6)


func test_origins_never_add_up_past_one() -> void:
	var mixed: Dictionary = _stack({}, [1.0, 1.0, 0.0])
	assert_almost_eq(float(mixed["A"]) + float(mixed["B"]), 1.0, 1e-6, "two full origins share the body")
	assert_almost_eq(float(_stack({}, [0.3, 0.0, 0.0])["A"]), 0.3, 1e-6, "a light touch stays light")


func test_every_macro_target_is_in_the_bank() -> void:
	var bank := load(HumanBank.PATH) as HumanBank
	var origins := PackedFloat32Array()
	origins.resize(CharacterAppearance.ORIGINS)
	origins.fill(0.5)
	for gender in [0.0, 1.0]:
		for pair: Array in HumanMacros.target_stack(bank.macro_config, {"gender": gender, "age": 1.0}, origins):
			assert_ne(bank.target_index(pair[0]), -1, "%s is in the bank" % pair[0])
	assert_eq((bank.macro_config["origins"] as Array).size(), CharacterAppearance.ORIGINS)


func test_an_origin_brings_its_features() -> void:
	var config: Dictionary = (load(HumanBank.PATH) as HumanBank).macro_config
	var names: Array = config["origins"]
	var origins := PackedFloat32Array()
	origins.resize(names.size())
	origins[CharacterAppearance.ORIGIN_AFRICAN] = 1.0
	var stack: Dictionary = {}
	for pair: Array in HumanMacros.target_stack(config, {}, origins):
		stack[pair[0]] = pair[1]
	assert_eq(names[CharacterAppearance.ORIGIN_AFRICAN], "Race_African")
	assert_almost_eq(float(stack["Race_African"]), 1.0, 1e-6, "the base model's own key")
	assert_gt(float(stack["Nose_NasalBone_AnteriorNasalAperature"]), 1.0, "and feature sliders, past their own range")
	assert_gt(float(stack["Mouth_Lips_Height"]), 0.0)
	assert_lt(float(stack["Nose_BridgeProminence"]), 0.0)
	# Half an origin, half its features; and every feature is a target the bank holds.
	origins[CharacterAppearance.ORIGIN_AFRICAN] = 0.5
	for pair: Array in HumanMacros.target_stack(config, {}, origins):
		if pair[0] == "Mouth_Lips_Height":
			assert_almost_eq(float(pair[1]), float(stack["Mouth_Lips_Height"]) * 0.5, 1e-6)
	var bank := load(HumanBank.PATH) as HumanBank
	for origin: String in HumanMacros.ORIGIN_FEATURES:
		assert_true(names.has(origin), "%s is an origin of the catalogue" % origin)
		for key: String in HumanMacros.ORIGIN_FEATURES[origin]:
			assert_ne(bank.target_index(key), -1, "%s: %s is a target of the bank" % [origin, key])


func test_real_faces_widen_some_sliders() -> void:
	var stats: Dictionary = CharacterAppearance.face_stats()
	assert_gt(stats.size(), 5, "the survey's sliders are known")
	for key: String in stats:
		var entry: Dictionary = stats[key]
		assert_ne(CharacterAppearance.modifier_id(key), -1, "%s is a creator slider" % key)
		assert_between(float(entry["range"]), 1.0, 2.0, "%s: its reach" % key)
		assert_between(float(entry["sd"]), 0.0, 1.0)
	var key: String = stats.keys()[0]
	var a := CharacterAppearance.new()
	a.modifiers[CharacterAppearance.modifier_id(key)] = 1.0
	a.canonicalise()
	var weight: float = 0.0
	for pair: Array in a.modifier_stack():
		if pair[0] == key:
			weight = pair[1]
	assert_almost_eq(weight, CharacterAppearance.slider_range(key), 1e-6, "a slider at full travel reaches its range")
	assert_almost_eq(CharacterAppearance.slider_range("Nose_NostrilSize"), 1.0, 1e-6, "an unmeasured slider is as it was")


## The neck's own shapes: an Adam's apple is a man's, tendons stand out with age and leanness and are lost in fat.
func test_a_neck_goes_by_sex_age_and_build() -> void:
	var of := func(key: String, gender: float, years: float, fat: float, lean: float) -> float:
		for pair: Array in HumanMacros.neck_stack({"gender": gender, "age": HumanMacros.age_of(years), "height": 0.5}, fat, lean):
			if pair[0] == key:
				return pair[1]
		return -1.0
	assert_gt(of.call("Neck_Larynx", 1.0, 30.0, 0.0, 0.0), 0.9)
	assert_lt(of.call("Neck_Larynx", 0.0, 30.0, 0.0, 0.0), 0.2)
	var young: float = of.call("Neck_Tendon_Left", 0.0, 25.0, 0.0, 0.0)
	assert_eq(young, of.call("Neck_Tendon_Right", 0.0, 25.0, 0.0, 0.0))
	assert_gt(of.call("Neck_Tendon_Left", 0.0, 75.0, 0.0, 0.0), young + 0.2)
	assert_gt(of.call("Neck_Tendon_Left", 0.0, 25.0, 0.0, 1.0), young * 1.2)
	assert_lt(of.call("Neck_Tendon_Left", 0.0, 25.0, 1.0, 0.0), young * 0.3)
	for key: String in HumanMacros.NECK_SHAPES:
		assert_true(HumanMorph.shared().bank.target_names.has(key), "%s is in the bank" % key)
