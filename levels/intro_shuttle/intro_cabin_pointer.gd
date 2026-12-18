extends Node
## The crosshair in the intro's cabin, as the player's in the game (PlayerClient._point_screen): the nearest
## screen the look meets within SCREEN_REACH_M is hovered, "perforate" presses it, the wheel scrolls its
## lists; a ration in the dispenser's hatch (IntroDispenser) is taken with "action". A dot in the middle of
## the picture, amber on a screen. Played on this machine only, like the rest of the intro.

const PromptsScript := preload("res://levels/intro_shuttle/intro_prompts.gd")
const DispenserScript := preload("res://levels/intro_shuttle/intro_dispenser.gd")

## How far the crosshair reaches a screen (m, the player's SCREEN_REACH_M) and a ration in the hatch, and how
## close to the look a ration must be (cosine of the angle off it).
const SCREEN_REACH_M := 1.5
const TAKE_REACH_M := 2.0
const TAKE_FACING := 0.96
## The dot: its size (px), its colour off and on a screen.
const DOT_PX := 4.0
const DOT_COLOUR := Color(1.0, 1.0, 1.0, 0.7)
const DOT_ON_SCREEN := Color(1.0, 0.86, 0.55, 0.95)

## The eye the crosshair looks from (the passenger's camera).
var camera: Camera3D = null
## The dispenser whose hatch is watched (IntroDispenser), or null.
var dispenser: Node3D = null
## Whether the crosshair is live: the player on their feet, in control.
var active: Callable = func() -> bool: return false

var _dot: ColorRect = null
var _pointed_gui: Node3D = null
var _pointed_at: Vector3 = Vector3.ZERO


func _init() -> void:
	name = "CabinPointer"


## The dot, in the middle of [param layer].
func add_dot(layer: CanvasLayer) -> void:
	_dot = ColorRect.new()
	_dot.set_anchors_preset(Control.PRESET_CENTER)
	_dot.offset_left = -DOT_PX * 0.5
	_dot.offset_top = -DOT_PX * 0.5
	_dot.offset_right = DOT_PX * 0.5
	_dot.offset_bottom = DOT_PX * 0.5
	_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dot.visible = false
	layer.add_child(_dot)


## What the crosshair offers now ("" for nothing): a ration to take, a screen to use.
func prompt() -> String:
	var ration: Node3D = _pointed_ration()
	if ration != null:
		return PromptsScript.keyed(&"action", "%%HUD_TAKE_NAMED") % tr(str(ration.get_meta(DispenserScript.META_DISPLAY_NAME, "")))
	if is_instance_valid(_pointed_gui):
		return PromptsScript.keyed(&"perforate", "%%INTRO_USE_SCREEN")
	return ""


func _process(_delta: float) -> void:
	var live: bool = camera != null and bool(active.call())
	var gui: Node3D = null
	var point: Variant = null
	if live:
		var eye: Vector3 = camera.global_position
		var ray: Vector3 = -camera.global_basis.z
		var nearest: float = INF
		for candidate: Node in get_tree().get_nodes_in_group(ScreenTarget.GROUP):
			var screen_gui := candidate as Node3D
			if screen_gui == null or screen_gui.global_position.distance_to(eye) > SCREEN_REACH_M + 2.0:
				continue
			var at: Variant = screen_gui.hit(eye, ray, SCREEN_REACH_M)
			if at != null and eye.distance_to(at) < nearest and ScreenTarget.owner_of(screen_gui) != null:
				nearest = eye.distance_to(at)
				gui = screen_gui
				point = at
	if is_instance_valid(_pointed_gui) and _pointed_gui != gui:
		_pointed_gui.pointer_left()
	_pointed_gui = gui
	if gui != null:
		_pointed_at = point
		gui.pointer_at(_pointed_at)
	if _dot != null:
		_dot.visible = live
		_dot.color = DOT_ON_SCREEN if gui != null else DOT_COLOUR


func _unhandled_input(event: InputEvent) -> void:
	if camera == null or not bool(active.call()):
		return
	if is_instance_valid(_pointed_gui) and _use_screen(event):
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("action"):
		var ration: Node3D = _pointed_ration()
		if ration != null:
			dispenser.take_ration(ration)
			get_viewport().set_input_as_handled()


## [param event] on the screen under the crosshair: "perforate" presses and lets go, the wheel scrolls its
## lists. True when the screen took it.
func _use_screen(event: InputEvent) -> bool:
	if event.is_action(&"perforate") and not event.is_echo():
		_pointed_gui.click_at(_pointed_at, event.is_pressed())
		return true
	var button := event as InputEventMouseButton
	if button != null and button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_pointed_gui.push_at(button, _pointed_at)
		return true
	return false


## The ration in the dispenser's hatch the passenger looks at, within reach (null for none).
func _pointed_ration() -> Node3D:
	if dispenser == null or camera == null or not bool(active.call()):
		return null
	var eye: Vector3 = camera.global_position
	var look: Vector3 = -camera.global_basis.z
	for ration: Node3D in dispenser.rations():
		var to: Vector3 = ration.global_position - eye
		if to.length() < TAKE_REACH_M and look.dot(to.normalized()) > TAKE_FACING:
			return ration
	return null
