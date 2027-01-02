extends Node3D
## The ship's crash (nova_crash_plain.gd, nova_crash_forest.gd) on a flat ground of its own, to look at its metal without a planet.
##
##   SHIP_FILM=<folder> godot --path . --fixed-fps 60 res://test/charpy/ship_film.tscn
##   SHIP_FOREST=1  in a forest (its trunks, stand-ins, are only there to be hit)   SHIP_AT=3.3,5,9  pictures at these times (s) only
##   SHIP_VIEWS=side,nose  which cameras (all of them otherwise)

const Crash := preload("res://scenes/planet/nova/nova_crash.gd")
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Rocks := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const RADIUS := 1.0e6
const TRUNKS := 160
## Where from and what is looked at, in the ship's frame turned level (m).
const VIEWS := {
	"side": [Vector3(38.0, 9.0, -14.0), Vector3(0.0, 1.5, -3.0)],
	"nose": [Vector3(13.0, 5.0, -41.0), Vector3(0.0, 1.5, -20.0)],
	"near": [Vector3(15.0, 4.5, -22.0), Vector3(0.0, 1.5, -12.0)],
	"back": [Vector3(22.0, 8.0, 36.0), Vector3(0.0, 2.0, 8.0)],
}

var _out := OS.get_environment("SHIP_FILM")
var _crash: Node3D
var _camera := Camera3D.new()


func _ready() -> void:
	var forest := OS.get_environment("SHIP_FOREST") != ""
	_build_view(forest)
	var planet := Node3D.new()
	planet.position = Vector3(0.0, -RADIUS, 0.0)
	add_child(planet)
	if forest:
		_plant(planet)
	var soil := ShaderMaterial.new()
	Scars.held = true
	Scars.clock = 1000.0
	var flat := func(_d: Vector3) -> float: return 0.0
	_crash = Crash.begin(planet, "bench", RADIUS, flat, Vector3.UP, Vector3.FORWARD, 0.0, 60.0, not forest, soil)
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_out)
	var times := Array(OS.get_environment("SHIP_AT").split_floats(",", false))
	var views := Array(OS.get_environment("SHIP_VIEWS").split(",", false)) if OS.get_environment("SHIP_VIEWS") != "" else VIEWS.keys()
	var worst := 0.0
	var began := Time.get_ticks_usec()
	for t: float in times:
		while _t() < t:
			await get_tree().process_frame
			Scars.clock += get_process_delta_time()
			var now := Time.get_ticks_usec()
			worst = maxf(worst, (now - began) / 1000.0)
			began = now
		for view: String in views:
			_look(view)
			for i in 2:
				await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_jpg(_out.path_join("%s_%05.2f.jpg" % [view, t]), 0.92)
		began = Time.get_ticks_usec()
		print("[film] t %.2f : s %.0f m, pire image %.0f ms" % [t, _crash._s, worst])
		worst = 0.0
	get_tree().quit()


func _t() -> float:
	return Scars.clock - float(_crash._scar.start)


func _look(view: String) -> void:
	var ship: Node3D = _crash._ship
	var level := Basis(Vector3.UP, ship.rotation.y)
	var at := _crash.global_position + ship.position
	at.y = _crash.global_position.y + maxf(ship.position.y, 1.0)
	_camera.global_position = at + level * (VIEWS[view][0] as Vector3)
	_camera.global_position.y = maxf(_camera.global_position.y, 1.5)
	_camera.look_at(at + level * (VIEWS[view][1] as Vector3))


## Trunks as the game's colliders give them (NovaRockCollision), 700 to the hectare.
func _plant(planet: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var body := StaticBody3D.new()
	body.position = Vector3(0.0, RADIUS, 0.0)
	body.add_to_group(Rocks.GROUP)
	var feet := PackedVector3Array()
	for i in TRUNKS:
		var shape := CylinderShape3D.new()
		shape.height = 16.0
		shape.radius = rng.randf_range(0.15, 0.55)
		var id := body.create_shape_owner(body)
		body.shape_owner_add_shape(id, shape)
		var at := Vector3(rng.randf_range(-30.0, 30.0), 0.0, -rng.randf_range(20.0, 320.0))
		body.shape_owner_set_transform(id, Transform3D(Basis.IDENTITY, at))
		feet.append(at)
	body.set_meta(&"feet", feet)
	planet.add_child(body)


func _build_view(forest: bool) -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-38.0), deg_to_rad(125.0), 0.0)
	sun.light_energy = 3.6
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 200.0
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	env.ambient_light_energy = 2.0
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	add_child(_camera)
	_camera.fov = 55.0
	_camera.far = 4000.0
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1200.0, 1600.0)
	ground.mesh = plane
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = """shader_type spatial;
varying vec3 at;
void vertex() { at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float s = -at.z;
	if (abs(at.x) < 4.9 && ((s > 6.0 && s < 34.0 && %s) || (s > %.1f && s < %.1f))) { discard; }
	ALBEDO = vec3(0.30, 0.25, 0.13);
	ROUGHNESS = 0.95;
}""" % ["false" if forest else "true", 8.0 if forest else 209.0, 296.0 if forest else 465.0]
	ground.material_override = m
	ground.position.z = -300.0
	add_child(ground)
