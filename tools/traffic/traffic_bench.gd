extends Node3D
## Bench of the background vehicles alone: M0001 laid flat (no server, no planet), its parked trucks, and one truck going
## round the crushers. In the game only the parked ones exist, and only when asked for (TrafficSwitch).
##
##   godot res://tools/traffic/traffic_bench.tscn                          to look: arrows to turn, C to change view, Esc to leave
##   godot res://tools/traffic/traffic_bench.tscn -- --shots=/some/dir     pictures
##   godot res://tools/traffic/traffic_bench.tscn -- --measure             what the parked trucks cost (=moving: the moving one)
##   godot --headless res://tools/traffic/traffic_bench.tscn -- --hash     what two processes have to agree on
##
## --no-village: without the buildings. Pictures and figures are taken with frames drawn by hand (force_draw): a window under
## another one is not drawn, and its figures are not the trucks'.

const VILLAGE := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const ShuttleTruck := preload("res://tools/traffic/shuttle_truck.gd")
const SEED := 5
const CITIZEN := 12
const WINDOW_S := 6.0

var _args: Dictionary = {}
var _places: Array = []
var _routes: CrowdRoutes = null
var _parking: VillageParking = null
var _shuttle: ShuttleTruck = null
var _camera: Camera3D = null
var _view := 0
var _around := 0.6
var _posts := 0


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		_args[a.get_slice("=", 0)] = a.get_slice("=", 1)
	TrafficLayout.read_now(VILLAGE)
	_places = CrowdPlaces.of_scene(VILLAGE)
	_routes = CrowdPlaces.routes_of_scene(VILLAGE)
	if _args.has("--hash"):
		_say_hash()
		get_tree().quit()
		return
	_run()


## The run of the truck on the bench: the crushers' loop, the way it is drawn.
static func round_of(roads: Array) -> TrafficRun:
	return TrafficRun.of(TrafficLanes.loops(roads)[0]["track"])


func _say_hash() -> void:
	var said := []
	for village_seed in 20:
		said.append(ParkedPoses.of(village_seed, VILLAGE, null, _places, _routes))
	var layout := TrafficLayout.of(VILLAGE)
	for loop: Dictionary in TrafficLanes.loops(layout.roads):
		var run := TrafficRun.of(loop["track"])
		said.append([run.period_s, run.track.points, run.track.ways])
		for i in 2000:
			said.append(run.at(1.798e9 + i * 0.37))
	for lane: Dictionary in TrafficLanes.lanes(layout.roads):
		var track: TrafficTrack = lane["track"]
		print("[TrafficBench] road %d (%s, %.1f m) %s: %.0f m, tightest turn %.1f m, %s" % [lane["road"], layout.roads[lane["road"]]["path"],
				layout.roads[lane["road"]]["width"], "as drawn" if lane["forward"] else "the other way", track.length(), track.tightest_m,
				"free" if track.is_clear(layout.walls, BackgroundTruck.data(), TrafficLanes.MARGIN_M) else "touches at %s" % track.first_touch(
				layout.walls, BackgroundTruck.data(), TrafficLanes.MARGIN_M)])
		said.append((lane["track"] as TrafficTrack).points)
	print("[TrafficBench] hash ", var_to_bytes(said).hex_encode().sha256_text())


func _run() -> void:
	_stage()
	if not _args.has("--no-village"):
		_add_village()
	_parking = VillageParking.new()
	add_child(_parking)
	_shuttle = ShuttleTruck.new()
	_camera = Camera3D.new()
	_camera.far = 2000.0
	add_child(_camera)
	_camera.make_current()
	_camera.position = Vector3(-100, 3, -20)
	if _args.has("--measure"):
		await _measure()
		get_tree().quit()
		return
	_parking.show_trucks(SEED, VILLAGE, null, _places, _routes)
	add_child(_shuttle)
	_shuttle.setup(round_of(TrafficLayout.of(VILLAGE).roads), CrowdPlan.seed_of("bench-M0001"), CITIZEN)
	if _args.has("--shots"):
		await _pictures(_args["--shots"])
		get_tree().quit()


func _stage() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.45, 0.55, 0.7)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.75, 0.8)
	env.environment.ambient_light_energy = 0.6
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 150, 0)
	sun.shadow_enabled = true
	add_child(sun)
	_slab(Vector2(1200, 1200), Transform3D(Basis.IDENTITY, Vector3(0, -0.02, 0)), Color(0.55, 0.4, 0.3))
	for road: Dictionary in TrafficLayout.of(VILLAGE).roads:
		var line: PackedVector2Array = road["points"]
		for i in line.size() - 1:
			var way := (line[i + 1] - line[i]).normalized()
			var middle := (line[i] + line[i + 1]) * 0.5
			_slab(Vector2(float(road["width"]), line[i].distance_to(line[i + 1]) + 0.3), Transform3D(
					Basis(Vector3(-way.y, 0, way.x), Vector3.UP, Vector3(-way.x, 0, -way.y)), Vector3(middle.x, -0.012 + _posts * 1e-5, middle.y)),
					Color(0.3, 0.29, 0.28))
			_posts += 1


func _slab(size: Vector2, frame: Transform3D, colour: Color) -> void:
	var out := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = size
	var paint := StandardMaterial3D.new()
	paint.albedo_color = colour
	plane.material = paint
	out.mesh = plane
	out.transform = frame
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(out)


## The village's buildings, set as VillageBench sets them, without a planet.
func _add_village() -> void:
	var village := (load(VILLAGE) as PackedScene).instantiate()
	for piece: Node in village.get_children():
		if piece is SpawnBuilding:
			(piece as SpawnBuilding).build_on_ready = true
		ReplicaDress.prepare(piece, true)
	add_child(village)


func _process(delta: float) -> void:
	if _camera == null or _shuttle.vehicle == null or _args.has("--shots") or _args.has("--measure"):
		return
	_around += delta * Input.get_axis(&"ui_left", &"ui_right")
	if Input.is_action_just_pressed(&"ui_cancel"):
		get_tree().quit()
	_look(_view)


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_C:
		_view = (_view + 1) % 3


func _look(view: int) -> void:
	var truck := _shuttle.vehicle.transform
	match view:
		0:  # beside it
			_camera.position = truck.origin + truck.basis * Vector3(sin(_around) * 6.0, 2.2, -cos(_around) * 6.0)
			_camera.look_at(truck.origin + Vector3(0, 0.6, 0))
		1:  # from the edge of the road
			_camera.position = Vector3(-166, 2.0, -52)
			_camera.look_at(truck.origin + Vector3(0, 0.6, 0))
		2:
			_camera.position = Vector3(-167, 95, -20)
			_camera.look_at(Vector3(-167, 0, -45))


## [param n] frames drawn whatever the window shows. Returns how long each took (ms), and says if one was not drawn.
func _frames(n: int, gpu: PackedFloat32Array = PackedFloat32Array(), cpu: PackedFloat32Array = PackedFloat32Array()) -> PackedFloat32Array:
	RenderingServer.render_loop_enabled = false
	Engine.max_fps = 0  # the settings put the player's cap back
	var drawn := [0]
	var count := func() -> void: drawn[0] += 1
	RenderingServer.frame_post_draw.connect(count)
	var viewport := get_viewport().get_viewport_rid()
	var out := PackedFloat32Array()
	var before := Time.get_ticks_usec()
	for _i in n:
		await get_tree().process_frame
		RenderingServer.force_draw(false)
		var now := Time.get_ticks_usec()
		out.append((now - before) / 1000.0)
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport) + RenderingServer.get_frame_setup_time_cpu())
		before = now
	RenderingServer.frame_post_draw.disconnect(count)
	if drawn[0] < n:
		print("[TrafficBench] WARNING %d frames asked, %d drawn" % [n, drawn[0]])
	return out


func _by_hand() -> void:
	RenderingServer.render_loop_enabled = false
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


static func _median(values: PackedFloat32Array) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2]


func _figures(label: String) -> void:
	await _frames(60)
	var gpu := PackedFloat32Array()
	var cpu := PackedFloat32Array()
	var ms := await _frames(600, gpu, cpu)
	var over := 0
	for one in ms:
		over += int(one > 18.0)
	print("[TrafficBench] %-34s frame %5.2f ms, GPU %5.2f, render CPU %5.2f, worst %5.1f, over 18 ms: %d, draws %d" % [label, _median(ms),
			_median(gpu), _median(cpu), Array(ms).max(), over,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])


## Two parts, a minute each: --measure (the parked trucks) and --measure=moving.
func _measure() -> void:
	_by_hand()
	await _frames(240)
	if _args["--measure"] == "moving":
		await _measure_moving()
		return
	# Where most of the trucks stand: the west side of the garage.
	_camera.position = Vector3(-150, 2.5, -14)
	_camera.look_at(Vector3(-146, 0.5, 5))
	await _figures("no truck")
	await _figures("no truck (again)")
	_parking.show_trucks(SEED, VILLAGE, null, _places, _routes)
	var arriving := await _frames(400)
	print("[TrafficBench] arrival of the parked trucks: worst frame %.1f ms, of which their own code %.2f ms, %d trucks" % [
			Array(arriving).max(), _parking.worst_us / 1000.0, _parking.trucks().size()])
	await _figures("%d parked" % _parking.trucks().size())
	_parking.visible = false
	await _figures("parked, hidden")


func _measure_moving() -> void:
	add_child(_shuttle)
	_shuttle.setup(round_of(TrafficLayout.of(VILLAGE).roads), CrowdPlan.seed_of("bench-M0001"), CITIZEN)
	for _i in 100:
		await _frames(20)
		if _shuttle.has_driver():
			break
	await _frames(120)
	print("[TrafficBench] a round is %.0f s; driver %s" % [_shuttle.run.period_s, _shuttle.has_driver()])
	# The first pass draws the road for the first time and is not counted.
	await _follow("(first pass, not counted)")
	for turn in 2:
		_shuttle.visible = true
		await _follow("followed at 6 m, drawn")
		_shuttle.visible = false
		await _follow("the same way, not drawn")


## The camera beside the truck over the same 14 s of its round each time.
func _follow(label: String) -> void:
	var since := Time.get_ticks_msec()
	var from := _shuttle.run.period_s * 0.45
	_shuttle.clock = func() -> float: return from + (Time.get_ticks_msec() - since) / 1000.0
	var gpu := PackedFloat32Array()
	var cpu := PackedFloat32Array()
	var ms := PackedFloat32Array()
	var gaps := PackedFloat32Array()
	var off := PackedFloat32Array()
	var last := Vector3.INF
	var last_time := 0.0
	while Time.get_ticks_msec() - since < 14000:
		ms.append_array(await _frames(1, gpu, cpu))
		_look(0)
		var at := _shuttle.vehicle.position
		var time := _shuttle.shown_at
		var speed := float(_shuttle.run.at(time)["speed"])
		gaps.append(at.distance_to(_shuttle.body.position))
		if last.is_finite() and speed > 1.0 and time - last_time > 0.004:
			off.append(absf(at.distance_to(last) / (time - last_time) - speed))
		last = at
		last_time = time
	gaps.sort()
	off.sort()
	var over := 0
	var slow := PackedStringArray()
	var spent := 0.0
	for one in ms:
		spent += one
		over += int(one > 18.0)
		if one > 30.0:
			slow.append("%.0f ms at %.1f s" % [one, spent / 1000.0])
	if not slow.is_empty():
		print("[TrafficBench] slow frames: ", ", ".join(slow))
	var said := "[TrafficBench] %-28s frame %5.2f ms, GPU %5.2f, render CPU %5.2f, worst %5.1f, over 18 ms: %d of %d; " \
			+ "picture to body %.3f m (95 %%), %.3f at most; speed off the plan by %.2f m/s (95 %%)"
	print(said % [
			label, _median(ms), _median(gpu), _median(cpu), Array(ms).max(), over, ms.size(), gaps[int(gaps.size() * 0.95)], gaps[-1],
			off[int(off.size() * 0.95)] if not off.is_empty() else -1.0])


func _pictures(folder: String) -> void:
	_by_hand()
	var run := _shuttle.run
	var asked := [0.0]
	_shuttle.clock = func() -> float: return asked[0]
	for _i in 60:
		await _frames(10)
		if _shuttle.has_driver() and _parking.trucks().size() > 0:
			break
	print("[TrafficBench] driver dressed: %s, %d parked" % [_shuttle.has_driver(), _parking.trucks().size()])
	for shot: Array in [["west", Vector3(-152, 2.6, -13), Vector3(-146, 0.5, 5)], ["east", Vector3(-84, 2.2, -11), Vector3(-90, 0.6, 6)],
			["parking", Vector3(96, 2.6, -28), Vector3(92, 0.5, -10)], ["above", Vector3(-120, 45, -30), Vector3(-120, 0, 5)]]:
		_camera.position = shot[1]
		_camera.look_at(shot[2])
		await _frames(30)
		_save(folder, "parked_" + shot[0])
	_shoulder_to_shoulder()
	await _frames(30)
	_save(folder, "parked_against_real")
	for k in 6:
		asked[0] = run.period_s * (k + 0.6) / 7.0
		# Some frames to let the wheels and the dust follow a move and not a leap.
		for _i in 40:
			asked[0] += 1.0 / 60.0
			_around = 0.7 + k * 0.35
			_look(0)
			await _frames(1)
		_save(folder, "shuttle_%d" % k)
	_camera.position = _shuttle.vehicle.transform * Vector3(-1.7, 1.75, -2.6)
	_camera.look_at(_shuttle.vehicle.transform * Vector3(-0.4, 1.2, -0.6))
	await _frames(10)
	_save(folder, "driver")
	_look(2)
	await _frames(20)
	_save(folder, "shuttle_above")


## A real truck of the players beside a background one, both in the model's yellow: they must not be told apart.
func _shoulder_to_shoulder() -> void:
	var light := (load(BackgroundTruck.SCENE_PATH) as PackedScene).instantiate() as Node3D
	var real := (load(BackgroundTruck.TRUCK_PATH) as PackedScene).instantiate() as Node3D
	ReplicaDress.prepare(real, true)
	add_child(light)
	add_child(real)
	PropSerial.fill(light, TrafficLooks.serial_of(SEED, 1))
	PropSerial.fill(real, TrafficLooks.serial_of(SEED, 2))
	light.position = Vector3(-108, BackgroundTruck.data().clearance_m, -11)
	real.position = Vector3(-104.8, BackgroundTruck.data().clearance_m, -11)
	_camera.position = Vector3(-107.0, 2.0, -15.8)
	_camera.look_at(Vector3(-106.4, 0.7, -11))


func _save(folder: String, picture: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if get_viewport().use_hdr_2d:
		img.linear_to_srgb()
	img.save_png(folder.path_join(picture + ".png"))
