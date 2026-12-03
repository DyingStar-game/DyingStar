class_name LoadingSplash
extends RefCounted
## The game's loading splash (the "Loading" node GameOrchestrator keeps on the root, a CanvasLayer at
## layer 100): shown, told what it is loading, and given a progress bar under its text. One place for
## it, used by the menu stage ("Loading…") and by entering the universe ("Loading the Universe…",
## then "Spawning…"). The bar only moves forward. Under the bar, the step being waited for
## (status()); in the bottom-right corner a ring going round (ProgressRing); along the bottom, tips
## (LoadingTips). Its parts are built once, the first time they are asked for.

const BAR_NAME : StringName = &"ProgressBar"
const STATUS_NAME : StringName = &"Status"
const RING_NAME : StringName = &"Ring"
const TIPS_NAME : StringName = &"Tips"
## The ring in the corner: its size, its line and its margin from the screen's edges (px).
const RING_PX := 56.0
const RING_WIDTH_PX := 6.0
const CORNER_MARGIN_PX := 32.0
## The tips' band: its height above the bottom edge and its side margins (px).
const TIPS_BOTTOM_PX := 40.0
const TIPS_HEIGHT_PX := 70.0
const TIPS_SIDE_PX := 160.0
const STATUS_FONT := 20
const STATUS_COLOUR := Color(1.0, 1.0, 1.0, 0.7)


static func show(tree: SceneTree, text_key: String) -> void:
	var screen : CanvasLayer = _screen(tree)
	if screen == null:
		return
	screen.visible = true
	say(tree, text_key)
	status(tree, "")
	var bar : ProgressBar = _bar(screen)
	if bar != null:
		bar.value = 0.0
	_ring(screen)
	_tips(screen)


static func hide(tree: SceneTree) -> void:
	var screen : CanvasLayer = _screen(tree)
	if screen != null:
		screen.visible = false


## True while the splash covers the screen.
static func is_up(tree: SceneTree) -> bool:
	var screen : CanvasLayer = _screen(tree)
	return screen != null and screen.visible


static func say(tree: SceneTree, text_key: String) -> void:
	var label : Label = _label(_screen(tree))
	if label != null:
		label.text = text_key


## The step being waited for, under the bar ([param text_key], a translation key; "" for none), its
## [param detail] ("412 / 1550", "37 %") in the key's %s.
static func status(tree: SceneTree, text_key: String, detail: String = "") -> void:
	var line : Label = _status(_screen(tree))
	if line != null:
		line.text = status_text(text_key, detail)


## [param text_key] translated, its %s filled with [param detail]; without a detail, the text up to its %s
## ("Building the ground… %s pieces" -> "Building the ground…"). Pure but for the translation.
static func status_text(text_key: String, detail: String = "") -> String:
	return fill(TranslationServer.translate(text_key) if text_key != "" else "", detail)


## [param text] with its %s filled by [param detail], or cut before it when there is no detail. Pure.
static func fill(text: String, detail: String) -> String:
	var at: int = text.find("%s")
	if at < 0:
		return text
	return (text % detail).strip_edges() if detail != "" else text.substr(0, at).strip_edges()


## 0..1, never backwards: loading may re-evaluate its estimate, the bar must not flicker back.
static func progress(tree: SceneTree, value: float) -> void:
	var bar : ProgressBar = _bar(_screen(tree))
	if bar != null:
		bar.value = maxf(bar.value, clampf(value, 0.0, 1.0))


static func _screen(tree: SceneTree) -> CanvasLayer:
	var loading : Node = tree.root.get_node_or_null("Loading")
	return loading.get_node_or_null("LoadingScreen") as CanvasLayer if loading != null else null


static func _label(screen: CanvasLayer) -> Label:
	return screen.find_child("Label", true, false) as Label if screen != null else null


## The part named [param part] beside the label, made by [param make] (a Callable returning the Control) the
## first time; null without a splash.
static func _part(screen: CanvasLayer, part: StringName, make: Callable) -> Control:
	var label : Label = _label(screen)
	if label == null:
		return null
	var found : Control = label.get_parent().get_node_or_null(NodePath(part)) as Control
	if found != null:
		return found
	found = make.call(label)
	found.name = part
	label.get_parent().add_child(found)
	return found


## Under the text: a thin amber bar over a faint track.
static func _bar(screen: CanvasLayer) -> ProgressBar:
	return _part(screen, BAR_NAME, func(label: Label) -> Control:
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.max_value = 1.0
		bar.step = 0.0
		bar.anchor_left = 0.35
		bar.anchor_right = 0.65
		bar.anchor_top = label.anchor_bottom
		bar.anchor_bottom = label.anchor_bottom
		bar.offset_top = label.offset_bottom + 8.0
		bar.offset_bottom = label.offset_bottom + 14.0
		var fill := StyleBoxFlat.new()
		fill.bg_color = SettingsStyle.ACTIVE_COLOR
		var track := StyleBoxFlat.new()
		track.bg_color = Color(1.0, 1.0, 1.0, 0.15)
		bar.add_theme_stylebox_override("fill", fill)
		bar.add_theme_stylebox_override("background", track)
		return bar) as ProgressBar


## Under the bar: the step being waited for, smaller and dimmer than the text.
static func _status(screen: CanvasLayer) -> Label:
	return _part(screen, STATUS_NAME, func(label: Label) -> Control:
		var line := Label.new()
		line.anchor_left = 0.0
		line.anchor_right = 1.0
		line.anchor_top = label.anchor_bottom
		line.anchor_bottom = label.anchor_bottom
		line.offset_top = label.offset_bottom + 22.0
		line.offset_bottom = label.offset_bottom + 52.0
		line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_theme_font_size_override("font_size", STATUS_FONT)
		line.add_theme_color_override("font_color", STATUS_COLOUR)
		return line) as Label


## In the bottom-right corner: a ring going round, the dispensers' (ProgressRing) without a figure.
static func _ring(screen: CanvasLayer) -> ProgressRing:
	return _part(screen, RING_NAME, func(_label: Label) -> Control:
		var ring := ProgressRing.new()
		ring.spinning = true
		ring.show_seconds = false
		ring.colour = SettingsStyle.ACTIVE_COLOR
		ring.width = RING_WIDTH_PX
		ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ring.anchor_left = 1.0
		ring.anchor_right = 1.0
		ring.anchor_top = 1.0
		ring.anchor_bottom = 1.0
		ring.offset_left = -CORNER_MARGIN_PX - RING_PX
		ring.offset_right = -CORNER_MARGIN_PX
		ring.offset_top = -CORNER_MARGIN_PX - RING_PX
		ring.offset_bottom = -CORNER_MARGIN_PX
		return ring) as ProgressRing


## Along the bottom, clear of the ring: the tips (LoadingTips).
static func _tips(screen: CanvasLayer) -> LoadingTips:
	return _part(screen, TIPS_NAME, func(_label: Label) -> Control:
		var tips := LoadingTips.new()
		tips.anchor_left = 0.0
		tips.anchor_right = 1.0
		tips.anchor_top = 1.0
		tips.anchor_bottom = 1.0
		tips.offset_left = TIPS_SIDE_PX
		tips.offset_right = -TIPS_SIDE_PX
		tips.offset_top = -TIPS_BOTTOM_PX - TIPS_HEIGHT_PX
		tips.offset_bottom = -TIPS_BOTTOM_PX
		return tips) as LoadingTips
