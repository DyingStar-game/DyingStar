extends Node
## Main-thread cost of a client's lava runtime during an eruption, without network: a real Tarsis III volcano
## is sampled, an authority catches the eruption up to --lava-at seconds, then a client runtime installs its
## checkpoint and is driven frame by frame on the same clock. Prints the per-frame cost of the runtime's
## _process and of its parts (texture packing, edge-smoke scan).
## --summary: the client as it is now, drawing the authority's summaries (LavaFlow): installed from the grid, a
## summary every LavaSummary.INTERVAL_MS, rebuilt on a worker (SummaryJob); prints both costs.
##
##   godot --headless --path . res://test/perf/lava_client_bench.tscn -- --lava-at=323 --fps=32 [--summary]

const Runtime = preload("res://scenes/planet/lava/lava_planet_runtime.gd")
const Builder = preload("res://scenes/planet/lava/lava_planet_patch.gd")
const Summary = preload("res://scenes/planet/lava/lava_summary.gd")
const START_S := 1800000000.0
const VOLCANO := "@-39.754773,25.066776"
var _clock := [0]


func _ready() -> void:
	_run.call_deferred()


func _arg(name: String, fallback: float) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return float(a.get_slice("=", 1))
	return fallback


func _run() -> void:
	var at_s := _arg("lava-at", 323.0)
	var fps := _arg("fps", 32.0)
	var frames := int(_arg("frames", 400.0))
	var data: PlanetData = SystemScenes.root_properties("res://scenes/systems/tarsis/tarsis_3.tscn").planet_data.duplicate(true)
	data.apply_chunk_manifest()
	data.connect_tile_service()
	data.warm_mountains()
	var volcano: VolcanoRelief.Volcano = null
	for ip in 12:
		for v: VolcanoRelief.Volcano in data.get_chunk_volcanoes(1, ip):
			if VolcanoFeatures.key_of(v) == VOLCANO or (volcano == null and v.activity == "active" and v.rc >= 24.0):
				volcano = v
	print("BENCH volcano ", VolcanoFeatures.key_of(volcano))
	var waited := Time.get_ticks_msec()
	while not Builder.terrain_ready(data, volcano) and Time.get_ticks_msec() - waited < 300000:
		await get_tree().create_timer(0.5).timeout  # the crater's tiles come from the tile service
	var packet := Builder.build(data, volcano)
	if packet.is_empty():
		print("BENCH FAIL crater not sampled (tiles missing after %d s)" % ((Time.get_ticks_msec() - waited) / 1000))
		get_tree().quit(1)
		return
	var description: Dictionary = packet.duplicate()
	description.key = "bench"
	description.planet = data.planet_name
	description.plan = Builder.eruption_plan({"start_unix": START_S, "length_s": 2400.0, "strength": 1.57}, packet)
	_clock[0] = int(START_S * 1000.0) + int(at_s * 1000.0)

	var authority: Node3D = Runtime.new()
	authority.setup(data, true)
	authority.catch_up_ticks = 200
	authority.clock_ms = func() -> int: return _clock[0]
	add_child(authority)
	if not authority.install_patch(description):
		print("BENCH FAIL authority install")
		get_tree().quit(1)
		return
	var started := Time.get_ticks_msec()
	while authority.patch_tick("bench") < authority.target_tick("bench"):
		await get_tree().process_frame
	print("BENCH authority at tick %d in %d ms" % [authority.patch_tick("bench"), Time.get_ticks_msec() - started])
	if "--summary" in OS.get_cmdline_user_args():
		await _bench_summary(data, description, authority, fps, frames)
		get_tree().quit(0)
		return
	authority.set_process(false)

	var camera := Camera3D.new()
	add_child(camera)
	camera.make_current()
	var client: Node3D = Runtime.new()
	client.setup(data, false)
	client.clock_ms = func() -> int: return _clock[0]
	client.set_process(false)
	add_child(client)
	var replica := description.duplicate()
	replica.checkpoint = authority.patch_checkpoint("bench")
	started = Time.get_ticks_usec()
	if not client.install_patch(replica):
		print("BENCH FAIL client install")
		get_tree().quit(1)
		return
	print("BENCH client install %.1f ms" % ((Time.get_ticks_usec() - started) / 1000.0))
	var entry: Dictionary = client.patches["bench"]
	print("BENCH wet %d active %d" % [entry.solver.wet_indices.size(), entry.solver.active_indices.size()])

	var totals := PackedFloat64Array()
	var publishes := PackedFloat64Array()
	var dt := 1.0 / fps
	var step_ms := 0.0
	for n in frames:
		step_ms += dt * 1000.0
		_clock[0] += int(step_ms)
		step_ms -= int(step_ms)
		var before: int = entry.surface.publications if entry.surface != null else 0
		var t0 := Time.get_ticks_usec()
		client._process(dt)
		totals.append((Time.get_ticks_usec() - t0) / 1000.0)
		if entry.surface != null and entry.surface.publications != before:
			publishes.append(client.last_visual_ms)
		await get_tree().process_frame
	_report("process/frame", totals)
	_report("publish (main)", publishes)

	# Parts, on the final state, repeated.
	var solver = entry.solver
	var scans := PackedFloat64Array()
	var applies := PackedFloat64Array()
	var packs := PackedFloat64Array()
	var uploads := PackedFloat64Array()
	var dirties := PackedFloat64Array()
	for n in 20:
		var t0 := Time.get_ticks_usec()
		var found: Array = entry.smoke.edges_of(solver)
		scans.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		entry.smoke.apply_edges(found)
		applies.append((Time.get_ticks_usec() - t0) / 1000.0)
		solver.refresh_views(true)
		dirties.append(solver.visual_dirty.size())
		t0 = Time.get_ticks_usec()
		entry.surface.prepare(solver, 0.1, true)
		packs.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		entry.surface.upload()
		uploads.append((Time.get_ticks_usec() - t0) / 1000.0)
	_report("smoke edges_of (worker)", scans)
	_report("smoke apply_edges (main)", applies)
	_report("surface.prepare all wet (worker)", packs)
	_report("surface.upload (main)", uploads)
	_report("dirty cells", dirties)
	get_tree().quit(0)


## The client drawing summaries: per-frame main-thread cost, and the worker's rebuild of one summary.
func _bench_summary(data: PlanetData, description: Dictionary, authority: Node3D, fps: float, frames: int) -> void:
	var camera := Camera3D.new()
	add_child(camera)
	camera.make_current()
	var client: Node3D = Runtime.new()
	client.setup(data, false)
	client.clock_ms = func() -> int: return _clock[0]
	client.set_process(false)
	add_child(client)
	var replica := description.duplicate()
	replica.erase("checkpoint")
	var started := Time.get_ticks_usec()
	if not client.install_summary(replica, Summary.encode_grid(authority.patches["bench"].solver)):
		print("BENCH FAIL client install_summary")
		return
	print("BENCH client install_summary %.1f ms" % ((Time.get_ticks_usec() - started) / 1000.0))
	var totals := PackedFloat64Array()
	var arrivals := PackedFloat64Array()
	var applied := -1
	var next_ask := 0
	var dt := 1.0 / fps
	for n in frames:
		_clock[0] += int(dt * 1000.0)
		if _clock[0] >= next_ask:
			next_ask = _clock[0] + Summary.INTERVAL_MS
			authority.request_summary("bench")
		var latest: Array = authority.latest_summary("bench")
		var fresh: bool = not latest.is_empty() and int(latest[0]) > applied
		var t0 := Time.get_ticks_usec()
		if fresh:
			applied = int(latest[0])
			client.apply_summary("bench", latest[1])
		client._process(dt)
		var spent := (Time.get_ticks_usec() - t0) / 1000.0
		totals.append(spent)
		if fresh:
			arrivals.append(spent)
		await get_tree().process_frame
	# A second flow appearing: what the first one paid once per session (scripts, shaders, C# assembly) aside.
	var second := replica.duplicate()
	second.key = "bench2"
	started = Time.get_ticks_usec()
	client.install_summary(second, Summary.encode_grid(authority.patches["bench"].solver))
	print("BENCH second flow install_summary %.1f ms" % ((Time.get_ticks_usec() - started) / 1000.0))
	client.apply_summary("bench2", authority.latest_summary("bench")[1])
	var second_frames := PackedFloat64Array()
	for n in 60:
		var t0 := Time.get_ticks_usec()
		client._process(dt)
		second_frames.append((Time.get_ticks_usec() - t0) / 1000.0)
		await get_tree().process_frame
	_report("second flow appearing, process/frame (main)", second_frames)
	print("BENCH second flow shown: %s" % str(client.patches["bench2"].surface != null))
	var entry: Dictionary = client.patches["bench"]
	print("BENCH wet %d, summary %d B" % [entry.solver.wet_indices.size(), (authority.latest_summary("bench")[1] as PackedByteArray).size()])
	_report("summary client process/frame (main)", totals)
	_report("summary client frame with a new summary (main)", arrivals)
	var rebuilds := PackedFloat64Array()
	for n in 10:
		var job := Runtime.SummaryJob.new()
		job.view = entry.solver
		job.bytes = authority.latest_summary("bench")[1]
		job.surface = entry.surface
		var t0 := Time.get_ticks_usec()
		job.run()
		rebuilds.append((Time.get_ticks_usec() - t0) / 1000.0)
	_report("summary rebuild + pack + edges (worker, every 3 s)", rebuilds)

	# Its parts, and what a flow's arrival costs the main thread.
	var bytes: PackedByteArray = authority.latest_summary("bench")[1]
	var view = entry.solver
	var parts := {"reconstruct": PackedFloat64Array(), "apply": PackedFloat64Array(), "prepare": PackedFloat64Array(),
		"edges_of": PackedFloat64Array(), "from_grid": PackedFloat64Array(), "detail_material x2": PackedFloat64Array(),
		"surface.configure": PackedFloat64Array(), "build_mesh": PackedFloat64Array()}
	var grid := Summary.encode_grid(authority.patches["bench"].solver)
	var surface_script: GDScript = load("res://scenes/planet/lava/viscous_lava_surface.gd")
	var lava_shader: Shader = load("res://assets/_universe/environment/terrain/viscous_lava.gdshader")
	var ground_shader: Shader = load("res://assets/_universe/environment/terrain/viscous_lava_ground.gdshader")
	for n in 10:
		var t0 := Time.get_ticks_usec()
		var fields: Dictionary = view.reconstruct(bytes)  # C# when the assembly is built (see "native" below)
		parts.reconstruct.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		view.apply(fields)
		parts.apply.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		entry.surface.prepare(view, 3.0, true)
		parts.prepare.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		Runtime.Smoke.edges_of(view)
		parts.edges_of.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		var fresh_view = Runtime.SummaryView.from_grid(grid)
		parts.from_grid.append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		var mat: ShaderMaterial = surface_script.detail_material(lava_shader)
		surface_script.detail_material(ground_shader)
		parts["detail_material x2"].append((Time.get_ticks_usec() - t0) / 1000.0)
		var surface = surface_script.new()
		t0 = Time.get_ticks_usec()
		surface.configure(fresh_view, mat)
		parts["surface.configure"].append((Time.get_ticks_usec() - t0) / 1000.0)
		t0 = Time.get_ticks_usec()
		surface._build_mesh(fresh_view)
		parts.build_mesh.append((Time.get_ticks_usec() - t0) / 1000.0)
	for label: String in parts:
		# apply, prepare and edges_of are the GDScript references: the C# twin does them in Rebuild (worker line).
		_report("part " + label + (" (GDScript)" if label in ["apply", "prepare", "edges_of"] else ""), parts[label])
	var gdscript := PackedFloat64Array()
	var reference := {}
	for n in 5:
		var t0 := Time.get_ticks_usec()
		reference = Summary.reconstruct(bytes, view.positions, view.bed)
		gdscript.append((Time.get_ticks_usec() - t0) / 1000.0)
	_report("part reconstruct GDScript reference", gdscript)
	var fields: Dictionary = view.reconstruct(bytes)
	var gap := 0.0
	var cells := 0
	for i in (fields.depth as PackedFloat64Array).size():
		var d := absf(float(fields.depth[i]) - float(reference.depth[i])) \
			+ absf(float(fields.temperature[i]) - float(reference.temperature[i]))
		gap = maxf(gap, d)
		cells += int(d > 1e-9)
	print("BENCH native %s, gap to the GDScript reference %s (%d cells over 1e-9)" % [
		"on" if view.native != null else "OFF", str(gap), cells])


func _report(label: String, values: PackedFloat64Array) -> void:
	if values.is_empty():
		print("BENCH %s: none" % label)
		return
	var sorted := values.duplicate()
	sorted.sort()
	var total := 0.0
	for v in values: total += v
	print("BENCH %s: n=%d mean=%.2f p50=%.2f p95=%.2f max=%.2f" % [label, values.size(), total / values.size(),
		sorted[sorted.size() / 2], sorted[int(sorted.size() * 0.95)], sorted[-1]])
