extends Node3D
## Things thrown in the water of a flat sea of its own, the game's waves on it (SeaWaves), to look at how they float without a planet.
##
##   WATER_OUT=<folder> godot --path . --fixed-fps 60 res://test/water/water_bench.tscn
##   WATER_CASE=crates,truck,ship,crash   WATER_WIND=7   WATER_AT=2,6,20 (pictures at these times, s)   WATER_LONG=30 (without a picture)

const RADIUS := 1.0e6
const GRAVITY := 9.04
const PROPS := "res://scenes/_universe/props/containers/"
const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const SHIP := "res://assets/_universe/vehicles/spaceship/ares_shuttle.glb"
const CRATES: Array[String] = ["hauling_box", "crate_container", "crate_canister", "pallet_crate", "pallet_liquid", "hauling_box"]
## Where from, what is looked at (m).
const VIEWS := {
	"crates": [Vector3(5.5, 2.6, 7.5), Vector3(0.0, 0.0, 0.0)],
	"truck": [Vector3(6.0, 2.6, 5.0), Vector3(0.0, 0.0, 0.0)],
	"ship": [Vector3(34.0, 11.0, 30.0), Vector3(0.0, 1.0, 0.0)],
	"crash": [Vector3(62.0, 13.0, -58.0), Vector3(0.0, 4.0, 6.0)],
}
const GIVES_UP_US := 60_000_000
const CRASH := "res://scenes/planet/nova/nova_crash_sea.gd"

var _out := OS.get_environment("WATER_OUT")
var _camera := Camera3D.new()
var _sea := SeaWaves.new()
var _mat: ShaderMaterial
var _things: Array[Array] = []  # [body, its WaterFloat, what makes it float is its own]
var _t := 0.0
var _set: Node3D
var _planet: Node3D
var _sheets: Array[MeshInstance3D] = []  # the water: round what is looked at, and far
var _crash: Node3D = null


func _ready() -> void:
	var space := get_world_3d().space
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, GRAVITY)
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3.DOWN)
	_sea.configure(SeaWaves.GERSTNER, 1, _number("WATER_WIND", 7.0), Vector3(1.0, 0.0, 0.35), Vector3.UP, _number("WATER_FETCH", 200000.0))
	var planet := Node3D.new()
	planet.name = "Planet"
	planet.position = Vector3(0.0, -RADIUS, 0.0)
	planet.set_meta(&"sea_m", RADIUS)
	_planet = planet
	add_child(planet)
	PlanetWater.bench = PlanetWater.new(planet, null)
	PlanetWater.bench.show(_sea.gerstner_uniforms())
	_build_view()
	_run.call_deferred()


static func _number(name_: String, else_: float) -> float:
	return float(OS.get_environment(name_)) if OS.get_environment(name_) != "" else else_


func _run() -> void:
	if _out != "":
		DirAccess.make_dir_recursive_absolute(_out)
	for case in (OS.get_environment("WATER_CASE") if OS.get_environment("WATER_CASE") != "" else "crates,truck,ship").split(","):
		await _play(case)
	PlanetWater.bench = null
	get_tree().quit()


func _play(case: String) -> void:
	if _set != null:
		_set.free()
	_things.clear()
	_set = Node3D.new()
	add_child(_set)
	match case:
		"crash":
			await _play_crash()
			return
		"crates":
			for i in CRATES.size():
				_drop(load(PROPS + CRATES[i] + ".tscn").instantiate(), Vector3((i % 3 - 1) * 2.0, 2.5 + i * 0.4, (i / 3) * 2.4 - 1.2), 0.1, 0.1)
		"truck":
			var truck := (load(TRUCK) as PackedScene).instantiate() as Vehicle
			truck.position = Vector3(0.0, 2.0, 6.0)
			_set.add_child(truck)
			truck.set_handbrake(false)
			truck.linear_velocity = Vector3(0.0, 0.0, -9.0)
			_things.append([truck, truck._water, true])
		"ship":
			_drop(_ship(), Vector3(0.0, 6.0, 0.0), 1.2, 0.03)
	var spent := 0.0
	var times := Array(OS.get_environment("WATER_AT").split_floats(",", false))
	var last := float(times[-1]) if not times.is_empty() else _number("WATER_LONG", 20.0)
	_t = 0.0
	var said := 0.0
	while _t < last + 0.05:
		await get_tree().physics_frame
		_t += 1.0 / Engine.physics_ticks_per_second
		var began := Time.get_ticks_usec()
		for thing in _things:
			if not thing[2]:
				(thing[1] as WaterFloat).update(thing[0], 1.0 / 60.0)
		spent += Time.get_ticks_usec() - began
		_mat.set_shader_parameter(&"sea_wave_time", SeaWaves.time_of(PlanetWater.now()))
		if _t >= said:
			said += 4.0
			_say(case)
		if not times.is_empty() and _t >= float(times[0]):
			times.pop_front()
			await _picture(case)


## A ship that comes down in the sea (nova_crash_sea.gd), its clock and the waves' moved together, a picture at a time.
func _play_crash() -> void:
	_planet.set_meta(&"sea_look", _mat)
	var held := Globals.reference_time()
	_crash = (load(CRASH) as Script).call("begin_sea", _planet, "bench", PlanetWater.bench, Vector3.UP, Vector3.FORWARD)
	var worst := 0.0
	for t: float in OS.get_environment("WATER_AT").split_floats(",", false):
		while float(_crash.call("_now")) < t:
			if (_crash._steps as Array).is_empty() or float(_crash.call("_now")) < 1.0:
				held += 1.0 / 60.0  # else it waits for its reel: this bench runs faster than time
			Globals._clock_offset += held - Globals.reference_time()
			_mat.set_shader_parameter(&"sea_wave_time", SeaWaves.time_of(held))
			var began := Time.get_ticks_usec()
			if began > GIVES_UP_US:
				print("[water] the crash is never ready")
				return
			await get_tree().process_frame
			worst = maxf(worst, (Time.get_ticks_usec() - began) / 1000.0)
		var ship: Node3D = _crash._ship
		var told: PackedFloat32Array = _crash._reel.call("Told", t - float(_crash.REEL_AT), false)
		print("[water] crash %.2f s: %s, under water %d %%, inside %.0f m3, blow %.1f MN, breaks at %.2f s, %s, worst frame %.0f ms" % [t,
				ship.position, roundi(told[3] * 100.0),
				told[4], told[5] / 1e6, float(_crash._breaks), _crash._reel.call("Said"), worst])
		worst = 0.0
		_t = t
		var middle := _crash.global_position + ship.position
		middle.y = 0.0
		await _shoot("crash", middle, held)


func _say(case: String) -> void:
	for thing in _things:
		var b: RigidBody3D = thing[0]
		var told: Vector4 = (thing[1] as WaterFloat).told()
		print("[water] %s %5.1f s %-16s y %6.2f  v %5.2f  under water %3d %%  inside %.2f m3  %.2f bar  waves %.2f" % [case, _t, b.name,
				b.global_position.y,
				b.linear_velocity.length(), roundi(told.x * 100.0), told.y, told.z / 1e5, _wave_at(b.global_position)])


func _wave_at(at: Vector3) -> float:
	var none := PackedFloat32Array()
	return (PlanetWater.bench.drawn.swell.call("At", PlanetWater.bench.frame.to_local(at), PlanetWater.now(), none) as Vector4).x


func _picture(case: String) -> void:
	if _out == "" or DisplayServer.get_name() == "headless":
		return
	var middle := Vector3.ZERO
	for thing in _things:
		middle += (thing[0] as Node3D).global_position / _things.size()
	middle.y = 0.0
	await _shoot(case, middle, -1.0)


## A picture of the view [param case] round [param middle], the waves' clock held at [param held] (under zero: it runs).
func _shoot(case: String, middle: Vector3, held: float) -> void:
	_camera.global_position = middle + (VIEWS[case][0] as Vector3)
	_camera.look_at(middle + (VIEWS[case][1] as Vector3))
	for mi in _sheets:
		var at := middle.snapped(Vector3.ONE * 20.0)
		mi.position = Vector3(at.x, mi.position.y, at.z)
	for i in 2:
		if held >= 0.0:
			Globals._clock_offset += held - Globals.reference_time()
		_mat.set_shader_parameter(&"sea_wave_time", SeaWaves.time_of(PlanetWater.now()))
		await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img.get_format() > Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBAH)
		img.linear_to_srgb()
	img.convert(Image.FORMAT_RGB8)
	img.save_jpg(_out.path_join("%s_%05.1f.jpg" % [case, _t]), 0.92)


func _drop(body: RigidBody3D, at: Vector3, cell: float, solid: float) -> void:
	body.position = at
	body.rotation = Vector3(0.3 * at.x, at.z, 0.2 * at.y) if cell < 0.5 else Vector3.ZERO
	body.can_sleep = false
	_set.add_child(body)
	var floats := WaterFloat.new(body.scene_file_path if body.scene_file_path != "" else str(body.name), cell, solid)
	PhysicsServer3D.body_set_force_integration_callback(body.get_rid(), func(state: PhysicsDirectBodyState3D) -> void: floats.push(state))
	_things.append([body, floats, false])


func _ship() -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = "Shuttle"
	body.mass = 110000.0
	var look := (load(SHIP) as PackedScene).instantiate()
	body.add_child(look)
	for node in look.find_children("*", "MeshInstance3D", true, false):
		var m := node as MeshInstance3D
		if m.name.begins_with("Col_"):
			m.visible = false
			var c := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = m.get_aabb().size
			c.shape = box
			c.position = m.position + m.get_aabb().get_center()
			body.add_child(c)
		elif m.name == "gear":
			m.visible = false
	return body


func _build_view() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-34.0), deg_to_rad(140.0), 0.0)
	sun.light_energy = 2.6
	sun.shadow_enabled = true
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	add_child(_camera)
	_camera.fov = 50.0
	_camera.far = 4000.0
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://test/water/water_bench.gdshader")
	var u := _sea.gerstner_uniforms()
	for k: String in u:
		_mat.set_shader_parameter(k, u[k])
	_mat.set_shader_parameter(&"sea_wave_hs", _sea.hs)
	_mat.set_shader_parameter(&"shore_shallow", 0)
	_mat.set_shader_parameter(&"at_wrapped", Vector3(0.0, fposmod(RADIUS, SeaWaves.WRAP), 0.0))
	for size: Vector2 in [Vector2(140.0, 560.0), Vector2(1600.0, 200.0)]:
		var mi := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(size.x, size.x)
		plane.subdivide_width = int(size.y)
		plane.subdivide_depth = int(size.y)
		mi.mesh = plane
		mi.material_override = _mat
		mi.position.y = 0.0 if size.x < 200.0 else -1.5
		mi.extra_cull_margin = 5.0
		_sheets.append(mi)
		add_child(mi)
	print("[water] waves: significant height %.2f m, %d waves" % [_sea.hs, _sea.vertex_count])
