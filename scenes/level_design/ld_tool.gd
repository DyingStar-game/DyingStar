class_name LdTool
extends Node
## CLIENT: the level designer's zapette — one tool for everything, its beam coloured by what it does:
##
##   NEUTRAL white  aim, SELECT and EDIT: a click selects the aimed volume alone, a click on it again
##                  opens its edit window (edit_requested, LdEditor); Shift + click adds it to the
##                  selection or takes it out, a click on nothing empties it. The selection carries the
##                  HANDLES (LdGizmo): press one, aim, let go — slide along an axis, push a face, turn
##                  about an axis. They stand on the PIVOT (LdPivot) and follow the object's own axes or
##                  the block's (L, gizmo_local). Where the tool starts, and where the right click always
##                  brings it back (a second one there empties the selection)
##
## The functions below act on the whole SELECTION when the volume they are used on is part of it: carry
## it, paint it, delete it (Del too), turn it (K: several turn together, about their middle).
##
## Volumes can be GROUPED (Ctrl+G; Ctrl+Shift+G takes them apart; a prefab is put down as one group): a
## click on one of a group selects them all, a second click on one of them takes it alone (and a third
## opens its window); used on a volume that is not selected, a function acts on its whole group.
##   PLACE  green   click, stretch the base, click, stretch the height, click (LdGesture)
##   MOVE   blue    click a volume, carry it, click to drop it; Ctrl + wheel sends it further / nearer;
##                  K turns the aimed volume
##   PAINT  purple  click: the current colour (and label, when one is set) on the aimed volume
##   DELETE red     click: the aimed volume is gone
##   MEASURE yellow click a point, click another: a ruler between them, its length written, seen by all
##   DRAW   orange  hold the click and draw on a wall or the floor: a pencil stroke in the current colour,
##                  seen by all (an LdItems.NOTE)
##
## The beam is bright on something it can act on, dim otherwise. Everything is computed in the block's
## frame (LdAim) and drawn under the sandbox node, so nothing here ever touches astronomic coordinates.
## The tool only ASKS (client_send_action_to_server): what the server accepts comes back replicated.

signal state_changed
## A NEUTRAL click on [param volume]: its edit window should open.
signal edit_requested(volume: LdVolume)

enum Mode { NEUTRAL, PLACE, MOVE, PAINT, DELETE, MEASURE, DRAW }

## Colour of the beam per mode.
const MODE_COLOURS: Dictionary = {
	Mode.NEUTRAL: Color(0.86, 0.89, 0.94),
	Mode.PLACE: Color(0.35, 1.0, 0.45),
	Mode.MOVE: Color(0.35, 0.65, 1.0),
	Mode.PAINT: Color(0.78, 0.45, 1.0),
	Mode.DELETE: Color(1.0, 0.3, 0.25),
	Mode.MEASURE: LdItems.RULER_COLOUR,
	Mode.DRAW: Color(1.0, 0.6, 0.2),
}
const MODE_KEYS: Dictionary = {
	Mode.NEUTRAL: "%%LD_MODE_NEUTRAL",
	Mode.PLACE: "%%LD_MODE_PLACE", Mode.MOVE: "%%LD_MODE_MOVE", Mode.PAINT: "%%LD_MODE_PAINT",
	Mode.DELETE: "%%LD_MODE_DELETE",
	Mode.MEASURE: "%%LD_MODE_MEASURE",
	Mode.DRAW: "%%LD_MODE_DRAW",
}
## Grid steps (m) the J key cycles through: from the metre down to the centimetre.
const GRIDS: Array[float] = [1.0, 0.5, 0.25, 0.1, 0.01]
## Yaw step (deg) of the K key.
const YAW_STEP_DEG := 15.0
## Where the beam leaves the body, local to it (the right hand, as the mining tool holds its drill).
const HAND_OFFSET := Vector3(0.4, 1.0, -0.4)
## How often (s) the list of aimable volumes is gathered again.
const VOLUMES_REFRESH_S := 0.25

var mode: Mode = Mode.NEUTRAL
var shape: String = LdShapes.BOX
var cut: bool = false
var grid: float = 1.0
var yaw_deg: float = 0.0
var tint: int = 0
var label: String = ""
## The plan new volumes go to ("" = the server picks the player's own, or makes one).
var active_plan: String = ""
## The dimensions the built shapes (LdShapes.PRESET_SHAPES) are placed with, in one click: per shape,
## {size, wall, ceiling, angle, span} — a room's outer L x h x l, a curved wall's or corridor's outer
## diameter and height in size.x / size.y. Set in the panel.
var presets: Dictionary = {
	LdShapes.ROOM: {"size": Vector3(6, 3, 4), "wall": 0.3, "ceiling": false},
	LdShapes.ARC: {"size": Vector3(10, 3, 10), "wall": 0.3, "angle": 90.0},
	LdShapes.CORRIDOR: {"size": Vector3(16, 3, 16), "wall": 0.3, "angle": 90.0, "span": 3.0},
}
## What the beam points at right now (LdAim.cast), block-local.
var aim: Dictionary = {}
## The prefab PLACE puts down (LdPrefab), or null: picked in the panel, dropped by the right click or by
## picking a shape.
var prefab: LdPrefab = null
## The object PLACE puts down (LdItems kind: a lamp, a spotlight, a switch), or "", with its settings.
var item_kind: String = ""
var item_settings: Dictionary = LdItems.DEFAULT_ITEM.merged({"marker": "spawn", "gravity": 1.62})
## The gabarit PLACE puts down (an LdTemplates entry), or {}.
var template: Dictionary = {}
## MEASURE: the first point of the ruler being drawn (block-local), or null.
var _measure_from: Variant = null
## The selected volumes (NEUTRAL clicks), outlined in SELECTION_COLOUR.
var selection: Array[LdVolume] = []
## The selection's outline.
const SELECTION_COLOUR := Color(0.35, 0.95, 1.0, 0.95)

var _player: Node3D = null
var _camera: Camera3D = null
## While a library card is dragged into the world: the screen point (px) the tool aims through instead of
## the crosshair (LdLibrary drag and drop). Negative = the crosshair.
var screen_point := Vector2(-1.0, -1.0)
var _active: bool = false
var _gesture := LdGesture.new()
var _grabbed: LdVolume = null
var _grab_offset: Vector3 = Vector3.ZERO
var _grab_level: float = 0.0
var _grab_pos: Vector3 = Vector3.ZERO
## Where the carried volume started (block-local): the group follows it by the same move.
var _grab_from: Vector3 = Vector3.ZERO
## How much further (m, along the look, level) Ctrl + wheel has sent the carried volume.
var _grab_push: float = 0.0
## The least a notch of Ctrl + wheel carries a volume (m), whatever the grid.
const CARRY_MIN_STEP_M := 0.25
var _volumes: Array = []
var _volumes_age: float = INF
var _sandbox: LdSandbox = null
var _visuals: Node3D = null
var _beam_mesh: ImmediateMesh = null
var _lines_mesh: ImmediateMesh = null
var _line_material: StandardMaterial3D = null
var _ghost: Node3D = null
var _ghost_key: String = ""
var _ghost_material: StandardMaterial3D = null
var _dims: Label3D = null
var _cell: MeshInstance3D = null
var _prefab_ghost: Node3D = null
## DELETE: the prop of the game the beam meets when no volume is aimed (a physics ray: props have no
## analytic shape), or null.
var _prop_target: Node3D = null
var _prefab_ghost_key: String = ""
## The handles (LdGizmo) over the selection now: {pivot, basis, can_scale, s}, or {} when not shown.
var _gizmo: Dictionary = {}
## The handle the beam is on ({kind, axis, sign, t}), or {}.
var _hover: Dictionary = {}
## The drag under way on a handle: {handle, axis_dir, pivot, start, items, preview, label}, or {}.
var _drag: Dictionary = {}
var _gizmo_mesh: ImmediateMesh = null
var _gizmo_material: StandardMaterial3D = null
## Off while the edit window is open: its fields, not the handles, take the clicks.
var gizmo_enabled: bool = true
## The handles follow the selected object's own axes (they turn with it), or — off — the block's, always
## square. Toggled by L (toggle_gizmo_space), kept by LdPrefs.
var gizmo_local: bool = true
## The point of the selection the handles stand on and turn about (LdPivot): the edit window's.
var pivot: Vector3i = LdPivot.DEFAULT
## This frame's eye and beam direction (block-local), for the clicks that start a drag or a stroke.
var _eye: Vector3 = Vector3.ZERO
var _dir: Vector3 = Vector3.FORWARD
## DRAW: the stroke being drawn (block-local points) and the face it started on, while the click is held.
var _stroke := PackedVector3Array()
var _stroke_normal: Vector3 = Vector3.UP
var _drawing: bool = false
## The width (m) of the pencil's strokes.
var note_width: float = LdItems.DEFAULT_NOTE_WIDTH_M
## A stroke's points stand this far (m) off the face, so the ink never flickers against it.
const STROKE_LIFT_M := 0.004
## A new point every this many metres per metre of distance (at least STROKE_MIN_STEP_M).
const STROKE_STEP_RATIO := 0.004
const STROKE_MIN_STEP_M := 0.015
## LINKING (from a switch's edit window): the circuit a click on a lamp puts it on, or "". The right click
## ends it.
var link_circuit: String = ""
## Circuit links are drawn up to this far (m) from the eye.
const CIRCUIT_RANGE_M := 80.0
## Dashes of the circuit links (m): drawn, then left out.
const DASH_M := 0.25
const GAP_M := 0.15
## A percement started on a wall: {start, normal (horizontal), part_frame, part_size, far}, or {}.
var _wall_cut: Dictionary = {}
## The plan the percement being stretched goes to (cut_plan), "" for the active one.
var _cut_plan: String = ""
## How far (m) past each face of the wall a percement started on it reaches, so the hole goes through.
const WALL_CUT_MARGIN_M := 0.05
## A volume's ghost is drawn this much (m) inside its true faces, so it never flickers against a wall it
## is placed onto (z-fighting); its size written over it stays the true one.
const GHOST_INSET_M := 0.004


func setup(player: Node3D, camera: Camera3D) -> void:
	_player = player
	_camera = camera
	gizmo_local = LdPrefs.read("gizmo_local", true) == true
	_line_material = StandardMaterial3D.new()
	_line_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_line_material.vertex_color_use_as_albedo = true
	_line_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_line_material.no_depth_test = true
	_ghost_material = StandardMaterial3D.new()
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_gizmo_material = StandardMaterial3D.new()
	_gizmo_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_gizmo_material.vertex_color_use_as_albedo = true
	_gizmo_material.no_depth_test = true
	_gizmo_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_gizmo_material.render_priority = 2


func is_active() -> bool:
	return _active


## Out and pointing, or put away. Putting it away drops whatever gesture was under way.
func set_active(on: bool) -> void:
	if on == _active:
		return
	_active = on
	_cancel_gestures()
	mode = Mode.NEUTRAL  # out of the pocket, the zapette does nothing until a function is picked
	if not on:
		_drop_visuals()
	elif _player != null and _player.has_method("stow_mining_tool"):
		_player.stow_mining_tool()
	state_changed.emit()


func set_mode(value: Mode) -> void:
	mode = value
	_measure_from = null
	_cancel_gestures()
	state_changed.emit()


## Drop every gesture under way: a placement, a carried volume, a handle's drag, a stroke, a percement
## on a wall.
func _cancel_gestures() -> void:
	link_circuit = ""
	_gesture.cancel()
	_grabbed = null
	_drag = {}
	_drawing = false
	_stroke.clear()
	_wall_cut = {}


## Put decor [param key] (LdDecor) down with the next clicks.
func set_decor(key: String) -> void:
	item_settings["decor"] = LdDecor.valid_key(key)
	set_item(LdItems.DECOR)


## Put objects of [param kind] down with the next clicks (PLACE): against the aimed face.
## A dragged library card was let go: put what is in hand where the pointer aims, then aim through the
## crosshair again.
func drop_here() -> void:
	if _active and mode == Mode.PLACE:
		_primary()
	screen_point = Vector2(-1.0, -1.0)


func set_item(kind: String) -> void:
	if kind == LdItems.RULER:
		set_mode(Mode.MEASURE)  # a ruler is drawn by measuring
		return
	item_kind = LdItems.valid_kind(kind)
	template = {}
	prefab = null
	cut = false
	mode = Mode.PLACE
	_gesture.cancel()
	state_changed.emit()


## Put gabarit [param key] (LdTemplates) down with the next clicks (PLACE).
func choose_template(key: String) -> void:
	template = LdTemplates.entry(key)
	item_kind = ""
	prefab = null
	mode = Mode.PLACE
	_gesture.cancel()
	state_changed.emit()


## Put [param chosen] down with the next clicks (PLACE), turned by K.
func choose_prefab(chosen: LdPrefab) -> void:
	item_kind = ""
	template = {}
	prefab = chosen
	mode = Mode.PLACE
	_gesture.cancel()
	state_changed.emit()


func set_shape(value: String, is_cut: bool) -> void:
	prefab = null
	item_kind = ""
	template = {}
	shape = LdShapes.valid_shape(value)
	cut = is_cut
	mode = Mode.PLACE
	_gesture.cancel()
	state_changed.emit()


func set_grid(value: float) -> void:
	grid = value if GRIDS.has(value) else 1.0
	state_changed.emit()


func cycle_grid() -> void:
	set_grid(GRIDS[(GRIDS.find(grid) + 1) % GRIDS.size()])


## The handles along the object's own axes, or the block's (L).
func toggle_gizmo_space() -> void:
	gizmo_local = not gizmo_local
	LdPrefs.write("gizmo_local", gizmo_local)
	state_changed.emit()


func set_tint(value: int) -> void:
	tint = LdPalette.clamp_index(value)
	state_changed.emit()


func set_label(value: String) -> void:
	label = LdRules.clean_label(value)
	state_changed.emit()


## The volume the beam points at, or null. The aim is taken once a physics frame: a volume deleted since
## (by us, a colleague, an undo) is still named by it, freed — and casting a freed object is a script error
## (seen in game, 2026-12-03).
func aimed_volume() -> LdVolume:
	if not aim.get("hit", false):
		return null
	var held: Variant = aim.get("volume")
	return held as LdVolume if is_instance_valid(held) else null


## The stage of the placement under way (LdGesture.Stage), for the HUD.
func gesture_stage() -> int:
	return _gesture.stage


## The size the placement under way would have, or Vector3.ZERO.
func gesture_size() -> Vector3:
	return _gesture.volume()["size"] if _gesture.stage != LdGesture.Stage.IDLE else Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if not _active or _sandbox == null:
		return
	_drop_freed()
	var handled := true
	if event.is_action_released(&"perforate") and (not _drag.is_empty() or _drawing):
		if not _drag.is_empty():
			_end_drag()
		else:
			_end_stroke()
	elif InputCombo.pressed(event, "perforate"):
		if mode == Mode.NEUTRAL and not _hover.is_empty():
			_begin_drag()
		elif mode == Mode.DRAW:
			_begin_stroke()
		else:
			_primary()
	elif InputCombo.pressed(event, "aim"):
		go_neutral()
	elif InputCombo.pressed(event, "ld_grid_cycle"):
		cycle_grid()
	elif InputCombo.pressed(event, "ld_gizmo_space"):
		toggle_gizmo_space()
	elif InputCombo.pressed(event, "ld_ungroup"):
		ungroup_selection()
	elif InputCombo.pressed(event, "ld_group"):
		group_selection()
	elif InputCombo.pressed(event, "ld_rotate"):
		_rotate()
	elif InputCombo.pressed(event, "ld_remove"):
		_delete_aimed()
	elif InputCombo.pressed(event, "ld_push"):
		_carry_push(1.0)  # the wheel away from you sends the carried volume away
	elif InputCombo.pressed(event, "ld_pull"):
		_carry_push(-1.0)
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if not _active or _camera == null:
		return
	_drop_freed()
	var sandbox: LdSandbox = LdSandbox.of(_player)
	if sandbox != _sandbox:
		_drop_visuals()
		_sandbox = sandbox
		_volumes_age = INF
	if _sandbox == null:
		return
	_volumes_age += delta
	if _volumes_age >= VOLUMES_REFRESH_S:
		_volumes_age = 0.0
		_gather_volumes()
	var origin: Vector3 = _sandbox.to_local(_camera.global_position)
	var forward: Vector3 = -_camera.global_basis.z
	if screen_point.x >= 0.0:
		forward = _camera.project_ray_normal(screen_point)
	var dir: Vector3 = (_sandbox.global_basis.inverse() * forward).normalized()
	_eye = origin
	_dir = dir
	aim = LdAim.cast(origin, dir, _aimables())
	if mode != Mode.NEUTRAL:
		_gizmo = {}
		_hover = {}
	match mode:
		Mode.PLACE:
			_update_place(origin, dir)
		Mode.MOVE:
			_show_cell({})
			_update_move(origin, dir)
		Mode.MEASURE:
			_show_cell({})
			_show_ghost({})
			_show_measure()
		Mode.DELETE:
			_show_cell({})
			_show_ghost({})
			_find_prop(origin, dir)
		Mode.DRAW:
			_show_cell({})
			_show_ghost({})
			_update_stroke(origin)
		Mode.NEUTRAL:
			_show_cell({})
			_show_ghost({})
			_update_gizmo(origin, dir)
		_:
			_show_cell({})
			_show_ghost({})
	_draw()


# ── Actions ──────────────────────────────────────────────────────────────────────────────────────

func _primary() -> void:
	match mode:
		Mode.NEUTRAL:
			var target := aimed_volume()
			if link_circuit != "":
				_link_click(target)
				return
			if target != null and Input.is_key_pressed(KEY_SHIFT):
				toggle_selected(target)
			elif target != null and selection.size() == 1 and selection[0] == target:
				edit_requested.emit(target)  # clicked again: its edit window
			elif target != null:
				selection = picked(selection, target, group_of(target))
				state_changed.emit()
			elif not selection.is_empty():
				selection.clear()
				state_changed.emit()
		Mode.PLACE:
			_place_click()
		Mode.MOVE:
			_move_click()
		Mode.PAINT:
			var targets: Array = concerned(aimed_volume()).filter(editable)
			var edits: Array = []
			for v: LdVolume in targets:
				var one := {"target": v.uuid, "tint": tint}
				if label != "":
					one["label"] = label
				edits.append(one)
			_send_edits(edits)
		Mode.DELETE:
			_delete_aimed()
		Mode.MEASURE:
			_measure_click()


## The right click: whatever was under way (a placement, a carried volume) is dropped, and the tool goes
## back to NEUTRAL.
func go_neutral() -> void:
	var idle: bool = mode == Mode.NEUTRAL and _gesture.stage == LdGesture.Stage.IDLE and _grabbed == null \
			and _drag.is_empty() and _wall_cut.is_empty()
	_cancel_gestures()
	prefab = null
	item_kind = ""
	template = {}
	_measure_from = null
	mode = Mode.NEUTRAL
	if idle:
		selection.clear()  # already at rest: the right click empties the selection
	state_changed.emit()


## Add [param volume] — with its whole group — to the selection, or take it out.
func toggle_selected(volume: LdVolume) -> void:
	var with: Array[LdVolume] = group_of(volume)
	if selection.has(volume):
		for v in with:
			selection.erase(v)
	else:
		for v in with:
			if not selection.has(v):
				selection.append(v)
	state_changed.emit()


## The volumes an action on [param target] concerns: the whole selection when the target is part of it,
## its whole group otherwise (itself alone when it has none).
func concerned(target: LdVolume) -> Array[LdVolume]:
	_prune_selection()
	if target != null and selection.has(target):
		return selection.duplicate()
	return group_of(target)


## The volumes that go with [param volume]: its group's, among those of the shown plans, or itself alone.
func group_of(volume: LdVolume) -> Array[LdVolume]:
	return group_members(volume, _volumes)


## [param volume] and the volumes of [param all] sharing its group; itself alone when it has none ([] for
## null). Pure, for the tests.
static func group_members(volume: LdVolume, all: Array) -> Array[LdVolume]:
	var out: Array[LdVolume] = []
	if volume == null:
		return out
	out.append(volume)
	if volume.group == "":
		return out
	for other in all:
		if is_instance_valid(other) and other != volume and (other as LdVolume).group == volume.group:
			out.append(other as LdVolume)
	return out


## What a plain click on [param target] selects, from [param current]: its group ([param with], itself
## included) — or, when its group is exactly what is selected already, itself alone: the way into a group.
## Pure, for the tests.
static func picked(current: Array, target: LdVolume, with: Array) -> Array[LdVolume]:
	var out: Array[LdVolume] = []
	var same: bool = with.size() > 1 and current.size() == with.size() and with.all(func(v) -> bool: return current.has(v))
	if same:
		out.append(target)
	else:
		out.assign(with)
	return out


## The group every selected volume shares, or "" (none selected, some ungrouped, or more than one group).
func selection_group() -> String:
	_prune_selection()
	var id: String = selection[0].group if not selection.is_empty() else ""
	for v in selection:
		if v.group != id:
			return ""
	return id


## Ctrl+G: the selected volumes we may edit become one group (two at least).
func group_selection() -> void:
	_prune_selection()
	var targets: Array = selection.filter(editable)
	if targets.size() >= 2:
		_send({"action": "ld_group", "targets": targets.map(func(v: LdVolume) -> String: return v.uuid)})


## Ctrl+Shift+G: the selected volumes leave their groups.
func ungroup_selection() -> void:
	_prune_selection()
	var targets: Array = selection.filter(func(v: LdVolume) -> bool: return v.group != "" and editable(v))
	if not targets.is_empty():
		_send({"action": "ld_ungroup", "targets": targets.map(func(v: LdVolume) -> String: return v.uuid)})


## Drop from the selection what is gone (deleted by us or a colleague, its plan hidden...). The lambda's
## parameter stays UNTYPED: a freed instance handed to a typed one is a script error, and a crash in an
## exported client (Mapper, 2026-11-30: Delete in the edit window).
func _prune_selection() -> void:
	selection = selection.filter(func(v) -> bool: return is_instance_valid(v) and not (v as Node).is_queued_for_deletion())


## Let go of every volume that is gone: out of the selection, out of the hand, out of a handle's drag.
func _drop_freed() -> void:
	_prune_selection()
	if _grabbed != null and not is_instance_valid(_grabbed):
		_grabbed = null
	if not _drag.is_empty() and (_drag["items"] as Array).any(func(it: Dictionary) -> bool: return not is_instance_valid(it["volume"])):
		_drag = {}


## [param volume] is about to go (deleted from its edit window): out of the selection, the hand and any
## drag now, before the server's answer frees it.
func forget(volume: LdVolume) -> void:
	selection.erase(volume)
	if _grabbed == volume:
		_grabbed = null
	if not _drag.is_empty() and (_drag["items"] as Array).any(func(it: Dictionary) -> bool: return it["volume"] == volume):
		_drag = {}
	state_changed.emit()


## MEASURE: the first click sets a point, the second asks for a ruler from it.
func _measure_click() -> void:
	if not aim.get("hit", false):
		return
	var p: Vector3 = (aim["point"] as Vector3).snapped(Vector3.ONE * minf(grid, 0.05))
	if _measure_from == null:
		_measure_from = p
	else:
		var from: Vector3 = _measure_from
		if from.distance_to(p) > 0.01:
			_send({"action": "ld_place", "plan": active_plan, "shape": LdShapes.BOX, "kind": LdItems.RULER,
					"item": {"end": _dict(p - from)}, "pos": _dict(from), "size": _dict(Vector3.ONE * 0.2)})
		_measure_from = null
	state_changed.emit()


func _place_click() -> void:
	if not template.is_empty():
		var t: Dictionary = template_placement()
		if not t.is_empty():
			var ask := {"action": "ld_place", "plan": _plan_of_cut(aimed_volume()) if template["cut"] else active_plan,
					"shape": template["shape"],
					"cut": template["cut"], "pos": _dict(t["centre"]), "size": _dict(template["size"]),
					"yaw_deg": t["yaw_deg"], "tint": tint}
			for key in template.get("extra", {}):
				ask[key] = template["extra"][key]
			_send(ask)
		return
	if item_kind != "" and LdItems.ONE_CLICK.has(item_kind):
		var v: Dictionary = item_placement()
		if not v.is_empty():
			_send({"action": "ld_place", "plan": active_plan, "shape": LdShapes.BOX, "kind": item_kind,
					"item": v["item"], "pos": _dict(v["centre"]), "size": _dict(v["size"]), "yaw_deg": v["yaw_deg"]})
		return
	if is_instance_valid(prefab):
		var at: Dictionary = prefab_placement()
		if not at.is_empty():
			_send({"action": "ld_prefab_place", "prefab": prefab.uuid, "plan": active_plan,
					"pos": _dict(at["centre"]), "yaw_deg": yaw_deg})
		return
	if LdShapes.PRESET_SHAPES.has(shape) and not cut:
		_place_preset()
		return
	if cut and not _wall_cut.is_empty():
		var hole: Dictionary = wall_cut_volume()
		if not hole.is_empty():
			var ask := {"action": "ld_place", "plan": str(_wall_cut.get("plan", active_plan)), "shape": wall_cut_shape(),
					"cut": true,
					"pos": _dict(hole["centre"]), "size": _dict(hole["size"])}
			if hole.has("basis"):
				ask["rot_deg"] = _dict(_turn_deg(hole["basis"]))
			else:
				ask["yaw_deg"] = hole["yaw_deg"]
			_send(ask)
		_wall_cut = {}
		state_changed.emit()
		return
	if cut and _gesture.stage == LdGesture.Stage.IDLE and aimed_volume() != null and aim.has("part_transform") \
			and absf((aim["normal"] as Vector3).y) < 0.3:
		var n := Vector3((aim["normal"] as Vector3).x, 0.0, (aim["normal"] as Vector3).z).normalized()
		_wall_cut = {"start": aim["point"], "normal": n, "part_frame": aim["part_transform"],
				"part_size": aim["part_size"], "far": aim["point"], "plan": _plan_of_cut(aimed_volume())}
		state_changed.emit()
		return
	match _gesture.stage:
		LdGesture.Stage.IDLE:
			if aim.get("hit", false):
				_gesture.shape = shape
				_gesture.grid = grid
				_gesture.inward = cut and aimed_volume() != null  # a percement digs into the volume it is begun on
				_cut_plan = _plan_of_cut(aimed_volume()) if cut else ""
				_gesture.begin(aim["point"], aim["normal"], surface_anchor())
		LdGesture.Stage.BASE:
			_gesture.stage = LdGesture.Stage.HEIGHT
		LdGesture.Stage.HEIGHT:
			var v: Dictionary = _gesture.volume()
			var ask := {
				"action": "ld_place", "plan": _cut_plan if cut and _cut_plan != "" else active_plan, "shape": shape, "cut": cut,
				"pos": _dict(v["centre"]), "size": _dict(v["size"]), "rot_deg": _dict(_turn_deg(v["basis"])), "tint": tint,
			}
			if item_kind != "":  # a stretched object: a gravity zone
				ask["shape"] = LdShapes.BOX
				ask["cut"] = false
				ask["kind"] = item_kind
				ask["item"] = LdItems.clamp_item(item_kind, item_settings)
			if label != "" and not cut:
				ask["label"] = label
			_send(ask)
			_gesture.cancel()
	state_changed.emit()


## The plan a percement begun on [param target] goes to: see cut_plan.
func _plan_of_cut(target: LdVolume) -> String:
	var plan: LdPlan = target.plan() if target != null else null
	return cut_plan(plan.uuid if plan != null else "", plan != null and editable(target), active_plan)


## The plan a percement goes to: the one of the volume it was begun on ([param target_plan], "" on the bare
## floor) — it cuts only the volumes of its own plan, so in the active plan it cut nothing of a wall of
## another one (seen in game, 2026-12-03) — unless we may not edit that plan; then, as for anything else,
## [param active] (the server's choice when ""). Pure, for the tests.
static func cut_plan(target_plan: String, may_edit: bool, active: String) -> String:
	return target_plan if target_plan != "" and may_edit else active


## The frame of the face the beam is on, for the cells of a placement (LdGesture's anchor): the aimed
## part's, from its corner; the floor's, turned by K.
func surface_anchor() -> Transform3D:
	if aimed_volume() != null and aim.has("part_transform"):
		return LdGesture.part_anchor(aim["part_transform"], aim["part_size"])
	return LdGesture.floor_anchor(yaw_deg)


## [param b]'s turn (deg, Euler) as the server takes it, relative to the plans (which never turn).
static func _turn_deg(b: Basis) -> Vector3:
	return b.orthonormalized().get_euler() * (180.0 / PI)


## True while a percement started on a wall waits for its second corner.
func wall_cut_active() -> bool:
	return not _wall_cut.is_empty()


## The shape of a percement drawn on a wall: round with the cylinder in hand, a box otherwise.
func wall_cut_shape() -> String:
	return LdShapes.CYLINDER if shape == LdShapes.CYLINDER else LdShapes.BOX


## The percement started on a wall, to where the beam meets that wall's plane now: see wall_cut_at and
## wall_round_cut_at.
func wall_cut_volume() -> Dictionary:
	if _wall_cut.is_empty():
		return {}
	if wall_cut_shape() == LdShapes.CYLINDER:
		return wall_round_cut_at(_wall_cut["start"], _wall_cut["far"], _wall_cut["normal"], _wall_cut["part_frame"],
				_wall_cut["part_size"], grid)
	return wall_cut_at(_wall_cut["start"], _wall_cut["far"], _wall_cut["normal"], _wall_cut["part_frame"],
			_wall_cut["part_size"], grid)


## A percement drawn on a wall: the cells of the wall's face from the one holding [param start] to the
## one holding [param far] (both included), on the grid of [param step] along the wall and up it, and
## THROUGH the wall — its depth the part's own thickness across [param normal] (horizontal, out of the
## face), plus WALL_CUT_MARGIN_M each side. The wall is the part of [param part_size] placed by
## [param part_frame] (block-local). {centre, size, yaw_deg}. Pure, for the tests.
static func wall_cut_at(start: Vector3, far: Vector3, normal: Vector3, part_frame: Transform3D, part_size: Vector3,
		step: float) -> Dictionary:
	var n: Vector3 = Vector3(normal.x, 0.0, normal.z).normalized()
	var along := Vector3(-n.z, 0.0, n.x)
	var i0: int = floori(start.dot(along) / step)
	var i1: int = floori(far.dot(along) / step)
	var j0: int = floori(start.y / step)
	var j1: int = floori(far.y / step)
	var x0: float = mini(i0, i1) * step
	var x1: float = (maxi(i0, i1) + 1) * step
	var y0: float = mini(j0, j1) * step
	var y1: float = (maxi(j0, j1) + 1) * step
	var through: Vector2 = _wall_span(part_frame, part_size, n)
	var centre: Vector3 = along * ((x0 + x1) * 0.5) + n * ((through.x + through.y) * 0.5) + Vector3(0.0, (y0 + y1) * 0.5, 0.0)
	return {"centre": centre, "size": Vector3(x1 - x0, y1 - y0, through.y - through.x + WALL_CUT_MARGIN_M * 2.0),
			"yaw_deg": fposmod(rad_to_deg(atan2(n.x, n.z)), 360.0)}


## A ROUND percement drawn on a wall (a porthole, a pipe's way through): a cylinder lying across the wall,
## centred on the cell holding [param start], its radius reaching the cell holding [param far] (as a
## column grows on the floor, LdGesture), and THROUGH the wall like wall_cut_at's. {centre, size (its
## diameter, its length through the wall, its diameter), basis (its own Y out of the wall)}. Pure, for the
## tests.
static func wall_round_cut_at(start: Vector3, far: Vector3, normal: Vector3, part_frame: Transform3D, part_size: Vector3,
		step: float) -> Dictionary:
	var n: Vector3 = Vector3(normal.x, 0.0, normal.z).normalized()
	var along := Vector3(-n.z, 0.0, n.x)
	var i0: int = floori(start.dot(along) / step)
	var j0: int = floori(start.y / step)
	var reach: int = maxi(absi(floori(far.dot(along) / step) - i0), absi(floori(far.y / step) - j0))
	var diameter: float = (reach + 0.5) * step * 2.0
	var through: Vector2 = _wall_span(part_frame, part_size, n)
	var centre: Vector3 = along * ((i0 + 0.5) * step) + n * ((through.x + through.y) * 0.5) + Vector3(0.0, (j0 + 0.5) * step, 0.0)
	return {"centre": centre, "size": Vector3(diameter, through.y - through.x + WALL_CUT_MARGIN_M * 2.0, diameter),
			"basis": Basis(along, n, along.cross(n))}


## Where a wall's part ([param part_size], placed by [param part_frame]) begins and ends along [param n]
## (out of its face): (near, far), block-local metres.
static func _wall_span(part_frame: Transform3D, part_size: Vector3, n: Vector3) -> Vector2:
	var h: Vector3 = part_size * 0.5
	var lo: float = INF
	var hi: float = -INF
	for i in 8:
		var c: Vector3 = part_frame * Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z)
		lo = minf(lo, c.dot(n))
		hi = maxf(hi, c.dot(n))
	return Vector2(lo, hi)


## Where the object would go now ({centre, size, yaw_deg, item}), or {}: see place_item_at.
func item_placement() -> Dictionary:
	if not aim.get("hit", false):
		return {}
	return place_item_at(item_kind, aim["point"], aim["normal"], yaw_deg, grid, item_settings)


## An object of [param kind] put against the face of [param normal] the beam hit at [param point]:
## standing just off it, on the half-grid across it; on a wall turned to face out (a switch's plate, a
## spotlight's beam), on a ceiling or a floor turned by [param yaw]; a spotlight shines away from the face.
## Pure, for the tests.
static func place_item_at(kind: String, point: Vector3, normal: Vector3, yaw: float, step: float,
		settings: Dictionary) -> Dictionary:
	var size: Vector3 = LdItems.size_of(kind, settings, Vector3.ONE * 0.3)
	var n: Vector3 = normal.normalized()
	var half: float = absf(n.dot(size * 0.5)) if absf(n.y) > 0.7 else size.z * 0.5
	var fine: float = step * 0.5
	var at: Vector3 = point + n * (half + 0.01)
	var turn: float = yaw
	if absf(n.y) <= 0.7:
		turn = rad_to_deg(atan2(-n.x, -n.z))  # its -Z out of the wall
		at.y = snappedf(at.y, fine)
		if absf(n.x) > absf(n.z):
			at.z = snappedf(at.z, fine)
		else:
			at.x = snappedf(at.x, fine)
	else:
		at.x = snappedf(at.x, fine)
		at.z = snappedf(at.z, fine)
	var item: Dictionary = LdItems.clamp_item(kind, settings)
	if kind == LdItems.SPOT:
		item["pitch"] = LdItems.pitch_for_face(n)
	return {"centre": at, "size": size, "yaw_deg": fposmod(turn, 360.0), "item": item}


## Where the gabarit would go now ({centre, yaw_deg}), or {}: see place_template_at. A percement needs a
## wall under the beam.
func template_placement() -> Dictionary:
	if not aim.get("hit", false):
		return {}
	var wall_bottom: float = 0.0
	var aimed := aimed_volume()
	if aimed != null:
		wall_bottom = ((aimed.plan().transform * aimed.transform) * aimed.bounds()).position.y
	elif template.get("on_wall", false):
		return {}
	return place_template_at(template, aim["point"], aim["normal"], wall_bottom, yaw_deg, grid)


## Gabarit [param entry] put at the beam's hit [param point] on the face of [param normal]: a percement
## (on_wall) goes INTO that wall — its depth across it, its bottom on the wall's foot [param wall_bottom]
## plus its sill, centred on the half-grid along the wall; a room-like one goes down like a built shape.
## Pure, for the tests.
static func place_template_at(entry: Dictionary, point: Vector3, normal: Vector3, wall_bottom: float, yaw: float,
		step: float) -> Dictionary:
	var size: Vector3 = entry["size"]
	if not entry.get("on_wall", false):
		return place_preset_at(entry["shape"], point, normal, size, yaw, step)
	var n := Vector3(normal.x, 0.0, normal.z).normalized()
	if n.length_squared() < 0.5:
		return {}  # a door goes into a wall, not a floor
	var along := Vector3(-n.z, 0.0, n.x)
	var centre: Vector3 = point - n * 0.15
	var slide: float = snappedf(centre.dot(along), step * 0.5) - centre.dot(along)
	centre += along * slide
	centre.y = wall_bottom + float(entry.get("sill", 0.0)) + size.y * 0.5
	return {"centre": centre, "yaw_deg": fposmod(rad_to_deg(atan2(n.x, n.z)), 360.0), "size": size}


## Where the prefab would go down now: its anchor on the aimed level, on the nearest grid point.
func prefab_placement() -> Dictionary:
	if not aim.get("hit", false):
		return {}
	var p: Vector3 = aim["point"]
	var level: float = float(LdGesture.first_cell(p, aim["normal"], grid)["level"])
	return {"centre": Vector3(snappedf(p.x, grid), level, snappedf(p.z, grid)), "yaw_deg": yaw_deg}


## A built shape (a room, a curved wall or corridor) goes down in one click, with the panel's dimensions.
func _place_preset() -> void:
	var v: Dictionary = preset_placement()
	if v.is_empty():
		return
	var ask := {
		"action": "ld_place", "plan": active_plan, "shape": shape, "cut": false,
		"pos": _dict(v["centre"]), "size": _dict(v["size"]), "yaw_deg": v["yaw_deg"], "tint": tint,
	}
	var extra: Dictionary = preset_extra(shape)
	for key in extra:
		ask[key] = extra[key]
	if label != "":
		ask["label"] = label
	_send(ask)
	state_changed.emit()


## The size a built [param of_shape] is placed with.
func preset_size(of_shape: String) -> Vector3:
	return (presets.get(of_shape, {}) as Dictionary).get("size", Vector3(4, 3, 4))


## The extra dimensions (wall, ceiling, angle, span) a built [param of_shape] is placed with.
func preset_extra(of_shape: String) -> Dictionary:
	return LdShapes.clamp_extra(of_shape, preset_size(of_shape), presets.get(of_shape, {}))


## Where the built shape would go down now, under the beam: {centre, size, yaw_deg}, or {}. A room sits
## on the aimed level with its sides on the grid; a curved wall or corridor has its circle's centre on the
## nearest grid point.
func preset_placement() -> Dictionary:
	if not aim.get("hit", false):
		return {}
	return place_preset_at(shape, aim["point"], aim["normal"], preset_size(shape), yaw_deg, grid)


## [method preset_placement], pure: [param of_shape] of [param size] put at the beam's hit [param point]
## on the face of [param normal].
static func place_preset_at(of_shape: String, point: Vector3, normal: Vector3, size: Vector3, yaw: float,
		step: float) -> Dictionary:
	var level: float = float(LdGesture.first_cell(point, normal, step)["level"])
	var centre: Vector3
	if of_shape == LdShapes.ROOM:
		centre = snap_centre(point, size, yaw, step)
	else:
		centre = Vector3(snappedf(point.x, step), 0.0, snappedf(point.z, step))
	centre.y = level + size.y * 0.5
	return {"centre": centre, "size": size, "yaw_deg": fposmod(yaw, 360.0)}


func _move_click() -> void:
	if _grabbed == null:
		var target := aimed_volume()
		if target == null or not editable(target):
			return
		_grabbed = target
		_grab_level = (aim["point"] as Vector3).y
		_grab_offset = _block_position(target) - (aim["point"] as Vector3)
		_grab_pos = _block_position(target)
		_grab_from = _grab_pos
		_grab_push = 0.0
	else:
		if is_instance_valid(_grabbed):
			var shift: Vector3 = _grab_pos - _grab_from
			var edits: Array = []
			for v: LdVolume in concerned(_grabbed).filter(editable):
				edits.append({"target": v.uuid, "pos": _dict(_block_position(v) + shift)})
			_send_edits(edits)
		_grabbed = null
	state_changed.emit()


## Delete what the beam points at — the whole selection when it points at a part of it. Del with nothing
## aimed deletes the selection. A prop of the game (a crate, a truck) the beam meets instead goes too.
func _delete_aimed() -> void:
	var target := aimed_volume()
	if target == null and is_instance_valid(_prop_target):
		_send({"action": "ld_delete_prop", "uuid": str(PropSync.of(_prop_target).uuid)})
		return
	var gone: Array = (concerned(target) if target != null else selection.duplicate()).filter(editable)
	if gone.size() == 1:
		_send({"action": "ld_delete", "target": (gone[0] as LdVolume).uuid})
	elif gone.size() > 1:
		_send({"action": "ld_delete_many", "targets": gone.map(func(v: LdVolume) -> String: return v.uuid)})
	for v in gone:
		selection.erase(v)
	state_changed.emit()


## One edit as ld_edit, several as one ld_edit_many (undone at once).
func _send_edits(edits: Array) -> void:
	if edits.size() == 1:
		var one: Dictionary = (edits[0] as Dictionary).duplicate()
		one["action"] = "ld_edit"
		_send(one)
	elif edits.size() > 1:
		_send({"action": "ld_edit_many", "targets": edits})


## Copy the selection (or the aimed volume) [param count] times, each copy [param step] further.
func repeat(count: int, step: Vector3) -> void:
	var sources: Array = concerned(aimed_volume()) if selection.is_empty() else selection.duplicate()
	if sources.is_empty() or count < 1:
		return
	_send({"action": "ld_array", "targets": sources.map(func(v: LdVolume) -> String: return v.uuid),
			"count": count, "step": _dict(step)})


func _rotate() -> void:
	if mode == Mode.MOVE:
		var edits: Array = []
		var targets: Array = concerned(aimed_volume()).filter(editable)
		if targets.size() == 1:
			edits.append({"target": (targets[0] as LdVolume).uuid, "yaw_deg": (targets[0] as LdVolume).yaw_deg() + YAW_STEP_DEG})
		elif targets.size() > 1:
			# Several go round together, about the middle of the box around them: a group keeps its shape.
			var frames: Array = targets.map(func(v: LdVolume) -> Transform3D: return _block_frame(v))
			var around: AABB = (frames[0] as Transform3D) * (targets[0] as LdVolume).bounds()
			for i in range(1, targets.size()):
				around = around.merge((frames[i] as Transform3D) * (targets[i] as LdVolume).bounds())
			var turned: Array = turned_about(frames, around.get_center(), deg_to_rad(YAW_STEP_DEG))
			for i in targets.size():
				var v: LdVolume = targets[i]
				var edit: Dictionary = drag_edit(v.uuid, v.plan().transform, frames[i], v.size, turned[i], v.size)
				if not edit.is_empty():
					edits.append(edit)
		_send_edits(edits)
		return
	yaw_deg = fposmod(yaw_deg + YAW_STEP_DEG, 360.0)
	state_changed.emit()


## [param frames] (block-local) turned by [param angle] (rad) about the vertical through [param middle]:
## each goes round that point and turns with it. Pure, for the tests.
static func turned_about(frames: Array, middle: Vector3, angle: float) -> Array:
	var turn := Basis(Vector3.UP, angle)
	var out: Array = []
	for f: Transform3D in frames:
		out.append(Transform3D(turn * f.basis, middle + turn * (f.origin - middle)))
	return out


## Ctrl + wheel in MOVE, while a volume is carried: it goes further away ([param sign] 1) or nearer
## (-1) along the look, a grid step a notch (CARRY_MIN_STEP_M at least). Faces are pushed with the
## handles' cubes (LdGizmo).
func _carry_push(sign: float) -> void:
	if mode != Mode.MOVE or _grabbed == null:
		return
	_grab_push += sign * maxf(grid, CARRY_MIN_STEP_M)
	state_changed.emit()


func _send(data: Dictionary) -> void:
	if _player != null and _player.has_method("client_send_action_to_server"):
		_player.client_send_action_to_server(data)


## The client's guess of the server's lock rule: a locked plan of somebody else's is out of reach.
## May we edit [param volume]: its plan is not someone else's locked one.
func editable(volume: LdVolume) -> bool:
	var plan: LdPlan = volume.plan()
	if plan == null:
		return false
	var me: String = str(_player.get("client_uuid")) if _player != null else ""
	return LdRules.may_edit_plan(plan.locked, plan.owner_id, me, PlayerServices.token_roles())


# ── Per-frame state ──────────────────────────────────────────────────────────────────────────────

func _update_place(origin: Vector3, dir: Vector3) -> void:
	if not template.is_empty():
		_show_cell({})
		_show_prefab_ghost({})
		_show_ghost(template_placement() if not template_placement().is_empty() else {}, template["shape"],
				template.get("extra", {}))
		return
	if item_kind != "" and LdItems.ONE_CLICK.has(item_kind):
		_show_cell({})
		_show_prefab_ghost({})
		_show_ghost(item_placement(), LdShapes.BOX)
		return
	if is_instance_valid(prefab):
		_show_cell({})
		_show_ghost({})
		_show_prefab_ghost(prefab_placement())
		return
	_show_prefab_ghost({})
	if LdShapes.PRESET_SHAPES.has(shape) and not cut:
		# A built shape follows the beam whole, ready to go down in one click.
		_show_cell({})
		_show_ghost(preset_placement(), shape, preset_extra(shape))
		return
	if not _wall_cut.is_empty():
		# A percement on a wall: its far corner follows the beam over the wall's plane.
		var n: Vector3 = _wall_cut["normal"]
		var denom: float = dir.dot(n)
		if absf(denom) > 1e-5:
			var t: float = ((_wall_cut["start"] as Vector3) - origin).dot(n) / denom
			if t > 0.0:
				_wall_cut["far"] = origin + dir * t
		_show_cell({})
		_show_ghost(wall_cut_volume(), wall_cut_shape())
		return
	match _gesture.stage:
		LdGesture.Stage.IDLE:
			_show_ghost({})
			# The cell under the beam lights up: that is where the volume will start.
			_show_cell(LdGesture.cell_preview(aim["point"], aim["normal"], surface_anchor(), grid) if aim.get("hit", false) else {})
		LdGesture.Stage.BASE:
			_show_cell({})
			_gesture.stretch_base(origin, dir)
			_gesture.height = _gesture.default_height()
			_show_ghost(_gesture.volume(), shape)
		LdGesture.Stage.HEIGHT:
			_gesture.stretch_height(origin, dir)
			_show_ghost(_gesture.volume(), shape)


func _update_move(origin: Vector3, dir: Vector3) -> void:
	if not is_instance_valid(_grabbed):
		_grabbed = null
		_show_ghost({})
		return
	var on: Variant = LdAim.on_level(origin, dir, _grab_level)
	if on != null:
		var level_look := Vector3(dir.x, 0.0, dir.z)
		var push: Vector3 = level_look.normalized() * _grab_push if level_look.length_squared() > 1e-6 else Vector3.ZERO
		var centre: Vector3 = (on as Vector3) + _grab_offset + push
		if _grabbed.tilted():
			_grab_pos = Vector3(snappedf(centre.x, grid), centre.y, snappedf(centre.z, grid))
		else:
			_grab_pos = snap_centre(centre, _grabbed.size, _grabbed.yaw_deg(), grid)
	_show_ghost({"centre": _grab_pos, "size": _grabbed.size, "yaw_deg": _grabbed.yaw_deg(),
			"basis": _block_frame(_grabbed).basis}, _grabbed.shape, _grabbed.extra())


## A carried volume's centre, put so that its sides fall on the grid (when it is square to the block's
## axes; turned otherwise, its centre does). Height is kept.
static func snap_centre(centre: Vector3, size: Vector3, yaw: float, grid: float) -> Vector3:
	var quarter: int = roundi(fposmod(yaw, 360.0) / 90.0) % 4
	var square: bool = absf(fposmod(yaw, 90.0)) < 0.01 or absf(fposmod(yaw, 90.0) - 90.0) < 0.01
	var half := Vector2(size.x, size.z) * 0.5
	if quarter % 2 == 1:
		half = Vector2(size.z, size.x) * 0.5
	if not square:
		half = Vector2.ZERO
	return Vector3(snappedf(centre.x - half.x, grid) + half.x, centre.y, snappedf(centre.z - half.y, grid) + half.y)


func _gather_volumes() -> void:
	_volumes.clear()
	if _sandbox == null:
		return
	for plan in _sandbox.get_children():
		if plan is LdPlan and (plan as LdPlan).shown:
			for volume in (plan as LdPlan).volumes():
				_volumes.append(volume)


func _aimables() -> Array:
	var out: Array = []
	var strokes_aimed: bool = mode != Mode.PLACE and mode != Mode.DRAW and mode != Mode.MEASURE
	for volume in _volumes:
		if not is_instance_valid(volume) or volume == _grabbed:
			continue
		var v := volume as LdVolume
		if v.kind == LdItems.NOTE and not strokes_aimed:
			continue  # a pencil stroke never stands in the way of what is put on the wall it is drawn on
		var frame: Transform3D = v.plan().transform * v.transform
		for part in v.parts():
			out.append({"node": v, "transform": frame * LdShapes.part_frame(part), "size": part["size"]})
	return out


func _block_position(volume: LdVolume) -> Vector3:
	return volume.plan().transform * volume.position


## Where [param volume] stands and how it is turned, block-local.
func _block_frame(volume: LdVolume) -> Transform3D:
	return volume.plan().transform * volume.transform


# ── Drawing ──────────────────────────────────────────────────────────────────────────────────────

func _ensure_visuals() -> void:
	if _visuals != null and is_instance_valid(_visuals) and _visuals.get_parent() == _sandbox:
		return
	_visuals = Node3D.new()
	_visuals.name = "LdToolVisuals"
	_sandbox.add_child(_visuals)
	_beam_mesh = ImmediateMesh.new()
	var beam := MeshInstance3D.new()
	beam.mesh = _beam_mesh
	beam.material_override = _line_material
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visuals.add_child(beam)
	_lines_mesh = ImmediateMesh.new()
	var lines := MeshInstance3D.new()
	lines.mesh = _lines_mesh
	lines.material_override = _line_material
	lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visuals.add_child(lines)
	_gizmo_mesh = ImmediateMesh.new()
	var handles := MeshInstance3D.new()
	handles.mesh = _gizmo_mesh
	handles.material_override = _gizmo_material
	handles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visuals.add_child(handles)
	_ghost = Node3D.new()
	_visuals.add_child(_ghost)
	_ghost_key = ""
	_dims = Label3D.new()
	_dims.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_dims.fixed_size = true
	_dims.pixel_size = 0.0012
	_dims.font_size = 28
	_dims.outline_size = 10
	_dims.outline_modulate = Color(0, 0, 0, 0.85)
	_dims.no_depth_test = true
	_dims.visible = false
	_visuals.add_child(_dims)
	_cell = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_cell.mesh = quad
	var cell_material := StandardMaterial3D.new()
	cell_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cell_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cell_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var lit: Color = MODE_COLOURS[Mode.PLACE]
	cell_material.albedo_color = Color(lit.r, lit.g, lit.b, 0.45)
	_cell.material_override = cell_material
	_cell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cell.visible = false
	_visuals.add_child(_cell)
	_prefab_ghost = Node3D.new()
	_prefab_ghost.visible = false
	_visuals.add_child(_prefab_ghost)
	_prefab_ghost_key = ""


func _drop_visuals() -> void:
	if _visuals != null and is_instance_valid(_visuals):
		_visuals.queue_free()
	_visuals = null
	_ghost = null
	_dims = null
	_cell = null
	_prefab_ghost = null


func _draw() -> void:
	_ensure_visuals()
	var colour: Color = MODE_COLOURS[mode]
	var target := aimed_volume()
	var live: bool = _target_is_live(target)
	var beam_colour: Color = colour if live else Color(colour.r * 0.55, colour.g * 0.55, colour.b * 0.55, 0.6)
	var hand: Vector3 = _sandbox.to_local(_player.to_global(HAND_OFFSET))
	var end: Vector3 = aim["point"] if aim.get("hit", false) \
			else _sandbox.to_local(_camera.global_position - _camera.global_basis.z * LdAim.REACH_M)
	_beam_mesh.clear_surfaces()
	_beam_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
	_beam_mesh.surface_set_color(beam_colour)
	_beam_mesh.surface_add_vertex(hand)
	_beam_mesh.surface_set_color(beam_colour)
	_beam_mesh.surface_add_vertex(end)
	_beam_mesh.surface_end()
	_lines_mesh.clear_surfaces()
	_gizmo_mesh.clear_surfaces()
	# The selection, outlined; carried along with a volume of it while MOVE carries one, or where a
	# handle's drag puts it.
	_prune_selection()
	var carried: bool = _grabbed != null and selection.has(_grabbed)
	var dragged: Array = []
	if not _drag.is_empty():
		for it: Dictionary in _drag["preview"]:
			dragged.append(it["volume"])
			_outline(_lines_mesh, it["frame"], _box_at(it["volume"], it["size"]), MODE_COLOURS[Mode.PLACE])
	for v in selection:
		var shift := Transform3D(Basis(), (_grab_pos - _grab_from) if carried else Vector3.ZERO)
		_outline(_lines_mesh, shift * _block_frame(v), v.bounds(),
				Color(SELECTION_COLOUR, 0.35) if dragged.has(v) else SELECTION_COLOUR)
	if is_instance_valid(_grabbed) and not carried:
		# A group carried by one of its volumes, not selected: the others follow, outlined.
		for v in group_of(_grabbed):
			if v != _grabbed:
				_outline(_lines_mesh, Transform3D(Basis(), _grab_pos - _grab_from) * _block_frame(v), v.bounds(),
						MODE_COLOURS[Mode.MOVE])
	_draw_gizmo()
	_draw_circuits(target)
	if _drawing and _stroke.size() >= 2:
		var ink: Color = LdItems.note_colour({"tint": tint})
		_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, _line_material)
		for p in _stroke:
			_lines_mesh.surface_set_color(ink)
			_lines_mesh.surface_add_vertex(p)
		_lines_mesh.surface_end()
	if mode == Mode.DELETE and is_instance_valid(_prop_target):
		var pbox: AABB = LdProps.box_of(_prop_target)
		_outline(_lines_mesh, _prop_target.transform, pbox, beam_colour)
	if mode == Mode.MEASURE and _measure_from != null and aim.get("hit", false):
		_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
		_lines_mesh.surface_set_color(LdItems.RULER_COLOUR)
		_lines_mesh.surface_add_vertex(_measure_from)
		_lines_mesh.surface_set_color(LdItems.RULER_COLOUR)
		_lines_mesh.surface_add_vertex(aim["point"])
		_lines_mesh.surface_end()
	if target != null and mode != Mode.PLACE and mode != Mode.MEASURE and mode != Mode.DRAW and _grabbed == null \
			and _drag.is_empty():
		_outline(_lines_mesh, _block_frame(target), target.bounds(), beam_colour)
		# The rest of its group, fainter: what the click or the function would take with it.
		for v in group_of(target):
			if v != target and not selection.has(v):
				_outline(_lines_mesh, _block_frame(v), v.bounds(), Color(beam_colour, beam_colour.a * 0.45))
	if not _drag.is_empty() and _dims != null:
		# A handle's drag says how far, how big or how much it turned, by the pivot.
		_dims.visible = true
		_dims.text = str(_drag["label"])
		_dims.modulate = LdGizmo.HOVER_COLOUR
		_dims.position = (_drag["pivot"] as Vector3) + Vector3(0.0, (_gizmo.get("s", 1.0) as float) * 0.3, 0.0)
	# A volume already built shows its size over it when aimed at, as one being built does.
	elif target != null and _ghost != null and not _ghost.visible:
		var top: AABB = target.bounds()
		_dims.visible = true
		_dims.text = LdFormat.size_text(target.size)
		_dims.modulate = Color(1, 1, 1, 0.92)
		_dims.position = _block_frame(target) * Vector3(top.get_center().x, top.end.y, top.get_center().z) + Vector3(0, 0.25, 0)


func _target_is_live(target: LdVolume) -> bool:
	match mode:
		Mode.PLACE:
			return aim.get("hit", false)
		Mode.NEUTRAL:
			return target != null
		Mode.MEASURE, Mode.DRAW:
			return aim.get("hit", false)
		Mode.DELETE:
			return is_instance_valid(_prop_target) or (target != null and editable(target))
		_:
			return _grabbed != null or (target != null and editable(target))


## Show the volume being placed or carried ({} = nothing), with its size written over it.
func _show_ghost(v: Dictionary, ghost_shape: String = LdShapes.BOX, extra: Dictionary = {}) -> void:
	if _ghost == null:
		return
	if v.is_empty():
		_ghost.visible = false
		_dims.visible = false
		return
	var size: Vector3 = v["size"]
	var key := "%s|%s|%s|%s" % [ghost_shape, size, cut, extra]
	if key != _ghost_key:
		_ghost_key = key
		for child in _ghost.get_children():
			child.queue_free()
		var colour: Color = LdGeometry.CUTTER_COLOUR if cut else MODE_COLOURS[mode]
		_ghost_material.albedo_color = Color(colour.r, colour.g, colour.b, 0.28)
		# A percement is drawn INTO a volume: its ghost shows through it, or nothing of it is seen from above.
		_ghost_material.no_depth_test = cut
		var inset: Vector3 = (size - Vector3.ONE * GHOST_INSET_M * 2.0).max(Vector3.ONE * GHOST_INSET_M)
		LdGeometry.add_meshes(_ghost, LdShapes.parts(ghost_shape, inset, 0, extra), _ghost_material, Callable(), false)
	_ghost.visible = true
	var turn: Basis = (v["basis"] as Basis).orthonormalized() if v.has("basis") \
			else Basis(Vector3.UP, deg_to_rad(float(v["yaw_deg"])))
	_ghost.transform = Transform3D(turn, v["centre"])
	_dims.visible = true
	_dims.text = LdFormat.size_text(size)
	_dims.modulate = MODE_COLOURS[mode].lightened(0.4)
	var box: AABB = LdShapes.bounds(ghost_shape, size, 0, extra)
	_dims.position = (v["centre"] as Vector3) + turn * Vector3(box.get_center().x, box.end.y, box.get_center().z) \
			+ Vector3(0, 0.25, 0)


## DELETE: the prop of the game (a crate, a truck) standing in the sandbox the beam meets before any
## volume of ours, by its box (LdProps: no physics ray can tell anything apart this far out).
func _find_prop(origin: Vector3, dir: Vector3) -> void:
	_prop_target = null
	var hit: Dictionary = LdAim.cast(origin, dir, LdProps.aimables(_sandbox))
	if not hit.get("hit", false) or hit.get("volume") == null:
		return
	if aimed_volume() != null and float(aim["t"]) <= float(hit["t"]):
		return
	_prop_target = hit["volume"] as Node3D


## MEASURE: the length from the first point to the beam, written halfway (the line is drawn in _draw).
func _show_measure() -> void:
	if _dims == null:
		return
	if _measure_from == null or not aim.get("hit", false):
		return
	var from: Vector3 = _measure_from
	var to: Vector3 = aim["point"]
	_dims.visible = true
	_dims.text = LdFormat.metres(from.distance_to(to))
	_dims.modulate = LdItems.RULER_COLOUR
	_dims.position = (from + to) * 0.5 + Vector3(0, 0.2, 0)


## Show the prefab put down at [param at] ({centre, yaw_deg}; {} = hidden): every item's parts, ghosted.
func _show_prefab_ghost(at: Dictionary) -> void:
	if _prefab_ghost == null:
		return
	if at.is_empty() or not is_instance_valid(prefab):
		_prefab_ghost.visible = false
		return
	var key := "%s|%d" % [prefab.uuid, prefab.items.size()]
	if key != _prefab_ghost_key:
		_prefab_ghost_key = key
		for child in _prefab_ghost.get_children():
			child.queue_free()
		var colour: Color = MODE_COLOURS[Mode.PLACE]
		_ghost_material.albedo_color = Color(colour.r, colour.g, colour.b, 0.28)
		_ghost_material.no_depth_test = false
		for item: Dictionary in LdPrefab.placed(prefab.items, Vector3.ZERO, 0.0):
			var f: Dictionary = item["fields"]
			var holder := Node3D.new()
			holder.position = item["pos"]
			holder.rotation = Vector3(0.0, deg_to_rad(float(f.get("yaw_deg", 0.0))), 0.0)
			_prefab_ghost.add_child(holder)
			var size: Vector3 = f.get("size", Vector3.ONE)
			LdGeometry.add_meshes(holder, LdShapes.parts(str(f.get("shape", LdShapes.BOX)), size, int(f.get("steps", 0)), f),
					_ghost_material, Callable(), false)
	_prefab_ghost.visible = true
	_prefab_ghost.position = at["centre"]
	_prefab_ghost.rotation = Vector3(0.0, deg_to_rad(float(at["yaw_deg"])), 0.0)


## Light up the cell [param c] (LdGesture.cell_preview: {centre, normal, across}), {} = none: a flat
## square of the grid's size lying on its face.
func _show_cell(c: Dictionary) -> void:
	if _cell == null:
		return
	if c.is_empty():
		_cell.visible = false
		return
	var normal: Vector3 = c["normal"]
	var across: Vector3 = c["across"]
	var up: Vector3 = normal.cross(across).normalized()
	across = up.cross(normal).normalized()
	_cell.transform = Transform3D(Basis(across * grid, up * grid, normal), c["centre"])
	_cell.visible = true


## The twelve edges of [param box] placed by [param frame] (block-local), in [param colour].
func _outline(mesh: ImmediateMesh, frame: Transform3D, box: AABB, colour: Color) -> void:
	var h: Vector3 = box.size * 0.5 + Vector3.ONE * 0.01
	var mid: Vector3 = box.get_center()
	var c: Array[Vector3] = []
	for i in 8:
		c.append(frame * (mid + Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z)))
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
	for e in [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]]:
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(c[e[0]])
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(c[e[1]])
	mesh.surface_end()


## [param volume]'s box at [param size] (its own while it is the same).
static func _box_at(volume: LdVolume, size: Vector3) -> AABB:
	var box: AABB = volume.bounds()
	if size.is_equal_approx(volume.size):
		return box
	var ratio: Vector3 = size / volume.size.max(Vector3.ONE * 0.001)
	return AABB(box.position * ratio, box.size * ratio)


# ── The handles ──────────────────────────────────────────────────────────────────────────────────

## The volumes the handles act on: the selection, in NEUTRAL, when every one of it may be edited; []
## otherwise (no handles then).
func gizmo_targets() -> Array[LdVolume]:
	var out: Array[LdVolume] = []
	if not _active or mode != Mode.NEUTRAL or not gizmo_enabled:
		return out
	_prune_selection()
	for v in selection:
		if not editable(v):
			return [] as Array[LdVolume]
		out.append(v)
	return out


## Whether a face of [param volume] may be pushed by a handle: a plain volume or a gravity zone, not an
## object of a fixed size.
static func scalable(volume: LdVolume) -> bool:
	return volume.kind == "" or volume.kind == LdItems.GRAVITY


## Where the handles stand for [param targets]: see gizmo_frame.
func _gizmo_frame(targets: Array[LdVolume]) -> Dictionary:
	var frames: Array = []
	var boxes: Array = []
	for v in targets:
		frames.append(_block_frame(v))
		boxes.append(v.bounds())
	return gizmo_frame(frames, boxes, pivot, gizmo_local, scalable(targets[0]))


## Where the handles stand for volumes placed by [param frames] (block-local) and filling [param boxes]
## (each in its own frame): {pivot, basis, can_scale}. One volume: on its [param at] (LdPivot); several:
## on that point of the box around them all. Along the first one's own axes when [param local], the
## block's otherwise. A face is pushed only on a single volume ([param scalable_one]) whose axes the
## handles follow. Pure, for the tests.
static func gizmo_frame(frames: Array, boxes: Array, at: Vector3i, local: bool, scalable_one: bool) -> Dictionary:
	var own: Basis = (frames[0] as Transform3D).basis.orthonormalized()
	var axes: Basis = own if local else Basis()
	if frames.size() == 1:
		return {"pivot": LdPivot.point(frames[0], boxes[0], at), "basis": axes,
				"can_scale": scalable_one and (local or own.is_equal_approx(Basis()))}
	var around: AABB = (frames[0] as Transform3D) * (boxes[0] as AABB)
	for i in range(1, frames.size()):
		around = around.merge((frames[i] as Transform3D) * (boxes[i] as AABB))
	return {"pivot": LdPivot.in_box(around, at), "basis": axes, "can_scale": false}


func _update_gizmo(origin: Vector3, dir: Vector3) -> void:
	if not _drag.is_empty():
		_drag_step(origin, dir)
		return
	_hover = {}
	var targets: Array[LdVolume] = gizmo_targets()
	if targets.is_empty():
		_gizmo = {}
		return
	_gizmo = _gizmo_frame(targets)
	_gizmo["s"] = LdGizmo.size_for(origin, _gizmo["pivot"])
	_hover = LdGizmo.pick(origin, dir, _gizmo["pivot"], _gizmo["basis"], _gizmo["s"], _gizmo["can_scale"])


func _draw_gizmo() -> void:
	if _gizmo.is_empty():
		return
	if _drag.is_empty():
		LdGizmo.draw(_gizmo_mesh, _gizmo_material, _gizmo["pivot"], _gizmo["basis"], _gizmo["s"], _gizmo["can_scale"],
				_hover)
		return
	# While dragging: the axis it runs along (or turns about), long and lit.
	var ax: Vector3 = _drag["axis_dir"]
	var pivot: Vector3 = _drag["pivot"]
	var reach: float = float(_gizmo["s"]) * 6.0
	_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
	_lines_mesh.surface_set_color(LdGizmo.HOVER_COLOUR)
	_lines_mesh.surface_add_vertex(pivot - ax * reach)
	_lines_mesh.surface_set_color(LdGizmo.HOVER_COLOUR)
	_lines_mesh.surface_add_vertex(pivot + ax * reach)
	_lines_mesh.surface_end()


## The handle under the beam was pressed: its drag starts from where the beam is on it.
func _begin_drag() -> void:
	var handle: Dictionary = _hover.duplicate()
	var ax: Vector3 = (_gizmo["basis"] as Basis)[int(handle["axis"])].normalized()
	var pivot: Vector3 = _gizmo["pivot"]
	var start: Variant = LdGizmo.ring_point(_eye, _dir, pivot, ax) if int(handle["kind"]) == LdGizmo.Kind.ROTATE \
			else LdGizmo.line_param(_eye, _dir, pivot, ax)
	if start == null:
		return
	var items: Array = []
	for v in gizmo_targets():
		items.append({"volume": v, "frame": _block_frame(v), "size": v.size})
	_drag = {"handle": handle, "axis_dir": ax, "pivot": pivot, "start": start, "items": items, "preview": items, "label": ""}
	state_changed.emit()


## Where the drag puts every volume of it now: slid, its face pushed, or turned — on the grid's step, a
## ring on its own (TURN_STEP_DEG, the fine one with Shift).
func _drag_step(origin: Vector3, dir: Vector3) -> void:
	var handle: Dictionary = _drag["handle"]
	var ax: Vector3 = _drag["axis_dir"]
	var pivot: Vector3 = _drag["pivot"]
	var out: Array = []
	match int(handle["kind"]):
		LdGizmo.Kind.MOVE:
			var p: Variant = LdGizmo.line_param(origin, dir, pivot, ax)
			if p == null:
				return
			var d: float = LdGizmo.snap_travel(float(p) - float(_drag["start"]), grid)
			for it: Dictionary in _drag["items"]:
				var f: Transform3D = it["frame"]
				out.append({"volume": it["volume"], "frame": Transform3D(f.basis, f.origin + ax * d), "size": it["size"]})
			_drag["label"] = LdFormat.metres(d)
		LdGizmo.Kind.SCALE:
			var p: Variant = LdGizmo.line_param(origin, dir, pivot, ax)
			if p == null:
				return
			var sign: int = int(handle["sign"])
			var travel: float = LdGizmo.snap_travel((float(p) - float(_drag["start"])) * sign, grid)
			var it: Dictionary = _drag["items"][0]
			var v: LdVolume = it["volume"]
			var f: Transform3D = it["frame"]
			var r: Dictionary = LdGizmo.pushed_face(it["size"], f.basis, int(handle["axis"]), sign, travel,
					v.kind == "" and v.shape == LdShapes.CYLINDER)
			out.append({"volume": v, "frame": Transform3D(f.basis, f.origin + (r["shift"] as Vector3)), "size": r["size"]})
			_drag["label"] = LdFormat.size_text(r["size"])
		LdGizmo.Kind.ROTATE:
			var q: Variant = LdGizmo.ring_point(origin, dir, pivot, ax)
			if q == null:
				return
			var angle: float = LdGizmo.snap_turn(LdGizmo.turn_between(_drag["start"], q, ax), Input.is_key_pressed(KEY_SHIFT))
			var turn := Basis(ax, angle)
			for it: Dictionary in _drag["items"]:
				var f: Transform3D = it["frame"]
				out.append({"volume": it["volume"], "frame": Transform3D(turn * f.basis, pivot + turn * (f.origin - pivot)),
						"size": it["size"]})
			_drag["label"] = "%s°" % LdFormat.number(rad_to_deg(angle))
	_drag["preview"] = out


## The handle was let go: what the drag made is asked of the server, in one request (undone at once).
func _end_drag() -> void:
	var edits: Array = []
	for it: Dictionary in _drag["preview"]:
		var v: LdVolume = it["volume"]
		if not is_instance_valid(v) or v.plan() == null:
			continue
		var edit: Dictionary = drag_edit(v.uuid, v.plan().transform, _block_frame(v), v.size, it["frame"], it["size"])
		if not edit.is_empty():
			edits.append(edit)
	_drag = {}
	_send_edits(edits)
	state_changed.emit()


## The edit that brings a volume ([param uuid]) from [param before] (block-local) and [param old_size] to
## [param after] and [param new_size] — its plan placed by [param plan_frame] — or {} when nothing moved:
## {target, pos, size?, rot_deg?}. Pure, for the tests.
static func drag_edit(uuid: String, plan_frame: Transform3D, before: Transform3D, old_size: Vector3, after: Transform3D,
		new_size: Vector3) -> Dictionary:
	var moved: bool = not before.origin.is_equal_approx(after.origin)
	var resized: bool = not old_size.is_equal_approx(new_size)
	var turned: bool = not before.basis.is_equal_approx(after.basis)
	if not (moved or resized or turned):
		return {}
	var edit := {"target": uuid, "pos": _dict(after.origin)}
	if resized:
		edit["size"] = _dict(new_size)
	if turned:
		var local: Basis = plan_frame.basis.inverse() * after.basis.orthonormalized()
		edit["rot_deg"] = _dict(local.get_euler() * (180.0 / PI))
	return edit


# ── Circuits ─────────────────────────────────────────────────────────────────────────────────────

## Put the lamps clicked next on [param circuit] (LINKING), until the right click.
func start_link(circuit: String) -> void:
	_cancel_gestures()
	mode = Mode.NEUTRAL
	link_circuit = LdItems.clean_circuit(circuit)
	state_changed.emit()


## LINKING: a click on a lamp or a spotlight of ours puts it on the circuit being linked.
func _link_click(target: LdVolume) -> void:
	if target == null or not (target.kind == LdItems.LAMP or target.kind == LdItems.SPOT) or not editable(target):
		return
	var item: Dictionary = target.item.duplicate()
	item["circuit"] = link_circuit
	_send({"action": "ld_edit", "target": target.uuid, "item": item})


## The circuit to bring forward: the one being linked, else that of the aimed or the selected lamp or
## switch, else "" (all alike).
func _lit_circuit(target: LdVolume) -> String:
	if link_circuit != "":
		return link_circuit
	for v in ([target] if target != null else []) + selection:
		if is_instance_valid(v) and LdItems.on_circuit((v as LdVolume).kind):
			return str((v as LdVolume).item.get("circuit", "C1"))
	return ""


## Each switch linked to the lamps of its circuit (same plan) by a dashed line in the circuit's colour;
## the circuit brought forward bright, the others faint.
func _draw_circuits(target: LdVolume) -> void:
	var lit: String = _lit_circuit(target)
	var lines: Array = circuit_links(_volumes.filter(func(v) -> bool: return is_instance_valid(v)))
	if lines.is_empty():
		return
	_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
	var drawn := 0
	for link: Dictionary in lines:
		var a: Vector3 = link["from"]
		var b: Vector3 = link["to"]
		if _eye.distance_to(a) > CIRCUIT_RANGE_M and _eye.distance_to(b) > CIRCUIT_RANGE_M:
			continue
		var colour: Color = LdItems.circuit_colour(link["circuit"])
		colour.a = 0.95 if lit == "" or lit == link["circuit"] else 0.18
		var length: float = a.distance_to(b)
		var dir: Vector3 = (b - a) / maxf(length, 0.001)
		var step: float = maxf(DASH_M + GAP_M, length / 200.0)  # at most 200 dashes a link
		var at := 0.0
		while at < length:
			_lines_mesh.surface_set_color(colour)
			_lines_mesh.surface_add_vertex(a + dir * at)
			_lines_mesh.surface_set_color(colour)
			_lines_mesh.surface_add_vertex(a + dir * minf(at + step * DASH_M / (DASH_M + GAP_M), length))
			at += step
			drawn += 1
	if drawn == 0:
		_lines_mesh.surface_add_vertex(Vector3.ZERO)  # a surface needs a vertex
		_lines_mesh.surface_add_vertex(Vector3.ZERO)
	_lines_mesh.surface_end()


## The links to draw among [param volumes]: [{from (a switch), to (a lamp of its circuit, same plan),
## circuit}], block-local. Pure on the volumes, for the tests.
static func circuit_links(volumes: Array) -> Array:
	var out: Array = []
	var switches: Array = volumes.filter(func(v) -> bool: return (v as LdVolume).kind == LdItems.SWITCH)
	for s: LdVolume in switches:
		var circuit: String = str(s.item.get("circuit", "C1"))
		for v in volumes:
			var lamp := v as LdVolume
			if (lamp.kind == LdItems.LAMP or lamp.kind == LdItems.SPOT) and lamp.plan() == s.plan() \
					and str(lamp.item.get("circuit", "C1")) == circuit:
				out.append({"from": _frame_of(s).origin, "to": _frame_of(lamp).origin, "circuit": circuit})
	return out


static func _frame_of(volume: LdVolume) -> Transform3D:
	return volume.plan().transform * volume.transform if volume.plan() != null else volume.transform


# ── The pencil ───────────────────────────────────────────────────────────────────────────────────

func _begin_stroke() -> void:
	if not aim.get("hit", false):
		return
	_drawing = true
	_stroke.clear()
	_stroke_normal = aim["normal"]
	_stroke.append((aim["point"] as Vector3) + _stroke_normal * STROKE_LIFT_M)


## While the click is held: a new point where the beam is, once it has gone far enough from the last; a
## stroke grown to its most points is sent and the next one carries on from there.
func _update_stroke(origin: Vector3) -> void:
	if not _drawing or not aim.get("hit", false):
		return
	var p: Vector3 = (aim["point"] as Vector3) + (aim["normal"] as Vector3) * STROKE_LIFT_M
	var step: float = maxf(STROKE_MIN_STEP_M, origin.distance_to(p) * STROKE_STEP_RATIO)
	if _stroke.is_empty() or _stroke[_stroke.size() - 1].distance_to(p) >= step:
		_stroke.append(p)
	if _stroke.size() >= LdItems.MAX_NOTE_POINTS:
		var last: Vector3 = _stroke[_stroke.size() - 1]
		_end_stroke()
		_drawing = true
		_stroke.append(last)


## The click was let go: the stroke is asked of the server (two points at least).
func _end_stroke() -> void:
	_drawing = false
	var ask: Dictionary = stroke_request(_stroke, _stroke_normal, tint, note_width, active_plan)
	_stroke.clear()
	if not ask.is_empty():
		_send(ask)


## The ld_place a stroke of block-local [param points] drawn on a face of [param normal] makes: the
## note's volume at the middle of its points, its points relative to it; {} under two points. Pure, for
## the tests.
static func stroke_request(points: PackedVector3Array, normal: Vector3, ink: int, width: float, plan: String) -> Dictionary:
	if points.size() < 2:
		return {}
	var box := AABB(points[0], Vector3.ZERO)
	for p in points:
		box = box.expand(p)
	var centre: Vector3 = box.get_center()
	var rel: Array = []
	for p in points:
		var r: Vector3 = p - centre
		rel.append([r.x, r.y, r.z])
	return {"action": "ld_place", "plan": plan, "shape": LdShapes.BOX, "kind": LdItems.NOTE,
			"item": {"points": rel, "normal": [normal.x, normal.y, normal.z], "tint": ink, "width": width},
			"pos": _dict(centre), "size": _dict(box.size.max(Vector3.ONE * 0.05)), "yaw_deg": 0.0}


static func _dict(v: Vector3) -> Dictionary:
	return {"x": v.x, "y": v.y, "z": v.z}
