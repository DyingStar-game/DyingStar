@tool
extends VBoxContainer

## The TurnTable's left column: the models and 3D scenes of the asset library, to go from one to the next
## without going back to the library. Not a second library: the list is the library's own (its catalogue
## entries, handed in by a provider), only filtered by a search here.
##
## A click shows the asset on the turntable; a double click opens it in the editor (as the library does); a right
## click offers to copy its name or path; Ctrl+C copies the name of the selected one.

const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")

## An asset was picked in the list.
signal asset_chosen(path: String)

## Width of the column, pixels at 100 % editor scale.
const WIDTH := 230
## The right-click menu's entries.
enum Action { OPEN, COPY_NAME, COPY_PATH, SHOW_IN_FILES }

## Returns the library's model and scene entries (Array of catalogue dictionaries).
var provider: Callable

var _entries: Array = []
var _shown: Array = []
var _current := ""
var _search: LineEdit
var _kind: OptionButton
var _list: ItemList
var _count: Label
var _menu: PopupMenu
## The catalogue entry the right-click menu was opened on.
var _menu_entry: Dictionary = {}


func _init() -> void:
	name = "Browser"
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	custom_minimum_size.x = WIDTH * scale
	var title := Label.new()
	title.text = "Library"
	add_child(title)
	# The same kinds, names and icons as the library's categories.
	_kind = OptionButton.new()
	_kind.add_item("Models and scenes")
	_kind.set_item_metadata(0, Catalog.ALL)
	for category: Array in Catalog.CATEGORIES:
		if category[0] in [Catalog.MODEL, Catalog.SCENE]:
			_kind.add_icon_item(_icon(category[2]), category[1])
			_kind.set_item_metadata(_kind.item_count - 1, category[0])
	_kind.tooltip_text = "Show models (.glb…), scenes (.tscn) or both."
	_kind.item_selected.connect(func(_index: int) -> void: _refresh())
	add_child(_kind)
	_search = LineEdit.new()
	_search.placeholder_text = "Search models"
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_text: String) -> void: _refresh())
	add_child(_search)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_selected)
	_list.item_activated.connect(func(index: int) -> void: open_in_editor(_shown[index]))
	_list.item_clicked.connect(_on_clicked)
	_list.gui_input.connect(_on_list_input)
	add_child(_list)
	_menu = PopupMenu.new()
	_menu.add_item("Open in the editor", Action.OPEN)
	_menu.add_item("Copy name", Action.COPY_NAME)
	_menu.add_item("Copy path", Action.COPY_PATH)
	_menu.add_item("Show in FileSystem", Action.SHOW_IN_FILES)
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	_count = Label.new()
	_count.modulate.a = 0.7
	add_child(_count)
	visibility_changed.connect(reload)
	if Engine.is_editor_hint():
		# A model written while the TurnTable is open (Blender's "Open in the TurnTable") joins the list at once.
		EditorInterface.get_resource_filesystem().filesystem_changed.connect(reload)


## Read the list again from the library.
func reload() -> void:
	if not is_visible_in_tree() or not provider.is_valid():
		return
	_entries = provider.call()
	_refresh()


## Mark [param path] as the asset on show.
func set_current(path: String) -> void:
	_current = path
	_select_current()


func _refresh() -> void:
	_shown = Catalog.filter(_entries, _kind.get_item_metadata(_kind.selected), "", _search.text)
	_list.clear()
	for entry: Dictionary in _shown:
		# The file name with its extension: two entries of the same name (a .glb and its .tscn) tell apart.
		var index := _list.add_item(String(entry["path"]).get_file(), _category_icon(entry["category"]))
		_list.set_item_tooltip(index, entry["path"])
	_count.text = "%d of %d" % [_shown.size(), _entries.size()]
	_select_current()


func _select_current() -> void:
	_list.deselect_all()
	for index in _shown.size():
		if _shown[index]["path"] == _current:
			_list.select(index)
			_list.ensure_current_is_visible()
			return


func _category_icon(category: StringName) -> Texture2D:
	for entry: Array in Catalog.CATEGORIES:
		if entry[0] == category:
			return _icon(entry[2])
	return null


static func _icon(icon_name: StringName) -> Texture2D:
	if not Engine.is_editor_hint():
		return null
	var theme := EditorInterface.get_editor_theme()
	return theme.get_icon(icon_name, &"EditorIcons") if theme != null and theme.has_icon(icon_name, &"EditorIcons") else null


func _on_selected(index: int) -> void:
	var path: String = _shown[index]["path"]
	if path != _current:
		asset_chosen.emit(path)


## Open the catalogue [param entry] in the editor as the library does: a scene or a model in its own tab,
## anything else in the inspector.
static func open_in_editor(entry: Dictionary) -> void:
	if not Engine.is_editor_hint():
		return
	if entry["type"] == "PackedScene":
		EditorInterface.open_scene_from_path(entry["path"])
	else:
		EditorInterface.edit_resource(load(entry["path"]))


func _on_clicked(index: int, at_position: Vector2, mouse_button: int) -> void:
	if mouse_button != MOUSE_BUTTON_RIGHT:
		return
	_menu_entry = _shown[index]
	_menu.position = Vector2i(_list.get_screen_position() + at_position)
	_menu.reset_size()
	_menu.popup()


func _on_menu(id: int) -> void:
	var path: String = _menu_entry.get("path", "")
	match id:
		Action.OPEN:
			open_in_editor(_menu_entry)
		Action.COPY_NAME:
			DisplayServer.clipboard_set(path.get_file())
		Action.COPY_PATH:
			DisplayServer.clipboard_set(path)
		Action.SHOW_IN_FILES:
			if Engine.is_editor_hint():
				EditorInterface.select_file(path)


func _on_list_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_copy", false, true) or not _list.is_anything_selected():
		return
	DisplayServer.clipboard_set(String(_shown[_list.get_selected_items()[0]]["path"]).get_file())
	_list.accept_event()
