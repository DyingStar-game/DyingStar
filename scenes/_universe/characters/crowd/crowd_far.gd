class_name CrowdFar
extends Node3D

## CLIENT: the crowd beyond the few real people around the camera (CrowdNear). Each look of the village (CrowdLooks) has a
## light body (CrowdBody) in three finenesses, each drawn by one MultiMesh for all the citizens who wear it: a few draw
## calls a look, however many they are. They walk and stand on the graphics card, and slide there from one look of the plan to
## the next (`progress`).
##
## The instances are written by [method compose], on the worker that works out where everyone is (VillageCrowd): the main
## thread only hands the finished buffers over.

## Floats of one instance: a 3x4 transform, a colour (the way to go, walking or not), a custom (crowd_body.gdshader).
const STRIDE := 20
## How fast the walk's clip is played against the citizens' pace (the clip is made for CrowdNear.WALK_SPEED_M).
const WALK_RATE := CrowdPlan.WALK_SPEED_M_S / CrowdNear.WALK_SPEED_M

## Citizens closer than this to the camera (m) who are not real people (CrowdNear) wear the game's own pictures.
@export var close_m: float = 14.0
## Citizens closer than this to the camera (m) have the finer light body.
@export var mid_m: float = 45.0
## Whose place in the buffers is remembered (m): farther than any puppet (CrowdNear.keep_radius_m).
const ROWS_M := 80.0
## The most citizens drawn, the nearest ones: whoever has a body on the server (CrowdBodies.REACH_M) is always seen.
@export var most: int = 900

class Look:
	extends RefCounted
	var body: CrowdBody = null
	## Drawn by band: close, mid, far; and the close ones' shadows (the far body casts them).
	var bands: Array[MultiMeshInstance3D] = []
	var shadows: MultiMeshInstance3D = null
	var citizens := PackedInt32Array()

var _seed: int = 0
## Who wears the guards' uniform: citizen -> true (CrowdGuards.of), read by the workers: replaced, never written in.
var guards: Dictionary = {}
var _looks: Array[Look] = []
var _of := PackedInt32Array()
var _height := PackedFloat32Array()
var _bounds := AABB()
## Who holds each place (CrowdSnapshot.holders): whose colours and size they have. Empty: the places' first.
var holders := PackedInt32Array():
	set(value):
		holders = value
		for c in mini(_height.size(), value.size()):
			_height[c] = CrowdLooks.height_of(_seed, value[c])


## The village's seed and how many citizens there are (a change gives them their looks again).
func configure(crowd_seed: int, count: int, village_m: float) -> void:
	_bounds = CrowdScene.bounds(village_m)
	if crowd_seed == _seed and _of.size() == count and not _looks.is_empty():
		return
	for look in _looks:
		for drawn_by in look.bands:
			drawn_by.queue_free()
		if look.shadows != null:
			look.shadows.queue_free()
	_looks.clear()
	_seed = crowd_seed
	_of.resize(count)
	_height.resize(count)
	var lists: Array = []
	for k in CrowdLooks.VARIANTS:
		lists.append([])
	for c in count:
		_of[c] = CrowdLooks.variant_of(crowd_seed, c)
		_height[c] = CrowdLooks.height_of(crowd_seed, holders[c] if c < holders.size() else c)
		(lists[_of[c]] as Array).append(c)
	for k in CrowdLooks.VARIANTS:
		var look := Look.new()
		look.citizens = PackedInt32Array(lists[k])
		_looks.append(look)


## The volume of hair of look [param variant] (CrowdBody.wig).
func wig_of(variant: int) -> ArrayMesh:
	return _looks[variant].body.wig if variant >= 0 and variant < _looks.size() and _looks[variant].body != null else null


func variant_of(citizen: int) -> int:
	return _of[citizen] if citizen < _of.size() else 0


func height_of(citizen: int) -> float:
	return _height[citizen] if citizen < _height.size() else 1.0


## Whether the variant's light body is made.
func is_ready(variant: int) -> bool:
	return variant < _looks.size() and _looks[variant].body != null


## How many variants have their light body.
func ready_count() -> int:
	var n := 0
	for look in _looks:
		if look.body != null:
			n += 1
	return n


## Whether everybody has a body (nobody is left to the capsules).
func all_ready() -> bool:
	for look in _looks:
		if look.body == null and not look.citizens.is_empty():
			return false
	return true


## Ask for the bodies not yet made (a few at a time) and take the finished ones.
func poll_bakes() -> void:
	if OS.has_feature("dedicated_server") or _looks.is_empty() or all_ready() or not HumanBuilder.warm() \
			or not HumanMeshCache.has_template():
		return
	HumanMeshCache.poll()
	var asked := 0
	for i in _looks.size():
		var look := _looks[i]
		if look.body != null or look.citizens.is_empty():
			continue
		look.body = CrowdBody.request(CrowdLooks.appearance(_seed, i))
		if look.body != null:
			var n := look.citizens.size()
			look.bands = [_drawn_by(look.body.close, null, n, "Close%d" % i), _drawn_by(look.body.mid, look.body.material, n, "Mid%d" % i),
					_drawn_by(look.body.far, look.body.material, n, "Far%d" % i)]
			look.shadows = _drawn_by(look.body.far, look.body.material, n, "Shadow%d" % i)
			look.shadows.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			continue
		asked += 1
		if asked >= 2 * HumanMeshCache.MAX_RUNNING:
			return


func _drawn_by(mesh: ArrayMesh, material: ShaderMaterial, count: int, label: String) -> MultiMeshInstance3D:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	multimesh.instance_count = count
	multimesh.visible_instance_count = 0
	# Said once: else the engine reads every instance again for it each time the buffer is given.
	multimesh.custom_aabb = _bounds
	var out := MultiMeshInstance3D.new()
	out.name = label
	out.multimesh = multimesh
	out.material_override = material
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	out.custom_aabb = _bounds
	add_child(out)
	return out


## Who wears what, for [method compose] (a worker must not read this node).
func wardrobe() -> Dictionary:
	var lists: Array = []
	for look in _looks:
		lists.append(look.citizens)
	return { "seed": _seed, "citizens": lists, "height": _height, "holders": holders, "close_m": close_m, "mid_m": mid_m, "most": most,
			"guards": guards }


## The instances of every look: `{ rows: { citizen: three times their place in the buffer, plus their band } (those within
## ROWS_M, who may have a puppet), looks: [[close buffer, close count, mid.., far..], ...] }`.
## Pure, any thread. [param viewer]: the camera, in the village's frame. [param gust]: CrowdLooks.clip_of's. [param once]: citizen ->
## [how far they are in a movement made once (0..1), how much further at the next look].
static func compose(wardrobe_now: Dictionary, viewer: Vector3, before: PackedVector3Array, pos: PackedVector3Array,
		hidden: PackedByteArray, yaw: PackedFloat32Array, walks: PackedByteArray, activity: PackedInt32Array,
		gust := 0.0, once := {}) -> Dictionary:
	var crowd_seed: int = wardrobe_now["seed"]
	var height: PackedFloat32Array = wardrobe_now["height"]
	var held_by: PackedInt32Array = wardrobe_now.get("holders", PackedInt32Array())
	var guards_now: Dictionary = wardrobe_now.get("guards", {})
	var close2: float = wardrobe_now["close_m"] * wardrobe_now["close_m"]
	var mid2: float = wardrobe_now["mid_m"] * wardrobe_now["mid_m"]
	var reach2 := _reach2(viewer, pos, hidden, wardrobe_now["most"])
	var lists: Array = wardrobe_now["citizens"]
	var made: Array = []
	made.resize(lists.size())
	var who_is := { "seed": crowd_seed, "holders": held_by, "guards": guards_now, "height": height }
	var bands := Vector3(close2, mid2, reach2)
	var moves := { "before": before, "pos": pos, "hidden": hidden, "yaw": yaw, "walks": walks, "activity": activity, "once": once }
	var work := func(i: int) -> void:
		made[i] = _compose_look(lists[i], who_is, bands, viewer, moves, gust)
	if pos.size() < CrowdScene.PART:
		for i in lists.size():
			work.call(i)
	elif not lists.is_empty():
		PerfTasks.wait_group(PerfTasks.add_group_task("crowd:compose", work, lists.size(), CrowdScene.MAX_PARTS), "crowd")
	var rows: Dictionary = {}
	for look: Array in made:
		rows.merge(look.pop_back())
	return { "rows": rows, "looks": made, "viewer": viewer }


## The instances of one look: [close buffer, close count, the same for mid and far, { citizen: row } for those close by].
## [param who_is], [param moves]: compose's, the same for every look. [param bands]: how far each band goes, squared (m2).
static func _compose_look(citizens: PackedInt32Array, who_is: Dictionary, bands: Vector3, viewer: Vector3, moves: Dictionary,
		gust: float) -> Array:
	var crowd_seed: int = who_is["seed"]
	var held_by: PackedInt32Array = who_is["holders"]
	var guards_now: Dictionary = who_is["guards"]
	var height: PackedFloat32Array = who_is["height"]
	var before: PackedVector3Array = moves["before"]
	var pos: PackedVector3Array = moves["pos"]
	var hidden: PackedByteArray = moves["hidden"]
	var yaw: PackedFloat32Array = moves["yaw"]
	var walks: PackedByteArray = moves["walks"]
	var activity: PackedInt32Array = moves["activity"]
	var once: Dictionary = moves["once"]
	var rows: Dictionary = {}
	var buffers: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var counts: Array[int] = [0, 0, 0]
	for band in 3:
		# Filled apart, one at a time: a buffer that two names hold is copied at each write.
		var buffer := PackedFloat32Array()
		buffer.resize(citizens.size() * STRIDE)
		var n := 0
		for c in citizens:
			if c >= pos.size() or hidden[c] != 0:
				continue
			var at := pos[c]
			var d2 := at.distance_squared_to(viewer)
			if d2 > bands.z or (0 if d2 <= bands.x else (1 if d2 <= bands.y else 2)) != band:
				continue
			var from: Vector3 = before[c] if c < before.size() else at
			var way := at - from
			if way.length_squared() > CrowdScene.JUMP_M * CrowdScene.JUMP_M:
				from = at
				way = Vector3.ZERO
			var h := height[c]
			var who := held_by[c] if c < held_by.size() else c
			var wide := CrowdLooks.width_of(crowd_seed, who)
			var s := sin(yaw[c])
			var k := cos(yaw[c])
			var o := n * STRIDE
			buffer[o] = k * wide
			buffer[o + 2] = s * wide
			buffer[o + 3] = from.x
			buffer[o + 5] = h
			buffer[o + 7] = from.y
			buffer[o + 8] = -s * wide
			buffer[o + 10] = k * wide
			buffer[o + 11] = from.z
			# The way in the citizen's own frame (turned back, unscaled).
			buffer[o + 12] = (k * way.x - s * way.z) / wide
			buffer[o + 13] = way.y / h
			buffer[o + 14] = (s * way.x + k * way.z) / wide
			buffer[o + 15] = float(walks[c])
			buffer[o + 17] = float(CrowdLooks.clip_of(crowd_seed, c, activity[c], walks[c], gust))
			if once.has(c):
				buffer[o + 16] = once[c][0]
				buffer[o + 18] = -once[c][1]
			else:
				buffer[o + 16] = CrowdLooks.phase_of(crowd_seed, c)
				buffer[o + 18] = WALK_RATE if walks[c] == 1 else 1.0
			buffer[o + 19] = float(CrowdLooks.colours_of(crowd_seed, who, guards_now.has(c)))
			if d2 < ROWS_M * ROWS_M:
				rows[c] = n * 3 + band
			n += 1
		buffers[band] = buffer
		counts[band] = n
	return [buffers[0], counts[0], buffers[1], counts[1], buffers[2], counts[2], rows]


## The squared distance to [param viewer] within which there are [param most_drawn] citizens out of doors (INF: all).
static func _reach2(viewer: Vector3, pos: PackedVector3Array, hidden: PackedByteArray, most_drawn: int) -> float:
	if pos.size() <= most_drawn:
		return INF
	var far := PackedFloat32Array()
	for c in pos.size():
		if hidden[c] == 0:
			far.append(pos[c].distance_squared_to(viewer))
	if far.size() <= most_drawn:
		return INF
	far.sort()
	return far[most_drawn]


## Draw what [method compose] made, but for the citizens of [param covered]: a real person (CrowdNear) stands for them.
func show_composed(composed: Dictionary, covered: PackedInt32Array) -> void:
	var rows: Dictionary = composed["rows"]
	var looks: Array = composed["looks"]
	# The shadows first: those of the real people too, who cast none of their own.
	for i in mini(looks.size(), _looks.size()):
		var look := _looks[i]
		if look.body == null or (looks[i][0] as PackedFloat32Array).size() != look.citizens.size() * STRIDE:
			continue
		_give(look.shadows.multimesh, looks[i][0], looks[i][1])
		# Around those alone: with the village's bounds, every lamp of the village would draw them all for its shadows.
		look.shadows.custom_aabb = AABB(composed["viewer"] - Vector3.ONE * (close_m + 2.0), Vector3.ONE * 2.0 * (close_m + 2.0))
	for c in covered:
		var row: int = rows.get(c, -1)
		if row < 0:
			continue
		var look: Array = looks[variant_of(c)]
		var side := 2 * (row % 3)
		var buffer: PackedFloat32Array = look[side]
		look[side] = null  # held by one name only while it is written: not copied
		for k in 12:
			buffer[row / 3 * STRIDE + k] = 0.0
		look[side] = buffer
	for i in mini(looks.size(), _looks.size()):
		var look := _looks[i]
		if look.body == null or (looks[i][0] as PackedFloat32Array).size() != look.citizens.size() * STRIDE:
			continue
		for band in 3:
			_give(look.bands[band].multimesh, looks[i][2 * band], looks[i][2 * band + 1])


static func _give(multimesh: MultiMesh, buffer: PackedFloat32Array, shown: int) -> void:
	if shown > 0:
		multimesh.buffer = buffer
	multimesh.visible_instance_count = shown


## Slide everyone to [param progress] (0..1) of the way to where they are.
func slide(progress: float) -> void:
	for look in _looks:
		if look.body != null:
			for material in look.body.materials:
				material.set_shader_parameter(&"progress", progress)
