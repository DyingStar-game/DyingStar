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
##
## The PREFABS (LdPrefab), every level designer's, have a category of their own, filed in folders: a path
## of crumbs over the cards to go back up, a card per sub-folder, then the prefabs. A folder is made,
## renamed or deleted (when empty) from the bar; a prefab card dropped on a folder (or a crumb) is filed
## there. A prefab is taken in hand like a decor, by a click or by dragging it into the world.

const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
const LAYER := 6
## The side of a card's picture (px).
const CARD_PX := 128
## How many rows of cards are seen at once (more scroll).
const ROWS := 2
const MARGIN_PX := 24.0

## The filters, in order: everything, the prefabs, the game's objects, then each family of decors
## (LdDecor.CATEGORIES), then every model of the game as files (LdCatalog), browsed folder by folder.
const ALL := "all"
const PREFABS := "prefabs"
const GAME := "game"
const FILTER_KEYS: Dictionary = {
	ALL: "%%LD_LIBRARY_ALL", PREFABS: "%%LD_LIBRARY_PREFABS", GAME: "%%LD_LIBRARY_GAME", "props": "%%LD_LIBRARY_PROPS",
	"furniture": "%%LD_LIBRARY_FURNITURE", "buildings": "%%LD_LIBRARY_BUILDINGS", "vehicles": "%%LD_LIBRARY_VEHICLES",
	"characters": "%%LD_LIBRARY_CHARACTERS", LdCatalog.CATEGORY: "%%LD_LIBRARY_FILES",
}

## The file formats a model comes from (its scene's extension), filtered apart from the families; a prefab
## and a folder have none. Each card shows its own in a corner.
const FORMAT_KEYS: Dictionary = {
	ALL: "%%LD_LIBRARY_FORMAT_ANY", "tscn": "%%LD_LIBRARY_FORMAT_TSCN", "glb": "%%LD_LIBRARY_FORMAT_GLB",
}
const FORMAT_COLOURS: Dictionary = {"tscn": Color(0.5, 0.74, 1.0), "glb": Color(1.0, 0.64, 0.32)}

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
var _format: String = ALL
var _formats: HBoxContainer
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
## How often (s) the prefabs are looked at again while their category is open (a colleague files one).
const PREFAB_POLL_S := 0.5
## The prefab library's folder opened ("" = its top): kept while the library closes and opens again.
var folder: String = ""
## The files' folder opened (res:// relative, "" = the top): kept while the library closes and opens again.
var files_folder: String = ""
var _library: Callable
var _take_prefab: Callable
var _ask: Callable
## The prefabs' bar (crumbs, folder buttons), shown in their category.
var _prefab_bar: HBoxContainer
## Where a prefab card can be dropped to be filed: [{control, path}].
var _drop_targets: Array = []
## Prefab pictures waiting to be drawn: picture key -> the prefab.
var _prefab_of: Dictionary = {}
var _prefab_signature: String = ""
var _prefab_poll: float = 0.0


## [param send] sends a request; [param take_decor] takes a decor key in hand; [param aim_at] makes the
## zapette aim through a screen point (px) while a card is dragged; [param drop] puts what is in hand down
## there; [param library] lists the prefab library (LdClient.prefab_library); [param take_prefab] takes a
## prefab in hand; [param ask] asks for a text (title key, starting text, what to do with the answer).
func setup(send: Callable, take_decor: Callable, aim_at: Callable, drop: Callable, library: Callable = Callable(),
		take_prefab: Callable = Callable(), ask: Callable = Callable()) -> LdLibrary:
	_send = send
	_take_decor = take_decor
	_aim_at = aim_at
	_drop = drop
	_library = library
	_take_prefab = take_prefab
	_ask = ask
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


## Every model of LdCatalog as an entry, under its file name, in the "files" family. [param unnamed_only]
## leaves out the files a named decor already shows (LdDecor.ENTRIES), for "All", where the files come
## after the named decors. Pure, for the tests.
static func file_entries(unnamed_only: bool = false) -> Array:
	var named: Dictionary = {}
	if unnamed_only:
		for key: String in LdDecor.ENTRIES:
			named[str(LdDecor.ENTRIES[key]["scene"])] = true
	var out: Array = []
	for path in LdCatalog.files():
		if not named.has(path):
			out.append({"key": path, "name": LdCatalog.name_of(path), "scene": path, "game": false,
					"category": LdCatalog.CATEGORY})
	return out


## A game object's name: its wheel category before its label when the label alone says little ("S", "M").
static func _game_name(key: String) -> String:
	var label: String = TranslationServer.translate(str(SpawnCatalog.ENTRIES[key]["label"]))
	for item: Dictionary in SpawnCatalog.WHEEL:
		if (item.get("keys", []) as Array).has(key):
			return "%s %s" % [TranslationServer.translate(str(item["text"])), label]
	return label


## The library's prefabs as entries (the folders' markers left out): their own name, their folder, and a
## picture key of their own.
func prefab_entries() -> Array:
	var out: Array = []
	if not _library.is_valid():
		return out
	for p: LdPrefab in _library.call():
		if not p.is_folder():
			out.append(_prefab_entry(p))
	return out


func _prefab_entry(p: LdPrefab) -> Dictionary:
	var key := "prefab:%s:%d" % [p.uuid, p.items.size()]
	_prefab_of[key] = p
	return {"key": p.uuid, "name": LdPrefab.leaf_of(p.label), "scene": key, "game": false, "category": PREFABS,
			"prefab": p, "folder": LdPrefab.folder_of(p.label)}


## The entries that [param filter], [param format] and the typed [param text] keep, the best matches
## first: a name that starts with the text, then one with a word that does, then one that holds it
## anywhere. Case and accents do not count. Pure, for the tests.
static func matching(all: Array, filter: String, text: String, format: String = ALL) -> Array:
	var wanted: String = folded(text.strip_edges())
	var ranked: Array = [[], [], []]
	for e: Dictionary in all:
		if filter != ALL and e.get("category", "") != filter:
			continue
		if format != ALL and format_of(str(e["scene"])) != format:
			continue
		var name: String = folded(TranslationServer.translate(str(e["name"])))
		if wanted == "" or name.begins_with(wanted):
			ranked[0].append(e)
		elif (" " + name).contains(" " + wanted):
			ranked[1].append(e)
		elif name.contains(wanted) or str(e["key"]).contains(wanted):
			ranked[2].append(e)
	return ranked[0] + ranked[1] + ranked[2]


## The format of the model at [param scene]: its extension ("tscn", "glb"; a .gltf counts as a glb), or ""
## for what is no file (a prefab's picture key, a folder).
static func format_of(scene: String) -> String:
	if not scene.begins_with("res://"):
		return ""
	var ext: String = scene.get_extension().to_lower()
	return "glb" if ext == "gltf" else ext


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
				_take(_held)
		if _dragging and not _held["game"]:
			_aim_at.call(at)
	elif not (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var held: Dictionary = _held
		var dragged: bool = _dragging
		_held = {}
		_dragging = false
		_panel.modulate.a = 1.0
		if not dragged and held.has("prefab") and at.distance_to(_held_from) > DRAG_PX:
			# Let go inside the panel: on a folder (or a crumb), the prefab is filed there.
			for target: Dictionary in _drop_targets:
				var control: Control = target["control"]
				if is_instance_valid(control) and control.get_global_rect().has_point(at):
					_send.call({"action": "ld_prefab_move", "prefab": held["key"], "folder": target["path"]})
					get_viewport().set_input_as_handled()
					break
			return
		if dragged:
			get_viewport().set_input_as_handled()
			if held["game"]:
				_send.call({"action": "spawn_prop", "key": held["key"]})
			else:
				_drop.call()
			close()


func _pick(e: Dictionary) -> void:
	if e.has("folder_path"):
		if e["category"] == LdCatalog.CATEGORY:
			files_folder = str(e["folder_path"])
		else:
			folder = str(e["folder_path"])  # a folder card: open it
		_refresh()
		return
	if e["game"]:
		_send.call({"action": "spawn_prop", "key": e["key"]})
	else:
		_take(e)
	close()


## Take entry [param e] in hand: a prefab or a decor.
func _take(e: Dictionary) -> void:
	if e.has("prefab"):
		if _take_prefab.is_valid() and is_instance_valid(e["prefab"]):
			_take_prefab.call(e["prefab"])
	else:
		_take_decor.call(e["key"])


# ── Drawing ──────────────────────────────────────────────────────────────────────────────────────

func _refresh() -> void:
	for i in _filters.get_child_count():
		var chip: Button = _filters.get_child(i)
		chip.button_pressed = FILTER_KEYS.keys()[i] == _filter
	for i in _formats.get_child_count():
		var chip: Button = _formats.get_child(i)
		chip.button_pressed = FORMAT_KEYS.keys()[i] == _format
	for child in _cards.get_children():
		child.queue_free()
	_drop_targets.clear()
	_prefab_signature = _prefabs_signature()
	var searching: bool = _search.text.strip_edges() != ""
	var browsing: bool = _filter == PREFABS and not searching and _format == ALL
	var files: bool = _filter == LdCatalog.CATEGORY
	_prefab_bar.visible = _filter == PREFABS or (files and not searching)
	if _filter == PREFABS:
		_fill_prefab_bar()
	elif files and not searching:
		_fill_files_bar()
	if browsing:
		_shown = _folder_view()
	elif files and not searching:
		_shown = _files_view()
	elif files:
		_shown = matching(file_entries(), _filter, _search.text, _format)
	elif _filter == ALL:
		_shown = matching(entries() + prefab_entries() + file_entries(true), _filter, _search.text, _format)
	else:
		_shown = matching(entries() + prefab_entries(), _filter, _search.text, _format)
	_empty.visible = _shown.is_empty()
	for e: Dictionary in _shown:
		var card: Control = _card(e, e == _shown[0] and searching)
		_cards.add_child(card)
		if e.has("folder_path") and not files:
			_drop_targets.append({"control": card, "path": e["folder_path"]})


## What the opened files' folder holds: a card per sub-folder, then its models (of the chosen format).
func _files_view() -> Array:
	var view: Dictionary = LdCatalog.listing(LdCatalog.files(), files_folder)
	if view["folders"].is_empty() and view["files"].is_empty() and files_folder != "":
		files_folder = ""  # gone from the list meanwhile: back to the top
		view = LdCatalog.listing(LdCatalog.files(), files_folder)
	var out: Array = []
	for name: String in view["folders"]:
		out.append({"key": "folder:" + name, "name": name, "scene": "", "game": false, "category": LdCatalog.CATEGORY,
				"folder_path": files_folder + "/" + name if files_folder != "" else name})
	for path: String in view["files"]:
		if _format == ALL or format_of(path) == _format:
			out.append({"key": path, "name": LdCatalog.name_of(path), "scene": path, "game": false,
					"category": LdCatalog.CATEGORY})
	return out


## The bar over the files: the crumbs of the opened folder.
func _fill_files_bar() -> void:
	for child in _prefab_bar.get_children():
		child.queue_free()
	var crumbs: Array = [["", tr("%%LD_LIBRARY_FILES")]]
	var path := ""
	for part in files_folder.split("/", false):
		path = part if path == "" else path + "/" + part
		crumbs.append([path, part])
	for i in crumbs.size():
		var to: String = crumbs[i][0]
		var crumb := LdPanel.chip(str(crumbs[i][1]), to == files_folder, SettingsStyle.ACTIVE_COLOR,
				"plan_open" if i == 0 else "")
		crumb.pressed.connect(func() -> void:
			files_folder = to
			_refresh())
		_prefab_bar.add_child(crumb)
		if i < crumbs.size() - 1:
			_prefab_bar.add_child(LdPanel.caption("›", 14))


## What the opened folder holds: a card per sub-folder, then its prefabs.
func _folder_view() -> Array:
	var library: Array = _library.call() if _library.is_valid() else []
	var labels: Array = library.map(func(p: LdPrefab) -> Dictionary: return {"label": p.label, "items": p.items.size()})
	var view: Dictionary = LdPrefab.listing(labels, folder)
	if view["folders"].is_empty() and view["prefabs"].is_empty() and folder != "" \
			and not labels.any(func(l: Dictionary) -> bool: return LdPrefab.is_under(str(l["label"]), folder)):
		folder = LdPrefab.folder_of(folder)  # deleted meanwhile: up one
		view = LdPrefab.listing(labels, folder)
	var out: Array = []
	for name: String in view["folders"]:
		out.append({"key": "folder:" + name, "name": name, "scene": "", "game": false, "category": PREFABS,
				"folder_path": LdPrefab.join(folder, name)})
	for i: int in view["prefabs"]:
		out.append(_prefab_entry(library[i]))
	return out


## The bar over the prefabs: the crumbs of the opened folder (each one a place to drop a prefab), then a
## new folder, and renaming or deleting the opened one.
func _fill_prefab_bar() -> void:
	for child in _prefab_bar.get_children():
		child.queue_free()
	var crumbs: Array = [["", tr("%%LD_LIBRARY_PREFABS")]]
	var path := ""
	for part in folder.split(LdPrefab.SEP, false):
		path = LdPrefab.join(path, part)
		crumbs.append([path, part])
	for i in crumbs.size():
		var to: String = crumbs[i][0]
		var crumb := LdPanel.chip(str(crumbs[i][1]), to == folder, SettingsStyle.ACTIVE_COLOR,
				"plan_open" if i == 0 else "")
		crumb.pressed.connect(func() -> void:
			folder = to
			_refresh())
		_prefab_bar.add_child(crumb)
		_drop_targets.append({"control": crumb, "path": to})
		if i < crumbs.size() - 1:
			_prefab_bar.add_child(LdPanel.caption("›", 14))
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prefab_bar.add_child(gap)
	var make := LdPanel.chip(tr("%%LD_FOLDER_NEW"), false, SettingsStyle.ACTIVE_COLOR, "plan_new")
	make.pressed.connect(func() -> void:
		_ask_then("%%LD_PROMPT_FOLDER", "", func(text: String) -> void:
			var made: String = LdPrefab.clean_path(LdPrefab.join(folder, text))
			if made != "":
				_send.call({"action": "ld_prefab_folder", "path": made})
				folder = made))
	_prefab_bar.add_child(make)
	var rename := LdPanel.chip(tr("%%LD_FOLDER_RENAME"), false, SettingsStyle.ACTIVE_COLOR, "plan_rename")
	rename.disabled = folder == ""
	rename.pressed.connect(func() -> void:
		_ask_then("%%LD_PROMPT_RENAME_FOLDER", LdPrefab.leaf_of(folder), func(text: String) -> void:
			var to: String = LdPrefab.clean_path(LdPrefab.join(LdPrefab.folder_of(folder), text))
			if to != "" and to != folder:
				_send.call({"action": "ld_prefab_folder_rename", "path": folder, "to": to})
				folder = to))
	_prefab_bar.add_child(rename)
	var delete := LdPanel.chip(tr("%%LD_FOLDER_DELETE"), false, SettingsStyle.ALERT_COLOR, "plan_delete")
	delete.disabled = folder == ""
	delete.tooltip_text = tr("%%LD_FOLDER_DELETE_TIP")
	delete.pressed.connect(func() -> void:
		_send.call({"action": "ld_prefab_folder_delete", "path": folder})
		folder = LdPrefab.folder_of(folder)
		_refresh())
	_prefab_bar.add_child(delete)


## Ask for a text over the game, the library stepping aside meanwhile; [param then] gets the answer, and
## the library comes back.
func _ask_then(title_key: String, initial: String, then: Callable) -> void:
	if not _ask.is_valid():
		return
	close()
	_ask.call(title_key, initial, func(text: String) -> void:
		then.call(text)
		open())


## What the prefab library holds now, to tell when a colleague changed it.
func _prefabs_signature() -> String:
	var out := ""
	if _library.is_valid():
		for p: LdPrefab in _library.call():
			out += "%s=%s:%d;" % [p.uuid, p.label, p.items.size()]
	return out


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
	if not e.has("folder_path"):  # a folder is opened, never carried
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
	if e.has("folder_path"):
		picture.texture = LdIcons.of("folder")
		picture.modulate = SettingsStyle.ACTIVE_COLOR
	elif _thumbs.has(scene):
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
	var format: String = format_of(scene)
	if format != "" and not e.has("folder_path"):
		button.add_child(_format_badge(format))
	return button


## The small tag in a card's top right corner that says which file its model is.
func _format_badge(format: String) -> Control:
	var badge := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.05, 0.06, 0.08, 0.85)
	box.set_corner_radius_all(4)
	box.content_margin_left = 4
	box.content_margin_right = 4
	badge.add_theme_stylebox_override("panel", box)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	badge.position = Vector2(-6, 6)
	var label := LdPanel.caption("." + format, 10, FORMAT_COLOURS.get(format, Color(0.8, 0.8, 0.8)))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(label)
	return badge


func _process(delta: float) -> void:
	if is_open() and not _rendering and not _queue.is_empty():
		_render(_queue.pop_front())
	if is_open() and _filter == PREFABS and _held.is_empty():
		_prefab_poll += delta
		if _prefab_poll >= PREFAB_POLL_S:
			_prefab_poll = 0.0
			if _prefabs_signature() != _prefab_signature:
				_refresh()


## Draw the picture of [param scene] and put it on every card waiting for it.
func _render(scene: String) -> void:
	_rendering = true
	var model := Node3D.new()
	if scene.begins_with("prefab:"):
		var prefab: LdPrefab = _prefab_of.get(scene) as LdPrefab
		if is_instance_valid(prefab):
			prefab_model(prefab.items, model)
	else:
		var packed := load(scene) as PackedScene
		if packed != null:
			LdDecor.inert_copy(packed, model, Transform3D.IDENTITY, 0)
	_studio_root.add_child(model)
	var box: AABB = LdDecor._merged_aabb(model, Transform3D.IDENTITY)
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


## A prefab's items as plain shapes under [param root], in their colours (the percements left out), for
## its picture. Returns how many were drawn.
static func prefab_model(items: Array, root: Node3D) -> int:
	var count := 0
	for item: Dictionary in LdPrefab.placed(items, Vector3.ZERO, 0.0):
		var f: Dictionary = item["fields"]
		if LdRules.flag(f.get("cut", false)):
			continue
		var holder := Node3D.new()
		holder.position = item["pos"]
		holder.rotation = LdRules.rotation_of(LdRules.volume_fields(f))
		root.add_child(holder)
		var kind: String = str(f.get("kind", ""))
		var size: Vector3 = f.get("size", Vector3.ONE)
		var parts: Array[Dictionary] = LdItems.parts(kind, size, f.get("item", {})) if kind != "" \
				else LdShapes.parts(str(f.get("shape", LdShapes.BOX)), size, int(f.get("steps", 0)), f)
		var material := StandardMaterial3D.new()
		var tint: int = int(f.get("tint", 0))
		material.albedo_color = Color(0.82, 0.84, 0.88) if tint == 0 else LdPalette.colour(tint)
		LdGeometry.add_meshes(holder, parts, material, Callable(), false)
		count += 1
	return count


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
	_formats = HBoxContainer.new()
	_formats.add_theme_constant_override("separation", 4)
	for f: String in FORMAT_KEYS:
		var chip := LdPanel.chip(tr(FORMAT_KEYS[f]), f == _format, FORMAT_COLOURS.get(f, SettingsStyle.ACTIVE_COLOR))
		chip.toggle_mode = true
		chip.pressed.connect(func() -> void:
			_format = f
			_refresh())
		_formats.add_child(chip)
	top.add_child(_formats)
	var hint := LdPanel.caption(tr("%%LD_LIBRARY_KEYS"), 12, Color(0.72, 0.76, 0.82, 0.8))
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(hint)
	_prefab_bar = HBoxContainer.new()
	_prefab_bar.add_theme_constant_override("separation", 6)
	_prefab_bar.visible = false
	column.add_child(_prefab_bar)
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
