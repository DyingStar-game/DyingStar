class_name LdPrompt
extends CanvasLayer
## CLIENT: a small window asking the level designer for a line of text — a plan's name, a volume's label.
## It owns the keyboard and the pointer while it is open (PlayerClient asks is_open through LdClient), so
## typing "zqsd" in it never walks the player; Enter answers, Esc gives up.

const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
## Over the overlay panels (4) and the HUD, under the pause menu.
const LAYER := 6

var _panel: PanelContainer
var _title: Label
var _field: LineEdit
var _answer: Callable = Callable()


func _ready() -> void:
	layer = LAYER
	_build()
	_panel.visible = false


func is_open() -> bool:
	return _panel != null and _panel.visible


## Ask [param title_key] with [param initial] in the field; [param answer] receives the text on Enter.
func ask(title_key: String, initial: String, answer: Callable) -> void:
	_answer = answer
	_title.text = title_key
	_field.text = initial
	_panel.visible = true
	_field.grab_focus.call_deferred()
	_field.select_all.call_deferred()


func close() -> void:
	_panel.visible = false
	_answer = Callable()
	if _field.has_focus():
		_field.release_focus()


func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func _submit(text: String) -> void:
	var answer: Callable = _answer
	close()
	if answer.is_valid():
		answer.call(LdRules.clean_label(text))


func _build() -> void:
	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0, 0, 0, 0.0)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.42
	_panel.anchor_bottom = 0.42
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.custom_minimum_size = Vector2(420, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.08, 0.1, 0.95)
	style.set_corner_radius_all(12)
	style.set_content_margin_all(18)
	style.border_width_top = 2
	style.border_color = SettingsStyle.ACTIVE_COLOR
	style.shadow_color = Color(0, 0, 0, 0.45)
	style.shadow_size = 12
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	_panel.add_child(column)
	_title = Label.new()
	_title.add_theme_font_override("font", FONT)
	_title.add_theme_font_size_override("font_size", 17)
	_title.add_theme_color_override("font_color", SettingsStyle.ACTIVE_COLOR)
	_title.uppercase = true
	column.add_child(_title)
	_field = LineEdit.new()
	_field.max_length = LdRules.LABEL_MAX
	_field.add_theme_font_override("font", FONT)
	_field.add_theme_font_size_override("font_size", 16)
	_field.text_submitted.connect(_submit)
	column.add_child(_field)
	var keys := Label.new()
	keys.text = "%%LD_PROMPT_KEYS"
	keys.add_theme_font_override("font", FONT)
	keys.add_theme_font_size_override("font_size", 12)
	keys.add_theme_color_override("font_color", Color(0.72, 0.76, 0.82, 0.8))
	column.add_child(keys)
