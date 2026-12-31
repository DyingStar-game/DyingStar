@tool
extends "res://scenes/planet/hung_rock.gd"
## The canal walls of one terrain chunk with their real relief (CanalWallNative): meshes hung on the chunk's own node,
## finer as the viewer comes near, none past [constant FAR_M], where the terrain's flat wall and its shader are enough.
## The flat wall stays: the relief stands in front of it, so no gap can open between two meshes of different pitch.
## The collision has the same relief at one pitch (PlanetChunk._canal_wall_faces).
## The heap of broken rock at their foot (CanalTalus) is in the same meshes.

const CanalTalus := preload("res://scenes/planet/canal_talus.gd")
const NATIVE := "res://scenes/planet/native/CanalWallNative.cs"
## The chunk mesh's stretches of wall (PlanetChunk): rim a, rim b, foot, from the chunk's centre.
const META := &"canal_walls"
## The slot of the chunk's Nova palette the walls wear.
const SLOT_META := &"canal_walls_slot"
## The ground's colour at each of its points.
const COLOURS_META := &"canal_walls_colors"
## Up to this distance (m), this pitch (m).
const LEVELS := [[80.0, 1.0], [280.0, 2.0], [620.0, 3.5], [1300.0, 8.0], [3200.0, 15.0]]
const FAR_M := 3200.0
## The stretches are meshed together by cells of this side (m).
const GROUP_M := 90.0
## A group changes pitch once the viewer is this far past the limit (share).
const HOLD := 0.12
## A new mesh starts on the shape of the one it replaces and takes its own in this long (s).
const EASE_S := 1.2

## Pitch (m) of the same relief in the collision.
const COLLISION_PITCH_M := 4.0

static var _script: Script
static var _tried := false
static var _mutex := Mutex.new()

var _data: PlanetData
var _groups: Array[Dictionary] = []
## Their making, on a worker (_grouped).
var _grouping: ChunkWork
## Those whose mesh is on its way to its own shape.
var _easing: Array[Dictionary] = []
## Around all of them, and is any drawn or being built?
var _box := AABB()
var _idle := true
# Read on the main thread for the workers.
var _centre := Vector3.ZERO
var _slot := 0
var _pitch_m := 0.0


## CanalWallNative, null without the C# assembly (the walls then stay flat, drawn and met alike).
static func native_script() -> Script:
	_mutex.lock()
	if not _tried:
		_tried = true
		_script = NativeScript.load_usable(NATIVE, ["Build", "Faces", "Weights", "Colours"])
	_mutex.unlock()
	return _script


## Hangs the walls of chunk [param mi] on it, when its mesh has some.
static func dress(mi: MeshInstance3D, data: PlanetData) -> void:
	if not (mi.mesh.has_meta(META) or mi.mesh.has_meta(CanalTalus.META)) or data.crack_noise().native == null:
		return
	if native_script() == null:
		return
	var node = new()
	node.name = "CanalWalls"
	node._data = data
	node._chunk = mi
	node._centre = mi.position
	node._slot = int(mi.mesh.get_meta(SLOT_META, 0))
	node._pitch_m = data.terrain_vertex_spacing_m()
	var walls: PackedVector3Array = mi.mesh.get_meta(META, PackedVector3Array())
	var tints: PackedColorArray = mi.mesh.get_meta(COLOURS_META, PackedColorArray())
	var floor: Dictionary = mi.mesh.get_meta(CanalTalus.META, {})
	var rise := mi.position.normalized() * data.crack_depth_m
	node._grouping = ChunkWork.new("canal:groups", func() -> Array[Dictionary]: return _grouped(walls, tints, floor, rise))
	mi.add_child(node)


## The stretches [param walls] (rim a, rim b, foot) and their [param tints], by cells of GROUP_M, each with the triangles of
## [param floor] (CanalTalus.floor_of) under it: [param rise] from them, the way up to the rim.
static func _grouped(walls: PackedVector3Array, tints: PackedColorArray, floor := {}, rise := Vector3.ZERO) -> Array[Dictionary]:
	var cells := {}
	for i in range(0, walls.size() - 2, 3):
		var key := Vector3i(((walls[i] + walls[i + 1]) * 0.5 / GROUP_M).floor())
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(i)
	var heaps := {}
	var points: PackedVector3Array = floor.get("points", PackedVector3Array())
	for i in range(0, points.size() - 2, 3):
		var key := Vector3i((((points[i] + points[i + 1] + points[i + 2]) / 3.0 + rise) / GROUP_M).floor())
		if not heaps.has(key):
			heaps[key] = {"res": floor.res, "tris": PackedInt32Array(), "points": PackedVector3Array(),
					"shares": PackedFloat32Array(), "tints": PackedColorArray()}
			if not cells.has(key):
				cells[key] = []
		for array: String in ["tris", "points", "shares", "tints"]:
			heaps[key][array].append_array(floor[array].slice(i, i + 3))
	var groups: Array[Dictionary] = []
	for key: Vector3i in cells:
		var list := PackedVector3Array()
		var some := PackedColorArray()
		for i: int in cells[key]:
			list.append_array(walls.slice(i, i + 3))
			if tints.size() == walls.size():
				some.append_array(tints.slice(i, i + 3))
		var heap: Dictionary = heaps.get(key, {})
		var all := list + (heap.get("points", PackedVector3Array()) as PackedVector3Array)
		var box := AABB(all[0], Vector3.ZERO)
		for p in all:
			box = box.expand(p)
		groups.append({"walls": list, "tints": some, "heap": heap, "box": box,
				"pitch": 0.0, "asked": 0.0, "work": null, "node": null, "step": 0.0})
	return groups


func _process(delta: float) -> void:
	if _grouping != null:
		if not _grouping.done():
			return
		_groups = _grouping.result()
		_grouping = null
		_box = _groups[0].box if not _groups.is_empty() else AABB()
		for g in _groups:
			_box = _box.merge(g.box)
	for k in range(_easing.size() - 1, -1, -1):
		var g := _easing[k]
		g.step = move_toward(g.step, 0.0, delta / EASE_S)
		if g.node != null:
			(g.node as MeshInstance3D).set_instance_shader_parameter(&"lod_morph", eased(g.step))
		if g.step <= 0.0 or g.node == null:
			g.step = 0.0
			_easing.remove_at(k)
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = CHECK_S * randf_range(0.8, 1.2)  # not all the chunks in the same frame
	var cam := get_viewport().get_camera_3d()
	if cam == null or not is_visible_in_tree():
		return
	var eye := to_local(cam.global_position)
	if _idle and eye.clamp(_box.position, _box.end).distance_to(eye) > FAR_M:
		return
	_turn_to_star()
	_idle = true
	for g in _groups:
		var box: AABB = g.box
		var near := eye.clamp(box.position, box.end).distance_to(eye)
		var want := pitch_at(near, g.pitch)
		if g.work != null and g.work.done():
			var mesh: ArrayMesh = g.work.result()
			g.work = null
			_show(g, mesh, g.asked)
		elif g.work == null and want != g.pitch:
			if want == 0.0:
				_show(g, null, 0.0)
			else:
				g.asked = want
				var a := [g.walls, _centre, want, _data.radius, _data.crack_noise().native, _data.crack_spacing_m, _pitch_m, true]
				var tints: PackedColorArray = g.tints
				var slot := _slot
				var from: float = g.pitch
				var heap: Dictionary = g.heap
				var native := CanalTalus.native_for(_data, _centre, _pitch_m) if not heap.is_empty() else null
				g.work = ChunkWork.new("canal:walls", func() -> ArrayMesh: return _build(a, tints, slot, from, native, heap))
		_idle = _idle and g.node == null and g.work == null


## The pitch wanted at [param dist] m for a group drawn at [param now] (0 = not drawn).
static func pitch_at(dist: float, now: float) -> float:
	for level: Array in LEVELS:
		var limit: float = level[0]
		if now > 0.0:
			limit *= 1.0 + HOLD if now <= level[1] else 1.0
		if dist < limit:
			return level[1]
	return 0.0


## [param from]: the pitch of the mesh it takes the place of, 0 for the flat wall. [param talus]: the CanalTalusNative that lays
## [param heap] at the walls' foot, null without one.
static func _build(args: Array, tints: PackedColorArray, slot: int, from: float, talus: RefCounted = null, heap := {}) -> ArrayMesh:
	var n: RefCounted = _script.new()
	n.From = from
	var a: Array = n.callv("Build", args)
	var colours: PackedColorArray = n.Colours(tints, a[4])
	if talus != null:
		talus.From = from
		a.append(colours)
		var both: Array = talus.Build(heap.tris, heap.points, heap.shares, heap.tints, heap.res, args[2], true, a)
		a = [both[0], both[1], both[2], both[3], null, both[4]]
		colours = both[5]
	var count := (a[0] as PackedVector3Array).size()
	if (a[2] as PackedInt32Array).is_empty():
		return null
	return _mesh_from(a[0], a[1], a[2], colours, null, a[3], a[5], n.Weights(count, slot))


func _show(g: Dictionary, mesh: ArrayMesh, pitch: float) -> void:
	if g.node != null:
		(g.node as Node).queue_free()
		g.node = null
	g.pitch = pitch
	if mesh == null:
		return
	if g.step <= 0.0:
		_easing.append(g)
	g.step = 1.0
	g.node = _hung(mesh, 1.0)
