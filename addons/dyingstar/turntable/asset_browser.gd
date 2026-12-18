@tool
extends VBoxContainer

## The TurnTable's left column: the models and 3D scenes of the asset library, to go from one to the next
## without going back to the library. Not a second library: the list is the library's own (its catalogue
## entries, handed in by a provider), only filtered by a search here.
##
## A click shows the asset on the turntable; a double click opens it in the editor (as the library does); a right
## click offers to open it in Blender, to say where the Blender sources are on this machine, to copy its name, its
## path on the disk or its res:// path; Ctrl+C copies the name of the selected one.
##
## Its last kind, "To import (Nextcloud)", is not the library's: the models of the team's Nextcloud not in the game
## yet (source_exports.gd). A double click imports one, at its mirrored place, its credit asked when nobody gave it;
## once Godot has imported it, it shows on the turntable.

const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")
const Blender := preload("res://addons/dyingstar/turntable/blender_source.gd")
const Exports := preload("res://addons/dyingstar/turntable/source_exports.gd")
const CreditDialog := preload("res://addons/dyingstar/turntable/credit_dialog.gd")
const ReviewStatuses := preload("res://addons/dyingstar/turntable/review_statuses.gd")

## An asset was picked in the list.
signal asset_chosen(path: String)
## Something to tell the user (what "Open in Blender" did).
signal message(text: String)

## Width of the column, pixels at 100 % editor scale.
const WIDTH := 230
## The name of a Validated asset (as in the asset library).
const VALIDATED_COLOUR := Color(0.45, 0.9, 0.5)
## The right-click menu's entries.
enum Action { OPEN, OPEN_IN_BLENDER, COPY_NAME, COPY_PATH, COPY_RES_PATH, SHOW_IN_FILES, SOURCES_FOLDER, EXPORT,
		OPEN_SOURCE, COPY_SOURCE }
## The kind of the list that shows the Nextcloud's models not in the game yet.
const TO_IMPORT := &"to_import"
## Seconds between two looks at an export under way, and the longest it may take.
const EXPORT_TICK := 0.5
const EXPORT_TIMEOUT := 600.0
## The editor icons tried, in turn, for what is to be imported from the Nextcloud.
const IMPORT_ICONS: Array[StringName] = [&"AssetLib", &"MoveDown", &"ArrowDown"]
## Seconds an exported model is waited for, to be imported by Godot and shown on the turntable.
const IMPORT_TIMEOUT := 60.0

## Returns the library's model and scene entries (Array of catalogue dictionaries).
var provider: Callable

var _entries: Array = []
var _shown: Array = []
var _current := ""
var _search: LineEdit
var _kind: OptionButton
var _list: ItemList
var _count: Label
## Where each asset stands in the reviews (the Validated ones are named in green).
var _reviews: ReviewStatuses
var _menu: PopupMenu
## The catalogue entry the right-click menu was opened on.
var _menu_entry: Dictionary = {}
## Asks where Blender is, the first time a model has to be imported by it.
var _blender_dialog: EditorFileDialog
## The asset to open in Blender once its executable is picked.
var _blender_pending := ""
## Asks where the models' Blender sources are on this machine (3D-Assets on the team's Nextcloud).
var _sources_dialog: EditorFileDialog
## The asset to open in Blender once the sources' folder is answered, "" when the folder alone was asked for.
var _sources_pending := ""
## The Nextcloud's models not in the game yet (source_exports.pending), read when the "To import" kind is shown.
var _to_import: Array[Dictionary] = []
## The "To import" entries' right-click menu.
var _export_menu: PopupMenu
## The export under way ({} with none), Blender's process, how long it has run.
var _exporting: Dictionary = {}
var _export_pid := -1
var _export_waited := 0.0
var _export_timer: Timer
## The entry to export once Blender's executable is picked, {} with none.
var _export_pending: Dictionary = {}
## Asks who made a model whose source says nothing about it, and the entry it is asked for.
var _export_credit: CreditDialog
var _credit_for: Dictionary = {}
## The model exported, shown on the turntable once Godot has imported it ("" with none), and how long it was waited for.
var _opening := ""
var _opening_waited := 0.0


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
		if category[0] in [Catalog.MODEL, Catalog.SCENE, Catalog.GENERATED, Catalog.MATERIAL]:
			_kind.add_icon_item(_icon(category[2]), category[1])
			_kind.set_item_metadata(_kind.item_count - 1, category[0])
	_kind.add_icon_item(_import_icon(), "To import (Nextcloud)")
	_kind.set_item_metadata(_kind.item_count - 1, TO_IMPORT)
	_kind.tooltip_text = "Show models (.glb…), scenes (.tscn), materials (shown on the preview bust) or all; or the " \
			+ "models of the team's Nextcloud (3D-Assets) not in the game yet, to import them in one click."
	_kind.item_selected.connect(func(_index: int) -> void: _on_kind_picked())
	add_child(_kind)
	_search = LineEdit.new()
	_search.placeholder_text = "Search models"
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_text: String) -> void: _refresh())
	var search_row := HBoxContainer.new()
	search_row.add_child(_search)
	# The Nextcloud is not watched: a .blend synced, renamed or moved there shows after a refresh.
	var refresh := Button.new()
	refresh.icon = _icon(&"Reload")
	refresh.flat = true
	refresh.tooltip_text = "Read the list again (the Nextcloud's 3D-Assets folder too: a .blend synced, renamed or " \
			+ "moved there since)."
	refresh.pressed.connect(reload)
	search_row.add_child(refresh)
	add_child(search_row)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_selected)
	_list.item_activated.connect(_on_activated)
	_list.item_clicked.connect(_on_clicked)
	_list.gui_input.connect(_on_list_input)
	add_child(_list)
	_menu = PopupMenu.new()
	_menu.add_item("Open in the editor", Action.OPEN)
	_menu.add_item("Open in Blender", Action.OPEN_IN_BLENDER)
	_menu.set_item_tooltip(_menu.get_item_index(Action.OPEN_IN_BLENDER),
			"Its .blend source on the team's Nextcloud (3D-Assets, at the model's own path), or the model imported "
			+ "in an empty scene when it has none.")
	_menu.add_item("Blender sources folder…", Action.SOURCES_FOLDER)
	_menu.set_item_tooltip(_menu.get_item_index(Action.SOURCES_FOLDER),
			"Where the models' .blend sources are on this machine: the 3D-Assets folder of the team's Nextcloud. "
			+ "No .blend is kept in the repository.")
	_menu.add_item("Copy name", Action.COPY_NAME)
	_menu.add_item("Copy path", Action.COPY_PATH)
	_menu.set_item_tooltip(_menu.get_item_index(Action.COPY_PATH), "The file's path on the disk.")
	_menu.add_item("Copy res:// path", Action.COPY_RES_PATH)
	_menu.add_item("Show in FileSystem", Action.SHOW_IN_FILES)
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	_export_menu = PopupMenu.new()
	_export_menu.add_item("Import into the game", Action.EXPORT)
	_export_menu.set_item_tooltip(_export_menu.get_item_index(Action.EXPORT),
			"Blender makes its .glb, without a window, at the same place under res://assets/ as the source under "
			+ "3D-Assets, with the project's export settings; its credit is asked if nobody gave it.")
	_export_menu.add_item("Open the source in Blender", Action.OPEN_SOURCE)
	_export_menu.add_item("Copy the source's path", Action.COPY_SOURCE)
	_export_menu.add_item("Blender sources folder…", Action.SOURCES_FOLDER)
	_export_menu.id_pressed.connect(_on_export_menu)
	add_child(_export_menu)
	_export_timer = Timer.new()
	_export_timer.wait_time = EXPORT_TICK
	_export_timer.timeout.connect(_on_export_tick)
	add_child(_export_timer)
	_count = Label.new()
	_count.modulate.a = 0.7
	add_child(_count)
	_reviews = ReviewStatuses.new()
	_reviews.changed.connect(func() -> void:
		if is_visible_in_tree() and not _showing_to_import():
			_refresh())
	add_child(_reviews)
	visibility_changed.connect(reload)
	if Engine.is_editor_hint():
		# A model written while the TurnTable is open (Blender's "Open in the TurnTable") joins the list at once.
		EditorInterface.get_resource_filesystem().filesystem_changed.connect(reload)


## Read the list again from the library. The first time the TurnTable shows on a machine whose Blender sources'
## folder (the Nextcloud's 3D-Assets) is not set, a popup asks for it: once for the whole TurnTable.
func reload() -> void:
	if not is_visible_in_tree() or not provider.is_valid():
		return
	if Blender.asks_for_folder() and (_sources_dialog == null or not _sources_dialog.visible):
		_ask_for_sources("")
	_entries = provider.call()
	_reviews.refresh()
	if _showing_to_import():
		_read_sources()
	_refresh()


## Mark [param path] as the asset on show.
func set_current(path: String) -> void:
	_current = path
	_select_current()


func _refresh() -> void:
	if _showing_to_import():
		_refresh_to_import()
		return
	_shown = Catalog.filter(_entries, _kind.get_item_metadata(_kind.selected), "", _search.text)
	_list.clear()
	for entry: Dictionary in _shown:
		# The file name with its extension: two entries of the same name (a .glb and its .tscn) tell apart.
		var index := _list.add_item(String(entry["path"]).get_file(), _category_icon(entry["category"]))
		_list.set_item_tooltip(index, entry["path"])
		if ReviewStatuses.is_validated(entry["path"]):
			_list.set_item_custom_fg_color(index, VALIDATED_COLOUR)
			_list.set_item_tooltip(index, "%s\nValidated" % entry["path"])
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


## The icon of what comes into the game from the Nextcloud: the asset library's (a box being fetched), else an arrow
## going down; not a folder, which reads as "open".
static func _import_icon() -> Texture2D:
	for icon_name: StringName in IMPORT_ICONS:
		var found := _icon(icon_name)
		if found != null:
			return found
	return null


static func _icon(icon_name: StringName) -> Texture2D:
	if not Engine.is_editor_hint():
		return null
	var theme := EditorInterface.get_editor_theme()
	return theme.get_icon(icon_name, &"EditorIcons") if theme != null and theme.has_icon(icon_name, &"EditorIcons") else null


func _on_selected(index: int) -> void:
	if _showing_to_import():
		var entry: Dictionary = _shown[index]
		message.emit(("%s -> %s. Double click to import it." % [entry["source"], entry["path"]])
				if String(entry["problem"]) == "" else "%s: %s." % [entry["source"], entry["problem"]])
		return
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
	if _showing_to_import():
		_export_menu.set_item_disabled(_export_menu.get_item_index(Action.EXPORT),
				String(_menu_entry["problem"]) != "" or not _exporting.is_empty())
		_export_menu.position = Vector2i(_list.get_screen_position() + at_position)
		_export_menu.reset_size()
		_export_menu.popup()
		return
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
		Action.SOURCES_FOLDER:
			_ask_for_sources("")
		Action.COPY_NAME:
			DisplayServer.clipboard_set(path.get_file())
		Action.COPY_PATH:
			DisplayServer.clipboard_set(Blender.disk_path(path))
		Action.COPY_RES_PATH:
			DisplayServer.clipboard_set(path)
		Action.SHOW_IN_FILES:
			if Engine.is_editor_hint():
				EditorInterface.select_file(path)


## Open [param path] in Blender. On a machine whose Blender sources' folder is not set, a popup asks for it
## first (closed without an answer: not again until the editor starts again; the model then opens either way).
## When opening needs Blender's executable and the editor has none, ask for it (saved in Editor Settings >
## FileSystem > Import > Blender > Blender Path).
func open_in_blender(path: String) -> void:
	if Blender.asks_for_sources(path):
		_ask_for_sources(path)
		return
	if not Engine.is_editor_hint() or not Blender.needs_executable(path):
		_tell(Blender.launch(path))
		return
	_blender_pending = path
	_pick_blender()


## Ask where Blender's executable is; what was waiting for it goes on once it is picked.
func _pick_blender() -> void:
	if _blender_dialog == null:
		_blender_dialog = EditorFileDialog.new()
		_blender_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_blender_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
		_blender_dialog.title = "Where is Blender? Pick its program (blender.exe), kept in Editor Settings"
		if OS.get_name() == "Windows":
			_blender_dialog.add_filter("*.exe", "Programs")
		_blender_dialog.file_selected.connect(_on_blender_picked)
		add_child(_blender_dialog)
	_blender_dialog.popup_file_dialog()


func _on_blender_picked(file: String) -> void:
	EditorInterface.get_editor_settings().set_setting(Blender.BLENDER_PATH_SETTING, file)
	if not _export_pending.is_empty():
		var entry := _export_pending
		_export_pending = {}
		export_source(entry)
		return
	_tell(Blender.launch(_blender_pending))


## Ask where the Blender sources are on this machine, then open [param then_open] in Blender ("" to open nothing).
func _ask_for_sources(then_open: String) -> void:
	if not Engine.is_editor_hint():
		return
	if _sources_dialog == null:
		_sources_dialog = EditorFileDialog.new()
		_sources_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
		_sources_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
		_sources_dialog.title = "Where are the Blender sources? Pick the 3D-Assets folder of the team's Nextcloud"
		_sources_dialog.dir_selected.connect(_on_sources_picked)
		_sources_dialog.canceled.connect(_on_sources_answered)
		add_child(_sources_dialog)
	_sources_pending = then_open
	var known := Blender.sources_folder()
	if known != "":
		_sources_dialog.current_dir = known
	_sources_dialog.popup_file_dialog()


func _on_sources_picked(folder: String) -> void:
	Blender.set_sources_folder(folder)
	message.emit("Blender sources: %s" % folder)
	_on_sources_answered(true)


## The sources' folder was answered, picked or not ([param given]), and the pending model opens.
func _on_sources_answered(given: bool = false) -> void:
	Blender.sources_were_asked(given)
	var pending := _sources_pending
	_sources_pending = ""
	if pending != "":
		open_in_blender(pending)
	elif given and _showing_to_import():
		_read_sources()
		_refresh()


## Say what "Open in Blender" did ([param said]: Blender.launch's answer): on the status line, and as an editor
## notification (bottom right), since Blender takes a few seconds to show; a failure as a warning.
func _tell(said: Dictionary) -> void:
	message.emit(said["text"])
	if Engine.is_editor_hint():
		EditorInterface.get_editor_toaster().push_toast(said["text"],
				EditorToaster.SEVERITY_INFO if said["ok"] else EditorToaster.SEVERITY_WARNING)


func _showing_to_import() -> bool:
	return _kind.get_item_metadata(_kind.selected) == TO_IMPORT


func _on_kind_picked() -> void:
	if _showing_to_import():
		if Blender.sources_folder() == "":
			_ask_for_sources("")
		_read_sources()
	_refresh()


func _on_activated(index: int) -> void:
	if _showing_to_import():
		export_source(_shown[index])
	else:
		open_in_editor(_shown[index])


## Read again which models of the sources' folder are not in the game yet.
func _read_sources() -> void:
	var sources := Blender.sources_folder()
	_to_import = Exports.pending(Exports.blends_under(sources), func(path: String) -> bool:
			return FileAccess.file_exists(path)) if sources != "" else []


func _refresh_to_import() -> void:
	var typed := _search.text.strip_edges().to_lower()
	_shown = _to_import.filter(func(entry: Dictionary) -> bool:
			return typed == "" or String(entry["source"]).to_lower().contains(typed))
	_list.clear()
	for entry: Dictionary in _shown:
		var trouble := String(entry["problem"])
		var index := _list.add_item(String(entry["name"]), _icon(&"StatusWarning") if trouble != "" else _import_icon())
		_list.set_item_tooltip(index, "%s\n-> %s%s" % [entry["source"], entry["path"],
				"\n" + trouble if trouble != "" else "\nDouble click to import it."])
	var sources := Blender.sources_folder()
	_count.text = "%d to import" % _to_import.size() if sources != "" \
			else "Blender sources folder not set: right click > Blender sources folder…"


func _on_export_menu(id: int) -> void:
	var source := Blender.sources_folder().path_join(String(_menu_entry.get("source", "")))
	match id:
		Action.EXPORT:
			export_source(_menu_entry)
		Action.OPEN_SOURCE:
			var blender := Blender.editor_executable()
			var opened := OS.create_process(blender, [source]) != -1 if blender != "" else OS.shell_open(source) == OK
			_tell({"ok": opened, "text": ("Blender opens %s (it takes a few seconds)." if opened
					else "%s could not be opened.") % source.get_file()})
		Action.COPY_SOURCE:
			DisplayServer.clipboard_set(source.replace("/", "\\") if OS.get_name() == "Windows" else source)
		Action.SOURCES_FOLDER:
			_ask_for_sources("")


## Import the "To import" [param entry] into the game: Blender, without a window, on its source. With
## [param with_credit], the credit given in the credit window goes with it.
func export_source(entry: Dictionary, with_credit := false) -> void:
	if not Engine.is_editor_hint():
		return
	if not _exporting.is_empty():
		_tell({"ok": false, "text": "%s is being imported: one at a time." % _exporting["name"]})
		return
	if String(entry["problem"]) != "":
		_tell({"ok": false, "text": "%s is not imported: %s." % [entry["name"], entry["problem"]]})
		return
	var sources := Blender.sources_folder()
	if sources == "":
		_ask_for_sources("")
		return
	var blender := Blender.editor_executable()
	if blender == "":
		_export_pending = entry
		_pick_blender()
		return
	var project := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var result := ProjectSettings.globalize_path(Exports.RESULT_FILE)
	DirAccess.make_dir_recursive_absolute(result.get_base_dir())
	DirAccess.remove_absolute(result)
	_export_pid = OS.create_process(blender, Exports.arguments(project, sources, entry["source"], with_credit))
	if _export_pid == -1:
		_tell({"ok": false, "text": "Blender could not be started: %s" % blender})
		return
	_exporting = entry
	_export_waited = 0.0
	_export_timer.start()
	_tell({"ok": true, "text": "Importing %s: Blender exports it without a window, a few seconds…" % entry["name"]})


## Look at the export under way, and wait for the model exported to be imported.
func _on_export_tick() -> void:
	if _opening != "":
		_opening_waited += EXPORT_TICK
		if ResourceLoader.exists(_opening):
			asset_chosen.emit(_opening)
			_opening = ""
		elif _opening_waited > IMPORT_TIMEOUT:
			_opening = ""
	if not _exporting.is_empty():
		_export_waited += EXPORT_TICK
		var result := ProjectSettings.globalize_path(Exports.RESULT_FILE)
		var running := OS.is_process_running(_export_pid)
		# Looked at after the process: it may have written its result and stopped since the last look.
		if FileAccess.file_exists(result):
			_on_exported(Exports.read_result(FileAccess.get_file_as_string(result)))
		elif not running:
			_on_exported({})
		elif _export_waited > EXPORT_TIMEOUT:
			OS.kill(_export_pid)
			_on_exported({"ok": false, "needs_credit": false, "message": "it took more than %d s" % EXPORT_TIMEOUT})
	if _exporting.is_empty() and _opening == "":
		_export_timer.stop()


func _on_exported(said: Dictionary) -> void:
	var entry := _exporting
	_exporting = {}
	if said.is_empty():
		_tell({"ok": false, "text": ("Blender stopped without saying what happened. Open %s in Blender and use Dying "
				+ "Star > Export for Dying Star to see why.") % entry["source"]})
	elif said["ok"]:
		_tell({"ok": true, "text": "%s. Godot imports it, then it shows on the turntable." % said["message"]})
		_opening = String(said["path"])
		_opening_waited = 0.0
		_export_timer.start()
		EditorInterface.get_resource_filesystem().scan()
		_read_sources()
		_refresh()
	elif said["needs_credit"]:
		_ask_credit(entry)
	else:
		_tell({"ok": false, "text": "%s is not imported: %s" % [entry["name"], said["message"]]})


## Ask who made [param entry]'s model, its source saying nothing about it; the export starts again once it is said.
func _ask_credit(entry: Dictionary) -> void:
	if _export_credit == null:
		_export_credit = CreditDialog.new()
		_export_credit.saved.connect(func(_file: String) -> void: export_source(_credit_for, true))
		add_child(_export_credit)
	_credit_for = entry
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Exports.CREDIT_FILE.get_base_dir()))
	_export_credit.edit(String(entry["path"]), Exports.CREDIT_FILE)
	_tell({"ok": false, "text": "Say who made %s: a model is not imported without its credit." % entry["name"]})


func _on_list_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"ui_copy", false, true) or not _list.is_anything_selected():
		return
	DisplayServer.clipboard_set(String(_shown[_list.get_selected_items()[0]]["path"]).get_file())
	_list.accept_event()
