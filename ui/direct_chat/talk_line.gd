class_name TalkLine
extends CanvasLayer
## The line we write to somebody before us, under the subtitles (Subtitles): who it is said to, the words, how many
## letters are left near the end, and the two keys. The chat stays where it is, and the eyes on the person.

## Enter: the words to say (never empty).
signal submitted(text: String)

const LAYER := 15
const TOP_SHARE := 0.875
## Its width, as a share of the screen's: the subtitles'.
const WIDTH_SHARE := Subtitles.WIDTH_SHARE
## The letters left are shown under this many.
const FEW_LEFT := 30

var field := LineEdit.new()
var _who := Label.new()
var _left := Label.new()
var _hint := Label.new()


func _init() -> void:
	layer = LAYER
	name = "TalkLine"
	visible = false
	var box := VBoxContainer.new()
	box.anchor_left = 0.5 - WIDTH_SHARE * 0.5
	box.anchor_right = 0.5 + WIDTH_SHARE * 0.5
	box.anchor_top = TOP_SHARE
	box.anchor_bottom = TOP_SHARE
	box.add_theme_constant_override("separation", 3)
	add_child(box)
	var panel := PanelContainer.new()
	var back := StyleBoxFlat.new()
	back.bg_color = Color(ServiceStyle.BG, 0.85)
	back.border_color = Color(ServiceStyle.ACCENT, 0.9)
	back.border_width_bottom = 2
	back.set_corner_radius_all(6)
	back.content_margin_left = 14
	back.content_margin_right = 14
	back.content_margin_top = 5
	back.content_margin_bottom = 5
	panel.add_theme_stylebox_override("panel", back)
	box.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel.add_child(row)
	_dress(_who, ServiceStyle.FONT_BOLD, 19, ServiceStyle.ACCENT)
	row.add_child(_who)
	field.flat = true
	field.max_length = SayMessage.MAX_LENGTH
	field.caret_blink = true
	field.context_menu_enabled = false
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_override("font", ServiceStyle.FONT)
	field.add_theme_font_size_override("font_size", 19)
	field.add_theme_color_override("font_color", Color.WHITE)
	for style: String in ["normal", "focus"]:
		field.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	field.text_changed.connect(_on_changed)
	field.text_submitted.connect(_on_submitted)
	row.add_child(field)
	_dress(_left, ServiceStyle.FONT, 15, ServiceStyle.TEXT)
	row.add_child(_left)
	_dress(_hint, ServiceStyle.FONT, 14, Color.WHITE)
	_hint.add_theme_color_override("font_outline_color", Color.BLACK)
	_hint.add_theme_constant_override("outline_size", 4)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_hint)


## Open, empty, to speak to [param listener] (a name, "" for whoever is around).
func open(listener: String) -> void:
	_who.text = tr("%%CHAT_SAY_AROUND") if listener == "" else tr("%%CHAT_SAY_TO") % listener
	field.text = ""
	_on_changed("")
	visible = true
	field.grab_focus()


func close() -> void:
	field.release_focus()
	visible = false


## Say under the line why the words were not said: they stay, to be corrected.
func refuse(why: String) -> void:
	_hint.text = why
	_hint.modulate = Color("#FF6B6B")
	field.grab_focus.call_deferred()


func _on_changed(text: String) -> void:
	var left := SayMessage.MAX_LENGTH - text.length()
	_left.text = str(left) if left < FEW_LEFT else ""
	_hint.text = "%s  %s      %s  %s" % ["[%s]" % tr("%%KEY_ENTER"), tr("%%TALK_SAY"), "[%s]" % tr("%%KEY_ESCAPE"), tr("%%TALK_LEAVE")]
	_hint.modulate = Color.WHITE


func _on_submitted(text: String) -> void:
	if text.strip_edges() != "":
		submitted.emit(text)


static func _dress(label: Label, font: Font, size: int, colour: Color) -> void:
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", colour)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
