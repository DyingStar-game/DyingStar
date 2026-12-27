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
## What may be said at the press of a key (1, 2…) while nothing is written.
const TO_A_STRANGER := ["%%TALK_ASK_NAME", "%%TALK_ASK_WORK", "%%TALK_ASK_NEWS", "%%TALK_BYE"]
const TO_AN_ACQUAINTANCE := ["%%TALK_ASK_REMEMBER", "%%TALK_ASK_WORK", "%%TALK_ASK_NEWS", "%%TALK_BYE"]
## The letters left are shown under this many.
const FEW_LEFT := 30

var field := LineEdit.new()
var _who := ServiceStyle.label("", ServiceStyle.ACCENT, 19, true)
var _left := ServiceStyle.label("", ServiceStyle.TEXT, 15)
var _choices: Array = []
var _offer := ServiceStyle.over_the_world(ServiceStyle.label("", Color.WHITE), 16, 4)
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
	_offer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_offer)
	box.add_child(_hint)


## Open, empty, to speak to [param listener] (a name, "" for whoever is around). [param choices]: what may be said at the press
## of a key (translation keys).
func open(listener: String, choices: Array = []) -> void:
	_choices = choices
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
	_offer.visible = text == "" and not _choices.is_empty()
	var numbered: Array = range(_choices.size()).map(func(i: int) -> String: return "[%d] %s" % [i + 1, tr(_choices[i])])
	_offer.text = "    ".join(numbered)
	var left := SayMessage.MAX_LENGTH - text.length()
	_left.text = str(left) if left < FEW_LEFT else ""
	_hint.text = "%s  %s      %s  %s" % ["[%s]" % tr("%%KEY_ENTER"), tr("%%TALK_SAY"), "[%s]" % tr("%%KEY_ESCAPE"), tr("%%TALK_LEAVE")]
	_hint.modulate = Color.WHITE


## A number pressed before any letter says that choice.
func _on_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or field.text != "":
		return
	var chosen := choice_of(key, _choices.size())
	if chosen >= 0:
		field.accept_event()
		submitted.emit(tr(_choices[chosen]))


## Which of [param count] choices [param key] is for, -1 for none: the row of digits, shifted or not (a French keyboard), or the pad.
static func choice_of(key: InputEventKey, count: int) -> int:
	var at := int(key.physical_keycode) - KEY_1
	if at < 0 or at > 8:
		at = int(key.keycode) - KEY_KP_1
	return at if at >= 0 and at < count else -1


func _on_submitted(text: String) -> void:
	if text.strip_edges() != "":
		submitted.emit(text)
