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
const TalkChoices := preload("res://ui/direct_chat/talk_choices.gd")
## What may be said without writing it.
const TO_A_STRANGER := ["%%TALK_ASK_NAME", "%%TALK_ASK_WORK", "%%TALK_ASK_NEWS", "%%TALK_BYE"]
const TO_AN_ACQUAINTANCE := ["%%TALK_ASK_REMEMBER", "%%TALK_ASK_WORK", "%%TALK_ASK_NEWS", "%%TALK_BYE"]
## The letters left are shown under this many.
const FEW_LEFT := 30

var field := LineEdit.new()
var _who := ServiceStyle.label("", ServiceStyle.ACCENT, 19, true)
var _left := ServiceStyle.label("", ServiceStyle.TEXT, 15)
var _choices := TalkChoices.new()
var _hint := ServiceStyle.over_the_world(ServiceStyle.label("", Color.WHITE), 14, 4)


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
	row.add_child(_who)
	field.flat = true
	field.max_length = SayMessage.MAX_LENGTH
	field.caret_blink = true
	field.context_menu_enabled = false
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ServiceStyle.font_of(field, 19)
	field.add_theme_color_override("font_color", Color.WHITE)
	for style: String in ["normal", "focus"]:
		field.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	field.text_changed.connect(_on_changed)
	field.text_submitted.connect(_on_submitted)
	field.gui_input.connect(_on_key)
	row.add_child(field)
	row.add_child(_left)
	box.add_child(_hint)
	_choices.chosen.connect(func(text: String) -> void: submitted.emit(text))
	add_child(_choices)


## Open, empty, to speak to [param listener] (a name, "" for whoever is around). [param choices]: what may be said without
## writing it (translation keys): the pointer is shown for them.
func open(listener: String, choices: Array = []) -> void:
	_choices.offer(choices)
	_who.text = tr("%%CHAT_SAY_AROUND") if listener == "" else tr("%%CHAT_SAY_TO") % listener
	field.text = ""
	_on_changed("")
	visible = true
	if not choices.is_empty():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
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
	_choices.visible = text == "" and _choices.get_child_count() > 0
	var left := SayMessage.MAX_LENGTH - text.length()
	_left.text = str(left) if left < FEW_LEFT else ""
	_hint.text = "%s  %s      %s  %s" % ["[%s]" % tr("%%KEY_ENTER"), tr("%%TALK_SAY"), "[%s]" % tr("%%KEY_ESCAPE"), tr("%%TALK_LEAVE")]
	_hint.modulate = Color.WHITE


## Until a letter is written, up and down go through the choices.
func _on_key(event: InputEvent) -> void:
	if _choices.visible and _choices.steer(event):
		field.accept_event()


func _on_submitted(text: String) -> void:
	if text.strip_edges() != "":
		submitted.emit(text)
	elif _choices.visible:
		_choices.say_lit()
