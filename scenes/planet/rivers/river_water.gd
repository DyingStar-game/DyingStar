extends Node3D
## The rivers' water as it is drawn: one mesh a stretch between two nodes of the net (RiverNetNative.Water, made on worker threads),
## finer the nearer, all in one material (river_water.gdshader) that the simulation round the eye feeds (RiverFlow). PlanetTerrain hangs
## it under the planet's frame and calls follow every frame. Client side.

const FLOW := preload("res://scenes/planet/rivers/river_flow.gd")
const CLIFFS := preload("res://scenes/planet/rivers/river_cliffs.gd")
const SHADER := "res://scenes/planet/rivers/river_water.gdshader"
## Where the river falls (RiverNetNative.Falls): the sheets of falling water and the mist at their feet, on the stretches up to this
## fineness.
const FALL := "res://scenes/planet/rivers/river_fall.gdshader"
const MIST := "res://scenes/planet/rivers/river_mist.gdshader"
const FALLS_LOD := 2
## The rock they fall from (RiverFallShape), up to that fineness: metres between two of its points.
const CRAG := "res://scenes/planet/rivers/river_crag.gdshader"
const CRAG_PITCH_M: Array[float] = [0.5, 1.6]
## What grows on its ledges in a forest that is always wet (RiverNetNative.Ledges: the kinds in this order), drawn this far (m).
const CRAG_PLANTS := "res://assets/planets/tarsis_4/environment/%s.glb"
const CRAG_KINDS: Array[String] = ["jungle/feuilles_2", "jungle/feuilles_3", "jungle/feuilles_0", "jungle/feuilles_1",
		"jungle/heliconia_1", "jungle/fougere_1", "jungle/fougere_2", "jungle/arbrisseau_1",
		"jungle/tapis_0", "jungle/tapis_1", "jungle/tapis_2", "coast/beach_creeper_1", "coast/beach_creeper_2", "coast/beach_creeper_3"]
const CRAG_VIEW_M := 160.0
## The sun's beams in a cave behind a fall: how many, each in so many pieces, and from how far they are drawn (m).
const SHAFT := "res://scenes/planet/rivers/river_shaft.gdshader"
const SHAFTS := 64
const SHAFT_CUTS := 6
## What sunlit land sends to falling water that stands in the shade: a share of the sun's light.
const SUNLIT_LAND := 0.16
const SHAFTS_SEEN_M := 160.0
## The rock of the caves behind them.
const GROTTO := "res://scenes/planet/cave/libraries/cave_rock_river.tres"
const FOLIAGE := "res://scenes/planet/nova/foliage/foliage_field.gd"
## How green the rock is by the land round it; bare elsewhere.
const CRAG_GREEN := {"forest-tropical_forest": 1.0, "forest-temperate_forest": 0.75, "forest-boreal_forest": 0.6,
		"meadow_steppe-meadow": 0.5, "meadow_steppe-savanna": 0.3}
## The mouths handed to the river's water and the sea's (river_plume.gdshaderinc: RIVER_MOUTHS), looked for so far from the eye (m).
const MOUTHS := 6
const MOUTHS_M := 40000.0
## The silt of a stream and of a great river (river_water.gdshader: river_silt), and the half widths (m) it goes from one to the other
## between.
const SILT := Vector2(0.10, 0.85)
const SILT_M := Vector2(8.0, 160.0)
## Their clock turns over after so long (river_spray.gdshaderinc: SPRAY_WRAP_S).
const SPRAY_WRAP_S := 600.0
## Which stretches are drawn: [within (m), at least so wide a side (m)]. A river is asked for before it is a pixel wide.
const RINGS: Array[Vector2] = [Vector2(22000.0, 0.0), Vector2(90000.0, 26.0), Vector2(380000.0, 130.0)]
## The net is looked over again when the eye has moved by this share of its height over the ground (at least LOOK_M), or after LOOK_S.
const LOOK_M := 60.0
const LOOK_SHARE := 0.12
const LOOK_S := 2.0
## The quads of the finest meshes: half width / 18, between these (m); drawn nearer than FINE_M.
const QUAD_M := Vector2(1.0, 8.0)
const FINE_M := 260.0
## A coarser mesh from so many half widths on (every step of the net, one in 3, one in 8).
const COARSE: Array[float] = [260.0, 1100.0]
## The banks on the ground (river_banks.gdshaderinc): texels a side of the two windows round the eye, metres a texel, and how far the eye
## goes from their middle before each is made again (m).
const BANK_TEXELS := 768
const BANK_CELL_M: Array[float] = [3.0, 24.0]
const BANK_MOVE_M: Array[float] = [380.0, 1500.0]
const BANK_FAR_M := 200.0
## Within so far of a marsh (m) the fine window has smaller texels (m), for channels a few strides wide, and follows the eye more closely
## (m).
const MARSH_NEAR_M := 420.0
const MARSH_CELL_M := 0.75
const MARSH_MOVE_M := 80.0
## Higher than this over the ground (m) the banks are not drawn anew.
const BANK_CEILING_M := 12000.0
## The heights' tiles under the wide window are asked for at points so far apart (m), less than a tile's side.
const SEA_TILES_M := 1000.0
## The great stones of the bed (NovaScatter puts their blocks in this group) turn the current, so near the eye (m), counted again after
## STONES_S.
const STONES := &"river_stones"
const STONES_M := 300.0
const STONES_S := 0.7
## The field of the plants, if the ground here has any (FoliageField.FIELD_META, on the chunks' parent).
const PLANTS := &"nova_foliage_field"
const TILES := "res://assets/planets/tarsis_4/rivers/%s.png"
## The mountains' rock scans, on the cliffs the rivers fall from.
const ROCK := "res://assets/_universe/environment/terrain/dm_rock_scans.png"
## Stretches made at once.
const JOBS := 3
## What the river's water takes from the sea's material, every frame.
const FROM_SEA: Array[StringName] = [&"sea_sky_blur", &"sea_sky_lut", &"sea_sky_lut_range", &"sea_sky_lut_origin", &"sea_sky_lut_up",
		&"sea_sky_lut_sun", &"absorption_per_m", &"backscatter_per_m", &"shore_shallow"]

var data: PlanetData
## What holds the ground's chunks (PlanetTerrain): the field of the plants hangs from it.
var chunks: Node3D = null
var flow: RefCounted
var material: ShaderMaterial
var fall: ShaderMaterial
var mist: ShaderMaterial
var crag: ShaderMaterial
var shaft: ShaderMaterial
## The caves open behind the falls (PlanetData.stargrot_cut_sites), as the rock was last cut for them.
var _caves: Array = []
var _grotto: Array[ShaderMaterial] = []
var _shafts: MeshInstance3D = null
## The last answer to « how far over the water is the eye » (m).
var over_m := INF
## What the last follow took of the frame (µs).
var took_us := 0

var _shown: Dictionary = {}    # stretch -> {node, lod, center}
var _wanted: Dictionary = {}   # stretch -> [distance, half width, centre]
var _making: Dictionary = {}   # stretch -> [task, out, lod, centre]
var _lods: Dictionary = {}     # stretch -> the fineness of the mesh shown
var _due: Array = []           # [rank, stretch, lod, centre, half width], the first to make last
var _look := -1
var _look_out: Array = []
var _looked_at := Vector3.ZERO
var _looked_s := -INF
var _celestial := false
var _falls := 0                # the stretches shown that fall
var _mouths := PackedFloat64Array()  # RiverNetNative.Mouths
var _mouths_told := -1
## The banks' windows on the ground: the task and its answer; the wide one in use {dir, e1, e2, zero, wide, open}; the fine one's middle.
var _bank := -1
var _bank_out := {}
var _window := {}
var _fine_dir := Vector3.ZERO
var _fine_cell := BANK_CELL_M[0]
## The maps' textures (fine, wide, what the forest opens over) and the layer of each window's that is shown. Two layers: the next map goes
## into the other one, and only its number is told; a new texture would have every chunk and every plant drawn with it laid out anew.
var _maps: Array[Texture2DArray] = []
var _layer := [0, 0]
var _stones_s := 0.0


func setup(planet: PlanetData) -> void:
	data = planet
	material = ShaderMaterial.new()
	material.shader = load(SHADER)
	material.render_priority = -98
	AtmosphereRenderer.share_aerial(material)
	var noise := NoiseTexture2D.new()
	noise.noise = FastNoiseLite.new()
	(noise.noise as FastNoiseLite).noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	(noise.noise as FastNoiseLite).frequency = 0.02
	(noise.noise as FastNoiseLite).fractal_octaves = 4
	noise.seamless = true
	noise.generate_mipmaps = true
	fall = _spray(FALL, -97, noise)
	mist = _spray(MIST, -96, noise)
	crag = ShaderMaterial.new()
	crag.shader = load(CRAG)
	crag.set_shader_parameter(&"spray_noise", noise)
	if ResourceLoader.exists(ROCK):
		crag.set_shader_parameter(&"river_rock", load(ROCK))
	shaft = ShaderMaterial.new()
	shaft.shader = load(SHAFT)
	shaft.render_priority = -95
	shaft.set_shader_parameter(&"spray_noise", noise)
	flow = FLOW.new()
	flow.data = data
	var ground := _ground()
	if ground != null:
		if ResourceLoader.exists(ROCK):
			ground.set_shader_parameter("river_rock", load(ROCK))
		for n: String in ["river_cobble_c", "river_cobble_n", "river_silt_c", "river_silt_n"]:
			if ResourceLoader.exists(TILES % n):
				ground.set_shader_parameter(n, load(TILES % n))


func _spray(shader: String, priority: int, noise: Texture2D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(shader)
	m.render_priority = priority
	m.set_shader_parameter(&"spray_noise", noise)
	AtmosphereRenderer.share_aerial(m)
	return m


func _ground() -> ShaderMaterial:
	return data.nova_relief.material if data.nova_relief != null else null


## [param eye] in the planet's frame, [param time] the sea's clock, [param wind] its way (planet frame) and [param wind_mps] its speed.
func follow(eye: Vector3, time: float, wind: Vector3, wind_mps: float, celestial: bool, sea: ShaderMaterial,
		far_sea: ShaderMaterial) -> void:
	if celestial != _celestial:
		_celestial = celestial
		visible = not celestial
	if celestial or eye.length() < 1.0:
		return
	var began := Time.get_ticks_usec()
	material.set_shader_parameter(&"sea_time", time)
	var w := global_basis * wind if wind != Vector3.ZERO else global_basis.x
	material.set_shader_parameter(&"sea_wind", Vector4(w.x, w.y, w.z, wind_mps))
	if _falls > 0:
		var clock := fposmod(time, SPRAY_WRAP_S)
		fall.set_shader_parameter(&"spray_time", clock)
		mist.set_shader_parameter(&"spray_time", clock)
		crag.set_shader_parameter(&"spray_time", clock)
		_light_caves(eye, clock)
		var high := (global_basis * eye).normalized().dot(get_parent()._star_dir_world as Vector3)
		for m: ShaderMaterial in [fall, mist]:
			m.set_shader_parameter(&"spray_bounce", SUNLIT_LAND * smoothstep(-0.05, 0.35, high))
		mist.set_shader_parameter(&"mist_wind", wind * wind_mps)
	if sea != null:
		for n in FROM_SEA:
			var v: Variant = sea.get_shader_parameter(n)
			if v != null:
				_tell(n, v)
		var waves: Variant = sea.get_shader_parameter(&"sea_wave_hs")
		_tell(&"river_sea_waves", 0.7 * float(waves) if waves != null else 0.5)
	if data.stargrot_cut_sites.size() != _caves.size():
		_cut_mouths()
	_look_over(eye)
	_make()
	_tell_mouths(eye, [material, sea, far_sea])
	var at: PackedFloat64Array = data._river_native.At(eye.normalized())
	# Seen from the bank, the water is as near as its edge.
	over_m = Vector2(eye.length() - data.radius - at[2], maxf(at[0], 0.0)).length() if not at.is_empty() else INF
	_stones_s -= get_process_delta_time()
	if _stones_s <= 0.0 and flow.available():
		_stones_s = STONES_S
		_gather_stones(eye)
	flow.follow(eye, over_m, get_process_delta_time())
	_hand_over()
	_lay_banks(eye)
	_open_forest(eye)
	took_us = Time.get_ticks_usec() - began


## Sets a parameter of the water's material if it has changed. A texture set again, even the same one, makes the renderer build the
## material's bindings anew and then lay out every stretch drawn with it: 4 ms a frame with 300 of them.
func _tell(param: StringName, value: Variant) -> void:
	if material.get_shader_parameter(param) != value:
		material.set_shader_parameter(param, value)


## Where the rivers come to the sea near the eye, to every water that shows there: each frame, as the eye moves.
func _tell_mouths(eye: Vector3, to: Array) -> void:
	@warning_ignore("integer_division")
	var n := mini(_mouths.size() / 7, MOUTHS)
	if n == 0 and _mouths_told == 0:
		return
	var at := PackedVector4Array()
	var way := PackedVector4Array()
	at.resize(MOUTHS)
	way.resize(MOUTHS)
	for i in n:
		var q := 7 * i
		var p := global_basis * (Vector3(_mouths[q], _mouths[q + 1], _mouths[q + 2]) - eye)
		var d := global_basis * Vector3(_mouths[q + 3], _mouths[q + 4], _mouths[q + 5])
		var hw := _mouths[q + 6]
		at[i] = Vector4(p.x, p.y, p.z, hw)
		way[i] = Vector4(d.x, d.y, d.z, lerpf(SILT.x, SILT.y, smoothstep(SILT_M.x, SILT_M.y, hw)))
	for m: ShaderMaterial in to:
		if m != null:
			m.set_shader_parameter(&"river_mouth", at)
			m.set_shader_parameter(&"river_mouth_way", way)
			if n != _mouths_told:
				m.set_shader_parameter(&"river_mouths", n)
	_mouths_told = n


func _gather_stones(eye: Vector3) -> void:
	var out := PackedFloat64Array()
	if over_m < STONES_M:
		for block: Node in get_tree().get_nodes_in_group(STONES):
			var all: PackedFloat64Array = block.get_meta(STONES)
			for q in range(0, all.size(), 5):
				if absf(all[q] - eye.x) < STONES_M and absf(all[q + 1] - eye.y) < STONES_M and absf(all[q + 2] - eye.z) < STONES_M:
					out.append_array(all.slice(q, q + 5))
	flow.stones = out


func _exit_tree() -> void:
	if _look >= 0:
		PerfTasks.wait(_look, "river_water")
		_look = -1
	if _bank >= 0:
		PerfTasks.wait(_bank, "river_water")
		_bank = -1
	for m: Array in _making.values():
		PerfTasks.wait(m[0], "river_water")
	_making.clear()


func _hand_over() -> void:
	var on := false
	for k in 2:
		var ready: bool = flow.available() and flow.ready(k)
		var c: Vector2 = flow.centre_m(k) if ready else Vector2.ZERO
		_tell(&"river_at0" if k == 0 else &"river_at1", Vector3(c.x, c.y, flow.planes[k].span()) if ready else Vector3.ZERO)
		if ready:
			on = true
			_tell(&"river_flow0" if k == 0 else &"river_flow1", flow.texture(k))
	if on:
		_tell(&"river_e1", flow.e1)
		_tell(&"river_e2", flow.e2)
		var from: Vector3 = flow.origin()
		for s: Dictionary in _shown.values():
			if s.from != from:
				s.from = from
				(s.node as MeshInstance3D).set_instance_shader_parameter(&"river_off", s.center - from)


## The banks and the beds on the ground: two maps round the eye, made on a worker. The wide one, and the axes both lie along, follow the
## eye from afar; the fine one is made again within them.
func _lay_banks(eye: Vector3) -> void:
	var ground := _ground()
	if ground == null:
		return
	if _bank >= 0:
		if not WorkerThreadPool.is_task_completed(_bank):
			return
		PerfTasks.wait(_bank, "river_water")
		_bank = -1
		if ground.get_shader_parameter("river_bank0") != _maps[0]:
			ground.set_shader_parameter("river_bank0", _maps[0])
			ground.set_shader_parameter("river_bank1", _maps[1])
		_layer[0] = 1 - _layer[0]
		if _bank_out.has("open"):
			_layer[1] = 1 - _layer[1]
			_window = _bank_out
			ground.set_shader_parameter("river_bank_at1", _wrapped(_window.dir, BANK_CELL_M[1]))
			ground.set_shader_parameter("river_bank_mid", _window.dir * data.radius)
			ground.set_shader_parameter("river_bank_e1", _window.e1)
			ground.set_shader_parameter("river_bank_e2", _window.e2)
		_fine_dir = _bank_out.fine_dir
		_fine_cell = _bank_out.fine_cell
		var off: Vector3 = (_fine_dir - _window.dir) * data.radius
		ground.set_shader_parameter("river_bank_layer", Vector2(_layer[0], _layer[1]))
		ground.set_shader_parameter("river_bank_at0", _wrapped(_fine_dir, _fine_cell))
		ground.set_shader_parameter("river_bank_zero", Vector3(_window.zero, off.dot(_window.e1), off.dot(_window.e2)))
	if eye.length() - data.radius > BANK_CEILING_M:
		return
	var dir := eye.normalized()
	var wide: bool = _window.is_empty() or dir.distance_to(_window.dir) * data.radius > BANK_MOVE_M[1]
	var cell := MARSH_CELL_M if bool(data._river_native.Channels(dir, MARSH_NEAR_M)) else BANK_CELL_M[0]
	if not wide and cell == _fine_cell \
			and dir.distance_to(_fine_dir) * data.radius < (MARSH_MOVE_M if cell == MARSH_CELL_M else BANK_MOVE_M[0]):
		return
	_bank_out = {} if wide else {"dir": _window.dir, "e1": _window.e1, "e2": _window.e2, "zero": _window.zero}
	_bank_out.fine_cell = cell
	_bank = PerfTasks.add_task("river_water", _banks.bind(_bank_out, dir, wide, [1 - _layer[0], 1 - _layer[1]]), false, "river banks")


## The middle of a window as the ground's shader has its places (wrapped every 8192 m), and its side (m), of texels of [param cell] metres.
func _wrapped(dir: Vector3, cell: float) -> Vector4:
	var mid := dir * data.radius
	return Vector4(fposmod(mid.x, 8192.0), fposmod(mid.y, 8192.0), fposmod(mid.z, 8192.0), BANK_TEXELS * cell)


## The forest seen from afar is drawn by pieces a hundred metres wide: they open where the wide map has water, a river's or the sea's.
func _open_forest(eye: Vector3) -> void:
	var field: Variant = chunks.get_meta(PLANTS) if is_instance_valid(chunks) and chunks.has_meta(PLANTS) else null
	if _window.is_empty() or not is_instance_valid(field):
		return
	var from: Vector3 = eye - _window.dir * data.radius
	field.open_rivers({&"river_open": _maps[2], &"river_open_layer": float(_layer[1]),
			&"river_open_at": Vector3(from.dot(_window.e1), from.dot(_window.e2),
			BANK_TEXELS * BANK_CELL_M[1]), &"river_open_e1": global_basis * _window.e1, &"river_open_e2": global_basis * _window.e2})


## A worker's: the fine window round [param dir], and with [param wide] the wide one, its axes and what the forest opens over; into the
## layers
## [param into] of the maps, that nothing shows.
func _banks(out: Dictionary, dir: Vector3, wide: bool, into: Array) -> void:
	if _maps.is_empty():
		for format: Image.Format in [Image.FORMAT_RGBAF, Image.FORMAT_RGBAF, Image.FORMAT_RF]:
			var map := Texture2DArray.new()
			var none := Image.create_empty(BANK_TEXELS, BANK_TEXELS, false, format)
			map.create_from_images([none, none])
			_maps.append(map)
	if wide:
		out.dir = dir
		out.e1 = (Vector3.UP.cross(dir) if absf(dir.y) < 0.99 else Vector3.RIGHT.cross(dir)).normalized()
		out.e2 = dir.cross(out.e1)
		var at: PackedFloat64Array = data._river_native.At(dir)
		out.zero = at[2] if not at.is_empty() else 0.0
		var map := _bank_map(out, dir, BANK_CELL_M[1])
		_fill(1, map, into[1])
		_fill(2, data._river_native.OpenMap(map, _sea_frame(out), dir, out.e1, out.e2, BANK_CELL_M[1], BANK_TEXELS, data.export_nside), into[1])
		out.open = true
	out.fine_dir = dir
	_fill(0, _bank_map(out, dir, out.fine_cell), into[0])


func _bank_map(out: Dictionary, dir: Vector3, cell: float) -> PackedByteArray:
	return data._river_native.BankMap(dir, out.e1, out.e2, cell, BANK_TEXELS, BANK_FAR_M, out.zero, 3)


## Sent to the graphics card from the worker too: up to nine megabytes.
func _fill(k: int, map: PackedByteArray, layer: int) -> void:
	_maps[k].update_layer(Image.create_from_data(BANK_TEXELS, BANK_TEXELS, false, _maps[k].get_format(), map), layer)


## What answers for the distance to the sea over the wide window (TileFrameNative.ShoreDistance), holding the tiles of heights there: they
## come in through the planet's own reading. Null on a body whose shores have no profile.
func _sea_frame(out: Dictionary) -> RefCounted:
	if not data.shore_on():
		return null
	var frame := data.make_tile_frame()
	if frame.native == null:
		return null
	var half := BANK_TEXELS * BANK_CELL_M[1] * 0.5 + SEA_TILES_M
	var n := ceili(2.0 * half / SEA_TILES_M)
	for j in n + 1:
		for i in n + 1:
			var at: Vector3 = out.dir + (out.e1 * (i * SEA_TILES_M - half) + out.e2 * (j * SEA_TILES_M - half)) / data.radius
			data._base_height_for_direction(at.normalized(), -1, -1, Vector2i(-1, -1), null, data.export_nside, frame)
	return frame.native


# ------------------------------------------------------------------ which stretches

func _look_over(eye: Vector3) -> void:
	if _look >= 0:
		if not WorkerThreadPool.is_task_completed(_look):
			return
		PerfTasks.wait(_look, "river_water")
		_look = -1
		_wanted = _look_out[0]
		_due = _look_out[1]
		_mouths = _look_out[2]
		var gone := PackedInt32Array()
		for id: int in _shown.keys():
			if not _wanted.has(id):
				_falls -= int(_shown[id].falls != null)
				_clear_plants(_shown[id])
				(_shown[id].node as Node).queue_free()
				_shown.erase(id)
				_lods.erase(id)
				gone.append(id)
		data._river_native.Drop(gone)
	var now := Time.get_ticks_msec() * 0.001
	var step := maxf(LOOK_M, (eye.length() - data.radius) * LOOK_SHARE)
	if eye.distance_to(_looked_at) < step and now - _looked_s < LOOK_S:
		return
	_looked_at = eye
	_looked_s = now
	_look_out = [{}, [], PackedFloat64Array()]
	_look = PerfTasks.add_task("river_water", _list.bind(_look_out, eye, _lods.duplicate()), false, "rivers in view")


## A worker's: the stretches in view, and those to make, the nearest first. [param lods] what is shown: stretch -> its mesh's fineness.
func _list(out: Array, eye: Vector3, lods: Dictionary) -> void:
	var got := {}
	for ring in RINGS:
		var near: Array = data._river_native.Near(eye.normalized(), ring.x, ring.y)
		var ids: PackedInt32Array = near[0]
		var v: PackedFloat64Array = near[1]
		for i in ids.size():
			if not got.has(ids[i]):
				got[ids[i]] = [v[5 * i], v[5 * i + 1], Vector3(v[5 * i + 2], v[5 * i + 3], v[5 * i + 4])]
	var due: Array = []
	for id: int in got:
		var w: Array = got[id]
		var was: int = lods.get(id, -1)
		var lod := lod_of(w[0], w[1], was)
		if lod != was:
			due.append([w[0] if was < 0 else w[0] * 0.5, id, lod, w[2], w[1]])
	due.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	out[0] = got
	out[1] = due
	out[2] = data._river_native.Mouths(eye.normalized(), MOUTHS_M, MOUTHS)


static func lod_of(distance: float, half_width: float, was: int) -> int:
	var slack := func(k: int) -> float: return 1.12 if was >= 0 and was <= k else 1.0
	if distance < FINE_M * slack.call(0):
		return 0
	for k in COARSE.size():
		if distance < COARSE[k] * maxf(half_width, 12.0) * slack.call(k + 1):
			return k + 1
	return 3


# ------------------------------------------------------------------ their meshes

func _make() -> void:
	for id: int in _making.keys():
		var m: Array = _making[id]
		if WorkerThreadPool.is_task_completed(m[0]):
			PerfTasks.wait(m[0], "river_water")
			_making.erase(id)
			if _wanted.has(id) and m[1][0] is ArrayMesh:
				_show(id, m[1], m[2], m[3])
	while _making.size() < JOBS and not _due.is_empty():
		var e: Array = _due.pop_back()
		if _making.has(e[1]) or not _wanted.has(e[1]) or _lods.get(e[1], -1) == e[2]:
			continue
		var out := [null, null, null, []]
		_making[e[1]] = [PerfTasks.add_task("river_water", _mesh.bind(out, e[1], e[3], e[2], e[4]), false, "river water"), out, e[2], e[3]]


## A worker's: the water of stretch [param id] ([param out] 0), its falls, if any ([param out] 1), their rock (2) and what grows on it (3).
func _mesh(out: Array, id: int, centre: Vector3, lod: int, half_width: float) -> void:
	var cell := clampf(half_width / 18.0, QUAD_M.x, QUAD_M.y) if lod == 0 else 0.0
	out[0] = _surface(null, data._river_native.Water(id, centre, cell, [1, 1, 3, 8][lod]), null)
	if lod < CRAG_PITCH_M.size():
		CLIFFS.ask(data, id, _caves)
		out[2] = _surface(null, data._river_native.Crags(id, centre, CRAG_PITCH_M[lod]), crag)
		if lod == 0 and out[2] != null:
			out[3] = data._river_native.Ledges(id, centre, CRAG_KINDS.size())
	if lod <= FALLS_LOD:
		var falls: Array = data._river_native.Falls(id, centre, lod)
		out[1] = _surface(_surface(null, falls[0], fall), falls[1], mist)


## The caves behind the falls take their light by their mouth: which is the nearest, from the camera's frame, and the sun's beams in its
## spray.
func _light_caves(eye: Vector3, clock: float) -> void:
	var camera := get_viewport().get_camera_3d()
	var nearest: CavePlacement = null
	for cave: CavePlacement in _caves:
		if nearest == null \
				or cave.surface_direction().distance_squared_to(eye.normalized()) < nearest.surface_direction().distance_squared_to(eye.normalized()):
			nearest = cave
	if nearest == null or camera == null:
		if _shafts != null:
			_shafts.visible = false
		return
	var site := nearest.surface_transform()
	var from_view := (global_transform * site).affine_inverse() * camera.global_transform
	var mouth := CLIFFS.MOUTH_SHARE * Vector2(0.5 * nearest.profile.entrance_width_m, nearest.profile.entrance_height_m)
	for m: ShaderMaterial in _grotto + [crag, shaft]:
		m.set_shader_parameter(&"spray_time", clock)
		m.set_shader_parameter(&"to_cave", from_view)
		m.set_shader_parameter(&"cave_mouth", mouth)
	if _shafts == null:
		_shafts = _beams()
		add_child(_shafts)
	_shafts.transform = site
	_shafts.visible = from_view.origin.length() < SHAFTS_SEEN_M
	shaft.set_shader_parameter(&"sun_way", (global_basis * site.basis).inverse() * (get_parent()._star_dir_world as Vector3))
	# The canopy's own shafts stop at the mouth.
	var field: Variant = chunks.get_meta(PLANTS) if is_instance_valid(chunks) and chunks.has_meta(PLANTS) else null
	if is_instance_valid(field):
		field.in_rock = smoothstep(-1.0, 6.0, from_view.origin.z) if _shafts.visible and CavePlanetRegistry.contains(data, eye) else 0.0


## The beams (river_shaft.gdshader) of any cave: where each crosses the mouth, in shares of it, its number and its width.
func _beams() -> MeshInstance3D:
	var draw := RandomNumberGenerator.new()
	draw.seed = 5
	var at := PackedVector3Array()
	var uv := PackedVector2Array()
	var own := PackedVector2Array()
	var index := PackedInt32Array()
	for k in SHAFTS:
		var turn := PI * (k + draw.randf()) / SHAFTS
		var out := sqrt(draw.randf_range(0.02, 1.0))
		var mine := Vector2(draw.randf(), lerpf(0.18, 1.1, pow(draw.randf(), 2.0)))
		for along in SHAFT_CUTS + 1:
			for across: float in [-1.0, 1.0]:
				at.append(Vector3(cos(turn) * out, sin(turn) * out, 0.0))
				uv.append(Vector2(across, float(along) / SHAFT_CUTS))
				own.append(mine)
			if along > 0:
				var n := at.size()
				index.append_array([n - 4, n - 3, n - 2, n - 3, n - 1, n - 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = at
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = own
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-40.0, -5.0, -20.0), Vector3(80.0, 45.0, 70.0))
	mesh.surface_set_material(0, shaft)
	var node := MeshInstance3D.new()
	node.name = "SunBeams"
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return node


## A cave has opened or closed: the rock of the falls is cut anew where it is shown.
func _cut_mouths() -> void:
	if not _making.is_empty():
		return
	_caves = data.stargrot_cut_sites.duplicate()
	if _grotto.is_empty() and ResourceLoader.exists(GROTTO):
		var library := load(GROTTO) as CaveAssetLibrary
		_grotto.append(library.wall_material as ShaderMaterial)
		for rule in library.decorations:
			if rule.material is ShaderMaterial and not _grotto.has(rule.material):
				_grotto.append(rule.material as ShaderMaterial)
	data._river_native.Uncut()
	for id: int in _shown:
		if _shown[id].has("crag"):
			_lods.erase(id)
			_looked_s = -INF


## [param mesh] (null: a new one) with a surface more, as it was without anything to add.
static func _surface(mesh: ArrayMesh, arrays: Array, of: Material) -> ArrayMesh:
	if arrays.is_empty():
		return mesh
	if mesh == null:
		mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT))
	if of != null:
		mesh.surface_set_material(mesh.get_surface_count() - 1, of)
	return mesh


func _show(id: int, meshes: Array, lod: int, centre: Vector3) -> void:
	var s: Dictionary = _shown.get(id, {})
	if s.is_empty():
		var node := MeshInstance3D.new()
		node.name = "Stretch%d" % id
		node.position = centre
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.extra_cull_margin = 4.0
		add_child(node)
		node.set_instance_shader_parameter(&"chunk_origin_mod",
				Vector3(fposmod(centre.x, 8192.0), fposmod(centre.y, 8192.0), fposmod(centre.z, 8192.0)))
		node.set_instance_shader_parameter(&"chunk_center_local", centre)
		s = {"node": node, "center": centre, "from": Vector3.ZERO, "falls": null}
		_shown[id] = s
	s.lod = lod
	_lods[id] = lod
	(s.node as MeshInstance3D).mesh = meshes[0]
	if s.falls == null and meshes[1] != null:
		s.falls = MeshInstance3D.new()
		s.falls.name = "Falls"
		s.falls.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s.falls.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		s.falls.extra_cull_margin = 60.0
		(s.node as Node).add_child(s.falls)
		_falls += 1
	if s.falls != null:
		s.falls.mesh = meshes[1]
	_show_crag(s, id, meshes)
	(s.node as MeshInstance3D).set_instance_shader_parameter(&"star_dir_world", get_parent()._star_dir_world)


## The rock of the falls of the stretch shown as [param s], and its plants.
func _show_crag(s: Dictionary, id: int, meshes: Array) -> void:
	_clear_plants(s)
	if meshes[2] == null:
		if s.has("crag"):
			(s.crag as Node).queue_free()
			s.erase("crag")
		return
	if not s.has("crag"):
		var node := MeshInstance3D.new()
		node.name = "Crag"
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		(s.node as Node).add_child(node)
		var up: Vector3 = (s.center as Vector3).normalized()
		var along: Vector3 = data._river_native.CragAlong(id)
		var bd := data.biome_at(up)
		s.green = CRAG_GREEN.get(bd.biome_type if bd != null else "", 0.0)
		node.set_instance_shader_parameter(&"crag_up", up)
		node.set_instance_shader_parameter(&"crag_along", (along - up * along.dot(up)).normalized())
		node.set_instance_shader_parameter(&"crag_green", s.green)
		s.crag = node
	(s.crag as MeshInstance3D).mesh = meshes[2]
	if s.green < 1.0 or meshes[3].is_empty() or not is_instance_valid(chunks) or not (load(FOLIAGE) as GDScript).usable():
		return
	var field: Node3D = (load(FOLIAGE) as GDScript).at(chunks)
	s.plants = []
	for k in CRAG_KINDS.size():
		var rows: PackedFloat32Array = meshes[3][k]
		if not rows.is_empty() and ResourceLoader.exists(CRAG_PLANTS % CRAG_KINDS[k]):
			var block := -(id * CRAG_KINDS.size() + k + 1)
			field.add_block(block, CRAG_PLANTS % CRAG_KINDS[k], rows, s.center, CRAG_VIEW_M)
			s.plants.append(block)


func _clear_plants(s: Dictionary) -> void:
	if s.get("plants", []).is_empty():
		return
	var field: Variant = chunks.get_meta(PLANTS) if is_instance_valid(chunks) and chunks.has_meta(PLANTS) else null
	if is_instance_valid(field):
		for block: int in s.plants:
			field.remove_block(block)
	s.plants = []


## The way to the star, on every stretch (PlanetTerrain calls it when it has turned).
func set_star(dir: Vector3) -> void:
	for s: Dictionary in _shown.values():
		(s.node as MeshInstance3D).set_instance_shader_parameter(&"star_dir_world", dir)


## For the probes: what is drawn and simulated.
func probe() -> Dictionary:
	var lods := [0, 0, 0, 0]
	for s: Dictionary in _shown.values():
		lods[s.lod] += 1
	return {"stretches": _shown.size(), "falls": _falls, "lods": lods, "making": _making.size(), "wanted": _wanted.size(), "over_m": over_m,
			"flow": flow.available(), "ready": [flow.ready(0), flow.ready(1)]}
