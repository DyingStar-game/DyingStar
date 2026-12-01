@tool
extends VBoxContainer

## The TurnTable's left column: the models and 3D scenes of the asset library, to go from one to the next
## without going back to the library. Not a second library: the list is the library's own (its catalogue
## entries, handed in by a provider), only filtered by a search here.

const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")

## An asset was picked in the list.
signal asset_chosen(path: String)

## Width of the column, pixels at 100 % editor scale.
const WIDTH := 230

## Returns the library's model and scene entries (Array of catalogue dictionaries).
var provider: Callable

var _entries: Array = []
var _shown: Array = []
var _current := ""
var _search: LineEdit
var _kind: OptionButton
var _list: ItemList
var _count: Label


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
	add_child(_list)
	_count = Label.new()
	_count.modulate.a = 0.7
	add_child(_count)
	visibility_changed.connect(reload)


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
