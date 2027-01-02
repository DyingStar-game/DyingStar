extends Node3D
## The jungle's drawing, driven by the graphics card. The scatter (NovaScatter) says where every plant stands, block by
## block, the same for every player; this node keeps those plants in one buffer on the card, and each frame a compute shader
## (foliage_cull.glsl) picks those in view, gives each its level of detail and hands them over, nearest first, to a handful
## of indirect draws: one a model and level, one for all the far trees. The processor does not look at a single plant, and
## the number of draws does not grow with the forest.
## One field per parent of chunks (at): it lives in the chunks' frame, on an anchor kept near the camera, so what the card
## computes stays exact on a planet. Client only, and only on a renderer with compute (usable). Loaded by path.

const Library := preload("res://scenes/planet/nova/foliage/foliage_library.gd")
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const KarstTower := preload("res://scenes/planet/nova/karst_tower.gd")
const Cyclone := preload("res://scenes/planet/weather/cyclone.gd")
## The moons' lights (MoonLights).
const MOON_LIGHT_GROUP := &"moon_light"
## Loaded when a field starts, not with the script: a project imported for the first time reads its scripts before it.
const CULL := "res://scenes/planet/nova/foliage/foliage_cull.glsl"

## Plants a page (the shader's), and pages at most: 1 024 000 plants, 65 MB on the card.
const PAGE := 128
const MAX_PAGES := 8000
const BINS := 64
## Floats a plant: NovaScatter.ROW, a MultiMesh row with custom data.
const ROW := 16
const ROW_BYTES := ROW * 4
## The camera this far (m) from the anchor moves it: the blocks' places are said again, nothing else.
const ANCHOR_STEP_M := 1500.0
## Far trees drawn at once, and plants of one model at one level.
const MAX_CARDS := 98304
const MAX_NEAR: Array[int] = [384, 512, 1024, 3072]
const MAX_SHADOW := 1536
const FIELD_META := &"nova_foliage_field"
## Every field there is: two of them share their folders' materials.
const FIELDS := &"foliage_fields"
## The level one stands before, all in volume (leaves, bark, roots): a tree's ends so far from it (m), whatever its size.
const TREE_CLOSE_M := 14.0
## Where a tree's next levels end, in times the radius of the sphere round it (the lens factor moves all of them with the screen
## and the zoom). From 4.7 on, its photograph (256 px high) is as fine as the screen (900 px high, 75 degrees); the trees that
## show most keep their volume far beyond: the few giants cost nothing, and what is left to change is small when it does.
const TREE_LEVELS := {"emergent": [1.25, 2.7, 14.0], "canopee": [1.25, 2.7, 7.0]}
## The same for the others, which end (at their layer's view distance) instead of becoming postcards: by storey, in metres. The far
## carpet's pieces have a point every 3, 6 and 12 m, the horizon's every 12, 24 and 48: from these on, the finer ones have triangles
## of a pixel or less, which cost up to 2.5 ms and showed nothing (2560x1440, 2026-12-26).
const STOREY_LEVELS := {"sous_etage": [12.0, 21.0, 36.0], "sol": [8.0, 14.0, 24.0],
		"lointain": [900.0, 2600.0], "horizon": [4200.0, 8000.0]}
## The far carpet (canopy seen from above, a hundred metres a piece) lies under the trees from this share of their distance on,
## and the horizon's larger pieces from this share of the carpet's (foliage.gdshader fades both, point by point).
const CARPET_FROM := 0.20
const HORIZON_FROM := 0.78
## The storeys seen from afar.
const WOODS: Array[String] = ["canopee", "emergent", "lointain", "horizon"]
## How far each storey casts a real shadow (m): beyond, the plants' own shade (vertex colour, height) does.
const SHADOW_M := {"emergent": 150.0, "canopee": 85.0, "sous_etage": 30.0, "sol": 0.0}
## How much of the light a far tree's shadow on the ground takes, without any sun and with the sun alone.
const SHADE_DARK := Vector2(0.18, 0.80)
## What the engine is told of the casters' bounds, round the camera (m): the sun's shadow map spans them in depth, so the
## endless bounds the other lists have would leave it no precision (all in the shade near the eye).
const SHADOW_BOX_M := 240.0

## In which order the plants are drawn (their materials' priority; the ground's is 0, their postcards' 1: Library): from the nearest
## levels to the far carpet, so that what stands behind is thrown away before it is worked out. In the order they were made, the
## postcards came first and everything over them: 1 ms more of the 10 a frame took under the trees (2560x1440, 2026-12-26).
const DRAWN_CLOSE := -2
const DRAWN_NEAR := -1
const DRAWN_FAR := {"lointain": 2, "horizon": 3}

## The light under the canopy (foliage_beams.gdshader), drawn while the camera is no higher over the ground than this (m), all of
## it under the first.
const BEAMS_UNDER_M := Vector2(24.0, 46.0)
## The ground round the camera, worked out from the plants' feet: as far as this (m), again every so many metres.
const FEET_M := 70.0
## The crowns make shafts of the sun only where there are some: the trees standing within this of the eye (m), as counted by
## _feet (one in four), from none of the light under the canopy to all of it. A clearing, or a crash's gap, has none.
const COVER_M := 32.0
const COVER_FEET := Vector2(2.0, 8.0)
const FEET_STEP_M := 6.0
## The ground's frame (_ground) is laid flat again when the camera has gone this far (m) from where it was. The patterns counted
## in it go on: they repeat, and it is moved by whole turns of the mist's (foliage_bank: 2900 m and 610 m).
const LAY_STEP_M := 30000.0
const MIST_TURN_M := 176900.0
## The openings of the canopy lie where the planet has them, the same for everyone: their pattern (foliage_gap: 48, 210 and 61 m)
## starts here (m) and is set again only from higher than this over the ground, where nothing shows it.
const GAPS_AT := Vector2(0.0, 0.0)
const GAPS_TURN_M := 102480.0
const GAPS_SET_OVER_M := 70.0
const FEET_EVERY_MS := 1500
## The new chunks' shadow is looked for this often (ms, _quiet_ground).
const QUIET_EVERY_MS := 250
## The blocks are kept by cells this wide (m), so that _find_ground looks at those round the eye alone: in flight it works at
## every frame, and going through them all took the frame.
const CELL_M := 256.0
## A block of trees (or of the far carpet) laid in view comes pixel by pixel over this long (ms), and one whose place is taken goes
## the same way: at a thousand metres a second the finer ground comes late, and its trees appeared all at once (2026-12-23).
const FADE_MS := 600
## The lists are made this long a frame at most (ms, _made_ready): all at once, those of a new land's plants froze the game for a
## fifth of a second on the way down from orbit (2026-12-23).
const LISTS_MS := 3.0
## A folder of plants none of which has stood in the field for this long (ms) goes, its pictures and its lists (_leave): up to
## 450 MB each, kept for the whole session before (2027-01-02). Who turns back sooner finds it as it was.
const LEFT_MS := 30000
## The eye opens when the sun is low over the forest, more so under it: the exposure is raised by (EYE_REF / the sun on the crowns)
## to this power, at most so much over the crowns and under them; not at night, whose dark is wanted.
const EYE_REF := 1.3
const EYE_POWER := 0.55
const EYE_MOST := Vector2(1.45, 2.1)

## Trees this near the camera (m) hold its ground: no wind lifts dust from under a forest (forest, read by WeatherSky).
const FOREST_M := 2500.0
## How far a crash is looked for (m): as far as the far carpet is drawn.
const SCARS_M := 16000.0
const SCARS_STEP_M := 400.0
## How the great cyclone has tried the trees is asked again this often (s, on the clock everybody shares: a tree on its
## way down leapt back each time on the machine's own), and which way they fall every so many metres.
const TRIAL_EVERY_S := 0.5
const TRIAL_STEP_M := 300.0
## The share of the wind's dust the forest round the camera holds back, 0..1, glided.
static var forest := 0.0
## How closed the canopy is over a camera that stands under it, 0..1: what it keeps of the rain (CloudSky).
static var roofed := 0.0

## The scene's sun, or the moon that stands in for it, found by the field (_find_sun); its light on the crowns is what the forest's
## shade is made of.
var sun: DirectionalLight3D = null

## Every distance is judged times this: under 1, what coming nearer would change, without moving (the workshop's measure).
var nearer := 1.0

## What the leaves pass on in the sun (foliage.gdshaderinc's under_light), and how many times that under a closed ceiling of cloud.
const UNDER_LIGHT := 0.48
const UNDER_CLOUDS := 4.2

## How far each level of detail goes, times this (a measure's).
var lens_by := 1.0

var _rd: RenderingDevice = null
var _anchor := Vector3.ZERO
var _blocks: Dictionary = {}  # id -> {at, plant, pages, counts, ball}
var _fading: Dictionary = {}  # id -> true: the blocks that come or go (FADE_MS)
var _free: PackedInt32Array = []
var _top := 0  # pages ever used: what the shader walks
var _pages := PackedByteArray()
var _pages_dirty := true
var _uploads: Array = []  # [offset, bytes]
var _plants: Array[Dictionary] = []
var _plant_index: Dictionary = {}  # path -> index
var _views := PackedFloat32Array()  # how far each plant is drawn (m), its layer's view distance
var _reach := 1.0  # Graphics > Terrain distance: what multiplies them
var _lists_stale := true
var _lists: Array[Dictionary] = []
var _pool: Dictionary = {}  # every list made, _lists' and those getting ready: [mesh, most, shadow, layers] -> list
var _card_meshes: Dictionary = {}  # a folder's card material -> the postcard that wears it
var _standing: Dictionary = {}  # folder -> how many of its blocks are in the field
var _left: Dictionary = {}  # folder -> since when it has none (ms)
var _known := 0  # plants the lists were built for: the blocks of the later ones wait, with nothing in them
var _buf: Dictionary = {}
var _uset := RID()
var _shader := RID()
var _pipe := RID()
var _sun_look_msec := -100000
var _carpet := Vector3.ZERO  # where the canopy's trees, the giants and the carpet end (m)
var _near_mats: Array[ShaderMaterial] = []
var _worn: Dictionary = {}  # [a folder's material, its place in the order] -> the same in that place
var _card_mats: Array[ShaderMaterial] = []
var _ground_mats: Array[ShaderMaterial] = []  # what the far trees' shadows on the ground wear (foliage_shade.gdshader)
var _layer_mask := 1
var _beams := RID()
var _scars: Array[Dictionary] = []  # the crashes whose plants are in the field
var _scars_seen := -1  # NovaScars.version they were read at
var _scars_at := Vector3.INF
var _trial: Dictionary = {}  # what the great cyclone has done here (WaterWeather.trial_at), {} nothing
var _trial_t := -1.0e12
var _trial_at := Vector3.INF
var _falls: Dictionary = {}  # which way it throws them (Cyclone.falls), and where that was asked
var _bare: Dictionary = {}  # the chunks whose shadow is put out (_quiet_ground): instance id -> true
var _cover := 0.0  # how closed the canopy is over the camera (COVER_FEET)
var _cover_to := 0.0
var _wooded := false  # trees stand within FOREST_M of the camera
var _beams_mesh: QuadMesh = null
var _beams_mat: ShaderMaterial = null
var _beams_on := true
## Under rock (a cave behind a fall, RiverWater): 0 outside, 1 in it; no shaft of the canopy comes there.
var in_rock := 0.0
var _gaps: Texture2D = load("res://scenes/planet/nova/foliage/foliage_gaps.png")
var _ground := Transform3D()  # east, up, north, and where they are counted from, in the parent's frame
var _ground_known := false
var _laid := Vector2.ZERO  # where in it the camera was when it was laid
var _gaps_frame := Transform2D()  # from it to the openings' pattern, east and north on the planet (GAPS_AT)
var _feet_at := Vector3.INF
var _feet_msec := -100000
var _quiet_msec := -100000
var _feet_cells: Dictionary = {}  # Vector3i (CELL_M) -> {block id: true}: those with feet
var _wood_cells: Dictionary = {}  # Vector3i (FOREST_M) -> {block id: true}: the trees'
var _feet_wide := 0.0  # the largest ball of the blocks with feet (m)
var _eye_env: Environment = null
var _eye_base := 1.0
var _eye_gain := 1.0
var _plane := Vector3(0.0, -1000.0, 0.0)  # the ground there: slope east, height, slope north (over _ground)
var _plane_to := Vector3(0.0, -1000.0, 0.0)


## Whether this machine can draw a field: a RenderingDevice (Forward+ or Mobile), not a server.
static func usable() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_rendering_device() != null


## The field of the chunks under [param parent], made on the first plant.
static func at(parent: Node) -> Node3D:
	var known: Variant = parent.get_meta(FIELD_META) if parent.has_meta(FIELD_META) else null
	if is_instance_valid(known):
		return known
	var field: Node3D = (load("res://scenes/planet/nova/foliage/foliage_field.gd") as GDScript).new()
	field.name = "FoliageField"
	parent.set_meta(FIELD_META, field)
	parent.add_child(field)
	return field


func _init() -> void:
	process_priority = 1000  # after the camera has moved
	add_to_group(FIELDS)
	_pages.resize(MAX_PAGES * 32)


## Plants of the model at [param path], as the scatter's rows ([param rows], ROW floats each, round [param at] in the
## parent's frame), drawn as far as [param view] (m) until [method remove_block] of the same [param id].
func add_block(id: int, path: String, rows: PackedFloat32Array, spot: Vector3, view: float, layers: int = 1) -> void:
	@warning_ignore("integer_division")
	var n := rows.size() / ROW
	if n == 0 or _blocks.has(id):
		return
	if not _plant_index.has(path):
		var p := Library.plant(path)
		if p.is_empty():
			return
		_plant_index[path] = _plants.size()
		_plants.append(p)
		_views.append(0.0)
		_lists_stale = true
	if view > _views[_plant_index[path]]:
		_views[_plant_index[path]] = view
		_lists_stale = true
	if _blocks.is_empty() and _plants.size() <= 1:
		_anchor = spot
	_layer_mask = layers
	@warning_ignore("integer_division")
	var need := (n + PAGE - 1) / PAGE
	var pages := PackedInt32Array()
	for i in need:
		if not _free.is_empty():
			pages.append(_free[_free.size() - 1])
			_free.resize(_free.size() - 1)
		elif _top < MAX_PAGES:
			pages.append(_top)
			_top += 1
		else:
			break
	var bytes := rows.to_byte_array()
	var info: Dictionary = _plants[_plant_index[path]].info
	var high := float(info.hauteur) * 1.6
	var wide := float(info.rayon_h) * 1.6
	# The sphere round the block: a plant in eight says where it lies, the margin holds the others.
	var box := AABB(Vector3(rows[3], rows[7], rows[11]), Vector3.ZERO)
	for k in range(0, n, 8):
		box = box.expand(Vector3(rows[k * ROW + 3], rows[k * ROW + 7], rows[k * ROW + 11]))
	var middle := box.get_center()
	var ball := Vector4(middle.x, middle.y, middle.z, box.size.length() * 0.5 + maxf(high, wide) + 25.0)
	for i in pages.size():
		var from := i * PAGE
		_uploads.append([pages[i] * PAGE * ROW_BYTES, bytes.slice(from * ROW_BYTES, mini(from + PAGE, n) * ROW_BYTES)])
	var closed: bool = not info.get("epars", false)  # a forest, that has an undergrowth; not a scattered plant
	_blocks[id] = {"at": spot, "plant": _plant_index[path], "pages": pages, "n": n, "ball": ball,
			"feet": _feet(rows, n, str(info.etage)) if closed else PackedVector3Array(),
			"wood": closed and str(info.etage) in WOODS, "missing": 0}
	if str(info.etage) in WOODS:
		_blocks[id].merge({"since": Time.get_ticks_msec(), "going": false, "missing": 127}, true)
		_fading[id] = true
	_say_block(_blocks[id])
	_keep_cell(id, _blocks[id], true)
	var dir := path.get_base_dir()
	_standing[dir] = int(_standing.get(dir, 0)) + 1
	_left.erase(dir)


static func _cell(p: Vector3, wide: float) -> Vector3i:
	return Vector3i((p / wide).floor())


## Block [param id] into the cells _find_ground looks in, or out of them.
func _keep_cell(id: int, b: Dictionary, there: bool) -> void:
	var middle: Vector3 = b.at + Vector3(b.ball.x, b.ball.y, b.ball.z)
	for of: Array in [[_feet_cells, CELL_M, not (b.feet as PackedVector3Array).is_empty()], [_wood_cells, FOREST_M, b.wood]]:
		if not of[2]:
			continue
		var cells: Dictionary = of[0]
		var cell := _cell(middle, of[1])
		if there:
			(cells.get_or_add(cell, {}) as Dictionary)[id] = true
		elif cells.has(cell):
			(cells[cell] as Dictionary).erase(id)
			if (cells[cell] as Dictionary).is_empty():
				cells.erase(cell)
	if there and not (b.feet as PackedVector3Array).is_empty():
		_feet_wide = maxf(_feet_wide, b.ball.w)


## Does a tree stand within FOREST_M of [param eye]?
func _woods_near(eye: Vector3) -> bool:
	var middle := _cell(eye, FOREST_M)
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				for id: int in _wood_cells.get(middle + Vector3i(x, y, z), {}):
					var b: Dictionary = _blocks[id]
					if (b.at + Vector3(b.ball.x, b.ball.y, b.ball.z)).distance_to(eye) - float(b.ball.w) < FOREST_M:
						return true
	return false


## Where a few of a block's plants stand, for the ground's height (_find_ground).
func _feet(rows: PackedFloat32Array, n: int, storey: String) -> PackedVector3Array:
	var out := PackedVector3Array()
	if storey in ["canopee", "sous_etage"]:
		for k in range(0, n, 4):
			out.append(Vector3(rows[k * ROW + 3], rows[k * ROW + 7], rows[k * ROW + 11]))
	return out


## Graphics > Terrain distance ([param mult]): every plant is drawn that much farther, or nearer.
func set_reach(mult: float) -> void:
	if not is_equal_approx(mult, _reach):
		_reach = mult
		_lists_stale = true


func remove_block(id: int) -> void:
	var b: Dictionary = _blocks.get(id, {})
	if b.is_empty():
		return
	_keep_cell(id, b, false)
	_blocks.erase(id)
	_fading.erase(id)
	for p: int in b.pages:
		_pages.encode_u32(p * 32 + 12, 0)  # no plant in it
		_free.append(p)
	_pages_dirty = true
	var dir := str(_plants[b.plant].path).get_base_dir()
	_standing[dir] = int(_standing[dir]) - 1
	if _standing[dir] == 0:
		_left[dir] = Time.get_ticks_msec()


## The folders left for LEFT_MS go: their plants, the lists made for them on the card and their pictures. Not while the lists of a
## new plant are being made: the card knows the plants by their place among them, which changes here.
func _leave() -> void:
	if _lists_stale or _known < _plants.size():
		return
	var now := Time.get_ticks_msec()
	var gone := _left.keys().filter(func(dir: String) -> bool: return now - int(_left[dir]) >= LEFT_MS)
	if gone.is_empty():
		return
	var plants := _plants
	var views := _views
	var places := PackedInt32Array()  # where each plant is now
	_plants = []
	_views = PackedFloat32Array()
	_plant_index.clear()
	for i in plants.size():
		places.append(_plants.size())
		if gone.has(str(plants[i].path).get_base_dir()):
			continue
		_plant_index[plants[i].path] = _plants.size()
		_plants.append(plants[i])
		_views.append(views[i])
	for dir: String in gone:
		_left.erase(dir)
		_standing.erase(dir)
	for b: Dictionary in _blocks.values():
		b.plant = places[b.plant]
	_drop_unwanted()
	_known = 0
	if _plants.is_empty():
		_put_away()
		_ground = Transform3D()  # laid flat again where the next forest is
		_ground_known = false
		_feet_at = Vector3.INF
		_laid = Vector2.ZERO
	else:
		_build_lists()
	var others := get_tree().get_nodes_in_group(FIELDS).filter(func(f: Node) -> bool: return f != self)
	for dir: String in gone:
		if not others.any(func(f: Node) -> bool: return f._standing.has(dir)):
			Library.undress(dir)


## Frees the lists and the materials made for plants that are no longer among _plants.
func _drop_unwanted() -> void:
	var folders := {}
	for p in _plants:
		for mat: Material in [p.near, p.card, p.ground]:
			folders[mat] = true
	for made: Dictionary in [_card_meshes, _worn]:
		for key: Variant in made.keys():
			if not folders.has(key[0] if key is Array else key):
				made.erase(key)
	var wanted := {}
	for w in _wanted():
		wanted[[w[0], w[1], w[2], _layer_mask]] = true
	for key: Array in _pool.keys():
		if not wanted.has(key):
			RenderingServer.free_rid(_pool[key].instance)
			RenderingServer.free_rid(_pool[key].multimesh)
			_pool.erase(key)


## [method remove_block], pixel by pixel for the trees (FADE_MS).
func let_go(id: int) -> void:
	var b: Dictionary = _blocks.get(id, {})
	if not b.has("since"):
		remove_block(id)
	elif not b.going:
		b.since = Time.get_ticks_msec()
		b.going = true
		_fading[id] = true


## The blocks that come or go, a little more.
func _fade() -> void:
	var now := Time.get_ticks_msec()
	for id: int in _fading.keys():
		var b: Dictionary = _blocks[id]
		var t := clampf(float(now - int(b.since)) / FADE_MS, 0.0, 1.0)
		if b.going and t >= 1.0:
			remove_block(id)
			continue
		b.missing = roundi(127.0 * (t if b.going else 1.0 - t))
		for i in (b.pages as PackedInt32Array).size():
			_say_count(b, i)
		if t >= 1.0:
			_fading.erase(id)
		_pages_dirty = true


## The crashes near [param eye], read again when one is added or the eye has gone far; the blocks they went through are marked.
func _find_scars(eye: Vector3) -> void:
	if _scars_seen == Scars.version and eye.distance_to(_scars_at) < SCARS_STEP_M:
		return
	_scars_at = eye
	var before := _scars
	_scars = Scars.near("", eye, SCARS_M)
	if _scars_seen != Scars.version or before != _scars:
		for b: Dictionary in _blocks.values():
			_say_block(b)
	_scars_seen = Scars.version


func _scarred(b: Dictionary) -> bool:
	var middle: Vector3 = b.at + Vector3(b.ball.x, b.ball.y, b.ball.z)
	for s in _scars:
		if (s.middle as Vector3).distance_to(middle) < float(s.reach) + float(b.ball.w):
			return true
	return false


func _say_block(b: Dictionary) -> void:
	var off := Vector3(b.at - _anchor)
	b.mark = 0x8000 if _scarred(b) else 0
	for i in (b.pages as PackedInt32Array).size():
		var o: int = b.pages[i] * 32
		_pages.encode_float(o, off.x)
		_pages.encode_float(o + 4, off.y)
		_pages.encode_float(o + 8, off.z)
		_say_count(b, i)
		var ball: Vector4 = b.ball
		_pages.encode_float(o + 16, off.x + ball.x)
		_pages.encode_float(o + 20, off.y + ball.y)
		_pages.encode_float(o + 24, off.z + ball.z)
		_pages.encode_float(o + 28, ball.w)
	_pages_dirty = true


func _say_count(b: Dictionary, i: int) -> void:
	var n := mini(PAGE, int(b.n) - i * PAGE) if int(b.plant) < _known else 0
	_pages.encode_u32(b.pages[i] * 32 + 12, int(b.plant) << 16 | int(b.mark) | int(b.missing) << 8 | n)


func _process(_delta: float) -> void:
	Scars.tick(Globals.reference_time())
	var cam := get_viewport().get_camera_3d()
	if cam == null or _plants.is_empty():
		return
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
		if _rd == null:
			set_process(false)
			return
	if not _left.is_empty():
		_leave()
	if _plants.is_empty():
		return
	if _lists_stale and _made_ready():
		_build_lists()
	if _lists.is_empty():
		return
	var frame: Transform3D = (get_parent() as Node3D).global_transform
	var inv := frame.affine_inverse()
	var eye := inv * cam.global_position
	var moved := eye.distance_to(_anchor) > ANCHOR_STEP_M
	if moved:
		_anchor = eye
		for b: Dictionary in _blocks.values():
			_say_block(b)
	position = _anchor
	_find_scars(eye)
	_fade()
	var segs := Scars.segments(_scars, _anchor)
	@warning_ignore("integer_division")
	var n_segs := segs.size() / 20
	var place := frame * Transform3D(Basis.IDENTITY, _anchor)
	for l in _lists:
		RenderingServer.instance_set_transform(l.instance, place)
		if moved:  # the plants did not move: taken for a motion, the step threw away a frame of the anti-aliasing, and every tree flashed
			RenderingServer.instance_teleport(l.instance)
		if l.shadow:
			RenderingServer.instance_set_custom_aabb(l.instance, AABB(eye - _anchor - Vector3.ONE * l.box, Vector3.ONE * 2.0 * l.box))
	# The camera's planes from the anchor.
	var data := PackedFloat32Array()
	var to_local := place.affine_inverse()
	for plane: Plane in cam.get_frustum():
		var q := to_local * plane
		data.append_array([q.normal.x, q.normal.y, q.normal.z, q.d])
	data.resize(24)
	var e := Vector3(eye - _anchor)
	var size := get_viewport().get_visible_rect().size
	# A finer picture asks for finer plants, less than its lines say: at 1440 a tree's photograph (256 px) still comes in no larger
	# than it is, and the anti-aliasing blends what is finer than a pixel. A zoom asks for all of it.
	var fine := maxf(size.y * get_viewport().scaling_3d_scale, 1.0) / 900.0
	var lens := (sqrt(fine) if fine > 1.0 else fine) * (tan(deg_to_rad(37.5)) / maxf(tan(deg_to_rad(cam.fov * 0.5)), 0.02))
	data.append_array([e.x, e.y, e.z, clampf(lens, 0.6, 4.0) * lens_by, float(n_segs), 1.0, 0.0, nearer])
	data.append_array(_blown(eye))
	for m in _near_mats:
		m.set_shader_parameter("carpet", Vector4(_carpet.x, _carpet.y, _carpet.z, nearer))
	_light(frame, eye)
	_under_canopy(frame, eye, cam)
	_pierce(frame, eye, segs, n_segs)
	var uploads := _uploads
	_uploads = []
	var pages := _pages.slice(0, _top * 32) if _pages_dirty else PackedByteArray()
	_pages_dirty = false
	RenderingServer.call_on_render_thread(_sort.bind(data.to_byte_array(), uploads, pages, segs.to_byte_array(), _top, _lists.size()))


## What the great cyclone has done to the trees round [param eye], for the graphics card (foliage_cull.glsl, blown): 16 floats.
func _blown(eye: Vector3) -> PackedFloat32Array:
	var t := ClimateWeather.now()
	if absf(t - _trial_t) > TRIAL_EVERY_S:
		_trial_t = t
		_trial_at = eye
		var planet := Planet.of(self)
		var weather := planet.current_weather_source() as WaterWeather if planet != null else null
		_trial = weather.trial_at(planet, eye.normalized(), t) if weather != null else {}
		if not _trial.is_empty() and (not is_same(_falls.get("way"), _trial.way) or eye.distance_to(_falls.at) > TRIAL_STEP_M):
			_falls = Cyclone.falls(_trial.way, eye.normalized(), weather.profile.radius_m)
			_falls.merge({"way": _trial.way, "at": eye})
	var out := PackedFloat32Array()
	out.resize(16)
	if _trial.is_empty():
		return out
	var slope: Vector3 = _trial.slope
	var tried := Cyclone.tried(_trial, t - _trial_t, eye - _trial_at, _falls.most)
	var first: Vector3 = _falls.first
	var last: Vector3 = _falls.last
	return PackedFloat32Array([first.x, first.y, first.z, tried.x, slope.x, slope.y, slope.z, _trial.rate, last.x, last.y, last.z,
			_falls.most, tried.y, Cyclone.LIE_S, Cyclone.REGROW_S, 0.0])


## The crashes, told to the far carpet's shader: from the eye, in the world's axes.
func _pierce(frame: Transform3D, eye: Vector3, segs: PackedFloat32Array, n: int) -> void:
	for m in _near_mats:
		m.set_shader_parameter("scar_n", n)
	if n == 0:
		return
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	var c := PackedVector4Array()
	var from := Vector3(_anchor - eye)
	for i in n:
		var o := i * 20
		var p := frame.basis * (Vector3(segs[o], segs[o + 1], segs[o + 2]) + from)
		var q := frame.basis * (Vector3(segs[o + 4], segs[o + 5], segs[o + 6]) + from)
		var back := segs[o + 17] > 0.0 and segs[o + 12] > segs[o + 17] + segs[o + 18] * 0.5  # grown again
		var high := (segs[o + 14] + segs[o + 15]) * 0.5 > 22.0  # it only brushed the crowns there
		a.append(Vector4(p.x, p.y, p.z, segs[o + 3]))
		b.append(Vector4(q.x, q.y, q.z, segs[o + 7]))
		c.append(Vector4(segs[o + 12], segs[o + 13], 0.0 if back or high else segs[o + 11], segs[o + 16]))
	for v: PackedVector4Array in [a, b, c]:
		v.resize(Scars.MAX_SEGMENTS)
	var up := (frame.basis * eye).normalized() if eye.length() > 100000.0 else Vector3.UP
	for m in _near_mats:
		m.set_shader_parameter("scar_a", a)
		m.set_shader_parameter("scar_b", b)
		m.set_shader_parameter("scar_c", c)
		m.set_shader_parameter("scar_up", up)


## Where the rivers run round the eye (RiverWater, every frame): the far carpet opens over them (foliage.gdshader).
func open_rivers(values: Dictionary) -> void:
	for m in _near_mats:
		for n: StringName in values:
			# Only what has changed: a texture set again, even the same, has the renderer lay out every instance of the material anew.
			if m.get_shader_parameter(n) != values[n]:
				m.set_shader_parameter(n, values[n])


## The far trees' shadows on the ground: which way they fall, and how much of the light they take, the sun's share of it.
func _lay_shades(way: Vector3, direct: float, all: float) -> void:
	for m in _ground_mats:
		m.set_shader_parameter("sun_to", way)
		m.set_shader_parameter("dark", lerpf(SHADE_DARK.x, SHADE_DARK.y, clampf(direct / maxf(all, 1e-4), 0.0, 1.0)))


## How much of the light on the crowns their leaves pass on (under_light, foliage.gdshaderinc), given the sun's [param direct] and the
## sky's [param soft]: a whole sky lights a crown from all round, where the sun lights one side.
static func leaf_light(direct: Color, soft: Color) -> float:
	var s := soft.get_luminance()
	return UNDER_LIGHT * lerpf(1.0, UNDER_CLOUDS, s / maxf(s + direct.get_luminance(), 1e-4))


## What the crowns get, the sun's [param direct] and the sky's: day_light, and under_light with it. A cloud before the sun leaves the
## light of the blue sky, that the sun's own stands for as long as it shines.
func _set_leaf_light(direct: Color) -> Vector3:
	var soft := CloudSky.soft_light + CloudSky.open_light
	var to := leaf_light(direct, soft)
	for m in _near_mats + _card_mats:
		m.set_shader_parameter("under_light", to)
	return Vector3(direct.r + soft.r, direct.g + soft.g, direct.b + soft.b)


## The sun while it shines, else the brightest light there is, null without any. A moon only stands in for the sun, so the look for
## the sun goes on: kept for as long as it was up, the moon left the forest black by day once a storm had passed. A look goes through
## the whole scene (2.5 ms for 20 000 nodes): one a second at most, and none while the sun shines.
func _find_sun() -> void:
	if not is_instance_valid(sun) or not sun.is_visible_in_tree():
		sun = null
	var now := Time.get_ticks_msec()
	if (sun == null or sun.is_in_group(MOON_LIGHT_GROUP)) and now - _sun_look_msec >= DayLight.SUN_EVERY_MS:
		_sun_look_msec = now
		sun = DayLight.brightest_sun(self)


## The sun on the crowns, for the shade under them.
func _light(frame: Transform3D, eye: Vector3) -> void:
	_find_sun()
	if sun == null:  # night, or a closed ceiling of cloud: the sun is put out
		var sky := _set_leaf_light(Color.BLACK)
		_lay_shades(Vector3.UP if eye.length() < 100000.0 else (frame.basis * eye).normalized(), 0.0, 1.0)
		for m in _ground_mats:
			m.set_shader_parameter("day_light", sky)
		for m in _near_mats + _card_mats + KarstTower.wearers():
			m.set_shader_parameter("day_light", sky)
			m.set_shader_parameter("wind", CloudSky.wind)
		return
	var up := (frame.basis * eye).normalized() if eye.length() > 100000.0 else Vector3.UP
	var high := clampf(sun.global_basis.z.normalized().dot(up) * 1.6 + 0.06, 0.0, 1.0)
	var direct := sun.light_color.srgb_to_linear() * minf(sun.light_energy, 4.0) * high
	var c := _set_leaf_light(direct)
	_lay_shades(sun.global_basis.z.normalized(), direct.get_luminance(), Color(c.x, c.y, c.z).get_luminance())
	for m in _ground_mats:
		m.set_shader_parameter("day_light", c)
	for m in _near_mats + _card_mats + KarstTower.wearers():
		m.set_shader_parameter("day_light", c)
		m.set_shader_parameter("sun_to", sun.global_basis.z.normalized())
		m.set_shader_parameter("wind", CloudSky.wind)


## Which turn of the grain the fades are drawn with: another one every frame when [param view] averages its frames, else always the
## same one, which would crawl.
static func grain_turn(view: Viewport) -> int:
	var averaged := view.use_taa or view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2
	return Engine.get_process_frames() % 64 if averaged else 0


## The shafts and pools of light under the crowns: where the eye is over the ground, in a frame that does not move with it.
func _under_canopy(frame: Transform3D, eye: Vector3, cam: Camera3D) -> void:
	if eye.distance_to(_feet_at) > FEET_STEP_M or Time.get_ticks_msec() - _feet_msec > FEET_EVERY_MS:
		_feet_msec = Time.get_ticks_msec()
		_find_ground(eye)
	if Time.get_ticks_msec() - _quiet_msec > QUIET_EVERY_MS:
		_quiet_msec = Time.get_ticks_msec()
		_quiet_ground(_wooded)
	forest = move_toward(forest, 1.0 if _wooded else 0.0, get_process_delta_time() * 0.4)
	var e := _ground.affine_inverse() * eye
	_plane = _plane.lerp(_plane_to, 0.08) if absf((_plane - _plane_to).dot(Vector3(e.x, 1.0, e.z))) < 20.0 else _plane_to
	var high := e.y - (_plane.y + _plane.x * e.x + _plane.z * e.z)
	_cover = move_toward(_cover, _cover_to, get_process_delta_time() * 0.7)
	roofed = _cover * (1.0 - smoothstep(BEAMS_UNDER_M.x, BEAMS_UNDER_M.y, high)) if _ground_known else 0.0
	var lit := is_instance_valid(sun) and sun.is_visible_in_tree()
	var strength := _cover * (1.0 - smoothstep(BEAMS_UNDER_M.x, BEAMS_UNDER_M.y, high)) if _ground_known and lit and _beams_on else 0.0
	if _beams_mat == null:
		_beams_mat = ShaderMaterial.new()
		_beams_mat.shader = load("res://scenes/planet/nova/foliage/foliage_beams.gdshader")
		_beams_mat.set_shader_parameter("gaps", _gaps)
		_beams_mat.render_priority = -99  # just after the air (AtmosphereRenderer's pass rewrites the screen)
		_beams_mesh = QuadMesh.new()
		_beams_mesh.size = Vector2.ONE
		_beams_mesh.material = _beams_mat
	if not _beams.is_valid():
		_beams = RenderingServer.instance_create2(_beams_mesh.get_rid(), get_world_3d().scenario)
		RenderingServer.instance_set_ignore_culling(_beams, true)
		RenderingServer.instance_set_pivot_data(_beams, 1.0e6, false)  # over the far trees' shadows, of the same priority
		RenderingServer.instance_set_layer_mask(_beams, _layer_mask)
		RenderingServer.instance_geometry_set_cast_shadows_setting(_beams, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_set_visible(_beams, strength > 0.0)
	_open_eye(strength)
	if strength <= 0.0 and _ground != Transform3D() and Vector2(e.x, e.z).distance_to(_laid) > LAY_STEP_M:
		e = _lay_again(eye, Vector3(e.x, high if _ground_known else 0.0, e.z))
	if high > GAPS_SET_OVER_M or not _ground_known:
		_gaps_frame = _openings(eye, _ground.basis, Vector2(e.x, e.z))
	var to_ground := (frame.basis * _ground.basis).inverse()
	var values := {"to_ground": to_ground, "eye_ground": Vector3(e.x, high if _ground_known else 1000.0, e.z),
			"ground_slope": Vector2(_plane.x, _plane.z), "gaps_shift": _gaps_frame.origin,
			"gaps_axes": Vector4(_gaps_frame.x.x, _gaps_frame.x.y, _gaps_frame.y.x, _gaps_frame.y.y)}
	if lit:
		values["sun_ground"] = (to_ground * sun.global_basis.z).normalized()
	var turn := grain_turn(get_viewport())
	values["fade_turn"] = Vector2.ONE * 5.588238 * turn
	for m in _near_mats + _card_mats + KarstTower.wearers():
		for k: String in values:
			m.set_shader_parameter(k, values[k])
	if strength > 0.0:
		RenderingServer.instance_set_transform(_beams, Transform3D(Basis.IDENTITY, cam.global_position))
		values["day_light"] = _near_mats[0].get_shader_parameter("day_light")
		values["strength"] = strength * (1.0 - in_rock)
		values["jitter"] = fmod(turn * 0.618034, 1.0)
		for k: String in values:
			_beams_mat.set_shader_parameter(k, values[k])


## The ground's frame, flat under [param eye] again, which keeps its place [param e] in it but for whole turns of the patterns (its
## new place is given back): begun anew instead, the mist over the forest changed shape at once in mid-flight (2026-12-23).
func _lay_again(eye: Vector3, e: Vector3) -> Vector3:
	var up := eye.normalized() if eye.length() > 100000.0 else Vector3.UP
	var east := _ground.basis.x.slide(up).normalized()
	var axes := Basis(east, up, east.cross(up))
	var there := Vector3(fposmod(e.x, MIST_TURN_M), e.y, fposmod(e.z, MIST_TURN_M))
	_gaps_frame.origin = (_gaps_frame * Vector2(e.x - there.x, e.z - there.z)).posmod(GAPS_TURN_M)
	_ground = Transform3D(axes, eye - axes * there)
	_plane = Vector3.ZERO
	_plane_to = Vector3.ZERO
	_laid = Vector2(there.x, there.z)
	_feet_at = Vector3.INF
	return there


## The openings' pattern seen from the ground's frame [param axes], where [param eye] stands at [param e]: metres east and north.
func _openings(eye: Vector3, axes: Basis, e: Vector2) -> Transform2D:
	var east := Vector3.RIGHT
	var north := Vector3.BACK
	var there := Vector2(eye.x, eye.z)
	if eye.length() > 100000.0:
		var up := eye.normalized()
		var lat := asin(up.y)
		there = Vector2(atan2(eye.z, eye.x) * cos(snappedf(lat, 0.005)), lat) * eye.length()
		if absf(up.y) < 0.9999:
			east = Vector3(-up.z, 0.0, up.x).normalized()
			north = (Vector3.UP - up * up.y).normalized()
	var to := Transform2D(Vector2(east.dot(axes.x), north.dot(axes.x)), Vector2(east.dot(axes.z), north.dot(axes.z)), Vector2.ZERO)
	to.origin = (there + GAPS_AT - to * e).posmod(GAPS_TURN_M)
	return to


## The ground under a forest lies in the trees' shade: its own chunks, hundreds of meshes drawn again in each of the sun's shadow
## maps, throw none while [param quiet] (1.6 ms of 8.6 at 1080p in the undergrowth, RTX 4080).
func _quiet_ground(quiet: bool) -> void:
	if quiet:
		if _bare.size() > 2000:  # the chunks gone since
			for id: int in _bare.keys():
				if not is_instance_id_valid(id):
					_bare.erase(id)
		for node in get_parent().get_children():
			var chunk := node as MeshInstance3D
			if chunk != null and chunk.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
				chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				_bare[chunk.get_instance_id()] = true
	elif not _bare.is_empty():
		for id: int in _bare:
			var chunk := instance_from_id(id) as MeshInstance3D
			if chunk != null:
				chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_bare.clear()


func _open_eye(under: float) -> void:
	var env := get_world_3d().environment
	if env != _eye_env:
		_close_eye()
		_eye_env = env
		_eye_base = env.tonemap_exposure if env != null else 1.0
	if env == null:
		return
	var day: Vector3 = _near_mats[0].get_shader_parameter("day_light")
	var lum := day.dot(Vector3(0.3, 0.6, 0.1))
	var gain := clampf(pow(EYE_REF / maxf(lum, 0.01), EYE_POWER), 1.0, lerpf(EYE_MOST.x, EYE_MOST.y, under))
	gain = maxf(lerpf(1.0, gain, forest * smoothstep(0.03, 0.20, lum)), CloudSky.eye_opens)
	_eye_gain = lerpf(_eye_gain, gain, 1.0 - exp(-get_process_delta_time() / 0.9))
	env.tonemap_exposure = _eye_base * _eye_gain


func _close_eye() -> void:
	if _eye_env != null:
		_eye_env.tonemap_exposure = _eye_base
	_eye_env = null
	_eye_gain = 1.0


## The plane of the ground round [param eye]: least squares over the feet of the trees near it.
func _find_ground(eye: Vector3) -> void:
	_feet_at = eye
	if _ground == Transform3D():
		var up := eye.normalized() if eye.length() > 100000.0 else Vector3.UP
		var east := (Vector3.BACK if absf(up.z) < 0.9 else Vector3.RIGHT).cross(up).normalized() * -1.0
		_ground = Transform3D(Basis(east, up, east.cross(up)), eye)
	var inv := _ground.affine_inverse()
	var e := inv * eye
	var n := 0.0
	var s := Vector3.ZERO
	var pts := PackedVector3Array()
	var over := 0
	_wooded = _woods_near(eye)
	var near: Array[Dictionary] = []
	var from := _cell(eye - Vector3.ONE * (FEET_M + _feet_wide), CELL_M)
	var to := _cell(eye + Vector3.ONE * (FEET_M + _feet_wide), CELL_M)
	for z in range(from.z, to.z + 1):
		for y in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				for id: int in _feet_cells.get(Vector3i(x, y, z), {}):
					near.append(_blocks[id])
	for b in near:
		var ball: Vector4 = b.ball
		if (b.at + Vector3(ball.x, ball.y, ball.z)).distance_to(eye) - ball.w > FEET_M:
			continue
		for f: Vector3 in b.feet:
			var p: Vector3 = inv * (b.at + f)
			if Vector2(p.x - e.x, p.z - e.z).length() < FEET_M:
				pts.append(p)
				if Vector2(p.x - e.x, p.z - e.z).length() < COVER_M and not Scars.felled(_scars, b.at + f):
					over += 1
				s += p
				n += 1.0
	var down := clampf((float(_trial.get("top", 0.0)) - Cyclone.HOLD_LEAST) / Cyclone.HOLD_MORE, 0.0, 1.0)  # blown down
	_cover_to = smoothstep(COVER_FEET.x, COVER_FEET.y, over * (1.0 - down))
	if n < 6.0:
		_feet_at = Vector3.INF if _blocks.is_empty() else eye
		return
	s /= n
	var xx := 1.0
	var zz := 1.0
	var xz := 0.0
	var xy := 0.0
	var zy := 0.0
	for p in pts:
		var d := p - s
		xx += d.x * d.x
		zz += d.z * d.z
		xz += d.x * d.z
		xy += d.x * d.y
		zy += d.z * d.y
	var det := maxf(xx * zz - xz * xz, 1e-3)
	var slope := Vector2((xy * zz - zy * xz) / det, (zy * xx - xy * xz) / det).limit_length(0.8)
	_plane_to = Vector3(slope.x, s.y - slope.x * s.x - slope.y * s.z, slope.y)
	if not _ground_known:
		_plane = _plane_to
	_ground_known = true


func _exit_tree() -> void:
	_put_away()


## Gives back all that is on the card, and what the forest does to the scene: made again with the next plant.
func _put_away() -> void:
	forest = 0.0
	roofed = 0.0
	_quiet_ground(false)
	_close_eye()
	if _beams.is_valid():
		RenderingServer.free_rid(_beams)
		_beams = RID()
	RenderingServer.call_on_render_thread(_free_all.bind(_buf.values(), _shader))
	_buf = {}
	_shader = RID()
	_uset = RID()
	_pipe = RID()
	_free_lists()
	for made: Array[ShaderMaterial] in [_near_mats, _card_mats, _ground_mats]:
		made.clear()
	_lists_stale = true
	_rd = null
	set_process(true)


func _free_all(buffers: Array, shader: RID) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	for b: RID in buffers:
		if b.is_valid():
			rd.free_rid(b)
	if shader.is_valid():
		rd.free_rid(shader)


func _free_lists() -> void:
	for l: Dictionary in _pool.values():
		RenderingServer.free_rid(l.instance)
		RenderingServer.free_rid(l.multimesh)
	_pool.clear()
	_lists.clear()
	_known = 0


## The next of _lists: the one made for it (_made_ready), or a new one.
func _add_list(mesh: Mesh, most: int, shadow: bool) -> int:
	var l := _list_of(mesh, most, shadow)
	l["from"] = 0 if _lists.is_empty() else int(_lists[-1].from) + int(_lists[-1].most)
	_lists.append(l)
	return _lists.size() - 1


## What each plant wants drawn: [mesh, most, shadow], as _build_lists asks for them.
func _wanted() -> Array:
	var out := []
	for p in _plants:
		out.append([_card_mesh(p.card), MAX_CARDS, false])
		if p.ground != null:
			out.append([_card_mesh(p.ground), MAX_CARDS, false])
		var levels := (p.meshes as Array).size()
		for i in levels:
			out.append([p.meshes[i], _max_near(p.info, i + 4 - levels), false])
		if _shade_m(p.info) > 0.0:
			out.append([shade_mesh(p), MAX_SHADOW, true])
	return out


## Makes the lists still missing, for LISTS_MS; whether all are there, and the plants' pictures with them (asked for here,
## each folder's when its first plant comes). Until then the field goes on with those it has.
func _made_ready() -> bool:
	var t0 := Time.get_ticks_usec()
	var dressed := true
	for p in _plants:
		dressed = Library.dressed(p) and dressed
	for w: Array in _wanted():
		if _pool.has([w[0], w[1], w[2], _layer_mask]):
			continue
		if Time.get_ticks_usec() - t0 > LISTS_MS * 1000.0:
			return false
		RenderingServer.instance_set_visible(_list_of(w[0], w[1], w[2]).instance, false)
	return dressed


## How many plants of a species are drawn at once at [param level]: past it the farthest are left out. A light one that
## covers whole walls (the bushes of the limestone towers) asks for more ("nombre", one a level).
func _max_near(info: Dictionary, level: int) -> int:
	return int((info.nombre as Array)[level]) if info.has("nombre") else MAX_NEAR[level]


func _shade_m(info: Dictionary) -> float:
	return float(info.get("ombre", SHADOW_M.get(str(info.etage), 0.0)))


## What plant [param p] casts its shadow with.
func shade_mesh(p: Dictionary) -> Mesh:
	return p.shade if p.shade != null else p.meshes[1]


func _card_mesh(card: Material) -> Mesh:
	if not _card_meshes.has(card):
		var quad := ArrayMesh.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0), Vector3(-1, -1, 0)])
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
		quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		quad.surface_set_material(0, card)
		_card_meshes[card] = quad
	return _card_meshes[card]


func _list_of(mesh: Mesh, most: int, shadow: bool) -> Dictionary:
	var key := [mesh, most, shadow, _layer_mask]
	if _pool.has(key):
		return _pool[key]
	var mm := RenderingServer.multimesh_create()
	RenderingServer.multimesh_allocate_data(mm, most, RenderingServer.MULTIMESH_TRANSFORM_3D, false, true, true)
	RenderingServer.multimesh_set_mesh(mm, mesh.get_rid())  # after: the draw command is made for the mesh
	RenderingServer.multimesh_set_visible_instances(mm, -1)
	var inst := RenderingServer.instance_create2(mm, get_world_3d().scenario)
	# The card culls plant by plant; the engine only has to believe there is something there (no bounds: no instance).
	RenderingServer.instance_set_custom_aabb(inst, AABB(Vector3.ONE * -30000.0, Vector3.ONE * 60000.0))
	RenderingServer.instance_set_ignore_culling(inst, true)
	RenderingServer.instance_set_layer_mask(inst, _layer_mask)
	RenderingServer.instance_geometry_set_cast_shadows_setting(inst,
			RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY if shadow else RenderingServer.SHADOW_CASTING_SETTING_OFF)
	_pool[key] = {"multimesh": mm, "instance": inst, "mesh": mesh, "most": most, "from": 0, "shadow": shadow,
			"indices": mesh.surface_get_array_index_len(0) if mesh is ArrayMesh else 6}
	return _pool[key]


## One list a model and level, one a model's shadow, one a folder's postcards (their photographs are one image); and what the
## shader must know of each model.
func _build_lists() -> void:
	_lists_stale = false
	_lists.clear()
	_near_mats.clear()
	_card_mats.clear()
	_ground_mats.clear()
	var card_lists := {}  # a folder's card material, or its shadows' -> its list
	for p in _plants:
		for mat: Material in [p.card, p.ground]:
			if mat != null and not card_lists.has(mat):
				card_lists[mat] = _add_list(_card_mesh(mat), MAX_CARDS, false)
				if mat == p.ground:
					_ground_mats.append(mat)
	# Where the far trees end the carpet begins, and where its pieces end the horizon's larger ones do.
	var cards_end := 0.0
	var giants_end := 0.0
	var carpet_end := 0.0
	var carpeted: Array = _plants.filter(func(p: Dictionary) -> bool: return str(p.info.etage) == "lointain").map(
			func(p: Dictionary) -> Material: return p.card)  # the folders that have one: the others' trees end where they end
	for i in _plants.size():
		if not carpeted.is_empty() and not carpeted.has(_plants[i].card):
			continue
		if int(_plants[i].view) >= 0:
			if str(_plants[i].info.etage) == "emergent":
				giants_end = maxf(giants_end, _views[i] * _reach)
			else:
				cards_end = maxf(cards_end, _views[i] * _reach)
		elif str(_plants[i].info.etage) == "lointain":
			carpet_end = maxf(carpet_end, _views[i] * _reach)
	_carpet = Vector3(cards_end, maxf(giants_end, cards_end), carpet_end)
	var models := StreamPeerBuffer.new()
	for index in _plants.size():
		var p: Dictionary = _plants[index]
		if not _near_mats.has(p.near):  # what the shadows wear
			_near_mats.append(p.near)
			_card_mats.append(p.card)
		var info: Dictionary = p.info
		var storey := str(info.etage)
		var tree: bool = int(p.view) >= 0
		var high := float(info.hauteur)
		var mid := high * 0.5
		var ball := Vector2(mid, float(info.rayon_h)).length()
		var view: float = _views[index] * _reach
		var ends := level_ends(p, view)
		var levels := (p.meshes as Array).size()
		var first := _lists.size()
		for i in levels:
			var level := i + 4 - levels
			var list := _add_list(p.meshes[i], _max_near(p.info, level), false)
			var worn := _wear(p.near, DRAWN_FAR.get(storey, DRAWN_CLOSE if level < 2 else DRAWN_NEAR))
			RenderingServer.instance_geometry_set_material_override(_lists[list].instance, worn.get_rid())
		var shade := -1
		var shade_m := _shade_m(info)
		if shade_m > 0.0:
			shade = _add_list(shade_mesh(p), MAX_SHADOW, true)
			_lists[shade]["box"] = maxf(SHADOW_BOX_M, shade_m + 90.0)
		for v: float in [mid, ball, high, float(info.rayon_h), ends[0], ends[1], ends[2], ends[3]]:
			models.put_float(v)
		var on_ground := (int(card_lists[p.ground]) + 1) << 8 if tree and p.ground != null else 0
		for v: int in [first, levels | on_ground, shade if shade >= 0 else 0xFFFFFFFF, int(p.view) + 1]:
			models.put_u32(v)
		var nearest := float({"lointain": maxf(CARPET_FROM * cards_end - 0.71 * 132.0, 1.0),
				"horizon": maxf(HORIZON_FROM * carpet_end - 0.71 * 530.0, 1.0)}.get(storey, 0.0))
		var since: Array = info.get("depuis", [nearest, nearest])  # not drawn nearer than the first, whole from the second on (m)
		for v: float in [view, float(info.get("fondu", 0.0)), float(info.get("arrivee", 0.0)), float(since[1]) - float(since[0]),
				shade_m, float(since[0]), 1.0 if bool(info.get("tronc", false)) else 0.0, float(card_lists[p.card])]:
			models.put_float(v)
	for mat: ShaderMaterial in _near_mats + _card_mats:
		mat.set_shader_parameter("gaps", _gaps)  # once: a texture set again has the renderer lay out all that wears it anew
	for l in _lists:
		RenderingServer.instance_set_visible(l.instance, true)
	for key: Array in _pool.keys():
		if key[3] != _layer_mask:  # drawn on other layers, before
			RenderingServer.free_rid(_pool[key].instance)
			RenderingServer.free_rid(_pool[key].multimesh)
			_pool.erase(key)
	var waited := _known
	_known = _plants.size()
	for b: Dictionary in _blocks.values():
		if int(b.plant) >= waited:
			_say_block(b)
	var lists := StreamPeerBuffer.new()
	for l in _lists:
		for v: int in [l.indices, l.most, l.from, 0]:
			lists.put_u32(v)
	var last: Dictionary = _lists[_lists.size() - 1]
	RenderingServer.call_on_render_thread(_make_buffers.bind(models.data_array, lists.data_array,
			int(last.from) + int(last.most), _lists.size()))


## Where each level of detail of plant [param p] ends (m, at scale 1), the nearest first, when it is drawn as far as [param view]. A
## tree (it has a photograph: view >= 0) changes by its size, the others by their storey.
static func level_ends(p: Dictionary, view: float) -> Array:
	var info: Dictionary = p.info
	var storey := str(info.etage)
	var ends: Array = (STOREY_LEVELS.get(storey, [12.0, 21.0, 36.0]) as Array) + [view]
	if int(p.view) >= 0:
		ends = [TREE_CLOSE_M] + (TREE_LEVELS[storey] as Array).map(func(k: float) -> float: return minf(k * float(info.vue.rayon), view))
		if (p.meshes as Array).size() == 3:
			ends.remove_at(0)
	if info.has("niveaux"):  # its own, one a level (m)
		ends = (info.niveaux as Array).map(func(m: float) -> float: return minf(m, view))
	while ends.size() < 4:
		ends.append(view)
	return ends


## The folder's material [param mat] drawn in the place [param order] (DRAWN_...), told with the others what the frame needs.
func _wear(mat: ShaderMaterial, order: int) -> ShaderMaterial:
	var key := [mat, order]
	if not _worn.has(key):
		_worn[key] = mat.duplicate()
		(_worn[key] as ShaderMaterial).render_priority = order
	if not _near_mats.has(_worn[key]):
		_near_mats.append(_worn[key])
	return _worn[key]


func _make_buffers(models: PackedByteArray, lists: PackedByteArray, places: int, n_lists: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	if not _shader.is_valid():
		_shader = rd.shader_create_from_spirv((load(CULL) as RDShaderFile).get_spirv())
		_pipe = rd.compute_pipeline_create(_shader)
		_buf["plants"] = rd.storage_buffer_create(MAX_PAGES * PAGE * ROW_BYTES)
		_buf["pages"] = rd.storage_buffer_create(MAX_PAGES * 32)
		_buf["kept"] = rd.storage_buffer_create(MAX_PAGES * PAGE * 16)
		_buf["scars"] = rd.storage_buffer_create(Scars.MAX_SEGMENTS * 80)
		_buf["frame"] = rd.storage_buffer_create(192)
	for k: String in ["models", "lists", "counts", "commands", "drawn"]:
		if _buf.has(k):
			rd.free_rid(_buf[k])
	_buf["models"] = rd.storage_buffer_create(models.size(), models)
	_buf["lists"] = rd.storage_buffer_create(lists.size(), lists)
	_buf["counts"] = rd.storage_buffer_create(n_lists * BINS * 4)
	_buf["commands"] = rd.storage_buffer_create(n_lists * 20)
	_buf["drawn"] = rd.storage_buffer_create(places * ROW_BYTES)
	var uniforms: Array[RDUniform] = []
	for k: String in ["plants", "pages", "models", "lists", "kept", "counts", "commands", "drawn", "frame", "scars"]:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = uniforms.size()
		u.add_id(_buf[k])
		uniforms.append(u)
	_uset = rd.uniform_set_create(uniforms, _shader, 0)
	for l in _lists:
		l["rows"] = RenderingServer.multimesh_get_buffer_rd_rid(l.multimesh)
		l["command"] = RenderingServer.multimesh_get_command_buffer_rd_rid(l.multimesh)


## On the render thread, before the frame is drawn.
func _sort(data: PackedByteArray, uploads: Array, pages: PackedByteArray, segs: PackedByteArray, n_pages: int, n_lists: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or not _uset.is_valid() or n_lists != _lists.size():
		return
	for u: Array in uploads:
		rd.buffer_update(_buf.plants, u[0], (u[1] as PackedByteArray).size(), u[1])
	if not pages.is_empty():
		rd.buffer_update(_buf.pages, 0, pages.size(), pages)
	rd.buffer_update(_buf.frame, 0, data.size(), data)
	if not segs.is_empty():
		rd.buffer_update(_buf.scars, 0, segs.size(), segs)
	rd.buffer_clear(_buf.counts, 0, n_lists * BINS * 4)
	if n_pages == 0:
		return
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, _uset, 0)
	for step in 3:
		if step > 0:
			rd.compute_list_add_barrier(cl)
		var push := PackedInt32Array([step, n_lists, 0, 0]).to_byte_array()
		rd.compute_list_set_push_constant(cl, push, push.size())
		rd.compute_list_dispatch(cl, n_pages if step != 1 else ceili(n_lists / 128.0), 1, 1)
	rd.compute_list_end()
	for i in n_lists:
		var l: Dictionary = _lists[i]
		rd.buffer_copy(_buf.drawn, l.rows, int(l.from) * ROW_BYTES, 0, int(l.most) * ROW_BYTES)
		rd.buffer_copy(_buf.commands, l.command, i * 20, 0, 20)


## The blocks whose plants may stand within [param reach] (m) of [param eye], in the chunks' frame: id -> {at, plant, pages…}. Not those
## that wait for their lists, nor those that go (let_go).
func blocks_near(eye: Vector3, reach: float) -> Dictionary:
	var out := {}
	for id: int in _blocks:
		var b: Dictionary = _blocks[id]
		var ball: Vector4 = b.ball
		if int(b.plant) < _known and not b.get("going", false) \
				and ((b.at as Vector3) + Vector3(ball.x, ball.y, ball.z)).distance_to(eye) - ball.w < reach:
			out[id] = b
	return out


## Those of [param blocks] (blocks_near, some frames ago) that are still in the field. One that went keeps the number its plant had:
## another's, or nobody's, once a folder has gone (_leave).
func still_there(blocks: Dictionary) -> Dictionary:
	var out := {}
	for id: int in blocks:
		if is_same(_blocks.get(id), blocks[id]):
			out[id] = blocks[id]
	return out


## Plant number [param number] of a block, as the library has it, and how far it is drawn (m).
func plant(number: int) -> Dictionary:
	return _plants[number]


func view_of(number: int) -> float:
	return _views[number] * _reach


## The rows of block [param id], as add_block got them, read back from the card without waiting: they are kept nowhere else.
## [param done] gets the bytes of a page at a time, some frames later, on the render thread.
func read_rows(id: int, done: Callable) -> void:
	var b: Dictionary = _blocks[id]
	RenderingServer.call_on_render_thread(_read_rows.bind(b.pages, int(b.n), done))


func _read_rows(pages: PackedInt32Array, n: int, done: Callable) -> void:
	for i in pages.size():
		RenderingServer.get_rendering_device().buffer_get_data_async(_buf.plants, done, pages[i] * PAGE * ROW_BYTES,
				mini(PAGE, n - i * PAGE) * ROW_BYTES)


## The light that lives under the canopy, as its plants are told of it (foliage_under).
func shade_light() -> Vector3:
	if _near_mats.is_empty():
		return Vector3.ZERO
	return (_near_mats[0].get_shader_parameter("day_light") as Vector3) * float(_near_mats[0].get_shader_parameter("under_light"))


## What was drawn last frame, for the measures: {list: count}, read back (slow: a stall).
func counts() -> PackedInt32Array:
	var out := PackedInt32Array()
	if _rd == null or not _buf.has("commands"):
		return out
	var raw := _rd.buffer_get_data(_buf.commands).to_int32_array()
	for i in _lists.size():
		out.append(raw[i * 5 + 1])
	return out
