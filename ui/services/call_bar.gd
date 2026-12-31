class_name CallBar
extends PanelContainer
## The call under way, along the top of the DataPad whatever app is open: who, and what can be done about it.
## Hidden when there is none.

const TEXTS: Dictionary = {
	VoiceCall.State.CALLING: "%%CALL_CALLING",
	VoiceCall.State.RINGING: "%%CALL_INCOMING",
	VoiceCall.State.TALKING: "%%CALL_TALKING",
}

var _text: Label = null
var _answer: Button = null
var _hang_up: Button = null


func _ready() -> void:
	ServiceStyle.apply_card(self, 14.0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	add_child(row)
	_text = ServiceStyle.label("")
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_text)
	var call: VoiceCall = VoiceCall.current()
	_answer = _button(row, "%%CALL_ANSWER", ServiceStyle.ButtonKind.PRIMARY, call.answer)
	_hang_up = _button(row, "%%CALL_HANG_UP", ServiceStyle.ButtonKind.DANGER, call.hang_up)
	call.changed.connect(refresh)
	ChatNetwork.peer_name_resolved.connect(func(_id: String, _name: String) -> void: refresh())
	refresh()


func refresh() -> void:
	var call: VoiceCall = VoiceCall.current()
	visible = call.state != VoiceCall.State.IDLE
	if not visible:
		return
	var who: String = ChatNetwork.display_name_of(call.peer)
	_text.text = tr(TEXTS[call.state]) % (who if who != "" else tr(ChatNetwork.NOTIFICATION_UNKNOWN_NAME))
	_answer.visible = call.state == VoiceCall.State.RINGING
	_hang_up.text = "%%CALL_DECLINE" if _answer.visible else "%%CALL_HANG_UP"


static func _button(row: Control, text: String, kind: ServiceStyle.ButtonKind, pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	ServiceStyle.apply_button_kind(button, kind)
	button.pressed.connect(pressed)
	row.add_child(button)
	return button
