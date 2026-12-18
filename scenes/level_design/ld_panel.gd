class_name LdPanel
extends RefCounted
## CLIENT: the level designer's panel, on the left edge while the zapette is out — the game's own overlay
## panel (OverlayPanel), set sticky: one press of AltGr freezes the view and frees the cursor for the
## panel, a click in the game outside it (or Esc) gives the mouse back to the camera.
##
##   Plans     every plan of the sandbox: show / hide, lock, rename, delete, and which one new volumes go to
##   Dimensions what a room, a curved wall or a curved corridor is placed with, in one click
##   Selection how many volumes are selected, and making them one group or taking it apart
##   Repeat    copies of the selection, N times, a step apart (shown while something is selected)
## The colours, the shapes and the grid are on the wheel (G), not here.
##   Prefabs   the saved sets of volumes: save the selection as one, pick one to put down, delete one
##   Light     the sandbox's hour, the same for everyone in it
## An object is edited in its own window, opened by clicking it (LdEditor); the shapes, the colours, the
## objects and the gabarits are on the wheel (G), the library on Tab (LdLibrary).
##
## It only asks: every button sends an intent; the plans and volumes it shows are the replicated ones.

const WIDTH_PX := 330.0
const BUTTON_FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")


## The panel for [param client] (LdClient), set up like the others (can it take the pointer, must it hide).
static func create(client: Node, can_take_pointer: Callable, must_hide: Callable) -> OverlayPanel:
	var panel := OverlayPanel.new(OverlayPanel.Edge.LEFT, WIDTH_PX, "%%LD_PANEL_HINT", true)
	panel.name = "LdPanel"
	panel.sticky = true
	var shown := func() -> bool: return client.tool_out()
	panel.add_section(PlansSection.new(client, shown))
	panel.add_section(PresetSection.new(client, shown))
	panel.add_section(SelectionSection.new(client, shown))
	panel.add_section(RepeatSection.new(client, shown))
	panel.add_section(PrefabSection.new(client, shown))
	panel.add_section(LightSection.new(client, shown))
	return panel.setup(can_take_pointer, must_hide)


## A compact, flat button of the panel: rounded, lit on hover, amber when [param on]; with the icon
## [param icon_name] beside its text once that icon exists (LdIcons).
static func chip(text: String, on: bool = false, accent: Color = SettingsStyle.ACTIVE_COLOR,
		icon_name: String = "") -> Button:
	var button := Button.new()
	button.text = text
	var icon: Texture2D = LdIcons.of(icon_name) if icon_name != "" else null
	if icon != null:
		button.icon = icon
		button.add_theme_constant_override("icon_max_width", 16)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override("font", BUTTON_FONT)
	button.add_theme_font_size_override("font_size", 13)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(6)
		box.content_margin_left = 8
		box.content_margin_right = 8
		box.content_margin_top = 3
		box.content_margin_bottom = 3
		match state:
			"normal":
				box.bg_color = Color(accent.r, accent.g, accent.b, 0.22) if on else Color(1, 1, 1, 0.07)
			"hover":
				box.bg_color = Color(accent.r, accent.g, accent.b, 0.34) if on else Color(1, 1, 1, 0.16)
			"pressed":
				box.bg_color = Color(accent.r, accent.g, accent.b, 0.45)
			_:
				box.bg_color = Color(1, 1, 1, 0.03)
		if on:
			box.border_width_left = 2
			box.border_color = accent
		button.add_theme_stylebox_override(state, box)
	button.add_theme_color_override("font_color", accent.lightened(0.3) if on else Color(0.9, 0.92, 0.95))
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	return button


## [param content] in a card of its own: a faint panel edged in [param accent] on its left, brighter when
## [param on] — what tells one plan's lines from the next one's in a list.
static func card(content: Control, accent: Color, on: bool = false) -> PanelContainer:
	var panel := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(1, 1, 1, 0.1 if on else 0.045)
	box.set_corner_radius_all(8)
	box.border_width_left = 4
	box.border_color = accent
	box.content_margin_left = 10
	box.content_margin_right = 8
	box.content_margin_top = 7
	box.content_margin_bottom = 7
	panel.add_theme_stylebox_override("panel", box)
	panel.add_child(content)
	return panel


static func caption(text: String, size: int = 13, colour: Color = Color(0.75, 0.78, 0.84)) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", BUTTON_FONT)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", colour)
	return label


static func _clear(box: Container) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


# ── Plans ────────────────────────────────────────────────────────────────────────────────────────

class PlansSection extends OverlaySection:
	## The gap (px) between two plans' cards, so each plan's three lines read as one block.
	const PLAN_GAP_PX := 10

	var _client: Node
	var _list: VBoxContainer
	var _signature: String = ""
	var _confirm_delete: String = ""

	func _init(client: Node, gate: Callable) -> void:
		super("%%LD_PANEL_PLANS", gate, 0.4)
		_client = client

	func _build_content(content: VBoxContainer, _factory: SettingsRowFactory) -> void:
		_list = VBoxContainer.new()
		_list.add_theme_constant_override("separation", PLAN_GAP_PX)
		content.add_child(_list)
		var bottom := HBoxContainer.new()
		bottom.add_theme_constant_override("separation", 4)
		var create := LdPanel.chip(tr("%%LD_PLAN_NEW"), true, SettingsStyle.ACTIVE_COLOR, "plan_new")
		create.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		create.pressed.connect(func() -> void: _client.ask_new_plan())
		bottom.add_child(create)
		var bring := LdPanel.chip(tr("%%LD_PLAN_IMPORT"), false, SettingsStyle.ACTIVE_COLOR, "plan_import")
		bring.tooltip_text = tr("%%LD_PLAN_IMPORT_TIP")
		bring.pressed.connect(func() -> void: _client.import_scene())
		bottom.add_child(bring)
		content.add_child(bottom)

	func refresh() -> void:
		var plans: Array[LdPlan] = _client.plans()
		var sig := "%s|%s|" % [_client.tool.active_plan, _confirm_delete]
		for plan in plans:
			sig += "%s:%s:%s:%s:%s:%s;" % [plan.uuid, plan.label, plan.shown, plan.locked, plan.owner_name, plan.tint]
		if sig == _signature:
			return
		_signature = sig
		LdPanel._clear(_list)
		if plans.is_empty():
			_list.add_child(LdPanel.caption(tr("%%LD_PLAN_NONE")))
		for plan in plans:
			_list.add_child(_row(plan))

	## Out of the game and around the block: export, capture, duplicate, carry here.
	func _io_line(plan: LdPlan, editable: bool) -> Control:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		var specs: Array = [
			["%%LD_PLAN_EXPORT", "%%LD_PLAN_EXPORT_TIP", "plan_export", true, _client.export_plan],
			["%%LD_PLAN_CAPTURE", "%%LD_PLAN_CAPTURE_TIP", "plan_capture", true, _client.capture_plan],
			["%%LD_PLAN_DUPLICATE", "%%LD_PLAN_DUPLICATE_TIP", "plan_duplicate", true, _client.duplicate_plan],
			["%%LD_PLAN_MOVE", "%%LD_PLAN_MOVE_TIP", "plan_move", editable, _client.move_plan_here],
		]
		for spec: Array in specs:
			var button := LdPanel.chip(tr(spec[0]), false, SettingsStyle.ACTIVE_COLOR, spec[2])
			button.tooltip_text = tr(spec[1])
			button.disabled = not spec[3]
			var run: Callable = spec[4]
			button.pressed.connect(func() -> void: run.call(plan))
			line.add_child(button)
		return line

	func _row(plan: LdPlan) -> Control:
		var me: bool = plan.owner_id == _client.my_id()
		var editable: bool = LdRules.may_edit_plan(plan.locked, plan.owner_id, _client.my_id(), _client.roles())
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 4)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		box.add_child(line)
		var swatch := Button.new()
		swatch.custom_minimum_size = Vector2(22, 22)
		swatch.focus_mode = Control.FOCUS_NONE
		swatch.tooltip_text = tr("%%LD_PLAN_COLOUR_TIP")
		swatch.disabled = not editable
		var face := StyleBoxFlat.new()
		face.bg_color = LdPalette.colour(plan.tint)
		face.set_corner_radius_all(11)
		for state in ["normal", "hover", "pressed", "disabled"]:
			swatch.add_theme_stylebox_override(state, face)
		swatch.pressed.connect(func() -> void:
			_client.send({"action": "ld_plan_edit", "plan": plan.uuid, "tint": LdPlan.plan_tint((plan.tint % 9) + 1)}))
		line.add_child(swatch)
		var active: bool = _client.tool.active_plan == plan.uuid
		var name_button := LdPanel.chip(plan.label if plan.label != "" else "—", active)
		name_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_button.clip_text = true
		name_button.tooltip_text = tr("%%LD_PLAN_ACTIVE_TIP")
		name_button.pressed.connect(func() -> void: _client.set_active_plan(plan.uuid))
		line.add_child(name_button)
		var eye := LdPanel.chip(tr("%%LD_PLAN_SHOWN") if plan.shown else tr("%%LD_PLAN_HIDDEN"), plan.shown,
				SettingsStyle.ACTIVE_COLOR, "plan_shown" if plan.shown else "plan_hidden")
		eye.disabled = not editable
		eye.pressed.connect(func() -> void: _client.send({"action": "ld_plan_edit", "plan": plan.uuid, "shown": not plan.shown}))
		line.add_child(eye)
		var lock := LdPanel.chip(tr("%%LD_PLAN_LOCKED") if plan.locked else tr("%%LD_PLAN_OPEN"), plan.locked,
				SettingsStyle.ALERT_COLOR, "plan_locked" if plan.locked else "plan_open")
		lock.disabled = not LdRules.may_lock_plan(plan.owner_id, _client.my_id(), _client.roles())
		lock.pressed.connect(func() -> void: _client.send({"action": "ld_plan_edit", "plan": plan.uuid, "locked": not plan.locked}))
		line.add_child(lock)
		var tools := HBoxContainer.new()
		tools.add_theme_constant_override("separation", 4)
		box.add_child(tools)
		box.add_child(_io_line(plan, editable))
		var owner := LdPanel.caption(plan.owner_name if not me else tr("%%LD_PLAN_MINE"), 12)
		owner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tools.add_child(owner)
		var rename := LdPanel.chip(tr("%%LD_PLAN_RENAME"), false, SettingsStyle.ACTIVE_COLOR, "plan_rename")
		rename.disabled = not editable
		rename.pressed.connect(func() -> void: _client.ask_rename_plan(plan))
		tools.add_child(rename)
		var arming: bool = _confirm_delete == plan.uuid
		var delete := LdPanel.chip(tr("%%LD_PLAN_DELETE_SURE") if arming else tr("%%LD_PLAN_DELETE"), arming,
				SettingsStyle.ALERT_COLOR, "plan_delete")
		delete.disabled = not editable
		delete.pressed.connect(func() -> void:
			if _confirm_delete == plan.uuid:
				_confirm_delete = ""
				_client.send({"action": "ld_plan_delete", "plan": plan.uuid})
			else:
				_confirm_delete = plan.uuid
			refresh())
		tools.add_child(delete)
		return LdPanel.card(box, LdPalette.colour(plan.tint), active)


# ── Dimensions of the built shapes ───────────────────────────────────────────────────────────────

class PresetSection extends OverlaySection:
	## Per built shape, its fields: [key, caption, min, max, step, suffix]. "radius" is half of size.x;
	## "length" / "height" / "width" are size.x / size.y / size.z.
	const FIELDS: Dictionary = {
		LdShapes.ROOM: [
			["length", "%%LD_SIZE_Z", 1.0, 200.0, 0.25, " m"], ["width", "%%LD_SIZE_X", 1.0, 200.0, 0.25, " m"],
			["height", "%%LD_SIZE_Y", 1.0, 200.0, 0.25, " m"], ["wall", "%%LD_WALL", 0.05, 10.0, 0.05, " m"],
		],
		LdShapes.ARC: [
			["radius", "%%LD_RADIUS", 0.5, 100.0, 0.25, " m"], ["height", "%%LD_SIZE_Y", 0.25, 200.0, 0.25, " m"],
			["wall", "%%LD_WALL", 0.05, 10.0, 0.05, " m"], ["angle", "%%LD_ANGLE", 5.0, 360.0, 5.0, "°"],
		],
		LdShapes.CORRIDOR: [
			["radius", "%%LD_RADIUS", 2.0, 100.0, 0.25, " m"], ["height", "%%LD_SIZE_Y", 1.0, 200.0, 0.25, " m"],
			["span", "%%LD_SPAN", 0.5, 50.0, 0.25, " m"], ["wall", "%%LD_WALL", 0.05, 10.0, 0.05, " m"],
			["angle", "%%LD_ANGLE", 5.0, 360.0, 5.0, "°"],
		],
	}

	var _client: Node
	var _rows: VBoxContainer
	var _factory: SettingsRowFactory
	var _shown_shape: String = ""

	func _init(client: Node, gate: Callable) -> void:
		super("%%LD_PANEL_PRESET", func() -> bool: return gate.call() and _placing_built(client), 0.3)
		_client = client

	## The zapette is about to place a room, a curved wall or a curved corridor.
	static func _placing_built(client: Node) -> bool:
		var tool: LdTool = client.tool
		return tool.mode == LdTool.Mode.PLACE and not tool.cut and LdShapes.PRESET_SHAPES.has(tool.shape)

	func _build_content(content: VBoxContainer, factory: SettingsRowFactory) -> void:
		_factory = factory
		_rows = VBoxContainer.new()
		content.add_child(_rows)

	func refresh() -> void:
		var shape: String = _client.tool.shape
		if shape == _shown_shape:
			return
		_shown_shape = shape
		LdPanel._clear(_rows)
		var preset: Dictionary = _client.tool.presets.get(shape, {})
		for f: Array in FIELDS.get(shape, []):
			var line: HBoxContainer = _factory.row(f[1])
			var spin := SpinBox.new()
			spin.min_value = f[2]
			spin.max_value = f[3]
			spin.step = f[4]
			spin.suffix = f[5]
			spin.custom_minimum_size = Vector2(130, 0)
			spin.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
			spin.value = read(preset, str(f[0]))
			var key: String = f[0]
			spin.value_changed.connect(func(value: float) -> void: write(_client.tool.presets[shape], key, value))
			line.add_child(spin)
			_rows.add_child(line)
		if shape == LdShapes.ROOM:
			var ceiling := LdPanel.chip(tr("%%LD_CEILING"), preset.get("ceiling", false) == true)
			ceiling.toggle_mode = true
			ceiling.button_pressed = preset.get("ceiling", false) == true
			ceiling.toggled.connect(func(on: bool) -> void:
				_client.tool.presets[shape]["ceiling"] = on
				_shown_shape = ""  # redrawn with the chip lit or not
				refresh())
			_rows.add_child(ceiling)

	## A field of a shape's preset, as the panel shows it.
	static func read(preset: Dictionary, key: String) -> float:
		var size: Vector3 = preset.get("size", Vector3(4, 3, 4))
		match key:
			"radius":
				return size.x * 0.5
			"length":
				return size.z
			"width":
				return size.x
			"height":
				return size.y
			_:
				return float(preset.get(key, LdShapes.DEFAULT_EXTRA.get(key, 0.0)))

	## Set a field of a shape's preset from the panel ([method read]'s inverse). A curved shape stays round.
	static func write(preset: Dictionary, key: String, value: float) -> void:
		var size: Vector3 = preset.get("size", Vector3(4, 3, 4))
		match key:
			"radius":
				size = Vector3(value * 2.0, size.y, value * 2.0)
			"length":
				size.z = value
			"width":
				size.x = value
			"height":
				size.y = value
			_:
				preset[key] = value
				return
		preset["size"] = size


# ── Selection: group, ungroup ────────────────────────────────────────────────────────────────────

class SelectionSection extends OverlaySection:
	var _client: Node
	var _what: Label
	var _group: Button
	var _ungroup: Button

	func _init(client: Node, gate: Callable) -> void:
		super("%%LD_PANEL_SELECTION", func() -> bool: return gate.call() and not client.tool.selection.is_empty(), 0.2)
		_client = client

	func _build_content(content: VBoxContainer, _factory: SettingsRowFactory) -> void:
		_what = LdPanel.caption("", 12)
		content.add_child(_what)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		_group = LdPanel.chip(tr("%%LD_GROUP"), true)
		_group.tooltip_text = tr("%%LD_GROUP_TIP")
		_group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_group.pressed.connect(func() -> void: _client.tool.group_selection())
		line.add_child(_group)
		_ungroup = LdPanel.chip(tr("%%LD_UNGROUP"))
		_ungroup.tooltip_text = tr("%%LD_UNGROUP_TIP")
		_ungroup.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_ungroup.pressed.connect(func() -> void: _client.tool.ungroup_selection())
		line.add_child(_ungroup)
		content.add_child(line)

	func refresh() -> void:
		var tool: LdTool = _client.tool
		var chosen: Array = tool.selection.filter(func(v: Variant) -> bool: return is_instance_valid(v))
		var one_group: bool = tool.selection_group() != ""
		_what.text = "%s %d%s" % [tr("%%LD_HUD_SELECTION"), chosen.size(),
				"   ·   %s" % tr("%%LD_HUD_GROUPED") if one_group else ""]
		_group.disabled = chosen.size() < 2 or one_group
		_ungroup.disabled = not chosen.any(func(v: LdVolume) -> bool: return v.group != "")


# ── Repeat ───────────────────────────────────────────────────────────────────────────────────────

class RepeatSection extends OverlaySection:
	var _client: Node
	var _count: SpinBox
	var _step: Dictionary = {}
	var _what: Label
	var _seeded_for: String = ""

	func _init(client: Node, gate: Callable) -> void:
		super("%%LD_PANEL_REPEAT", func() -> bool: return gate.call() and not client.tool.selection.is_empty(), 0.25)
		_client = client

	func _build_content(content: VBoxContainer, factory: SettingsRowFactory) -> void:
		_what = LdPanel.caption("", 12)
		content.add_child(_what)
		_count = _spin(content, factory, "%%LD_REPEAT_COUNT", 1, LdRules.MAX_ARRAY_COUNT, 1, "")
		_count.value = 3
		for axis in ["x", "y", "z"]:
			_step[axis] = _spin(content, factory, STEP_CAPTIONS[axis], -200.0, 200.0, 0.25, " m")
		var go := LdPanel.chip(tr("%%LD_REPEAT_GO"), true)
		go.pressed.connect(func() -> void:
			_client.tool.repeat(int(_count.value), Vector3((_step["x"] as SpinBox).value, (_step["y"] as SpinBox).value,
					(_step["z"] as SpinBox).value)))
		content.add_child(go)

	const STEP_CAPTIONS: Dictionary = {"x": "%%LD_REPEAT_STEP_X", "y": "%%LD_REPEAT_STEP_Y", "z": "%%LD_REPEAT_STEP_Z"}

	func _spin(content: VBoxContainer, factory: SettingsRowFactory, caption_key: String, lo: float, hi: float,
			step: float, suffix: String) -> SpinBox:
		var line: HBoxContainer = factory.row(caption_key)
		var spin := SpinBox.new()
		spin.min_value = lo
		spin.max_value = hi
		spin.step = step
		spin.suffix = suffix
		spin.custom_minimum_size = Vector2(130, 0)
		spin.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
		line.add_child(spin)
		content.add_child(line)
		return spin

	## Which volumes it would copy, and — the first time a new set is shown — a step that puts each copy
	## right beside the last, along X.
	func refresh() -> void:
		var tool: LdTool = _client.tool
		var sources: Array = tool.selection.filter(func(v: Variant) -> bool: return is_instance_valid(v))
		if sources.is_empty():
			return
		_what.text = "%s %d" % [tr("%%LD_HUD_SELECTION"), sources.size()]
		var key: String = ",".join(sources.map(func(v: LdVolume) -> String: return v.uuid))
		if key == _seeded_for:
			return
		_seeded_for = key
		var first: LdVolume = sources[0]
		(_step["x"] as SpinBox).value = first.bounds().size.x
		(_step["y"] as SpinBox).value = 0.0
		(_step["z"] as SpinBox).value = 0.0


# ── Prefabs ──────────────────────────────────────────────────────────────────────────────────────

class PrefabSection extends OverlaySection:
	var _client: Node
	var _list: VBoxContainer
	var _save: Button
	var _signature: String = ""
	var _confirm_delete: String = ""

	func _init(client: Node, gate: Callable) -> void:
		super("%%LD_PANEL_PREFABS", gate, 0.4)
		_client = client

	func _build_content(content: VBoxContainer, _factory: SettingsRowFactory) -> void:
		_list = VBoxContainer.new()
		_list.add_theme_constant_override("separation", 4)
		content.add_child(_list)
		_save = LdPanel.chip(tr("%%LD_PREFAB_SAVE"), true)
		_save.pressed.connect(func() -> void: _client.ask_save_prefab())
		content.add_child(_save)

	func refresh() -> void:
		var tool: LdTool = _client.tool
		_save.disabled = tool.selection.is_empty()
		var prefabs: Array[LdPrefab] = _client.prefabs()
		var chosen: String = tool.prefab.uuid if is_instance_valid(tool.prefab) else ""
		var sig := "%s|%s|" % [chosen, _confirm_delete]
		for p in prefabs:
			sig += "%s:%s:%d;" % [p.uuid, p.label, p.items.size()]
		if sig == _signature:
			return
		_signature = sig
		LdPanel._clear(_list)
		if prefabs.is_empty():
			_list.add_child(LdPanel.caption(tr("%%LD_PREFAB_NONE")))
		for p in prefabs:
			var line := HBoxContainer.new()
			line.add_theme_constant_override("separation", 4)
			var pick := LdPanel.chip("%s (%d)" % [LdPrefab.leaf_of(p.label), p.items.size()], p.uuid == chosen,
					LdTool.MODE_COLOURS[LdTool.Mode.PLACE])
			pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pick.alignment = HORIZONTAL_ALIGNMENT_LEFT
			pick.clip_text = true
			pick.tooltip_text = "%s — %s — %s" % [tr("%%LD_PREFAB_PICK_TIP"), p.label, p.owner_name]
			pick.pressed.connect(func() -> void: tool.choose_prefab(p))
			line.add_child(pick)
			var arming: bool = _confirm_delete == p.uuid
			var delete := LdPanel.chip(tr("%%LD_PLAN_DELETE_SURE") if arming else "", arming, SettingsStyle.ALERT_COLOR,
					"plan_delete")
			delete.tooltip_text = tr("%%LD_PLAN_DELETE")
			delete.disabled = not LdRules.may_lock_plan(p.owner_id, _client.my_id(), _client.roles())
			delete.pressed.connect(func() -> void:
				if _confirm_delete == p.uuid:
					_confirm_delete = ""
					_client.send({"action": "ld_prefab_delete", "prefab": p.uuid})
				else:
					_confirm_delete = p.uuid
				refresh())
			line.add_child(delete)
			_list.add_child(line)


# ── Light: the hour ──────────────────────────────────────────────────────────────────────────────

class LightSection extends OverlaySection:
	## The hour is sent at most this often (s) while the slider is dragged.
	const HOUR_SEND_S := 0.2

	var _client: Node
	var _hour: HSlider
	var _hour_text: Label
	var _hour_sent_ms: int = 0

	func _init(client: Node, gate: Callable) -> void:
		super("%%LD_PANEL_LIGHT", gate, 0.3)
		_client = client

	func _build_content(content: VBoxContainer, factory: SettingsRowFactory) -> void:
		var hour_line: HBoxContainer = factory.row("%%LD_HOUR")
		_hour = HSlider.new()
		_hour.min_value = 0.0
		_hour.max_value = 24.0
		_hour.step = 0.25
		_hour.custom_minimum_size = Vector2(130, 0)
		_hour.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
		_hour.value_changed.connect(_on_hour)
		hour_line.add_child(_hour)
		_hour_text = LdPanel.caption("", 13, SettingsStyle.ACTIVE_COLOR)
		_hour_text.custom_minimum_size = Vector2(46, 0)
		hour_line.add_child(_hour_text)
		content.add_child(hour_line)

	func refresh() -> void:
		var sandbox: LdSandbox = _client.sandbox()
		if sandbox != null and not _hour.has_focus() and Time.get_ticks_msec() - _hour_sent_ms > 1000:
			_hour.set_value_no_signal(sandbox.hour)
		_hour_text.text = clock(_hour.value)

	func _on_hour(value: float) -> void:
		_hour_text.text = clock(value)
		var now: int = Time.get_ticks_msec()
		if now - _hour_sent_ms >= int(HOUR_SEND_S * 1000.0):
			_hour_sent_ms = now
			_client.send({"action": "ld_time", "hour": value})

	## [param hour] as a clock reads it: "14:15".
	static func clock(hour: float) -> String:
		var minutes: int = roundi(hour * 60.0) % (24 * 60)
		return "%02d:%02d" % [minutes / 60, minutes % 60]
