class_name LdLibrary
extends CanvasLayer
## CLIENT: the level designers' LIBRARY — a panel across the top of the screen, a grid of pictures as in an
## asset browser (Tab, or the wheel's
## Library slice): a search field that narrows the list as it is typed, three filters (all, the game's
## objects, the decors) and a card per entry, its picture drawn from the model itself. A click on a game
## object spawns it in front of us, alive (spawn_prop, the server decides the rest); a click on a decor
## takes it in hand, to put down with the zapette (LdTool.set_decor). Enter takes the first card, Esc
## (or Tab again) closes. While open it owns the pointer and the keyboard (LdClient.prompt_open).
## A card can also be DRAGGED into the world, as in an asset browser: out of the panel the panel steps
## aside, the ghost follows the pointer on the floor or a face, and letting go puts the decor there (a game
## object, placed by the server, lands in front of us).
##
## The pictures are rendered one per frame in a hidden SubViewport from the scenes' MESHES only — read
## off their SceneState, never instanced — so no script of a game object ever runs to draw its card.

const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
const LAYER := 6
## The side of a card's picture (px).
const CARD_PX := 128
## How many rows of cards are seen at once (more scroll).
const ROWS := 2
const MARGIN_PX := 24.0

## The filters, in order: everything, the game's objects, then each family of decors (LdDecor.CATEGORIES).
const ALL := "all"
const GAME := "game"
const FILTER_KEYS: Dictionary = {
	ALL: "%%LD_LIBRARY_ALL", GAME: "%%LD_LIBRARY_GAME", "props": "%%LD_LIBRARY_PROPS",
	"furniture": "%%LD_LIBRARY_FURNITURE", "buildings": "%%LD_LIBRARY_BUILDINGS", "vehicles": "%%LD_LIBRARY_VEHICLES",
	"characters": "%%LD_LIBRARY_CHARACTERS",
}

## The pictures already drawn, by scene path: shared by every library opened in this run.
static var _thumbs: Dictionary = {}

var _send: Callable
var _take_decor: Callable
var _panel: PanelContainer
var _search: LineEdit
var _filters: HBoxContainer
var _cards: HFlowContainer
var _empty: Label
var _filter: String = ALL
var _shown: Array = []
var _queue: Array[String] = []
var _studio: SubViewport
var _studio_root: Node3D
var _studio_camera: Camera3D
var _rendering: bool = false
var _aim_at: Callable
var _drop: Callable
## The card held by the mouse button ({} = none), where the press was, and whether it left the panel.
var _held: Dictionary = {}
var _held_from := Vector2.ZERO
var _dragging: bool = false
## How far (px) the pointer moves before a press on a card becomes a drag.
const DRAG_PX := 10.0


## [param send] sends a request; [param take_decor] takes a decor key in hand; [param aim_at] makes the
## zapette aim through a screen point (px) while a card is dragged; [param drop] puts the decor down there.
func setup(send: Callable, take_decor: Callable, aim_at: Callable, drop: Callable) -> LdLibrary:
	_send = send
	_take_decor = take_decor
	_aim_at = aim_at
	_drop = drop
	return self


func _ready() -> void:
	layer = LAYER
	_build()
	_panel.visible = false


func is_open() -> bool:
	return _panel != null and _panel.visible


func toggle() -> void:
	if is_open():
		close()
	else:
		open()


func open() -> void:
	_panel.visible = true
	_panel.modulate.a = 1.0
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_search.text = ""
	_refresh()
	_search.grab_focus.call_deferred()


func close() -> void:
	_panel.visible = false
	get_viewport().gui_release_focus()


func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if not _held.is_empty() and (event is InputEventMouseMotion or event is InputEventMouseButton):
		_drag_event(event)
		return
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key: int = (event as InputEventKey).keycode
	if key == KEY_ESCAPE or InputCombo.pressed(event, "ld_library"):
		close()
		get_viewport().set_input_as_handled()
	elif key == KEY_ENTER or key == KEY_KP_ENTER:
		if not _shown.is_empty():
			_pick(_shown[0])
		get_viewport().set_input_as_handled()


# ── The entries ──────────────────────────────────────────────────────────────────────────────────

## Every entry: {key, name (localisation key or text), scene, game (true = a game object)}. The game's
## objects are the dev spawn wheel's PROPS (an entry that stands for an action is not one); then the
## decors. Pure, for the tests.
static func entries() -> Array:
	var out: Array = []
	for key: String in SpawnCatalog.ENTRIES:
		var e: Dictionary = SpawnCatalog.ENTRIES[key]
		if e.has("action") or not e.has("scene"):
			continue
		out.append({"key": key, "name": _game_name(key), "scene": str(e["scene"]), "game": true,
				"category": GAME})
	for key: String in LdDecor.ENTRIES:
		var d: Dictionary = LdDecor.ENTRIES[key]
		out.append({"key": key, "name": str(d["name"]), "scene": str(d["scene"]), "game": false,
				"category": LdDecor.category_of(key)})
	return out


## A game object's name: its wheel category before its label when the label alone says little ("S", "M").
static func _game_name(key: String) -> String:
	var label: String = TranslationServer.translate(str(SpawnCatalog.ENTRIES[key]["label"]))
	for item: Dictionary in SpawnCatalog.WHEEL:
		if (item.get("keys", []) as Array).has(key):
			return "%s %s" % [TranslationServer.translate(str(item["text"])), label]
	return label


## The entries that [param filter] and the typed [param text] keep, the best matches first: a name that
## starts with the text, then one with a word that does, then one that holds it anywhere. Case and
## accents do not count. Pure, for the tests.
static func matching(all: Array, filter: String, text: String) -> Array:
	var wanted: String = folded(text.strip_edges())
	var ranked: Array = [[], [], []]
	for e: Dictionary in all:
		if filter != ALL and e.get("category", "") != filter:
			continue
		var name: String = folded(TranslationServer.translate(str(e["name"])))
		if wanted == "" or name.begins_with(wanted):
			ranked[0].append(e)
		elif (" " + name).contains(" " + wanted):
			ranked[1].append(e)
		elif name.contains(wanted) or str(e["key"]).contains(wanted):
			ranked[2].append(e)
	return ranked[0] + ranked[1] + ranked[2]


## [param text] lower-cased, its accents dropped: "Échelle" and "echelle" are the same search.
static func folded(text: String) -> String:
	var out := text.to_lower()
	for pair: Array in [["éèêë", "e"], ["àâä", "a"], ["îï", "i"], ["ôö", "o"], ["ùûü", "u"], ["ç", "c"]]:
		for c in (pair[0] as String):
			out = out.replace(c, pair[1])
	return out


## The pointer moved or the button was let go while a card is held.
func _drag_event(event: InputEvent) -> void:
	var at: Vector2 = (event as InputEventMouse).position
	if event is InputEventMouseMotion:
		if not _dragging and at.distance_to(_held_from) > DRAG_PX and not _panel.get_global_rect().has_point(at):
			_dragging = true
			_panel.modulate.a = 0.0  # step aside: the world is where it goes
			_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
			if not _held["game"]:
				_take_decor.call(_held["key"])
		if _dragging and not _held["game"]:
			_aim_at.call(at)
	elif not (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var held: Dictionary = _held
		var dragged: bool = _dragging
		_held = {}
		_dragging = false
		_panel.modulate.a = 1.0
		if dragged:
			get_viewport().set_input_as_handled()
			if held["game"]:
				_send.call({"action": "spawn_prop", "key": held["key"]})
			else:
				_drop.call()
			close()


func _pick(e: Dictionary) -> void:
	if e["game"]:
		_send.call({"action": "spawn_prop", "key": e["key"]})
	else:
		_take_decor.call(e["key"])
	close()


# ── Drawing ──────────────────────────────────────────────────────────────────────────────────────

func _refresh() -> void:
	for i in _filters.get_child_count():
		var chip: Button = _filters.get_child(i)
		chip.button_pressed = FILTER_KEYS.keys()[i] == _filter
	for child in _cards.get_children():
		child.queue_free()
	_shown = matching(entries(), _filter, _search.text)
	_empty.visible = _shown.is_empty()
	for e: Dictionary in _shown:
		_cards.add_child(_card(e, e == _shown[0] and _search.text != ""))


func _card(e: Dictionary, first: bool) -> Control:
	var button := Button.new()
	button.custom_minimum_size = Vector2(CARD_PX + 16, CARD_PX + 40)
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tr(str(e["name"]))
	for state in ["normal", "hover", "pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(0.16, 0.17, 0.2) if state == "normal" else Color(0.24, 0.26, 0.3)
		box.set_corner_radius_all(8)
		box.set_border_width_all(2 if first or state == "hover" else 0)
		box.border_color = SettingsStyle.ACTIVE_COLOR if first else Color(1, 1, 1, 0.35)
		button.add_theme_stylebox_override(state, box)
	button.pressed.connect(_pick.bind(e))
	button.button_down.connect(func() -> void:
		_held = e
		_held_from = get_viewport().get_mouse_position()
		_dragging = false)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 6)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(column)
	var picture := TextureRect.new()
	picture.custom_minimum_size = Vector2(CARD_PX, CARD_PX)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scene: String = str(e["scene"])
	if _thumbs.has(scene):
		picture.texture = _thumbs[scene]
	else:
		picture.texture = LdIcons.of("library")
		picture.set_meta(&"scene", scene)
		if not _queue.has(scene):
			_queue.append(scene)
	column.add_child(picture)
	var name := Label.new()
	name.text = tr(str(e["name"]))
	name.add_theme_font_override("font", FONT)
	name.add_theme_font_size_override("font_size", 12)
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.custom_minimum_size = Vector2(CARD_PX, 0)
	name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not e["game"]:
		name.add_theme_color_override("font_color", Color(0.75, 0.82, 0.9))
	column.add_child(name)
	return button


func _process(_delta: float) -> void:
	if is_open() and not _rendering and not _queue.is_empty():
		_render(_queue.pop_front())


## Draw the picture of [param scene] and put it on every card waiting for it.
func _render(scene: String) -> void:
	_rendering = true
	var packed := load(scene) as PackedScene
	var model := Node3D.new()
	if packed != null:
		LdDecor.inert_copy(packed, model, Transform3D.IDENTITY, 0)
	_studio_root.add_child(model)
	var box: AABB = _bounds_of(model)
	if box.size == Vector3.ZERO:
		box = AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
	var centre: Vector3 = box.get_center()
	var reach: float = box.size.length() * 0.5
	var dir := Vector3(1.0, 0.7, 1.2).normalized()
	_studio_camera.size = reach * 2.1
	_studio_camera.look_at_from_position(centre + dir * (reach * 4.0 + 1.0), centre)
	_studio_camera.far = reach * 10.0 + 10.0
	_studio.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var image: Image = _studio.get_texture().get_image()
	var texture := ImageTexture.create_from_image(image)
	_thumbs[scene] = texture
	model.queue_free()
	for card in _cards.get_children():
		var picture: TextureRect = card.get_child(0).get_child(0) as TextureRect
		if picture != null and picture.get_meta(&"scene", "") == scene:
			picture.texture = texture
			picture.remove_meta(&"scene")
	_rendering = false


static func _bounds_of(root: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for child in root.get_children():
		var mesh := child as MeshInstance3D
		if mesh == null:
			continue
		var part: AABB = mesh.transform * mesh.get_aabb()
		box = part if first else box.merge(part)
		first = false
	return box


func _build() -> void:
	_panel = PanelContainer.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_panel.offset_left = MARGIN_PX
	_panel.offset_right = -MARGIN_PX
	_panel.offset_top = MARGIN_PX
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.08, 0.1, 0.94)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(12)
	style.border_width_bottom = 3
	style.border_color = SettingsStyle.ACTIVE_COLOR
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	column.add_child(top)
	var title := LdPanel.caption(tr("%%LD_PANEL_LIBRARY"), 15, SettingsStyle.ACTIVE_COLOR)
	title.uppercase = true
	top.add_child(title)
	_search = LineEdit.new()
	_search.placeholder_text = tr("%%LD_LIBRARY_SEARCH")
	_search.custom_minimum_size = Vector2(260, 0)
	_search.add_theme_font_override("font", FONT)
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _refresh())
	top.add_child(_search)
	_filters = HBoxContainer.new()
	_filters.add_theme_constant_override("separation", 4)
	for f: String in FILTER_KEYS:
		var chip := LdPanel.chip(tr(FILTER_KEYS[f]), f == _filter)
		chip.toggle_mode = true
		chip.pressed.connect(func() -> void:
			_filter = f
			_refresh())
		_filters.add_child(chip)
	top.add_child(_filters)
	var hint := LdPanel.caption(tr("%%LD_LIBRARY_KEYS"), 12, Color(0.72, 0.76, 0.82, 0.8))
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(hint)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, (CARD_PX + 48) * ROWS + 8)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_cards = HFlowContainer.new()
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards.add_theme_constant_override("h_separation", 10)
	_cards.add_theme_constant_override("v_separation", 10)
	scroll.add_child(_cards)
	_empty = LdPanel.caption(tr("%%LD_LIBRARY_NONE"), 13)
	column.add_child(_empty)
	# The hidden studio the pictures are drawn in: its own world, a soft key light, an orthographic view.
	_studio = SubViewport.new()
	_studio.own_world_3d = true
	_studio.transparent_bg = true
	_studio.size = Vector2i(CARD_PX * 2, CARD_PX * 2)
	_studio.msaa_3d = Viewport.MSAA_4X
	_studio.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_studio)
	_studio_root = Node3D.new()
	_studio.add_child(_studio_root)
	_studio_camera = Camera3D.new()
	_studio_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_studio.add_child(_studio_camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	_studio.add_child(sun)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color(0.55, 0.58, 0.64)
	environment.environment.background_mode = Environment.BG_CLEAR_COLOR
	_studio.add_child(environment)
