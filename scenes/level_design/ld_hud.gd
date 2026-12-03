class_name LdHud
extends CanvasLayer
## CLIENT: the level designer's strip at the bottom of the screen while the zapette is out: the function
## as a chip in the beam's colour, the shape, the grid, the colour, the plan — and under them what the
## next click does, so a first-time builder never has to guess.

const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
const LAYER := 3
const BG := Color(0.06, 0.07, 0.09, 0.84)
const TEXT := Color(0.92, 0.94, 0.97)
const MUTED := Color(0.72, 0.76, 0.82)

var _tool: LdTool = null
var _plan_name: Callable = func() -> String: return ""
var _panel: PanelContainer
var _frame: StyleBoxFlat
var _chip: PanelContainer
var _chip_style: StyleBoxFlat
var _mode: Label
var _shape: Label
var _grid: Label
## The keys' reminder under the hint (its panel key as bound now).
var _keys: Label
var _swatch: ColorRect
var _plan: Label
var _hint: Label
## A line said for a moment in place of the hint (an export written...), and until when (ms).
var _flash_text: String = ""
var _flash_until_ms: int = 0
## How long a flashed line stays (s).
const FLASH_S := 6.0


## [param plan_name] answers the name of the plan new volumes go to.
func setup(tool: LdTool, plan_name: Callable) -> LdHud:
	_tool = tool
	_plan_name = plan_name
	return self


func _ready() -> void:
	layer = LAYER
	_build()
	visible = false


## Say [param text] on the strip for FLASH_S, even with the zapette away — a quiet confirmation, where a
## notification would make the wrist beep until read.
func flash(text: String) -> void:
	_flash_text = text
	_flash_until_ms = Time.get_ticks_msec() + int(FLASH_S * 1000.0)


func _process(_delta: float) -> void:
	var flashing: bool = Time.get_ticks_msec() < _flash_until_ms
	var on: bool = _tool != null and (_tool.is_active() or flashing)
	if on != visible:
		visible = on
	if on:
		_refresh()
		if flashing:
			_hint.text = _flash_text
			_hint.add_theme_color_override("font_color", SettingsStyle.ACTIVE_COLOR)
		else:
			_hint.add_theme_color_override("font_color", MUTED)


func _refresh() -> void:
	var colour: Color = LdTool.MODE_COLOURS[_tool.mode]
	_chip_style.bg_color = Color(colour.r, colour.g, colour.b, 0.9)
	_frame.border_color = Color(colour.r, colour.g, colour.b, 0.75)
	_mode.text = tr(LdTool.MODE_KEYS[_tool.mode])
	_shape.text = tr(LdItems.NAME_KEYS[_tool.item_kind]) if _tool.item_kind != "" \
			else (tr(LdShapes.cut_name_key(_tool.shape)) if _tool.cut else tr(LdShapes.NAME_KEYS[_tool.shape]))
	_grid.text = "%s %s" % [tr("%%LD_HUD_GRID"), LdFormat.step(_tool.grid)]
	_swatch.color = LdPalette.colour(_tool.tint)
	var plan: String = str(_plan_name.call())
	_plan.text = "%s %s" % [tr("%%LD_HUD_PLAN"), plan if plan != "" else tr("%%LD_HUD_PLAN_AUTO")]
	if not _tool.selection.is_empty():
		# With something selected: how many, and what the handles follow — their axes (L) and the pivot.
		_plan.text += "   ·   %s %d%s   ·   %s   ·   %s %s" % [tr("%%LD_HUD_SELECTION"), _tool.selection.size(),
				" (%s)" % tr("%%LD_HUD_GROUPED") if _tool.selection_group() != "" else "",
				tr("%%LD_HUD_AXES_LOCAL" if _tool.gizmo_local else "%%LD_HUD_AXES_GLOBAL"),
				tr("%%LD_PIVOT"), tr(LdPivot.name_key(_tool.pivot)).to_lower()]
	_hint.text = _hint_text()
	_keys.text = AltGr.with_pointer_key(tr("%%LD_HUD_KEYS"))


## What the next click does, and the size being drawn when there is one.
func _hint_text() -> String:
	match _tool.mode:
		LdTool.Mode.NEUTRAL:
			if _tool.link_circuit != "":
				return tr("%%LD_HINT_LINK") % _tool.link_circuit
			var aimed := _tool.aimed_volume()
			var idle: String = tr("%%LD_HINT_NEUTRAL" if _tool.gizmo_targets().is_empty() else "%%LD_HINT_GIZMO")
			return idle if aimed == null else "%s   ·   %s" % [idle, LdFormat.size_text(aimed.size)]
		LdTool.Mode.MEASURE:
			return tr("%%LD_HINT_MEASURE")
		LdTool.Mode.DRAW:
			return tr("%%LD_HINT_DRAW")
		LdTool.Mode.PLACE:
			if not _tool.template.is_empty():
				return "%s « %s »" % [tr("%%LD_HINT_TEMPLATE"), tr(_tool.template["name"])]
			if _tool.item_kind == LdItems.GRAVITY:
				return "%s   ·   %s" % [tr("%%LD_HINT_GRAVITY"), tr("%%LD_HINT_CORNER")]
			if _tool.item_kind == LdItems.DECOR:
				var key: String = str(_tool.item_settings.get("decor", ""))
				return "%s %s" % [tr("%%LD_HINT_ITEM"), LdDecor.name_of(key)]
			if _tool.item_kind != "":
				return "%s %s" % [tr("%%LD_HINT_ITEM"), tr(LdItems.NAME_KEYS[_tool.item_kind])]
			if is_instance_valid(_tool.prefab):
				return "%s « %s »" % [tr("%%LD_HINT_PREFAB"), LdPrefab.leaf_of(_tool.prefab.label)]
			if LdShapes.PRESET_SHAPES.has(_tool.shape) and not _tool.cut:
				return "%s   ·   %s" % [tr("%%LD_HINT_PRESET"), LdFormat.size_text(_tool.preset_size(_tool.shape))]
			if _tool.wall_cut_active():
				return "%s   ·   %s" % [tr("%%LD_HINT_CUT_WALL"), LdFormat.size_text(_tool.wall_cut_volume().get("size", Vector3.ZERO))]
			if _tool.cut and _tool.gesture_stage() == LdGesture.Stage.IDLE:
				return tr("%%LD_HINT_CUT")
			match _tool.gesture_stage():
				LdGesture.Stage.BASE:
					return "%s   ·   %s" % [tr("%%LD_HINT_BASE"), LdFormat.size_text(_tool.gesture_size())]
				LdGesture.Stage.HEIGHT:
					return "%s   ·   %s" % [tr("%%LD_HINT_HEIGHT"), LdFormat.size_text(_tool.gesture_size())]
				_:
					return tr("%%LD_HINT_CORNER")
		LdTool.Mode.MOVE:
			var target := _tool.aimed_volume()
			var base: String = tr("%%LD_HINT_MOVE")
			return base if target == null else "%s   ·   %s" % [base, LdFormat.size_text(target.size)]
		LdTool.Mode.PAINT:
			return tr("%%LD_HINT_PAINT")
		_:
			return tr("%%LD_HINT_DELETE")


func _build() -> void:
	var anchor := Control.new()
	anchor.set_anchors_preset(Control.PRESET_FULL_RECT)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(anchor)
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 1.0
	_panel.anchor_bottom = 1.0
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_panel.offset_bottom = -28.0
	_frame = StyleBoxFlat.new()
	_frame.bg_color = BG
	_frame.set_corner_radius_all(12)
	_frame.border_width_top = 2
	_frame.set_content_margin_all(12)
	_frame.content_margin_left = 16
	_frame.content_margin_right = 16
	_frame.shadow_color = Color(0, 0, 0, 0.35)
	_frame.shadow_size = 8
	_panel.add_theme_stylebox_override("panel", _frame)
	anchor.add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_panel.add_child(column)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_child(row)
	_chip = PanelContainer.new()
	_chip_style = StyleBoxFlat.new()
	_chip_style.set_corner_radius_all(8)
	_chip_style.content_margin_left = 12
	_chip_style.content_margin_right = 12
	_chip_style.content_margin_top = 3
	_chip_style.content_margin_bottom = 3
	_chip.add_theme_stylebox_override("panel", _chip_style)
	row.add_child(_chip)
	_mode = _label(17, Color(0.05, 0.06, 0.08))
	_mode.uppercase = true
	_chip.add_child(_mode)
	_shape = _label(16, TEXT)
	row.add_child(_shape)
	row.add_child(_separator())
	_grid = _label(16, TEXT)
	row.add_child(_grid)
	row.add_child(_separator())
	_swatch = ColorRect.new()
	_swatch.custom_minimum_size = Vector2(18, 18)
	_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_swatch)
	row.add_child(_separator())
	_plan = _label(16, TEXT)
	row.add_child(_plan)
	_hint = _label(14, MUTED)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_hint)
	_keys = _label(12, Color(MUTED.r, MUTED.g, MUTED.b, 0.75))
	_keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_keys)


func _label(size: int, colour: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", colour)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _separator() -> Control:
	var bar := ColorRect.new()
	bar.color = Color(1, 1, 1, 0.14)
	bar.custom_minimum_size = Vector2(1, 20)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return bar
