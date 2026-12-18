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
## The fields of each kind: key, hint, tooltip, width share, what its ▾ menu offers (a list of known_authors, or
## &"" for none).
const FIELDS := {
	Credit.MEMBER: [
		["pseudo", "Pseudo", "The author's name on the DyingStar Discord. A member already credited fills the id: "
				+ "type the name, or pick it in the ▾ list.", 1.0, &"members"],
		["id", "Discord id (long number)", "Discord > Settings > Advanced > Developer Mode, then right click the "
				+ "name > Copy User ID.", 1.2, &""],
	],
	Credit.SOURCE: [
		["site", "Site", "Where the work comes from.", 0.8, &"sites"],
		["author", "Author", "The author's name on that site. One already credited fills the site and the licence "
				+ "(▾ list).", 0.8, &"sources"],
		["url", "URL of the work", "The page of the work (https://…).", 1.6, &""],
		["licence", "Licence", "As the page says.", 0.9, &"licences"],
	],
	Credit.LOST: [],
	Credit.OTHER: [
		["text", "Line", "A line in none of the forms: pick its kind, or fix it here.", 4.0, &""],
	],
}

## The most a ▾ menu lists.
const OFFERS_MAX := 30
## The most the suggestions under a field list, and the height of one line, pixels at 100 % editor scale.
const SUGGESTIONS_MAX := 8
const SUGGESTION_LINE := 24
## What the suggestions under a field offer, by field (a list of known_authors).
const SUGGESTED := {"pseudo": &"members", "id": &"members", "author": &"sources", "site": &"sites",
		"licence": &"licences"}

var _file := ""
## The authors already credited (AssetCredit.known_authors), read at each edit.
var _known: Dictionary = {}
## The suggestions under the field being typed in: drawn in this window (a popup window would take the keyboard
## from the field), never focused, picked with the arrows and Enter or a click.
var _suggestions: ItemList
var _suggested_edit: LineEdit
var _suggested_row: HBoxContainer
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
	_suggestions = ItemList.new()
	_suggestions.top_level = true
	_suggestions.visible = false
	_suggestions.focus_mode = Control.FOCUS_NONE
	_suggestions.z_index = 10
	_suggestions.item_clicked.connect(func(index: int, _at: Vector2, _button: int) -> void: _pick_suggestion(index))
	box.add_child(_suggestions)  # top level: placed under the field, not laid out by the box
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
	_known = Credit.known_authors(FileAccess.get_file_as_string(Credit.CREDITS_LIST)
			if FileAccess.file_exists(Credit.CREDITS_LIST) else "")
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
		edit.text_changed.connect(func(text: String) -> void:
			_complete(row, String(spec[0]), text)
			_suggest_for(row, edit)
			_refresh_preview())
		edit.gui_input.connect(_on_field_input.bind(edit))
		edit.focus_exited.connect(func() -> void: _hide_suggestions.call_deferred(edit))
		row.add_child(edit)
		if spec[4] != &"":
			row.add_child(_offers(row, edit, spec[4]))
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


## A small menu of what is already known for [param edit] ([param offer], a list of known_authors), narrowed to
## what is typed in it when it opens; picking fills the row: a member's pseudo and id, a source's site, author and
## licence, or the one field.
func _offers(row: HBoxContainer, edit: LineEdit, offer: StringName) -> MenuButton:
	var menu := MenuButton.new()
	menu.text = "▾"
	menu.tooltip_text = "Pick one already credited (narrowed to what is typed), or type another."
	var popup := menu.get_popup()
	popup.about_to_popup.connect(func() -> void:
		popup.clear()
		var choices := _choices(offer, edit.text)
		for index in choices.size():
			popup.add_item(_choice_label(offer, choices[index]))
			popup.set_item_metadata(index, choices[index])
		if choices.is_empty():
			popup.add_item("Nobody credited yet")
			popup.set_item_disabled(0, true))
	popup.index_pressed.connect(func(index: int) -> void:
		var choice: Variant = popup.get_item_metadata(index)
		if choice is Dictionary:
			_fill_fields(row, choice)
		else:
			edit.text = String(choice)
		_refresh_preview())
	return menu


## Show under [param edit] what is already known that matches what is typed in it (SUGGESTED), or nothing.
func _suggest_for(row: HBoxContainer, edit: LineEdit) -> void:
	var offer: StringName = SUGGESTED.get(String(edit.name), &"")
	var typed := edit.text.strip_edges().to_lower()
	if offer == &"" or typed == "":
		_hide_suggestions(edit)
		return
	var matches := Array(_known.get(offer, [])).filter(func(choice: Variant) -> bool:
		return _choice_label(offer, choice).to_lower().contains(typed))
	# Nothing to offer, or only what is already typed in full.
	if matches.is_empty() or (matches.size() == 1 and _value_of(matches[0], edit).to_lower() == typed):
		_hide_suggestions(edit)
		return
	_suggestions.clear()
	for choice: Variant in matches.slice(0, SUGGESTIONS_MAX):
		var index := _suggestions.add_item(_choice_label(offer, choice))
		_suggestions.set_item_metadata(index, choice)
	_suggestions.select(0)
	_suggested_edit = edit
	_suggested_row = row
	_suggestions.global_position = edit.global_position + Vector2(0, edit.size.y)
	_suggestions.size = Vector2(maxf(edit.size.x, 320 * _scale),
			_suggestions.item_count * SUGGESTION_LINE * _scale + 8 * _scale)
	_suggestions.visible = true


## The value a suggestion puts in [param edit]: a member's or a source's field of that name, or the text itself.
func _value_of(choice: Variant, edit: LineEdit) -> String:
	return String(choice.get(String(edit.name), "")) if choice is Dictionary else String(choice)


func _hide_suggestions(edit: LineEdit) -> void:
	if edit == _suggested_edit:
		_suggestions.visible = false


## Arrows move in the suggestions, Enter or Tab takes the one selected, Escape closes them; typing goes on.
func _on_field_input(event: InputEvent, edit: LineEdit) -> void:
	if not _suggestions.visible or edit != _suggested_edit or not event is InputEventKey or not event.pressed:
		return
	var selected := _suggestions.get_selected_items()
	var at: int = selected[0] if not selected.is_empty() else 0
	match (event as InputEventKey).keycode:
		KEY_DOWN:
			_suggestions.select(mini(at + 1, _suggestions.item_count - 1))
		KEY_UP:
			_suggestions.select(maxi(at - 1, 0))
		KEY_ENTER, KEY_KP_ENTER, KEY_TAB:
			_pick_suggestion(at)
		KEY_ESCAPE:
			_suggestions.visible = false
		_:
			return
	edit.accept_event()


func _pick_suggestion(index: int) -> void:
	if _suggested_edit == null or index < 0 or index >= _suggestions.item_count:
		return
	var choice: Variant = _suggestions.get_item_metadata(index)
	if choice is Dictionary:
		for key: String in choice:
			var field := _suggested_row.get_node_or_null(key) as LineEdit
			if field != null and String(choice[key]) != "":
				field.text = String(choice[key])
	else:
		_suggested_edit.text = String(choice)
	_suggestions.visible = false
	_suggested_edit.grab_focus()
	_suggested_edit.caret_column = _suggested_edit.text.length()
	_refresh_preview()


## What [param offer] knows, those matching [param typed] first (all when none match), OFFERS_MAX at most.
func _choices(offer: StringName, typed: String) -> Array:
	var all: Array = Array(_known.get(offer, []))
	var needle := typed.strip_edges().to_lower()
	var matching := all.filter(func(choice: Variant) -> bool:
		return needle == "" or _choice_label(offer, choice).to_lower().contains(needle))
	return (matching if not matching.is_empty() else all).slice(0, OFFERS_MAX)


func _choice_label(offer: StringName, choice: Variant) -> String:
	match offer:
		&"members":
			return "%s  (%s)" % [choice["pseudo"], choice["id"]]
		&"sources":
			return "%s — %s, %s" % [choice["author"], choice["site"], choice["licence"]]
	return String(choice)


## Put [param values] (a member's or a source's fields) in the fields of [param row] that bear their names.
func _fill_fields(row: HBoxContainer, values: Dictionary) -> void:
	for key: String in values:
		var edit := row.get_node_or_null(key) as LineEdit
		if edit != null and String(values[key]) != "":
			edit.text = String(values[key])


## Typing a member already credited fills the other half: a pseudo its id, an id its pseudo, when that field is
## empty; typing a known author of a source fills its site and licence when empty.
func _complete(row: HBoxContainer, key: String, text: String) -> void:
	var typed := text.strip_edges()
	if typed == "":
		return
	var pairs := {"pseudo": ["members", "id"], "id": ["members", "pseudo"], "author": ["sources", "site"]}
	if not pairs.has(key):
		return
	for known: Dictionary in _known.get(pairs[key][0], []):
		if String(known[key]).to_lower() != typed.to_lower():
			continue
		for other: String in known:
			var edit := row.get_node_or_null(other) as LineEdit
			if other != key and edit != null and edit.text.strip_edges() == "":
				edit.text = String(known[other])
		return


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
