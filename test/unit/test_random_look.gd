extends GutTest
## RandomLook: who a seed appears as, theme by theme -- the person, the hair, the beard, the eyebrows, the face, the body,
## the skin, the garments -- each drawn as often as real people have it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_random_look.gd -gexit

const PEOPLE: int = 1200

static var _drawn: Array[CharacterAppearance] = []


func _people() -> Array[CharacterAppearance]:
	if _drawn.is_empty():
		for seed_value in PEOPLE:
			_drawn.append(RandomLook.draw(seed_value))
	return _drawn


func after_all() -> void:
	_drawn.clear()


func _share(of: Array, holds: Callable) -> float:
	return float(of.filter(holds).size()) / maxi(of.size(), 1)


func test_a_seed_is_one_person_whoever_asks() -> void:
	for seed_value in 60:
		var who: CharacterAppearance = RandomLook.person(seed_value)
		var whole: CharacterAppearance = _people()[seed_value]
		assert_eq(who.is_female(), whole.is_female())
		assert_eq(who.main_origin(), whole.main_origin())
		assert_almost_eq(who.years(), whole.years(), 0.2)
		assert_eq(whole.encode(), CharacterAppearance.random(seed_value).encode())


func test_the_groups_of_origins_are_as_likely() -> void:
	var count: Array[int] = [0, 0, 0, 0, 0, 0]
	for a in _people():
		count[mini(a.main_origin(), 5)] += 1
	for group in count.size():
		assert_between(count[group], PEOPLE / 8, PEOPLE / 4.5, "group %d: about one in six" % group)


func test_the_numbers_of_a_theme_are_its_own() -> void:
	var one := RandomLook.Numbers.new(7, "hair")
	var same := RandomLook.Numbers.new(7, "hair")
	var other := RandomLook.Numbers.new(7, "brows")
	var alike: int = 0
	for i in 50:
		var v: float = one.unit()
		assert_eq(v, same.unit(), "the same numbers for the same seed")
		alike += 1 if v == other.unit() else 0
	assert_eq(alike, 0, "another theme, other numbers")
	var sum := Vector2.ZERO
	for i in 4000:
		var v: float = one.normal()
		sum += Vector2(v, v * v)
	assert_almost_eq(sum.x / 4000.0, 0.0, 0.06)
	assert_almost_eq(sum.y / 4000.0, 1.0, 0.08, "one deviation")
	var picked: Array[int] = [0, 0, 0]
	for i in 3000:
		picked[one.pick([1.0, 0.0, 3.0])] += 1
	assert_eq(picked[1], 0, "what weighs nothing is never picked")
	assert_between(picked[2], 2100, 2400, "three times in four")
	assert_eq(one.pick([0.0, 0.0], 5), 5, "nothing to pick from")


## Pale eyes are a European's half the time, some people's elsewhere, and next to nobody's in Africa and East Asia; the
## brown ones go from near black to amber.
func test_eyes_go_by_origin() -> void:
	var colours: Array = CharacterAppearance.catalogue()["eye_colours"]
	for name in RandomLook.EYES_BROWN + RandomLook.EYES_PALE:
		assert_has(colours, name, "a colour of the catalogue")
	assert_eq(RandomLook.EYES_BROWN.size() + RandomLook.EYES_PALE.size(), colours.size(), "every colour is drawn")
	assert_eq(CharacterAppearance.EYE_TINTS.size(), colours.size(), "and has its tint")
	assert_eq(RandomLook.PALE_CHANCE.size(), FacePopulation.GROUPS.size())
	var pale := {}
	var people := {}
	var seen := {}
	for seed_value in 1500:
		var a: CharacterAppearance = RandomLook.person(seed_value)
		var group: int = mini(a.main_origin(), FacePopulation.GROUPS.size() - 1)
		RandomLook._draw_eyes(a, a.main_origin(), RandomLook.Numbers.new(seed_value, "colours"))
		people[group] = people.get(group, 0) + 1
		pale[group] = pale.get(group, 0) + int(RandomLook.EYES_PALE.has(colours[a.eye_colour]))
		seen[a.eye_colour] = true
	assert_eq(seen.size(), colours.size(), "no colour is left out")
	for group: int in people:
		assert_almost_eq(float(pale[group]) / people[group], RandomLook.PALE_CHANCE[group], 0.09, FacePopulation.GROUPS[group])


## A woman's eyebrows are thin and sparse more often than a man's, and brows thin out with age: as photos show them.
func test_eyebrows_go_by_sex_and_age() -> void:
	var stats: Dictionary = CharacterAppearance.hair_stats()["brows"]
	for sex: String in ["female", "male"]:
		assert_eq((stats[sex]["by_age"] as Array).size(), (CharacterAppearance.hair_stats()["age_bands"] as Array).size())
		for shares: Array in stats[sex]["by_age"]:
			assert_eq(shares.size(), CharacterAppearance.choice_count("eyebrows"), "a share per style of the catalogue")
		for group: String in FacePopulation.GROUPS:
			assert_eq((stats[sex]["by_origin"][group] as Array).size(), CharacterAppearance.choice_count("eyebrows"), group)
	var women: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.is_female())
	var men: Array = _people().filter(func(a: CharacterAppearance) -> bool: return not a.is_female())
	# How heavy they are, as they read on one face (PhotoBrows).
	var heavy := func(of: Array) -> float:
		var sum: float = 0.0
		for a: CharacterAppearance in of:
			var worn := {"style": a.eyebrows, "shade": 0, "density": a.brow_density, "thickness": a.brow_thickness}
			sum += float(PhotoBrows.expected(worn, false, 0.9)["body"])
		return sum / of.size()
	assert_lt(heavy.call(women), heavy.call(men) - 0.005, "a woman's are lighter")
	var old: Array = men.filter(func(a: CharacterAppearance) -> bool: return a.years() > 50.0)
	var young: Array = men.filter(func(a: CharacterAppearance) -> bool: return a.years() < 30.0)
	assert_lt(heavy.call(old), heavy.call(young), "they thin out with age")
	var full := func(of: Array) -> float:
		var sum: float = 0.0
		for a: CharacterAppearance in of:
			sum += a.brow_density
		return sum / of.size()
	assert_lt(full.call(old), full.call(young) - 0.03, "and lose some of their hairs")
	assert_lt(full.call(women), full.call(men) - 0.01, "a woman's have fewer")
	var thick := func(of: Array) -> float:
		var sum: float = 0.0
		for a: CharacterAppearance in of:
			sum += a.brow_thickness
		return sum / of.size()
	assert_almost_eq(thick.call(_people()), 0.57, 0.05, "a little thicker than the middle of the slider, taken together")
	var oldest: Array = men.filter(func(a: CharacterAppearance) -> bool: return a.years() > 62.0)
	assert_lt(thick.call(oldest), thick.call(young) - 0.06, "an old man's are thinner")
	for a in _people():
		assert_between(a.brow_density, RandomLook.BROWS_LEAST - 0.01, 1.0)
	var unusual := func(a: CharacterAppearance) -> bool: return absf(a.brow_thickness - 0.5) > 0.2
	assert_gt(_share(_people(), unusual), 0.25, "and people differ")
	for a in _people():
		if a.brow_shade > 0:
			assert_lt(a.hair_eumelanin, RandomLook.FAIR_HAIR, "a shade of their own over fair hair only")


# Was (2026-12-27): every random person's brows lay as the mean face's: too high on men and past thirty, their tails flat, which hardens a
# face.
func test_brows_lie_by_sex_age_and_origin() -> void:
	var usual := func(key: String, holds: Callable) -> float:
		var id: int = CharacterAppearance.modifier_id(key)
		var some: Array = _people().filter(holds)
		return some.reduce(func(sum: float, a: CharacterAppearance) -> float: return sum + float(a.modifiers.get(id, 0.0)), 0.0) / some.size()
	var women := func(a: CharacterAppearance) -> bool: return a.is_female()
	var men := func(a: CharacterAppearance) -> bool: return not a.is_female()
	var girls := func(a: CharacterAppearance) -> bool: return a.is_female() and a.years() < 28.0
	var ladies := func(a: CharacterAppearance) -> bool: return a.is_female() and a.years() > 45.0
	assert_lt(usual.call("Eyes_EyebrowsHeight", men), usual.call("Eyes_EyebrowsHeight", women) - 0.05, "a man's are lower")
	assert_lt(usual.call("Eyes_EyebrowsTail", men), usual.call("Eyes_EyebrowsTail", girls) - 0.1, "their tails fall more than a young woman's")
	assert_lt(usual.call("Eyes_EyebrowsTail", ladies), usual.call("Eyes_EyebrowsTail", girls) - 0.08, "hers do with age")
	var indian := func(a: CharacterAppearance) -> bool: return a.is_female() and a.main_origin() >= 5
	var african := func(a: CharacterAppearance) -> bool: return a.is_female() and a.main_origin() == 0
	assert_lt(usual.call("Eyes_EyebrowsHeight", indian), usual.call("Eyes_EyebrowsHeight", african) - 0.4, "by where one's family is from")
	for key in PhotoBrows.SLIDERS:
		var id: int = CharacterAppearance.modifier_id(key)
		var worn: Array = _people().map(func(a: CharacterAppearance) -> float: return float(a.modifiers.get(id, 0.0)))
		assert_gt(float(worn.max()) - float(worn.min()), 0.5, "people differ: %s" % key)


func test_skins_tell_age_and_sex() -> void:
	var young: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.years() < 25.0)
	var older: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.years() > 45.0)
	var spotted := func(a: CharacterAppearance) -> bool: return a.blemishes > 0.0
	assert_between(_share(young, spotted), 0.25, 0.5, "spots come with youth")
	assert_lt(_share(older, spotted), 0.15, "and go with it")
	var fair: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.skin_tone < 0.2)
	var dark: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.skin_tone > 0.4)
	var veined := func(a: CharacterAppearance) -> bool: return a.vessels > 0.0
	assert_gt(_share(fair, veined), 0.08, "broken vessels show on fair skin")
	assert_eq(_share(dark, veined), 0.0, "not on dark skin")
	assert_between(_share(_people(), func(a: CharacterAppearance) -> bool: return a.scars > 0.0), 0.02, 0.1, "few have a scar")


## Of Europeans under 55, one woman in four has fair hair and one man in twenty, and few are red-haired; elsewhere next to nobody is either.
func test_hair_is_as_dark_and_as_red_as_people_s() -> void:
	var fair := func(a: CharacterAppearance) -> bool: return a.hair_eumelanin < RandomLook.FAIR_HAIR
	var red := func(a: CharacterAppearance) -> bool: return a.hair_pheomelanin > 0.45
	var white: int = CharacterAppearance.ORIGIN_WHITE
	var of := func(european: bool, female: bool) -> Array:
		return _people().filter(func(a: CharacterAppearance) -> bool:
			return a.years() < 55.0 and (a.main_origin() == white) == european and a.is_female() == female)
	var women: Array = of.call(true, true)
	var men: Array = of.call(true, false)
	assert_between(_share(women + men, fair), 0.08, 0.25, "one in seven")
	assert_gt(_share(women, fair), _share(men, fair) + 0.05, "women more than men")
	assert_between(_share(women + men, red), 0.005, 0.12, "red hair is rare")
	for female: bool in [false, true]:
		assert_eq(_share(of.call(false, female), fair), 0.0, "no blond there")
		assert_lt(_share(of.call(false, female), red), 0.01, "nor a redhead")


## As in the photos: a woman's hair turns grey, or shows it, some years after a man's.
func test_hair_greys_with_age_a_man_s_first() -> void:
	var grey := func(a: CharacterAppearance) -> bool: return a.hair_grey > 0.15  # from where grey shows
	var at := func(female: bool, from: float, to: float) -> float:
		var of: Array = _people().filter(
				func(a: CharacterAppearance) -> bool: return a.is_female() == female and a.years() >= from and a.years() < to)
		return _share(of, grey)
	for female: bool in [false, true]:
		assert_lt(at.call(female, 18.0, 34.0), 0.04, "nobody young is grey")
		assert_gt(at.call(female, 62.0, 90.0), 0.4, "most old people are")
	assert_gt(at.call(false, 52.0, 66.0), at.call(true, 52.0, 66.0) + 0.05, "a man's first")
	var white: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.years() > 60.0 and a.hair_grey > 0.8)
	assert_lt(white.size(), 0.15 * _people().filter(func(a: CharacterAppearance) -> bool: return a.years() > 60.0).size(),
			"snow white is the lot of few, even past 60")


## Of FFHQ's men, a fifth at 18-25 years have hair over the forehead, 4 % past 40 -- and then never down to the brows.
func test_a_man_s_fringe_goes_with_youth() -> void:
	var men: Array = _people().filter(func(a: CharacterAppearance) -> bool: return not a.is_female())
	var young: Array = men.filter(func(a: CharacterAppearance) -> bool: return a.years() < 25.0)
	var older: Array = men.filter(func(a: CharacterAppearance) -> bool: return a.years() > RandomLook.FRINGE_AGES.y)
	var fringed := func(a: CharacterAppearance) -> bool: return a.cut.fringe > 0.0
	assert_gt(_share(young, fringed), 0.18)
	assert_lt(_share(older, fringed), 0.1)
	for a: CharacterAppearance in older:
		assert_lte(a.cut.fringe, RandomLook.FRINGE_PARTIAL.y + 0.01, "a man of %d with hair to his brows" % int(a.years()))


## What a bald man has left he shaves or clips to the skin, the more so the younger; else he keeps it short.
func test_bald_men_keep_little_hair() -> void:
	var bands: int = (CharacterAppearance.hair_stats()["age_bands"] as Array).size()
	assert_eq(RandomLook.BALD_SHAVEN.size(), bands, "a share per age band")
	assert_eq(RandomLook.BALD_CLIPPED.size(), bands, "a share per age band")
	var last: float = 1.0
	for band in bands:
		var shaven: int = 0
		var clipped: int = 0
		for seed_value in 500:
			var a := CharacterAppearance.new()
			a.hair = 1
			var cut := HairCut.new()
			cut.length = 0.5
			cut.low_line = 0.4
			RandomLook._draw_baldness(a, cut, {"bald": 1.0, "balding": 0.0}, band, RandomLook.Numbers.new(seed_value, "hair"))
			assert_lte(cut.length, 0.2, "short")
			assert_gte(minf(cut.recession, cut.crown_bald), 0.65, "over a bare dome")
			assert_eq(cut.low_line, 0.0)
			shaven += 1 if a.hair == 0 else 0
			clipped += 1 if a.hair != 0 and cut.length <= RandomLook.BALD_CLIPPED_LENGTH else 0
		assert_almost_eq(shaven / 500.0, RandomLook.BALD_SHAVEN[band], 0.06)
		var bare: float = (shaven + clipped) / 500.0
		assert_lt(bare, last, "the older, the more men keep what they have")
		last = bare
	assert_eq(_people().filter(func(a: CharacterAppearance) -> bool: return a.is_female() and a.hair == 0).size(), 0)
	var bald: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.hair == 0)
	assert_between(bald.size(), PEOPLE / 200, PEOPLE / 25, "a few men with a shaven head")


## The crown is not seen from the front, so photos tell nothing of it: only a man who is balding loses hair there. By what
## the reader had put there, nearly every man was tonsured.
func test_only_balding_men_are_bald_at_the_crown() -> void:
	var bald: Callable = func(a: CharacterAppearance) -> bool: return a.cut != null and a.cut.crown_bald > 0.01
	assert_eq(_share(_people().filter(func(a: CharacterAppearance) -> bool: return a.is_female()), bald), 0.0, "no woman is")
	var men: Array = _people().filter(func(a: CharacterAppearance) -> bool: return not a.is_female())
	var young: float = _share(men.filter(func(a: CharacterAppearance) -> bool: return a.years() < 30.0), bald)
	var old: float = _share(men.filter(func(a: CharacterAppearance) -> bool: return a.years() > 60.0), bald)
	gut.p("bald at the crown: %.0f %% of the men under 30, %.0f %% over 60" % [young * 100.0, old * 100.0])
	assert_lt(young, 0.2, "few young men are")
	assert_gt(old, young + 0.15, "and more of the old")


func test_lips_worn_go_by_sex_and_age() -> void:
	assert_eq(RandomLook.LIPS_FAIR.size(), CharacterAppearance.LIP_TINTS.size(), "one share per tint")
	assert_eq(RandomLook.LIPS_DARK.size(), CharacterAppearance.LIP_TINTS.size(), "one share per tint")
	var worn := func(a: CharacterAppearance) -> bool: return a.lip_colour > 0
	var women: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.is_female())
	assert_eq(_share(_people().filter(func(a: CharacterAppearance) -> bool: return not a.is_female()), worn), 0.0)
	assert_between(_share(women.filter(func(a: CharacterAppearance) -> bool: return a.years() < 35.0), worn), 0.28, 0.46)
	assert_lt(_share(women.filter(func(a: CharacterAppearance) -> bool: return a.years() > 60.0), worn), 0.2)


func test_eyes_made_up_go_by_sex_age_and_lips() -> void:
	assert_eq(RandomLook.SHADOWS_WORN.size(), CharacterAppearance.SHADOW_TINTS.size(), "one share per shadow")
	for table: Array in [RandomLook.LINED[0], RandomLook.LINED[1], RandomLook.UNDER_LINED, RandomLook.SHADED]:
		assert_eq(table.size(), CharacterAppearance.LINER_NAMES.size(), "and per line")
	for table: Array in RandomLook.LINED + RandomLook.UNDER_LINED + RandomLook.SHADED:
		assert_almost_eq(float(table.reduce(func(sum: float, share: float) -> float: return sum + share, 0.0)), 1.0, 0.001)
	var worn := func(a: CharacterAppearance) -> bool: return a.eyelashes > 0
	var painted := func(a: CharacterAppearance) -> bool: return a.eye_paint() > 0.0
	var men: Array = _people().filter(func(a: CharacterAppearance) -> bool: return not a.is_female())
	assert_eq(_share(men, worn) + _share(men, painted), 0.0, "men's eyes are bare")
	var women: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.is_female())
	var young: Array = women.filter(func(a: CharacterAppearance) -> bool: return a.years() < 40.0)
	assert_between(_share(young, worn), 0.34, 0.54, "half of what the photos show, where people are dressed for a picture")
	assert_lt(_share(women.filter(func(a: CharacterAppearance) -> bool: return a.years() > 62.0), worn), _share(young, worn) - 0.1)
	var lipstick: Array = young.filter(func(a: CharacterAppearance) -> bool: return a.lip_colour > 0)
	var bare: Array = young.filter(func(a: CharacterAppearance) -> bool: return a.lip_colour == 0)
	assert_gt(_share(lipstick, worn), _share(bare, worn) + 0.4, "the one seldom goes without the other")
	assert_eq(_share(women.filter(func(a: CharacterAppearance) -> bool: return not worn.call(a)), painted), 0.0, "no shadow without a mascara")
	var made_up: Array = women.filter(worn)
	var unlined := func(a: CharacterAppearance) -> bool: return a.eye_liner == 0
	var winged := func(a: CharacterAppearance) -> bool: return a.eye_liner == 3
	assert_between(_share(made_up, unlined), 0.15, 0.42, "a mascara alone now and then")
	assert_between(_share(made_up, winged), 0.03, 0.2, "and some lines go on past the eye")
	assert_between(_share(made_up, func(a: CharacterAppearance) -> bool: return a.eye_shadow > 0), 0.15, 0.45, "one in three with a shadow")
	assert_between(_share(made_up, func(a: CharacterAppearance) -> bool: return a.eye_under > 0), 0.12, 0.42, "or a line under the eyes")


# FFHQ's women whose eyes and lips are both made up have the more even skin, and pinker cheekbones; with one alone, less so.
func test_the_skin_s_make_up_goes_with_the_rest_of_it() -> void:
	var both: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.eyelashes > 0 and a.lip_colour > 0)
	var one: Array = _people().filter(func(a: CharacterAppearance) -> bool: return (a.eyelashes > 0) != (a.lip_colour > 0))
	var none: Array = _people().filter(func(a: CharacterAppearance) -> bool: return a.eyelashes == 0 and a.lip_colour == 0)
	assert_gt(both.size(), 30)
	assert_eq(_share(none, func(a: CharacterAppearance) -> bool: return a.foundation + a.blush > 0.0), 0.0, "bare faces, men's too: none")
	for product: String in ["foundation", "blush"]:
		var worn := func(some: Array) -> Array: return some.map(func(a: CharacterAppearance) -> float: return a.get(product))
		var usual := func(some: Array) -> float:
			return worn.call(some).reduce(func(sum: float, v: float) -> float: return sum + v, 0.0) / some.size()
		assert_gt(usual.call(both), 1.4 * usual.call(one), "with both, more %s" % product)
		var amounts: Array = worn.call(both)
		assert_gt(float(amounts.max()), float(amounts.min()) + 0.3, "more or less of it")


# A dimple in the chin was the creator's alone to give: nobody drawn at random had one.
func test_a_few_chins_have_a_dimple() -> void:
	var share := Vector2.ZERO
	var deep: float = 0.0
	const MANY: int = 6000
	for seed_value in MANY:
		var look := CharacterAppearance.new()
		look.macros["gender"] = 0.03 if seed_value % 2 == 0 else 0.97
		RandomLook._draw_chin(look, RandomLook.Numbers.new(seed_value, "chin"))
		if look.chin_cleft() > 0.0:
			share[seed_value % 2] += 2.0 / MANY
			deep += look.chin_cleft()
	assert_almost_eq(share.x, 0.025, 0.01, "one woman in forty")
	assert_almost_eq(share.y, 0.07, 0.015, "one man in fourteen")
	assert_between(deep / (0.5 * MANY * (share.x + share.y)), 0.4, 0.6, "most of them faint")


func test_ears_differ_from_head_to_head() -> void:
	for key in RandomLook.EAR_KEYS:
		var id: int = CharacterAppearance.modifier_id(key)
		assert_ne(id, -1, "%s is a creator slider" % key)
		var worn: Array = _people().map(func(a: CharacterAppearance) -> float: return float(a.modifiers.get(id, 0.0)))
		assert_between(float(worn.max()), 0.5, 1.0, key)
		assert_gte(float(worn.min()), 0.0)


# Was (2026-12-29): eyebrows were drawn as low as their sliders go, on heads whose own are low too: the bone of the brows hung over the
# root of the nose in a step, on one random person in ten.
func test_no_eyebrow_is_drawn_lower_nor_higher_than_photos_have_them() -> void:
	var lowest: float = 0.0
	for seed_value in 400:
		var a: CharacterAppearance = RandomLook.draw(seed_value)
		for k in PhotoBrows.LINE_AT.size():
			var moved: float = 0.0
			for j in PhotoBrows.SLIDERS.size():
				var key: String = PhotoBrows.SLIDERS[j]
				moved += float(a.modifiers.get(CharacterAppearance.modifier_id(key), 0.0)) * CharacterAppearance.slider_range(key) \
						* float(PhotoBrows.SLIDER_MOVES[j][k])
			lowest = minf(lowest, moved / -RandomLook.BROWS_LOWEST[k])
			if moved < RandomLook.BROWS_LOWEST[k] - 0.003 or moved > RandomLook.BROWS_HIGHEST[k] + 0.003:
				fail_test("seed %d, place %d: %.3f of the distance between the pupils" % [seed_value, k, moved])
	assert_almost_eq(lowest, -1.0, 0.05, "and some are as low as that")
