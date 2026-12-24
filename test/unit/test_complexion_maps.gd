extends GutTest

## ComplexionMaps: every person's own skin colours, baked into the layers of one texture.

const CHEEK := Vector2i(80, 140)
const FOREHEAD := Vector2i(128, 58)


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
	ComplexionMaps.release(7)
	assert_eq(ComplexionMaps.request(_look(900), 900, true), -1, "someone left: baking")


func test_lines_come_with_age_and_are_one_s_own() -> void:
	for sex: float in [-1.0, 1.0]:
		var young: PackedFloat32Array = ComplexionMaps.line_depths(0.0, sex, -1)
		var old: PackedFloat32Array = ComplexionMaps.line_depths(1.0, sex, -1)
		assert_eq(young.size(), ComplexionMaps.LINES_MAN.size())
		for zone in young.size():
			assert_lt(young[zone], 0.2, "zone %d: a young face is smooth" % zone)
			assert_gt(old[zone], young[zone] * 2.0, "zone %d: an old one is lined" % zone)
	assert_eq(ComplexionMaps.line_depths(0.7, 0.0, 12), ComplexionMaps.line_depths(0.7, 0.0, 12), "whose they are does not change")
	assert_ne(ComplexionMaps.line_depths(0.7, 0.0, 12), ComplexionMaps.line_depths(0.7, 0.0, 13), "nor are they everyone's")


func test_the_baked_map_carries_the_depth_of_the_lines() -> void:
	var look: CharacterAppearance = _look(3)
	var depth: Array[int] = []
	for lines: float in [0.0, 1.0]:
		look.wrinkles = lines
		var map: PackedByteArray = _map(look)
		depth.append(map[(FOREHEAD.y * ComplexionMaps.SIDE + FOREHEAD.x) * 4 + 3])
	assert_gt(depth[1], depth[0] + 40, "an old forehead's are deeper")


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
