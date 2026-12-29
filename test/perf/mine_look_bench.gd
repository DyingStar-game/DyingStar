extends Node3D
## The rock of a village mine as a player sees it by torchlight: a face that just fell, its blocks lying in front of
## it, the walls beside it and the gallery behind. The real cells (MineMesher), blocks (MineFracture) and mining rocks
## (MineRock), the player's torch, the game's tone curve. Run WITH a display, its window need not be visible:
##   godot --path . --resolution 1916x1036 res://test/perf/mine_look_bench.tscn -- out=/some/dir
##       [rock=corundum_milky] [host=corundum_sapphire] [seed=4242] [gold=0.07] [views=cut,far]
## Gives <out>/<view>.png and prints each view's GPU time. In "cut", every other block has lost a half, one of them held up to
## show its ore; in "asleep", the
## blocks wear what PropDormancy draws them with from afar.

const SCENE := preload("res://scenes/_universe/structures/industrial/mines/shaft/mine_rock.tscn")
const GameLook := preload("res://scenes/common/game_look.gd")
const VIEWS := {
	"pile": [Vector3(0.2, 1.75, 1.6), Vector3(0.0, 0.35, -1.9)],
	"close": [Vector3(0.35, 2.15, 0.75), Vector3(0.15, 0.85, -0.75)],
	"wall": [Vector3(-1.2, 1.7, 7.0), Vector3(3.4, 2.3, 4.6)],
	"far": [Vector3(0.0, 1.7, 13.0), Vector3(0.0, 1.6, -3.0)],
	"cut": [Vector3(0.2, 1.75, 1.6), Vector3(0.0, 0.35, -1.9)],
	"asleep": [Vector3(0.2, 1.75, 1.6), Vector3(0.0, 0.35, -1.9)],
}
const FALL_STEPS := 300
const SETTLE_FRAMES := 12
const TIMED_FRAMES := 30

var _args := {}
var _mine: MineSite
var _root: Node3D
var _camera: Camera3D
var _torch: SpotLight3D
var _mineral: CaveMineral
var _ref := {}
var _dug := {}
var _face := Transform3D.IDENTITY
var _lying := {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var pair := arg.split("=", true, 1)
		_args[pair[0]] = pair[1] if pair.size() > 1 else ""
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true)
	_build_stage()
	_run.call_deferred()


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.glow_enabled = true
	GameLook.apply_look(env)
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	_camera = Camera3D.new()
	_camera.fov = 85.0
	_camera.near = 0.05
	add_child(_camera)
	_camera.make_current()
	# The player's torch (player.tscn), on the head just in front of the eye.
	_torch = SpotLight3D.new()
	_torch.light_energy = 2.0
	_torch.shadow_enabled = true
	_torch.spot_range = 25.0
	_torch.spot_angle = 41.4246
	_torch.position = Vector3(0.12, 0.1, 0.0)
	_camera.add_child(_torch)


func _run() -> void:
	var vp := get_viewport()
	vp.msaa_3d = Viewport.MSAA_2X
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	_mine = MineSite.new()
	_mine.seed = int(_args.get("seed", "4242"))
	_mine._layout = MineLayout.generate(_mine.seed, _mine.layout_settings(), MineLayout.STYLE_STRAIGHT)
	var limits := {}
	for gallery: Dictionary in _mine._layout.galleries:
		limits[str(gallery.id)] = float(gallery.initial_m) + 40.0
	_mine.gallery_max_m = limits
	_dug = MineLayout.dug(_mine._layout, _mine.faces, limits)
	var from := float(_dug[0])
	_ref = MineFracture.layer_ref(_mine, 0, 0, from, from + _mine.layer_m)
	_face = MineSite.face_frame_in(_mine._layout, 0, from)
	_dug[0] = from + _mine.layer_m
	_mineral = CaveMineral.for_slug(_args.get("rock", "corundum_milky"), Vector3(0.7, 0.42, -0.57).normalized(), 6356000.0)
	await _drop_blocks()
	var out: String = _args.get("out", "user://mine_look")
	DirAccess.make_dir_recursive_absolute(out)
	await _draw(out)
	_mine.free()
	get_tree().quit()


## The cells round the face, in the mine frame.
func _cells() -> Array:
	var mesher := MineMesher.configure(MineLayout.graph(_mine._layout, _dug))
	var built: Array = []
	var all := MineLayout.cells(MineLayout.graph(_mine._layout, _dug), MineCells.CELL_M)
	for cell: Vector3i in all:
		var centre := (Vector3(cell) + Vector3.ONE * 0.5) * MineCells.CELL_M
		if centre.distance_to(_face.origin) < 60.0:
			built.append([cell, MineMesher.build_cell(mesher, cell, MineCells.CELL_M, float(MineLayout.DEFAULTS.cell_m))])
	return built


## Where the blocks come to rest: their hulls dropped from the wall, half a second apart from the lowest up.
func _drop_blocks() -> void:
	var world := Node3D.new()
	add_child(world)
	var inverse := _face.affine_inverse()
	for built: Array in _cells():
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		var faces := MineMesher.faces(built[1])
		if faces.is_empty():
			continue
		shape.set_faces(inverse * faces)
		var body := StaticBody3D.new()
		var collision := CollisionShape3D.new()
		collision.shape = shape
		body.add_child(collision)
		world.add_child(body)
	var bodies := {}
	for block: Dictionary in MineFracture.build(MineFracture.plan_from(_mine._layout, _ref, MineFracture.BODY_GAP_M)):
		if MineFracture.is_dust(block):
			continue
		var body := RigidBody3D.new()
		body.mass = float(block.volume) * 4000.0
		var hull := ConvexPolygonShape3D.new()
		var points := MineFracture.hull_points(block)
		for i in points.size():
			points[i] = inverse.basis * points[i]
		hull.points = points
		var collision := CollisionShape3D.new()
		collision.shape = hull
		body.add_child(collision)
		body.position = inverse * (block.centroid as Vector3)
		body.gravity_scale = 0.0
		body.continuous_cd = true
		world.add_child(body)
		body.linear_velocity = Vector3(0, 0, MineRock.RELEASE_SPEED_M_S)
		body.constant_force = Vector3.DOWN * 9.81 * body.mass
		bodies[int(block.index)] = body
	Engine.time_scale = 1.0
	for step in FALL_STEPS:
		await get_tree().physics_frame
	for index: int in bodies:
		var body: RigidBody3D = bodies[index]
		_lying[index] = body.transform
	world.queue_free()
	print("LOOK %d blocks lying" % _lying.size())


func _draw(out: String) -> void:
	_root = Node3D.new()
	add_child(_root)
	var inverse := _face.affine_inverse()
	var style := _mine.mineral_style
	var walls: Material = _mineral.surface_material("wall", _mine.wall_material, style)
	var floors: Material = _mineral.surface_material("floor", _mine.floor_material, style)
	for built: Array in _cells():
		var instance := MeshInstance3D.new()
		var bottom := float(built[0].y) * MineCells.CELL_M - 1.0
		instance.mesh = MineMesher.to_mesh(built[1], walls, floors, bottom, bottom + MineCells.CELL_M + 2.0)
		_mineral.dress_surface(instance, style, 1)
		instance.transform = inverse
		_root.add_child(instance)
	var rocks: Array[MineRock] = []
	for index: int in _lying:
		var rock: MineRock = SCENE.instantiate()
		rock.uuid = "block-%d" % index
		rock.freeze = true
		var lies: Transform3D = _lying[index]
		rock.transform = Transform3D(lies.basis * inverse.basis, lies.origin)
		_root.add_child(rock)
		var block_ref := _ref.duplicate(true)
		block_ref.index = index
		block_ref.tint = _mineral.wall_tint.to_html(false)
		rock.apply_prop_data({"mine_block": block_ref, "mineral_id": "gold",
			"ore_seed": MineSite.gold_seed("bench", index, float(_args.get("gold", "0.07"))),
			"host_rock_id": _args.get("host", "corundum_sapphire"), "ground_color": ""})
		rocks.append(rock)
	while not rocks.all(func(rock: MineRock) -> bool: return rock._shaped or rock._failed):
		await get_tree().process_frame
	var wanted: PackedStringArray = str(_args.get("views", ",".join(PackedStringArray(VIEWS.keys())))).split(",")
	for view: String in wanted:
		if view == "cut":
			await _cut_every_other(rocks)
		elif view == "asleep":
			for rock in rocks:
				var asleep := rock.dormancy_draw(rock._mesh_node())
				if not asleep.is_empty():
					(rock._mesh_node() as MeshInstance3D).set_surface_override_material(0, asleep.material)
		var triangles := 0
		for rock in rocks:
			triangles += (rock._mesh_node() as MeshInstance3D).mesh.get_faces().size() / 3
		_camera.look_at_from_position(VIEWS[view][0], VIEWS[view][1])
		for frame in SETTLE_FRAMES:
			await _frame()
		var spent: Array[float] = []
		for frame in TIMED_FRAMES:
			await _frame()
			spent.append(RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()))
		spent.sort()
		get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, view])
		print("LOOK %s: gpu %.2f ms, rocks %d triangles" % [view, spent[spent.size() / 2], triangles])
	_root.queue_free()
	await get_tree().process_frame


## Every other block cut in two across its middle, one half gone: its ore shows.
func _cut_every_other(rocks: Array[MineRock]) -> void:
	for i in range(0, rocks.size(), 2):
		var rock := rocks[i]
		rock.fractures = [{"fractured": true, "rotation_x": 0.0, "rotation_y": 35.0, "rotation_z": 20.0, "seq": 0,
			"plane_offset": rock._piece_aabb().get_center().x, "keep_side": 1}]
		await rock._apply_cuts()
		rock._show_faults()
	# Its cut face towards the eye of the "cut" view.
	var eye: Vector3 = VIEWS.cut[0]
	var facing := Basis.from_euler(Vector3(0.0, deg_to_rad(35.0), deg_to_rad(20.0))) * Vector3.LEFT
	var at := eye + Vector3(-0.35, -0.45, -1.7)
	rocks[0].global_transform = Transform3D(Basis(Quaternion(facing, at.direction_to(eye + Vector3(0.5, 0.3, 0.0)))), at)
	for frame in SETTLE_FRAMES:
		await _frame()


## One frame, drawn even when another window covers this one (the engine then stops drawing by itself).
func _frame() -> void:
	await get_tree().process_frame
	RenderingServer.force_draw(false)

