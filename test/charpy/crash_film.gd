extends Node3D
## Charpy's film set: the crash-test bench's crashes (test/charpy/crash_test.gd), lit and framed, one picture per
## frame. The real truck and the real Jolt; nothing here reaches the game.
##
##   CHARPY_FILM=<folder> godot --path . --fixed-fps 60 res://test/charpy/crash_film.tscn
##   CHARPY_PLANS=wall_50,pole_60  only these takes      CHARPY_STILLS=1  a few pictures per take instead of all
##   CHARPY_TOUR=1  after each take, the camera goes round the wreck
##   CHARPY_LIKE=aluminium  the truck's metals are worth this preset of CharpyMaterial, same mass, same look
##
## A take: what it drives into, how fast (km/h), how long it is filmed (s) from 0.6 s before the blow, and the
## camera (m, from the point of the blow).

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const GRAVITY := 7.77
const SETTLE_S := 3.0
const RELEASE_GAP_M := 0.3
const FACE_Z := -30.0  # the face everything runs into
const TOUR_S := 3.2
const TAKES: Array[Dictionary] = [
	{"name": "wall_30", "into": "wall", "kmh": 30.0, "s": 2.2, "round": 0.75, "cam": Vector3(4.6, 1.9, 3.4), "look": Vector3(0.0, 0.8, 1.2)},
	{"name": "wall_50", "into": "wall", "kmh": 50.0, "s": 2.2, "round": 0.75, "cam": Vector3(4.6, 1.9, 3.4), "look": Vector3(0.0, 0.8, 1.2)},
	{"name": "wall_90", "into": "wall", "kmh": 90.0, "s": 2.6, "round": 0.75, "cam": Vector3(4.6, 1.9, 3.4), "look": Vector3(0.0, 0.8, 1.2)},
	{"name": "pole_60", "into": "pole", "kmh": 60.0, "s": 2.4, "round": 1.3, "cam": Vector3(4.0, 2.4, -1.6),
			"look": Vector3(0.0, 0.8, 0.9)},
	{"name": "half_60", "into": "half", "kmh": 60.0, "s": 2.6, "round": -0.95, "cam": Vector3(-4.2, 2.2, -0.4),
			"look": Vector3(0.0, 0.8, 1.0)},
	{"name": "side_50", "into": "truck_side", "kmh": 50.0, "s": 2.8, "round": 0.75, "cam": Vector3(4.8, 2.6, 3.6),
			"look": Vector3(0.0, 0.7, -0.4)},
	{"name": "nose_15m", "into": "drop", "kmh": 0.0, "s": 3.2, "round": 1.7, "high": 15.0, "tilt": -75.0, "cam": Vector3(6.0, 1.8, 3.0),
			"look": Vector3(0.0, 1.0, 0.0)},
	{"name": "roof_6m", "into": "drop", "kmh": 0.0, "s": 2.8, "round": 1.5, "high": 6.0, "tilt": 0.0, "roll": 170.0,
			"cam": Vector3(5.0, 1.8, 3.0), "look": Vector3(0.0, 0.8, 0.0)},
]

var _out := OS.get_environment("CHARPY_FILM")
var _stills := OS.get_environment("CHARPY_STILLS") != ""
var _set: Node3D = null
var _camera := Camera3D.new()
var _picture := 0
var _writes: Array[int] = []


func _ready() -> void:
	var space := get_world_3d().space
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, GRAVITY)
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3.DOWN)
	_build_view()
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_out)
	var like := OS.get_environment("CHARPY_LIKE")
	if like != "":
		for id in DirAccess.get_directories_at(CharpyMaterial.LIBRARY_DIR):
			if CharpyMaterial.for_id(id).preset == "steel" and id != "mat_metal_plain":
				CharpyMaterial._cache[id] = CharpyMaterial.from_block(id, {"like": like})
	var wanted := OS.get_environment("CHARPY_PLANS").split(",", false)
	for take in TAKES:
		if wanted.is_empty() or wanted.has(str(take.name)):
			await _shoot(take)
	for id in _writes:
		WorkerThreadPool.wait_for_task_completion(id)
	print("[film] fini : %d images" % _picture)
	get_tree().quit()


func _shoot(take: Dictionary) -> void:
	if _set != null:
		_set.free()
	_set = Node3D.new()
	add_child(_set)
	_box(Vector3(0.0, -0.5, -10.0), Vector3(80.0, 1.0, 140.0), &"mat_concrete_floor_smooth", Color(0.36, 0.35, 0.33))
	var speed := float(take.kmh) / 3.6
	var truck: Vehicle
	match str(take.into):
		"wall":
			_box(Vector3(0.0, 1.6, FACE_Z - 0.6), Vector3(9.0, 3.2, 1.2), &"", Color(0.55, 0.54, 0.52))
		"half":  # the wall takes half of the nose only
			_box(Vector3(3.0, 1.6, FACE_Z - 0.6), Vector3(6.0, 3.2, 1.2), &"", Color(0.55, 0.54, 0.52))
		"pole":
			_pole(Vector3(0.12, 0.0, FACE_Z - 0.15), 0.15, 4.5)
		"truck_side":
			var other := _truck(Vector3(0.6, 0.5, FACE_Z - 0.95))
			other.rotation.y = PI * 0.5
	var drop := str(take.into) == "drop"
	truck = _truck(Vector3(0.0, 0.5, 0.0))
	if drop:
		truck.freeze = true
		truck.global_transform = Transform3D(Basis(Vector3.FORWARD, deg_to_rad(float(take.get("roll", 0.0))))
				* Basis(Vector3.RIGHT, deg_to_rad(float(take.tilt))), Vector3(0.0, float(take.high), FACE_Z))
	for i in int(SETTLE_S * Engine.physics_ticks_per_second):
		await get_tree().physics_frame
	truck.set_handbrake(false)
	truck.freeze = false
	var nose := -_front(truck)
	var before := 0.6 if not drop else 1.0
	var fall := sqrt(2.0 * float(take.get("high", 0.0)) / GRAVITY)
	var hit := Vector3(0.0, 0.0, FACE_Z)
	_camera.global_position = hit + (take.cam as Vector3)
	_camera.look_at(hit + (take.look as Vector3))
	if not drop:  # brought to 0.6 s before the blow, on its wheels, at speed
		truck.global_position.z = FACE_Z + nose + RELEASE_GAP_M + speed * before
	else:
		for i in int(maxf(fall - before, 0.0) * 60.0):
			await get_tree().physics_frame
	var released := drop
	var first := _picture
	for n in int(float(take.s) * 60.0):
		if not released:
			if truck.global_position.z - nose - RELEASE_GAP_M <= FACE_Z:
				released = true
			else:
				truck.linear_velocity = Vector3.FORWARD * speed + Vector3.UP * minf(truck.linear_velocity.y, 0.0)
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		if not _stills or n in [int(before * 60.0) + 4, int(float(take.s) * 60.0) - 1]:
			_save(take)
	if _stills:
		_camera.global_position = hit + (take.get("near", Vector3(2.3, 1.5, 0.4)) as Vector3)
		_camera.look_at(hit + Vector3(0.0, 0.9, 0.9))
		for i in 4:
			await RenderingServer.frame_post_draw
		_save(take)
		if OS.get_environment("CHARPY_DESSUS") != "":
			_camera.global_position = truck.to_global(Vector3(1.4, 2.6, 1.6))
			_camera.look_at(truck.to_global(Vector3(0.0, 0.5, 0.7)))
			for i in 4:
				await RenderingServer.frame_post_draw
			_save(take)
	var last := _picture - 1
	if OS.get_environment("CHARPY_TOUR") != "":
		await _tour(take, truck)
	print("[film] %s : images %d a %d (%d) ; %s" % [take.name, first, last, _picture - 1, _state(truck)])


## Round the wreck, from where the take was filmed to its other side, close by.
func _tour(take: Dictionary, truck: Vehicle) -> void:
	var middle := truck.to_global(Vector3(0.0, 0.75, -0.3))
	var from := _camera.global_position - middle
	var gaze := -_camera.global_basis.z
	var angle := atan2(from.x, from.z)
	for n in int(TOUR_S * 60.0):
		var t := smoothstep(0.0, 1.0, n / (TOUR_S * 60.0))
		var turned := angle + t * float(take.round)
		var far := lerpf(Vector2(from.x, from.z).length(), 3.5, t)
		_camera.global_position = middle + Vector3(sin(turned) * far, lerpf(from.y, 1.5, t), cos(turned) * far)
		var wanted := (middle - _camera.global_position).normalized()
		_camera.look_at(_camera.global_position + gaze.slerp(wanted, clampf(t * 3.0, 0.0, 1.0)))
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		_save(take)


func _state(truck: Vehicle) -> String:
	var said := PackedStringArray()
	for zone in truck.damage.zones():
		said.append("%s %d %%" % [zone, roundi(truck.damage.health(zone) * 100.0)])
	return "%s ; %d creux" % [", ".join(said), truck.damage.dents().size()]


func _save(take: Dictionary) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := _out.path_join("%05d.jpg" % _picture) if not _stills else _out.path_join("%s_%d.jpg" % [take.name, _picture])
	_picture += 1
	_writes.append(WorkerThreadPool.add_task(func() -> void:
		if img.get_format() > Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBAH)
			img.linear_to_srgb()
		img.convert(Image.FORMAT_RGB8)
		img.save_jpg(path, 0.95)))
	if _writes.size() > 24:
		WorkerThreadPool.wait_for_task_completion(_writes.pop_front())


## How far (m) the truck's collision reaches ahead of its origin.
func _front(truck: Node3D) -> float:
	var front := 0.0
	for c in truck.get_children():
		var cs := c as CollisionShape3D
		if cs != null and cs.shape != null and not cs.disabled:
			front = minf(front, (cs.transform * cs.shape.get_debug_mesh().get_aabb()).position.z)
	return front


func _truck(at: Vector3) -> Vehicle:
	var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
	truck.position = at
	_set.add_child(truck)
	return truck


func _body(at: Vector3, shape: Shape3D, mesh: PrimitiveMesh, colour: Color, material: StringName) -> void:
	var body := StaticBody3D.new()
	body.position = at
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var path := "res://assets/_universe/_shared/materials/%s/%s.tres" % [material, material]
	if material != &"" and ResourceLoader.exists(path):
		mi.material_override = load(path)
	else:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colour
		mat.roughness = 0.9
		mi.material_override = mat
	body.add_child(mi)
	_set.add_child(body)


func _box(at: Vector3, size: Vector3, material: StringName, colour: Color) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var mesh := BoxMesh.new()
	mesh.size = size
	_body(at, shape, mesh, colour, material)


func _pole(foot: Vector3, radius: float, height: float) -> void:
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	_body(foot + Vector3.UP * height * 0.5, shape, mesh, Color(0.5, 0.5, 0.52), &"")


func _build_view() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 58.0, 0.0)
	sun.light_energy = 1.5
	sun.light_color = Color(1.0, 0.95, 0.87)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	var sky := ProceduralSkyMaterial.new()
	sky.sky_top_color = Color(0.36, 0.5, 0.68)
	sky.sky_horizon_color = Color(0.72, 0.72, 0.7)
	sky.ground_horizon_color = Color(0.6, 0.57, 0.52)
	sky.ground_bottom_color = Color(0.3, 0.28, 0.25)
	e.sky.sky_material = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.ssao_enabled = true
	env.environment = e
	add_child(env)
	_camera.fov = 45.0
	add_child(_camera)
	_camera.make_current()
