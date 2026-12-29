extends GutTest
## A face seen close up comes alive: its head is baked again with blend shapes (HumanBuilder.LIFE_SHAPES)
## that meet the body at the neck without a crack, HumanAppearance swaps the two heads, FaceLife drives
## the shapes (blinks, gaze, voice), and VoiceMeter reads a speaker's level on a bus of its own.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_face_life.gd -gexit

const PUPPET := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"


func before_all() -> void:
	HumanBuilder.generate_lods = false  # most of a bake's time, and not what is tested here


func after_all() -> void:
	HumanBuilder.generate_lods = true


func _puppet(look: CharacterAppearance, life: bool) -> Node3D:
	var puppet: Node3D = (load(PUPPET) as PackedScene).instantiate()
	add_child_autofree(puppet)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	looks.face_life = life
	looks.set_appearance_now(look)
	(puppet.get_node("FaceLife") as FaceLife)._act_in = INF  # none of the small things it does at its own time (ACTS)
	return puppet


func test_a_live_head_is_the_plain_head_plus_its_mouth_and_its_shapes() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(41)
	var plain: HumanBuilder.Baked = HumanMeshCache.build_now(look, false)
	var live: HumanBuilder.Baked = HumanMeshCache.build_now(look, false, true)
	assert_true(live.live)
	assert_null(live.mesh, "a live bake is the head alone")
	assert_eq(plain.mesh.get_blend_shape_count(), 0, "the body never carries a blend shape")
	assert_eq(live.head_mesh.get_blend_shape_count(), HumanBuilder.LIFE_SHAPES.size())
	for k in HumanBuilder.LIFE_SHAPES.size():
		assert_eq(live.head_mesh.get_blend_shape_name(k), HumanBuilder.LIFE_SHAPES[k][0])
	# The plain head's lips are shut: it has every surface of the live one but the inside of the mouth.
	var kept: Array = live.head_surface_assets.filter(func(what: Variant) -> bool: return not (what is StringName and what == &"Mouth"))
	assert_eq(plain.head_surface_assets, kept, "same zones but the mouth's, same order")
	for s in plain.head_mesh.get_surface_count():
		var a: PackedVector3Array = plain.head_mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
		var b: PackedVector3Array = live.head_mesh.surface_get_arrays(live.head_surface_assets.find(plain.head_surface_assets[s]))[
				Mesh.ARRAY_VERTEX]
		assert_eq(a, b, "surface %d: the same head at rest" % s)


func test_every_shape_moves_the_face_and_none_moves_the_neck() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(43)
	var plain: HumanBuilder.Baked = HumanMeshCache.build_now(look, false)
	var live: HumanBuilder.Baked = HumanMeshCache.build_now(look, false, true)
	# The body's vertices at the neck: what the head must keep meeting.
	var body_points: Dictionary = {}
	for s in plain.mesh.get_surface_count():
		if plain.surface_assets[s] is StringName:
			for v: Vector3 in plain.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
				body_points[v] = true
	var shared: int = 0
	var moved: PackedFloat32Array = []
	moved.resize(HumanBuilder.LIFE_SHAPES.size())
	for s in live.head_mesh.get_surface_count():
		var base: Array = live.head_mesh.surface_get_arrays(s)
		var at_rest: PackedVector3Array = base[Mesh.ARRAY_VERTEX]
		var shapes: Array = live.head_mesh.surface_get_blend_shape_arrays(s)
		for i in at_rest.size():
			var on_neck: bool = body_points.has(at_rest[i])
			shared += 1 if on_neck else 0
			for k in shapes.size():
				var d: float = (shapes[k][Mesh.ARRAY_VERTEX][i] as Vector3).distance_to(at_rest[i])
				moved[k] = maxf(moved[k], d)
				if on_neck and d > 0.0:
					fail_test("%s moves a neck vertex by %f m" % [HumanBuilder.LIFE_SHAPES[k][0], d])
					return
	assert_gt(shared, 20, "the head and the body share the neck's vertices")
	for k in moved.size():
		assert_between(moved[k], 0.002, 0.06, "%s moves the face by millimetres to centimetres" % HumanBuilder.LIFE_SHAPES[k][0])


func test_life_swaps_the_heads() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(47), false)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var head: MeshInstance3D = looks.head_mesh()
	var plain: Mesh = head.mesh
	assert_false(looks.is_live())
	assert_eq(looks.face_shape_index(&"jaw_open"), -1)
	looks.set_life(true)
	looks._process(0.0)  # the head is baked on a worker: wait for it
	for _i in 400:
		if looks.is_live():
			break
		await get_tree().process_frame
	assert_true(looks.is_live(), "the live head came")
	assert_same(looks.head_mesh(), head, "the same node: shadows and layers set on it stay")
	assert_ne(head.mesh, plain)
	assert_ne(looks.face_shape_index(&"jaw_open"), -1)
	looks.set_face_shape(&"jaw_open", 0.5)
	assert_almost_eq(head.get_blend_shape_value(looks.face_shape_index(&"jaw_open")), 0.5, 1e-6)
	assert_not_null(head.get_surface_override_material(0), "the live head is dressed")
	looks.set_life(false)
	assert_false(looks.is_live())
	assert_same(head.mesh, plain, "the plain head is back")


func test_face_life_drives_the_shapes() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(53), true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	assert_true(looks.is_live())
	face.voice_level = 1.0
	var jaw: float = 0.0
	var blinked: bool = false
	# The lids rest part-way down (CharacterAppearance.lid_room): a blink closes what is left.
	var room: float = looks.appearance.lid_room()
	face.blink()
	for _i in 30:
		face._process(1.0 / 60.0)
		jaw = maxf(jaw, looks.head_mesh().get_blend_shape_value(looks.face_shape_index(&"jaw_open")))
		blinked = blinked or looks.head_mesh().get_blend_shape_value(looks.face_shape_index(&"blink_left")) > 0.9 * room
	assert_gt(jaw, 0.2, "a voice opens the mouth")
	assert_true(blinked, "a blink shuts the lids")
	face.voice_level = 0.0
	for _i in 120:
		face._process(1.0 / 60.0)
	assert_lt(looks.head_mesh().get_blend_shape_value(looks.face_shape_index(&"jaw_open")), 0.01,
			"silence shuts it (a face at rest is never quite still)")
	for value: float in face.shape_values().values():
		assert_between(value, -0.001, 1.0)


func test_a_blink_is_fast_down_and_slower_up() -> void:
	assert_eq(FaceLife.blink_weight(0.0), 0.0)
	assert_eq(FaceLife.blink_weight(FaceLife.BLINK_CLOSE_S + FaceLife.BLINK_SHUT_S * 0.5), 1.0)
	var total: float = FaceLife.BLINK_CLOSE_S + FaceLife.BLINK_SHUT_S + FaceLife.BLINK_OPEN_S
	assert_almost_eq(FaceLife.blink_weight(total), 0.0, 1e-6)
	assert_lt(total, 0.4, "a blink lasts a few tenths of a second")
	assert_gt(FaceLife.BLINK_OPEN_S, FaceLife.BLINK_CLOSE_S)


func test_gaze_weights() -> void:
	var left: Dictionary = FaceLife.gaze_weights(Vector2(9.0, 0.0))
	assert_almost_eq(left[&"look_left"], 9.0 / FaceLife.LOOK_LEFT_DEG, 1e-6)
	assert_eq(left[&"look_right"], 0.0)
	var far: Dictionary = FaceLife.gaze_weights(Vector2(-90.0, -90.0))
	assert_eq(far[&"look_right"], 1.0, "a shape never goes past its full weight")
	assert_eq(far[&"look_down"], 1.0)
	assert_eq(far[&"look_up"], 0.0)


func test_a_written_line_is_said_by_the_lips_then_they_stop() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(59), true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	face.expression_strength = 0.0  # (the lips it presses for no reason are not what is looked at)
	var most: Dictionary = {}
	var shape := func(name: StringName) -> float:
		return looks.head_mesh().get_blend_shape_value(looks.face_shape_index(name))
	face.say("Papa va au bout du four.")
	assert_true(face.is_speaking())
	var steps: int = 0
	while face.is_speaking() and steps < 600:
		face._process(1.0 / 60.0)
		steps += 1
		for name: StringName in MouthSpeech.SHAPES:
			most[name] = maxf(most.get(name, 0.0), shape.call(name))
	assert_between(steps / 60.0, 1.0, 3.0, "24 letters take a second or two")
	assert_gt(most[&"mouth_closed"], 0.7, "the lips meet on a p and a b")
	assert_gt(most[&"jaw_open"], 0.2, "and open on an a")
	assert_gt(most[&"lip_bitten"], 0.4, "the teeth on the lip for a v")
	assert_gt(most[&"mouth_round"], 0.4, "rounded for an ou")
	for _i in 60:
		face._process(1.0 / 60.0)
	for name: StringName in MouthSpeech.SHAPES:
		assert_almost_eq(shape.call(name), 0.0, 0.01, "%s at rest once it is said" % name)


func test_a_line_nobody_sees_said_ends_all_the_same() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(59), false)
	var face: FaceLife = puppet.get_node("FaceLife")
	face.say("Papa va au bout du four.")
	assert_true(face.is_speaking())
	for _i in 60 * 6:
		face._process(1.0 / 60.0)
	assert_false(face.is_speaking(), "a head that nods along with it stops with it")


func test_the_mouth_shuts_in_the_pauses_of_a_voice() -> void:
	var buses: int = AudioServer.bus_count
	if AudioServer.get_bus_index(VoiceMeter.OWN_BUS) == -1:
		AudioServer.add_bus()
		AudioServer.set_bus_name(buses, VoiceMeter.OWN_BUS)
	VoiceMeter.own_bands()  # its analyser is there from now on
	var puppet: Node3D = _puppet(CharacterAppearance.random(59), true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	face.expression_strength = 0.0
	face.own_voice = true
	VoiceMeter.own_level = 1.0
	for _i in 30:
		face._process(1.0 / 60.0)
	assert_true(face.is_speaking())
	VoiceMeter.own_level = 0.0
	var before: float = looks.head_mesh().get_blend_shape_value(looks.face_shape_index(&"jaw_open"))
	for i in 24:
		face._process(1.0 / 60.0)
		var open: float = looks.head_mesh().get_blend_shape_value(looks.face_shape_index(&"jaw_open"))
		assert_lte(open, before + 0.001, "silence says nothing: the mouth only shuts")
		before = open
	assert_lt(before, 0.02, "and it is shut in less than half a second")
	AudioServer.bus_count = maxi(buses, 1)


func test_a_speaker_freed_as_it_speaks_leaves_nothing_behind() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(59), true)
	var face: FaceLife = puppet.get_node("FaceLife")
	var buses: int = AudioServer.bus_count
	var speaker := AudioStreamPlayer.new()
	speaker.name = FaceLife.SPEAKER_PREFIX + "1"
	puppet.add_child(speaker)
	face._process(1.0 / 60.0)
	assert_eq(AudioServer.bus_count, buses + 1, "it has the speaker's level")
	face._voice = 0.8
	speaker.free()
	for _i in 60:
		face._process(1.0 / 60.0)
	assert_false(face.is_speaking())
	assert_eq(AudioServer.bus_count, buses, "its bus went with it")


## An anger brings the brows down before the eyes; a low brow stops short of them.
func test_a_low_brow_does_not_shut_the_eyes() -> void:
	var drops: Dictionary = {&"brows_frown": 0.0055, &"angry": 0.0042, &"brows_up": -0.0074}
	var anger: Dictionary = {&"brows_frown": 0.6, &"angry": 0.9, &"smile": 0.2}
	var high: Dictionary = anger.duplicate()
	FaceLife.keep_brows_off(high, drops, 0.009)
	assert_eq(high, anger, "room enough")
	var low: Dictionary = anger.duplicate()
	FaceLife.keep_brows_off(low, drops, 0.003)
	assert_almost_eq(low[&"brows_frown"] * 0.0055 + low[&"angry"] * 0.0042, 0.003, 1e-6)
	assert_almost_eq(low[&"angry"] / low[&"brows_frown"], 1.5, 1e-4, "still the same anger")
	assert_eq(low[&"smile"], 0.2)


## A head turned to its left stands on the right tendon of its neck; a body that turns as one does not.
func test_a_neck_turns_on_its_other_side() -> void:
	assert_almost_eq(FaceLife.head_yaw(Basis.IDENTITY, Basis(Vector3.UP, 0.6)), 0.6, 1e-4)
	assert_almost_eq(FaceLife.head_yaw(Basis(Vector3.UP, 0.4), Basis(Vector3.UP, 0.4)), 0.0, 1e-4)
	for shape: StringName in [&"neck_left", &"neck_right"]:
		assert_gt(float(FaceLife.EXPRESSIONS[&"fear"].get(shape, 0.0)), 0.5, "fear strains the neck")


func test_the_pupils_follow_the_light() -> void:
	assert_lt(FaceLife.pupils_in(1.0), -0.6, "pinpoints in the full light of day")
	assert_gt(FaceLife.pupils_in(0.0), 0.6, "wide open at night")
	assert_between(FaceLife.pupils_in(FaceLife.LIT_ROOM), -0.35, 0.35)
	var puppet: Node3D = _puppet(CharacterAppearance.random(61), true)
	var face: FaceLife = puppet.get_node("FaceLife")
	var head: MeshInstance3D = (puppet.get_node("HumanAppearance") as HumanAppearance).head_mesh()
	face.daylight = 0.0
	for _i in 600:
		face._process(1.0 / 60.0)
	assert_gt((head.get_instance_shader_parameter(&"face_motion") as Vector4).z, 0.5)
	face.daylight = 1.0
	for _i in 120:
		face._process(1.0 / 60.0)
	assert_lt((head.get_instance_shader_parameter(&"face_motion") as Vector4).z, -0.4, "they close faster than they open")


# Was (2026-12-27): winking at somebody taller, the shut lid followed the eye up and went in under itself: a black patch on it.
func test_a_shut_lid_does_not_follow_the_eye_up() -> void:
	var face: FaceLife = _puppet(CharacterAppearance.random(53), true).get_node("FaceLife")
	for expression: StringName in [&"neutral", &"wink"]:
		face.expression = expression
		for _i in 60:
			face._wander = Vector2(0.0, 12.0)
			face._glancing = false
			face._gaze_in = 1000.0
			face._blink_in = 1000.0
			face._process(1.0 / 60.0)
		var up: float = face.shape_values()[&"look_up"]
		if expression == &"wink":
			assert_almost_eq(up, 0.0, 1e-4, "shut")
		else:
			assert_gt(up, 0.4, "open")


func test_two_people_do_not_smile_alike() -> void:
	var one: Vector2 = CharacterAppearance.random(71).lopsided()
	var other: Vector2 = CharacterAppearance.random(72).lopsided()
	assert_ne(one, other)
	assert_eq(one, CharacterAppearance.random(71).lopsided(), "the same person always as they do")
	for k in 40:
		var some: Vector2 = CharacterAppearance.random(k).lopsided()
		assert_lt(absf(some.x), 0.26)
		assert_lt(absf(some.y), 0.31)


## How a face life shape moves the mouth of somebody: { "corner": its left corner's move, "gap": how much further apart the lips are } (mm).
func _mouth_moved(shape: StringName, years: float, gender: float) -> Dictionary:
	var look := CharacterAppearance.new()
	look.macros["gender"] = gender
	look.macros["age"] = HumanMacros.age_of(years)
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, true)
	order.lopsided = Vector2.ZERO
	var rest: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
	var names: Array = HumanBuilder.LIFE_SHAPES.map(func(one: Array) -> StringName: return one[0])
	var was: PackedVector3Array = FaceFitData.load_shared().landmarks(rest)
	var now: PackedVector3Array = FaceFitData.load_shared().landmarks(HumanBuilder._with_life(order, rest, names.find(shape)))
	return {"corner": (now[291] - was[291]) * 1000.0, "gap": ((now[13].y - now[14].y) - (was[13].y - was[14].y)) * 1000.0}


# Was (2026-12-27): a smile, in whatever mix of the model's own keys, took the corners of the mouth up along the front of the face, where
# those of 219 people go 7 mm back round their teeth; and one of twenty smiled as one of sixty.
func test_a_smile_goes_round_the_teeth_and_is_of_its_age_and_sex() -> void:
	var young: Dictionary = _mouth_moved(&"smile", 22.0, 0.0)
	var corner: Vector3 = young["corner"]
	assert_between(corner.y, 5.0, 12.0, "up")
	assert_between(corner.x, 3.0, 8.0, "outwards")
	assert_between(corner.z, -10.0, -5.0, "and back")
	assert_almost_eq(float(young["gap"]), 0.0, 0.8, "the lips stay shut")
	assert_gt(float(_mouth_moved(&"happy", 22.0, 0.0)["gap"]), 4.0, "but on the teeth")
	var old: Vector3 = _mouth_moved(&"smile", 60.0, 0.0)["corner"]
	assert_gt(old.y, corner.y + 1.0, "an old one goes up more")
	assert_lt(old.x, corner.x - 0.5, "and less outwards")
	assert_ne(_mouth_moved(&"smile", 22.0, 1.0)["corner"] as Vector3, corner, "a man's is his own")


func test_voice_meter_gives_a_speaker_its_own_bus_and_takes_it_back() -> void:
	assert_eq(VoiceMeter.level_of_db(-80.0), 0.0)
	assert_eq(VoiceMeter.level_of_db(0.0), 1.0)
	assert_between(VoiceMeter.level_of_db(-30.0), 0.3, 0.9)
	var buses: int = AudioServer.bus_count
	var speaker := AudioStreamPlayer.new()
	speaker.bus = &"Master"
	add_child(speaker)
	assert_between(VoiceMeter.level(speaker), 0.0, 1.0)
	assert_eq(AudioServer.bus_count, buses + 1)
	assert_ne(speaker.bus, &"Master")
	assert_eq(AudioServer.get_bus_send(AudioServer.get_bus_index(speaker.bus)), &"Master", "heard where it was")
	VoiceMeter.level(speaker)
	assert_eq(AudioServer.bus_count, buses + 1, "one bus per speaker, however often it is read")
	VoiceMeter.release(speaker)
	assert_eq(AudioServer.bus_count, buses)
	assert_eq(speaker.bus, &"Master")
	# A speaker freed with its player: its bus goes at the next sweep.
	VoiceMeter.level(speaker)
	speaker.free()
	VoiceMeter.sweep()
	assert_eq(AudioServer.bus_count, buses)
	assert_eq(VoiceMeter.metered_count(), 0)


func test_every_expression_is_made_of_life_shapes() -> void:
	var names: Array = HumanBuilder.LIFE_SHAPES.map(func(shape: Array) -> StringName: return shape[0])
	assert_true(FaceLife.EXPRESSIONS.has(&"neutral"))
	assert_true((FaceLife.EXPRESSIONS[&"neutral"] as Dictionary).is_empty(), "neutral holds nothing")
	for key: StringName in FaceLife.EXPRESSIONS:
		for shape: StringName in FaceLife.EXPRESSIONS[key]:
			assert_has(names, shape, "%s: %s is a life shape" % [key, shape])
			assert_between(float(FaceLife.EXPRESSIONS[key][shape]), 0.01, FaceLife.MAX_SHAPE_WEIGHT)


func test_a_held_expression_eases_in_and_out_over_the_idle_life() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(53), true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	var shape := func(name: StringName) -> float:
		return looks.head_mesh().get_blend_shape_value(looks.face_shape_index(name))
	face.expression = &"surprise"
	face._process(1.0 / 60.0)
	assert_lt(shape.call(&"eyes_wide"), 0.5, "an expression eases in, it does not snap")
	for _i in 60:
		face._process(1.0 / 60.0)
	var surprise: Dictionary = FaceLife.EXPRESSIONS[&"surprise"]
	assert_almost_eq(shape.call(&"eyes_wide"), float(surprise[&"eyes_wide"]), 1e-4)
	assert_almost_eq(shape.call(&"brows_up"), float(surprise[&"brows_up"]), 1e-4)
	assert_almost_eq(shape.call(&"sad"), 0.0, 1e-4, "the idle temper steps aside")
	face.expression = &"sad"
	for _i in 60:
		face._process(1.0 / 60.0)
	assert_almost_eq(shape.call(&"sad"), float(FaceLife.EXPRESSIONS[&"sad"][&"sad"]), 1e-4, "held to its weight, past 1 or not")
	assert_almost_eq(shape.call(&"eyes_wide"), 0.0, 1e-4, "the previous expression is gone")
	face.expression = &"wink"
	var shut: float = 1.0
	for _i in 300:
		face._process(1.0 / 60.0)
		if _i > 30:
			shut = minf(shut, shape.call(&"blink_left"))
	assert_almost_eq(shut, looks.appearance.lid_room(), 1e-4,
			"a wink's eye stays shut through the blinks (shut: what its lids at rest left to close)")
	face.expression = &"laugh"
	var jaw := Vector2(INF, -INF)
	for _i in 120:
		face._process(1.0 / 60.0)
		if _i > 30:
			jaw = Vector2(minf(jaw.x, shape.call(&"jaw_open")), maxf(jaw.y, shape.call(&"jaw_open")))
	assert_gt(jaw.y - jaw.x, 0.1, "a laugh shakes the jaw")
	face.expression = &"neutral"
	for _i in 60:
		face._process(1.0 / 60.0)
	for name: StringName in [&"eyes_wide", &"happy", &"disgusted", &"teeth_shown"]:
		assert_almost_eq(shape.call(name), 0.0, 1e-4, "%s gone with the expression" % name)


# Was (2026-12-26): a mouth let go, as our heads are modelled, has its corners a millimetre low: a face of twenty looked sad, and past
# forty.
func test_the_corners_of_a_mouth_are_held_but_for_a_picture() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(53), true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	var shown := func(shape: StringName) -> float:
		return looks.head_mesh().get_blend_shape_value(looks.face_shape_index(shape))
	face._process(1.0 / 60.0)
	var own: float = face.shape_values().get(&"smile", 0.0)
	assert_almost_eq(shown.call(&"smile"), own + float(FaceLife.HELD[&"smile"]), FaceLife.SEND_STEP, "held")
	assert_lt(looks._smiling, float(FaceLife.HELD[&"smile"]), "which is no smile, and folds no cheek")
	face.expression = &"sad"
	for _i in 60:
		face._process(1.0 / 60.0)
	var sad: float = FaceLife.EXPRESSIONS[&"sad"].get(&"smile", 0.0)
	assert_almost_eq(shown.call(&"smile"), sad, FaceLife.SEND_STEP, "an expression has the mouth to itself")
	face.expression = &"neutral"
	face.still = true
	for _i in 60:
		face._process(1.0 / 60.0)
	assert_almost_eq(shown.call(&"smile"), 0.0, FaceLife.SEND_STEP, "let go")


func test_an_expression_deepens_the_lines_it_folds() -> void:
	var names: Array = HumanBuilder.LIFE_SHAPES.map(func(shape: Array) -> StringName: return shape[0])
	for shape: StringName in FaceLife.SHAPE_LINES:
		assert_has(names, shape)
	assert_eq(FaceLife.lines_of({}), Vector4.ZERO)
	var frown: Vector4 = FaceLife.lines_of({&"brows_frown": 1.0})
	assert_gt(frown.y, 0.5, "the frown's own")
	assert_almost_eq(frown.x, 0.0, 1e-5, "not the forehead's")
	assert_lte(FaceLife.lines_of({&"disgusted": 2.0, &"smile": 2.0, &"happy": 2.0}).w, FaceLife.LINES_DEEPEST)
	var look: CharacterAppearance = CharacterAppearance.random(53)
	var folds: Array[float] = []
	for lines: float in [0.0, 1.0]:
		look.wrinkles = lines
		var puppet: Node3D = _puppet(look, true)
		var face: FaceLife = puppet.get_node("FaceLife")
		face.expression = &"surprise"
		for _i in 40:
			face._process(1.0 / 60.0)
		var head: MeshInstance3D = (puppet.get_node("HumanAppearance") as HumanAppearance).head_mesh()
		folds.append((head.get_instance_shader_parameter(&"face_lines") as Vector4).x)
	assert_gt(folds[0], 0.2, "a raised brow folds a young forehead")
	assert_gt(folds[1], folds[0] * 1.5, "and an old one more")


func test_a_change_of_colour_or_of_lines_keeps_the_folds_of_an_expression() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(53)
	look.wrinkles = 0.0
	var puppet: Node3D = _puppet(look, true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	var fold := func() -> float: return (looks.head_mesh().get_instance_shader_parameter(&"face_lines") as Vector4).x
	face.expression = &"surprise"
	for _i in 40:
		face._process(1.0 / 60.0)
	var before: float = fold.call()
	var next: CharacterAppearance = look.duplicate_appearance()
	next.hair_eumelanin = 0.9 if look.hair_eumelanin < 0.5 else 0.1
	next.wrinkles = 1.0
	assert_eq(next.shape_hash(), look.shape_hash(), "the same body: nothing is baked")
	looks.set_appearance(next)
	assert_almost_eq(fold.call(), before, 1e-6, "still raised, its brows still fold its forehead")
	for _i in 10:
		face._process(1.0 / 60.0)
	assert_gt(fold.call(), before * 1.5, "and deeper with the lines the slider gave it")


func test_a_new_look_keeps_the_face_alive_and_its_expression() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(53), true)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	var face: FaceLife = puppet.get_node("FaceLife")
	face.expression = &"surprise"
	for _i in 30:
		face._process(1.0 / 60.0)
	var first: Mesh = looks.head_mesh().mesh
	looks.use_lods = false  # as the creator's figure (and LODs are off in these tests: a LOD body would never come)
	var next: CharacterAppearance = CharacterAppearance.random(53)
	next.modifiers[CharacterAppearance.modifier_id("Chin_Width")] = 0.3
	looks.set_appearance(next)
	var frames: int = 0
	var until: int = Time.get_ticks_msec() + 20000  # two bakes on workers
	while looks.head_mesh().mesh == first and Time.get_ticks_msec() < until:
		await get_tree().process_frame
		frames += 1
		assert_true(looks.is_live(), "frame %d: the face never goes plain" % frames)
		assert_almost_eq(looks.head_mesh().get_blend_shape_value(looks.face_shape_index(&"eyes_wide")),
				float(FaceLife.EXPRESSIONS[&"surprise"][&"eyes_wide"]), 1e-3,
				"frame %d: nor drops its expression" % frames)
	assert_ne(looks.head_mesh().mesh, first, "the new head is shown")
	assert_true(looks.is_live())


func test_a_face_at_rest_does_small_things_and_comes_back() -> void:
	var puppet: Node3D = _puppet(CharacterAppearance.random(53), true)
	var face: FaceLife = puppet.get_node("FaceLife")
	for act: Array in FaceLife.ACTS:
		face._act = act
		face._act_t = 0.0
		var most: Dictionary = {}
		var frames: int = ceili(float(act[1]) * 60.0) + 2
		for _i in frames:
			face._process(1.0 / 60.0)
			for shape: StringName in act[0]:
				most[shape] = maxf(most.get(shape, 0.0), float(face.shape_values().get(shape, 0.0)))
		for shape: StringName in act[0]:
			assert_gt(float(most[shape]), float(act[0][shape]) * face.expression_strength * 0.5, "%s is seen" % shape)
		assert_true(face._act.is_empty(), "over in the time it takes")
