extends GutTest

## ComplexionMaps: every person's own skin colours, baked into the layers of one texture.

const CHEEK := Vector2i(80, 140)
const FOREHEAD := Vector2i(128, 58)
const LIPS: Array[Vector2i] = [Vector2i(128, 163), Vector2i(128, 168)]
## The rows of the upper lids' fold.
const LIDS := Vector2i(70, 100)
## The middle of an upper lid, and the skin beside a wing of the nose.
const LID := Vector2i(94, 88)
const WING := Vector2i(108, 134)
## The middle of a blusher.
const CHEEKBONE := Vector2i(67, 115)


func before_all() -> void:
	ComplexionMaps.adopt_native()
	ComplexionMaps.prepare()


func after_each() -> void:
	ComplexionMaps.clear()


func test_the_model_and_its_c_sharp_are_there() -> void:
	assert_true(ComplexionModel.load_shared() is ComplexionModel, "the model is packed")
	assert_gt(ComplexionMaps.build_now(_look(3), 1), 0, "a face gets a layer of its own")


func test_the_same_person_gets_the_same_skin_and_another_another() -> void:
	var one: PackedByteArray = _map(_look(3))
	assert_eq(one, _map(_look(3)), "baked twice, the same")
	assert_ne(one, _map(_look(4)))
	assert_eq(one.size(), ComplexionMaps.SIDE * ComplexionMaps.SIDE * 4)


func test_the_ears_the_neck_and_the_scalp_keep_the_painted_skin() -> void:
	var map: PackedByteArray = _map(_look(3))
	for at: Vector2i in [Vector2i(2, 128), Vector2i(253, 128), Vector2i(128, 2), Vector2i(128, 253)]:
		assert_eq(_texel(map, at), Vector3i(128, 128, 128), "nothing at %s" % at)


func test_redness_shows_less_through_a_dark_skin() -> void:
	var light: float = _redder(_look(3, 0.1))
	var dark: float = _redder(_look(3, 0.95))
	assert_gt(light, 0.05, "a red cheek is redder than a pale one")
	assert_between(dark, 0.0, light * 0.6)


func test_a_far_face_shares_its_kind_of_skin() -> void:
	var one: CharacterAppearance = _look(3)
	var other: CharacterAppearance = one.duplicate_appearance()
	other.redness = 0.9
	assert_eq(ComplexionMaps.build_now(one, 1, false), ComplexionMaps.build_now(other, 2, false), "seen from afar, one map for both")
	assert_ne(ComplexionMaps.build_now(one, 1), ComplexionMaps.build_now(other, 2), "from near, each their own")


func test_a_worker_bakes_what_is_asked_for() -> void:
	var look: CharacterAppearance = _look(5)
	assert_eq(ComplexionMaps.request(look, 1, true), -1, "not there at once")
	var layer: int = -1
	for i in 600:
		await get_tree().process_frame
		layer = ComplexionMaps.request(look, 1, true)
		if layer != -1:
			break
	assert_gt(layer, 0, "there soon after")


func test_layers_are_used_again_and_nobody_loses_theirs() -> void:
	var keep: int = ComplexionMaps.build_now(_look(0), 1000)
	for i in ComplexionMaps.LAYERS + 4:
		var layer: int = ComplexionMaps.build_now(_look(i + 1), 2)  # one face, changing its look over and over
		assert_ne(layer, keep, "the layer someone shows is not taken")
		assert_between(layer, 1, ComplexionMaps.LAYERS - 1)
	assert_eq(ComplexionMaps.build_now(_look(0), 1000), keep)


func test_more_faces_than_layers_share_the_kinds() -> void:
	for i in ComplexionMaps.LAYERS - 1:
		ComplexionMaps.build_now(_look(i), i + 1)
	assert_true(ComplexionMaps.request(_look(900), 900, true) <= 0, "no room: no layer of its own")
	assert_true(ComplexionMaps.refused(900), "to ask again")
	assert_false(ComplexionMaps.refused(7), "who has theirs has not to")
	ComplexionMaps.release(7)
	assert_eq(ComplexionMaps.request(_look(900), 900, true), -1, "someone left: baking")
	assert_false(ComplexionMaps.refused(900))


# Was (2026-12-25): a face refused its own colours kept its kind's until it was walked away from: nothing asked again.
func test_a_face_refused_its_own_colours_gets_them_once_there_is_room() -> void:
	for i in ComplexionMaps.LAYERS - 1:
		ComplexionMaps.build_now(_look(i), i + 1)
	var puppet: Node3D = (load("res://scenes/_universe/characters/humanoids/human_puppet.tscn") as PackedScene).instantiate()
	add_child_autofree(puppet)
	var looks: HumanAppearance = puppet.get_node(^"HumanAppearance")
	looks.use_lods = false
	looks.set_appearance_now(_look(900))
	assert_true(ComplexionMaps.refused(looks.get_instance_id()), "every layer is worn")
	ComplexionMaps.release(7)
	var shown: int = looks._complexion
	for k in 600:
		looks.set_detail(true)  # as PlayerClient says it, a few times a second
		await get_tree().process_frame
		if looks._complexion != shown:
			break
	assert_ne(looks._complexion, shown, "somebody left: its own")
	assert_false(ComplexionMaps.refused(looks.get_instance_id()))


func test_people_seen_from_afar_leave_room_for_the_nearest() -> void:
	var kinds: Dictionary = {}
	for k in 250:
		kinds[hash(ComplexionMaps.figures(CharacterAppearance.random(k + 77), false))] = true
	assert_lt(kinds.size(), ComplexionMaps.LAYERS * 2 / 3, "a crowd of %d kinds" % kinds.size())


func test_lines_come_with_age_and_are_one_s_own() -> void:
	const UNDER_EYES := 3
	for sex: float in [-1.0, 1.0]:
		var young: PackedFloat32Array = ComplexionMaps.line_depths(0.0, sex, -1)
		var old: PackedFloat32Array = ComplexionMaps.line_depths(1.0, sex, -1)
		assert_eq(young.size(), ComplexionMaps.LINES_MAN.size())
		assert_eq(young.size(), ComplexionMaps.LINES_SPREAD.size())
		for zone in young.size():
			if zone != UNDER_EYES:  # (that one is there at twenty)
				assert_lt(young[zone], 0.2, "zone %d: a young face is smooth" % zone)
				assert_gt(old[zone], young[zone] * 2.0, "zone %d: an old one is lined" % zone)
	assert_eq(ComplexionMaps.line_depths(0.7, 0.0, 12), ComplexionMaps.line_depths(0.7, 0.0, 12), "whose they are does not change")
	assert_ne(ComplexionMaps.line_depths(0.7, 0.0, 12), ComplexionMaps.line_depths(0.7, 0.0, 13), "nor are they everyone's")


# Was (2026-12-28): the lines of people of an age were all much alike, a third deeper or less so. On photos one of forty has none on the
# forehead, another has as many as most have at seventy; and who has them there need not have them about the eyes.
func test_each_zone_has_its_own_luck() -> void:
	var sums: Dictionary = {}
	for key in ComplexionMaps.LID_KEY + 1:
		var values: Array[float] = []
		for seed_value in 2000:
			values.append(ComplexionMaps.luck(seed_value * 37 + 5, key))
		sums[key] = values
		var mean: float = values.reduce(func(a: float, b: float) -> float: return a + b) / values.size()
		var square: float = values.reduce(func(a: float, b: float) -> float: return a + b * b, 0.0) / values.size()
		assert_almost_eq(mean, 0.0, 0.08, "key %d: as often more as less" % key)
		assert_almost_eq(sqrt(square - mean * mean), 1.0, 0.06, "key %d: by standard deviations" % key)
	for key in ComplexionMaps.LID_KEY:
		var both: float = 0.0
		for i in 2000:
			both += float(sums[key][i]) * float(sums[key + 1][i]) / 2000.0
		assert_almost_eq(both, 0.0, 0.08, "keys %d and %d: each its own" % [key, key + 1])


# The two languages give a seed the same skin: the one a photo's lines are looked for with, and the one they are drawn with.
func test_the_nearest_skin_has_the_lines_asked_for() -> void:
	ComplexionMaps.adopt_native()
	if ComplexionMaps._native == null:
		fail_test("ComplexionMaps needs its C# (rebuild the C#)")
		return
	var asked := PackedFloat32Array([1.2, -1.0, 0.5, 0.0, -0.6, 0.9, 0.0, 0.0, 1.0])
	var skin: int = ComplexionMaps.nearest_skin(asked, PackedFloat32Array())
	assert_between(skin, 0, ComplexionMaps.SEEDS - 1)
	assert_eq(ComplexionMaps.nearest_skin(asked, PackedFloat32Array()), skin, "the same each time")
	var off: float = 0.0
	for zone in asked.size():
		off += pow(log(ComplexionMaps.own_lines(zone, skin)) - asked[zone], 2.0) / asked.size()
	assert_lt(sqrt(off), 0.3, "a fourth deeper or less so than asked, no more")
	for kind: float in [0.0, 1.0, 2.0]:
		var place: float = float(ComplexionMaps.nearest_skin(asked, PackedFloat32Array([kind, 0.8, 5.0, 2.0]))) / ComplexionMaps.SEEDS
		var pick: float = fposmod(place * 29.31, 1.0)
		assert_eq(0.0 if pick < 0.45 else 1.0 if pick < 0.75 else 2.0, kind, "the dimple's shape asked for")
		assert_almost_eq(fposmod(place * 17.93, 1.0), 0.8, 0.35, "about at the height asked for")


func test_the_shader_reads_lines_as_deep_as_they_are_told() -> void:
	var text: String = FileAccess.get_file_as_string("res://assets/_universe/characters/human/shaders/human_skin_detail.gdshaderinc")
	var found: RegExMatch = RegEx.create_from_string("const float LINES_FULL = ([0-9.]+);").search(text)
	assert_not_null(found)
	assert_eq(float(found.get_string(1)), ComplexionMaps.LINES_FULL)
	for full: Array in [ComplexionMaps.LINES_MAN, ComplexionMaps.LINES_WOMAN]:
		assert_lt(full.max(), ComplexionMaps.LINES_FULL, "the deepest of most people's fits")


# Every upper lid was a smooth ball, then every one had the same dark crescent.
func test_upper_lids_have_a_fold_or_not() -> void:
	var folded: int = 0
	for who in 200:
		assert_gt(ComplexionMaps.lid_fold(0.0, 0.0, who), 0.1)
		folded += 1 if ComplexionMaps.lid_fold(1.0, 0.0, who) > 0.1 else 0
	assert_between(folded, 80, 140, "about half of East Asian lids have one (of 200)")
	assert_eq(ComplexionMaps.lid_fold(0.0, -1.0, 7), 0.0, "the slider takes it away")
	assert_almost_eq(ComplexionMaps.lid_fold(0.0, 0.5, 7), 1.5 * ComplexionMaps.lid_fold(0.0, 0.0, 7), 1e-4, "or deepens it")
	var look: CharacterAppearance = _look(3)
	look.origins.fill(0.0)
	var changed: Array[int] = [0, 0]
	look.modifiers.erase(CharacterAppearance.modifier_id(ComplexionMaps.LID_FOLD_SLIDER))
	var with_it: PackedByteArray = _map(look)
	look.modifiers[CharacterAppearance.modifier_id(ComplexionMaps.LID_FOLD_SLIDER)] = -1.0
	var without: PackedByteArray = _map(look)
	for i in ComplexionMaps.SIDE * ComplexionMaps.SIDE:
		if absi(with_it[i * 4 + 3] - without[i * 4 + 3]) > 8:
			var row: int = i / ComplexionMaps.SIDE
			changed[1 if row >= LIDS.x and row <= LIDS.y else 0] += 1
	assert_gt(changed[1], 20, "drawn over the eyes")
	assert_eq(changed[0], 0, "and nowhere else")


# Photos tell nothing of skins darker than their darkest: carried on past it, what tones add turned the lips of the
# darkest lilac.
func test_the_darkest_skins_are_coloured_as_the_darkest_of_photos() -> void:
	var over_cheek := func(tone: float, at: Vector2i) -> Vector3:
		var map: PackedByteArray = _map(_look(3, tone))
		return _seen(map, at, tone) / _seen(map, CHEEK, tone)
	for at: Vector2i in LIPS + [FOREHEAD]:
		var darkest: Vector3 = over_cheek.call(0.76, at)
		var past: Vector3 = over_cheek.call(0.9, at)
		# (The colour: somebody's lips may be as dark as the map can make them, and stay so on a darker face.)
		for c in 3:
			assert_almost_eq(log(past[c] / darkest[c]) - log(past.y / darkest.y), 0.0, 0.05, "at %s, over the cheek" % at)
		assert_almost_eq(log(past.y / darkest.y), 0.0, 0.2, "at %s, over the cheek" % at)


# A lower lip photos have dark asked for more than the map can make of the painted one: each channel stopped at the same end,
# and it came out grey under a pink edge.
func test_past_its_reach_a_map_keeps_the_colour_and_not_the_lightness() -> void:
	var model: ComplexionModel = ComplexionModel.load_shared()
	var who: Array = ComplexionMaps.figures(_look(3))
	var asked: PackedByteArray = _map(_look(3))
	for more: float in [-2.0, 2.0]:
		var light: PackedByteArray = model.own_light.duplicate()
		for cell in range(0, light.size(), 16):  # the first of the eight traits: everyone's
			light.encode_half(cell, light.decode_half(cell) + more)
		var native: Object = (ComplexionMaps._native.get_script() as Script).new()
		assert_true(native.call("Configure", model.mean, light, model.axes, model.parts, model.places, model.mottle, model.painted,
				model.cover, model.line_zones))
		var cut: PackedByteArray = native.call("Bake", who[0], who[1])
		for at: Vector2i in LIPS + [CHEEK, FOREHEAD]:
			var before: Vector3i = _texel(asked, at)
			var after: Vector3i = _texel(cut, at)
			assert_eq(mini(after.x, mini(after.y, after.z)) if more < 0.0 else maxi(after.x, maxi(after.y, after.z)),
					0 if more < 0.0 else 255, "as far as it goes at %s" % at)
			assert_almost_eq(after.x - after.y, before.x - before.y, 2, "as red at %s" % at)
			assert_almost_eq(after.z - after.y, before.z - before.y, 2, "as blue at %s" % at)


# Was (2026-12-27): a woman made from a photo she is made up on kept a bare skin, red about the nose and the mouth, and looked older.
func test_a_foundation_hides_the_skin_s_colours_and_not_its_grain() -> void:
	var look: CharacterAppearance = _look(3)
	look.foundation = 0.0
	look.blush = 0.0
	var bare: PackedByteArray = _map(look)
	look.foundation = 1.0
	var worn: PackedByteArray = _map(look)
	var hidden: Array[float] = []
	for map: PackedByteArray in [bare, worn]:
		var beside: Vector3 = _around(map, WING, look.skin_tone)
		var cheek: Vector3 = _around(map, CHEEK, look.skin_tone)
		hidden.append(log(beside.x / beside.y) - log(cheek.x / cheek.y))
	assert_gt(hidden[0], 0.05, "beside the nose a bare skin is redder than the cheek")
	assert_lt(absf(hidden[1]), 0.35 * hidden[0], "and a foundation hides it")
	for at: Vector2i in LIPS + [LID]:
		assert_eq(_texel(worn, at), _texel(bare, at), "it is not worn at %s" % at)
	# Its grain: how light a skin is from one texel to the next.
	assert_almost_eq(_grain(worn), _grain(bare), 0.12 * _grain(bare), "a made-up skin has the grain it had")
	look.foundation = 0.5
	assert_ne(_map(look), worn, "half of it is another skin")


func test_a_blusher_is_worn_on_the_cheekbones() -> void:
	var look: CharacterAppearance = _look(3)
	look.foundation = 0.0
	look.blush = 0.0
	var bare: PackedByteArray = _map(look)
	look.blush = 1.0
	var worn: PackedByteArray = _map(look)
	var redder := func(at: Vector2i) -> float:
		var before: Vector3 = _around(bare, at, look.skin_tone)
		var after: Vector3 = _around(worn, at, look.skin_tone)
		return log(after.x / after.y) - log(before.x / before.y)
	assert_gt(redder.call(CHEEKBONE), 0.15, "redder there")
	assert_almost_eq(redder.call(Vector2i(255 - CHEEKBONE.x, CHEEKBONE.y)), redder.call(CHEEKBONE), 0.02, "on both sides")
	for at: Vector2i in LIPS + [LID, FOREHEAD]:
		assert_almost_eq(redder.call(at), 0.0, 0.01, "not at %s" % at)


func test_the_baked_map_carries_the_depth_of_the_lines() -> void:
	var look: CharacterAppearance = _look(3)
	look.skin_seed = ComplexionMaps.nearest_skin(PackedFloat32Array(), PackedFloat32Array())  # as lined as most people of an age
	var depth: Array[int] = []
	for lines: float in [0.0, 1.0]:
		look.wrinkles = lines
		var map: PackedByteArray = _map(look)
		depth.append(map[(FOREHEAD.y * ComplexionMaps.SIDE + FOREHEAD.x) * 4 + 3])
	assert_gt(depth[1], depth[0] * 4 + 8, "an old forehead's are deeper")


## A look drawn from [param seed_value], of an adult; [param tone] of skin when given.
func _look(seed_value: int, tone: float = -1.0) -> CharacterAppearance:
	var look: CharacterAppearance = CharacterAppearance.random(seed_value)
	if tone >= 0.0:
		look.skin_tone = tone
	return look


func _map(look: CharacterAppearance) -> PackedByteArray:
	return ComplexionMaps._bake(ComplexionMaps.figures(look)).get_data().slice(0, ComplexionMaps.SIDE * ComplexionMaps.SIDE * 4)


func _texel(map: PackedByteArray, at: Vector2i) -> Vector3i:
	var i: int = (at.y * ComplexionMaps.SIDE + at.x) * 4
	return Vector3i(map[i], map[i + 1], map[i + 2])


## The same over a few texels about [param at].
func _around(map: PackedByteArray, at: Vector2i, tone: float) -> Vector3:
	var sum := Vector3.ZERO
	for y in range(-3, 4):
		for x in range(-3, 4):
			sum += _seen(map, at + Vector2i(x, y), tone) / 49.0
	return sum


## How far (mean, in steps of the map) a texel of the forehead and of the cheeks is as light as the next.
func _grain(map: PackedByteArray) -> float:
	var sum: float = 0.0
	for middle: Vector2i in [CHEEK, FOREHEAD]:
		for y in range(-6, 7):
			for x in range(-6, 7):
				var step: Vector3i = _texel(map, middle + Vector2i(x + 1, y)) - _texel(map, middle + Vector2i(x, y))
				sum += absf(0.2126 * step.x + 0.7152 * step.y + 0.0722 * step.z) / 338.0
	return sum


## The colour of the skin at [param at] (linear): the painted one's, of [param tone], and what [param map] does to it.
func _seen(map: PackedByteArray, at: Vector2i, tone: float) -> Vector3:
	var painted: PackedByteArray = ComplexionModel.load_shared().painted
	var i: int = at.y * ComplexionMaps.SIDE + at.x
	var dark: int = ComplexionMaps.SIDE * ComplexionMaps.SIDE + i
	var out := Vector3.ZERO
	for c in 3:
		var skin: float = lerpf(painted.decode_half((i * 3 + c) * 2), painted.decode_half((dark * 3 + c) * 2), pow(tone, 0.6))
		out[c] = skin * exp((map[i * 4 + c] / 255.0 - 0.50196) * 1.4)  # human_skin_detail COMPLEXION_RANGE
	return out


## How much redder than green a cheek is with all the redness than with none, ln.
func _redder(look: CharacterAppearance) -> float:
	var found: Array[float] = []
	for amount: float in [0.0, 1.0]:
		look.redness = amount
		var map: PackedByteArray = _map(look)
		var sum: float = 0.0
		for y in range(-4, 5):
			for x in range(-4, 5):
				var texel: Vector3i = _texel(map, CHEEK + Vector2i(x, y))
				sum += float(texel.x - texel.y) / 255.0
		found.append(sum / 81.0)
	return found[1] - found[0]
