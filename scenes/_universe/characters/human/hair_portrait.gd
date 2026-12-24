class_name HairPortrait
extends RefCounted

## A head of hair seen from close by: several times more hairs than its style's shared mesh has (HairStrands), and
## thinner, each lying between three of the style's guide strands and drawn into a lock of them.
##
## The hairs have no vertices of their own: human_hair_portrait.gdshader finds which hair and which point of it a
## vertex is, and places it from two small tables, one of the guides and one of the hairs (HairPortraitNative.Build,
## a worker thread's work). The mesh is only the order of the triangles, one for every head whose hairs have as many
## points: some 3 MiB a head where its hairs as a mesh would take 60.
##
## For the heads seen from close by alone (HumanAppearance.set_hair_portrait): the creator's, a mirror's, and in the
## world the SEATS nearest ones (seat). request() has one built on a worker and keeps the last ones.
##
## In C# alone: without it, a head keeps its style's own mesh.

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/HairPortraitNative.cs"
const SHADER := preload("res://assets/_universe/characters/human/shaders/human_hair_portrait.gdshader")
## The graphics option that allows it (GraphicsOptions).
const OPTION: String = "hair_close_up"
## Order of the figures the builder takes (HairPortraitNative).
const KNOBS: Array[String] = ["clump", "clump_tip", "frizz", "longest", "lock_radius", "lock_pull", "lock_tight",
		"strand_pull", "stray_share", "stray_reach", "flyaway_hairs", "length_spread", "wisp_hairs", "wisp_pull", "sway_radius",
		"sway_reach", "sway_length", "hair_width"]
## Vertices of the most hairs a head may have, whatever their points: what it costs to draw.
const VERTICES: int = 1400000
## The most hairs of a head, and the width of all of them side by side (m), of hair of the fewest segments and of the
## most: fewer hairs are wider by as much, so that the hair covers as much; the longer it is the more it lies over itself.
const HAIRS: int = 40000
const WIDTH_OF_ALL := Vector2(12.0, 6.5)
## Guides over the whole scalp for the hair a shell stands for from farther off (HairGroom.short_guides).
const SHORT_GUIDES: int = 2400
## A drawn hair wider than this (m) is drawn as several side by side.
const SUB_HAIR: float = 0.0003
## Where hair may be, in its mesh's frame (m): the shared meshes' box (a head's own is tighter: bounds).
const BOX := AABB(Vector3(-0.35, 1.0, -0.4), Vector3(0.7, 0.95, 0.75))
## How far past its bounds the hair of a style that moves may swing, and that of one that does not (m).
const ROOM := Vector2(HairMotionBinding.MAX_SWING, 0.01)
## How long hair with no guide strands may be (m), the shells': how far off the scalp it reaches.
const SHELL_REACH: float = 0.015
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
## Heads kept once built.
const CAPACITY: int = 8

static var _native: Object = null
static var _meshes: Dictionary = {}  # Vector3i(segments, hairs, hairs drawn at most) -> ArrayMesh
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
## The style's longest strand (m).
var longest: float = 0.1
## Where its hair is, in its mesh's frame (m): what its levels of detail measure their distance to.
var bounds := AABB()
var guide_data := PackedFloat32Array()
var hair_data := PackedFloat32Array()
## The same as textures, and the triangles' order: what is drawn (finish).
var guide_table: ImageTexture
var hair_table: ImageTexture
var mesh: ArrayMesh
## The most of its hairs that mesh draws, 0..1.
var share: float = 1.0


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
	made.hairs = mini(HAIRS, VERTICES / (2 * (made.segments + 1)))
	made.hair_width = lerpf(WIDTH_OF_ALL.x, WIDTH_OF_ALL.y,
			clampf(inverse_lerp(SEGMENTS[1], SEGMENTS[-2], made.segments), 0.0, 1.0)) / made.hairs
	var knobs := {
		"clump": style["clump"], "clump_tip": style["clump_tip"], "frizz": style["kind_frizz"],
		"longest": made.longest, "lock_radius": 0.009, "lock_pull": 0.6, "lock_tight": 0.5,
		"strand_pull": 0.6, "stray_share": 0.03, "stray_reach": 0.006, "flyaway_hairs": 2.0, "length_spread": 0.3,
		"wisp_hairs": 9.0, "wisp_pull": 0.7, "sway_radius": 0.024, "sway_reach": 0.004, "sway_length": 0.16,
		"hair_width": made.hair_width,
	}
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
	return made


## The portrait of [param cut] on the head of [param baked], if built; else null, and it is being built (ask again each
## frame). [param whole]: with all its hairs (the creator, who looks from as near as it likes), or WORLD_SHARE of them.
## Main thread.
static func request(cut: HairCut, baked: HumanBuilder.Baked, whole: bool) -> HairPortrait:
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
		var scalp: PackedVector3Array = baked.hair_scalp
		_running[key] = [PerfTasks.add_task("human:portrait", func() -> void:
				holder.append(_finished(cut, asset, scalp, whole)), false, "HairPortrait"), holder]
	return null


## The same built on this thread, now (previews, tests), and kept as request() keeps its own. Main thread.
static func build_now(cut: HairCut, baked: HumanBuilder.Baked, whole: bool) -> HairPortrait:
	if not possible(cut, baked):
		return null
	var key: int = key_of(cut, baked, whole)
	if _running.has(key):
		PerfTasks.wait(_running[key][0], "hair_portrait")
	_collect()
	if not _done.has(key):
		_keep(key, _finished(cut, baked.hair_asset, baked.hair_scalp, whole))
	return _done.get(key)


static func _finished(cut: HairCut, asset: HumanAssetData, scalp: PackedVector3Array, whole: bool) -> HairPortrait:
	var made: HairPortrait = of_cut(cut, asset, scalp)
	if made != null:
		made.finish(1.0 if whole else WORLD_SHARE)
	return made


static func _keep(key: int, made: HairPortrait) -> void:
	if made == null:
		_failed[key] = true
		return
	_done[key] = made
	while _done.size() > CAPACITY:
		_done.erase(_done.keys()[0])


## Whether [param cut] on [param baked] may have a portrait: some hair, the C# to make it, the player's leave.
static func possible(cut: HairCut, baked: HumanBuilder.Baked) -> bool:
	return _native != null and cut != null and baked != null and not baked.hair_scalp.is_empty() and wanted()


## Whether the player wants hair drawn hair by hair (GraphicsOptions).
static func wanted() -> bool:
	return bool(SettingsManager.render.applied(OPTION))


## Whether nothing could be made for [param key] (key_of): not asked for again.
static func failed(key: int) -> bool:
	return _failed.has(key)


static func key_of(cut: HairCut, baked: HumanBuilder.Baked, whole: bool) -> int:
	return hash([cut.key(), baked.shape_hash, whole])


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
	hair_table = _table(hair_data, 512 * 5, hair_data.size() / (512 * 5 * 4))
	mesh = mesh_of(segments, hairs, share)
	guide_data = PackedFloat32Array()
	hair_data = PackedFloat32Array()


## Keep [param native] (native_instance(), main thread) for the workers.
static func adopt_native(native: Object) -> void:
	if _native == null:
		_native = native


static func native_instance() -> Object:
	var script: Script = NativeScript.load_usable(NATIVE_PATH, ["Build"])
	return script.new() if script != null else null


## The material these hairs are drawn with: [param style]'s (CharacterMaterials' for the shared mesh: its colours, its
## light, its motion), with the tables. Main thread.
func material(style: ShaderMaterial) -> ShaderMaterial:
	if hair_table == null:
		finish(1.0)
	var mat := style.duplicate() as ShaderMaterial
	mat.shader = SHADER
	var head: HairHead = HairHead.shared()
	mat.set_shader_parameter(&"portrait_guides", guide_table)
	mat.set_shader_parameter(&"portrait_hairs", hair_table)
	mat.set_shader_parameter(&"portrait_centre", head.centre)
	mat.set_shader_parameter(&"hair_width", hair_width)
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


## A node that draws these hairs, in the frame of the style's shared mesh, casting no shadow (that mesh does). Main
## thread.
func instance(style: ShaderMaterial, moves: bool) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.material_override = material(style)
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
	var index: PackedInt32Array = HairStrands.stride_index(drawn, of_segments + 1, 1)
	var lods: Array = []
	for lod: Array in LODS:
		if float(lod[1]) >= most:
			continue
		lods.append(float(lod[0]))
		lods.append(index.slice(0, int(of_hairs * float(lod[1])) * of_segments * 6).to_byte_array())
	made = ArrayMesh.new()
	# No vertex array at all: the engine's own flag for it, which add_surface_from_arrays cannot be given a count with.
	made.set(&"_surfaces", [{
		"primitive": Mesh.PRIMITIVE_TRIANGLES,
		"format": Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_USES_EMPTY_VERTEX_ARRAY | (1 << 35),
		"vertex_data": PackedByteArray(),
		"vertex_count": of_hairs * (of_segments + 1) * 2,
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
