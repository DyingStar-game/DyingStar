@tool
extends VBoxContainer

## The TurnTable's left column: the models and 3D scenes of the asset library, to go from one to the next
## without going back to the library. Not a second library: the list is the library's own (its catalogue
## entries, handed in by a provider), only filtered by a search here.
##
## A click shows the asset on the turntable; a double click opens it in the editor (as the library does); a right
## click offers to open it in Blender, to copy its name, its path on the disk or its res:// path; Ctrl+C copies the
## name of the selected one.

const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")
const Blender := preload("res://addons/dyingstar/turntable/blender_source.gd")

## An asset was picked in the list.
signal asset_chosen(path: String)
## Something to tell the user (what "Open in Blender" did).
signal message(text: String)

## Width of the column, pixels at 100 % editor scale.
const WIDTH := 230
## The right-click menu's entries.
enum Action { OPEN, OPEN_IN_BLENDER, COPY_NAME, COPY_PATH, COPY_RES_PATH, SHOW_IN_FILES }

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
## Asks where Blender is, the first time a model has to be imported by it.
var _blender_dialog: EditorFileDialog
## The asset to open in Blender once its executable is picked.
var _blender_pending := ""


func _init() -> void:
	name = "Browser"
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	custom_minimum_size.x = WIDTH * scale
	var title := Label.new()
	title.text = "Library"
	add_child(title)
	# The same kinds, names and icons as the library's categories.
	_kind = OptionButton.new()
	_kind.add_item("Models, scenes, materials")
	_kind.set_item_metadata(0, Catalog.ALL)
	for category: Array in Catalog.CATEGORIES:
		if category[0] in [Catalog.MODEL, Catalog.SCENE, Catalog.MATERIAL]:
			_kind.add_icon_item(_icon(category[2]), category[1])
			_kind.set_item_metadata(_kind.item_count - 1, category[0])
	_kind.tooltip_text = "Show models (.glb…), scenes (.tscn), materials (shown on the preview bust) or all."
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
	_menu.add_item("Open in Blender", Action.OPEN_IN_BLENDER)
	_menu.set_item_tooltip(_menu.get_item_index(Action.OPEN_IN_BLENDER),
			"Its .blend source in assets_blender/, or the model imported in an empty scene when it has none.")
	_menu.add_item("Copy name", Action.COPY_NAME)
	_menu.add_item("Copy path", Action.COPY_PATH)
	_menu.set_item_tooltip(_menu.get_item_index(Action.COPY_PATH), "The file's path on the disk.")
	_menu.add_item("Copy res:// path", Action.COPY_RES_PATH)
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
	_menu.set_item_disabled(_menu.get_item_index(Action.OPEN_IN_BLENDER),
			not Blender.can_open(String(_menu_entry["path"])))
	_menu.position = Vector2i(_list.get_screen_position() + at_position)
	_menu.reset_size()
	_menu.popup()


func _on_menu(id: int) -> void:
	var path: String = _menu_entry.get("path", "")
	match id:
		Action.OPEN:
			open_in_editor(_menu_entry)
		Action.OPEN_IN_BLENDER:
			open_in_blender(path)
		Action.COPY_NAME:
			DisplayServer.clipboard_set(path.get_file())
		Action.COPY_PATH:
			DisplayServer.clipboard_set(Blender.disk_path(path))
		Action.COPY_RES_PATH:
			DisplayServer.clipboard_set(path)
		Action.SHOW_IN_FILES:
			if Engine.is_editor_hint():
				EditorInterface.select_file(path)


## Open [param path] in Blender; when that needs Blender's executable and the editor has none, ask for it
## first (saved in Editor Settings > FileSystem > Import > Blender > Blender Path), then open.
func open_in_blender(path: String) -> void:
	if not Engine.is_editor_hint() or not Blender.needs_executable(path):
		_tell(Blender.launch(path))
		return
	if _blender_dialog == null:
		_blender_dialog = EditorFileDialog.new()
		_blender_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_blender_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
		_blender_dialog.title = "Where is Blender? Pick its program (blender.exe), kept in Editor Settings"
		if OS.get_name() == "Windows":
			_blender_dialog.add_filter("*.exe", "Programs")
		_blender_dialog.file_selected.connect(_on_blender_picked)
		add_child(_blender_dialog)
	_blender_pending = path
	_blender_dialog.popup_file_dialog()


func _on_blender_picked(file: String) -> void:
	EditorInterface.get_editor_settings().set_setting(Blender.BLENDER_PATH_SETTING, file)
	_tell(Blender.launch(_blender_pending))


## Say what "Open in Blender" did ([param said]: Blender.launch's answer): on the status line, and as an editor
## notification (bottom right), since Blender takes a few seconds to show; a failure as a warning.
func _tell(said: Dictionary) -> void:
	message.emit(said["text"])
	if Engine.is_editor_hint():
		EditorInterface.get_editor_toaster().push_toast(said["text"],
				EditorToaster.SEVERITY_INFO if said["ok"] else EditorToaster.SEVERITY_WARNING)


func _on_list_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_copy", false, true) or not _list.is_anything_selected():
		return
	DisplayServer.clipboard_set(String(_shown[_list.get_selected_items()[0]]["path"]).get_file())
	_list.accept_event()
