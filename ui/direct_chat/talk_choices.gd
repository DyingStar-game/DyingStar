extends VBoxContainer
## What may be said to the person before us, one under the other beside them: the pointer, its wheel or the arrows (the pad's
## cross too) light one, a click or Enter says it. TalkLine shows it while nothing is written. Used by path (no class_name).

## Said: the words of the choice.
signal chosen(text: String)

## On the right of the screen's middle, clear of the person's face and of the subtitles (shares of the screen).
const LEFT_SHARE := 0.62
const RIGHT_SHARE := 0.9
const MIDDLE_SHARE := 0.56
const FONT_SIZE := 19
const ROW_PX := 40.0

var lit := 0


func _init() -> void:
	name = "Choices"
	anchor_left = LEFT_SHARE
	anchor_right = RIGHT_SHARE
	anchor_top = MIDDLE_SHARE
	anchor_bottom = MIDDLE_SHARE
	grow_vertical = Control.GROW_DIRECTION_BOTH
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 6)


## Offer [param choices] (translation keys), the first one lit.
func offer(choices: Array) -> void:
	for old: Node in get_children():
		remove_child(old)
		old.queue_free()
	for key: String in choices:
		var row := Button.new()
		row.text = tr(key)
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.custom_minimum_size.y = ROW_PX
		row.focus_mode = Control.FOCUS_NONE  # the words typed keep going to the line
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		ServiceStyle.font_of(row, FONT_SIZE)
		row.mouse_entered.connect(func() -> void: light(row.get_index()))
		row.pressed.connect(func() -> void: chosen.emit(row.text))
		row.gui_input.connect(_on_wheel)
		add_child(row)
	light(0)


func light(at: int) -> void:
	if get_child_count() == 0:
		return
	lit = posmod(at, get_child_count())
	for row: Button in get_children():
		var on := row.get_index() == lit
		var back := ServiceStyle.flat(Color(ServiceStyle.BG, 0.92 if on else 0.6), 6, ServiceStyle.ACCENT if on else Color.TRANSPARENT,
				1, 16.0, 6.0)
		for state: String in ["normal", "hover", "pressed"]:
			row.add_theme_stylebox_override(state, back)
		for colour: String in ["font_color", "font_hover_color", "font_pressed_color"]:
			row.add_theme_color_override(colour, ServiceStyle.ACCENT if on else Color.WHITE)


func say_lit() -> void:
	if get_child_count() > 0:
		chosen.emit((get_child(lit) as Button).text)


## Up and down, held or not. True when [param event] was for the list.
func steer(event: InputEvent) -> bool:
	for way: Array in [["ui_up", -1], ["ui_down", 1]]:
		if event.is_action_pressed(way[0], true):
			light(lit + int(way[1]))
			return true
	return false


func _on_wheel(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return
	if button.button_index == MOUSE_BUTTON_WHEEL_UP:
		light(lit - 1)
	elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		light(lit + 1)
