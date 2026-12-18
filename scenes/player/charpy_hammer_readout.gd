class_name CharpyHammerReadout
extends Control
## CLIENT: what Charpy's hammer (CharpyHammerTool) will strike with, right under the crosshair: the shape's
## icon and the speed in large print (white, then yellow, then red as it gets violent), the shape's name and
## the energy below, and the keys in small grey. Faded while the beam is on no vehicle.

## Gap (px) between the screen's centre (the crosshair) and the readout's top.
const BELOW_CROSSHAIR := 34.0
## Size (px) of the shape's icon.
const ICON := 40.0
## Speeds (km/h) from which the figure turns yellow, then red.
const WARM_KMH := 40
const HOT_KMH := 90

var _icon: Control = null
var _speed: Label = null
var _line: Label = null
var _hint: Label = null
var _shape := "pole"


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	column.anchor_top = 0.5
	column.anchor_bottom = 0.5
	column.offset_top = BELOW_CROSSHAIR
	column.offset_bottom = BELOW_CROSSHAIR  # grows down from there, as tall as it needs
	column.grow_horizontal = Control.GROW_DIRECTION_BOTH
	column.alignment = BoxContainer.ALIGNMENT_BEGIN
	column.add_theme_constant_override("separation", 2)
	add_child(column)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(row)
	_icon = Control.new()
	_icon.custom_minimum_size = Vector2(ICON, ICON)
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon.draw.connect(_draw_icon)
	row.add_child(_icon)
	_speed = _label(30)
	row.add_child(_speed)
	_line = _label(18)
	column.add_child(_line)
	_hint = _label(13)
	_hint.modulate = Color(0.8, 0.8, 0.8, 0.75)
	_hint.text = "%%CHARPY_HAMMER_HINT"
	column.add_child(_hint)


## Show [param shape] at [param kmh], making [param energy_kj] kJ; [param on_target]: the beam is on a vehicle.
func show_blow(shape: String, kmh: int, energy_kj: int, on_target: bool) -> void:
	_shape = shape
	_speed.text = tr("%%CHARPY_HAMMER_SPEED") % kmh
	_speed.add_theme_color_override("font_color", heat_colour(kmh))
	_line.text = tr("%%CHARPY_HAMMER_LINE") % [tr(str(CharpyHammer.SHAPES[shape].label)), energy_kj]
	modulate.a = 1.0 if on_target else 0.55
	_icon.queue_redraw()


## The speed's colour: white, yellow from WARM_KMH, red from HOT_KMH.
static func heat_colour(kmh: int) -> Color:
	if kmh >= HOT_KMH:
		return Color(1.0, 0.3, 0.2)
	if kmh >= WARM_KMH:
		return Color(1.0, 0.85, 0.2)
	return Color.WHITE


func _label(size: int) -> Label:
	var label := Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	return label


## The shape seen from the vehicle it hits: a pole's narrow post, a bumper's flat bar, a wall of bricks,
## a run grazing a surface. White, outlined in black to read on any sky.
func _draw_icon() -> void:
	var s := ICON
	var c := Color.WHITE
	var dark := Color(0, 0, 0, 0.8)
	match _shape:
		"pole":
			var post := Rect2(s * 0.4, s * 0.05, s * 0.2, s * 0.9)
			_icon.draw_rect(post.grow(2.0), dark)
			_icon.draw_rect(post, c)
		"bumper":
			var bar := Rect2(s * 0.05, s * 0.38, s * 0.9, s * 0.24)
			_icon.draw_rect(bar.grow(2.0), dark)
			_icon.draw_rect(bar, c)
		"wall":
			var wall := Rect2(s * 0.05, s * 0.1, s * 0.9, s * 0.8)
			_icon.draw_rect(wall.grow(2.0), dark)
			_icon.draw_rect(wall, c)
			for i in 3:  # the courses of bricks
				var y := wall.position.y + wall.size.y * (i + 1) / 4.0
				_icon.draw_line(Vector2(wall.position.x, y), Vector2(wall.end.x, y), dark, 2.0)
			for i in 4:
				var y0 := wall.position.y + wall.size.y * i / 4.0
				var x := wall.position.x + wall.size.x * (0.5 if i % 2 == 0 else 0.25)
				_icon.draw_line(Vector2(x, y0), Vector2(x, y0 + wall.size.y / 4.0), dark, 2.0)
				if i % 2 == 1:
					x += wall.size.x * 0.5
					_icon.draw_line(Vector2(x, y0), Vector2(x, y0 + wall.size.y / 4.0), dark, 2.0)
		"slide":
			var ground_y := s * 0.85
			_icon.draw_line(Vector2(0, ground_y), Vector2(s, ground_y), dark, 6.0)
			_icon.draw_line(Vector2(0, ground_y), Vector2(s, ground_y), c, 3.0)
			var from := Vector2(s * 0.05, s * 0.35)
			var to := Vector2(s * 0.9, s * 0.72)
			var back := (from - to).normalized()
			var side := Vector2(-back.y, back.x)
			var head := PackedVector2Array([to, to + back * 11.0 + side * 6.0, to + back * 11.0 - side * 6.0])
			_icon.draw_line(from, to, dark, 7.0)
			_icon.draw_line(from, to, c, 4.0)
			_icon.draw_colored_polygon(head, c)
			_icon.draw_polyline(head + PackedVector2Array([to]), dark, 1.5)
