extends GutTest
## LookFields: every field the character creator edits by its key, and the creator's draws over them -- a line's
## die, a menu's "Random", "All random", "Vary" -- keeping the locked fields, the character's sex and origin unless
## drawn, and the face within the creator's limits.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_look_fields.gd -gexit


## A look with something in every kind of field: a random one, a hair style and a beard.
func _look(seed_value: int = 11) -> CharacterAppearance:
	var look: CharacterAppearance = LookFields.random_like(seed_value, 0, CharacterAppearance.ORIGIN_WHITE)
	look.hair = 2
	look.cut = look.style_cut(2)
	look.beard = 1
	look.beard_cut = look.beard_style_cut(1)
	look.canonicalise()
	return look


func _same(a: Variant, b: Variant) -> bool:
	if a is float and b is float:
		return absf(a - b) <= 1.5 / 127.0
	return a == b


func test_every_key_copies_its_field() -> void:
	var from: CharacterAppearance = _look(11)
	var to: CharacterAppearance = LookFields.random_like(99, 1, CharacterAppearance.ORIGIN_AFRICAN)
	var keys: Array = LookFields.all_keys()
	assert_gt(keys.size(), 150, "every slider, colour, choice and garment row")
	for key: String in keys:
		assert_true(LookFields.value(from, key) != null, key)
		LookFields.copy(from, to, key)
		if not key.begins_with("axis:"):  # an axis' copy is a move along it: the next keys move it again
			assert_true(_same(LookFields.value(to, key), LookFields.value(from, key)), key)


func test_every_line_of_the_creator_has_a_known_key() -> void:
	var creator: CharacterCreator = (load("res://ui/character_creator/character_creator.tscn") as PackedScene).instantiate()
	add_child_autofree(creator)
	var keys: Array = LookFields.all_keys()
	for tab: StringName in CharacterCreator.TABS:
		creator._open_tab(tab)
		for sub: StringName in CharacterCreator.SUBTABS.get(tab, {&"": ""}):
			if sub != &"":
				creator._open_subtab(sub)
			var menu: Array = LookFields.menu_keys(tab, sub)
			for key: String in creator._row_buttons:
				assert_true(keys.has(key), "%s / %s: %s is a key" % [tab, sub, key])
				assert_true(menu.has(key), "%s / %s: %s belongs to its menu" % [tab, sub, key])


func test_varying_a_skin_gives_it_no_flaw() -> void:
	var look: CharacterAppearance = _look()
	look.scars = 0.0
	look.foundation = 0.0
	look.blush = 0.0
	look.vessels = 0.5
	look.canonicalise()
	var moved: int = 0
	for seed_value in 10:
		var out: CharacterAppearance = LookFields.vary(look, LookFields.menu_keys(&"skin", &""), {}, seed_value)
		assert_eq(out.scars, 0.0, "a skin without a scar gains none")
		assert_eq(Vector2(out.foundation, out.blush), Vector2.ZERO, "nor a bare one a make-up")
		assert_eq(out.skin_seed, look.skin_seed, "its marks stay where they are")
		moved += 1 if out.vessels != look.vessels else 0
	assert_gt(moved, 7, "one it has varies")


func test_all_random_keeps_what_is_locked() -> void:
	var look: CharacterAppearance = _look()
	var locked: Array = ["mod:Chin_Width", "axis:%s" % FaceAxes.axes()[0][0], "prop:skin_tone", "hair_style", "cut:curl",
		"prop:eye_colour", "macro:height", "mod:BodyType_Fat"]
	look.modifiers[CharacterAppearance.modifier_id("Chin_Width")] = 0.4
	look.modifiers[CharacterAppearance.modifier_id("BodyType_Fat")] = 0.6
	var locks: Dictionary = {}
	for k: String in locked:
		locks[k] = true
	assert_gt(absf(LookFields.value(look, locked[1])), 0.05, "the axis stands somewhere")
	for seed_value in 12:
		var out: CharacterAppearance = LookFields.draw(look, LookFields.all_keys(), locks, seed_value)
		for k: String in locked:
			assert_true(_same(LookFields.value(out, k), LookFields.value(look, k)), "seed %d: %s kept" % [seed_value, k])


# Was (2026-12-25): "All random" kept a locked face as numbers, whatever the sex and the origins drawn with it, where the
# creator's own sliders of these take the same person along.
func test_all_random_keeps_who_a_locked_face_is() -> void:
	var look: CharacterAppearance = _look()
	var own: PackedFloat32Array = FacePopulation.own(look)
	var locks: Dictionary = {}
	for k: String in LookFields.menu_keys(&"face", &"overall"):
		locks[k] = true
	var others: int = 0
	for seed_value in 12:
		var out: CharacterAppearance = LookFields.draw(look, LookFields.all_keys(), locks, seed_value)
		others += 1 if out.is_female() else 0
		_assert_own_face(out, own, "seed %d: the same person, whatever their sex and origins" % seed_value)
	assert_gt(others, 2, "of the other sex too")
	for seed_value in 6:
		var out: CharacterAppearance = LookFields.draw(look, LookFields.all_keys(), {"macro:age": true}, seed_value)
		assert_almost_eq(out.years(), look.years(), 0.5, "the age locked")
		_assert_own_face(out, FacePopulation.own(CharacterAppearance.random(seed_value)), "seed %d: the face drawn, of that age" % seed_value)


# Was (2026-12-25): with the age locked at 68, "All random" gave a face of 68 the dark full hair and the smooth skin of the person
# of thirty or so that the draw had met; and a menu's "Random" gave the hair or the skin of any age.
func test_what_is_drawn_for_a_kept_age_is_of_that_age() -> void:
	var look: CharacterAppearance = _look()
	var grey: Array[int] = [0, 0]
	var lines: Array[float] = [0.0, 0.0]
	var tries: int = 16
	for i in 2:
		look.macros["age"] = HumanMacros.age_of([22.0, 68.0][i])
		for seed_value in tries:
			var out: CharacterAppearance = LookFields.draw(look, LookFields.all_keys(), {"macro:age": true}, seed_value)
			assert_almost_eq(out.years(), look.years(), 0.5, "the age kept")
			var hair: CharacterAppearance = LookFields.draw(look, LookFields.menu_keys(&"hair", &""), {}, seed_value)
			for drawn: CharacterAppearance in [out, hair]:
				grey[i] += 1 if drawn.hair_grey > 0.3 else 0
			lines[i] += out.wrinkles / tries
			lines[i] += LookFields.draw(look, LookFields.menu_keys(&"skin", &""), {}, seed_value).wrinkles / tries
	assert_eq(grey[0], 0, "nobody of 22 is grey")
	assert_gt(grey[1], tries, "most are at 68")
	assert_gt(lines[1], lines[0] * 1.5, "and lined")


# Was (2026-12-25): the face of a person of another age and mix of origins was given as numbers.
func test_a_face_drawn_alone_is_set_among_the_character_s_own_people() -> void:
	var look: CharacterAppearance = _look()
	look.macros["age"] = HumanMacros.age_of(68.0)
	look.origins[CharacterAppearance.ORIGIN_AFRICAN] = 0.3
	for seed_value in 6:
		var out: CharacterAppearance = LookFields.draw(look, LookFields.menu_keys(&"face", &"overall"), {}, seed_value)
		var who: CharacterAppearance = LookFields.random_like(seed_value, int(look.is_female()), look.main_origin(), look.macros["age"])
		assert_eq(who.years(), look.years())
		_assert_own_face(out, FacePopulation.own(who), "seed %d: the person drawn, one of these people" % seed_value)


func _assert_own_face(look: CharacterAppearance, wanted: PackedFloat32Array, why: String) -> void:
	var own: PackedFloat32Array = FacePopulation.own(look)
	assert_eq(own.size(), wanted.size(), why)
	var worst: float = 0.0
	for k in own.size():
		if absf(float(look.modifiers.get(CharacterAppearance.modifier_id(FacePopulation.keys()[k]), 0.0))) < 0.999:
			worst = maxf(worst, absf(own[k] - wanted[k]))
	assert_lt(worst, 0.1, why)  # a slider is stored by 1/127 of its travel, 4 deviations; one at its end moves its axes


func test_a_menu_draw_changes_its_unlocked_lines_only() -> void:
	var look: CharacterAppearance = _look()
	var menu: Array = LookFields.menu_keys(&"face", &"jaw")
	var locks: Dictionary = {menu[0]: true}
	var others: Array = LookFields.all_keys().filter(func(k: String) -> bool: return not menu.has(k))
	var moved: int = 0
	for seed_value in 10:
		var out: CharacterAppearance = LookFields.draw(look, menu, locks, seed_value)
		assert_true(_same(LookFields.value(out, menu[0]), LookFields.value(look, menu[0])), "the locked line kept")
		for k: String in others:
			if not k.begins_with("axis:"):  # an axis reads the face sliders, the jaw's among them
				assert_true(_same(LookFields.value(out, k), LookFields.value(look, k)), "seed %d: %s untouched" % [seed_value, k])
		for k: String in menu.slice(1):
			if not _same(LookFields.value(out, k), LookFields.value(look, k)):
				moved += 1
		assert_lte(CreatorLimits.load_of(out), CreatorLimits.budget() + 0.01, "the face within the creator's budget")
	assert_gt(moved, 10, "the jaw's sliders are drawn, not left at 0")


func test_draws_keep_the_character_sex_and_origin() -> void:
	var look: CharacterAppearance = _look()
	for seed_value in 8:
		for menu: Array in [LookFields.menu_keys(&"skin", &""), LookFields.menu_keys(&"hair", &""),
				LookFields.menu_keys(&"face", &"overall")]:
			var out: CharacterAppearance = LookFields.draw(look, menu, {}, seed_value)
			assert_eq(out.is_female(), look.is_female())
			assert_eq(out.main_origin(), look.main_origin())
		var all_but_sex: CharacterAppearance = LookFields.draw(look, LookFields.all_keys(), {"macro:gender": true}, seed_value)
		assert_eq(all_but_sex.is_female(), look.is_female(), "the sex locked, all random keeps it")


func test_all_random_without_locks_is_a_random_look() -> void:
	assert_eq(LookFields.draw(_look(), LookFields.all_keys(), {}, 5).encode(), CharacterAppearance.random(5).encode())


func test_vary_moves_a_little_within_the_limits() -> void:
	var look: CharacterAppearance = _look()
	var menu: Array = LookFields.menu_keys(&"face", &"overall")
	var locks: Dictionary = {"axis:%s" % FaceAxes.axes()[1][0]: true}
	var out: CharacterAppearance = LookFields.vary(look, menu, locks, 3)
	var moved: int = 0
	for k: String in menu:
		if k.begins_with("mod:") and not _same(LookFields.value(out, k), LookFields.value(look, k)):
			moved += 1
	assert_gt(moved, 5, "the face moved")
	var locked: String = locks.keys()[0]
	assert_true(_same(LookFields.value(out, locked), LookFields.value(look, locked)), "the locked axis kept")
	for k: String in LookFields.menu_keys(&"body", &"shape"):
		assert_true(_same(LookFields.value(out, k), LookFields.value(look, k)), "%s: another menu untouched" % k)
	assert_lte(CreatorLimits.load_of(out), CreatorLimits.budget() + 0.01)


# Was (2026-12-25): each "Vary" moved the slider every face of the population wears whole, by which it is told: after a few,
# the sex, the age and the origins no longer took the face along.
func test_a_face_varied_again_and_again_is_still_of_the_population() -> void:
	var look: CharacterAppearance = _look()
	for seed_value in 60:
		look = LookFields.vary(look, LookFields.menu_keys(&"face", &"overall"), {}, seed_value)
	assert_false(FacePopulation.own(look).is_empty())


func test_the_marks_layout_leaves_the_rest_of_the_seed() -> void:
	for of: int in [0, 1, 996, 610000, 123456789, 0xFFFFFF00] as Array[int]:
		for layout: int in [0, 5, 996] as Array[int]:
			var out: int = CharacterCreator._laid_out(of, layout)
			assert_between(out, 0, 0xFFFFFFFF, "a seed is stored in 32 bits")
			assert_eq(out % CharacterCreator.SKIN_LAYOUTS, layout, "the layout asked")
			assert_eq(out % HumanAppearance.BEARD_THICKNESSES, of % HumanAppearance.BEARD_THICKNESSES, "a beard as thick")
			if of < 0xF0000000:
				assert_eq(CharacterCreator._laid_out(out, of % CharacterCreator.SKIN_LAYOUTS), of, "and back, the same person")


func test_draws_are_deterministic() -> void:
	var look: CharacterAppearance = _look()
	var menu: Array = LookFields.menu_keys(&"face", &"mouth")
	assert_eq(LookFields.draw(look, menu, {}, 7).encode(), LookFields.draw(look, menu, {}, 7).encode())
	assert_eq(LookFields.vary(look, menu, {}, 7).encode(), LookFields.vary(look, menu, {}, 7).encode())
