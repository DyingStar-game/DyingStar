class_name RadialMenu
extends Control

# Generic text-based radial (wheel) menu, reusable by any dev. Supports TWO levels of submenus:
# a top-level entry with a "submenu" array is a CATEGORY — hovering it deploys its children as an
# arc further out, and releasing on a child emits that child's data. A child may itself carry a
# "submenu": pushed further out past its arc, its own children deploy on a third arc.
# Usage:
#   var wheel := RadialMenu.new()
#   some_canvaslayer.add_child(wheel)
#   wheel.option_selected.connect(func(data): ...)
#   # hold a key, then open with a (possibly nested) list:
#   wheel.open([
#       { "text": "Rock", "submenu": [{ "text": "S", "data": "rock_s" }, { "text": "L", "data": "rock_l" }] },
#       { "text": "Box", "data": "box" },
#   ])
#   # on release:
#   wheel.confirm()
# An entry may also carry "swatch" (a Color: a disc of it is drawn above its text — a palette) and/or
# "icon" (a Texture2D drawn above its text, tinted with the swatch when both are given); text alone is
# drawn as before. With "icon_only": true an entry shows its icon alone, larger — its text still reads in
# the centre while it is hovered.
# Move the mouse toward a slice to highlight it; push further out over a category to reach its
# children. confirm() emits option_selected(data) for the highlighted leaf (or cancelled otherwise).
# On the gamepad a stick does the same: pushed part way it picks a slice, pushed all the way out over
# a category it reaches the children; let go, the last pick holds until the wheel is released.

signal option_selected(data)
signal cancelled

## Outer radius (px) of the main ring, around the screen center. Pointing past it reaches a category's
## submenu arc; labels sit halfway between inner_radius and this.
@export var radius: float = 305.0
## Radius (px) of the central dead zone: pointing inside it selects nothing (releasing there cancels).
@export var inner_radius: float = 110.0
## Label font size (px). Also scales the highlight discs and the thickness of the submenu band.
@export var font_size: int = 23
## Text shown in the center while nothing actionable is hovered (e.g. "Spawn", "Emote"). Empty = no center text.
@export var title: String = ""
## How far past `radius` the submenu arc sits, and the angular gap (rad) between its children.
@export var submenu_radius_gap: float = 110.0
## Angular gap (rad) between neighbouring submenu children on their arc. Higher = children spread wider.
@export var submenu_spread: float = 0.42

var _options: Array = []
var _selected: int = -1      # hovered top-level slice (-1 = none)
var _sub_selected: int = -1  # hovered submenu child of _selected (-1 = none)
var _sub2_selected: int = -1  # hovered grandchild, in the submenu of _sub_selected (-1 = none)
## A stick has steered this opening: the mouse no longer does (see _process).
var _steered: bool = false

## How far a stick must go to steer, and from how far it reaches past the ring into a submenu.
const STICK_STEER: float = 0.35
const STICK_OUTER: float = 0.85

func _ready() -> void:
	# Independent of the parent's transform so the wheel always sits in viewport space.
	top_level = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	set_process(false)

## Open the wheel with a list of { "text", "data" } and/or { "text", "submenu": [...] } entries.
## "text" may be a translation key: the wheel translates what it draws, so callers pass keys and
## never have to think about the language.
func open(options: Array) -> void:
	_options = options
	_selected = -1
	_sub_selected = -1
	_steered = false
	visible = true
	set_process(true)
	queue_redraw()

## Hide the wheel and drop what it was showing, so a closed wheel holds no selection that a stray
## confirm() could re-emit. open() repopulates everything.
func close() -> void:
	visible = false
	set_process(false)
	_options = []
	_selected = -1
	_sub_selected = -1
	_sub2_selected = -1

## Emit the highlighted LEAF option (or cancelled) and close.
func confirm() -> void:
	var opt: Dictionary = _current_option()
	if opt.has("data"):
		option_selected.emit(opt["data"])
	else:
		cancelled.emit()
	close()

## The option a release acts on: a hovered submenu child, else a hovered LEAF top entry. Empty
## dict when nothing actionable is hovered (center, or a category with no child picked → cancel).
func _current_option() -> Dictionary:
	if _selected < 0 or _selected >= _options.size():
		return {}
	var top: Dictionary = _options[_selected]
	var sub: Array = top.get("submenu", [])
	if sub.is_empty():
		return top  # leaf top-level entry (e.g. Dépôt / Camion)
	if _sub_selected >= 0 and _sub_selected < sub.size():
		var child: Dictionary = sub[_sub_selected]
		var sub2: Array = child.get("submenu", [])
		if sub2.is_empty():
			return child
		if _sub2_selected >= 0 and _sub2_selected < sub2.size():
			return sub2[_sub2_selected]
		return {}  # a sub-category with no grandchild picked
	return {}  # hovering a category but no child → nothing to spawn


## Clockwise-from-top angle of grandchild [param k] (of [param n]) of the hovered child: centred on that
## child's own direction, a little tighter than the second arc.
func _grandchild_angle(k: int, n: int) -> float:
	var sub: Array = _options[_selected].get("submenu", [])
	var base: float = _submenu_child_angle(_selected, _sub_selected, sub.size())
	return base + (float(k) - float(n - 1) / 2.0) * submenu_spread * 0.75

## Clockwise-from-top angle of submenu child `j` of category `top_i` (m children), centered on the
## category's own direction and spread by submenu_spread.
func _submenu_child_angle(top_i: int, j: int, m: int) -> float:
	var base := float(top_i) / _options.size() * TAU
	return base + (float(j) - float(m - 1) / 2.0) * submenu_spread

func _process(_delta: float) -> void:
	var center := get_viewport_rect().size / 2.0
	var v := get_local_mouse_position() - center
	var stick: Vector2 = _stick()
	if stick.length() >= STICK_STEER:
		_steered = true
		v = stick_pointer(stick, inner_radius, radius, submenu_radius_gap)
	elif _steered:
		return  # the stick let go: its last pick holds until the wheel is released
	var dist := v.length()
	if _options.is_empty() or dist < inner_radius:
		_selected = -1
		_sub_selected = -1
		_sub2_selected = -1
	elif dist <= radius:
		# In the main ring: pick the top-level slice by angle (0 at top, clockwise).
		var ang := wrapf(atan2(v.x, -v.y), 0.0, TAU)
		_selected = int(round(ang / TAU * _options.size())) % _options.size()
		_sub_selected = -1
		_sub2_selected = -1
	elif dist <= radius + submenu_radius_gap * 1.5 or not _child_has_submenu():
		# Pushed OUT past the ring: KEEP the engaged category (sticky) and pick among ITS children
		# only, so moving toward a child never re-selects a neighbouring top-level slice.
		var sub: Array = [] if _selected < 0 else _options[_selected].get("submenu", [])
		_sub_selected = _nearest_child(v, sub)
		_sub2_selected = -1
	else:
		# Further still, past a child that holds a submenu: keep that child (sticky), pick among ITS children.
		var grand: Array = _options[_selected]["submenu"][_sub_selected].get("submenu", [])
		var ang2 := wrapf(atan2(v.x, -v.y), 0.0, TAU)
		var best := -1
		var best_d := INF
		for k in grand.size():
			var d := absf(wrapf(ang2 - _grandchild_angle(k, grand.size()), -PI, PI))
			if d < best_d:
				best_d = d
				best = k
		_sub2_selected = best
	queue_redraw()

## The hovered child holds a submenu of its own (a third arc to reach).
func _child_has_submenu() -> bool:
	if _selected < 0 or _sub_selected < 0:
		return false
	var sub: Array = _options[_selected].get("submenu", [])
	return _sub_selected < sub.size() and not (sub[_sub_selected] as Dictionary).get("submenu", []).is_empty()


## The stronger of the two sticks, when the player is on the gamepad; ZERO otherwise. Read off the
## pads themselves: the move and look actions are also keys, and the keyboard does not steer a wheel.
func _stick() -> Vector2:
	if InputDevice.last != InputDevice.Kind.GAMEPAD:
		return Vector2.ZERO
	var left : Vector2 = InputDevice.pad_stick(JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y)
	var right : Vector2 = InputDevice.pad_stick(JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y)
	return left if left.length() >= right.length() else right


## Where a stick pushed by [param stick] points on the wheel, as the mouse would: part way, in the ring
## between [param inner] and [param ring]; all the way (past STICK_OUTER), out where a submenu's
## children stand ([param ring] + [param gap] / 2).
static func stick_pointer(stick: Vector2, inner: float, ring: float, gap: float) -> Vector2:
	var reach: float = (ring + gap * 0.5) if stick.length() >= STICK_OUTER else (inner + ring) * 0.5
	return stick.normalized() * reach


## Index of the submenu child of `_selected` nearest the mouse vector `v` (by angle), or -1.
func _nearest_child(v: Vector2, sub: Array) -> int:
	if sub.is_empty():
		return -1
	var ang := wrapf(atan2(v.x, -v.y), 0.0, TAU)
	var best := -1
	var best_d := INF
	for j in sub.size():
		var d := absf(wrapf(ang - _submenu_child_angle(_selected, j, sub.size()), -PI, PI))
		if d < best_d:
			best_d = d
			best = j
	return best

func _draw() -> void:
	if _options.is_empty():
		return
	var center := get_viewport_rect().size / 2.0
	var font := get_theme_default_font()
	# Dim circular backdrop.
	draw_circle(center, radius + 16.0, Color(0.0, 0.0, 0.0, 0.55))
	draw_circle(center, inner_radius, Color(0.0, 0.0, 0.0, 0.5))
	var n := _options.size()
	for i in n:
		var a := float(i) / n * TAU - PI / 2.0
		var pos := center + Vector2(cos(a), sin(a)) * ((radius + inner_radius) / 2.0)
		var is_category: bool = not _options[i].get("submenu", []).is_empty()
		var text: String = tr(str(_options[i].get("text", "")))
		if is_category:
			text += " ▸"  # marks an entry that opens a submenu
		var col := Color(1, 1, 1)
		# Highlight the top slice unless we've reached one of its children.
		if i == _selected and _sub_selected < 0:
			col = Color(1.0, 0.85, 0.2)
			draw_circle(pos, font_size * 1.7, Color(1, 1, 1, 0.18))
		_draw_entry(font, pos, _options[i], text, col)
	# Submenu arc for the selected category, over a gray background band.
	if _selected >= 0:
		var sub: Array = _options[_selected].get("submenu", [])
		if not sub.is_empty():
			var m := sub.size()
			var sub_r := radius + submenu_radius_gap
			var a0 := _submenu_child_angle(_selected, 0, m) - PI / 2.0 - submenu_spread * 0.6
			var a1 := _submenu_child_angle(_selected, m - 1, m) - PI / 2.0 + submenu_spread * 0.6
			draw_arc(center, sub_r, a0, a1, 48, Color(0.0, 0.0, 0.0, 0.55), font_size * 2.8, true)
			for j in m:
				var da := _submenu_child_angle(_selected, j, m) - PI / 2.0
				var pos := center + Vector2(cos(da), sin(da)) * sub_r
				var col := Color(1, 1, 1)
				if j == _sub_selected:
					col = Color(1.0, 0.85, 0.2)
					draw_circle(pos, font_size * 1.6, Color(1, 1, 1, 0.2))
				var child_text: String = tr(str(sub[j].get("text", "")))
				if not (sub[j] as Dictionary).get("submenu", []).is_empty():
					child_text += " ▸"
				_draw_entry(font, pos, sub[j], child_text, col)
			# The third arc: the hovered child's own children.
			if _child_has_submenu():
				var grand: Array = sub[_sub_selected]["submenu"]
				var gn := grand.size()
				var r3 := radius + submenu_radius_gap * 2.0
				var b0 := _grandchild_angle(0, gn) - PI / 2.0 - submenu_spread * 0.5
				var b1 := _grandchild_angle(gn - 1, gn) - PI / 2.0 + submenu_spread * 0.5
				draw_arc(center, r3, b0, b1, 48, Color(0.0, 0.0, 0.0, 0.6), font_size * 2.8, true)
				for k in gn:
					var ga := _grandchild_angle(k, gn) - PI / 2.0
					var gpos := center + Vector2(cos(ga), sin(ga)) * r3
					var gcol := Color(1, 1, 1)
					if k == _sub2_selected:
						gcol = Color(1.0, 0.85, 0.2)
						draw_circle(gpos, font_size * 1.6, Color(1, 1, 1, 0.2))
					_draw_entry(font, gpos, grand[k], tr(str(grand[k].get("text", ""))), gcol)
	# Title / current selection in the center.
	var cur: Dictionary = _current_option()
	var center_text: String = title
	if not cur.is_empty():
		center_text = tr(str(cur.get("text", title)))
	elif _selected >= 0:
		center_text = tr(str(_options[_selected].get("text", "")))
	if center_text != "":
		_draw_label(font, center, center_text, Color(1, 1, 1))

## An entry at [param pos]: its swatch or icon above, when it has one, and its text — under them then.
func _draw_entry(font: Font, pos: Vector2, entry: Dictionary, text: String, col: Color) -> void:
	var swatch: Variant = entry.get("swatch")
	var icon: Variant = entry.get("icon")
	if not (swatch is Color) and not (icon is Texture2D):
		_draw_label(font, pos, text, col)
		return
	var icon_only: bool = icon is Texture2D and entry.get("icon_only", false) == true
	var mark_r: float = font_size * (1.0 if icon_only else 0.62)
	var mark_at: Vector2 = pos if icon_only else pos - Vector2(0.0, font_size * 0.55)
	var hovered: bool = col != Color(1, 1, 1)
	if icon is Texture2D:
		# An icon, tinted with the entry's colour when it has one (a function and its beam's colour).
		var side: float = mark_r * 2.4
		var tint: Color = (swatch as Color) if swatch is Color else col
		if hovered:
			draw_circle(mark_at, side * 0.62, Color(1, 1, 1, 0.16))
		draw_texture_rect(icon, Rect2(mark_at - Vector2(side, side) * 0.5, Vector2(side, side)), false,
				tint.lightened(0.25) if hovered else tint)
	elif swatch is Color:
		draw_circle(mark_at, mark_r + 2.0, Color(0, 0, 0, 0.6))
		draw_circle(mark_at, mark_r, swatch)
		if hovered:
			draw_arc(mark_at, mark_r + 3.0, 0.0, TAU, 32, col, 2.0, true)
	if icon_only:
		return
	_draw_label(font, pos + Vector2(0.0, font_size * 0.75), text, col)


func _draw_label(font: Font, pos: Vector2, text: String, col: Color) -> void:
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	font.draw_string(get_canvas_item(), pos - Vector2(ts.x / 2.0, -font_size / 3.0),
		text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)
