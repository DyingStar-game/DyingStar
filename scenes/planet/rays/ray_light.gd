extends Node
## Graphics > Ray tracing: the light that comes from all round, sent on by what the sun and the lamps light, is found by rays thrown on the
## graphics card, instead of worked out from the sky alone. The sun's and the lamps' own light and their shadows stay the game's.
## It keeps what stands round the eye on the card (RayScene), made again aside as the eye moves, and follows what moves (RayWatch); hands
## each frame's numbers to the effect that throws the rays (RayLightEffect), and has the materials take what they find (RayMaterials).
## Nothing is made while the option is off.
## All is counted in the frame of its HOME: the ground's chunks where there is ground, else what the observer stands in, a station or a
## ship. From one to the other, what is known is kept until the world is known in the other's frame: nothing blinks on the way down.
## Client only; one per observer, made by ClientSky. The option is off where the machine cannot (GraphicsOptions, needs).

const RayScene := preload("res://scenes/planet/rays/ray_scene.gd")
const RayLook := preload("res://scenes/planet/rays/ray_look.gd")
const RaySurvey := preload("res://scenes/planet/rays/ray_survey.gd")
const RayLamps := preload("res://scenes/planet/rays/ray_lamps.gd")
const RayMaterials := preload("res://scenes/planet/rays/ray_materials.gd")
const RayLightEffect := preload("res://scenes/planet/rays/ray_light_effect.gd")
const RayWatch := preload("res://scenes/planet/rays/ray_watch.gd")
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const OPTION := "ray_light"
## What each choice of the option means (RayLightEffect.how): off, low, high.
const LEVELS: Array[Vector2i] = [Vector2i.ZERO, Vector2i(4, 2), Vector2i(2, 4)]
const LIGHT := &"ray_light"
const ENDS := &"ray_light_ends"
## How far the rays know the world (m, ray_trace.glsl), and from where to where the game's own light takes over.
const REACH_M := 120.0
const ENDS_M := Vector2(90.0, 114.0)
## What stands round the eye is looked at again after so many metres, and where something came or went, this often (s) at most.
const STEP_M := 4.0
const LOOK_S := 1.0
## Farther than this (m) from where the world was last taken, one has not walked there nor flown.
const ELSEWHERE_M := 5000.0
## The lamps are read again this often (s): they are lit, put out, carried.
const LAMPS_S := 0.1
## The sky's light is taken again this often (s), in a picture this wide.
const SKY_S := 30.0
const SKY_SIZE := Vector2i(64, 32)
const MEAN_SIZE := Vector2i(4, 2)
## A closed room without a lamp keeps this share of the sky's light, which the game gives it in full: one still finds the door.
const LEAST := 0.5
## The player is told that the materials are being made ready once that has lasted so long (s): it does the first time only.
const LONG_S := 5.0
## How fast the rays' light comes in once the world is known, and goes (a second).
const FADE := 1.0

var observer: Node3D = null  # exposes `camera` (ClientSky)
var tell := Callable()  # shows the player a line (PlayerClient)

var _field: FoliageField = null
var _body: Planet = null
var _home: Node3D = null
var _chunks: Node3D = null
var _scene: RayScene = null
var _watch: RayWatch = null
var _effect: RayLightEffect = null
var _materials := RayMaterials.new()
var _learning_s := 0.0  # for how long materials have been made ready
var _told := PackedStringArray()  # what the player was told since the option is on
var _lamps: Array[Light3D] = []
var _lamps_left := 0.0
var _rows: Dictionary = {}  # block id -> {"left": pages still to come, "pages": [the rows of a page…]}
var _busy := false
var _task := -1
var _share := 0.0
var _round_at := Vector3.INF
var _round_of := 0  # what stood there
var _look_left := 0.0
var _sky_left := 0.0
var _sky_mean := Color.BLACK
var _soil: RayLook = null  # the ground's, under the eye


func _init() -> void:
	process_priority = 1001  # after the field of the plants, which puts them on the card
	add_child(_materials)


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_before_draw)


func _exit_tree() -> void:  # for good, or from one body to another with the observer: what it knows is kept
	RenderingServer.frame_pre_draw.disconnect(_before_draw)
	RenderingServer.global_shader_parameter_set(ENDS, Vector4.ZERO)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task != -1:
		PerfTasks.wait(_task, "rays")


func _process(delta: float) -> void:
	var home := _find_home() if _wanted() else null
	if home == null or (_scene != null and not is_instance_valid(_home)):
		_stop()
		return
	if _scene == null:
		_home = home
		_start()
	_share = move_toward(_share, 1.0 if _scene.known else 0.0, delta * FADE)
	_tell_progress(_materials.left(), delta)
	_look_left -= delta
	if _look_left > 0.0 or _busy:
		return
	_look_left = LOOK_S
	var eye := home.global_transform.affine_inverse() * (observer.camera as Camera3D).global_position
	if home != _home:
		_round(eye, home)
	elif _round_at != Vector3.INF and eye.distance_to(_round_at) > ELSEWHERE_M:
		_stop()
	elif eye.distance_to(_round_at) > STEP_M or (_watch != null and _watch.stale) or _standing(eye, home) != _round_of:
		_round(eye, home)


## The light comes in surface after surface, for a minute or two the very first time: says so, then that all is there, each once.
func _tell_progress(left: int, delta: float) -> void:
	_learning_s = _learning_s + delta if left > 0 else 0.0
	if _learning_s > LONG_S:
		_tell_once("%%RAY_LIGHT_GETS_READY")
	elif left == 0 and not _told.is_empty():
		_tell_once("%%RAY_LIGHT_READY")


func _tell_once(key: String) -> void:
	if key not in _told and tell.is_valid():
		_told.append(key)
		tell.call(tr(key))


## Whether rays are to be thrown now: the option, and the observer's own eye.
func _wanted() -> bool:
	return int(SettingsManager.render.applied(OPTION)) != 0 and not XRMode.is_active() and is_instance_valid(observer) \
			and observer.camera != null and (observer.camera as Camera3D).is_current()


## Where the observer is: on the ground of a body, among its plants, or in something that has none.
func _find_home() -> Node3D:
	_body = Planet.of(observer)
	_chunks = null
	if _body != null and _body.planet_terrain != null and _body.within_ground_reach(observer.global_position):
		_chunks = _body.planet_terrain._chunks_node
	var known: Variant = _chunks.get_meta(FoliageField.FIELD_META) if _chunks != null and _chunks.has_meta(FoliageField.FIELD_META) else null
	var field: FoliageField = known if is_instance_valid(known) else null
	if field != _field:
		_field = field
		_rows.clear()
	return _chunks if _chunks != null else observer.get_parent_node_3d()


func _start() -> void:
	_scene = RayScene.new()
	_effect = RayLightEffect.new(_scene)
	RenderingServer.global_shader_parameter_set(LIGHT, _effect.output.get_rid())


func _stop() -> void:
	if _scene == null:
		return
	RenderingServer.global_shader_parameter_set(ENDS, Vector4.ZERO)
	RenderingServer.global_shader_parameter_set(LIGHT, null)
	var camera: Camera3D = observer.camera if is_instance_valid(observer) else null
	if camera != null and camera.compositor != null:
		camera.compositor.compositor_effects = camera.compositor.compositor_effects.filter(
				func(effect: CompositorEffect) -> bool: return effect != _effect)
	_scene = null  # a round under way gives up (_round)
	_effect = null
	_watch = null
	_rows.clear()
	_lamps.clear()
	_share = 0.0
	_told.clear()
	_round_at = Vector3.INF
	_sky_left = 0.0  # the next effect has none


## The frame's numbers, once everything that moves the camera has.
func _before_draw() -> void:
	if _effect == null or _round_at == Vector3.INF or not is_instance_valid(_home) or not is_instance_valid(observer):
		return
	_keep_on_camera()
	_take_sky()
	_read_lamps()
	var sun := observer.get_node_or_null(^"PlayerSunLight") as DirectionalLight3D
	var lit := sun != null and sun.is_visible_in_tree()
	var forest := FoliageField.forest if _field != null else 0.0
	_effect.how = LEVELS[int(SettingsManager.render.applied(OPTION))]
	_effect.home = _home.global_transform
	_effect.up = observer.global_position - _body.global_position if _body != null else observer.global_basis.y
	var carrier := observer.get_parent_node_3d()
	_effect.carrier = _home.global_transform.affine_inverse() * carrier.global_transform if carrier != null and carrier != _home \
			and carrier != _body else Transform3D.IDENTITY
	_follow()
	_effect.sun_way = sun.global_basis.z if lit else _effect.up
	_effect.sun_light = sun.light_color.srgb_to_linear() * sun.light_energy if lit else Color.BLACK
	_effect.forest = _field.shade_light() if _field != null else Vector3.ZERO
	_effect.forest_share = forest
	var air := observer.get_world_3d().environment
	if air != null:  # as the engine mixes them
		_effect.sky_share = air.ambient_light_sky_contribution * air.ambient_light_energy
		_effect.haze = air.ambient_light_color.srgb_to_linear() * (1.0 - air.ambient_light_sky_contribution) * air.ambient_light_energy
		_effect.least = (_sky_mean * _effect.sky_share + _effect.haze) * LEAST
	_light_ground()
	RenderingServer.global_shader_parameter_set(ENDS, Vector4(ENDS_M.x, ENDS_M.y, forest, _share))


## What a ray finds that goes down farther than the world is known, from a ship above all: the sun and the sky on the ground there.
func _light_ground() -> void:
	_effect.horizon = RayLightEffect.NO_GROUND
	if _soil == null or _body == null:
		return
	_effect.horizon = horizon(_body.planet_data.radius / _effect.up.length())
	var sun := maxf(0.0, _effect.up.normalized().dot(_effect.sun_way))
	_effect.ground = _soil.colour * (_effect.sun_light * sun + _sky_mean * _effect.sky_share + _effect.haze)


## The sine of how high the horizon is, where the ground is [param share] as far from the middle of the body as the eye is.
static func horizon(share: float) -> float:
	return -sqrt(maxf(0.0, 1.0 - share * share))


func _follow() -> void:
	if _watch == null:
		return
	var moves := _watch.look(_effect.home.affine_inverse())
	if not moves.is_empty():
		_scene.carry(moves)


func _read_lamps() -> void:
	_lamps_left -= get_process_delta_time()
	if _lamps_left > 0.0:
		return
	_lamps_left = LAMPS_S
	var home := _home.global_transform.affine_inverse()
	_effect.lamps = RayLamps.read(_lamps, home, _scene.shown_from, home * (observer.camera as Camera3D).global_position)


## On the camera's compositor, which others put theirs on, and may make anew.
func _keep_on_camera() -> void:
	var camera := observer.camera as Camera3D
	if camera.compositor == null:
		camera.compositor = Compositor.new()
	if not _effect in camera.compositor.compositor_effects:
		camera.compositor.compositor_effects = camera.compositor.compositor_effects + ([_effect] as Array[CompositorEffect])


func _take_sky() -> void:
	_sky_left -= get_process_delta_time()
	var environment := observer.get_world_3d().environment
	if _sky_left > 0.0 or environment == null or environment.sky == null:
		return
	_sky_left = SKY_S
	_effect.sky = ImageTexture.create_from_image(RenderingServer.sky_bake_panorama(environment.sky.get_rid(),
			environment.background_energy_multiplier, false, SKY_SIZE))
	var soft := RenderingServer.sky_bake_panorama(environment.sky.get_rid(), environment.background_energy_multiplier, true, MEAN_SIZE)
	_sky_mean = Color.BLACK
	for y in MEAN_SIZE.y:
		for x in MEAN_SIZE.x:
			_sky_mean += soft.get_pixel(x, y) / (MEAN_SIZE.x * MEAN_SIZE.y)


## What stands round [param eye], in one number: another one where a block of plants or a node came or went.
func _standing(eye: Vector3, home: Node3D) -> int:
	var ids := RaySurvey.round_it(observer.get_world_3d(), home, eye, REACH_M)
	ids.sort()
	return hash([ids, _field.blocks_near(eye, REACH_M).keys() if _field != null else []])


## Makes the world round [param eye] aside, in the frame of [param home], in several frames, and has it take the place of the one before at
## once.
func _round(eye: Vector3, home: Node3D) -> void:
	_busy = true
	_round_at = eye
	_round_of = _standing(eye, home)
	var scene := _scene
	var survey := RaySurvey.new(eye, REACH_M)
	if _field != null and home == _chunks:
		var blocks := _field.blocks_near(eye, REACH_M)
		_ask_rows(blocks)
		while scene == _scene and not _all_rows(blocks):
			await _frame()
		if scene == _scene and _field != null:
			blocks = _field.still_there(blocks)
			survey.note_plants(_field, blocks, _pages_of(blocks))
	_soil = _look_at_ground()
	if scene == _scene:
		await survey.note_nodes(RaySurvey.round_it(observer.get_world_3d(), home, eye, REACH_M), home, _chunks, _soil)
	while scene == _scene and not survey.ready():
		await _frame()
	if scene == _scene:
		_materials.teach(survey.materials)
		await _aside(survey.sort)
		scene.learn(survey.things)
		await _frame()
		await _aside(scene.lay.bind(survey.things, eye))
	while scene == _scene and scene.behind():
		await _frame()
	if scene == _scene and is_instance_valid(home):
		_home = home
		scene.show()
		_effect.sheets = survey.sheets
		_lamps = survey.lamps
		_watch = RayWatch.new(scene.worn, survey.nodes)
		_lamps_left = 0.0
	_busy = false


## What the ground under the eye sends back; null where there is none.
func _look_at_ground() -> RayLook:
	if _body == null or _body.planet_data == null:
		return null
	var eye := _body.to_local((observer.camera as Camera3D).global_position)
	var shown := _body.planet_data.nova_ground_at(eye.normalized(), NAN, eye)
	return RayLook.plain(shown.colour) if not shown.is_empty() else RayLook.new()


## Asks the field for the plants of [param blocks] that are not known, and forgets the others'.
func _ask_rows(blocks: Dictionary) -> void:
	for id: int in _rows.keys():
		if not blocks.has(id):
			_rows.erase(id)
	for id: int in blocks:
		if not _rows.has(id):
			_rows[id] = {"left": (blocks[id].pages as PackedInt32Array).size(), "pages": []}
			_field.read_rows(id, _take_rows.bind(id))


func _take_rows(rows: PackedByteArray, id: int) -> void:
	_keep_rows.call_deferred(rows.to_float32_array(), id)


func _keep_rows(rows: PackedFloat32Array, id: int) -> void:
	if _rows.has(id):
		_rows[id].pages.append(rows)
		_rows[id].left -= 1


func _all_rows(blocks: Dictionary) -> bool:
	return blocks.keys().all(func(id: int) -> bool: return int(_rows[id].left) <= 0)


func _pages_of(blocks: Dictionary) -> Dictionary:
	var out := {}
	for id: int in blocks:
		out[id] = _rows[id].pages
	return out


static func _frame() -> Signal:
	return (Engine.get_main_loop() as SceneTree).process_frame


func _aside(work: Callable) -> void:
	_task = PerfTasks.add_task("rays:world", work)
	while not WorkerThreadPool.is_task_completed(_task):
		await _frame()
	PerfTasks.wait(_task, "rays")
	_task = -1
