class_name LdEditor
extends CanvasLayer
## CLIENT: the edit window of one volume or object of the level designers' sandbox, opened by clicking it
## (LdTool, NEUTRAL): it opens beside the crosshair, freezes the game while open (LdClient.prompt_open),
## and shows only what that thing has — a box its size and turn, a room its walls and ceiling, a lamp its
## range, intensity, colour and circuit, a marker its kind, a zone its gravity. Enter applies (one
## ld_edit, undone by Ctrl+Z) and keeps the window open to try another value; the Apply button applies and
## closes; Esc or a click beside it closes. A number field's arrows (and wheel) step by its own step, x10
## with Ctrl, x100 with Shift (1 cm, 10 cm, 1 m). A locked plan of someone else's is shown, not editable.
##
## Its position, its size and its turn are read and typed from the PIVOT (LdPivot), picked here: the
## point that X / Y / Z show, and that stays put when a size or a turn is typed — the centre by default; on
## the bottom, a volume made taller keeps its foot. The window is DRAGGED by its title, and comes back where it was
## left (a double click on the title: beside the crosshair again). Both are kept by LdPrefs.

const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
const LAYER := 6
const WIDTH_PX := 320.0
## How far right of the crosshair (px) the window opens.
const OFFSET_PX := Vector2(48.0, -40.0)
## A position field within this much (m) of where the thing stands is no move: the fields show it rounded
## to the centimetre, so another edit must not drag it by that rounding.
const POS_TOLERANCE_M := 0.005
## A number field's arrows and wheel step: its own step, times this with Ctrl, times SHIFT_STEP with Shift.
const CTRL_STEP := 10.0
const SHIFT_STEP := 100.0
## Most an angle field's arrows turn at once (°).
const MAX_ANGLE_STEP_DEG := 90.0

var _send: Callable
var _can_edit: Callable
var _forget: Callable
var _link: Callable
var _panel: PanelContainer
var _title: Label
var _body: VBoxContainer
var _target: LdVolume = null
var _fields: Dictionary = {}
var _colour: String = ""
var _marker: String = ""
var _ceiling: bool = false
## Where the thing stood (block coordinates) when the position fields were last filled: it moving while
## the fields still say that means they are stale (a new height kept its foot), not typed.
var _shown_pos := Vector3.ZERO
## The point of the thing its position is read from and that a new size or turn keeps still (LdPivot).
var pivot: Vector3i = LdPivot.DEFAULT
## Where the level designer dragged the window (its top left corner, px), or null: beside the crosshair.
var _user_pos: Variant = null
var _dragging: bool = false


## [param send] sends a request; [param can_edit] answers whether a volume may be edited by us;
## [param forget] lets the tool drop a volume about to be deleted (LdTool.forget).
## [param link] starts linking lamps to a circuit with the zapette (LdTool.start_link).
func setup(send: Callable, can_edit: Callable, forget: Callable = Callable(), link: Callable = Callable()) -> LdEditor:
	_send = send
	_can_edit = can_edit
	_forget = forget
	_link = link
	return self


func _ready() -> void:
	layer = LAYER
	pivot = LdPivot.valid(LdPrefs.read("editor_pivot", LdPivot.DEFAULT))
	var kept: Variant = LdPrefs.read("editor_pos", null)
	_user_pos = kept if kept is Vector2 else null
	_build()
	_panel.visible = false


func is_open() -> bool:
	return _panel != null and _panel.visible


func close() -> void:
	_panel.visible = false
	_target = null
	_dragging = false
	get_viewport().gui_release_focus()


## Open on [param volume], beside the crosshair.
func open(volume: LdVolume) -> void:
	_target = volume
	_fields.clear()
	_colour = str(volume.item.get("colour", ""))
	_marker = str(volume.item.get("marker", "spawn"))
	_ceiling = volume.ceiling
	_title.text = title_of(volume)
	for child in _body.get_children():
		child.queue_free()
	_fill(volume)
	var editable: bool = bool(_can_edit.call(volume))
	if not editable:
		_body.add_child(_caption(tr("%%LD_REFUSED_LOCKED"), 13, SettingsStyle.ALERT_COLOR))
	_body.add_child(_buttons(editable))
	_panel.visible = true
	_place.call_deferred()
	_update_arrow_steps()
	var first: Control = _first_field()
	if first != null:
		first.grab_focus.call_deferred()


## Fit the window to what it shows now (the old fields leave at the end of the frame, and a container
## never shrinks by itself) and keep it where the level designer left it — beside the crosshair until
## they move it — inside the screen.
func _place() -> void:
	await get_tree().process_frame  # the old fields are gone by then
	if not is_open():
		return
	_panel.reset_size()
	_panel.position = _on_screen(_user_pos if _user_pos != null else get_viewport().get_visible_rect().size * 0.5 + OFFSET_PX)


## [param at] (the window's top left corner, px) brought back inside the screen.
func _on_screen(at: Vector2) -> Vector2:
	var view: Vector2 = get_viewport().get_visible_rect().size
	return Vector2(clampf(at.x, 8.0, maxf(8.0, view.x - _panel.size.x - 8.0)),
			clampf(at.y, 8.0, maxf(8.0, view.y - _panel.size.y - 8.0)))


## The title is the window's grip: held, it carries the window; a double click sends it back beside the
## crosshair. Where it is left is kept (LdPrefs).
func _on_title_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var click := event as InputEventMouseButton
		if click.pressed and click.double_click:
			_dragging = false
			_user_pos = null
			LdPrefs.write("editor_pos", null)
			_place()
		elif click.pressed:
			_dragging = true
		elif _dragging:
			_dragging = false
			LdPrefs.write("editor_pos", _user_pos)
	elif event is InputEventMouseMotion and _dragging:
		_panel.position = _on_screen(_panel.position + (event as InputEventMouseMotion).relative)
		_user_pos = _panel.position


func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if not is_instance_valid(_target):
		close()
		return
	if event is InputEventMouseButton and event.pressed and not _panel.get_global_rect().has_point(event.position):
		close()  # a click beside the window closes it, and does nothing else
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and (event as InputEventKey).keycode in [KEY_CTRL, KEY_SHIFT, KEY_ALT]:
		_update_arrow_steps()  # held or let go: the arrows' step follows
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = (event as InputEventKey).keycode
		if key == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
		elif key == KEY_ENTER or key == KEY_KP_ENTER:
			_apply.call_deferred(true)  # after the focused field has taken its typed value; stays open


## Keep the position fields on the thing when it moves under them (our new height kept its foot, a
## colleague moved it) and they still show where it was: else the next Enter would put it back.
func _process(_delta: float) -> void:
	if not is_open() or not is_instance_valid(_target) or not _fields.has("pos_x"):
		return
	var at: Vector3 = pivot_position(_target, pivot)
	if _gap(at, _shown_pos) <= POS_TOLERANCE_M:
		return
	var typed := Vector3((_fields["pos_x"] as SpinBox).value, (_fields["pos_y"] as SpinBox).value,
			(_fields["pos_z"] as SpinBox).value)
	if _gap(typed, _shown_pos) <= POS_TOLERANCE_M:
		(_fields["pos_x"] as SpinBox).value = at.x
		(_fields["pos_y"] as SpinBox).value = at.y
		(_fields["pos_z"] as SpinBox).value = at.z
	_shown_pos = at


static func _gap(a: Vector3, b: Vector3) -> float:
	var d: Vector3 = (a - b).abs()
	return maxf(d.x, maxf(d.y, d.z))


## A number field's arrows / wheel step for its own [param step]: x CTRL_STEP with [param ctrl], x
## SHIFT_STEP with [param shift] (Shift wins), never past [param cap]. Pure, for the tests.
static func arrow_step(step: float, ctrl: bool, shift: bool, cap: float) -> float:
	var factor: float = SHIFT_STEP if shift else (CTRL_STEP if ctrl else 1.0)
	return minf(step * factor, maxf(cap, step))


## Every number field's arrows on the step the held keys ask (AltGr, Windows' Ctrl+Alt, is not Ctrl).
func _update_arrow_steps() -> void:
	var ctrl: bool = Input.is_key_pressed(KEY_CTRL) and not Input.is_key_pressed(KEY_ALT)
	var shift: bool = Input.is_key_pressed(KEY_SHIFT)
	for key in _fields:
		var spin := _fields[key] as SpinBox
		if spin != null:
			spin.custom_arrow_step = arrow_step(float(spin.get_meta("base_step")), ctrl, shift,
					float(spin.get_meta("step_cap")))


## The window's heading: what the thing is, and its plan.
static func title_of(volume: LdVolume) -> String:
	var what: String
	if volume.kind == LdItems.DECOR:
		what = LdDecor.name_of(str(volume.item.get("decor", "")))
	elif volume.kind != "":
		what = TranslationServer.translate(LdItems.NAME_KEYS[volume.kind])
	elif volume.cut:
		what = TranslationServer.translate(LdShapes.cut_name_key(volume.shape))
	else:
		what = TranslationServer.translate(LdShapes.NAME_KEYS[volume.shape])
	return "%s — %s" % [what, volume.plan().label if volume.plan() != null else ""]


# ── What each thing shows ────────────────────────────────────────────────────────────────────────

func _fill(v: LdVolume) -> void:
	if v.kind != LdItems.RULER and v.kind != LdItems.NOTE:
		_body.add_child(_pivot_chips())
		_pos_fields(v)
	match v.kind:
		LdItems.LAMP, LdItems.SPOT:
			_spin("range", "%%LD_RANGE", float(v.item.get("range", 8.0)), 0.5, LdItems.MAX_RANGE_M, 0.5, " m")
			_spin("energy", "%%LD_ENERGY", float(v.item.get("energy", 2.0)), 0.0, LdItems.MAX_ENERGY, 0.25, "")
			if v.kind == LdItems.SPOT:
				_spin("angle", "%%LD_SPOT_ANGLE", float(v.item.get("angle", 35.0)), 5.0, LdItems.MAX_ANGLE_DEG, 1.0, "°")
				_spin("pitch", "%%LD_PITCH", float(v.item.get("pitch", -90.0)), -90.0, 90.0, 5.0, "°")
			_body.add_child(_light_colours())
			_circuit_fields(v)
		LdItems.SWITCH:
			_circuit_fields(v)
		LdItems.MARKER:
			_body.add_child(_marker_chips())
		LdItems.GRAVITY:
			_spin("gravity", "%%LD_GRAVITY", float(v.item.get("gravity", 1.62)), 0.0, LdItems.MAX_GRAVITY, 0.01, " m/s²")
			_size_fields(v)
		LdItems.RULER:
			_body.add_child(_caption(LdFormat.metres(LdItems.ruler_end(v.item).length()), 18, LdItems.RULER_COLOUR))
		LdItems.DECOR:
			_turn_fields(v)
		LdItems.NOTE:
			pass
		_:
			_size_fields(v)
			_turn_fields(v)
			match v.shape:
				LdShapes.STAIRS:
					_spin("steps", "%%LD_STEPS", float(v.steps if v.steps > 0 else LdShapes.steps_for(v.size.y)), 1,
							LdShapes.MAX_STEPS, 1, "")
				LdShapes.ROOM:
					_spin("wall", "%%LD_WALL", v.wall, LdShapes.MIN_WALL_M, LdShapes.MAX_WALL_M, 0.01, " m")
					_body.add_child(_ceiling_toggle())
				LdShapes.ARC:
					_spin("wall", "%%LD_WALL", v.wall, LdShapes.MIN_WALL_M, LdShapes.MAX_WALL_M, 0.01, " m")
					_spin("angle_arc", "%%LD_ANGLE", v.angle, LdShapes.MIN_ANGLE_DEG, LdShapes.MAX_ANGLE_DEG, 5.0, "°")
				LdShapes.CORRIDOR:
					_spin("wall", "%%LD_WALL", v.wall, LdShapes.MIN_WALL_M, LdShapes.MAX_WALL_M, 0.01, " m")
					_spin("span", "%%LD_SPAN", v.span, LdShapes.MIN_SPAN_M, LdShapes.MAX_SPAN_M, 0.25, " m")
					_spin("angle_arc", "%%LD_ANGLE", v.angle, LdShapes.MIN_ANGLE_DEG, LdShapes.MAX_ANGLE_DEG, 5.0, "°")
			if not v.cut:
				_text("label", "%%LD_WHEEL_LABEL", v.label)


func _size_fields(v: LdVolume) -> void:
	_spin("x", "%%LD_SIZE_X", v.size.x, LdShapes.MIN_SIDE_M, LdShapes.MAX_SIDE_M, 0.01, " m")
	_spin("y", "%%LD_SIZE_Y", v.size.y, LdShapes.MIN_SIDE_M, LdShapes.MAX_SIDE_M, 0.01, " m")
	if v.shape != LdShapes.CYLINDER and v.shape != LdShapes.ARC and v.shape != LdShapes.CORRIDOR:
		_spin("z", "%%LD_SIZE_Z", v.size.z, LdShapes.MIN_SIDE_M, LdShapes.MAX_SIDE_M, 0.01, " m")


## A lamp's or a switch's circuit: a chip per circuit of its plan (its colour, how many lamps and switches
## it links) that puts the name in the field, the field itself for a new one, and — on a switch — linking
## lamps by clicking them.
func _circuit_fields(v: LdVolume) -> void:
	var current: String = str(v.item.get("circuit", "C1"))
	_text("circuit", "%%LD_CIRCUIT", current)
	var field: LineEdit = _fields["circuit"]
	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", 4)
	chips.add_theme_constant_override("v_separation", 4)
	var found: Dictionary = LdItems.circuits_of(v.plan().volumes() if v.plan() != null else [v])
	for name: String in found:
		var counts: Dictionary = found[name]
		var chip := LdPanel.chip(tr("%%LD_CIRCUIT_COUNT") % [name, counts["lamps"], counts["switches"]], name == current,
				LdItems.circuit_colour(name))
		chip.pressed.connect(func() -> void: field.text = name)
		chips.add_child(chip)
	_body.add_child(chips)
	if v.kind == LdItems.SWITCH and _link.is_valid() and bool(_can_edit.call(v)):
		var link := LdPanel.chip(tr("%%LD_CIRCUIT_LINK"), false, LdItems.circuit_colour(current))
		link.tooltip_text = tr("%%LD_CIRCUIT_LINK_TIP")
		link.pressed.connect(func() -> void:
			var circuit: String = LdItems.clean_circuit(field.text)
			if circuit != current and is_instance_valid(_target):
				_apply()  # the switch on its new circuit first
			_link.call(circuit)
			close())
		_body.add_child(link)


## The pivot: which point of the thing the fields below read, and a typed size or turn keeps still.
func _pivot_chips() -> Control:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	var heading := _caption(tr("%%LD_PIVOT"), 14, Color(0.88, 0.9, 0.94))
	heading.autowrap_mode = TextServer.AUTOWRAP_OFF
	heading.tooltip_text = tr("%%LD_PIVOT_TIP")
	heading.mouse_filter = Control.MOUSE_FILTER_STOP
	flow.add_child(heading)
	for spec: Array in LdPivot.ALL:
		var choice: Vector3i = spec[0]
		var chip := LdPanel.chip(tr(spec[1]), choice == pivot)
		chip.tooltip_text = tr("%%LD_PIVOT_TIP")
		chip.pressed.connect(func() -> void:
			pivot = choice
			LdPrefs.write("editor_pivot", pivot)
			_reopen(false))
		flow.add_child(chip)
	return flow


## Where it stands, to the centimetre: its pivot in the block's coordinates (the map's).
func _pos_fields(v: LdVolume) -> void:
	var at: Vector3 = pivot_position(v, pivot)
	var edge: float = LdSandbox.HALF_SIZE_M
	_shown_pos = at
	_spin("pos_x", "%%LD_POS_X", at.x, -edge, edge, 0.01, " m")
	_spin("pos_y", "%%LD_POS_Y", at.y, LdRules.MIN_Y_M, LdRules.MAX_Y_M, 0.01, " m")
	_spin("pos_z", "%%LD_POS_Z", at.z, -edge, edge, 0.01, " m")


## Where [param volume] stands and how it is turned, in the block's coordinates.
static func block_frame(volume: LdVolume) -> Transform3D:
	return volume.plan().transform * volume.transform if volume.plan() != null else volume.transform


## [param volume]'s [param at] (LdPivot) in the block's coordinates.
static func pivot_position(volume: LdVolume, at: Vector3i) -> Vector3:
	return LdPivot.point(block_frame(volume), volume.bounds(), at)


## Its turn: the yaw, and the two tilts (pitch about its width, roll about its length).
func _turn_fields(v: LdVolume) -> void:
	var r: Vector3 = LdRules.clean_rotation(v.rotation_degrees)
	_spin("yaw", "%%LD_YAW", fposmod(r.y, 360.0), 0.0, 359.5, 0.5, "°")
	_spin("tilt_x", "%%LD_TILT_X", r.x, -180.0, 180.0, 0.5, "°")
	_spin("tilt_z", "%%LD_TILT_Z", r.z, -180.0, 180.0, 0.5, "°")


## The request the window's values make: {target, ...} — only the keys this thing has. Pure on the
## window's fields, for the tests: [param values] {key: value} as read off them. The position fields are
## those of [param at] (LdPivot), and that point stays where it is — or goes where they say — whatever the
## new size and turn make of the thing: the request carries the centre that does it.
static func request(volume: LdVolume, values: Dictionary, colour: String, marker: String, ceiling: bool,
		at: Vector3i = LdPivot.DEFAULT) -> Dictionary:
	var ask := {"action": "ld_edit", "target": volume.uuid}
	if volume.kind != "":
		var item: Dictionary = volume.item.duplicate()
		for key in ["range", "energy", "angle", "pitch", "gravity", "circuit"]:
			if values.has(key):
				item[key] = values[key]
		if colour != "":
			item["colour"] = colour
		if volume.kind == LdItems.MARKER:
			item["marker"] = marker
		ask["item"] = item
	var frame: Transform3D = block_frame(volume)
	var held: Vector3 = LdPivot.point(frame, volume.bounds(), at)
	var wanted: Vector3 = held
	if values.has("pos_x") or values.has("pos_y") or values.has("pos_z"):
		var typed := Vector3(float(values.get("pos_x", held.x)), float(values.get("pos_y", held.y)),
				float(values.get("pos_z", held.z)))
		if _gap(typed, held) > POS_TOLERANCE_M:
			wanted = typed  # else the centimetre rounding of the fields would drag it
	var size: Vector3 = volume.size
	if values.has("x") or values.has("y"):
		var x: float = float(values.get("x", volume.size.x))
		var z: float = float(values.get("z", x if volume.shape == LdShapes.CYLINDER else volume.size.z))
		if volume.shape == LdShapes.ARC or volume.shape == LdShapes.CORRIDOR:
			z = x
		size = Vector3(x, float(values.get("y", volume.size.y)), z)
		ask["size"] = {"x": size.x, "y": size.y, "z": size.z}
	var turn: Vector3 = volume.rotation_degrees
	if values.has("tilt_x") or values.has("tilt_z"):
		turn = Vector3(float(values.get("tilt_x", turn.x)), float(values.get("yaw", turn.y)), float(values.get("tilt_z", turn.z)))
		ask["rot_deg"] = {"x": turn.x, "y": turn.y, "z": turn.z}
	elif values.has("yaw"):
		turn.y = float(values["yaw"])
		ask["yaw_deg"] = turn.y
	if values.has("steps"):
		ask["steps"] = int(values["steps"])
	if values.has("wall"):
		ask["wall"] = float(values["wall"])
	if values.has("span"):
		ask["span"] = float(values["span"])
	if values.has("angle_arc"):
		ask["angle"] = float(values["angle_arc"])
	if volume.shape == LdShapes.ROOM and volume.kind == "":
		ask["ceiling"] = ceiling
	if values.has("label"):
		ask["label"] = str(values["label"])
	# The centre that keeps the pivot where it is wanted, in the box the new size makes, turned the new way.
	var resized: bool = not size.is_equal_approx(volume.size)
	var turned: bool = ask.has("rot_deg") or ask.has("yaw_deg")
	var basis: Basis = frame.basis
	if turned:
		var plan_basis: Basis = volume.plan().basis if volume.plan() != null else Basis()
		basis = plan_basis * Basis.from_euler(Vector3(deg_to_rad(turn.x), deg_to_rad(turn.y), deg_to_rad(turn.z)))
	var centre: Vector3 = LdPivot.origin_for(wanted, basis, _box_with(volume, size, ask), at)
	# A new size always says where: unsaid, the server would keep the foot whatever the pivot.
	if resized or _gap(centre, frame.origin) > POS_TOLERANCE_M * 0.2:
		ask["pos"] = {"x": centre.x, "y": centre.y, "z": centre.z}
	return ask


## The box [param volume] will fill (its own frame) once [param size] and what [param ask] changes of
## its dimensions are applied.
static func _box_with(volume: LdVolume, size: Vector3, ask: Dictionary) -> AABB:
	if volume.kind != "":
		return LdItems.bounds(volume.kind, size, ask.get("item", volume.item))
	var extra: Dictionary = volume.extra()
	for key in ["wall", "ceiling", "angle", "span"]:
		if ask.has(key):
			extra[key] = ask[key]
	return LdShapes.bounds(volume.shape, LdShapes.clamp_size(volume.shape, size), int(ask.get("steps", volume.steps)), extra)


## [param keep_open] (Enter): the window stays, the cursor in its field with the value selected, to type
## the next one straight away.
func _apply(keep_open: bool = false) -> void:
	if not is_open() or not is_instance_valid(_target) or not bool(_can_edit.call(_target)):
		return
	var values := {}
	for key in _fields:
		var field: Control = _fields[key]
		if field is SpinBox:
			if (field as SpinBox).get_line_edit().has_focus():
				(field as SpinBox).apply()  # the one being typed in; the others' text may lag their value
			values[key] = (field as SpinBox).value
		elif field is LineEdit:
			values[key] = (field as LineEdit).text
	_send.call(request(_target, values, _colour, _marker, _ceiling, pivot))
	if keep_open:
		var focused := get_viewport().gui_get_focus_owner() as LineEdit
		if focused != null:
			focused.edit()
			focused.select_all()
		return
	close()


func _delete() -> void:
	if is_instance_valid(_target) and bool(_can_edit.call(_target)):
		if _forget.is_valid():
			_forget.call(_target)  # out of the selection before the server frees it
		_send.call({"action": "ld_delete", "target": _target.uuid})
	close()


# ── Widgets ──────────────────────────────────────────────────────────────────────────────────────

func _row(caption_key: String) -> HBoxContainer:
	var line := HBoxContainer.new()
	var label := _caption(tr(caption_key), 14, Color(0.88, 0.9, 0.94))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(label)
	_body.add_child(line)
	return line


func _spin(key: String, caption_key: String, value: float, lo: float, hi: float, step: float, suffix: String) -> void:
	var spin := SpinBox.new()
	spin.min_value = lo
	spin.max_value = hi
	spin.step = step
	spin.suffix = suffix
	spin.value = value
	spin.custom_minimum_size = Vector2(140, 0)
	spin.select_all_on_focus = true
	spin.set_meta("base_step", step)
	spin.set_meta("step_cap", MAX_ANGLE_STEP_DEG if suffix == "°" else hi - lo)
	spin.get_line_edit().keep_editing_on_text_submit = true  # Enter applies, typing goes on
	spin.get_line_edit().add_theme_font_override("font", FONT)
	_row(caption_key).add_child(spin)
	_fields[key] = spin


func _text(key: String, caption_key: String, value: String) -> void:
	var field := LineEdit.new()
	field.text = value
	field.max_length = LdRules.LABEL_MAX
	field.keep_editing_on_text_submit = true
	field.custom_minimum_size = Vector2(140, 0)
	field.add_theme_font_override("font", FONT)
	_row(caption_key).add_child(field)
	_fields[key] = field


func _first_field() -> Control:
	for key in _fields:
		var field: Control = _fields[key]
		return (field as SpinBox).get_line_edit() if field is SpinBox else field
	return null


func _light_colours() -> Control:
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	for colour: Color in LIGHT_COLOURS:
		var button := Button.new()
		button.custom_minimum_size = Vector2(50, 22)
		button.focus_mode = Control.FOCUS_NONE
		var on: bool = _colour != "" and Color(_colour).is_equal_approx(colour)
		for state in ["normal", "hover", "pressed"]:
			var box := StyleBoxFlat.new()
			box.bg_color = colour if state != "normal" else colour.darkened(0.1)
			box.set_corner_radius_all(6)
			if on:
				box.set_border_width_all(2)
				box.border_color = Color.WHITE
			button.add_theme_stylebox_override(state, box)
		button.pressed.connect(func() -> void:
			_colour = "#" + colour.to_html(false)
			_reopen())
		grid.add_child(button)
	return grid


## The lamp colours offered: warm to cold whites, then a few colours for a mood.
const LIGHT_COLOURS: Array[Color] = [
	Color("#ffb46b"), Color("#ffd2a1"), Color("#ffe2b8"), Color("#fff4e5"), Color("#e8f0ff"),
	Color("#ff5a4a"), Color("#ffb03a"), Color("#59e07a"), Color("#4aa8ff"), Color("#b77bff"),
]


func _marker_chips() -> Control:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	for m: String in LdItems.MARKERS:
		var spec: Array = LdItems.MARKERS[m]
		var chip := LdPanel.chip(tr(spec[0]), m == _marker, spec[1], "marker_" + m)
		chip.pressed.connect(func() -> void:
			_marker = m
			_reopen())
		flow.add_child(chip)
	return flow


func _ceiling_toggle() -> Control:
	var chip := LdPanel.chip(tr("%%LD_CEILING"), _ceiling)
	chip.pressed.connect(func() -> void:
		_ceiling = not _ceiling
		_reopen())
	return chip


## Redraw keeping what was typed (a colour, a marker or the ceiling was just picked). [param keep_position]
## off: the position fields are read again (the pivot changed, they are another point's).
func _reopen(keep_position: bool = true) -> void:
	var typed := {}
	for key in _fields:
		var field: Control = _fields[key]
		typed[key] = (field as SpinBox).value if field is SpinBox else (field as LineEdit).text
	var colour: String = _colour
	var marker: String = _marker
	var ceiling: bool = _ceiling
	open(_target)
	_colour = colour
	_marker = marker
	_ceiling = ceiling
	for child in _body.get_children():
		child.queue_free()
	_fields.clear()
	_fill(_target)
	for key: String in typed:
		if _fields.has(key) and (keep_position or not key.begins_with("pos_")):
			var field: Control = _fields[key]
			if field is SpinBox:
				(field as SpinBox).value = float(typed[key])
			else:
				(field as LineEdit).text = str(typed[key])
	_body.add_child(_buttons(bool(_can_edit.call(_target))))
	_place.call_deferred()


func _buttons(editable: bool) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 6)
	var apply := LdPanel.chip(tr("%%LD_APPLY"), true)
	apply.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	apply.disabled = not editable
	apply.pressed.connect(_apply)
	line.add_child(apply)
	var delete := LdPanel.chip(tr("%%LD_PLAN_DELETE"), false, SettingsStyle.ALERT_COLOR, "plan_delete")
	delete.disabled = not editable
	delete.pressed.connect(_delete)
	line.add_child(delete)
	var shut := LdPanel.chip(tr("%%LD_CLOSE"))
	shut.pressed.connect(close)
	line.add_child(shut)
	return line


func _caption(text: String, size: int, colour: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", colour)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _build() -> void:
	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(WIDTH_PX, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.08, 0.1, 0.94)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(14)
	style.border_width_left = 3
	style.border_color = SettingsStyle.ACTIVE_COLOR
	style.shadow_color = Color(0, 0, 0, 0.45)
	style.shadow_size = 10
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)
	_title = _caption("", 15, SettingsStyle.ACTIVE_COLOR)
	_title.uppercase = true
	_title.mouse_filter = Control.MOUSE_FILTER_STOP
	_title.mouse_default_cursor_shape = Control.CURSOR_MOVE
	_title.tooltip_text = tr("%%LD_EDITOR_MOVE_TIP")
	_title.gui_input.connect(_on_title_input)
	column.add_child(_title)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 6)
	column.add_child(_body)
	column.add_child(_caption(tr("%%LD_EDITOR_KEYS"), 12, Color(0.72, 0.76, 0.82, 0.8)))
