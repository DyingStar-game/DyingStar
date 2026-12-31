extends Control

## Wires the audio options to SettingsManager (apply + persist) and reflects the current state.
## The mic "Test" button monitors the microphone (you hear yourself) and turns green while active.

const TEST_GREEN : Color = Color(0.2, 0.7, 0.25)

@onready var general : HSlider = $MarginContainer/VBoxContainer/General/HSlider
@onready var music : HSlider = $MarginContainer/VBoxContainer/Music/HSlider
@onready var sfx : HSlider = $MarginContainer/VBoxContainer/SFX/HSlider
@onready var voip : HSlider = $MarginContainer/VBoxContainer/VoIP/HSlider
## The interface's own sounds (hover, click), on their own bus so they can be turned down alone.
@onready var interface : HSlider = $MarginContainer/VBoxContainer/UI/HSlider
@onready var microphone_device : OptionButton = $MarginContainer/VBoxContainer/Microphone/OptionButton
@onready var speaker_device : OptionButton = $MarginContainer/VBoxContainer/Speaker/OptionButton
@onready var test_button : Button = $MarginContainer/VBoxContainer/Microphone_testing/Button
@onready var mic_player : AudioStreamPlayer = $AudioStreamPlayer
## The menu's music alone (MenuMusic, which sends into Music). Its line is a copy of the Music one,
## made in _ready, under it.
var menu_music : HSlider

func _ready() -> void:
	menu_music = _menu_music_row()
	_voice_mode_row()
	_silenced_row()  # before the microphone row's signals are connected: duplicate() copies them
	general.value = SettingsManager.get_audio_volume("general")
	music.value = SettingsManager.get_audio_volume("music")
	menu_music.value = SettingsManager.get_audio_volume("menu_music")
	menu_music.value_changed.connect(func(v: float) -> void: SettingsManager.set_audio_volume("menu_music", v))
	sfx.value = SettingsManager.get_audio_volume("sfx")
	voip.value = SettingsManager.get_audio_volume("voip")
	interface.value = SettingsManager.get_audio_volume("ui")
	general.value_changed.connect(func(v: float) -> void: SettingsManager.set_audio_volume("general", v))
	music.value_changed.connect(func(v: float) -> void: SettingsManager.set_audio_volume("music", v))
	sfx.value_changed.connect(func(v: float) -> void: SettingsManager.set_audio_volume("sfx", v))
	voip.value_changed.connect(func(v: float) -> void: SettingsManager.set_audio_volume("voip", v))
	interface.value_changed.connect(func(v: float) -> void: SettingsManager.set_audio_volume("ui", v))
	for selector: OptionButton in [microphone_device, speaker_device]:
		SettingsRowFactory.fit_names(selector)
	load_microphone_devices()
	load_speaker_devices()
	microphone_device.item_selected.connect(
		func(i: int) -> void: SettingsManager.set_audio_device("microphone", microphone_device.get_item_text(i)))
	speaker_device.item_selected.connect(
		func(i: int) -> void: SettingsManager.set_audio_device("speaker", speaker_device.get_item_text(i)))
	test_button.toggle_mode = true
	test_button.toggled.connect(_on_test_toggled)
	_add_headers($MarginContainer/VBoxContainer)
	# Last: this reparents each row, so it must come after the node paths above are resolved.
	SettingsRow.wrap_rows($MarginContainer/VBoxContainer)


## The "Menu music" line, right under "Music": a copy of that line (same label style, same slider
## range and size), made before anything is connected to it, so it carries no signal of the Music one.
func _menu_music_row() -> HSlider:
	var music_row : Node = music.get_parent()
	var row : Node = music_row.duplicate()
	row.name = "MenuMusic"
	(row.get_node("Label") as Label).text = "%%MENU_AUDIO_MENU_MUSIC"
	music_row.add_sibling(row)
	return row.get_node("HSlider") as HSlider


## The voice mode line, under the microphone's: push to talk (the default) or an open microphone
## (SettingsManager.voice_mode). Built from the microphone row, so it looks like the others.
func _voice_mode_row() -> void:
	var mic_row: Node = microphone_device.get_parent()
	var row: Node = mic_row.duplicate()
	row.name = "VoiceMode"
	(row.get_node("Label") as Label).text = "%%SET_VOICE_MODE"
	var modes := row.get_node("OptionButton") as OptionButton
	modes.clear()
	for mode: Array in [[SettingsManager.VOICE_PUSH_TO_TALK, "%%SET_VOICE_PUSH_TO_TALK"],
			[SettingsManager.VOICE_OPEN_MIC, "%%SET_VOICE_OPEN_MIC"]]:
		modes.add_item(tr(mode[1]))
		modes.set_item_metadata(modes.item_count - 1, mode[0])
		if mode[0] == SettingsManager.voice_mode():
			modes.select(modes.item_count - 1)
	modes.item_selected.connect(func(i: int) -> void: SettingsManager.set_voice_mode(str(modes.get_item_metadata(i))))
	mic_row.add_sibling(row)


## Under the voice mode: hear again the players silenced with the key (VoiceMutes), who may be far by now.
func _silenced_row() -> void:
	var mode_row: Node = microphone_device.get_parent().get_parent().get_node("VoiceMode")
	var row: Node = mode_row.duplicate()
	row.name = "SilencedVoices"
	(row.get_node("Label") as Label).text = "%%SET_VOICE_SILENCED"
	var before: Control = row.get_node("OptionButton")
	var button := Button.new()
	button.custom_minimum_size = before.custom_minimum_size
	button.size_flags_horizontal = before.size_flags_horizontal
	var refresh := func() -> void:
		var count: int = VoiceMutes.silenced().size()
		button.text = tr("%%SET_VOICE_HEAR_AGAIN") % count
		button.disabled = count == 0
	button.pressed.connect(func() -> void:
		VoiceMutes.clear()
		refresh.call())
	button.visibility_changed.connect(refresh)
	refresh.call()
	before.replace_by(button)
	before.free()
	mode_row.add_sibling(row)


## Section headings over the lines, as on the other pages: each before the row it names.
func _add_headers(rows: VBoxContainer) -> void:
	var factory := SettingsRowFactory.new()
	for entry in [["General", "%%MENU_AUDIO_SECTION_VOLUME"], ["Microphone", "%%MENU_AUDIO_SECTION_DEVICES"],
			["Microphone_testing", "%%MENU_AUDIO_SECTION_TEST"]]:
		var first : Node = rows.get_node(entry[0])
		var header : Label = factory.header(entry[1])
		rows.add_child(header)
		rows.move_child(header, first.get_index())

## List the input devices and pre-select the active one.
func load_microphone_devices() -> void:
	microphone_device.clear()
	var devices: PackedStringArray = AudioServer.get_input_device_list()
	for i in devices.size():
		microphone_device.add_item(devices[i])
		if devices[i] == AudioServer.input_device:
			microphone_device.select(i)
	SettingsRowFactory.show_name(microphone_device)

## List the output devices and pre-select the active one.
func load_speaker_devices() -> void:
	speaker_device.clear()
	var devices: PackedStringArray = AudioServer.get_output_device_list()
	for i in devices.size():
		speaker_device.add_item(devices[i])
		if devices[i] == AudioServer.output_device:
			speaker_device.select(i)
	SettingsRowFactory.show_name(speaker_device)

## Mic test: play the microphone back so you hear yourself, and turn the button green while on.
func _on_test_toggled(on: bool) -> void:
	mic_player.playing = on
	if on:
		var style := StyleBoxFlat.new()
		style.bg_color = TEST_GREEN
		test_button.add_theme_stylebox_override("normal", style)
		test_button.add_theme_stylebox_override("hover", style)
		test_button.add_theme_stylebox_override("pressed", style)
	else:
		test_button.remove_theme_stylebox_override("normal")
		test_button.remove_theme_stylebox_override("hover")
		test_button.remove_theme_stylebox_override("pressed")

## Stop monitoring the mic if the page is closed while a test is running.
func _exit_tree() -> void:
	if mic_player != null:
		mic_player.playing = false
