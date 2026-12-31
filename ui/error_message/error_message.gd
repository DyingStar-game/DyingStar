class_name ErrorMessage

extends CanvasLayer

signal exited

## Kept free (px) above and below the text of the panel, which grows with it.
const MARGIN: float = 38.0

## Heading shown at the top of the error panel.
@export var title: String
## Body text of the panel. Replaced by GameOrchestrator.connexion_error_message when that one is set.
@export var message: String
## Text of the button that closes the panel and returns to the universe menu.
@export var exit_button_label: String

@onready var background: ColorRect = $ErrorMessage/Background
@onready var error_container: VBoxContainer = $ErrorMessage/VBox
@onready var panel: Panel = $ErrorMessage/VBox/Panel
@onready var content: VBoxContainer = $ErrorMessage/VBox/Panel/VBoxContainer
@onready var title_label: Label = $ErrorMessage/VBox/Panel/VBoxContainer/Title
@onready var message_label: Label = $ErrorMessage/VBox/Panel/VBoxContainer/Message
@onready var exit_btn: Button = $ErrorMessage/VBox/ExitBtn

func _ready() -> void:
	content.minimum_size_changed.connect(_fit_panel)
	title_label.text = title
	if GameOrchestrator.connexion_error_message != "":
		message_label.text = GameOrchestrator.connexion_error_message
		GameOrchestrator.connexion_error_message = ""
	else:
		message_label.text = message
	exit_btn.text = exit_button_label

	background.color.a = 0
	error_container.modulate.a = 0
	error_container.scale = Vector2.ONE * 0.4

	show_message()


## The reason of a suspension is as long as the moderator made it.
func _fit_panel() -> void:
	panel.custom_minimum_size.y = maxf(150.0, content.get_combined_minimum_size().y + 2.0 * MARGIN)


func show_message(_title: String = "", _message: String = ""):
	if _title != "":
		title_label.text = _title
	if _message != "":
		message_label.text = _message

	show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var tw = create_tween()
	tw.parallel().tween_property(background, "color:a", 0.9, 0.5).set_trans(Tween.TRANS_CUBIC)
	tw.parallel().tween_property(error_container, "modulate:a", 1, 0.5).set_trans(Tween.TRANS_CUBIC)
	tw.parallel().tween_property(error_container, "scale", Vector2.ONE, 1).set_trans(Tween.TRANS_CUBIC)

func hide_message():
	var tw = create_tween()
	tw.parallel().tween_property(background, "color:a", 0, 0.5).set_trans(Tween.TRANS_CUBIC)
	tw.parallel().tween_property(error_container, "modulate:a", 0, 0.5).set_trans(Tween.TRANS_CUBIC)
	tw.parallel().tween_property(
		error_container, "scale", Vector2.ONE * 0.4, 1
	).set_trans(Tween.TRANS_CUBIC)
	await tw.finished
	hide()

func _on_exit_btn_pressed() -> void:
	exited.emit()
	# Same as the pause menu: leaving for the menu releases the session (socket + voice room +
	# agent). Done HERE, on the user's click, and never on the CONNEXION_ERROR transition itself --
	# that one is raised by the client from inside its own start_client() coroutine, so freeing the
	# agent there would destroy the object while its code is still running.
	NetworkOrchestrator.release_network_agent()
	GameOrchestrator.change_game_state(GameOrchestrator.GameStates.UNIVERSE_MENU)
