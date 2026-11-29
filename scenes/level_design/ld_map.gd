class_name LdMap
extends CanvasLayer
## CLIENT: the map of the level designers' sandbox — the 5 km block seen from above. Every plan in its
## colour (its footprint, as the server publishes it, and its name), everyone in the block (their name),
## and us, an arrow pointing where we look. The wheel zooms around the cursor; a click jumps there
## (ld_goto: onto the top of what stands there, or the floor), and closes the map. B or Esc closes it.
##
## It owns the pointer and the keyboard while open (PlayerClient asks LdClient.modal_open).

const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
## Over the HUD and the overlay panels, under the pause menu.
const LAYER := 6
## Grid lines every this many metres; labels on every other one.
const GRID_STEP_M := 250.0
const ZOOM_MIN := 1.0
const ZOOM_MAX := 24.0
const BG := Color(0.05, 0.06, 0.08, 0.94)

var _player: Node3D = null
var _camera: Camera3D = null
var _send: Callable
var _canvas: Control
var _zoom: float = 1.0
## The block-local point (x, z) at the middle of the map.
var _centre: Vector2 = Vector2.ZERO


func setup(player: Node3D, camera: Camera3D, send: Callable) -> LdMap:
	_player = player
	_camera = camera
	_send = send
	return self


func _ready() -> void:
	layer = LAYER
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_map)
	_canvas.gui_input.connect(_on_input)
	add_child(_canvas)
	visible = false


func is_open() -> bool:
	return visible


## Open on our own position, or close.
func toggle() -> void:
	if visible:
		close()
		return
	var sandbox: LdSandbox = LdSandbox.of(_player)
	if sandbox == null:
		return
	var me: Vector3 = sandbox.to_local(_player.global_position)
	_centre = Vector2(me.x, me.z) if _zoom > 1.0 else Vector2.ZERO
	visible = true
	_canvas.queue_redraw()


func close() -> void:
	visible = false


func _process(_delta: float) -> void:
	if visible:
		if LdSandbox.of(_player) == null:
			close()
			return
		_canvas.queue_redraw()  # the others move, and so do we


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo \
			and ((event as InputEventKey).keycode == KEY_ESCAPE or InputCombo.pressed(event, "ld_map")):
		close()
		get_viewport().set_input_as_handled()


func _on_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				var before: Vector2 = to_block(mb.position)
				_zoom = clampf(_zoom * (1.25 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 0.8), ZOOM_MIN, ZOOM_MAX)
				_centre += before - to_block(mb.position)  # the point under the cursor stays under it
				_clamp_centre()
			MOUSE_BUTTON_LEFT:
				var at: Vector2 = to_block(mb.position)
				if absf(at.x) <= LdSandbox.HALF_SIZE_M and absf(at.y) <= LdSandbox.HALF_SIZE_M:
					_send.call({"action": "ld_goto", "x": at.x, "z": at.y})
					close()
		_canvas.accept_event()
		_canvas.queue_redraw()


# ── Map <-> block ────────────────────────────────────────────────────────────────────────────────

## The map's square on screen.
func _square() -> Rect2:
	var view: Vector2 = _canvas.size
	var side: float = minf(view.x, view.y) * 0.82
	return Rect2((view - Vector2(side, side)) * 0.5, Vector2(side, side))


## Metres of the block per screen pixel.
func _metres_per_px() -> float:
	return (LdSandbox.HALF_SIZE_M * 2.0) / (_square().size.x * _zoom)


## A block-local (x, z) as a screen point.
func to_screen(block: Vector2) -> Vector2:
	return _square().get_center() + (block - _centre) / _metres_per_px()


## A screen point as a block-local (x, z).
func to_block(screen: Vector2) -> Vector2:
	return _centre + (screen - _square().get_center()) * _metres_per_px()


func _clamp_centre() -> void:
	var room: float = LdSandbox.HALF_SIZE_M * (1.0 - 1.0 / _zoom)
	_centre = Vector2(clampf(_centre.x, -room, room), clampf(_centre.y, -room, room))


# ── Drawing ──────────────────────────────────────────────────────────────────────────────────────

func _draw_map() -> void:
	var sandbox: LdSandbox = LdSandbox.of(_player)
	if sandbox == null:
		return
	var sq: Rect2 = _square()
	var frame := StyleBoxFlat.new()
	frame.bg_color = BG
	frame.set_corner_radius_all(14)
	frame.border_width_top = 2
	frame.border_color = SettingsStyle.ACTIVE_COLOR
	frame.shadow_color = Color(0, 0, 0, 0.5)
	frame.shadow_size = 16
	_canvas.draw_style_box(frame, sq.grow(14))
	_canvas.draw_set_transform(Vector2.ZERO)
	_draw_grid(sq)
	for child in sandbox.get_children():
		if child is LdPlan:
			_draw_plan(child as LdPlan, sq)
	var me_name: String = str(_player.name)
	for v in sandbox.visitors:
		if v is Dictionary and str(v.get("name", "")) != me_name:
			var at: Vector2 = to_screen(Vector2(float(v.get("x", 0.0)), float(v.get("z", 0.0))))
			if sq.has_point(at):
				_canvas.draw_circle(at, 6.0, Color(0.4, 0.85, 1.0))
				_text(at + Vector2(9, 5), str(v["name"]), 13, Color(0.75, 0.92, 1.0))
	_draw_me(sandbox, sq)
	_draw_hover(sandbox, sq)
	_text(sq.position + Vector2(0, -22), tr("%%LD_MAP_TITLE"), 16, SettingsStyle.ACTIVE_COLOR)
	_text(Vector2(sq.position.x, sq.end.y + 30), tr("%%LD_MAP_KEYS"), 13, Color(0.75, 0.78, 0.84))


func _draw_grid(sq: Rect2) -> void:
	var half: float = LdSandbox.HALF_SIZE_M
	var lines: int = int(half * 2.0 / GRID_STEP_M)
	for i in lines + 1:
		var m: float = -half + i * GRID_STEP_M
		var strong: bool = is_zero_approx(m)
		var colour := Color(1, 1, 1, 0.22 if strong else 0.07)
		var a: Vector2 = to_screen(Vector2(m, -half))
		var b: Vector2 = to_screen(Vector2(m, half))
		var c: Vector2 = to_screen(Vector2(-half, m))
		var d: Vector2 = to_screen(Vector2(half, m))
		_line_clipped(a, b, sq, colour)
		_line_clipped(c, d, sq, colour)
	# The block's edge.
	var corners: Array[Vector2] = [to_screen(Vector2(-half, -half)), to_screen(Vector2(half, -half)),
			to_screen(Vector2(half, half)), to_screen(Vector2(-half, half))]
	for i in 4:
		_line_clipped(corners[i], corners[(i + 1) % 4], sq, Color(1, 1, 1, 0.35))


func _draw_plan(plan: LdPlan, sq: Rect2) -> void:
	var colour: Color = LdPalette.colour(plan.tint)
	var origin := Vector2(plan.position.x, plan.position.z)
	if plan.area.has("x0"):
		var a: Vector2 = to_screen(origin + Vector2(float(plan.area["x0"]), float(plan.area["z0"])))
		var b: Vector2 = to_screen(origin + Vector2(float(plan.area["x1"]), float(plan.area["z1"])))
		var rect := Rect2(a, b - a).abs().intersection(sq)
		if rect.has_area():
			_canvas.draw_rect(rect, Color(colour, 0.28 if plan.shown else 0.08))
			_canvas.draw_rect(rect, Color(colour, 0.9 if plan.shown else 0.3), false, 1.5)
	var at: Vector2 = to_screen(origin)
	if sq.has_point(at):
		_canvas.draw_circle(at, 3.0, colour)
		_text(at + Vector2(6, -6), plan.label, 13, colour.lightened(0.25))


func _draw_me(sandbox: LdSandbox, sq: Rect2) -> void:
	var me: Vector3 = sandbox.to_local(_player.global_position)
	var at: Vector2 = to_screen(Vector2(me.x, me.z))
	if not sq.has_point(at):
		return
	var look: Vector3 = sandbox.global_basis.inverse() * -_camera.global_basis.z
	var dir := Vector2(look.x, look.z).normalized() if Vector2(look.x, look.z).length() > 0.01 else Vector2.UP
	var side := Vector2(-dir.y, dir.x)
	var tip: Vector2 = at + dir * 14.0
	_canvas.draw_colored_polygon(PackedVector2Array([tip, at - dir * 7.0 + side * 8.0, at - dir * 3.0,
			at - dir * 7.0 - side * 8.0]), Color(0.35, 1.0, 0.45))


func _draw_hover(sandbox: LdSandbox, sq: Rect2) -> void:
	var mouse: Vector2 = _canvas.get_local_mouse_position()
	if not sq.has_point(mouse):
		return
	var at: Vector2 = to_block(mouse)
	var under: String = ""
	for child in sandbox.get_children():
		if child is LdPlan and (child as LdPlan).area.has("x0"):
			var p := child as LdPlan
			var r := Rect2(Vector2(p.position.x + float(p.area["x0"]), p.position.z + float(p.area["z0"])),
					Vector2(float(p.area["x1"]) - float(p.area["x0"]), float(p.area["z1"]) - float(p.area["z0"])))
			if r.has_point(at):
				under = "   ·   " + p.label
	_text(mouse + Vector2(14, 22), "%s ; %s%s" % [LdFormat.metres(at.x), LdFormat.metres(at.y), under], 13, Color.WHITE)


func _line_clipped(a: Vector2, b: Vector2, sq: Rect2, colour: Color) -> void:
	var lo: Vector2 = sq.position
	var hi: Vector2 = sq.end
	if (a.x < lo.x and b.x < lo.x) or (a.x > hi.x and b.x > hi.x) or (a.y < lo.y and b.y < lo.y) or (a.y > hi.y and b.y > hi.y):
		return
	_canvas.draw_line(a.clamp(lo, hi), b.clamp(lo, hi), colour, 1.0)


func _text(at: Vector2, text: String, size: int, colour: Color) -> void:
	_canvas.draw_string_outline(FONT, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 4, Color(0, 0, 0, 0.8))
	_canvas.draw_string(FONT, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, colour)
