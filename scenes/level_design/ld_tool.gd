class_name LdTool
extends Node
## CLIENT: the level designer's zapette — one tool for everything, its beam coloured by what it does:
##
##   NEUTRAL white  aim and EDIT: a click selects the aimed volume alone and opens its edit window
##                  (edit_requested, LdEditor); Shift + click adds it to the selection or takes it out, a
##                  click on nothing empties it; the size of what is aimed at is written over it. Where
##                  the tool starts, and where the right click always brings it back (a second one there
##                  empties the selection)
##
## The functions below act on the whole SELECTION when the volume they are used on is part of it: carry
## the group, paint it, delete it (Del too), turn each of it (K).
##   PLACE  green   click, stretch the base, click, stretch the height, click (LdGesture)
##   MOVE   blue    click a volume, carry it, click to drop it; Ctrl + wheel pushes / pulls the aimed face;
##                  K turns the aimed volume
##   PAINT  purple  click: the current colour (and label, when one is set) on the aimed volume
##   DELETE red     click: the aimed volume is gone
##   MEASURE yellow click a point, click another: a ruler between them, its length written, seen by all
##
## The beam is bright on something it can act on, dim otherwise. Everything is computed in the block's
## frame (LdAim) and drawn under the sandbox node, so nothing here ever touches astronomic coordinates.
## The tool only ASKS (client_send_action_to_server): what the server accepts comes back replicated.

signal state_changed
## A NEUTRAL click on [param volume]: its edit window should open.
signal edit_requested(volume: LdVolume)

enum Mode { NEUTRAL, PLACE, MOVE, PAINT, DELETE, MEASURE }

## Colour of the beam per mode.
const MODE_COLOURS: Dictionary = {
	Mode.NEUTRAL: Color(0.86, 0.89, 0.94),
	Mode.PLACE: Color(0.35, 1.0, 0.45),
	Mode.MOVE: Color(0.35, 0.65, 1.0),
	Mode.PAINT: Color(0.78, 0.45, 1.0),
	Mode.DELETE: Color(1.0, 0.3, 0.25),
	Mode.MEASURE: LdItems.RULER_COLOUR,
}
const MODE_KEYS: Dictionary = {
	Mode.NEUTRAL: "%%LD_MODE_NEUTRAL",
	Mode.PLACE: "%%LD_MODE_PLACE", Mode.MOVE: "%%LD_MODE_MOVE", Mode.PAINT: "%%LD_MODE_PAINT",
	Mode.DELETE: "%%LD_MODE_DELETE",
	Mode.MEASURE: "%%LD_MODE_MEASURE",
}
## Grid steps (m) the J key cycles through.
const GRIDS: Array[float] = [1.0, 0.5, 0.25]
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
## A volume's ghost is drawn this much (m) inside its true faces, so it never flickers against a wall it
## is placed onto (z-fighting); its size written over it stays the true one.
const GHOST_INSET_M := 0.004


func setup(player: Node3D, camera: Camera3D) -> void:
	_player = player
	_camera = camera
	_line_material = StandardMaterial3D.new()
	_line_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_line_material.vertex_color_use_as_albedo = true
	_line_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_line_material.no_depth_test = true
	_ghost_material = StandardMaterial3D.new()
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.cull_mode = BaseMaterial3D.CULL_DISABLED


func is_active() -> bool:
	return _active


## Out and pointing, or put away. Putting it away drops whatever gesture was under way.
func set_active(on: bool) -> void:
	if on == _active:
		return
	_active = on
	_gesture.cancel()
	_grabbed = null
	mode = Mode.NEUTRAL  # out of the pocket, the zapette does nothing until a function is picked
	if not on:
		_drop_visuals()
	elif _player != null and _player.has_method("stow_mining_tool"):
		_player.stow_mining_tool()
	state_changed.emit()


func set_mode(value: Mode) -> void:
	mode = value
	_measure_from = null
	_gesture.cancel()
	_grabbed = null
	state_changed.emit()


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


func set_tint(value: int) -> void:
	tint = LdPalette.clamp_index(value)
	state_changed.emit()


func set_label(value: String) -> void:
	label = LdRules.clean_label(value)
	state_changed.emit()


## The volume the beam points at, or null.
func aimed_volume() -> LdVolume:
	return aim.get("volume") as LdVolume if aim.get("hit", false) else null


## The stage of the placement under way (LdGesture.Stage), for the HUD.
func gesture_stage() -> int:
	return _gesture.stage


## The size the placement under way would have, or Vector3.ZERO.
func gesture_size() -> Vector3:
	return _gesture.volume()["size"] if _gesture.stage != LdGesture.Stage.IDLE else Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if not _active or _sandbox == null:
		return
	var handled := true
	if InputCombo.pressed(event, "perforate"):
		_primary()
	elif InputCombo.pressed(event, "aim"):
		go_neutral()
	elif InputCombo.pressed(event, "ld_grid_cycle"):
		cycle_grid()
	elif InputCombo.pressed(event, "ld_rotate"):
		_rotate()
	elif InputCombo.pressed(event, "ld_remove"):
		_delete_aimed()
	elif InputCombo.pressed(event, "ld_push"):
		_push_face(1.0)
	elif InputCombo.pressed(event, "ld_pull"):
		_push_face(-1.0)
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if not _active or _camera == null:
		return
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
	aim = LdAim.cast(origin, dir, _aimables())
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
			_find_prop()
		_:
			_show_cell({})
			_show_ghost({})
	_draw()


# ── Actions ──────────────────────────────────────────────────────────────────────────────────────

func _primary() -> void:
	match mode:
		Mode.NEUTRAL:
			var target := aimed_volume()
			if target != null and Input.is_key_pressed(KEY_SHIFT):
				toggle_selected(target)
			elif target != null:
				selection.clear()
				selection.append(target)
				state_changed.emit()
				edit_requested.emit(target)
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
	var idle: bool = mode == Mode.NEUTRAL and _gesture.stage == LdGesture.Stage.IDLE and _grabbed == null
	_gesture.cancel()
	_grabbed = null
	prefab = null
	item_kind = ""
	template = {}
	_measure_from = null
	mode = Mode.NEUTRAL
	if idle:
		selection.clear()  # already at rest: the right click empties the selection
	state_changed.emit()


## Add [param volume] to the selection, or take it out.
func toggle_selected(volume: LdVolume) -> void:
	if selection.has(volume):
		selection.erase(volume)
	else:
		selection.append(volume)
	state_changed.emit()


## The volumes an action on [param target] concerns: the whole selection when the target is part of it,
## the target alone otherwise.
func concerned(target: LdVolume) -> Array[LdVolume]:
	_prune_selection()
	if target != null and selection.has(target):
		return selection.duplicate()
	var one: Array[LdVolume] = []
	if target != null:
		one.append(target)
	return one


func _prune_selection() -> void:
	selection = selection.filter(func(v: LdVolume) -> bool: return is_instance_valid(v) and not v.is_queued_for_deletion())


## MEASURE: the first click sets a point, the second asks for a ruler from it.
func _measure_click() -> void:
	if not aim.get("hit", false):
		return
	var p: Vector3 = (aim["point"] as Vector3).snapped(Vector3.ONE * 0.05)
	if _measure_from == null:
		_measure_from = p
	else:
		var from: Vector3 = _measure_from
		if from.distance_to(p) > 0.05:
			_send({"action": "ld_place", "plan": active_plan, "shape": LdShapes.BOX, "kind": LdItems.RULER,
					"item": {"end": _dict(p - from)}, "pos": _dict(from), "size": _dict(Vector3.ONE * 0.2)})
		_measure_from = null
	state_changed.emit()


func _place_click() -> void:
	if not template.is_empty():
		var t: Dictionary = template_placement()
		if not t.is_empty():
			var ask := {"action": "ld_place", "plan": active_plan, "shape": template["shape"],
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
	match _gesture.stage:
		LdGesture.Stage.IDLE:
			if aim.get("hit", false):
				_gesture.shape = shape
				_gesture.grid = grid
				_gesture.yaw_deg = yaw_deg
				_gesture.begin(aim["point"], aim["normal"])
		LdGesture.Stage.BASE:
			_gesture.stage = LdGesture.Stage.HEIGHT
		LdGesture.Stage.HEIGHT:
			var v: Dictionary = _gesture.volume()
			var ask := {
				"action": "ld_place", "plan": active_plan, "shape": shape, "cut": cut,
				"pos": _dict(v["centre"]), "size": _dict(v["size"]), "yaw_deg": v["yaw_deg"], "tint": tint,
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
		for v: LdVolume in concerned(aimed_volume()).filter(editable):
			edits.append({"target": v.uuid, "yaw_deg": v.yaw_deg() + YAW_STEP_DEG})
		_send_edits(edits)
		return
	yaw_deg = fposmod(yaw_deg + YAW_STEP_DEG, 360.0)
	_gesture.yaw_deg = yaw_deg
	state_changed.emit()


## Ctrl + wheel in MOVE: the aimed face goes out ([param sign] 1) or in (-1) by one grid step, the
## opposite face staying where it is.
func _push_face(sign: float) -> void:
	if mode != Mode.MOVE:
		return
	var target := aimed_volume()
	if target == null or not editable(target) or LdShapes.PRESET_SHAPES.has(target.shape):
		return  # a room or a curved wall is resized by its dimensions, in the panel
	var resized: Dictionary = pushed(target.size, target.basis, aim["normal"], sign * grid)
	if resized.is_empty():
		return
	var at: Vector3 = _block_position(target) + (resized["shift"] as Vector3)
	_send({"action": "ld_edit", "target": target.uuid, "size": _dict(resized["size"]), "pos": _dict(at)})


## A volume of [param size] turned by [param basis] whose face of block-local [param normal] moves out
## by [param step] m: {size, shift (block-local, of its centre)}, or {} when it would get too thin or too
## big. Pure, for the tests.
static func pushed(size: Vector3, basis: Basis, normal: Vector3, step: float) -> Dictionary:
	var local_n: Vector3 = basis.inverse() * normal
	var axis: int = local_n.abs().max_axis_index()
	var grown: Vector3 = size
	grown[axis] = size[axis] + step
	if grown[axis] < LdShapes.MIN_SIDE_M or grown[axis] > LdShapes.MAX_SIDE_M:
		return {}
	var out_dir := Vector3.ZERO
	out_dir[axis] = signf(local_n[axis])
	return {"size": grown, "shift": basis * (out_dir * step * 0.5)}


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
	match _gesture.stage:
		LdGesture.Stage.IDLE:
			_show_ghost({})
			# The cell under the beam lights up: that is where the volume will start.
			_show_cell(LdGesture.cell_preview(aim["point"], aim["normal"], yaw_deg, grid) if aim.get("hit", false) else {})
		LdGesture.Stage.BASE:
			_show_cell({})
			var on: Variant = LdAim.on_level(origin, dir, _gesture.level)
			if on != null:
				_gesture.far = on
			_gesture.height = grid
			_show_ghost(_gesture.volume(), shape)
		LdGesture.Stage.HEIGHT:
			var base: Dictionary = LdGesture.describe(shape, _gesture.start, _gesture.level, _gesture.far, grid,
					yaw_deg, grid)
			var y: Variant = LdAim.height_at(origin, dir, base["centre"])
			if y != null:
				_gesture.height = float(y) - _gesture.level
			_show_ghost(_gesture.volume(), shape)


func _update_move(origin: Vector3, dir: Vector3) -> void:
	if _grabbed == null or not is_instance_valid(_grabbed):
		_grabbed = null
		_show_ghost({})
		return
	var on: Variant = LdAim.on_level(origin, dir, _grab_level)
	if on != null:
		_grab_pos = snap_centre((on as Vector3) + _grab_offset, _grabbed.size, _grabbed.yaw_deg(), grid)
	_show_ghost({"centre": _grab_pos, "size": _grabbed.size, "yaw_deg": _grabbed.yaw_deg()}, _grabbed.shape,
			_grabbed.extra())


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
	for volume in _volumes:
		if not is_instance_valid(volume) or volume == _grabbed:
			continue
		var v := volume as LdVolume
		var frame: Transform3D = v.plan().transform * v.transform
		for part in v.parts():
			out.append({"node": v, "transform": frame * LdShapes.part_frame(part), "size": part["size"]})
	return out


func _block_position(volume: LdVolume) -> Vector3:
	return volume.plan().transform * volume.position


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
	# The selection, outlined; carried along with a volume of it while MOVE carries one.
	_prune_selection()
	var carried: bool = _grabbed != null and selection.has(_grabbed)
	for v in selection:
		var vbox: AABB = v.bounds()
		var vturn := Basis(Vector3.UP, deg_to_rad(v.yaw_deg()))
		var at: Vector3 = _block_position(v) + vturn * vbox.get_center() + ((_grab_pos - _grab_from) if carried else Vector3.ZERO)
		_outline(_lines_mesh, at, vbox.size, v.yaw_deg(), SELECTION_COLOUR)
	if mode == Mode.MEASURE and _measure_from != null and aim.get("hit", false):
		_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
		_lines_mesh.surface_set_color(LdItems.RULER_COLOUR)
		_lines_mesh.surface_add_vertex(_measure_from)
		_lines_mesh.surface_set_color(LdItems.RULER_COLOUR)
		_lines_mesh.surface_add_vertex(aim["point"])
		_lines_mesh.surface_end()
	if target != null and mode != Mode.PLACE and mode != Mode.MEASURE and _grabbed == null:
		var box: AABB = target.bounds()
		var turn := Basis(Vector3.UP, deg_to_rad(target.yaw_deg()))
		_outline(_lines_mesh, _block_position(target) + turn * box.get_center(), box.size, target.yaw_deg(), beam_colour)
	# A volume already built shows its size over it when aimed at, as one being built does.
	if target != null and _ghost != null and not _ghost.visible:
		var top: AABB = target.bounds()
		_dims.visible = true
		_dims.text = LdFormat.size_text(target.size)
		_dims.modulate = Color(1, 1, 1, 0.92)
		_dims.position = _block_position(target) \
				+ Basis(Vector3.UP, deg_to_rad(target.yaw_deg())) * Vector3(top.get_center().x, top.end.y + 0.25, top.get_center().z)


func _target_is_live(target: LdVolume) -> bool:
	match mode:
		Mode.PLACE:
			return aim.get("hit", false)
		Mode.NEUTRAL:
			return target != null
		Mode.MEASURE:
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
		var inset: Vector3 = (size - Vector3.ONE * GHOST_INSET_M * 2.0).max(Vector3.ONE * GHOST_INSET_M)
		LdGeometry.add_meshes(_ghost, LdShapes.parts(ghost_shape, inset, 0, extra), _ghost_material, Callable(), false)
	_ghost.visible = true
	_ghost.position = v["centre"]
	_ghost.rotation = Vector3(0.0, deg_to_rad(float(v["yaw_deg"])), 0.0)
	_dims.visible = true
	_dims.text = LdFormat.size_text(size)
	_dims.modulate = MODE_COLOURS[mode].lightened(0.4)
	var box: AABB = LdShapes.bounds(ghost_shape, size, 0, extra)
	_dims.position = (v["centre"] as Vector3) \
			+ Basis(Vector3.UP, deg_to_rad(float(v["yaw_deg"]))) * Vector3(box.get_center().x, box.end.y + 0.25, box.get_center().z)


## DELETE, nothing of ours aimed: the networked prop of the game under the crosshair, standing in the
## sandbox — found by a physics ray, a short one (props stand near, their collision is on the client).
func _find_prop() -> void:
	_prop_target = null
	if aimed_volume() != null:
		return
	var space := _camera.get_world_3d().direct_space_state
	if space == null:
		return
	var from: Vector3 = _camera.global_position
	var query := PhysicsRayQueryParameters3D.create(from, from - _camera.global_basis.z * 60.0, Globals.MASK_OBSTACLE)
	query.exclude = [(_player as CollisionObject3D).get_rid()] if _player is CollisionObject3D else []
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return
	var node: Node = PropSync.networked_from(hit["collider"] as Node)
	if node is Node3D and LdSandbox.of(node) == _sandbox and not (node is LdVolume or node is LdPlan or node is LdSandbox):
		_prop_target = node as Node3D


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


## Light up the cell [param c] (LdGesture.cell_preview: {centre, normal, yaw_deg}), {} = none: a flat
## square of the grid's size lying on its face.
func _show_cell(c: Dictionary) -> void:
	if _cell == null:
		return
	if c.is_empty():
		_cell.visible = false
		return
	var normal: Vector3 = c["normal"]
	var across: Vector3 = Basis(Vector3.UP, deg_to_rad(float(c["yaw_deg"]))) * Vector3.RIGHT
	if absf(across.dot(normal)) > 0.9:
		across = Basis(Vector3.UP, deg_to_rad(float(c["yaw_deg"]))) * Vector3.BACK
	var up: Vector3 = normal.cross(across).normalized()
	across = up.cross(normal).normalized()
	_cell.transform = Transform3D(Basis(across * grid, up * grid, normal), c["centre"])
	_cell.visible = true


## The twelve edges of a volume's box, in [param colour].
func _outline(mesh: ImmediateMesh, centre: Vector3, size: Vector3, yaw: float, colour: Color) -> void:
	var frame := Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), centre)
	var h: Vector3 = size * 0.5 + Vector3.ONE * 0.01
	var c: Array[Vector3] = []
	for i in 8:
		c.append(frame * Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z))
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
	for e in [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]]:
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(c[e[0]])
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(c[e[1]])
	mesh.surface_end()


static func _dict(v: Vector3) -> Dictionary:
	return {"x": v.x, "y": v.y, "z": v.z}
