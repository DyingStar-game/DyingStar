@tool
class_name PlayerUI extends Control

const ICON_SPEAKER_ON = preload("res://ui/player_interface/volume-high-solid-full.svg")
const ICON_SPEAKER_OFF = preload("res://ui/player_interface/volume-xmark-solid-full.svg")
const ICON_MICROPHONE_ON = preload("res://ui/player_interface/microphone-solid-full.svg")
const ICON_MICROPHONE_OFF = preload("res://ui/player_interface/microphone-slash-solid-full.svg")

const TINT_ON : Color = Color(1, 1, 1, 1)
const TINT_MUTED : Color = Color(1, 0, 0, 1)
## The microphone while our voice leaves the machine, and how long (s) it stays so between two words.
const TINT_TALKING : Color = Color(0.35, 1, 0.45, 1)
const TALKING_HOLD_S : float = 0.3

# Speaker button state. It mutes MASTER on purpose: this is the game-wide "mute everything"
# button, not a voice-chat one (per-bus levels live in Settings > Audio). Session-only, so a muted
# game never carries over to the next launch.
var speaker_status := true
var bus_master_index := 0
var _talking_s := 0.0
var _reach_text: String = ""
var _shown_radio: int = VoiceRadio.NONE
var _reach_label: Label = null

# Reticle manager: draws the permanent small dot (base) AND the on-demand
# aim/overlay crosshairs. Single place responsible for all crosshair drawing.
var crosshair_manager: CrosshairManager = null

@onready var crosshair: Control = %Crosshair
@onready var button_speaker: Button = $HUD/Control/AudioContainer/ButtonSpeaker
@onready var button_microphone: Button = $HUD/Control/AudioContainer/ButtonMicrophone

func _ready() -> void:
	# Setup-time guard. The body already hides and process-disables this subtree for a remote avatar
	# (Player._enter_tree), but _ready() runs regardless, so the one-off wiring below still has to be
	# skipped. `remote_player` is the project's own test; is_multiplayer_authority() stood here and
	# gated nothing — no player body is ever given an authority, so it answered true on all of them.
	if owner != null and "remote_player" in owner and owner.remote_player:
		return
	bus_master_index = AudioServer.get_bus_index("Master")
	_setup_crosshair_manager()
	if Engine.is_editor_hint():
		return  # autoloads don't exist in the editor; keep the crosshair preview only
	# The mic state is owned by SettingsManager, not by this HUD: the button must reach the voice
	# client (which lives under the network agent, not in an autoload) and the choice is remembered
	# between sessions. The HUD only displays it and asks for the change.
	SettingsManager.microphone_muted_changed.connect(_refresh_microphone_button)
	_refresh_microphone_button(SettingsManager.is_microphone_muted())
	show_voice_reach(VoiceReach.SPEAK)

## The microphone button is green while the others hear us: the one sign that the key was taken, or that an
## open microphone is picking up the room.
func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	_show_radio(VoiceRadio.current().held)
	var was: bool = _talking_s > 0.0
	_talking_s = TALKING_HOLD_S if VoiceMeter.own_level > 0.02 else _talking_s - delta
	if was != (_talking_s > 0.0):
		_refresh_microphone_button(SettingsManager.is_microphone_muted())

# ── Aim crosshairs: delegated to CrosshairManager (reusable helper) ──────────
# The manager is placed in the same centered container as the small dot
# (CenterContainer) so its drawings are centered on screen.
func _setup_crosshair_manager() -> void:
	crosshair_manager = CrosshairManager.new()
	crosshair_manager.name = "CrosshairManager"
	crosshair.get_parent().add_child(crosshair_manager)

## Show or hide the whole reticle, the dot and any overlay: hidden while the wrist DataPad is up,
## the view being the DataPad's own and the cursor its pointer.
func set_crosshair_shown(shown: bool) -> void:
	crosshair.get_parent().visible = shown


## Enable/disable the aim crosshair (aim mode / right-click).
func set_aiming(aiming: bool) -> void:
	if crosshair_manager:
		crosshair_manager.set_style("aim" if aiming else "")


## Mute/unmute the WHOLE game (Master bus) — voices included. From the button on the HUD, or from
## its key (the toggle_speaker action, see PlayerClient).
func toggle_speaker() -> void:
	speaker_status = not speaker_status
	AudioServer.set_bus_mute(bus_master_index, not speaker_status)
	_refresh_speaker_button(not speaker_status)


## Mute/unmute your microphone. From the button on the HUD, or from its key (toggle_microphone).
func toggle_microphone() -> void:
	SettingsManager.set_microphone_muted(not SettingsManager.is_microphone_muted())


## Beside the microphone: how far our voice carries ([param reach], VoiceReach).
func show_voice_reach(reach: int) -> void:
	if _reach_label == null:
		_reach_label = Label.new()
		_reach_label.position = Vector2(94.0, 3.0)
		_reach_label.add_theme_font_size_override("font_size", 18)
		_reach_label.add_theme_color_override("font_outline_color", Color.BLACK)
		_reach_label.add_theme_constant_override("outline_size", 4)
		_reach_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button_microphone.get_parent().get_parent().add_child(_reach_label)
	_reach_text = VoiceReach.TABLE[VoiceReach.valid(reach)].label
	_shown_radio = VoiceRadio.NONE
	_reach_label.text = _reach_text


## While the key of a radio channel is held, that channel takes the place of the voice's reach.
func _show_radio(channel: int) -> void:
	if channel == _shown_radio or _reach_label == null:
		return
	_shown_radio = channel
	if channel == VoiceRadio.NONE:
		_reach_label.text = _reach_text
	else:
		var on_it: bool = VoiceRadio.current().has(channel)
		_reach_label.text = VoiceRadio.CHANNELS[channel].label if on_it else VoiceRadio.CHANNELS[channel].none


func _on_button_speaker_pressed() -> void:
	toggle_speaker()


func _on_button_microphone_pressed() -> void:
	toggle_microphone()


## One place decides what a muted toggle looks like (icon + tint), so a click, the settings page and
## the state restored at spawn can never disagree.
func _apply_audio_button_state(
	button: Button, muted: bool, icon_on: Texture2D, icon_off: Texture2D
) -> void:
	button.icon = icon_off if muted else icon_on
	button.add_theme_color_override("icon_normal_color", TINT_MUTED if muted else TINT_ON)


func _refresh_microphone_button(muted: bool) -> void:
	_apply_audio_button_state(button_microphone, muted, ICON_MICROPHONE_ON, ICON_MICROPHONE_OFF)
	if _talking_s > 0.0 and not muted:
		button_microphone.add_theme_color_override("icon_normal_color", TINT_TALKING)


func _refresh_speaker_button(muted: bool) -> void:
	_apply_audio_button_state(button_speaker, muted, ICON_SPEAKER_ON, ICON_SPEAKER_OFF)
