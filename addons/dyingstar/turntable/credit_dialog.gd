@tool
extends AcceptDialog

## The window to add or fix an asset's credit (asset_credit.gd), from the TurnTable or the asset library. One row per
## author, each of a kind with its own fields, so a line always follows the convention:
##   Discord member    pseudo, Discord id                        -> Discord - <pseudo> - <id>
##   Third-party       site, author, URL, licence (lists offered) -> <Site> - <author> - <URL> - <licence>
##   Unknown author    nothing                                    -> Unknown
## A line of the file in none of the forms shows as "To fix", as it is. Save refuses an empty field or a bad line and
## says which author. It writes the .txt beside the asset; assets/credits.json, the list the main menu shows, is
## rebuilt from these files by tools/generate_credits.py (the pull request's bot does it).

const Credit := preload("res://addons/dyingstar/turntable/asset_credit.gd")

## The credit file was written (its res:// path).
signal saved(file: String)

## The window's size, pixels at 100 % editor scale.
const SIZE := Vector2i(820, 420)
## The kinds a row can be: kind, label.
const KINDS := [
	[Credit.MEMBER, "Discord member"],
	[Credit.SOURCE, "Third-party"],
	[Credit.LOST, "Unknown author"],
	[Credit.OTHER, "To fix (as written)"],
]
## The fields of each kind: key, hint, tooltip, width share, offered values.
const FIELDS := {
	Credit.MEMBER: [
		["pseudo", "Pseudo", "The author's name on the DyingStar Discord.", 1.0, []],
		["id", "Discord id (long number)", "Discord > Settings > Advanced > Developer Mode, then right click the "
				+ "name > Copy User ID.", 1.2, []],
	],
	Credit.SOURCE: [
		["site", "Site", "Where the work comes from.", 0.8, Credit.SITES],
		["author", "Author", "The author's name on that site.", 0.8, []],
		["url", "URL of the work", "The page of the work (https://…).", 1.6, []],
		["licence", "Licence", "As the page says.", 0.9, Credit.LICENCES],
	],
	Credit.LOST: [],
	Credit.OTHER: [
		["text", "Line", "A line in none of the forms: pick its kind, or fix it here.", 4.0, []],
	],
}

var _file := ""
var _rows: VBoxContainer
var _preview: Label
var _problem: Label
var _scale := 1.0


func _init() -> void:
	title = "Credit"
	ok_button_text = "Save"
	dialog_hide_on_ok = false
	add_cancel_button("Cancel")
	_scale = EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var box := VBoxContainer.new()
	add_child(box)
	var help := Label.new()
	help.text = "One row per author. A Discord member's work is under the project's asset licence."
	box.add_child(help)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)
	var add_row := HBoxContainer.new()
	box.add_child(add_row)
	for kind: Array in KINDS.slice(0, 3):
		var button := Button.new()
		button.text = "+ %s" % kind[1]
		button.pressed.connect(func() -> void:
			_add_row({"kind": kind[0]})
			_refresh_preview())
		add_row.add_child(button)
	var file_caption := Label.new()
	file_caption.text = "The file:"
	file_caption.modulate.a = 0.7
	box.add_child(file_caption)
	_preview = Label.new()
	_preview.modulate.a = 0.7
	_preview.clip_text = true
	box.add_child(_preview)
	_problem = Label.new()
	_problem.modulate = Color(1.0, 0.45, 0.4)
	_problem.clip_text = true
	box.add_child(_problem)
	confirmed.connect(_save)


## Show the credit of [param asset], written to [param file] (asset_credit.file_to_edit).
func edit(asset: String, file: String) -> void:
	_file = file
	title = "Credit of %s" % asset.get_file()
	for row in _rows.get_children():
		row.free()
	for line in Credit.read(file).split("\n"):
		var fields := Credit.parse_line(line)
		if not fields.is_empty():
			_add_row(fields)
	if _rows.get_child_count() == 0:
		_add_row({"kind": Credit.MEMBER})
	_problem.text = "" if FileAccess.file_exists(file) else "No credit yet: %s will be made." % file.get_file()
	_refresh_preview()
	popup_centered(Vector2i(Vector2(SIZE) * _scale))


## A row for one author, showing [param fields] (asset_credit.parse_line's form).
func _add_row(fields: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.set_meta(&"kind", fields["kind"])
	_rows.add_child(row)
	var kind := OptionButton.new()
	for entry: Array in KINDS:
		kind.add_item(entry[1])
		kind.set_item_metadata(kind.item_count - 1, entry[0])
		if entry[0] == fields["kind"]:
			kind.select(kind.item_count - 1)
	kind.item_selected.connect(func(index: int) -> void:
		var kept := _fields_of(row)
		kept["kind"] = kind.get_item_metadata(index)
		_fill_row(row, kept)
		_refresh_preview())
	row.add_child(kind)
	_fill_row(row, fields)


## Put the fields of [param fields]' kind in [param row], after its kind picker; the remove button last.
func _fill_row(row: HBoxContainer, fields: Dictionary) -> void:
	row.set_meta(&"kind", fields["kind"])
	for index in range(row.get_child_count() - 1, 0, -1):
		row.get_child(index).free()
	for spec: Array in FIELDS[fields["kind"]]:
		var edit := LineEdit.new()
		edit.name = spec[0]
		edit.placeholder_text = spec[1]
		edit.tooltip_text = spec[2]
		edit.text = String(fields.get(spec[0], ""))
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.size_flags_stretch_ratio = spec[3]
		edit.text_changed.connect(func(_text: String) -> void: _refresh_preview())
		row.add_child(edit)
		if not (spec[4] as PackedStringArray).is_empty():
			row.add_child(_offers(edit, spec[4]))
	if FIELDS[fields["kind"]].is_empty():
		var note := Label.new()
		note.text = "Unknown: the author is lost."
		note.modulate.a = 0.6
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(note)
	var remove := Button.new()
	remove.text = "✕"
	remove.tooltip_text = "Remove this author."
	remove.pressed.connect(func() -> void:
		row.queue_free()
		_refresh_preview.call_deferred())
	row.add_child(remove)


## A small menu that fills [param edit] with one of [param values].
func _offers(edit: LineEdit, values: PackedStringArray) -> MenuButton:
	var menu := MenuButton.new()
	menu.text = "▾"
	menu.tooltip_text = "Pick one (or type another)."
	for value in values:
		menu.get_popup().add_item(value)
	menu.get_popup().index_pressed.connect(func(index: int) -> void:
		edit.text = menu.get_popup().get_item_text(index)
		_refresh_preview())
	return menu


## What [param row] says: its kind and its fields' text.
func _fields_of(row: HBoxContainer) -> Dictionary:
	var fields := {"kind": row.get_meta(&"kind")}
	for child in row.get_children():
		if child is LineEdit:
			fields[String(child.name)] = (child as LineEdit).text.strip_edges()
	return fields


## The rows still there (a removed one waits for the end of the frame).
func _live_rows() -> Array:
	return _rows.get_children().filter(func(row: Node) -> bool: return not row.is_queued_for_deletion())


func _refresh_preview() -> void:
	var lines: PackedStringArray = []
	for row: HBoxContainer in _live_rows():
		lines.append(Credit.line_of(_fields_of(row)))
	_preview.text = " | ".join(lines) if not lines.is_empty() else "(empty)"
	_problem.text = ""


func _save() -> void:
	var lines: PackedStringArray = []
	var rows := _live_rows()
	for index in rows.size():
		var fields := _fields_of(rows[index])
		var empty := fields.keys().filter(func(key: String) -> bool:
			return key != "kind" and String(fields[key]) == "")
		if not empty.is_empty():
			_problem.text = "Not saved: author %d, fill %s." % [index + 1, ", ".join(empty)]
			return
		var line := Credit.line_of(fields)
		var why := Credit.check_line(line)
		if why != "":
			_problem.text = "Not saved: author %d, %s" % [index + 1, why]
			return
		lines.append(line)
	if lines.is_empty():
		_problem.text = "Not saved: a credit has at least one author."
		return
	var error := Credit.write(_file, "\n".join(lines))
	if error != OK:
		_problem.text = "Not saved (%s): %s" % [error_string(error), _file]
		return
	hide()
	saved.emit(_file)
