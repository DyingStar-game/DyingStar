class_name LdClient
extends Node
## CLIENT: the level designer's kit, on the local player, alive only where it can be used — standing in
## the sandbox, with the `leveldesigner` role (or an admin's) in our own token. The server checks the
## verified roles again; this only decides what to show.
##
##   zapette key (2)   the tool out / away (LdTool)
##   G, held           the wheel: the function, the shape, the grid, the colour, a new plan
##   AltGr             the pointer in the panel (LdPanel), until a click in the game
##   click (neutral)   select the aimed thing (its handles appear, LdGizmo); a click on it again opens its
##                     edit window (LdEditor), beside the crosshair
##   Tab               the library (LdLibrary): search, filters, a picture per entry, drag into the world
##   B                 the map of the block (LdMap): everyone, every plan, a click to jump there
##   Ctrl+Z            undo our last request
##   L                 the handles along the object's own axes / the block's
##   Ctrl+G            the selection made one group (Ctrl+Shift+G: taken apart)
##
## It also holds the HUD strip (LdHud) and the text prompt (LdPrompt), and answers PlayerClient's three
## questions: may the free flight be used here, is a wheel open, is a text prompt open.

## The icon of each function on the wheel (LdIcons).
const MODE_ICONS: Dictionary = {
	LdTool.Mode.PLACE: "mode_place", LdTool.Mode.MOVE: "mode_move", LdTool.Mode.PAINT: "mode_paint",
	LdTool.Mode.DELETE: "mode_delete", LdTool.Mode.MEASURE: "mode_measure", LdTool.Mode.DRAW: "mode_draw",
}
## The wheel's rings (px): its main ring's outer and inner radii, and how far out each deeper level sits.
const WHEEL_RADIUS_PX := 235.0
const WHEEL_INNER_PX := 80.0
const WHEEL_GAP_PX := 78.0

var tool: LdTool = null

var _player: Node3D = null
var _wheel: RadialMenu = null
var _prompt: LdPrompt = null
var _hud: LdHud = null
var _panel: OverlayPanel = null
var _map: LdMap = null
var _editor: LdEditor = null
var _library: LdLibrary = null
var _files: FileDialog = null
## The plans already seen in the sandbox we stand in (uuid -> true), to tell a new one of ours; null until
## the first look there (every plan is "new" then, none is ours to adopt).
var _known_plans: Variant = null
## The last volume the beam pointed at: what the panel keeps showing while the pointer is in it.
var _pinned: LdVolume = null


## Build the kit for [param player] looking through [param camera]: the wheel goes under [param ui], the
## panel follows the overlay panels' rules ([param can_take_pointer], [param must_hide]).
func setup(player: Node3D, camera: Camera3D, ui: Node, can_take_pointer: Callable, must_hide: Callable) -> void:
	_player = player
	tool = LdTool.new()
	tool.name = "LdTool"
	add_child(tool)
	tool.setup(player, camera)
	_wheel = RadialMenu.new()
	_wheel.title = "%%LD_WHEEL_TITLE"
	# Tighter than the spawn wheel: three levels deep, the outer ring must stay within reach of the hand.
	_wheel.radius = WHEEL_RADIUS_PX
	_wheel.inner_radius = WHEEL_INNER_PX
	_wheel.submenu_radius_gap = WHEEL_GAP_PX
	ui.add_child(_wheel)
	_wheel.option_selected.connect(_on_wheel)
	_prompt = LdPrompt.new()
	_prompt.name = "LdPrompt"
	add_child(_prompt)
	_hud = LdHud.new().setup(tool, active_plan_name)
	_hud.name = "LdHud"
	add_child(_hud)
	# The library spreads over the top of the screen: the panel steps aside while it is open.
	var hidden := func() -> bool: return bool(must_hide.call()) or (_library != null and _library.is_open())
	_panel = LdPanel.create(self, can_take_pointer, hidden)
	add_child(_panel)
	_map = LdMap.new().setup(player, camera, send)
	_map.name = "LdMap"
	add_child(_map)
	_editor = LdEditor.new().setup(send, editable, tool.forget, tool.start_link)
	_editor.name = "LdEditor"
	add_child(_editor)
	tool.edit_requested.connect(_editor.open)
	var aim_at := func(at: Vector2) -> void: tool.screen_point = at
	var ask := func(title_key: String, initial: String, answer: Callable) -> void: _prompt.ask(title_key, initial, answer)
	_library = LdLibrary.new().setup(send, take_decor, aim_at, tool.drop_here, prefab_library, take_prefab, ask)
	_library.name = "LdLibrary"
	add_child(_library)


## The player stands in the sandbox and their token says they build.
func can_build() -> bool:
	return _player != null and LdSandbox.holding(_player) and AdminRoles.grants_level_design(PlayerServices.token_roles())


func tool_out() -> bool:
	return tool != null and tool.is_active()


func wheel_open() -> bool:
	return _wheel != null and _wheel.visible


## A window of ours owns the pointer and the keyboard: the text prompt, the map, an edit window, the library.
func prompt_open() -> bool:
	return (_prompt != null and _prompt.is_open()) or (_map != null and _map.is_open()) \
			or (_editor != null and _editor.is_open()) or (_library != null and _library.is_open()) \
			or (_files != null and _files.visible)


# ── In and out: export, capture, import; a plan duplicated or carried ──────────────────────────

## Write [param plan] as a Godot scene on this PC (LdExport) and say where.
func export_plan(plan: LdPlan) -> void:
	var path: String = LdExport.write_tscn(plan)
	_tell_file("%%LD_EXPORTED", path)


## Draw [param plan] from above as a PNG on this PC (LdExport) and say where.
func capture_plan(plan: LdPlan) -> void:
	var path: String = await LdExport.write_png(plan, self)
	_tell_file("%%LD_CAPTURED", path)


func _tell_file(key: String, path: String) -> void:
	if path == "":
		_hud.flash(tr("%%LD_WRITE_FAILED"))
		return
	_hud.flash(tr(key) % path.get_file())
	OS.shell_show_in_file_manager(path)


func duplicate_plan(plan: LdPlan) -> void:
	send({"action": "ld_plan_duplicate", "plan": plan.uuid})


## Carry [param plan] to where we stand.
func move_plan_here(plan: LdPlan) -> void:
	var sandbox: LdSandbox = LdSandbox.of(_player)
	if sandbox != null:
		var at: Vector3 = sandbox.to_local(_player.global_position)
		send({"action": "ld_plan_move", "plan": plan.uuid, "to": {"x": at.x, "y": 0.0, "z": at.z}})


## Pick a .tscn on this PC and bring it in as a new plan where we stand (LdImport).
func import_scene() -> void:
	if _files == null:
		_files = FileDialog.new()
		_files.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_files.access = FileDialog.ACCESS_FILESYSTEM
		_files.filters = PackedStringArray(["*.tscn ; Godot scene"])
		_files.title = tr("%%LD_IMPORT_TITLE")
		_files.use_native_dialog = false  # a window of the game: it frees the pointer like our others
		_files.file_selected.connect(_import_file)
		add_child(_files)
	_files.current_dir = LdExport.folder()
	# Forget the file of the last import: reopened with it, the dialog showed it picked but kept its Open
	# button off until it was picked again (Mapper, 2026-12-02).
	_files.current_file = ""
	_files.deselect_all()
	_files.popup_centered_ratio(0.6)


func _import_file(path: String) -> void:
	var read: Dictionary = LdImport.read(path)
	var items: Array = read.get("items", [])
	if read.has("error") or items.is_empty():
		_hud.flash(tr("%%LD_IMPORT_EMPTY"))
		return
	var sandbox: LdSandbox = LdSandbox.of(_player)
	if sandbox == null:
		return
	var at: Vector3 = sandbox.to_local(_player.global_position)
	var batch: String = str(Time.get_ticks_usec())
	var wire: Array = LdImport.wire(items)
	for start in range(0, wire.size(), LdImport.BATCH):
		send({"action": "ld_import", "batch": batch, "label": read["label"], "at": {"x": at.x, "y": 0.0, "z": at.z},
				"items": wire.slice(start, start + LdImport.BATCH)})
	_hud.flash(tr("%%LD_IMPORTED") % [items.size(), str(read["label"])])


## May we edit [param volume]: we build, and its plan is not someone else's locked one.
func editable(volume: LdVolume) -> bool:
	return can_build() and is_instance_valid(volume) and tool.editable(volume)


## Open the library (Tab, or the wheel's Library slice).
func open_library() -> void:
	_wheel.close()
	_library.open()


## Take decor [param key] in hand, the zapette out, to put it down (a library card picked or dragged).
func take_decor(key: String) -> void:
	if not tool.is_active():
		tool.set_active(true)
	tool.set_decor(key)


## Take [param prefab] in hand, to put down with the zapette.
func take_prefab(prefab: LdPrefab) -> void:
	if not tool.is_active():
		tool.set_active(true)
	tool.choose_prefab(prefab)


## The volume the panel shows while the pointer is in it (the last one aimed at).
func pinned_volume() -> LdVolume:
	return _pinned if is_instance_valid(_pinned) else null


func _process(_delta: float) -> void:
	tool.gizmo_enabled = _editor == null or not _editor.is_open()
	if _editor != null:
		tool.pivot = _editor.pivot  # the handles stand on the edit window's pivot
	if tool.is_active() != LdVolume.cutter_ghosts_shown:
		LdVolume.show_cutter_ghosts(get_tree(), tool.is_active())  # the percements' ghosts follow the zapette
	_adopt_new_plans()
	if tool.is_active() and not can_build():
		tool.set_active(false)  # left the sandbox, or the role is gone
		_wheel.close()
	if not _panel.wants_pointer():
		var aimed: LdVolume = tool.aimed_volume()
		if aimed != null:
			_pinned = aimed


func _unhandled_input(event: InputEvent) -> void:
	if prompt_open():
		return
	if LdSandbox.holding(_player) and InputCombo.pressed(event, "ld_map"):
		_map.toggle()  # anyone visiting may look and jump around
		get_viewport().set_input_as_handled()
		return
	if not can_build():
		return
	if InputCombo.pressed(event, "zapette"):
		tool.set_active(not tool.is_active())
		get_viewport().set_input_as_handled()
	elif InputCombo.pressed(event, "ld_library"):
		open_library()
		get_viewport().set_input_as_handled()
	elif InputCombo.pressed(event, "ld_undo"):
		send({"action": "ld_undo"})  # the server undoes our last request (LdUndo)
		get_viewport().set_input_as_handled()
	elif tool.is_active() and InputCombo.pressed(event, "ld_wheel"):
		_wheel.title = tr("%%LD_WHEEL_TITLE")  # the wheel draws its title as given
		_wheel.open(wheel_entries())
		get_viewport().set_input_as_handled()
	elif event.is_action_released("ld_wheel") and _wheel.visible:
		_wheel.confirm()
		get_viewport().set_input_as_handled()


## The wheel: the four functions at hand, then the shape, the grid, the colour and a new plan. Pure,
## for the tests.
static func wheel_entries() -> Array:
	var out: Array = []
	for mode: int in [LdTool.Mode.PLACE, LdTool.Mode.MOVE, LdTool.Mode.DELETE, LdTool.Mode.MEASURE]:
		out.append({"text": LdTool.MODE_KEYS[mode], "data": {"mode": mode}, "icon_only": true,
				"swatch": LdTool.MODE_COLOURS[mode], "icon": LdIcons.of(MODE_ICONS[mode])})
	# Painting IS choosing a colour: its slice opens the palette, and a colour picked paints.
	var tints: Array = []
	for i in LdPalette.COLOURS.size():
		tints.append({"text": LdPalette.NAME_KEYS[i], "data": {"tint": i}, "swatch": LdPalette.colour(i)})
	tints.append({"text": "%%LD_WHEEL_LABEL", "data": {"label": true}})
	out.append({"text": LdTool.MODE_KEYS[LdTool.Mode.PAINT], "submenu": tints, "icon_only": true,
			"swatch": LdTool.MODE_COLOURS[LdTool.Mode.PAINT], "icon": LdIcons.of(MODE_ICONS[LdTool.Mode.PAINT])})
	# The pencil: its slice opens the inks (the bare grid's white draws a dark pencil), one picked draws.
	var inks: Array = []
	for i in LdPalette.COLOURS.size():
		inks.append({"text": LdPalette.NAME_KEYS[i], "data": {"ink": i}, "swatch": LdItems.note_colour({"tint": i})})
	out.append({"text": LdTool.MODE_KEYS[LdTool.Mode.DRAW], "submenu": inks, "icon_only": true,
			"swatch": LdTool.MODE_COLOURS[LdTool.Mode.DRAW], "icon": LdIcons.of(MODE_ICONS[LdTool.Mode.DRAW])})
	var shapes: Array = []
	for shape in LdShapes.ALL:
		shapes.append({"text": LdShapes.NAME_KEYS[shape], "data": {"shape": shape, "cut": false},
				"icon": LdIcons.of("shape_" + shape)})
	shapes.append({"text": LdShapes.CUT_NAME_KEY, "data": {"shape": LdShapes.BOX, "cut": true},
			"icon": LdIcons.of("shape_cut"), "swatch": LdGeometry.CUTTER_COLOUR})
	shapes.append({"text": LdShapes.ROUND_CUT_NAME_KEY, "data": {"shape": LdShapes.CYLINDER, "cut": true},
			"icon": LdIcons.of("shape_cylinder"), "swatch": LdGeometry.CUTTER_COLOUR})
	out.append({"text": "%%LD_WHEEL_SHAPE", "submenu": shapes, "icon": LdIcons.of("shape_box"), "icon_only": true})
	var grids: Array = []
	for g in LdTool.GRIDS:
		grids.append({"text": LdFormat.step(g), "data": {"grid": g}})
	out.append({"text": "%%LD_HUD_GRID", "submenu": grids, "icon": LdIcons.of("grid"), "icon_only": true})
	out.append({"text": "%%LD_WHEEL_OBJECTS", "submenu": object_entries(), "icon": LdIcons.of("item_lamp"),
			"icon_only": true})
	out.append({"text": "%%LD_PANEL_LIBRARY", "data": {"library": true}, "icon": LdIcons.of("library"),
			"icon_only": true})
	out.append({"text": "%%LD_PLAN_NEW", "data": {"new_plan": true}, "icon": LdIcons.of("plan_new"), "icon_only": true})
	out.append({"text": "%%ACT_LD_MAP", "data": {"map": true}, "icon": LdIcons.of("map"), "icon_only": true})
	return out


## The Objects slice: three families, each opening on a third arc — the lights, the gameplay pieces
## (markers, a gravity zone), the gabarits.
static func object_entries() -> Array:
	var lights: Array = []
	for kind in [LdItems.LAMP, LdItems.SPOT, LdItems.SWITCH]:
		lights.append({"text": LdItems.NAME_KEYS[kind], "data": {"item": kind}, "icon": LdIcons.of("item_" + kind)})
	var gameplay: Array = []
	for m: String in LdItems.MARKERS:
		gameplay.append({"text": LdItems.MARKERS[m][0], "data": {"marker": m}, "icon": LdIcons.of("marker_" + m),
				"swatch": LdItems.MARKERS[m][1]})
	gameplay.append({"text": LdItems.NAME_KEYS[LdItems.GRAVITY], "data": {"item": LdItems.GRAVITY},
			"icon": LdIcons.of("item_gravity"), "swatch": LdItems.GRAVITY_COLOUR})
	var gabarits: Array = []
	for e: Dictionary in LdTemplates.ENTRIES:
		gabarits.append({"text": e["name"], "data": {"template": e["key"]}, "icon": LdIcons.of(e["icon"])})
	return [
		{"text": "%%LD_PANEL_LIGHT", "submenu": lights, "icon": LdIcons.of("item_lamp")},
		{"text": "%%LD_PANEL_GAMEPLAY", "submenu": gameplay, "icon": LdIcons.of("cat_gameplay")},
		{"text": "%%LD_PANEL_TEMPLATES", "submenu": gabarits, "icon": LdIcons.of("cat_templates")},
	]


func _on_wheel(data: Variant) -> void:
	if not (data is Dictionary):
		return
	var d: Dictionary = data
	if d.has("mode"):
		tool.set_mode(int(d["mode"]))
	elif d.has("shape"):
		tool.set_shape(str(d["shape"]), LdRules.flag(d.get("cut", false)))
	elif d.has("grid"):
		tool.set_grid(float(d["grid"]))
	elif d.has("item"):
		tool.set_item(str(d["item"]))
	elif d.has("marker"):
		tool.item_settings["marker"] = str(d["marker"])
		tool.set_item(LdItems.MARKER)
	elif d.has("template"):
		tool.choose_template(str(d["template"]))
	elif d.has("library"):
		open_library()
	elif d.has("tint"):
		tool.set_tint(int(d["tint"]))
		tool.set_mode(LdTool.Mode.PAINT)
	elif d.has("ink"):
		tool.set_tint(int(d["ink"]))
		tool.set_mode(LdTool.Mode.DRAW)
	elif d.has("new_plan"):
		ask_new_plan()
	elif d.has("label"):
		ask_label()
	elif d.has("map"):
		_map.toggle()


# ── What the panel asks ──────────────────────────────────────────────────────────────────────────

## The prefabs of the sandbox we stand in, by name (the folders' markers left out).
func prefabs() -> Array[LdPrefab]:
	return prefab_library().filter(func(p: LdPrefab) -> bool: return not p.is_folder())


## Everything of the prefab library: the prefabs and the folders' markers, by path.
func prefab_library() -> Array[LdPrefab]:
	var sandbox: LdSandbox = LdSandbox.of(_player)
	var out: Array[LdPrefab] = []
	if sandbox == null:
		return out
	for child in sandbox.get_children():
		if child is LdPrefab and not child.is_queued_for_deletion():
			out.append(child as LdPrefab)
	out.sort_custom(func(a: LdPrefab, b: LdPrefab) -> bool: return a.label.naturalnocasecmp_to(b.label) < 0)
	return out


func ask_save_prefab() -> void:
	if tool.selection.is_empty():
		return
	var uuids: Array = tool.selection.map(func(v: LdVolume) -> String: return v.uuid)
	# Filed in the library's opened folder unless another path is typed.
	var start: String = _library.folder + LdPrefab.SEP if _library != null and _library.folder != "" else ""
	_prompt.ask("%%LD_PROMPT_PREFAB", start, func(text: String) -> void:
		send({"action": "ld_prefab_save", "targets": uuids, "label": text}))


## The plans of the sandbox we stand in, ours first, then by name.
func plans() -> Array[LdPlan]:
	var sandbox: LdSandbox = LdSandbox.of(_player)
	var out: Array[LdPlan] = []
	if sandbox == null:
		return out
	for child in sandbox.get_children():
		if child is LdPlan and not child.is_queued_for_deletion():
			out.append(child as LdPlan)
	var me: String = my_id()
	out.sort_custom(func(a: LdPlan, b: LdPlan) -> bool:
		if (a.owner_id == me) != (b.owner_id == me):
			return a.owner_id == me
		return a.label.naturalnocasecmp_to(b.label) < 0)
	return out


func my_id() -> String:
	return str(_player.get("client_uuid")) if _player != null else ""


func roles() -> PackedStringArray:
	return PlayerServices.token_roles()


func send(data: Dictionary) -> void:
	if _player != null and _player.has_method("client_send_action_to_server"):
		_player.client_send_action_to_server(data)


## A plan of ours that just appeared — made from the panel, the wheel, an import, a duplicate, or by the
## server for a first volume — becomes the active one: what we put down next goes there.
func _adopt_new_plans() -> void:
	if not LdSandbox.holding(_player):
		_known_plans = null
		return
	var first_look: bool = _known_plans == null
	if first_look:
		_known_plans = {}
	var me: String = my_id()
	for plan in plans():
		if (_known_plans as Dictionary).has(plan.uuid) or plan.uuid == "" or plan.owner_id == "":
			continue  # a plan whose owner has not come yet is looked at again next frame
		(_known_plans as Dictionary)[plan.uuid] = true
		if not first_look and plan.owner_id == me:
			activate_plan(plan.uuid)


## Make [param uuid] the active plan (never toggles it off).
func activate_plan(uuid: String) -> void:
	tool.active_plan = uuid
	tool.state_changed.emit()


func set_active_plan(uuid: String) -> void:
	tool.active_plan = "" if tool.active_plan == uuid else uuid
	tool.state_changed.emit()


## The name of the plan new volumes go to, "" when the server picks it.
func active_plan_name() -> String:
	for plan in plans():
		if plan.uuid == tool.active_plan:
			return plan.label
	if tool.active_plan != "":
		tool.active_plan = ""  # deleted meanwhile
	return ""


func ask_new_plan() -> void:
	_prompt.ask("%%LD_PROMPT_NEW_PLAN", str(_player.name), func(text: String) -> void:
		var sandbox: LdSandbox = LdSandbox.of(_player)
		if sandbox == null:
			return
		var at: Vector3 = sandbox.to_local(_player.global_position)
		send({"action": "ld_plan_create", "label": text, "at": {"x": at.x, "y": 0.0, "z": at.z}}))


func ask_rename_plan(plan: LdPlan) -> void:
	_prompt.ask("%%LD_PROMPT_RENAME_PLAN", plan.label, func(text: String) -> void:
		if text != "" and is_instance_valid(plan):
			send({"action": "ld_plan_edit", "plan": plan.uuid, "label": text}))


## The sandbox we stand in, or null.
func sandbox() -> LdSandbox:
	return LdSandbox.of(_player)


func ask_label() -> void:
	_prompt.ask("%%LD_PROMPT_LABEL", tool.label, func(text: String) -> void:
		tool.set_label(text)
		tool.set_mode(LdTool.Mode.PAINT))
