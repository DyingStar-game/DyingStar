extends Node

## Pictures of characters whose every setting is known, for a network to learn to read them off a photo (look_train.py): the
## cut, the beard, the brows, the colours. Random people (RandomLook), half of them with a cut, a beard or colours further
## than people wear them, each photographed a few times: any light, angle, lens and backdrop, smiling or not. A dev tool.
##
## Needs a GPU (not --headless):
##   godot --path . res://tools/character/face_survey/look_views.tscn -- --out=<dir> [--seed=0] [--looks=100] [--views=3] [--booths=6]
##       [--backs=<crops.npy>] [--sheet] [--face] [--size=256]
##
## Writes <out>/views_<seed>.bin (RGB pictures of --size pixels a side, end to end) and <out>/views_<seed>.jsonl (per picture its
## character's seed, where its eyes and its mouth's corners are, its angles, its settings). --backs: pictures (a .npy of N x S x S x 3
## bytes) blurred (their corners alone), for the backdrops. --sheet: a .png of each instead, to look at. --face: from nearer, the face
## alone, and with each its shape, which shape_train.py learns to tell: how much of each of FacePopulation's keys it has ("face"), and how
## much the mean face of people like it has ("usual").

## The side of a picture (px) without --size.
const SIZE: int = 256
## Half the square looked at (m), at the eyes and the mouth's middle.
const HALF: float = 0.19
## The same with --face.
const FACE_HALF: float = 0.125
## The eyes' and the mouth's corners among MediaPipe's landmarks: what a photo is framed by (FaceDetectNative.Traits).
const FRAMED_BY: Array[int] = [468, 473, 61, 291]
const GameLook := preload("res://scenes/common/game_look.gd")
const PUPPET := preload("res://scenes/_universe/characters/humanoids/human_puppet.tscn")
## The cut's settings moved about the one drawn, and the sliders' own names in what is written.
const CUT: Array[StringName] = PhotoLook.CUT_SETTINGS
const BEARD: Array[StringName] = PhotoLook.BEARD_SETTINGS
const COLOURS: Array[StringName] = PhotoLook.COLOURS
const SLOTS: Array[StringName] = [&"eyebrows", &"brow_shade", &"lip_colour", &"eye_colour", &"eye_shadow", &"shadow_colour", &"eye_liner",
	&"eye_under", &"eyelashes"]
## The expressions people are photographed with: FaceLife.EXPRESSIONS keys, by how often.
const WORN: Array[StringName] = [&"neutral", &"neutral", &"neutral", &"smile", &"smile", &"laugh", &"surprise", &"sad", &"angry"]

var _next: int = 0
var _left: int = 0
var _views: int = 3
var _out: String = ""
var _sheet: bool = false
var _pictures: FileAccess = null
var _lines: FileAccess = null
var _backs: String = ""
var _face: bool = false
var _started: int = 0
var _done: int = 0


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_out = String(args.get("out", "user://look_views"))
	_next = int(args.get("seed", "0"))
	_left = int(args.get("looks", "100"))
	_views = int(args.get("views", "3"))
	_sheet = args.has("sheet")
	_backs = String(args.get("backs", ""))
	_face = args.has("face")
	DirAccess.make_dir_recursive_absolute(_out)
	_pictures = FileAccess.open(_out.path_join("views_%06d.bin" % _next), FileAccess.WRITE)
	_lines = FileAccess.open(_out.path_join("views_%06d.jsonl" % _next), FileAccess.WRITE)
	HumanBuilder.prepare()
	ComplexionMaps.texture()
	ComplexionMaps.adopt_native()
	ComplexionMaps.prepare()
	_started = Time.get_ticks_msec()
	var booths: Array[Booth] = []
	for i in int(args.get("booths", "6")):
		var booth := Booth.new()
		booth.half = FACE_HALF if _face else HALF
		booth.side = int(args.get("size", str(SIZE)))
		add_child(booth)
		booths.append(booth)
	for booth in booths:
		_work(booth)


## Photographs one character after another in [param booth] until none is left.
func _work(booth: Booth) -> void:
	while _left > 0:
		_left -= 1
		var seed_value: int = _next
		_next += 1
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([seed_value, "look_views"])
		var look: CharacterAppearance = look_of(seed_value, rng)
		var marks: PackedVector3Array = await _prepared(look)
		await booth.wear(look)
		var said: Dictionary = settings_of(look)
		if _face:
			said = {"female": look.is_female(), "years": snappedf(look.years(), 0.1), "skin_tone": said["skin_tone"], "face": face_of(look),
					"usual": face_of(FaceFit.faceless(look))}
		for view in _views:
			var from: Dictionary = await booth.photograph(marks, rng, _backdrop(rng))
			var image: Image = from["image"]
			var line: Dictionary = {"seed": seed_value, "view": view, "points": from["points"], "yaw": snappedf(from["yaw"], 0.1),
					"pitch": snappedf(from["pitch"], 0.1), "roll": snappedf(from["roll"], 0.1), "expression": from["expression"], "set": said}
			if _sheet:
				image.save_png(_out.path_join("%06d_%d.png" % [seed_value, view]))
			else:
				_pictures.store_buffer(image.get_data())
			_lines.store_line(JSON.stringify(line))
			_done += 1
			if _done % 100 == 0:
				_lines.flush()
				print("look views: %d in %.0f s" % [_done, (Time.get_ticks_msec() - _started) / 1000.0])
	booth.queue_free()
	await booth.tree_exited
	if get_child_count() == 0:
		_pictures.close()
		_lines.close()
		print("look views: done, %d in %.0f s" % [_done, (Time.get_ticks_msec() - _started) / 1000.0])
		get_tree().quit()


## Everything [param look] is drawn from, made on the engine's workers all at once -- the game's own queues make two at a time, to
## leave the workers to the terrain -- and where the landmarks are on its body, standing at rest (m, the skeleton's space).
func _prepared(look: CharacterAppearance) -> PackedVector3Array:
	var orders: Array[HumanBuilder.Order] = [HumanBuilder.order_for(look, false, false), HumanBuilder.order_for(look, false, true)]
	var bones: Array[Transform3D] = HumanMeshCache._bases()
	var who: Array = ComplexionMaps.figures(look, true)
	var made: Array = [null, null, null, null]
	var task: int = WorkerThreadPool.add_group_task(func(i: int) -> void:
		made[i] = HumanBuilder.build(orders[i], bones) if i < 2 else (ComplexionMaps._bake(who) if i == 2 else marks_of(look)), made.size())
	while not WorkerThreadPool.is_group_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_group_task_completion(task)
	for i in orders.size():
		HumanMeshCache._store(HumanMeshCache._order_key(orders[i]), made[i])
	if not ComplexionMaps._layers.has(hash(who)) and ComplexionMaps._room():
		ComplexionMaps._store(hash(who), made[2])
	return made[3]


static func marks_of(look: CharacterAppearance) -> PackedVector3Array:
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var rest: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
	var stature: float = HumanBuilder.stature_of(order, rest)
	var marks: PackedVector3Array = FaceFitData.load_shared().landmarks(rest)
	for i in marks.size():
		marks[i] *= stature
	return marks


## Somebody (RandomLook), and for the half of them a cut, a beard, colours or brows of their own.
static func look_of(seed_value: int, rng: RandomNumberGenerator) -> CharacterAppearance:
	var look: CharacterAppearance = RandomLook.draw(seed_value)
	var way: float = rng.randf()
	if way < 0.3 and look.hair != 0:
		for setting: StringName in CUT:
			var value: float = float(look.cut.get(setting))
			if value > 0.0 or rng.randf() < 0.15:
				look.cut.set(setting, clampf(value + rng.randfn(0.0, 0.12), 0.0, 1.0))
		if rng.randf() < 0.35:
			look.cut.part = rng.randi_range(0, HairCut.Part.size() - 1)
	elif way < 0.55:
		look.hair = maxi(look.hair, 1)
		look.cut = _any_cut(rng, look.is_female())
	elif way > 0.97 and not look.is_female():
		look.hair = 0
	if not look.is_female():
		if rng.randf() < 0.5:
			look.beard = 0
			if rng.randf() < 0.75:
				look.beard = CharacterAppearance.slot_of("beard", "full")
				look.beard_cut = _any_beard(rng)
	if rng.randf() < 0.45:
		look.hair_eumelanin = rng.randf_range(0.03, 1.0)
		look.hair_pheomelanin = rng.randf_range(0.5, 1.0) if rng.randf() < 0.2 else rng.randf_range(0.0, 0.3)
		look.hair_grey = rng.randf() if rng.randf() < 0.3 else 0.0
		look.wear_grey_before()
	if rng.randf() < 0.5:
		look.eyebrows = rng.randi_range(1, CharacterAppearance.choice_count("eyebrows") - 1)
		look.brow_density = rng.randf_range(0.35, 1.0)
		look.brow_thickness = rng.randf_range(0.1, 0.9)
		look.brow_shade = rng.randi_range(0, CharacterAppearance.BROW_SHADES)
	if rng.randf() < 0.4:
		look.skin_tone = clampf(look.skin_tone + rng.randfn(0.0, 0.12), 0.0, 1.0)
		look.skin_warmth = rng.randf_range(0.15, 0.85)
		look.skin_rose = rng.randf_range(0.15, 0.85)
		look.redness = rng.randf()
	if look.is_female() and rng.randf() < 0.3:
		look.lip_colour = rng.randi_range(0, CharacterAppearance.LIP_TINTS.size())
	if look.is_female() and rng.randf() < 0.3:
		look.eye_shadow = rng.randi_range(0, CharacterAppearance.EYE_SHADOW_MOST)
		look.shadow_colour = rng.randi_range(0, CharacterAppearance.SHADOW_TINTS.size() - 1)
		look.eye_liner = rng.randi_range(0, CharacterAppearance.LINER_NAMES.size() - 1)
		look.eye_under = rng.randi_range(0, CharacterAppearance.UNDER_NAMES.size() - 1)
		look.eyelashes = rng.randi_range(0, CharacterAppearance.choice_count("eyelashes") - 1)
	look.canonicalise()
	return CreatorLimits.limit(look)


static func _any_cut(rng: RandomNumberGenerator, woman: bool) -> HairCut:
	var cut := HairCut.new()
	cut.length = rng.randf_range(0.05, 0.95 if woman else 0.6) if rng.randf() < 0.8 else rng.randf_range(0.0, 0.95)
	cut.sides = rng.randf_range(0.4, 1.0) if woman else rng.randf()
	cut.volume = rng.randf()
	var curls: Array[Vector2] = [Vector2(0.0, 0.2), Vector2(0.2, 0.6), Vector2(0.6, 1.0)]
	var curl: Vector2 = curls[rng.rand_weighted(PackedFloat32Array([0.5, 0.3, 0.2]))]
	cut.curl = rng.randf_range(curl.x, curl.y)
	cut.density = rng.randf_range(0.25, 1.0)
	cut.fringe = rng.randf() if rng.randf() < 0.4 else 0.0
	cut.recession = rng.randf_range(0.0, 0.8) if rng.randf() < (0.15 if woman else 0.45) else 0.0
	cut.crown_bald = rng.randf_range(0.0, 0.9) if not woman and rng.randf() < 0.15 else 0.0
	cut.low_line = rng.randf() if rng.randf() < 0.4 else 0.0
	cut.flyaways = rng.randf() if rng.randf() < 0.5 else 0.0
	cut.part = rng.randi_range(0, HairCut.Part.size() - 1)
	if cut.part == HairCut.Part.CREST and rng.randf() < 0.7:
		cut.part = HairCut.Part.CROWN
	if cut.length > 0.55 and rng.randf() < 0.3:
		cut.tie = rng.randi_range(1, HairCut.Tie.size() - 1)
	return cut


static func _any_beard(rng: RandomNumberGenerator) -> BeardCut:
	var cut := BeardCut.new()
	var kind: int = rng.rand_weighted(PackedFloat32Array([0.6, 0.1, 0.15, 0.15]))
	cut.moustache = rng.randf_range(0.5, 1.0)
	cut.chin = rng.randf_range(0.5, 1.0)
	cut.cheeks = rng.randf_range(0.2, 1.0)
	cut.neck = rng.randf()
	cut.connect = rng.randf()
	if kind == 1:  # a moustache alone
		cut.chin = 0.0
		cut.cheeks = 0.0
		cut.neck = 0.0
		cut.connect = 0.0
	elif kind == 2:  # a goatee
		cut.cheeks = 0.0
		cut.neck = 0.0
	elif kind == 3:  # the jaw's, shaven over the lip
		cut.moustache = 0.0
		cut.connect = 0.0
	cut.length = 0.6 * pow(rng.randf(), 1.8)
	cut.density = rng.randf_range(0.25, 1.0)
	cut.shape = rng.randi_range(0, BeardCut.Shape.size() - 1)
	return cut


## What a network is to tell of [param look].
static func settings_of(look: CharacterAppearance) -> Dictionary:
	var out: Dictionary = {"female": look.is_female(), "years": snappedf(look.years(), 0.1), "origins": Array(look.origins),
			"hair": look.hair != 0, "beard": look.beard != 0, "part": look.cut.part, "tie": look.cut.tie, "shape": look.beard_cut.shape}
	for setting: StringName in CUT:
		out["cut_" + setting] = snappedf(look.cut.get(setting), 0.001)
	for setting: StringName in BEARD:
		out["beard_" + setting] = snappedf(look.beard_cut.get(setting), 0.001)
	for field: StringName in COLOURS:
		out[field] = snappedf(look.get(field), 0.001)
	for field: StringName in SLOTS:
		out[field] = look.get(field)
	return out


## How much the face of [param look] has of each of FacePopulation's keys (shape-key weights).
static func face_of(look: CharacterAppearance) -> Array:
	var out: Array = []
	for key: String in FacePopulation.keys():
		var worn: float = look.modifiers.get(CharacterAppearance.modifier_id(key), 0.0)
		out.append(snappedf(worn * CharacterAppearance.slider_range(key), 0.001))
	return out


## Something to stand before: a picture of --backs brought down to a few colours, or two colours of its own.
func _backdrop(rng: RandomNumberGenerator) -> Image:
	if _backs != "" and rng.randf() < 0.8:
		var file := FileAccess.open(_backs, FileAccess.READ)
		file.seek(8)
		var start: int = 10 + file.get_16()
		file.seek(10)
		var header: String = file.get_buffer(start - 10).get_string_from_ascii()
		var shape: PackedStringArray = header.get_slice("'shape': (", 1).get_slice(")", 0).split(",", false)
		var side: int = int(shape[1])
		file.seek(start + rng.randi_range(0, int(shape[0]) - 1) * side * side * 3)
		var image := Image.create_from_data(side, side, false, Image.FORMAT_RGB8, file.get_buffer(side * side * 3))
		# Beside the person of the picture, not them: a corner of it, as out of focus as a backdrop is.
		var part: int = roundi(side * rng.randf_range(0.2, 0.34))
		image = image.get_region(Rect2i((side - part) * rng.randi_range(0, 1), roundi((side - part) * rng.randf() * 0.6), part, part))
		var few: int = rng.randi_range(4, 40)
		image.resize(few, few, Image.INTERPOLATE_LANCZOS)
		image.resize(128, 128, Image.INTERPOLATE_CUBIC)
		return image
	var plain := Image.create_empty(2, 2, false, Image.FORMAT_RGB8)
	for i in 4:
		plain.set_pixel(i % 2, i / 2, Color.from_hsv(rng.randf(), rng.randf() * 0.6, rng.randf()))
	plain.resize(64, 64, Image.INTERPOLATE_CUBIC)
	return plain


## A small studio: a figure in a world of its own, its lights and its camera.
class Booth:
	extends Node

	## Half the square looked at (m).
	var half: float = HALF
	## The side of a picture (px).
	var side: int = SIZE

	var _viewport := SubViewport.new()
	var _looks: HumanAppearance
	var _puppet: Node3D
	var _skeleton: Skeleton3D
	var _camera := Camera3D.new()
	var _lamps: Array[DirectionalLight3D] = []
	var _env: Environment
	var _back := MeshInstance3D.new()
	var _paper := StandardMaterial3D.new()

	func _ready() -> void:
		_viewport.own_world_3d = true
		_viewport.size = Vector2i(side, side)
		_viewport.msaa_3d = Viewport.MSAA_4X
		_viewport.mesh_lod_threshold = get_tree().root.mesh_lod_threshold
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(_viewport)
		var stage := Node3D.new()
		_viewport.add_child(stage)
		var preview: Control = (load("res://ui/character_creator/creator_preview.gd") as GDScript).new()
		var world: WorldEnvironment = preview.call("_environment")
		preview.free()
		_env = world.environment
		stage.add_child(world)
		for i in 3:
			var lamp := DirectionalLight3D.new()
			lamp.shadow_enabled = i != 1
			_lamps.append(lamp)
			stage.add_child(lamp)
		_puppet = PUPPET.instantiate()
		_looks = _puppet.get_node("HumanAppearance")
		_looks.use_lods = false
		_looks.face_life = true
		stage.add_child(_puppet)
		_skeleton = _puppet.get_node("Body/Armature/GeneralSkeleton") as Skeleton3D
		var player: AnimationPlayer = _puppet.get_node("AnimationPlayer")
		player.play(&"ds_idle")
		player.advance(0.0)
		player.pause()
		_skeleton.add_child(CreatorPreview.LevelHead.new())
		_camera.near = 0.05
		stage.add_child(_camera)
		_camera.make_current()
		var sheet := QuadMesh.new()
		sheet.size = Vector2(6.0, 6.0)
		_paper.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sheet.material = _paper
		_back.mesh = sheet
		_back.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		stage.add_child(_back)

	func wear(look: CharacterAppearance) -> void:
		_looks.set_appearance(look)
		while not _looks.is_settled():
			await get_tree().process_frame
		for face: Node in _puppet.find_children("*", "FaceLife", true, false):
			face.set_process(false)
		var motion: HairMotion = HairMotion.of(_puppet)
		if motion != null:
			motion.set_process(false)

	## A picture as anybody might have taken it: { "image", "points" (FRAMED_BY's, px, two by two), "yaw", "pitch", "roll", "expression" }.
	func photograph(marks: PackedVector3Array, rng: RandomNumberGenerator, back: Image) -> Dictionary:
		var yaw: float = clampf(rng.randfn(0.0, 19.0), -50.0, 50.0)
		var pitch: float = clampf(rng.randfn(0.0, 9.0), -25.0, 25.0)
		var roll: float = clampf(rng.randfn(0.0, 7.0), -20.0, 20.0)
		var worn: StringName = WORN[rng.randi_range(0, WORN.size() - 1)]
		_express(worn, rng.randf_range(0.4, 1.0))
		_light(rng)
		_paper.albedo_texture = ImageTexture.create_from_image(back)
		_paper.uv1_offset = Vector3(rng.randf() * 0.3, rng.randf() * 0.3, 0.0)
		_paper.uv1_scale = Vector3.ONE * 0.7
		var distance: float = 0.5 * pow(6.0, rng.randf())  # from an arm's length to 3 m
		var towards: Vector3 = Basis.from_euler(Vector3(deg_to_rad(-pitch), deg_to_rad(yaw), 0.0)) * Vector3.BACK
		var across: Vector3 = Vector3.UP.cross(towards).normalized()
		var up: Vector3 = towards.cross(across).rotated(towards, deg_to_rad(roll))
		var offset := Vector2(rng.randfn(0.0, 0.008), rng.randfn(0.0, 0.008))
		for i in 3:
			_place(marks, towards, up, across, distance, offset)
			await get_tree().process_frame
		_place(marks, towards, up, across, distance, offset)
		await RenderingServer.frame_post_draw
		var image: Image = _viewport.get_texture().get_image()
		image.convert(Image.FORMAT_RGB8)
		var points: Array = []
		var moved: Vector3 = _moved()
		for i: int in FRAMED_BY:
			var at: Vector2 = _camera.unproject_position(_skeleton.global_transform * (marks[i] + moved))
			points.append(snappedf(at.x, 0.01))
			points.append(snappedf(at.y, 0.01))
		return {"image": image, "points": points, "yaw": yaw, "pitch": pitch, "roll": roll, "expression": worn}

	func _moved() -> Vector3:
		var head: int = _skeleton.find_bone("Head")
		return _skeleton.get_bone_global_pose(head).origin - _skeleton.get_bone_global_rest(head).origin

	func _place(marks: PackedVector3Array, towards: Vector3, up: Vector3, across: Vector3, distance: float, offset: Vector2) -> void:
		var middle := Vector3.ZERO
		for i: int in FRAMED_BY:
			middle += marks[i] / FRAMED_BY.size()
		var aim: Vector3 = _skeleton.global_transform * (middle + _moved()) + across * offset.x + up * offset.y
		_camera.fov = rad_to_deg(2.0 * atan(half / distance))
		_camera.look_at_from_position(aim + towards * distance, aim, up)
		_back.look_at_from_position(aim - towards * 1.5, aim - towards * 3.0, up)

	func _express(worn: StringName, strength: float) -> void:
		for shape: Array in HumanBuilder.LIFE_SHAPES:
			_looks.set_face_shape(shape[0], 0.0)
		var held: Dictionary = {}
		for shape: StringName in FaceLife.EXPRESSIONS[worn]:
			held[shape] = float(FaceLife.EXPRESSIONS[worn][shape]) * strength
			_looks.set_face_shape(shape, clampf(held[shape], 0.0, 1.0))
		_looks.set_face_lines(FaceLife.lines_of(held) * lerpf(0.4, 1.0, _looks.appearance.wrinkles))

	func _light(rng: RandomNumberGenerator) -> void:
		var tint := func(spread: float) -> Color:
			var warm: float = rng.randfn(0.0, spread)
			var green: float = rng.randfn(0.0, 0.25 * spread)
			return Color(exp(0.5 * warm), exp(green), exp(-0.7 * warm))
		var whole: Color = tint.call(0.45 if rng.randf() < 0.12 else 0.13)  # a lamp's, a sunset's, seldom
		var key: float = rng.randf_range(0.2, 2.4)
		var energies: Array[float] = [key, rng.randf_range(0.0, 0.6), rng.randf_range(0.0, 1.4) if rng.randf() < 0.5 else 0.0]
		var turns: Array[Vector3] = [Vector3(-rng.randf_range(-5.0, 70.0), rng.randfn(0.0, 45.0), 0.0),
				Vector3(-rng.randf_range(-20.0, 30.0), rng.randf_range(-90.0, 90.0), 0.0),
				Vector3(-rng.randf_range(-10.0, 50.0), 180.0 + rng.randf_range(-70.0, 70.0), 0.0)]
		for i in 3:
			_lamps[i].rotation_degrees = turns[i]
			_lamps[i].light_energy = energies[i]
			_lamps[i].light_color = (whole * (tint.call(0.08) as Color)).clamp(Color(0.2, 0.2, 0.2), Color(2.0, 2.0, 2.0))
		_lamps[0].shadow_enabled = rng.randf() < 0.75
		_env.ambient_light_color = (Color(0.45, 0.45, 0.45) * whole * (tint.call(0.12) as Color)).clamp(Color.BLACK, Color.WHITE)
		_env.ambient_light_energy = 0.15 * pow(12.0, rng.randf())
		var all: float = key + 0.5 * energies[1] + 0.45 * _env.ambient_light_energy
		_env.tonemap_exposure = GameLook.LOOK_EXPOSURE * 1.8 / maxf(all, 0.3) * exp(rng.randfn(0.0, 0.35))
		_env.tonemap_mode = [Environment.TONE_MAPPER_AGX, Environment.TONE_MAPPER_AGX, Environment.TONE_MAPPER_FILMIC,
				Environment.TONE_MAPPER_ACES][rng.randi_range(0, 3)]
		_env.adjustment_saturation = rng.randf_range(0.9, 1.6) if _env.tonemap_mode == Environment.TONE_MAPPER_AGX else rng.randf_range(0.6, 1.2)
