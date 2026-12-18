extends Node3D
## What one building costs the client's main thread as it arrives, split as client.gd pays it: the
## instantiate, entering the tree (where _ready builds its screens), and the next two frames (where the
## deferred work lands: CSG shapes are rebuilt there, in the `sync flush` of ClientPerf's hitch lines).
## The 2026-11-29 preprod log: town_hall 112 ms, garage 68 ms, teleporter 53 ms in one frame, with
## `sync flush` 80-100 ms and 167 CSGBox3D added in the garage's frame.
##   <godot> --headless --path . res://test/perf/building_spawn_bench.tscn [-- near] [rawcsg] [cold]
## `cold`: no warm-up instance, the FIRST instance timed alone (TRIALS 1) -- what a world entry pays for each
## building type the first time; run it windowed (no --headless) to count the render side (meshes uploaded,
## materials and their shaders made), which the headless dummy renderer skips.
## Results also in user://building_spawn_bench.txt. parking_lot (CSG only, no screen) reads the CSG cost
## alone. A probe of 57 overlapping CSGBox3D (2026-11-29, Xeon E5-2670): plain MeshInstance3D ~0 ms, CSG
## union 15 ms, with 14 of them subtracted 35 ms. Freeing the CSG nodes before entering the tree is no
## ablation: the buildings' scripts hold them and the run hangs.

const SCENES: Array[String] = [
	"res://scenes/_universe/structures/buildings/civic/town_hall.tscn",
	"res://scenes/_universe/structures/industrial/garage.tscn",
	"res://scenes/_universe/structures/buildings/teleporter/teleporter.tscn",
	"res://scenes/_universe/structures/missions/mission_kiosk.tscn",
	"res://scenes/_universe/structures/dispenser/component_dispenser.tscn",
	"res://scenes/_universe/structures/dispenser/food_dispenser.tscn",
	"res://scenes/_universe/structures/industrial/mines/changing_rooms.tscn",
	"res://scenes/_universe/structures/urban/streets/parking_lot.tscn",
]
const TRIALS := 3


func _ready() -> void:
	# Uncapped, the empty frames' own time measured and taken off: capped at 60 fps, the two frames waited
	# were ~30 ms of nothing, as much as a whole parking lot of CSG (the first run of this bench).
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	# A camera, as in the game: 1 km away, the building arriving far off (its screens wait for the camera,
	# Gui3D.defer_build); `near`: at the building, every screen built as it enters.
	var near := OS.get_cmdline_user_args().has("near")
	# `rawcsg`: the CSG blockouts worked out by Godot, not swapped for their baked meshes (CsgBake).
	var raw_csg := OS.get_cmdline_user_args().has("rawcsg")
	var cold := OS.get_cmdline_user_args().has("cold")
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(0.0, 2.0, 5.0 if near else 1000.0)
	camera.make_current()
	var empty := await _empty_frame_ms()
	var trials := 1 if cold else TRIALS
	var out := PackedStringArray([("building_spawn_bench, camera %s, CSG %s, %s (ms: instantiate / enter tree / next 2 "
		+ "frames less 2 empty ones of %.1f ms; median of %d)") % ["near" if near else "1 km away",
		"worked out" if raw_csg else "baked", "COLD first instance" if cold else "warm", empty, trials]])
	for path: String in SCENES:
		var scene := load(path) as PackedScene
		if scene == null:
			out.append("%s: not loaded" % path)
			continue
		if not cold:
			var warm := scene.instantiate()  # caches (meshes, materials, sub-scenes) warm before timing
			add_child(warm)
			await get_tree().process_frame
			warm.free()
		var steps: Array[PackedFloat64Array] = [PackedFloat64Array(), PackedFloat64Array(), PackedFloat64Array()]
		var census := ""
		for trial in trials:
			var t0 := Time.get_ticks_usec()
			var b := scene.instantiate()
			if not raw_csg:
				CsgBake.swap(b)  # as NetworkAgent does
			ReplicaDress.prepare(b)
			var t1 := Time.get_ticks_usec()
			add_child(b)
			var t2 := Time.get_ticks_usec()
			await get_tree().process_frame
			await get_tree().process_frame
			var t3 := Time.get_ticks_usec()
			steps[0].append((t1 - t0) / 1000.0)
			steps[1].append((t2 - t1) / 1000.0)
			steps[2].append((t3 - t2) / 1000.0 - 2.0 * empty)
			if census == "":
				census = _census(b)
			b.free()
		out.append("%-32s %7.1f %7.1f %7.1f | %s" % [path.get_file(), _median(steps[0]), _median(steps[1]),
			_median(steps[2]), census])
	var text := "\n".join(out)
	print(text)
	var f := FileAccess.open("user://building_spawn_bench.txt", FileAccess.WRITE)
	if f != null:
		f.store_string(text + "\n")
	get_tree().quit()


func _empty_frame_ms() -> float:
	for _f in 5:
		await get_tree().process_frame
	var times := PackedFloat64Array()
	for _f in 21:
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		times.append((Time.get_ticks_usec() - t0) / 1000.0)
	return _median(times)


static func _census(root: Node) -> String:
	var counts := {"nodes": 0, "Control": 0, "CSGShape3D": 0, "SubViewport": 0, "CollisionShape3D": 0}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		counts["nodes"] += 1
		for cls: String in ["Control", "CSGShape3D", "SubViewport", "CollisionShape3D"]:
			if n.is_class(cls):
				counts[cls] += 1
		stack.append_array(n.get_children())
	return " ".join(counts.keys().map(func(k: String) -> String: return "%s=%d" % [k, counts[k]]))


static func _median(values: PackedFloat64Array) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2] if not sorted.is_empty() else 0.0
