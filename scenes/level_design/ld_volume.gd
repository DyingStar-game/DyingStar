class_name LdVolume
extends NetStaticBody
## One whitebox volume of the level designers' sandbox: a box, a cylinder, a ramp or a flight of stairs
## (LdShapes), or one built from dimensions — a room, a curved wall, a curved corridor. Solid, or a
## PERCEMENT (`cut`), which draws as a faint red ghost and cuts the solid volumes of its plan it goes
## through (LdPlan, LdCutters): a door, a window, a corridor through a wall.
##
## Networked as `ld_volume` under its plan (an LdPlan), its pose local to the plan. Its look comes from
## replicated data only — shape, size, cut, tint, label, steps, wall, ceiling, angle, span — applied by
## apply_prop_data, so a late
## joiner rebuilds the same volume from the same snapshot. The server keeps the collision (the players
## walk on it there); clients draw it, with the collision too, which the footsteps read.
##
## Never publishes its pose by itself (PropSync.server_publishes_pose off): it moves only when a level
## designer moves it, and LdActions publishes that change. Thousands of them must cost nothing per tick.

const TYPE_NAME := "ld_volume"
const SCENE_PATH := "scenes/level_design/ld_volume.tscn"
const GROUP := &"ld_volume"
## A label is read up to this distance (m).
const LABEL_RANGE_M := 40.0
## How far (m) in front of the volume's surface its label floats.
const LABEL_LIFT_M := 0.08
## The red ghosts of the percements: seen only while a level designer holds the zapette out (LdClient),
## the holes they open stay. A ghost made meanwhile takes the current state.
const CUTTER_GHOST_GROUP := &"ld_cutter_ghost"
static var cutter_ghosts_shown: bool = false

var shape: String = LdShapes.BOX
var size: Vector3 = Vector3.ONE
var cut: bool = false
var tint: int = 0
var label: String = ""
var steps: int = 0
## The built shapes' dimensions (LdShapes.clamp_extra): wall thickness (m), a room's ceiling, an arc's
## angle (deg), a corridor's clear width (m).
var wall: float = LdShapes.DEFAULT_EXTRA["wall"]
var ceiling: bool = false
var angle: float = LdShapes.DEFAULT_EXTRA["angle"]
var span: float = LdShapes.DEFAULT_EXTRA["span"]
## The GROUP it belongs to ("" for none): the volumes sharing an id go together — one click takes them all,
## and they are carried, turned, painted, copied and deleted as one (LdTool). Given by the server only
## (LdActions: ld_group, a prefab put down, a copy).
var group: String = ""
## An OBJECT rather than a plain volume when not empty (LdItems: a lamp, a spotlight, a switch), with its
## settings.
var kind: String = ""
var item: Dictionary = {}

## What _rebuild made (meshes, shapes, the CSG combiner), freed by the next one.
var _built: Array[Node] = []
## The percements that cut this solid: [{parts, transform (relative to this volume)}] (LdPlan).
var _cutters: Array = []
var _cutters_signature: String = ""
var _shown: bool = true
var _label_node: Label3D = null
var _parts: Array[Dictionary] = []


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group(GROUP)
	collision_layer = 1  # world: walked on, stood on
	collision_mask = 0
	set_process(false)  # only a labelled volume moves its label (_rebuild_label)
	_rebuild()
	_tell_plan()


func _exit_tree() -> void:
	_tell_plan()  # a percement leaving takes its hole with it


## CLIENT: show or hide every percement's ghost under [param tree] (the zapette out or put away).
static func show_cutter_ghosts(tree: SceneTree, on: bool) -> void:
	cutter_ghosts_shown = on
	tree.call_group(CUTTER_GHOST_GROUP, "set_visible", on)


## Replicated data (and the server's own edits, LdActions): what the volume is. The pose is applied by
## PropSync before this is called.
func apply_prop_data(data: Dictionary) -> void:
	var raw: Dictionary = data
	if not data.has("shape") or not data.has("kind"):
		raw = data.duplicate()
		raw["shape"] = data.get("shape", shape)  # a size alone is clamped for the shape the volume already has
		raw["kind"] = data.get("kind", kind)  # settings alone are clamped for the kind it already is
	var fields: Dictionary = LdRules.volume_fields(raw)
	var changed := false
	for key in fields:
		if get(key) != fields[key]:
			set(key, fields[key])
			changed = changed or key != "group"  # a group says who it goes with, not what it looks like
	if not is_inside_tree():
		return
	if changed:
		_rebuild()
	_tell_plan()  # the pose may have changed too: the plan re-checks which cutters go where


## The plan this volume belongs to (its parent), or null.
func plan() -> LdPlan:
	return get_parent() as LdPlan


func yaw_deg() -> float:
	return rad_to_deg(rotation.y)


## True when it leans (pitch or roll): the grid's snapping and the yaw-only tools then let it be.
func tilted() -> bool:
	return absf(rotation.x) > 1e-4 or absf(rotation.z) > 1e-4


## What the volume is, as the wire carries it (and the export reads it).
func fields() -> Dictionary:
	return {
		"shape": shape, "size": {"x": size.x, "y": size.y, "z": size.z}, "cut": cut, "tint": tint,
		"label": label, "steps": steps, "wall": wall, "ceiling": ceiling, "angle": angle, "span": span,
		"kind": kind, "item": item, "group": group,
	}


## The built shapes' dimensions, as LdShapes reads them.
func extra() -> Dictionary:
	return {"wall": wall, "ceiling": ceiling, "angle": angle, "span": span}


## What the volume is made of (LdShapes parts), in its own frame — kept from the last build: a curved
## wall is dozens of parts, and the aim asks every frame.
func parts() -> Array[Dictionary]:
	if _parts.is_empty():
		_parts = LdItems.parts(kind, size, item) if kind != "" else LdShapes.parts(shape, size, steps, extra())
	return _parts


## The box its parts fill, in its own frame (a quarter of a curved wall fills a quarter).
func bounds() -> AABB:
	if kind != "":
		return LdItems.bounds(kind, size, item)
	return LdShapes.bounds(shape, size, steps, extra())


## Whether this object's circuit is on in its plan (a lamp lit, a switch up); true for a plain volume.
func circuit_on() -> bool:
	var p := plan()
	return p == null or p.circuit_on(str(item.get("circuit", "")))


## Its plan's circuits changed: a lamp or a switch shows its new state.
func refresh_circuit() -> void:
	if kind != "" and is_inside_tree():
		_rebuild()


## The percements cutting this solid (LdPlan): rebuilt only when they changed. [param signature] says
## what they are, so an unchanged set costs nothing.
func set_cutters(cutters: Array, signature: String) -> void:
	if signature == _cutters_signature:
		return
	_cutters = cutters
	_cutters_signature = signature
	_rebuild()


## Hidden with its plan: not drawn, not solid.
func set_shown(on: bool) -> void:
	if on == _shown:
		return
	_shown = on
	visible = on
	_apply_solidity()


func _tell_plan() -> void:
	var p := plan()
	if p != null:
		p.queue_cut_refresh()


func _rebuild() -> void:
	for node in _built:
		if is_instance_valid(node):
			node.queue_free()
	_built.clear()
	var server: bool = GameOrchestrator.is_server()
	_parts = []
	if kind != "":
		_built.append_array(LdItems.build(self, server, circuit_on()))
		if not server:
			var icon: Node = LdItems.add_icon(self)
			if icon != null:
				_built.append(icon)
		_rebuild_label(server)
		return
	var parts: Array[Dictionary] = parts()
	if cut:
		# A percement is a ghost: a nearly clear fill and bright edges, never solid, never a shadow — the
		# hole it opens in the wall stays in plain view through it.
		if not server:
			var ghost: Array[Dictionary] = []
			for part in parts:
				ghost.append(LdGeometry.grown(part, LdGeometry.CUTTER_GHOST_MARGIN_M))
			var drawn: Array[Node] = LdGeometry.add_meshes(self, ghost, LdGeometry.CUTTER_MATERIAL, Callable(), false)
			drawn.append(LdGeometry.add_outline(self, ghost, LdGeometry.CUTTER_COLOUR))
			for node in drawn:
				node.add_to_group(CUTTER_GHOST_GROUP)
				(node as Node3D).visible = cutter_ghosts_shown
			_built.append_array(drawn)
	elif not _cutters.is_empty():
		var combiner: CSGCombiner3D = LdGeometry.csg_of(parts, _cutters, tint, _grid_offset(Vector3.ZERO), true)
		combiner.visible = not server
		add_child(combiner)
		_built.append(combiner)
	else:
		if not server:
			_built.append_array(LdGeometry.add_meshes(self, parts, LdGeometry.grid_material(tint), _grid_offset, true))
		_built.append_array(LdGeometry.add_shapes(self, parts))
	_rebuild_label(server)
	_apply_solidity()


func _rebuild_label(server: bool) -> void:
	if server or label == "":
		if _label_node != null:
			_label_node.queue_free()
			_label_node = null
		set_process(false)
		return
	if _label_node == null:
		_label_node = Label3D.new()
		_label_node.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_label_node.font_size = 48
		_label_node.pixel_size = 0.004
		_label_node.outline_size = 12
		_label_node.modulate = Color(1, 1, 1)
		_label_node.outline_modulate = Color(0, 0, 0, 0.8)
		_label_node.no_depth_test = false
		_label_node.visibility_range_end = LABEL_RANGE_M
		add_child(_label_node)
	_label_node.text = label
	_place_label()
	set_process(true)


## CLIENT: a label stands just in front of the face turned to the eye, at its middle — not over the top,
## where a ceiling hid it (Mapper, 2026-11-30). Moved every frame, only for the volumes that have one.
func _process(_delta: float) -> void:
	_place_label()


func _place_label() -> void:
	if _label_node == null or not is_inside_tree():
		return
	var box: AABB = bounds()
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		_label_node.position = Vector3(box.get_center().x, box.end.y + 0.3, box.get_center().z)
		return
	_label_node.position = label_spot(box, to_local(camera.global_position))


## Where a label goes for a volume filling [param box] seen from [param eye] (both in its own frame): out
## of the box's middle towards the eye, just past its surface that way. Pure, for the tests.
static func label_spot(box: AABB, eye: Vector3) -> Vector3:
	var centre: Vector3 = box.get_center()
	var towards: Vector3 = eye - centre
	if towards.length_squared() < 1e-6:
		return centre
	towards = towards.normalized()
	var half: Vector3 = box.size * 0.5
	var reach: float = absf(towards.x) * half.x + absf(towards.y) * half.y + absf(towards.z) * half.z
	return centre + towards * (reach + LABEL_LIFT_M)


## Shapes on, or off while hidden (a hidden plan is walked through).
func _apply_solidity() -> void:
	for node in _built:
		if node is CollisionShape3D:
			(node as CollisionShape3D).disabled = not _shown
		elif node is CSGCombiner3D:
			(node as CSGCombiner3D).use_collision = _shown


## Where a mesh sits on its plan's metre grid, modulo a metre: the plan-local position of a part of
## origin [param part_origin], in this volume's (turned) axes. The grid lines of two volumes then meet.
func _grid_offset(part_origin: Vector3) -> Vector3:
	var on_plan: Vector3 = basis.inverse() * position + part_origin
	return Vector3(fposmod(on_plan.x, 1.0), fposmod(on_plan.y, 1.0), fposmod(on_plan.z, 1.0))
