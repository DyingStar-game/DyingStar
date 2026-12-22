extends Node3D
## Arriving at the bottom of a village mine: its fallen blocks come a few a frame, as the network brings them, some of
## them cut pieces that replay their cuts. The counts of the prod session of 2026-12-22: 13 layers broken, 429 rocks,
## 118 of them cut. Run WITH a display:
##   godot --path . res://test/perf/mine_rocks_bench.tscn -- [csg] [rocks=429] [cut=118] [perframe=4]
##       [shot=/tmp/rocks.png]
## csg: the cut pieces carved by CSG on the main thread, as before RockCarve. shot: a picture of them at the end.
## Prints `PROBE ...`: how long until the last rock has its shape, the frames meanwhile, then the frames at rest.

const SCENE := preload("res://scenes/_universe/structures/industrial/mines/shaft/mine_rock.tscn")
const LAYERS := 13
const WARMUP := 60
const REST := 180
const LONGEST_S := 40.0

var _data: Array[Dictionary] = []
var _rocks: Array[MineRock] = []
var _per_frame := 4
var _csg := false
var _shot := ""
var _cut_count := 0
var _frame := 0
var _last := 0
var _started := 0
var _arrival: Array[float] = []
var _rest: Array[float] = []
var _arrival_ms := 0.0


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var wanted := 429
	_cut_count = 118
	for arg in OS.get_cmdline_user_args():
		if arg == "csg":
			_csg = true
		elif arg.begins_with("rocks="):
			wanted = int(arg.trim_prefix("rocks="))
		elif arg.begins_with("cut="):
			_cut_count = int(arg.trim_prefix("cut="))
		elif arg.begins_with("perframe="):
			_per_frame = int(arg.trim_prefix("perframe="))
		elif arg.begins_with("shot="):
			_shot = arg.trim_prefix("shot=")
	var camera := Camera3D.new()
	add_child(camera)
	var near := wanted <= 13
	camera.look_at_from_position(Vector3(0, 2.5, 5) if near else Vector3(0, 6, 16), Vector3(0, 0.6, 0) if near else Vector3(0, 1, -6))
	var lamp := OmniLight3D.new()
	lamp.position = Vector3(0, 7, 2)
	lamp.omni_range = 40.0
	lamp.light_energy = 60.0 if _shot != "" else 1.0
	add_child(lamp)
	seed(20261222)
	_prepare(wanted)
	if _csg:
		RockCarve._carver = [null]


## What the network would send for each rock.
func _prepare(wanted: int) -> void:
	var mine := MineSite.new()
	mine.uuid = "bench"
	mine.seed = 4242
	mine._layout = MineLayout.generate(mine.seed, mine.layout_settings(), MineLayout.STYLE_STRAIGHT)
	var limits := {}
	for gallery: Dictionary in mine._layout.galleries:
		limits[str(gallery.id)] = float(gallery.initial_m) + 40.0
	mine.gallery_max_m = limits
	mine._dug = MineLayout.dug(mine._layout, mine.faces, mine.gallery_max_m)
	var maker := RockMining.new()
	var blocks: Array = []
	for step in LAYERS:
		var from := float(mine._dug[0]) + step * mine.layer_m
		var ref := MineFracture.layer_ref(mine, 0, step, from, from + mine.layer_m)
		for block: Dictionary in MineFracture.build(MineFracture.plan_from(mine._layout, ref, 0.0)):
			if not MineFracture.is_dust(block):
				var mine_block := ref.duplicate(true)
				mine_block["index"] = int(block.index)
				blocks.append([mine_block, block])
	for i in wanted:
		var picked: Array = blocks[i % blocks.size()]
		var cuts := _history(maker, picked[1]) if i < _cut_count else []
		_data.append({"uuid": "rock-%d" % i, "mine_block": picked[0], "fractures": cuts, "mineral_id": "gold",
				"ore_seed": "seed-%d" % (i % blocks.size())})
	_data.shuffle()
	maker.free()
	mine.free()
	print("PROBE prepared: %d blocks, %d rocks, %d cut" % [blocks.size(), _data.size(), _cut_count])


## One to four cuts, each across what the last one left.
func _history(maker: RockMining, block: Dictionary) -> Array:
	var cuts: Array = []
	var box := MineFracture.rock_mesh(block).get_aabb()
	RockCarve.usable()
	for seq in 1 + randi() % 4:
		var plane := maker._compute_fracture_plane(box)
		plane.merge({"fractured": true, "keep_side": 1 + randi() % 2, "seq": seq}, true)
		cuts.append(plane)
		var piece := RockCarve._carve(RockCarve._carver[0], MineFracture.rock_arrays(block), RockCarve._planes(cuts))
		if piece.is_empty():
			cuts.pop_back()
			break
		box = (piece.mesh as Mesh).get_aabb()
	return cuts


func _process(_delta: float) -> void:
	_frame += 1
	var now := Time.get_ticks_usec()
	var spent := (now - _last) / 1000.0
	_last = now
	if _frame <= WARMUP:
		_started = now
		return
	if _arrival_ms == 0.0:
		_arrival.append(spent)
		for i in _per_frame:
			if not _data.is_empty():
				_spawn(_data.pop_back())
		var late := (now - _started) / 1.0e6 > LONGEST_S
		if late or (_data.is_empty() and _rocks.all(_is_shaped)):
			_arrival_ms = (now - _started) / 1000.0
			if late:
				print("PROBE gave up waiting: %d rocks without their shape" % _rocks.filter(
						func(rock: MineRock) -> bool: return not _is_shaped(rock)).size())
		return
	_rest.append(spent)
	if _rest.size() >= REST:
		_report()
		if _shot != "":
			get_viewport().get_texture().get_image().save_png(_shot)
		get_tree().quit()


func _spawn(data: Dictionary) -> void:
	var rock: MineRock = SCENE.instantiate()
	rock.uuid = data.uuid
	rock.freeze = true
	var i := _rocks.size()
	rock.position = Vector3((i % 13 - 6) * 1.8, 0.8 + float(i / 169) * 1.6, -float(i / 13 % 13) * 1.8)
	add_child(rock)
	rock.apply_prop_data(data)
	_rocks.append(rock)


func _is_shaped(rock: MineRock) -> bool:
	return rock._shaped and not rock._apply_cuts_running \
			and (not rock._has_pending_cuts() or rock._applied_cut_signature != "")


func _report() -> void:
	_arrival.sort()
	_rest.sort()
	var over := _arrival.filter(func(ms: float) -> bool: return ms > 33.3).size()
	var by_csg := _rocks.filter(func(rock: MineRock) -> bool: return rock._mesh_node() is CSGMesh3D).size()
	print(("PROBE %s: arrival %.2f s, %.0f fps, median %.1f ms, p95 %.1f, worst %.1f, %d frames over 33 ms | "
			+ "rest median %.2f ms | draws %d, %d by CSG") % [
			"csg" if _csg else "native", _arrival_ms / 1000.0, _arrival.size() / (_arrival_ms / 1000.0),
			_arrival[_arrival.size() / 2], _arrival[int(_arrival.size() * 0.95)], _arrival[-1], over,
			_rest[_rest.size() / 2], int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), by_csg])
