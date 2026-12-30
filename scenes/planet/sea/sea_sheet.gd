class_name SeaSheet
extends RefCounted
## The open sea's surface worked out once a frame on the graphics card (SeaWaves.SHEET), then only read by the pixels: the
## displaced waves' slopes and the foam their crests leave, in pictures laid round the camera (sea_sheet.glsl), and all the
## shorter waves down to 2 cm, on four tiles that repeat (sea_ripples.glsl). What a pixel pays no longer grows with the number of
## waves. The displacement itself stays the vertices' own sum, the one what floats rides on (SeaSwell): nothing here moves it.
##
## What a picture loses when it is blurred with the distance is kept beside it as the mean of the slopes' squares, and goes to
## the sun's glint: as bright, spread wider (sea_sheet.gdshaderinc). Olano and Baker 2010, LEAN mapping.
##
## The driver's side (main thread) says what to draw (step); the render thread draws it (_draw).

const DIR := "res://scenes/planet/sea/"
const PASSES: Array[String] = ["sea_sheet", "sea_ripples", "sea_ripples_sum", "sea_ripples_pack", "sea_smaller", "sea_lace"]
## The pictures round the camera: texels a side per quality (they halve cleanly seven times), how many, the finest's texel (m) by the
## water, how much wider each is than the one before.
const SIDE: Array[int] = [256, 384, 512]
const LEVELS := 4
const FINEST_M := 0.25
const WIDER := 4.0
## Higher up the texels grow, by doubling: a metre of texel for so many metres of height.
const HEIGHT_A_TEXEL := 450.0
## A place is known by its position modulo SeaWaves.WRAP: the pictures are of no use past half of it.
const REACH_M := 3900.0
## Texels at a picture's edge that are not read, and how high (m) none of this is worked out.
const EDGE := 4
const MAX_ALTITUDE_M := 6000.0
## The short waves' tiles: 134, 39, 9.8 and 2.7 m (prime divisors of the wrap), 256 texels each.
const TILE_DIV: Array[int] = [61, 211, 839, 3041]
const TILE_SIDE := 256
## The tile the foam tears its crests by (sea_sheet.glsl).
const NET := 1
## The slow clouds of the foam's picture (sea_lace.glsl) over the sea: a square of 1.6 km. The foam's picture comes in two of a kind.
const PATCH_DIV := 5
## The whitecaps of a sea seen from afar (its second layer): a square of 482 m. The texels (m) from which they take over from the foam
## worked out.
const SPOTS_DIV := 17
## They come and go in two turns, each this long (s): it is laid along the wind of the moment it begins.
const SPOTS_S := 7.0
const COARSE_M := Vector2(2.0, 6.0)
const LACE_SIDE := 512
const LACES := 2
const FRAME_VEC4 := 39
## Seconds the short waves take to follow a new wind, and the longest frame the foam lives through (s).
const WIND_GLIDE_S := 4.0
const LONGEST_FRAME_S := 0.5
const G := 9.81
const HALF := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const IMAGE := RenderingDevice.UNIFORM_TYPE_IMAGE

var side := 384
## What the materials read.
var slopes := Texture2DArrayRD.new()
var foams := Texture2DArrayRD.new()
var ripples := Texture2DArrayRD.new()
var lace := Texture2DArrayRD.new()
## True once the pictures exist: a material given one before would be told of a texture of another kind.
var ready := false
## False once a pass did not compile: the driver goes back to Gerstner's sum.
var works := true
## Measures: what each pass takes (ms), while [member timed].
var timed := false
var times := {}

var _anchor := Vector3.ZERO
var _e1 := Vector3.RIGHT
var _e2 := Vector3.FORWARD
var _tiles: Array = []         # per tile: its two lattice vectors
var _bands := PackedVector2Array()
var _row: Array[Vector2i] = []  # per level: the first texel of its window (counted from the anchor)
var _texel := FINEST_M
var _clock := -1.0
var _spots: Array = [[], []]   # the far whitecaps' two turns: their lattice vectors, and which turn it is
var _spots_turn := Vector2i(-1, -1)
var _bed := {}                 # the depths' map: bed_under
var _wind := Vector3.ZERO      # along e1, e2 (its speed as the length) and the peak: gliding
var _alpha := 0.0
var _bytes := PackedByteArray()  # the waves' arrays
var _waves: Array = []         # ... and per wave: its length, its slope variance, its pinch's along the wind
var _drawn := Vector4.ZERO     # per level: the slope variance drawn, the pinch under which a crest breaks
var _breaks := Vector4.ONE * -1.0
var _measured := 0.0           # the finest texel these were worked out for
var _new_waves := false
var _r := {}                   # the render thread's own


func _init(quality: int) -> void:
	side = SIDE[clampi(quality, 0, 2)]


## The waves' arrays (SeaWaves.gerstner_uniforms, SeaStateFade.at), the wind that raised them going [param downwind]: kept until others
## come.
func set_waves(u: Dictionary, downwind: Vector3) -> void:
	var o := PackedFloat32Array()  # not to_byte_array: the engine's own numbers are twice as long
	for k: String in ["sea_gw_nf", "sea_gw_aq", "sea_gw_s1", "sea_gw_s2"]:
		for v in u[k] as PackedVector4Array:
			o.append_array([v.x, v.y, v.z, v.w])
	_bytes = o.to_byte_array()
	_new_waves = true
	_waves.clear()
	for i in int(u["sea_gw_vertex"]):
		var aq: Vector4 = u["sea_gw_aq"][i]
		var k := TAU / aq.w
		var nf: Vector4 = u["sea_gw_nf"][i]
		var along := Vector3(nf.x, nf.y, nf.z).normalized().dot(downwind)
		_waves.append(Vector3(aq.w, 0.5 * pow(aq.x * k, 2.0), 0.5 * pow(aq.y * k * along * along, 2.0)))
	_measured = 0.0


## What each picture draws of the waves, a wave going as its texels grow (sea_sheet.glsl's sea_at), and how far its crests must be pinched
## to break: so that the share BREAKING_SHARE of the sea's whitecaps is breaking at any one time, whatever the picture.
func _measure(foamy: bool) -> void:
	_measured = _texel
	var share := minf(BREAKING_SHARE * SeaWaves.whitecap_coverage(Vector2(_wind.x, _wind.y).length()), 0.015)
	for l in LEVELS:
		var size := _texel * pow(WIDER, l)
		var steep := 0.0
		var pinch := 0.0
		for w: Vector3 in _waves:
			var seen := pow(smoothstep(3.0, 6.0, w.x / size), 2.0)
			steep += w.y * seen
			pinch += w.z * seen
		_drawn[l] = steep
		# 1.07: the pinch across the wind helps (measured on 6000 seas from 6 to 32 m/s).
		_breaks[l] = 1.0 - 1.07 * sqrt(pinch) * SeaWaves.rare(share) if foamy and share > 1e-6 else -1.0


## The share of the whitecaps' cover that is a crest breaking now; the rest is the foam it left.
const BREAKING_SHARE := 0.07


## The map of the depths round the camera, [param span] m a side along [param e1] and [param e2], [param offset] from its middle to the
## place step is told; [param shallowest] on it. [param table]: SeaShore's depth table (its first column: what the breaking leaves).
func bed_under(map: Texture2D, span: float, e1: Vector3, e2: Vector3, offset: Vector3, shallowest: float,
		table: PackedVector4Array) -> void:
	var kept := PackedFloat32Array()
	for row in table:
		kept.append(row.x)
	_bed = {"map": map.get_rid(), "span": span, "e1": e1, "e2": e2, "offset": offset, "shallowest": shallowest, "kept": kept}


func no_bed() -> void:
	_bed = {}


## One frame: [param at] the sea's place under the camera (planet frame, m), [param altitude] the camera's height over it, [param sea] the
## sea state drawn, [param u] its uniforms, [param now] the shared clock. Hands back what the materials must be told.
func step(at: Vector3, altitude: float, sea: SeaWaves, u: Dictionary, now: float) -> Dictionary:
	var fresh := false
	if sea.anchor != _anchor:
		_lay(sea.anchor)
		fresh = true
	var wanted := altitude / HEIGHT_A_TEXEL
	while wanted > 1.15 * _texel or (wanted < 0.45 * _texel and _texel > FINEST_M):
		_texel *= 2.0 if wanted > _texel else 0.5
		fresh = true
	var dt := now - _clock
	if _clock < 0.0 or dt < 0.0 or dt > LONGEST_FRAME_S:
		fresh = true
		dt = 1.0 / 60.0
	_clock = now
	_follow_wind(sea, 1.0 if fresh else 1.0 - exp(-dt / WIND_GLIDE_S))
	var here := Vector2(_dot(at, _e1), _dot(at, _e2))
	var levels := _levels()
	if _measured != _texel:
		_measure(u["sea_foam_jacobian"] > -0.5)
	var frame := _frame(at, here, levels, fresh, dt, u)
	RenderingServer.call_on_render_thread(_draw.bind(frame, _bytes if _new_waves else PackedByteArray(), levels, side, _bed.get("map", RID())))
	_new_waves = false
	return _told(at, here, levels, u, altitude)


func _dot(a: Vector3, b: Vector3) -> float:
	return float(a.x) * b.x + float(a.y) * b.y + float(a.z) * b.z


## The axes of the anchor's stretch, the tiles laid along them, and the waves each tile keeps.
func _lay(anchor: Vector3) -> void:
	_anchor = anchor
	_spots_turn = Vector2i(-1, -1)
	var axes := Planet.local_axes(anchor)
	_e1 = axes[0]
	_e2 = axes[1]
	_tiles.clear()
	for div: int in TILE_DIV + ([PATCH_DIV] as Array[int]):
		_tiles.append(SeaWaves.cascade_lattice(div, _e1, _e2, anchor))


## The pictures worth drawing from here: until one reaches as far as a place can be told from the next (sea_sheet_read).
func _levels() -> int:
	var n := 1
	while n < LEVELS and 0.5 * side * _texel * pow(WIDER, n - 1) < REACH_M:
		n += 1
	return n


func _follow_wind(sea: SeaWaves, share: float) -> void:
	var blows := Vector3(_dot(sea.b1, _e1), _dot(sea.b1, _e2), 0.0).normalized() * sea.wind_speed
	_wind = _wind.lerp(Vector3(blows.x, blows.y, sea.omega_peak), share)
	_alpha = lerpf(_alpha, sea.alpha, share)
	var k_split := pow(SeaWaves.GERSTNER_SPLIT_FREQ * _wind.z, 2.0) / G
	_bands.resize(TILE_DIV.size())
	var from := k_split
	for i in TILE_DIV.size():
		var tile := SeaWaves.WRAP / TILE_DIV[i]
		var to := TAU / (tile * (2.0 if i == TILE_DIV.size() - 1 else 4.0) / TILE_SIDE)
		_bands[i] = Vector2(minf(from, to), to)
		from = maxf(from, to)


## Elfouhaily's level of the waves of a few centimetres for the wind drawn: half of alpha_m times the slowest wave's speed.
func _short_level() -> float:
	const C_M := 0.23
	var u := Vector2(_wind.x, _wind.y).length()
	var drag := u * sqrt((0.8 + 0.065 * u) * 1e-3)
	var grows := 1.0 if drag < C_M else 3.0
	return 0.5 * maxf(0.01 * (1.0 + grows * log(maxf(drag, 0.02) / C_M)), 4e-4) * C_M


## How long foam lasts (s, fresh and old) in a wind of [param speed] m/s: a greater breaker drives its bubbles deeper.
static func foam_lives(speed: float) -> Vector2:
	return Vector2(lerpf(0.5, 1.2, smoothstep(6.0, 24.0, speed)), lerpf(3.5, 11.0, smoothstep(6.0, 24.0, speed)))


func _frame(at: Vector3, here: Vector2, levels: int, fresh: bool, dt: float, u: Dictionary) -> PackedByteArray:
	var radius := at.length()
	var up := at / radius
	var t1 := (_e1 - up * _e1.dot(up)).normalized()
	var t2 := up.cross(t1)
	var speed := Vector2(_wind.x, _wind.y).length()
	var way := Vector2(_wind.x, _wind.y) / maxf(speed, 1e-6)
	var lives := foam_lives(speed)
	var o := PackedFloat32Array([
		fposmod(at.x, SeaWaves.WRAP), fposmod(at.y, SeaWaves.WRAP), fposmod(at.z, SeaWaves.WRAP), radius,
		_e1.x, _e1.y, _e1.z, here.x, _e2.x, _e2.y, _e2.z, here.y,
		_anchor.x, _anchor.y, _anchor.z, _dot(at, _anchor),
		t1.x, t1.y, t1.z, SeaWaves.time_of(_clock), t2.x, t2.y, t2.z, dt,
		lives.x, lives.y, 0.0, 0.0,
		way.x, way.y, lerpf(0.4, 1.6, smoothstep(8.0, 24.0, speed)), 9.0 * smoothstep(8.0, 20.0, speed),
		u["sea_gw_vertex"], levels, side, 1.0 if fresh else 0.0])
	var rows := PackedFloat32Array()
	if fresh or _row.size() != LEVELS:
		_row.resize(LEVELS)
	for l in LEVELS:
		var size := _texel * pow(WIDER, l)
		@warning_ignore("integer_division")
		var first := Vector2i(floori(here.x / size + 0.5) - side / 2, floori(here.y / size + 0.5) - side / 2)
		var moved := (first - _row[l]).clampi(-side, side)
		_row[l] = first
		o.append_array([first.x * size - here.x, first.y * size - here.y, size, _breaks[l]])
		rows.append_array([posmod(first.x, side), posmod(first.y, side), moved.x, moved.y])
	o.append_array(rows)
	o.append_array([way.x, way.y, speed, _wind.z, _alpha, _short_level(), 0.0, 0.0])
	var bands := PackedFloat32Array()
	for i in TILE_DIV.size():
		var a := _flat(_tiles[i][0])
		var b := _flat(_tiles[i][1])
		o.append_array([a.x, a.y, b.x, b.y])
		bands.append_array([_bands[i].x, _bands[i].y, absf(a.cross(b)), 0.0])
	o.append_array(bands)
	for v: Vector3 in _tiles[NET]:
		o.append_array([v.x, v.y, v.z, SeaWaves.WRAP / TILE_DIV[NET]])
	if _bed.is_empty():
		o.resize(FRAME_VEC4 * 4)
	else:
		var east: Vector3 = _bed.e1 / _bed.span
		var north: Vector3 = _bed.e2 / _bed.span
		var offset: Vector3 = _bed.offset
		o.append_array([offset.dot(east) + 0.5, offset.dot(north) + 0.5, 1.0 if _bed.shallowest < _deep(u) else 0.0, 0.0,
				_e1.dot(east), _e1.dot(north), _e2.dot(east), _e2.dot(north)])
		o.append_array(_bed.kept)
	return o.to_byte_array()


## A lattice vector's wave vector along the axes (rad/m).
func _flat(n: Vector3) -> Vector2:
	return Vector2(_dot(n, _e1), _dot(n, _e2)) * (TAU / SeaWaves.WRAP)


## The far whitecaps' two turns: where each is on its picture, and how old (0..1).
func _turn_spots() -> PackedVector3Array:
	var told := PackedVector3Array()
	var along := (_e1 * _wind.x + _e2 * _wind.y).normalized()
	for i in 2:
		var beat := _clock / SPOTS_S + 0.5 * i
		var turn := floori(beat)
		if _spots_turn[i] != turn:
			_spots_turn[i] = turn
			_spots[i] = SeaWaves.cascade_lattice(SPOTS_DIV, along, _anchor.cross(along), _anchor)
		told.append(Vector3(fposmod(0.618034 * (turn + 97 * i), 1.0), fposmod(0.754878 * (turn + 97 * i), 1.0), beat - turn))
	return told


func _told(at: Vector3, here: Vector2, levels: int, u: Dictionary, altitude: float) -> Dictionary:
	var where := PackedVector4Array()
	var foamy := Vector4.ZERO
	for l in LEVELS:
		var size := _texel * pow(WIDER, l)
		var o := Vector2(_row[l]) * size - here
		var place := Vector2(posmod(_row[l].x, side), posmod(_row[l].y, side))
		var off := (place + Vector2(0.5, 0.5) - o / size) / side
		where.append(Vector4(off.x, off.y, 1.0 / (side * size), size * (0.5 * side - EDGE) if l < levels else 0.0))
		foamy[l] = 1.0 - smoothstep(COARSE_M.x, COARSE_M.y, size)
	var spots := _turn_spots()
	var m1 := PackedVector3Array()
	var m2 := PackedVector3Array()
	for t: Array in _tiles + _spots:
		m1.append(t[0])
		m2.append(t[1])
	return {"sea_sheet_at": Vector3(fposmod(at.x, SeaWaves.WRAP), fposmod(at.y, SeaWaves.WRAP), fposmod(at.z, SeaWaves.WRAP)),
			"sea_sheet_e1": _e1, "sea_sheet_e2": _e2, "sea_sheet_level": where, "sea_sheet_drawn": _drawn, "sea_ripple_m1": m1, "sea_ripple_m2": m2,
			"sea_ripple_drawn": ripple_variance(), "sea_ripple_omega": _ripple_omega(), "sea_sheet_deep": _deep(u),
			"sea_sheet_foamy": foamy, "sea_far_spots": spots, "sea_sheet_eye": maxf(altitude, 0.0),
			"sea_sheet_bed": 0.5 * float(_bed.span) - (_bed.offset as Vector3).length() if not _bed.is_empty() else 0.0}


## The depth (m) under which the sea's bed changes its waves: half the longest one's length.
static func _deep(u: Dictionary) -> float:
	return 0.5 * (u["sea_gw_aq"] as PackedVector4Array)[0].w if int(u["sea_gw_vertex"]) > 0 else 0.0


func _ripple_omega() -> Vector4:
	var o := Vector4.ONE
	for i in TILE_DIV.size():
		o[i] = SeaWaves.dispersion(sqrt(_bands[i].x * _bands[i].y))
	return o


## The slope variance each tile draws (sea_ripples.glsl's energy, whatever the way): the integral of its level over ln k.
func ripple_variance() -> Vector4:
	const STEPS := 12
	const K_M := 370.0
	var out := Vector4.ZERO
	var short_level := _short_level()
	for i in _bands.size():
		var a := log(_bands[i].x)
		var width := log(_bands[i].y) - a
		for j in STEPS:
			var k := exp(a + (j + 0.5) / STEPS * width)
			var c := sqrt(G / k + 7.3e-5 * k)
			var high := short_level / c * exp(-0.25 * pow(k / K_M - 1.0, 2.0))
			out[i] += lerpf(0.5 * _alpha, high, smoothstep(log(6.0), log(60.0), log(k))) * width / STEPS
	return out * AGAINST


## The share of the short waves' energy left once those that run against the wind are held down (sea_ripples.glsl).
const AGAINST := 0.72


func free_resources() -> void:
	RenderingServer.call_on_render_thread(_free_all)


# --- the render thread --------------------------------------------------------------------------------------------

func _draw(frame: PackedByteArray, waves: PackedByteArray, levels: int, texels: int, bed: RID) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or _r.has("broken") or (not _r.has("frame") and not _make(rd, texels)):
		works = false
		return
	if timed:
		_read_times(rd)
		rd.capture_timestamp("sea:start")
	rd.buffer_update(_r["frame"], 0, frame.size(), frame)
	if not waves.is_empty():
		rd.buffer_update(_r["waves"], 0, waves.size(), waves)
	@warning_ignore("integer_division")
	var groups := TILE_SIDE / 8
	var cl := rd.compute_list_begin()
	_run(rd, cl, "sea_ripples", ["ripples0", "ripples1"], Vector3i(groups, groups, 2))
	for upright in 2:
		_run(rd, cl, "sea_ripples_sum", ["sum0"], Vector3i(1, TILE_SIDE, 2), PackedInt32Array([upright, 0, 0, 0]))
	_run(rd, cl, "sea_ripples_pack", ["pack0", "pack1"], Vector3i(groups, groups, 4))
	_shrink(rd, cl, "ripples", TILE_SIDE, 4)
	rd.compute_list_end()
	if timed:
		rd.capture_timestamp("sea:ripples")
	_lay_bed(rd, bed)
	var turn: int = _r["turn"]
	_r["turn"] = 1 - turn
	cl = rd.compute_list_begin()
	_run(rd, cl, "sea_sheet", ["sheet0:%d" % turn, "sheet1:%d" % turn], Vector3i(ceili(texels / 8.0), ceili(texels / 8.0), levels))
	_shrink(rd, cl, "slopes", texels, levels)
	_shrink(rd, cl, "foams", texels, levels)
	rd.compute_list_end()
	if timed:
		rd.capture_timestamp("sea:sheet")


func _run(rd: RenderingDevice, cl: int, one: String, sets: Array, groups: Vector3i, push := PackedInt32Array()) -> void:
	rd.compute_list_bind_compute_pipeline(cl, _r["pipe:" + one])
	for i in sets.size():
		rd.compute_list_bind_uniform_set(cl, _r["set:" + sets[i]], i)
	if not push.is_empty():
		rd.compute_list_set_push_constant(cl, push.to_byte_array(), push.size() * 4)
	rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	rd.compute_list_add_barrier(cl)


## The smaller copies of the picture [param of].
func _shrink(rd: RenderingDevice, cl: int, of: String, size: int, layers: int) -> void:
	for m in range(1, int(_r["mips:" + of])):
		var n := ceili((size >> m) / 8.0)
		_run(rd, cl, "sea_smaller", ["%s:%d" % [of, m]], Vector3i(n, n, layers))


func _read_times(rd: RenderingDevice) -> void:
	var before := 0
	for i in rd.get_captured_timestamps_count():
		var name := rd.get_captured_timestamp_name(i)
		var at := rd.get_captured_timestamp_gpu_time(i)
		if name.begins_with("sea:") and name != "sea:start":
			var ms := (at - before) / 1.0e6
			times[name] = lerpf(float(times.get(name, ms)), ms, 0.05)
		before = at


func _make(rd: RenderingDevice, texels: int) -> bool:
	for one in PASSES:
		var file := load(DIR + one + ".glsl") as RDShaderFile
		var spirv := file.get_spirv() if file != null else null
		if spirv == null or spirv.compile_error_compute != "":
			push_error("[SeaSheet] SHADER ERROR %s: %s" % [one, spirv.compile_error_compute if spirv != null else "not imported"])
			_r["broken"] = true
			return false
		_r["shader:" + one] = rd.shader_create_from_spirv(spirv)
		_r["pipe:" + one] = rd.compute_pipeline_create(_r["shader:" + one])
	_r["turn"] = 0
	_r["frame"] = rd.uniform_buffer_create(FRAME_VEC4 * 16)
	_r["waves"] = rd.storage_buffer_create(SeaWaves.MAX_GERSTNER * 4 * 16)
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_r["round"] = rd.sampler_create(s)
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_r["flat"] = rd.sampler_create(s)
	_picture(rd, "spectrum", RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, TILE_SIDE, 2, 1)
	_picture(rd, "ripples", HALF, TILE_SIDE, 4, 9)
	for k in 2:
		_picture(rd, "kept%d" % k, RenderingDevice.DATA_FORMAT_R16G16_SFLOAT, texels, LEVELS, 1)
	_picture(rd, "slopes", HALF, texels, LEVELS, 8)
	_picture(rd, "foams", HALF, texels, LEVELS, 8)
	_picture(rd, "lace", HALF, LACE_SIDE, LACES, 10)
	var frame := _bound(0, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, _r["frame"])
	_bind(rd, "ripples0", "sea_ripples", 0, [frame])
	_bind(rd, "ripples1", "sea_ripples", 1, [_bound(0, IMAGE, _r["spectrum"])])
	_bind(rd, "sum0", "sea_ripples_sum", 0, [_bound(0, IMAGE, _r["spectrum"])])
	_bind(rd, "pack0", "sea_ripples_pack", 0, [frame])
	_bind(rd, "pack1", "sea_ripples_pack", 1, [_bound(0, IMAGE, _r["spectrum"]), _bound(1, IMAGE, _r["view:ripples:0"])])
	var one := RDTextureFormat.new()  # where there is no map of the depths
	one.format = RenderingDevice.DATA_FORMAT_R16_SFLOAT
	one.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_r["no_bed"] = rd.texture_create(one, RDTextureView.new(), [])
	for k in 2:
		_bind(rd, "sheet1:%d" % k, "sea_sheet", 1, [_bound(0, IMAGE, _r["kept%d" % (1 - k)]), _bound(1, IMAGE, _r["view:slopes:0"]),
				_bound(2, IMAGE, _r["view:foams:0"])])
	_lay_bed(rd, RID())
	_bind(rd, "lace0", "sea_lace", 0, [_bound(0, IMAGE, _r["view:lace:0"])])
	var cl := rd.compute_list_begin()
	@warning_ignore("integer_division")
	_run(rd, cl, "sea_lace", ["lace0"], Vector3i(LACE_SIDE / 8, LACE_SIDE / 8, LACES))
	_shrink(rd, cl, "lace", LACE_SIDE, LACES)
	rd.compute_list_end()
	slopes.texture_rd_rid = _r["slopes"]
	foams.texture_rd_rid = _r["foams"]
	ripples.texture_rd_rid = _r["ripples"]
	lace.texture_rd_rid = _r["lace"]
	ready = true
	return true


## What the pass over the waves reads, with the map of the depths [param bed] (the engine's texture; none: a sea without a bed). What one
## frame keeps of the foam, the next one reads.
func _lay_bed(rd: RenderingDevice, bed: RID) -> void:
	var map := RenderingServer.texture_get_rd_texture(bed) if bed.is_valid() else RID()
	if not map.is_valid():
		map = _r["no_bed"]
	if _r.get("bed_shown") == map and rd.uniform_set_is_valid(_r["set:sheet0:0"]):
		return
	_r["bed_shown"] = map
	for k in 2:
		var old: RID = _r.get("set:sheet0:%d" % k, RID())
		if old.is_valid() and rd.uniform_set_is_valid(old):
			rd.free_rid(old)
		_bind(rd, "sheet0:%d" % k, "sea_sheet", 0, [_bound(0, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, _r["frame"]),
				_bound(1, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, _r["waves"]), _sampled(2, _r["round"], _r["kept%d" % k]),
				_sampled(3, _r["round"], _r["lace"]), _sampled(4, _r["flat"], map)])


static func _sampled(binding: int, sampler: RID, picture: RID) -> RDUniform:
	var u := _bound(binding, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, sampler)
	u.add_id(picture)
	return u


## A pile of [param layers] pictures of [param size] texels a side, its [param mips] sizes, and the passes that make each from the one
## before.
func _picture(rd: RenderingDevice, name: String, format: int, size: int, layers: int, mips: int) -> void:
	var f := RDTextureFormat.new()
	f.format = format as RenderingDevice.DataFormat
	f.width = size
	f.height = size
	f.array_layers = layers
	f.mipmaps = mips
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_r[name] = rd.texture_create(f, RDTextureView.new(), [])
	rd.texture_clear(_r[name], Color(0, 0, 0, 0), 0, mips, 0, layers)
	_r["mips:" + name] = mips
	if mips == 1:
		return
	for m in mips:
		# Slice type 3: every layer from the first, one size (the engine has it, its binding does not name it).
		_r["view:%s:%d" % [name, m]] = rd.texture_create_shared_from_slice(RDTextureView.new(), _r[name], 0, m, 1,
				3 as RenderingDevice.TextureSliceType)
	for m in range(1, mips):
		_bind(rd, "%s:%d" % [name, m], "sea_smaller", 0, [_bound(0, IMAGE, _r["view:%s:%d" % [name, m - 1]]),
				_bound(1, IMAGE, _r["view:%s:%d" % [name, m]])])


func _bind(rd: RenderingDevice, name: String, one: String, at: int, list: Array[RDUniform]) -> void:
	_r["set:" + name] = rd.uniform_set_create(list, _r["shader:" + one], at)


static func _bound(binding: int, type: int, what: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type as RenderingDevice.UniformType
	u.binding = binding
	u.add_id(what)
	return u


func _free_all() -> void:
	var rd := RenderingServer.get_rendering_device()
	for t: Texture2DArrayRD in [slopes, foams, ripples, lace]:
		t.texture_rd_rid = RID()
	if rd == null:
		return
	# What depends on another goes first: the sets, the views, the pipelines, then the rest.
	_r.erase("bed_shown")  # the engine's, not ours
	for start: String in ["set:", "view:", "pipe:", ""]:
		for k: String in _r.keys():
			if k.begins_with(start) and _r[k] is RID:
				var one: RID = _r[k]
				_r.erase(k)
				if one.is_valid() and (start != "set:" or rd.uniform_set_is_valid(one)):
					rd.free_rid(one)
	_r["broken"] = true
