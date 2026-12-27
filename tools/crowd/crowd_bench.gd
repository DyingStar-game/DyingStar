extends Node3D
## Bench of the background crowd alone: a village's real places and streets, no server, no planet. Times a look of the
## crowd at a few hours of its day, and takes pictures when asked.
##
##   godot res://tools/crowd/crowd_bench.tscn -- [--count=900] [--hours=6.4,12,19.5,2] [--shots=/some/dir]
##   godot res://tools/crowd/crowd_bench.tscn -- --capacity[=900,2000,4000,8000,14900] [--people=24]
##
## --capacity: the frame rate of growing crowds, all out in the evening, seen from the middle of the street.

const VILLAGE := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const DAY_S := 90000.0

var _count := 900
var _hours := PackedFloat64Array([6.4, 12.0, 19.5, 2.0])
var _shots := ""
var _capacity := PackedFloat64Array()
var _people := PackedFloat64Array([24])


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--count="):
			_count = int(a.get_slice("=", 1))
		elif a.begins_with("--hours="):
			_hours = a.get_slice("=", 1).split_floats(",")
		elif a.begins_with("--shots="):
			_shots = a.get_slice("=", 1)
		elif a.begins_with("--people="):
			_people = a.get_slice("=", 1).split_floats(",")
		elif a.begins_with("--capacity"):
			_capacity = (a.get_slice("=", 1) if "=" in a else "900,2000,4000,8000,14900").split_floats(",")
	_run()


## A day a hair longer or shorter than DAY_S, so that the shared clock reads [param hour] now.
func _day_for(hour: float) -> float:
	var now := Globals.reference_time()
	return now / (floorf(now / DAY_S) + hour / 24.0)


func _run() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var snapshot := CrowdSnapshot.new()
	snapshot.identity_seed = "bench-M0001"
	snapshot.size = 14900
	snapshot.draw_cap = _count
	print("[CrowdBench] %d citizens, %d places, %d street nodes" % [_count, places.size(), routes.node_count()])
	if not _capacity.is_empty():
		await _measure(snapshot, places, routes)
		get_tree().quit()
		return
	for hour in _hours:
		snapshot.day_s = DAY_S
		var looks := 40
		var last := PackedVector3Array()
		var scene := {}
		var started := Time.get_ticks_usec()
		for k in looks:
			scene = CrowdScene.positions(snapshot, places, routes, hour + k * 0.25 / (DAY_S / 24.0), [], last)
			last = scene["pos"]
		var us := float(Time.get_ticks_usec() - started) / looks
		var out := 0
		for h: int in scene["hidden"]:
			out += 1 - h
		print("[CrowdBench] hour %5.2f: %6.0f us a look, %d out of doors" % [hour, us, out])
	if _shots == "" or DisplayServer.get_name() == "headless":
		get_tree().quit()
		return
	await _pictures(snapshot, places, routes)
	get_tree().quit()


func _measure(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes) -> void:
	_stage()
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var camera := Camera3D.new()
	add_child(camera)
	camera.make_current()
	var crowd := VillageCrowd.new()
	crowd.log_every_s = 0.0
	add_child(crowd)
	snapshot.day_s = _day_for(19.5)
	for people in _people:
		for count in _capacity:
			var village := CrowdSnapshot.new()
			village.identity_seed = snapshot.identity_seed
			village.size = int(count)
			village.draw_cap = int(count)
			village.day_s = snapshot.day_s
			crowd.show_crowd(village, places, routes, "bench", 600.0)
			crowd._far.most = int(count)
			crowd._near.pool_size = int(people)
			while not crowd._far.all_ready() or crowd._last.is_empty():
				await get_tree().process_frame
			var at := routes.node_at(routes.nearest_node(places[0]["pos"]), 1.7)
			camera.position = at
			camera.look_at(Vector3(0, 1.0, 0) if at.length() > 5.0 else at + Vector3(0, 0, -1))
			await get_tree().create_timer(3.0).timeout
			Engine.max_fps = 0  # the settings put the player's cap back
			var viewport := get_viewport().get_viewport_rid()
			RenderingServer.viewport_set_measure_render_time(viewport, true)
			var gpu := PackedFloat32Array()
			var cpu := PackedFloat32Array()
			var times := PackedFloat32Array()
			var main := PackedFloat32Array()
			var before := Time.get_ticks_usec()
			var started := before
			while Time.get_ticks_usec() - started < 3000000:
				await get_tree().process_frame
				var now := Time.get_ticks_usec()
				times.append((now - before) / 1000.0)
				main.append(crowd._last_cost_us)
				gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
				cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport))
				before = now
			times.sort()
			main.sort()
			gpu.sort()
			cpu.sort()
			RenderingServer.force_draw()  # a window under another is not drawn, and its figures are not this crowd's
			var drawn := 0
			for look in crowd._far._looks:
				if look.body != null:
					for by in look.bands:
						drawn += by.multimesh.visible_instance_count
			print("[CrowdBench] light bodies drawn: %d, crowd visible %s" % [drawn, crowd._far.is_visible_in_tree()])
			print("[CrowdBench] %5d citizens, %2d people (%d shown): %4.0f fps, 1%% worst %5.1f ms, GPU %4.1f ms, render CPU %4.1f ms, "
					+ "look %5.1f ms (worker), main %4.2f ms (worst %4.2f), cap %d, %.1f M triangles" % [
					int(count), int(people), crowd._near.shown_count(), 1000.0 * times.size() / 3000.0,
					times[int(times.size() * 0.99)], gpu[gpu.size() / 2], cpu[cpu.size() / 2], crowd._scene_cost_us / 1000.0,
					main[main.size() / 2] / 1000.0, main[-1] / 1000.0, Engine.max_fps,
					RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1e6])


func _pictures(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes) -> void:
	_stage()
	var camera := Camera3D.new()
	add_child(camera)
	camera.make_current()
	await _shoot(snapshot, places, routes, camera)


## A sky, a sun, a floor, and what the bodies are baked on.
func _stage() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.45, 0.55, 0.7)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.75, 0.8)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 30, 0)
	add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1200, 1200)
	var grey := StandardMaterial3D.new()
	grey.albedo_color = Color(0.4, 0.38, 0.36)
	plane.material = grey
	ground.mesh = plane
	add_child(ground)
	# The bank and the template skeleton the bodies are baked on, as the game's warm-up gets them.
	var template: Node = load("res://scenes/_universe/characters/humanoids/human_puppet.tscn").instantiate()
	add_child(template)
	(template as Node3D).position = Vector3(0, -50, 0)


func _shoot(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, camera: Camera3D) -> void:
	var crowd := VillageCrowd.new()
	crowd.log_every_s = 0.0
	add_child(crowd)
	for hour in _hours:
		snapshot.day_s = _day_for(hour)
		crowd.show_crowd(snapshot, places, routes, "bench", 600.0)
		var scene := CrowdScene.positions(snapshot, places, routes, hour, [], PackedVector3Array())
		var best := _busiest(scene)
		var views := { "close": Vector3(3.0, 2.0, 4.0), "street": Vector3(12.0, 6.0, 12.0) }
		var waited := 0.0
		while crowd._far.ready_count() < CrowdLooks.VARIANTS and waited < 90.0:
			await get_tree().create_timer(1.0).timeout
			waited += 1.0
		print("[CrowdBench] looks baked %d after %.0f s" % [crowd._far.ready_count(), waited])
		for view: String in views:
			camera.position = best + views[view]
			camera.look_at(best + Vector3(0, 1.0, 0))
			await get_tree().create_timer(4.0).timeout
			await _save("%s_%02d_%s" % ["crowd", int(hour), view])
		# The far bodies, seen close: no puppet for them.
		var keep := crowd._near.radius_m
		crowd._near.radius_m = 0.0
		crowd._near.keep_radius_m = 0.0
		camera.position = best + views["close"]
		camera.look_at(best + Vector3(0, 1.0, 0))
		await get_tree().create_timer(3.0).timeout
		await _save("crowd_%02d_far" % int(hour))
		crowd._near.radius_m = keep
		crowd._near.keep_radius_m = keep * 1.2
		print("[CrowdBench] fps %d, plan %d us (worker), main thread %d us " % [Engine.get_frames_per_second(),
				crowd._scene_cost_us, crowd._last_cost_us])


func _busiest(scene: Dictionary) -> Vector3:
	var pos: PackedVector3Array = scene["pos"]
	var hidden: PackedByteArray = scene["hidden"]
	var best := Vector3.ZERO
	var most := -1
	for i in pos.size():
		if hidden[i] != 0:
			continue
		var n := 0
		for j in pos.size():
			if hidden[j] == 0 and pos[i].distance_squared_to(pos[j]) < 64.0:
				n += 1
		if n > most:
			most = n
			best = pos[i]
	return best


func _save(picture: String) -> void:
	RenderingServer.force_draw()  # a window behind the others is not drawn (Wayland): frame_post_draw would never come
	var img := get_viewport().get_texture().get_image()
	if get_viewport().use_hdr_2d:
		img.linear_to_srgb()
	img.save_png(_shots.path_join(picture + ".png"))
