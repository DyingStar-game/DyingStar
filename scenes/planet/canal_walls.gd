@tool
extends Node3D
## The canal walls of one terrain chunk with their real relief (CanalWallNative): meshes hung on the chunk's own node,
## finer as the viewer comes near, none past [constant FAR_M], where the terrain's flat wall and its shader are enough.
## The flat wall stays: the relief stands in front of it, so no gap can open between two meshes of different pitch.
## The collision has the same relief at one pitch (PlanetChunk._canal_wall_faces).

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
const CHECK_S := 0.2
const PARAMETERS := [&"chunk_origin_mod", &"chunk_center_local", &"chunk_pitch_m"]
## The one that changes once the chunk is there: where the star is.
const STAR := &"star_dir_world"

## Pitch (m) of the same relief in the collision.
const COLLISION_PITCH_M := 4.0

const ChunkWork := preload("res://scenes/planet/chunk_work.gd")

static var _script: Script
static var _tried := false
static var _mutex := Mutex.new()

var _data: PlanetData
var _chunk: MeshInstance3D
var _groups: Array[Dictionary] = []
## Their making, on a worker (_grouped).
var _grouping: ChunkWork
## Those whose mesh is on its way to its own shape.
var _easing: Array[Dictionary] = []
## Around all of them, and is any drawn or being built?
var _box := AABB()
var _idle := true
var _star: Variant
var _wait := 0.0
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
	if not mi.mesh.has_meta(META) or data.crack_noise().native == null:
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
	var walls: PackedVector3Array = mi.mesh.get_meta(META)
	var tints: PackedColorArray = mi.mesh.get_meta(COLOURS_META, PackedColorArray())
	node._grouping = ChunkWork.new("canal:groups", func() -> Array[Dictionary]: return _grouped(walls, tints))
	mi.add_child(node)


## The stretches [param walls] (rim a, rim b, foot) and their [param tints], by cells of GROUP_M.
static func _grouped(walls: PackedVector3Array, tints: PackedColorArray) -> Array[Dictionary]:
	var cells := {}
	for i in range(0, walls.size() - 2, 3):
		var key := Vector3i(((walls[i] + walls[i + 1]) * 0.5 / GROUP_M).floor())
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(i)
	var groups: Array[Dictionary] = []
	for key: Vector3i in cells:
		var list := PackedVector3Array()
		var some := PackedColorArray()
		for i: int in cells[key]:
			list.append_array(walls.slice(i, i + 3))
			if tints.size() == walls.size():
				some.append_array(tints.slice(i, i + 3))
		var box := AABB(list[0], Vector3.ZERO)
		for p in list:
			box = box.expand(p)
		groups.append({"walls": list, "tints": some, "box": box,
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
				g.work = ChunkWork.new("canal:walls", func() -> ArrayMesh: return _build(a, tints, slot, from))
		_idle = _idle and g.node == null and g.work == null


## The share [param step] of the way back to the shape replaced, as drawn: without a jerk at either end.
static func eased(step: float) -> float:
	return step * step * (3.0 - 2.0 * step)


## The pitch wanted at [param dist] m for a group drawn at [param now] (0 = not drawn).
static func pitch_at(dist: float, now: float) -> float:
	for level: Array in LEVELS:
		var limit: float = level[0]
		if now > 0.0:
			limit *= 1.0 + HOLD if now <= level[1] else 1.0
		if dist < limit:
			return level[1]
	return 0.0


## [param from]: the pitch of the mesh it takes the place of, 0 for the flat wall.
static func _build(args: Array, tints: PackedColorArray, slot: int, from: float) -> ArrayMesh:
	var n: RefCounted = _script.new()
	n.From = from
	var a: Array = n.callv("Build", args)
	var count := (a[0] as PackedVector3Array).size()
	if count == 0:
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = a[0]
	arrays[Mesh.ARRAY_NORMAL] = a[1]
	arrays[Mesh.ARRAY_INDEX] = a[2]
	arrays[Mesh.ARRAY_COLOR] = n.Colours(tints, a[4])
	arrays[Mesh.ARRAY_CUSTOM0] = a[3]
	arrays[Mesh.ARRAY_CUSTOM2] = a[5]
	arrays[Mesh.ARRAY_CUSTOM3] = n.Weights(count, slot)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT))
	return mesh


func _show(g: Dictionary, mesh: ArrayMesh, pitch: float) -> void:
	if g.node != null:
		(g.node as Node).queue_free()
		g.node = null
	g.pitch = pitch
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _chunk.get_active_material(0)
	mi.layers = _chunk.layers
	_follow(mi)
	mi.set_instance_shader_parameter("nova_palette", _chunk.get_instance_shader_parameter("nova_palette"))
	if g.step <= 0.0:
		_easing.append(g)
	g.step = 1.0
	mi.set_instance_shader_parameter(&"lod_morph", 1.0)
	add_child(mi)
	g.node = mi


## What the chunk's shader is told per chunk.
func _follow(mi: MeshInstance3D) -> void:
	for p: StringName in PARAMETERS:
		mi.set_instance_shader_parameter(p, _chunk.get_instance_shader_parameter(p))
	mi.set_instance_shader_parameter(STAR, _chunk.get_instance_shader_parameter(STAR))


## The star has moved since the last look: all of them are told.
func _turn_to_star() -> void:
	var star: Variant = _chunk.get_instance_shader_parameter(STAR)
	if star == _star:
		return
	_star = star
	for mi: MeshInstance3D in get_children():
		mi.set_instance_shader_parameter(STAR, star)
