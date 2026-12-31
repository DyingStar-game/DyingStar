extends Node3D
## The grass round the camera: true blades, grown anew every frame by the graphics card (grass_grow.glsl) on the triangles of the
## ground drawn there, and drawn by a handful of indirect draws. The processor only says which chunks are near and what grows on
## each variant; it never sees a blade. The same meadow for every player: a blade is a hash of its place on the planet.
## One field per parent of chunks; it lives in their frame, on an anchor kept near the camera (as FoliageField). Client only, on
## a renderer with compute (usable). Loaded by path.

## Loaded when a field starts, not with the script: a project imported for the first time reads its scripts before it.
const GROW := "res://scenes/planet/nova/grass/grass_grow.glsl"
const BLADE := "res://scenes/planet/nova/grass/grass_blade.gdshader"
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Species := preload("res://scenes/planet/nova/grass/grass_species.gd")

## Blades an instance, blades a row of the image they are written in (the shaders').
const PATCH := 16
const WIDE := 1024
## The lists, in the shader's order: [blades at most, joints of the ribbon, the model of an ear or a flower, blades a blade stands for].
const LISTS := [[49152, 7, "", 1], [65536, 3, "", 2], [65536, 2, "", 3], [6144, 6, "ear", 1], [16384, 7, "", 1], [4096, 5, "flower", 1],
		[16384, 6, "", 1], [131072, 1, "", 4]]
const NEAR_SHADOW := [0, 3, 5]  # the lists that throw a shadow
const SHADOW_JOINTS := 3
## What the engine is told of the casters' bounds, round the camera (m): the sun's nearest shadow map alone takes them.
const SHADOW_BOX_M := 10.0
const SHADOW_BOX_STEP_M := 1.0
## The sun has turned enough to be told anew (a twentieth of a degree).
const SUN_STEP_COS := 0.9999996
const SPECIES_MAX := 16
## Chunks at once, and vertices each (a grid of 64 quads a side).
const SLOTS := 48
const SLOT_VERTS := 65 * 65
const MAX_JOBS := 160
## The side of a finest cell (m), nearly: the planet's grid the nearest to it (500 cells a square metre).
const CELL_ABOUT_M := 0.045
const TILE := 16  # cells a tile's side: a work group
const MOST_TILES := 32768
const ANCHOR_STEP_M := 400.0
## The chunks are looked at again this often (ms), and one new chunk's ground is sent a frame.
const LOOK_EVERY_MS := 200
## The distance to the sea is asked at so many cuts of a chunk's side.
const SHORE_CUTS := 8
## A hill may stand this much higher (m) between the points where a chunk's height is looked at (_far_under).
const UNSEEN_M := 600.0
## The gusts' pattern comes back after so many metres (gust_noise: 256 knots of 23 m and of 7 m).
const GUST_WRAP_M := 256.0 * 23.0 * 7.0

## What the lists above are cut for, at the Graphics option "foliage distance" of 1.
const FULL_M := 4.6
const REACH_M := 260.0
## Tufts apart from one another keep all their blades so many times as far: on bare ground each one is seen, and they are few.
const APART_MORE := 1.5

## Up to here (m) every blade of the finest grid stands; beyond, one in four an octave. The one setting of cost: the number of
## blades drawn grows as its square.
var full_m := FULL_M
## How far the grass goes (m).
var reach_m := REACH_M
## Up to where (m) a blade has the most joints, fewer, and two; beyond, it is a triangle.
var near_m := 7.0
var midway_m := 26.0
var far_m := 60.0
## For the measures: marks the card's time round the growing ("grass_from", "grass_to"), counts the processor's (us a frame).
var timed := false
var spent_us := 0

## Told by who owns the field. The chunks: a Callable giving an Array of {nside, ipix, center (Vector3, the parent's frame),
## mesh_instance}, their meshes carrying nova_grid, nova_vid and nova_res; the planet's radius and the sea's altitude (m).
## Ground that is no chunk of the planet's grid says, for nside and ipix, {side (m), ix, iy, face (12 or more)} on a grid of its own, and
## its meshes carry grass_cover too (see cover_of).
var chunks_of := Callable()
## The distance inland of the shoreline (m) in a direction from the planet's centre, for the species that mind it.
var shore_of := Callable()
## What keeps the grass off a chunk: (center, grid, res) -> a number a vertex, nothing where nothing does. Its low byte: how bare it is
## there (0..255: something lies over it); the next: how far from a river's water, in half metres from 16 m inside (0) to 15.5 m away (63:
## or farther). Asked on a worker.
var cover_of := Callable()
var radius := 6371000.0
var sea_m := 0.0
## The wind (m/s, the parent's frame) and who walks there (Array of [place in the parent's frame, radius m]).
var wind := Vector3(4.0, 0.0, 1.5)
var walkers: Array = []
var sun: DirectionalLight3D = null

var _species: Array[Dictionary] = []
var _sort_of := PackedInt32Array()  # variant -> species + 1
var _coastal := false  # one of them minds the shore
var _apart := false  # tufts apart grow on one of the chunks held
var _rd: RenderingDevice = null
var _anchor := Vector3.ZERO
var _frame := Basis.IDENTITY  # east, up, north at the anchor
var _shift := Vector2.ZERO  # where the anchor stands in the gusts' pattern
var _blown := Vector2.ZERO
var _framed := false
var _slots: Dictionary = {}  # mesh id -> {slot, center, face, ix, iy, order, res, up, altitude, mid, ball, corner, ex, ey}
var _free: PackedInt32Array = []
var _least_share := 1.0  # the smallest cells' ground among the chunks held, over the planet's own cells'
var _asked: Dictionary = {}  # mesh id -> {task, out}: what covers it is being asked
var _look_msec := -100000
var _uploads: Array = []
var _draws: Array[Dictionary] = []
var _buf: Dictionary = {}
var _shader := RID()
var _pipe := RID()
var _uset := RID()
var _image := RID()
var _texture := Texture2DRD.new()
var _stale := true  # the species have changed
var _layer_mask := 1
var _told: Array = []  # what the draws' materials know: the frame, half a cell's share
var _sun_told := Vector3.ZERO
var _box_at := Vector3.INF
var _stepped := false  # the anchor has moved since the draws were told


static func usable() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_rendering_device() != null


func _init() -> void:
	process_priority = 1001  # after the camera has moved, and the forest
	for i in SLOTS:
		_free.append(SLOTS - 1 - i)
	_sort_of.resize(256)


## What grows on each variant: {variant id: species} (GrassSpecies says what a species is). Empty: no grass.
func set_species(by_variant: Dictionary) -> void:
	_species.clear()
	_sort_of.fill(0)
	for id: int in by_variant:
		if id < 0 or id > 255:
			continue
		var s: Dictionary = by_variant[id]
		var known := _species.find(s)
		if known < 0:
			if _species.size() >= SPECIES_MAX:
				continue
			_species.append(s)
			known = _species.size() - 1
		_sort_of[id] = known + 1
	_coastal = _species.any(_minds_shore)
	_stale = true
	_look_msec = -100000
	for id: int in _slots.keys():
		_drop(id)


## The Graphics option "foliage distance" (DrawRange): [param mult] times as far, and more or fewer blades -- never more than
## the lists hold.
func set_range(mult: float) -> void:
	reach_m = REACH_M * clampf(mult, 0.3, 1.6)
	full_m = FULL_M * clampf(sqrt(mult), 0.6, 1.12)


func _process(delta: float) -> void:
	var from_us := Time.get_ticks_usec()
	_follow(delta)
	spent_us = Time.get_ticks_usec() - from_us


func _follow(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _species.is_empty() or not chunks_of.is_valid():
		_show(false)
		return
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
		if _rd == null:
			set_process(false)
			return
	if _draws.is_empty():
		_build()
	var place := (get_parent() as Node3D).global_transform
	var eye := place.affine_inverse() * cam.global_position
	_keep_frame(eye)
	_take_answers()
	if Time.get_ticks_msec() - _look_msec > LOOK_EVERY_MS:
		_look_msec = Time.get_ticks_msec()
		_look(eye)
	var speed := Vector2(wind.dot(_frame.x), wind.dot(_frame.z))
	_blown += speed * delta
	_blown = Vector2(fposmod(_blown.x, GUST_WRAP_M), fposmod(_blown.y, GUST_WRAP_M))
	position = _anchor
	var at := place * Transform3D(Basis.IDENTITY, _anchor)
	var e := Vector3(eye - _anchor)
	var view := get_viewport()
	var size := Vector2(view.get(&"size")) * view.scaling_3d_scale  # in true pixels: the canvas's are the interface's
	# Smoothed over the frames, a blade may be thinner than a pixel, and it is as faint as it is thin.
	var finest_px := 0.5 if view.use_taa or view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2 else 0.85
	var pixel := 2.0 * tan(deg_to_rad(cam.fov * 0.5)) / maxf(size.y, 1.0)
	var jobs := _jobs(eye)
	_show(not jobs.is_empty())
	if jobs.is_empty() and _uploads.is_empty():
		return
	var to_sun := _frame.y
	if is_instance_valid(sun):
		to_sun = (at.basis.inverse() * sun.global_basis.z).normalized()
	_tell_draws(at, e, to_sun)
	var data := PackedFloat32Array()
	var to_local := at.affine_inverse()
	for plane: Plane in cam.get_frustum():
		var q := to_local * plane
		data.append_array([q.normal.x, q.normal.y, q.normal.z, q.d])
	data.resize(24)
	data.append_array([e.x, e.y, e.z, pixel])
	data.append_array([_frame.x.x, _frame.x.y, _frame.x.z, _shift.x, _frame.z.x, _frame.z.y, _frame.z.z, _shift.y])
	data.append_array([_frame.y.x, _frame.y.y, _frame.y.z, fmod(Time.get_ticks_msec() / 1000.0, 3600.0)])
	data.append_array([speed.x, speed.y, _blown.x, _blown.y])
	data.append_array([_grid_full(), reach_m, near_m, midway_m])
	var segs := Scars.segments(Scars.near("", eye, reach_m), _anchor)
	@warning_ignore("integer_division")
	data.append_array([_cell_m(), float(_finest()), float(mini(walkers.size(), 8)), float(segs.size() / 20)])
	data.append_array([far_m, finest_px, full_m / _grid_full(), full_m * APART_MORE / _grid_full()])
	for i in 8:
		var w := Vector3.ONE * 1e6
		if i < walkers.size():
			w = Vector3(walkers[i][0] - _anchor)
		data.append_array([w.x, w.y, w.z, float(walkers[i][1]) if i < walkers.size() else 0.0])
	if _stale:
		_stale = false
		_uploads.append(["sorts", 0, _tell_species()])
	var uploads := _uploads
	_uploads = []
	@warning_ignore("integer_division")
	RenderingServer.call_on_render_thread(_grow.bind(data.to_byte_array(), uploads, _chunk_bytes(), jobs.to_byte_array(), jobs.size() / 8,
			segs.to_byte_array()))


## The draws are told what has changed, and nothing else: a material told anything is sent to the card anew.
func _tell_draws(at: Transform3D, e: Vector3, to_sun: Vector3) -> void:
	var box_moved := e.distance_to(_box_at) > SHADOW_BOX_STEP_M
	var told := [_frame, _cell_m() / full_m * 0.5]
	var turned := told != _told or to_sun.dot(_sun_told) < SUN_STEP_COS
	for d in _draws:
		RenderingServer.instance_set_transform(d.instance, at)
		if _stepped:  # the blades did not move: taken for a motion, the anchor's step made them all flash (FoliageField)
			RenderingServer.instance_teleport(d.instance)
		if d.shadow and box_moved:
			RenderingServer.instance_set_custom_aabb(d.instance, AABB(e - Vector3.ONE * SHADOW_BOX_M, Vector3.ONE * 2.0 * SHADOW_BOX_M))
		if turned:
			var m: ShaderMaterial = d.material
			m.set_shader_parameter("east", _frame.x)
			m.set_shader_parameter("up", _frame.y)
			m.set_shader_parameter("north", _frame.z)
			m.set_shader_parameter("sun_way", to_sun)
			m.set_shader_parameter("cell_share", told[1])
	_stepped = false
	if box_moved:
		_box_at = e
	if turned:
		_told = told
		_sun_told = to_sun


## The ground's frame follows the camera: carried along without turning, so that the gusts run on across a move of the anchor.
func _keep_frame(eye: Vector3) -> void:
	if _framed and eye.distance_to(_anchor) < ANCHOR_STEP_M:
		return
	var up := eye.normalized() if eye.length() > 100000.0 else Vector3.UP
	var far := not _framed or eye.distance_to(_anchor) > 50000.0
	var east := _frame.x
	if far:
		east = (Vector3.BACK if absf(up.z) < 0.9 else Vector3.RIGHT).cross(up) * -1.0
	else:
		var gone := Vector3(eye - _anchor)
		_shift += Vector2(gone.dot(_frame.x), gone.dot(_frame.z))
		_shift = Vector2(fposmod(_shift.x, GUST_WRAP_M), fposmod(_shift.y, GUST_WRAP_M))
	east = east.slide(up).normalized()
	_frame = Basis(east, up, east.cross(up))
	_anchor = eye
	_framed = true
	_stepped = true


## The finest grid: its level (log2 of its nside), and its cell's side (m).
func _finest() -> int:
	return clampi(roundi(log(radius * 1.0233267 / CELL_ABOUT_M) / log(2.0)), 4, 28)


func _cell_m() -> float:
	return radius * 1.0233267 / float(1 << _finest())


## The chunks near the camera: those gone are dropped, one that came is sent to the card.
func _look(eye: Vector3) -> void:
	var there := {}
	var best: Dictionary = {}
	var nearest := INF
	for info: Dictionary in chunks_of.call():
		var mi: Variant = info.get("mesh_instance")
		if not (is_instance_valid(mi) and mi is MeshInstance3D) or (mi as MeshInstance3D).mesh == null or not (mi as MeshInstance3D).visible:
			continue
		var mesh := (mi as MeshInstance3D).mesh
		if not mesh.has_meta("nova_grid"):
			continue
		var center: Vector3 = info.center
		# The middle of its ground: its centre lies on the bare sphere, as far under as the land is high.
		var box := mesh.get_aabb()
		var mid := center + box.get_center()
		var ball := box.size.length() * 0.5
		var d := mid.distance_to(eye) - ball
		if d > reach_m + 60.0:
			continue
		var id := mesh.get_instance_id()
		there[id] = true
		if not _slots.has(id) and d < nearest and not _far_under(mesh, center, eye) \
				and _wears(mesh.get_meta("nova_vid"), func(_s: Dictionary) -> bool: return true):
			nearest = d
			best = {"id": id, "mesh": mesh, "center": center, "info": info, "mid": mid, "ball": ball}
	for id: int in _slots.keys():
		if not there.has(id):
			_drop(id)
	if not best.is_empty() and not _free.is_empty():
		_take(best)
		_look_msec = -100000  # the next one at the next frame


## Whether the chunk's highest ground lies out of reach straight under the camera. Coming from orbit, the ball round a chunk
## hundreds of kilometres wide holds the camera while no blade can show, and what _kinds asks of so much land froze the game
## for a quarter of a second (2026-12-23).
func _far_under(mesh: Mesh, center: Vector3, eye: Vector3) -> bool:
	var grid: PackedVector3Array = mesh.get_meta("nova_grid")
	var res: int = mesh.get_meta("nova_res")
	var top := -INF
	for j in SHORE_CUTS + 1:
		for i in SHORE_CUTS + 1:
			@warning_ignore("integer_division")
			var v := (j * res / SHORE_CUTS) * (res + 1) + i * res / SHORE_CUTS
			if v < grid.size():
				top = maxf(top, _altitude(center + grid[v]))
	return _altitude(eye) > top + reach_m + UNSEEN_M


## Whether one of the species on these vertices is such as [param ask] wants.
func _wears(vid: PackedInt32Array, ask: Callable) -> bool:
	var last := -1
	for v in vid:
		if v != last:
			last = v
			if v >= 0 and v < 256 and _sort_of[v] > 0 and ask.call(_species[_sort_of[v] - 1]):
				return true
	return false


static func _minds_shore(s: Dictionary) -> bool:
	return s.shore_min > 0.0 or s.shore_max > 0.0


## Over 0.9 the tufts draw apart (grass_grow.glsl).
static func _stands_apart(s: Dictionary) -> bool:
	return s.tufts > 0.95


func _drop(id: int) -> void:
	_free.append(_slots[id].slot)
	_slots.erase(id)
	_apart = _slots.values().any(func(c: Dictionary) -> bool: return c.get("apart", false))
	_least_share = _slots.values().reduce(func(least: float, c: Dictionary) -> float: return minf(least, c.get("share", 1.0)), 1.0)


func _take(c: Dictionary) -> void:
	var grid: PackedVector3Array = c.mesh.get_meta("nova_grid")
	var vid: PackedInt32Array = c.mesh.get_meta("nova_vid")
	var res: int = c.mesh.get_meta("nova_res")
	if grid.size() != (res + 1) * (res + 1) or vid.size() != grid.size() or grid.size() > SLOT_VERTS:
		return
	var slot := _free[_free.size() - 1]
	_free.resize(_free.size() - 1)
	var bytes := grid.to_byte_array()
	if bytes.size() == grid.size() * 24:  # a build in doubles
		bytes = PackedFloat32Array(Array(bytes.to_float64_array())).to_byte_array()
	_uploads.append(["verts", slot * SLOT_VERTS * 12, bytes])
	_uploads.append(["kinds", slot * SLOT_VERTS * 4, _kinds(vid, grid, res, c.center).to_byte_array()])
	var covered: bool = c.mesh.has_meta("grass_cover")
	if covered:
		_uploads.append(["cover", slot * SLOT_VERTS * 4, (c.mesh.get_meta("grass_cover") as PackedInt32Array).to_byte_array()])
	elif cover_of.is_valid() and not _asked.has(c.id):
		var out: Array = []
		var ask := _ask_cover.bind(out, cover_of, c.center, grid, res)
		_asked[c.id] = {"out": out, "task": PerfTasks.add_claimable_task("grass:cover", ask)}
	var up: Vector3 = (c.center as Vector3).normalized() if (c.center as Vector3).length() > 100000.0 else Vector3.UP
	_slots[c.id] = {"slot": slot, "center": c.center, "res": res, "up": up, "covered": covered,
			"altitude": _altitude(c.center) - sea_m, "mid": c.mid, "ball": c.ball,
			"corner": grid[0], "ex": grid[res] - grid[0], "ey": grid[res * (res + 1)] - grid[0], "apart": _wears(vid, _stands_apart)}
	_slots[c.id].merge(_place_in_grid(c.info))
	_apart = _apart or _slots[c.id].apart
	_least_share = minf(_least_share, _slots[c.id].share)


## Where a chunk stands in its grid: {face, ix, iy, order (log2 of the chunks a side of a face), share (its finest cells' ground over the
## planet's own cells': so many of its cells hold a blade)}.
func _place_in_grid(info: Dictionary) -> Dictionary:
	if info.has("side"):
		# As many cells a side as makes them the size of the planet's, or a little smaller.
		var bits := ceili(log(float(info.side) / _cell_m()) / log(2.0) - 1e-6)
		var order := _finest() - bits
		var middle := 1 << (order - 1)
		return {"face": int(info.face), "ix": int(info.ix) + middle, "iy": int(info.iy) + middle, "order": order,
				"share": pow(float(info.side) / float(1 << bits) / _cell_m(), 2.0)}
	var fxy := HEALPix.pix2face_xy(int(info.nside), int(info.ipix))
	return {"face": int(fxy.face), "ix": int(fxy.ix), "iy": int(fxy.iy), "order": roundi(log(float(info.nside)) / log(2.0)), "share": 1.0}


## Worker: what covers the chunk (cover_of) into [param out]; nothing where nothing does.
static func _ask_cover(out: Array, of: Callable, center: Vector3, grid: PackedVector3Array, res: int) -> void:
	var cover: PackedInt32Array = of.call(center, grid, res)
	if cover.size() == grid.size() and not cover.is_empty():
		out.append(cover.to_byte_array())


## The chunks whose answer has come are told to the card again.
func _take_answers() -> void:
	for id: int in _asked.keys():
		var a: Dictionary = _asked[id]
		if WorkerThreadPool.is_task_completed(a.task):
			PerfTasks.wait(a.task, "grass_field")
			_asked.erase(id)
			if not (a.out as Array).is_empty() and _slots.has(id):
				_uploads.append(["cover", int(_slots[id].slot) * SLOT_VERTS * 4, a.out[0]])
				_slots[id].covered = true


## A vertex's variant, and in its high half how far inland it stands (m), where a grass that minds it grows. The distance is
## asked on a coarse grid of the chunk and drawn between: it goes smoothly.
func _kinds(vid: PackedInt32Array, grid: PackedVector3Array, res: int, center: Vector3) -> PackedInt32Array:
	if not (_coastal and shore_of.is_valid() and res >= SHORE_CUTS and _wears(vid, _minds_shore)):
		return vid
	var out := vid.duplicate()
	var asked := PackedFloat64Array()
	for j in SHORE_CUTS + 1:
		for i in SHORE_CUTS + 1:
			@warning_ignore("integer_division")
			var v := (j * res / SHORE_CUTS) * (res + 1) + i * res / SHORE_CUTS
			asked.append(clampf(shore_of.call((center + grid[v]).normalized()), 0.0, 65535.0))
	for k in out.size():
		@warning_ignore("integer_division")
		var y := float(k / (res + 1)) * SHORE_CUTS / res
		var x := float(k % (res + 1)) * SHORE_CUTS / res
		var i := mini(int(x), SHORE_CUTS - 1)
		var j := mini(int(y), SHORE_CUTS - 1)
		var o := j * (SHORE_CUTS + 1) + i
		var near := lerpf(asked[o], asked[o + 1], x - i)
		var far := lerpf(asked[o + SHORE_CUTS + 1], asked[o + SHORE_CUTS + 2], x - i)
		out[k] = (vid[k] & 0xFFFF) | (int(lerpf(near, far, y - j)) << 16)
	return out


func _altitude(spot: Vector3) -> float:
	return spot.length() - radius if spot.length() > 100000.0 else spot.y


func _chunk_bytes() -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	out.resize(SLOTS * 64)
	for c: Dictionary in _slots.values():
		out.seek(int(c.slot) * 64)
		var off := Vector3(c.center - _anchor)
		for v: float in [off.x, off.y, off.z, c.altitude, c.up.x, c.up.y, c.up.z, radius]:
			out.put_float(v)
		for v: int in [c.face, c.ix, c.iy, c.order, c.res, int(c.slot) * SLOT_VERTS, int(c.covered), roundi(c.share * 65536.0)]:
			out.put_u32(v)
	return out.data_array


## The windows of tiles to look at this frame, nearest levels first: 8 numbers each (grass_grow.glsl, Job).
func _jobs(eye: Vector3) -> PackedInt32Array:
	var out := PackedInt32Array()
	if _slots.is_empty():
		return out
	var finest := _finest()
	var full := _grid_full()
	var levels := maxi(ceili(log(reach_m / full) / log(2.0)), 1)
	# A tile's side goes with its level's reach: the window is as many tiles at every level.
	var side := _window()
	for level in levels:
		var far := minf(full * float(2 << level), reach_m)
		for c: Dictionary in _slots.values():
			var rel := Vector3(eye - c.center)
			if eye.distance_to(c.mid) - float(c.ball) > far or finest - level - int(c.order) < 4:
				continue
			# Where the eye stands over the chunk, in shares of its sides (nearly a lozenge).
			var ex: Vector3 = c.ex
			var ey: Vector3 = c.ey
			var r: Vector3 = rel - c.corner
			var xx := ex.dot(ex)
			var yy := ey.dot(ey)
			var xy := ex.dot(ey)
			var det := maxf(xx * yy - xy * xy, 1e-3)
			var u := (r.dot(ex) * yy - r.dot(ey) * xy) / det
			var v := (r.dot(ey) * xx - r.dot(ex) * xy) / det
			@warning_ignore("integer_division")
			var tiles := (1 << (finest - level - int(c.order))) / TILE
			var x0 := floori(u * tiles) - side / 2
			var y0 := floori(v * tiles) - side / 2
			if x0 >= tiles or y0 >= tiles or x0 + side <= 0 or y0 + side <= 0:
				continue
			if out.size() >= MAX_JOBS * 8:
				return out
			out.append_array([c.slot, level, 0, 0, x0, y0, side, tiles])
	return out


## Up to here (m) every cell is looked at: as far as the species near that keeps its blades the farthest.
func _grid_full() -> float:
	return full_m * (APART_MORE if _apart else 1.0)


func _window() -> int:
	# The grid's lozenges are up to a third narrower one way than their side.
	return 2 * (ceili(2.0 * _grid_full() * 1.25 / (_cell_m() * sqrt(_least_share) * TILE)) + 1) + 1


func _show(on: bool) -> void:
	for d in _draws:
		if d.on != on:
			d.on = on
			RenderingServer.instance_set_visible(d.instance, on)


# --- the meshes and the card's side ---------------------------------------------------------------------------------------

## PATCH ribbons of so many joints, and what stands on an ear's or a flower's stem.
static func _ribbon(joints: int, model: String, mates: int) -> ArrayMesh:
	var at := PackedVector3Array()
	var parts := PackedFloat32Array()
	var idx := PackedInt32Array()
	for b in PATCH:
		var stem := 0.3 if model != "" else 0.0
		for mate in mates:
			var base := at.size()
			for j in joints:
				var t := float(j) / float(joints)
				at.append(Vector3(-1.0, t, b))
				at.append(Vector3(1.0, t, b))
				parts.append_array([mate, 0.0, 0.0, stem, mate, 0.0, 0.0, stem])
				if j > 0:
					var o := base + j * 2
					idx.append_array([o - 2, o - 1, o, o, o - 1, o + 1])
			at.append(Vector3(0.0, 1.0, b))
			parts.append_array([mate, 0.0, 0.0, stem])
			var top := at.size() - 1
			idx.append_array([top - 2, top - 1, top])
		if model == "ear":
			_ear(at, parts, idx, b)
		elif model == "flower":
			_flower(at, parts, idx, b)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = at
	arrays[Mesh.ARRAY_CUSTOM0] = parts
	arrays[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	normals.resize(at.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh


## A panicle: thin grains set in a spiral on the last quarter of the stem, on branches that shorten towards its top.
static func _ear(at: PackedVector3Array, parts: PackedFloat32Array, idx: PackedInt32Array, b: int) -> void:
	for g in 30:
		var k := float(g) / 29.0
		var turn := float(g) * 2.399963
		var outward := Vector3(cos(turn), 0.0, sin(turn))
		var far := (0.030 + 0.045 * fposmod(float(g) * 0.618, 1.0)) * (1.0 - 0.75 * k)
		var foot := outward * far + Vector3.UP * far * 1.6
		var tip := foot + (outward * 0.35 + Vector3.UP).normalized() * lerpf(0.085, 0.060, k)
		var across := outward.cross(Vector3.UP) * 0.0085
		var mid := foot.lerp(tip, 0.4)
		var o := at.size()
		for p: Vector3 in [foot, mid - across, mid + across, tip]:
			at.append(Vector3(0.0, 0.74 + 0.23 * k, b))
			parts.append_array([p.x, p.y, p.z, 1.0])
		idx.append_array([o, o + 1, o + 2, o + 2, o + 1, o + 3])


## Six petals, opened as a cup.
static func _flower(at: PackedVector3Array, parts: PackedFloat32Array, idx: PackedInt32Array, b: int) -> void:
	for g in 6:
		var turn := float(g) * TAU / 6.0
		var outward := Vector3(cos(turn), 0.0, sin(turn))
		var across := outward.cross(Vector3.UP) * 0.36
		var o := at.size()
		var mid := outward * 0.62 + Vector3.UP * 0.30
		for p: Vector3 in [Vector3.ZERO, mid - across, mid + across, outward + Vector3.UP * 0.34]:
			at.append(Vector3(0.0, 1.0, b))
			parts.append_array([p.x, p.y, p.z, 1.0])
		idx.append_array([o, o + 1, o + 2, o + 2, o + 1, o + 3])


func _build() -> void:
	var from := 0
	for l in LISTS.size():
		var mesh := _ribbon(LISTS[l][1], LISTS[l][2], LISTS[l][3])
		_add_draw(mesh, l, from, false)
		if l in NEAR_SHADOW:
			_add_draw(_ribbon(SHADOW_JOINTS, "", 1), l, from, true)
		from += int(LISTS[l][0])
	_stale = true
	var lists := PackedInt32Array()
	from = 0
	for l in LISTS.size():
		var drawn := 0
		var thrown := 0
		for d in _draws:
			if d.list == l and d.shadow:
				thrown = d.indices
			elif d.list == l:
				drawn = d.indices
		lists.append_array([drawn, LISTS[l][0], from, thrown])
		from += int(LISTS[l][0])
	RenderingServer.call_on_render_thread(_make.bind(lists.to_byte_array(), from))


func _add_draw(mesh: ArrayMesh, list: int, from: int, shadow: bool) -> void:
	@warning_ignore("integer_division")
	var patches: int = int(LISTS[list][0]) / PATCH
	var m := ShaderMaterial.new()
	m.shader = load(BLADE)
	m.set_shader_parameter("blades", _texture)
	m.set_shader_parameter("first", from)
	m.set_shader_parameter("caster", shadow)
	var own := mesh.duplicate() as ArrayMesh
	own.surface_set_material(0, m)
	var mm := RenderingServer.multimesh_create()
	RenderingServer.multimesh_allocate_data(mm, patches, RenderingServer.MULTIMESH_TRANSFORM_2D, false, false, true)
	RenderingServer.multimesh_set_mesh(mm, own.get_rid())
	var rows := PackedFloat32Array()
	rows.resize(patches * 8)
	for i in patches:
		rows[i * 8] = 1.0
		rows[i * 8 + 5] = 1.0
	RenderingServer.multimesh_set_buffer(mm, rows)
	RenderingServer.multimesh_set_visible_instances(mm, -1)
	var inst := RenderingServer.instance_create2(mm, get_world_3d().scenario)
	# The card culls blade by blade; the engine only has to believe there is something there.
	RenderingServer.instance_set_custom_aabb(inst, AABB(Vector3.ONE * -3000.0, Vector3.ONE * 6000.0))
	RenderingServer.instance_set_ignore_culling(inst, true)
	RenderingServer.instance_set_layer_mask(inst, _layer_mask)
	RenderingServer.instance_geometry_set_cast_shadows_setting(inst,
			RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY if shadow else RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_set_visible(inst, false)
	_draws.append({"list": list, "mesh": own, "multimesh": mm, "instance": inst, "material": m, "shadow": shadow, "on": false,
			"indices": own.surface_get_array_index_len(0)})


## The species, for both shaders.
func _tell_species() -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	for v in _sort_of:
		out.put_u32(v)
	var looks := {"root_color": [], "tip_color": [], "dry_color": [], "head_color": [], "flower_color": [], "far_color": []}
	for i in SPECIES_MAX:
		var s: Dictionary = _species[i] if i < _species.size() else _species[0]
		for v: float in [s.height, s.spread, s.width, s.tufts, s.lean, s.lean_spread, s.stiff, s.density,
				s.ears, s.flowers, s.dry, s.bare, s.ear_high, s.flower_high, s.patch_m, s.sea_m, s.shore_min, s.shore_max, s.under,
				s.clear.get("share", 0.0)]:
			out.put_float(v)
		for v: int in [_clump_bits(s.clear), int(s.clear.get("seed", 0)), 0, 0]:
			out.put_u32(v)
		var root := (s.root as Color).srgb_to_linear()
		var tip := (s.tip as Color).srgb_to_linear()
		var dry := (s.dry_color as Color).srgb_to_linear()
		var ear := (s.ear_color as Color).srgb_to_linear()
		var flower := (s.flower_color as Color).srgb_to_linear()
		looks.root_color.append(Vector4(root.r, root.g, root.b, s.height))
		looks.tip_color.append(Vector4(tip.r, tip.g, tip.b, s.through))
		looks.dry_color.append(Vector4(dry.r, dry.g, dry.b, s.gloss))
		looks.head_color.append(Vector4(ear.r, ear.g, ear.b, 0.0))
		looks.flower_color.append(Vector4(flower.r, flower.g, flower.b, 1.0 / APART_MORE if _stands_apart(s) else 1.0))
		var afar: Color = Species.from_afar(s)[1]
		looks.far_color.append(Vector4(afar.r, afar.g, afar.b, 0.0))
	for d in _draws:
		for k: String in looks:
			(d.material as ShaderMaterial).set_shader_parameter(k, PackedVector4Array(looks[k]))
		(d.material as ShaderMaterial).set_shader_parameter("far_m", reach_m)
	return out.data_array


## Clumps [param c] (NovaScatter.clumps_of) are so many of the finest cells wide, as a power of two; 0: none.
func _clump_bits(c: Dictionary) -> int:
	if c.is_empty():
		return 0
	var nside := NovaScatter.scatter_nside(radius, c.cell_m)
	var cells := maxi(roundi(float(c.m) / HEALPix.pixel_side_length(nside, radius)), 1)
	return maxi(_finest() - roundi(log(float(nside) / cells) / log(2.0)), 1)


func _make(lists: PackedByteArray, blades: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	_shader = rd.shader_create_from_spirv((load(GROW) as RDShaderFile).get_spirv())
	_pipe = rd.compute_pipeline_create(_shader)
	var f := RDTextureFormat.new()
	f.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	f.width = WIDE * 2
	@warning_ignore("integer_division")
	f.height = (blades + WIDE - 1) / WIDE + 1  # the last row holds the eye
	f.usage_bits = (RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT)
	_image = rd.texture_create(f, RDTextureView.new())
	rd.texture_clear(_image, Color(0, 0, 0, 0), 0, 1, 0, 1)
	_buf["verts"] = rd.storage_buffer_create(SLOTS * SLOT_VERTS * 12)
	_buf["kinds"] = rd.storage_buffer_create(SLOTS * SLOT_VERTS * 4)
	_buf["cover"] = rd.storage_buffer_create(SLOTS * SLOT_VERTS * 4)
	_buf["chunks"] = rd.storage_buffer_create(SLOTS * 64)
	_buf["jobs"] = rd.storage_buffer_create(MAX_JOBS * 32)
	_buf["sorts"] = rd.storage_buffer_create(1024 + SPECIES_MAX * 96)
	_buf["counts"] = rd.storage_buffer_create((LISTS.size() + 1) * 4)
	_buf["tiles"] = rd.storage_buffer_create(MOST_TILES * 16)
	_buf["groups"] = rd.storage_buffer_create(12, PackedInt32Array([0, 1, 1]).to_byte_array(),
			RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_buf["commands"] = rd.storage_buffer_create(LISTS.size() * 40)
	_buf["lists"] = rd.storage_buffer_create(lists.size(), lists)
	_buf["frame"] = rd.storage_buffer_create(368)
	_buf["scars"] = rd.storage_buffer_create(Scars.MAX_SEGMENTS * 80)
	var uniforms: Array[RDUniform] = []
	for k: String in ["verts", "kinds", "chunks", "jobs", "sorts", "counts", "commands", "lists", "", "frame", "scars", "tiles", "cover"]:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE if k == "" else RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = uniforms.size()
		u.add_id(_image if k == "" else _buf[k])
		uniforms.append(u)
	_uset = rd.uniform_set_create(uniforms, _shader, 0)
	_texture.set_deferred("texture_rd_rid", _image)
	for d in _draws:
		d["command"] = RenderingServer.multimesh_get_command_buffer_rd_rid(d.multimesh)


## On the render thread, before the frame is drawn.
func _grow(data: PackedByteArray, uploads: Array, chunks: PackedByteArray, jobs: PackedByteArray, n_jobs: int,
		segs: PackedByteArray) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or not _uset.is_valid():
		return
	for u: Array in uploads:
		rd.buffer_update(_buf[u[0]], u[1], (u[2] as PackedByteArray).size(), u[2])
	rd.buffer_update(_buf.chunks, 0, chunks.size(), chunks)
	rd.buffer_update(_buf.frame, 0, data.size(), data)
	if not segs.is_empty():
		rd.buffer_update(_buf.scars, 0, segs.size(), segs)
	rd.buffer_clear(_buf.counts, 0, (LISTS.size() + 1) * 4)
	if n_jobs == 0:
		return
	rd.buffer_update(_buf.jobs, 0, jobs.size(), jobs)
	if timed:
		rd.capture_timestamp("grass_from")
	var side := jobs.decode_s32(24)  # the window's, the same for all
	var cl := _begin(rd, 0, n_jobs)
	rd.compute_list_dispatch(cl, ceili(side * side / 256.0), n_jobs, 1)
	rd.compute_list_end()
	rd.buffer_copy(_buf.counts, _buf.groups, LISTS.size() * 4, 0, 4)
	cl = _begin(rd, 1, n_jobs)
	rd.compute_list_dispatch_indirect(cl, _buf.groups, 0)
	rd.compute_list_end()
	cl = _begin(rd, 2, n_jobs)
	rd.compute_list_dispatch(cl, LISTS.size(), 1, 1)
	rd.compute_list_end()
	for d in _draws:
		rd.buffer_copy(_buf.commands, d.command, (int(d.list) + (LISTS.size() if d.shadow else 0)) * 20, 0, 20)
	if timed:
		rd.capture_timestamp("grass_to")


func _begin(rd: RenderingDevice, step: int, n_jobs: int) -> int:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, _uset, 0)
	var push := PackedInt32Array([step, n_jobs, 0, 0]).to_byte_array()
	rd.compute_list_set_push_constant(cl, push, push.size())
	return cl


func _exit_tree() -> void:
	for a: Dictionary in _asked.values():
		PerfTasks.wait(a.task, "grass_field")
	_asked.clear()
	RenderingServer.call_on_render_thread(_free_all.bind(_buf.values(), _shader, _image))
	_texture.texture_rd_rid = RID()
	_buf = {}
	_shader = RID()
	_pipe = RID()
	_uset = RID()
	_image = RID()
	for d in _draws:
		RenderingServer.free_rid(d.instance)
		RenderingServer.free_rid(d.multimesh)
	_draws.clear()
	_told = []
	_sun_told = Vector3.ZERO
	_box_at = Vector3.INF
	for id: int in _slots.keys():
		_drop(id)
	_uploads.clear()
	_framed = false
	_rd = null
	set_process(true)


func _free_all(buffers: Array, shader: RID, image: RID) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	for r: RID in buffers + [image, shader]:
		if r.is_valid():
			rd.free_rid(r)


## What was grown last frame, a number a list (read back: a stall; for the measures).
func counts() -> PackedInt32Array:
	if _rd == null or not _buf.has("counts"):
		return PackedInt32Array()
	return _rd.buffer_get_data(_buf.counts).to_int32_array()
