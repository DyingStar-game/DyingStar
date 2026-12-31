class_name VoiceReachIndicator
extends Control
## How far our voice carries, beside the microphone: one wave for a whisper, two for the spoken voice, three for a shout,
## each its own colour, so that it is seen without being read. A change says its name and its distance for a moment; a
## shout keeps its name, it is the one that costs to forget. The radio channel we speak on goes above: those around
## still hear us at that reach.

const COLORS: Array[Color] = [Color("7cc4ff"), Color.WHITE, Color("ff9a3c")]
const UNLIT: Color = Color(0.5, 0.5, 0.5, 0.45)
const WAVES: int = 3
const WAVE_STEP: float = 8.5
const WAVE_WIDTH: float = 3.0
const HALF_ANGLE: float = 0.85
const TEXT_X: float = 38.0
const ANNOUNCED_S: float = 1.5
const FADE_S: float = 0.4
const ANNOUNCED_SCALE: float = 1.35

var reach: int = VoiceReach.SPEAK
var _range_m: float = 0.0
var _announcing: Tween = null
var _name: Label = _label(TEXT_X, 0.0)
var _radio: Label = _label(0.0, -30.0)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(TEXT_X, 30.0)
	size = custom_minimum_size
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_name.pivot_offset = Vector2(0.0, 14.0)
	add_child(_name)
	add_child(_radio)


## Our voice carries as [param to] (VoiceReach), [param range_m] metres where we stand. Said aloud when
## [param announce].
func show_reach(to: int, range_m: float, announce: bool) -> void:
	reach = VoiceReach.valid(to)
	_range_m = range_m
	_name.add_theme_color_override("font_color", COLORS[reach])
	queue_redraw()
	if _announcing != null:
		_announcing.kill()
		_announcing = null
	if not announce or not is_inside_tree():
		_settle()
		return
	_name.text = "%s · %d m" % [tr(VoiceReach.TABLE[reach].label), roundi(_range_m)]
	_name.modulate.a = 1.0
	_name.scale = Vector2.ONE * ANNOUNCED_SCALE
	_announcing = create_tween()
	_announcing.tween_interval(ANNOUNCED_S)
	_announcing.tween_property(_name, "scale", Vector2.ONE, FADE_S)
	if reach != VoiceReach.SHOUT:
		_announcing.parallel().tween_property(_name, "modulate:a", 0.0, FADE_S)
	_announcing.tween_callback(_settle)


## The channel we are speaking on, "" for none.
func show_radio(text: String) -> void:
	_radio.text = text


## What stays once the change has been said.
func _settle() -> void:
	_name.scale = Vector2.ONE
	_name.modulate.a = 1.0
	_name.text = tr(VoiceReach.TABLE[reach].label) if reach == VoiceReach.SHOUT else ""


func _draw() -> void:
	var mouth := Vector2(3.0, size.y / 2.0)
	for pass_width: float in [WAVE_WIDTH + 3.0, WAVE_WIDTH]:  # the outline first: read on snow as in the dark
		var outline: bool = pass_width > WAVE_WIDTH
		draw_circle(mouth, pass_width / 2.0 + 1.0, Color.BLACK if outline else COLORS[reach])
		for wave: int in WAVES:
			var lit: bool = wave <= reach
			if outline and not lit:
				continue
			var color: Color = Color.BLACK if outline else (COLORS[reach] if lit else UNLIT)
			draw_arc(mouth, WAVE_STEP * (wave + 1), -HALF_ANGLE, HALF_ANGLE, 12, color, pass_width, true)


static func _label(x: float, y: float) -> Label:
	var made := Label.new()
	made.position = Vector2(x, y)
	made.add_theme_font_size_override("font_size", 18)
	made.add_theme_color_override("font_outline_color", Color.BLACK)
	made.add_theme_constant_override("outline_size", 4)
	made.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return made
