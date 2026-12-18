@tool
extends RefCounted

## The TurnTable's mouse and keys on its 3D view: drag to orbit, right- or middle-drag to slide, wheel to zoom,
## F to frame the whole asset again, 1 / 3 / 7 for front / right / top and 5 for the three-quarter view (the
## numpad's usual views, top row too). Stateless: everything it needs is in the event and on the stage.

## Radians turned per pixel dragged.
const ORBIT_SPEED := 0.008
## Zoom factor per wheel notch.
const ZOOM_STEP := 0.88
## Written over the view.
const HINT := "Drag: orbit  |  Right/middle-drag: move  |  Wheel: zoom  |  F: frame  |  1 3 7 5: front, right, top, 3/4"

const VIEW_KEYS := {
	KEY_1: &"front", KEY_KP_1: &"front",
	KEY_3: &"right", KEY_KP_3: &"right",
	KEY_7: &"top", KEY_KP_7: &"top",
	KEY_5: &"three_quarter", KEY_KP_5: &"three_quarter",
}


## Apply [param event] to [param stage]; [param view_height] is the view's height in pixels. True when the
## event was the camera's.
static func handle(stage: Node, event: InputEvent, view_height: float) -> bool:
	var motion := event as InputEventMouseMotion
	if motion != null:
		if motion.button_mask & MOUSE_BUTTON_MASK_LEFT:
			stage.orbit(motion.relative * ORBIT_SPEED)
			return true
		if motion.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			stage.pan(motion.relative / maxf(view_height, 1.0))
			return true
		return false
	var button := event as InputEventMouseButton
	if button != null and button.pressed:
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			stage.zoom(ZOOM_STEP)
			return true
		if button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			stage.zoom(1.0 / ZOOM_STEP)
			return true
		return false
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and not key.ctrl_pressed and not key.alt_pressed:
		if key.keycode == KEY_F:
			stage.frame()
			return true
		if VIEW_KEYS.has(key.keycode):
			stage.look_from(VIEW_KEYS[key.keycode])
			return true
	return false
