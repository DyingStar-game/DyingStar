class_name HairPortrait
extends RefCounted

## A head of hair, or a beard, seen from close by: several times more hairs than its style's shared mesh has (HairStrands)
## or the head's own (BeardGroom), and thinner, each lying between three of its guide strands and drawn into a lock of them.
##
## The hairs have no vertices of their own: human_hair_portrait.gdshader finds which hair and which point of it a
## vertex is, and places it from two small tables, one of the guides and one of the hairs (HairPortraitNative.Build,
## a worker thread's work). The mesh is only the order of the triangles, one for every head whose hairs have as many
## points: some 6 MiB a head where its hairs as a mesh would take 60. A third table, in space, says from where the light gets
## to each place in that hair (HairCover). A beard's hairs also know the skin they grow on
## (BeardPortraitNative), which carries them as the face moves (BeardFollower).
##
## For the heads seen from close by alone (HumanAppearance.set_hair_portrait): the creator's, a mirror's, and in the
## world the SEATS nearest ones (seat). request() has one built on a worker and keeps the last ones.
##
## In C# alone: without it, a head keeps its style's own mesh.

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/HairPortraitNative.cs"
const BEARD_NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/BeardPortraitNative.cs"
const SHADER := preload("res://assets/_universe/characters/human/shaders/human_hair_portrait.gdshader")
const BEARD_SHADER := preload("res://assets/_universe/characters/human/shaders/human_beard_portrait.gdshader")
## The graphics option that allows it (GraphicsOptions).
const OPTION: String = "hair_close_up"
## Order of the figures the builder takes (HairPortraitNative).
const KNOBS: Array[String] = ["clump", "clump_tip", "frizz", "longest", "lock_radius", "lock_pull", "lock_tight",
		"strand_pull", "stray_share", "stray_reach", "flyaway_hairs", "length_spread", "wisp_hairs", "wisp_pull", "sway_radius",
		"sway_reach", "sway_length", "hair_width", "part_x", "part_from", "tied", "tie_x", "tie_y", "tie_z"]
## The same of the beard's builder (BeardPortraitNative).
const BEARD_KNOBS: Array[String] = ["lock_radius", "lock_pull", "lock_tight", "strand_pull", "stray_share", "stray_reach",
		"frizz", "length_spread", "solid", "reach"]
## Vertices of the most hairs a head may have, whatever their points: what it costs to draw.
const VERTICES: int = 1400000
## The most hairs of a head, and the width of all of them side by side (m), of hair of the fewest segments and of the
## most: fewer hairs are wider by as much, so that the hair covers as much; the longer it is the more it lies over itself.
const HAIRS: int = 40960
## The shader's root_points of straight hair; that of curls of CURLS_EVENLY (m, the style's curl) or more, which turn all
## along, are even.
const ROOT_POINTS: float = 1.5
const CURLS_EVENLY: float = 0.007
## The coils each hair of the coiliest hair winds in, over its guides' way (HairGroom's style "coily"): how wide from their
## middle, how long one is along the guide (m), and the least segments one is drawn with: long hair's are longer.
const COIL := Vector2(0.0035, 0.009)
const COIL_SEGMENTS: float = 6.0
## Layers the hairs of a table come in, the deepest first (HairPortraitNative.InLayers, the shader's HAIR_LAYERS), and what
## their number is rounded to: LODS' shares of every layer are whole hairs.
const LAYERS: int = 32
const HAIRS_STEP: int = 512
const WIDTH_OF_ALL := Vector2(12.0, 6.5)
## Hairs of a beard that covers every zone, of the least density, of a middling one (0.5) and of the most: a man has 20 to 80
## of them a square centimetre. In steps of BEARD_HAIRS_STEP (their meshes are shared). And how wide one is (m). A stubble,
## whose hairs hide none of the others, has STUBBLE_HAIRS times as many.
const BEARD_HAIRS := Vector3(8000, 16000, 22000)
const BEARD_HAIRS_STEP: int = 1024
const BEARD_WIDTH: float = 0.00013
const STUBBLE_HAIRS: float = 1.4
## Segments a beard's hair comes in, and how much of it one of them may be (m), straight and in the tightest curls.
const BEARD_SEGMENTS: Array[int] = [3, 5, 8, 12]
const BEARD_SEGMENT := Vector2(0.005, 0.0022)
## Points of its guides in their table.
const BEARD_SAMPLES: int = 17
## Guides over the whole scalp for the hair a shell stands for from farther off (HairGroom.short_guides).
const SHORT_GUIDES: int = 2400
## The shader's strand_variation of a head of hair: less than the shared mesh's, whose hairs nothing else tells apart.
const STRAND_VARIATION: float = 0.2
## The shader's lock_parts of tied hair: its strands run side by side from the hairline to the tie, each its own shade, and nothing else
## tells them apart; how much of that their highlights show, nearly all there is to see of dark hair; how far a strand's middle stands
## over its edges (m: less than loose hair's, or the outline of a head from behind is a saw); how dark the hair is in between, and what
## the hair in the light gets for it. Set on 22 women with their hair tied, 10 to 30 mm past the hairline: their light varies by 0.11,
## 0.14 and 0.21 (of its logarithm) over 1, 3 and 8 mm, ours by 0.08, 0.10 and 0.18, where lit and shaded as loose hair it did by 0.07,
## 0.06 and 0.08: a bathing cap.
const TIED_LOCK_PARTS := Vector3(0.15, 2.6, 1.6)
const TIED_LOCK_SHINE: float = 1.0
const TIED_RELIEF: float = 0.002
const TIED_COVER_SHADE: float = 0.8
const TIED_COVER_GAIN: float = 2.8
## The shader's expand_pixels, wider than the shared mesh's: hairs lying one along the other a pixel apart run into each
## other, as on a photo, instead of leaving dotted dark lines between them (isolated dark pixels: 1.9 % of the hair at 0.7
## px, 1.2 % at 1.4, 0.4 % on 150 FFHQ photos). A head of hair's alone: a beard, one sees hair by hair.
const SOFT_EDGE: float = 1.3
## A drawn hair wider than this (m) is drawn as several side by side.
const SUB_HAIR: float = 0.0003
## Where hair may be, in its mesh's frame (m): the shared meshes' box (a head's own is tighter: bounds).
const BOX := AABB(Vector3(-0.35, 1.0, -0.4), Vector3(0.7, 0.95, 0.75))
## How far past its bounds the hair of a style that moves may swing, and that of one that does not (m).
const ROOM := Vector2(HairMotionBinding.MAX_SWING, 0.01)
## How long hair with no guide strands may be (m), the shells': how far off the scalp it reaches.
const SHELL_REACH: float = 0.015
## Texels a hair takes in its table, a beard's, and hairs in a row of it (HairPortraitNative, BeardPortraitNative, the
## shader's HAIR_TEXELS and HAIRS_A_ROW).
const HAIR_TEXELS: int = 5
const BEARD_TEXELS: int = 6
const HAIRS_A_ROW: int = 512
## Segments of a hair the shared meshes come in.
const SEGMENTS: Array[int] = [8, 12, 16, 24, 32, 48, 64]
## Levels of detail: [error (m), share of the hairs kept] (HairStrands.LODS): as many hairs as are a pixel wide each, at
## the game's mesh_lod_threshold of 2. Thinner, none would hide those behind it: a head cost ten times as much.
const LODS: Array = [[0.0011, 0.5], [0.0022, 0.25], [0.0044, 0.125], [0.0088, 0.0625]]
## The share of its hairs a head of the world is given: from farther than an arm's length no more of them are drawn
## (LODS), and the triangles' order is what takes the memory (16 MiB a mesh for them all).
const WORLD_SHARE: float = 0.5
## Heads of the world drawn this way at once, and how near (m) one must be, and stay, to be one of them.
const SEATS: int = 4
const SEAT_ENTER: float = 3.0
const SEAT_EXIT: float = 3.5
## How long (ms) a seat is held by a head that no longer asks (one freed, or hidden).
const SEAT_KEPT_MS: int = 1500
## Heads of hair and beards kept once built.
const CAPACITY: int = 12

static var _native: Object = null
static var _beard_native: Object = null
static var _meshes: Dictionary = {}  # Vector3i(segments, hairs, hairs drawn at most) -> ArrayMesh, while one is drawn or kept
static var _meshes_lock := Mutex.new()
static var _done: Dictionary = {}  # key (key_of) -> HairPortrait, least recently used first
static var _running: Dictionary = {}  # key -> [task id, result holder Array]
static var _failed: Dictionary = {}  # key -> true: nothing could be made of it
static var _seats: Dictionary = {}  # instance id -> [distance (m), when it last asked (ms)]

var hairs: int = 0
var segments: int = 8
var guides: int = 0
var samples: int = 0
var hair_width: float = 0.0003
var root_points: float = 1.0
## How much of COIL its hairs wind in, 0..1.
var coily: float = 0.0
## Drawn to a tie: its strands run all the way to it (HairPortraitNative.Strips).
var tied: bool = false
## The style's longest strand (m).
var longest: float = 0.1
## Where its hair is, in its mesh's frame (m): what its levels of detail measure their distance to.
var bounds := AABB()
var guide_data := PackedFloat32Array()
var hair_data := PackedFloat32Array()
## The same as textures, and the triangles' order: what is drawn (finish).
var guide_table: ImageTexture
var hair_table: ImageTexture
## From where the light gets to each place in a head of hair, past the hairs over it (HairCover): 4 bytes a cell, the cells
## each way, and where they are (m, in its mesh's frame).
var cover_data := PackedByteArray()
var cover_cells := Vector3i.ZERO
var cover_box := AABB()
var cover: ImageTexture3D
var mesh: ArrayMesh
## The most of its hairs that mesh draws, 0..1.
var share: float = 1.0
## A beard's: the skin it was grown on (HairHead.beard_vertex, m, in its mesh's frame), which its hairs follow. Empty: a
## head of hair.
var skin := PackedVector3Array()


## The hairs of [param cut] around the guides of [param asset] (HairGroom's strands), rooted on a head's own scalp
## ([param scalp]: HumanBuilder.Baked.hair_scalp; empty = the neutral one). Any thread once the C# is loaded
## (adopt_native); null without it.
static func of_cut(cut: HairCut, asset: HumanAssetData, scalp := PackedVector3Array(), overrides: Dictionary = {}) -> HairPortrait:
	if _native == null or cut == null:
		return null
	var made := HairPortrait.new()
	var style: Dictionary = HairGroom.style_of(cut)
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	var roots: Array = groom.root_weights(cut)
	var points: PackedVector3Array = asset.strand_points if asset != null else PackedVector3Array()
	var colours: PackedColorArray = asset.color if asset != null else PackedColorArray()
	var free: PackedFloat32Array = asset.strand_free if asset != null else PackedFloat32Array()
	var short: Array = groom.short_guides(cut, roots[1], SHORT_GUIDES)
	if not short.is_empty():
		points = points.duplicate()
		points.append_array(short[0])
		colours = colours.duplicate()
		colours.append_array(short[1])
	if points.is_empty():
		return null
	made.longest = float(asset.strand_params["longest"]) if asset != null else maxf(float(style["top"]), float(style["side"])) * 1.1
	for s in SEGMENTS:
		made.segments = s
		if s >= int(style["draw_seg"]):
			break
	made.hairs = mini(HAIRS, VERTICES / (2 * (made.segments + 1))) / HAIRS_STEP * HAIRS_STEP
	made.hair_width = lerpf(WIDTH_OF_ALL.x, WIDTH_OF_ALL.y,
			clampf(inverse_lerp(SEGMENTS[1], SEGMENTS[-2], made.segments), 0.0, 1.0)) / made.hairs
	made.coily = float(style["coily"])
	made.root_points = lerpf(ROOT_POINTS, 1.0, minf(float(style["curl"]) / CURLS_EVENLY, 1.0))
	var parting: Vector2 = HairGroom.parting_of(style, head)
	var knobs := {
		"clump": style["clump"], "clump_tip": style["clump_tip"], "frizz": style["kind_frizz"],
		"longest": made.longest, "lock_radius": 0.009, "lock_pull": 0.6, "lock_tight": 0.5,
		"strand_pull": 0.6, "stray_share": 0.03, "stray_reach": 0.006, "flyaway_hairs": 2.0, "length_spread": 0.3,
		"wisp_hairs": 9.0, "wisp_pull": 0.7, "sway_radius": 0.024, "sway_reach": 0.005, "sway_length": 0.16,
		"hair_width": made.hair_width, "part_x": parting.x, "part_from": parting.y, "tied": 0.0, "tie_x": 0.0, "tie_y": 0.0, "tie_z": 0.0,
	}
	if cut.tie != HairCut.Tie.LOOSE:
		made.tied = true
		var tie: Vector3 = HairGroom._tie_point(cut.tie)
		knobs.merge({"tied": 1.0, "tie_x": tie.x, "tie_y": tie.y, "tie_z": tie.z}, true)
	knobs.merge(overrides, true)
	var figures := PackedFloat64Array()
	for key in KNOBS:
		figures.append(float(knobs[key]))
	var got: Array = _native.call("Build", points, int(style["draw_seg"]) + 1, colours, free, roots[0], roots[1],
			head.scalp_triangles, head.scalp_position, head.scalp_normal, scalp, head.centre, made.hairs,
			mini(made.segments * 2, 64) + 1, figures, hash(cut.key()))
	if got.is_empty():
		return null
	made.bounds = _bounds_of(asset, scalp if not scalp.is_empty() else head.scalp_position)
	made.guide_data = got[0]
	made.samples = got[1]
	made.guides = got[2]
	made.hair_data = got[3]
	made.cover_data = got[5]
	made.cover_cells = got[6]
	made.cover_box = AABB(head.centre + got[7], got[8])
	return made


## The hairs of the beard [param cut] on a head whose skin under it is [param own] (HumanBuilder.Baked.beard_skin).
## Any thread once the C# is loaded (adopt_native); null without it, or for a beard that covers nothing.
static func of_beard(cut: BeardCut, own: PackedVector3Array, overrides: Dictionary = {}) -> HairPortrait:
	if _beard_native == null or cut == null:
		return null
	var head: HairHead = HairHead.shared()
	var grown: BeardGroom.Grown = BeardGroom.grown_for(cut)
	if grown.strands.is_empty() or own.size() != head.beard_vertex.size():
		return null
	var made := HairPortrait.new()
	made.longest = cut.reach()
	made.skin = own
	made.hair_width = BEARD_WIDTH
	for s in BEARD_SEGMENTS:
		made.segments = s
		if s >= cut.hair_length() / lerpf(BEARD_SEGMENT.x, BEARD_SEGMENT.y, cut.curl):
			break
	var full: float = lerpf(BEARD_HAIRS.x, BEARD_HAIRS.y, cut.density * 2.0) if cut.density < 0.5 \
			else lerpf(BEARD_HAIRS.y, BEARD_HAIRS.z, cut.density * 2.0 - 1.0)
	if cut.is_stubble():
		full *= STUBBLE_HAIRS
	made.hairs = maxi(ceili(full * grown.covers / BEARD_HAIRS_STEP), 1) * BEARD_HAIRS_STEP
	BeardFollower.get_ready(own)
	var hair: float = cut.hair_length()
	var knobs := {
		"lock_radius": 0.0045, "lock_pull": 0.2, "lock_tight": 0.5, "strand_pull": 0.15, "stray_share": 0.12,
		"stray_reach": minf(hair * 0.12, 0.004), "frizz": minf(hair * 0.2, 0.0007), "length_spread": 0.35,
		"solid": 0.0, "reach": cut.reach(),
	}
	knobs.merge(overrides, true)
	var figures := PackedFloat64Array()
	for key in BEARD_KNOBS:
		figures.append(float(knobs[key]))
	var got: Array = _beard_native.call("Build", grown.strands, BeardGroom.POINTS, grown.colours, grown.roots, grown.weights,
			head.beard_shell_index, head.beard_shell_vertex, head.beard_shell_uv, head.beard_map, HairHead.BEARD_MAP_SIDE,
			head.beard_zones, head.beard_position, head.beard_normal, own, head.centre, BeardGroom.zone_amounts(cut), cut.connect,
			made.hairs, BEARD_SAMPLES, figures, hash(cut.key()))
	if got.is_empty():
		return null
	made.bounds = AABB(own[0], Vector3.ZERO)
	for p in own:
		made.bounds = made.bounds.expand(p)
	made.bounds = made.bounds.grow(minf(hair, 0.03))
	made.bounds = made.bounds.merge(AABB(made.bounds.position - Vector3(0.0, maxf(hair - 0.03, 0.0), 0.0), made.bounds.size))
	made.guide_data = got[0]
	made.samples = got[1]
	made.guides = got[2]
	made.hair_data = got[3]
	return made


## The portrait of [param cut] (a HairCut, or a BeardCut) on the head of [param baked], if built; else null, and it is
## being built (ask again each frame). [param whole]: with all its hairs (the creator, who looks from as near as it
## likes), or WORLD_SHARE of them. Main thread.
static func request(cut: RefCounted, baked: HumanBuilder.Baked, whole: bool) -> HairPortrait:
	if not possible(cut, baked):
		return null
	_collect()
	var key: int = key_of(cut, baked, whole)
	if _done.has(key):
		var held: HairPortrait = _done[key]
		_done.erase(key)
		_done[key] = held
		return held
	if _running.is_empty() and not _failed.has(key):  # one at a time: the next ones ask again
		var holder: Array = []
		var asset: HumanAssetData = baked.hair_asset
		var under: PackedVector3Array = baked.beard_skin if cut is BeardCut else baked.hair_scalp
		_running[key] = [PerfTasks.add_task("human:portrait", func() -> void:
				holder.append(_finished(cut, asset, under, whole)), false, "HairPortrait"), holder]
	return null


## The same built on this thread, now (previews, tests), and kept as request() keeps its own. Main thread.
static func build_now(cut: RefCounted, baked: HumanBuilder.Baked, whole: bool) -> HairPortrait:
	if not possible(cut, baked):
		return null
	var key: int = key_of(cut, baked, whole)
	if _running.has(key):
		PerfTasks.wait(_running[key][0], "hair_portrait")
	_collect()
	if not _done.has(key):
		_keep(key, _finished(cut, baked.hair_asset, baked.beard_skin if cut is BeardCut else baked.hair_scalp, whole))
	return _done.get(key)


static func _finished(cut: RefCounted, asset: HumanAssetData, under: PackedVector3Array, whole: bool) -> HairPortrait:
	var made: HairPortrait = of_beard(cut, under) if cut is BeardCut else of_cut(cut, asset, under)
	if made != null:
		made.finish(1.0 if whole else WORLD_SHARE)
	return made


static func _keep(key: int, made: HairPortrait) -> void:
	if made == null:
		_failed[key] = true
		return
	if made.share < 1.0:  # back in the world: the creator's, with all their hairs, are of no more use
		for other: int in _done.keys():
			if (_done[other] as HairPortrait).share >= 1.0:
				_done.erase(other)
	_done[key] = made
	while _done.size() > CAPACITY:
		_done.erase(_done.keys()[0])
	_drop_unused_meshes()


## Whether [param cut] (a HairCut, a BeardCut, or null) on [param baked] may have a portrait: some hair, the C# to make
## it, the player's leave.
static func possible(cut: RefCounted, baked: HumanBuilder.Baked) -> bool:
	if cut == null or baked == null or not wanted():
		return false
	if cut is BeardCut:
		return _beard_native != null and not baked.beard_skin.is_empty()
	return _native != null and not baked.hair_scalp.is_empty()


## Whether the player wants hair drawn hair by hair (GraphicsOptions).
static func wanted() -> bool:
	return bool(SettingsManager.render.applied(OPTION))


## Whether nothing could be made for [param key] (key_of): not asked for again.
static func failed(key: int) -> bool:
	return _failed.has(key)


static func key_of(cut: RefCounted, baked: HumanBuilder.Baked, whole: bool) -> int:
	return hash([cut is BeardCut, cut.call(&"key"), baked.shape_hash, whole])


static func _collect() -> void:
	for key: int in _running.keys():
		if not WorkerThreadPool.is_task_completed(_running[key][0]):
			continue
		PerfTasks.wait(_running[key][0], "hair_portrait")
		var made: HairPortrait = _running[key][1][0] if not (_running[key][1] as Array).is_empty() else null
		_running.erase(key)
		_keep(key, made)


## Whether anything is being built.
static func busy() -> bool:
	_collect()
	return not _running.is_empty()


## Let every portrait go, waiting for the one being built (tests, tools).
static func clear() -> void:
	for key: int in _running.keys():
		PerfTasks.wait(_running[key][0], "hair_portrait")
	_running.clear()
	_done.clear()
	_failed.clear()
	_seats.clear()
	_drop_unused_meshes()


## Whether the head [param id] (an instance id), [param distance] m from the eye, is one of the SEATS nearest: asked by
## each head a few times a second. A head that has a seat keeps it until SEAT_EXIT, or until a nearer one needs it.
static func seat(id: int, distance: float, now_ms: int = Time.get_ticks_msec()) -> bool:
	for held: int in _seats.keys():
		if now_ms - int(_seats[held][1]) > SEAT_KEPT_MS:
			_seats.erase(held)
	var seated: bool = _seats.has(id)
	if distance > (SEAT_EXIT if seated else SEAT_ENTER):
		_seats.erase(id)
		return false
	if not seated and _seats.size() >= SEATS:
		var farthest: int = _seats.keys()[0]
		for held: int in _seats:
			if float(_seats[held][0]) > float(_seats[farthest][0]):
				farthest = held
		# (Nearer by a step: two people walking abreast would take it from each other.)
		if distance > float(_seats[farthest][0]) - (SEAT_EXIT - SEAT_ENTER):
			return false
		_seats.erase(farthest)
	_seats[id] = [distance, now_ms]
	return true


## Its tables as textures and its mesh, drawing at most [param most] of its hairs (0..1); the arrays are let go. Any
## thread.
func finish(most: float) -> void:
	share = most
	guide_table = _table(guide_data, samples, guides)
	var row: int = HAIRS_A_ROW * (HAIR_TEXELS if skin.is_empty() else BEARD_TEXELS)
	hair_table = _table(hair_data, row, hair_data.size() / (row * 4))
	if not cover_data.is_empty():
		var slices: Array[Image] = []
		var flat: int = cover_cells.x * cover_cells.y * 4
		for z in cover_cells.z:
			var slice: PackedByteArray = cover_data.slice(z * flat, (z + 1) * flat)
			slices.append(Image.create_from_data(cover_cells.x, cover_cells.y, false, Image.FORMAT_RGBA8, slice))
		cover = ImageTexture3D.new()
		cover.create(Image.FORMAT_RGBA8, cover_cells.x, cover_cells.y, cover_cells.z, false, slices)
	mesh = mesh_of(segments, hairs, share)
	guide_data = PackedFloat32Array()
	hair_data = PackedFloat32Array()
	cover_data = PackedByteArray()


## Keep [param native] and [param beard_native] (native_instance(), main thread) for the workers.
static func adopt_native(native: Object, beard_native: Object = null) -> void:
	if _native == null:
		_native = native
	if _beard_native == null:
		_beard_native = beard_native


static func native_instance(path: String = NATIVE_PATH) -> Object:
	var script: Script = NativeScript.load_usable(path, ["Build"])
	return script.new() if script != null else null


## The material these hairs are drawn with: [param style]'s (CharacterMaterials' for the shared mesh: its colours, its
## light, its motion), with the tables. Main thread.
func material(style: ShaderMaterial) -> ShaderMaterial:
	if hair_table == null:
		finish(1.0)
	var mat := style.duplicate() as ShaderMaterial
	mat.shader = SHADER if skin.is_empty() else BEARD_SHADER
	var head: HairHead = HairHead.shared()
	mat.set_shader_parameter(&"portrait_guides", guide_table)
	mat.set_shader_parameter(&"portrait_hairs", hair_table)
	mat.set_shader_parameter(&"portrait_centre", head.centre)
	if cover != null:
		mat.set_shader_parameter(&"portrait_cover", cover)
		mat.set_shader_parameter(&"cover_origin", cover_box.position)
		mat.set_shader_parameter(&"cover_size", cover_box.size)
		mat.set_shader_parameter(&"strand_variation", STRAND_VARIATION)
	if tied:
		mat.set_shader_parameter(&"lock_parts", TIED_LOCK_PARTS)
		mat.set_shader_parameter(&"lock_shine", TIED_LOCK_SHINE)
		mat.set_shader_parameter(&"lock_relief", TIED_RELIEF)
		mat.set_shader_parameter(&"cover_shade", TIED_COVER_SHADE)
		mat.set_shader_parameter(&"cover_gain", TIED_COVER_GAIN)
	mat.set_shader_parameter(&"hair_width", hair_width)
	if skin.is_empty():
		mat.set_shader_parameter(&"expand_pixels", SOFT_EDGE)
	mat.set_shader_parameter(&"root_points", root_points)
	mat.set_shader_parameter(&"coil", Vector3(COIL.x * coily, COIL.y, segments / COIL_SEGMENTS))
	mat.set_shader_parameter(&"style_length", longest)
	mat.set_shader_parameter(&"hair_count", hairs)
	mat.set_shader_parameter(&"vertices_per_hair", (segments + 1) * 2)
	mat.set_shader_parameter(&"sub_hairs", maxf(roundf(hair_width / SUB_HAIR), 1.0))
	var errors := Vector4()
	var shares := Vector4()
	for i in 4:
		errors[i] = float(LODS[i][0])
		shares[i] = float(LODS[i][1])
	mat.set_shader_parameter(&"lod_errors", errors)
	mat.set_shader_parameter(&"lod_shares", shares)
	mat.set_shader_parameter(&"lod_most", share)
	mat.set_shader_parameter(&"lod_compensate", 1.0)
	mat.set_shader_parameter(&"lod_box_origin", bounds.position)
	mat.set_shader_parameter(&"lod_box_size", bounds.size)
	return mat


## Whether [param view] smooths the edges of what it draws sample by sample (MSAA) or frame after frame (TAA, FSR 2): a hair
## then needs no soft edge of its own (the shader's whole_edges).
static func smooths(view: Viewport) -> bool:
	return view != null and (view.msaa_3d != Viewport.MSAA_DISABLED or view.use_taa
			or view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2)


## A node that draws these hairs with [param drawn] (CharacterMaterials.portrait_material, beard_portrait_material: the very one
## the air is sent to, never a copy), in the frame of the style's shared mesh, casting no shadow (that mesh does). Main thread.
func instance(drawn: ShaderMaterial, moves: bool) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.material_override = drawn
	node.mesh = mesh
	node.custom_aabb = bounds.grow(ROOM.x if moves else ROOM.y)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


static func _bounds_of(asset: HumanAssetData, scalp: PackedVector3Array) -> AABB:
	var box := AABB(scalp[0], Vector3.ZERO)
	for p in scalp:
		box = box.expand(p)
	box = box.grow(SHELL_REACH)
	var lod: Dictionary = HairStrands.lod_of(asset) if asset != null else {}
	return box.merge(lod["bounds"]) if not lod.is_empty() else box


static func _table(data: PackedFloat32Array, width: int, height: int) -> ImageTexture:
	return ImageTexture.create_from_image(Image.create_from_data(width, height, false, Image.FORMAT_RGBAF, data.to_byte_array()))


## The triangles of the first [param of_share] (0..1) of the hairs of every layer, the deepest layer first: [param all]
## holds [param a_hair] indices for each of [param of_hairs] hairs, one after the other.
static func _index_of(all: PackedInt32Array, a_hair: int, of_hairs: int, of_share: float) -> PackedInt32Array:
	var layer: int = of_hairs / LAYERS
	var index := PackedInt32Array()
	for i in LAYERS:
		index.append_array(all.slice(i * layer * a_hair, (i * layer + int(layer * of_share)) * a_hair))
	return index


## Let go of the meshes no portrait has any more: 15 to 30 MiB of video memory each.
static func _drop_unused_meshes() -> void:
	_meshes_lock.lock()
	for key: Vector3i in _meshes.keys():
		var kept: ArrayMesh = _meshes[key]
		_meshes.erase(key)
		if kept.get_reference_count() > 1:  # someone's besides ours
			_meshes[key] = kept
	_meshes_lock.unlock()


## The mesh of [param of_hairs] hairs of [param of_segments] segments, [param most] of them (0..1): their triangles'
## order and nothing else, shared by every head. Any thread.
static func mesh_of(of_segments: int, of_hairs: int, most: float = 1.0) -> ArrayMesh:
	var drawn: int = int(of_hairs * most)
	var key := Vector3i(of_segments, of_hairs, drawn)
	_meshes_lock.lock()
	var made: ArrayMesh = _meshes.get(key)
	_meshes_lock.unlock()
	if made != null:
		return made
	var all: PackedInt32Array = HairStrands.stride_index(of_hairs, of_segments + 1, 1)
	var index: PackedInt32Array = _index_of(all, of_segments * 6, of_hairs, most)
	var lods: Array = []
	for lod: Array in LODS:
		if float(lod[1]) >= most:
			continue
		lods.append(float(lod[0]))
		lods.append(_index_of(all, of_segments * 6, of_hairs, float(lod[1])).to_byte_array())
	made = ArrayMesh.new()
	# No vertex array at all: the engine's own flag for it, which add_surface_from_arrays cannot be given a count with.
	made.set(&"_surfaces", [{
		"primitive": Mesh.PRIMITIVE_TRIANGLES,
		"format": Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_USES_EMPTY_VERTEX_ARRAY | (1 << 35),
		"vertex_data": PackedByteArray(),
		# (More of them than there are, when few: the engine reads the indices of less than 65 537 vertices as 16 bits.)
		"vertex_count": maxi(of_hairs * (of_segments + 1) * 2, 65537),
		"index_data": index.to_byte_array(),
		"index_count": index.size(),
		"aabb": BOX,
		"lods": lods,
		"name": "hair",
	}])
	_meshes_lock.lock()
	_meshes[key] = made
	_meshes_lock.unlock()
	return made
