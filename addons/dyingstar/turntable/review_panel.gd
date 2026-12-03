@tool
extends VBoxContainer

## The TurnTable's bottom bar: the asset's validation record (review_store.gd). Its status as a badge, a warning
## when the model changed since the last decision, the status and comment to write; then its buttons in the order
## a review goes: History (the decisions, comments and captures so far, shown below), Comment (a comment alone),
## Capture (a clean capture), Write decision (status + comment). It only shows and asks: the TurnTable reads and
## writes the record.

const Store := preload("res://addons/dyingstar/turntable/review_store.gd")

## Write a decision.
signal decision_requested(status: StringName, comment: String)
## Add a comment without a decision.
signal comment_requested(text: String)
## Take a clean capture of the view and keep it with the record.
signal capture_requested
## Open a capture (its file path).
signal shot_opened(path: String)

## Height of the history and captures area, pixels at 100 % editor scale.
const DETAIL_HEIGHT := 150
## Width of a capture's thumbnail, pixels at 100 % editor scale.
const THUMB_WIDTH := 120

var _badge: Label
var _changed: Label
var _status: OptionButton
var _comment: LineEdit
var _decide: Button
var _comment_only: Button
var _capture: Button
var _details: Button
var _detail_box: HSplitContainer
var _history: Tree
var _shots: ItemList
var _shot_paths: PackedStringArray = []


func _init() -> void:
	name = "Review"
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var row := HBoxContainer.new()
	add_child(row)
	var title := Label.new()
	title.text = "Validation"
	row.add_child(title)
	_badge = Label.new()
	_badge.custom_minimum_size.x = 90 * scale
	_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(_badge)
	_changed = Label.new()
	_changed.text = "Changed since the last decision"
	_changed.tooltip_text = "The model file is not the one the last decision was made on: look at it again."
	_changed.modulate = Color(0.98, 0.72, 0.25)
	row.add_child(_changed)
	row.add_child(VSeparator.new())
	_status = OptionButton.new()
	for entry: Array in Store.STATUSES:
		_status.add_item(entry[1])
		_status.set_item_metadata(_status.item_count - 1, entry[0])
	_status.tooltip_text = "The decision to write."
	row.add_child(_status)
	_comment = LineEdit.new()
	_comment.placeholder_text = "Comment (what to fix, why it is accepted…)"
	_comment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_comment.text_submitted.connect(func(_text: String) -> void: _on_decide())
	row.add_child(_comment)
	_details = Button.new()
	_details.text = "History"
	_details.toggle_mode = true
	_details.tooltip_text = "Show the decisions, comments and captures of this asset."
	_details.toggled.connect(func(on: bool) -> void: _detail_box.visible = on)
	row.add_child(_details)
	_comment_only = Button.new()
	_comment_only.text = "Comment"
	_comment_only.tooltip_text = "Add the comment without changing the status."
	_comment_only.pressed.connect(func() -> void:
		if _comment.text.strip_edges() != "":
			comment_requested.emit(_comment.text)
			_comment.clear())
	row.add_child(_comment_only)
	_capture = Button.new()
	_capture.text = "Capture"
	_capture.tooltip_text = "Save the view as it is, without guides, and keep it with the record."
	_capture.pressed.connect(func() -> void: capture_requested.emit())
	row.add_child(_capture)
	_decide = Button.new()
	_decide.text = "Write decision"
	_decide.tooltip_text = "Write the status, the comment, the issues seen now and the model's fingerprint in the record."
	_decide.pressed.connect(_on_decide)
	row.add_child(_decide)
	_detail_box = HSplitContainer.new()
	_detail_box.custom_minimum_size.y = DETAIL_HEIGHT * scale
	_detail_box.visible = false
	add_child(_detail_box)
	_history = Tree.new()
	_history.columns = 4
	_history.hide_root = true
	_history.column_titles_visible = true
	for column: Array in [[0, "Date"], [1, "Who"], [2, "Status"], [3, "Comment"]]:
		_history.set_column_title(column[0], column[1])
	_history.set_column_expand_ratio(3, 3)
	_history.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_box.add_child(_history)
	_shots = ItemList.new()
	_shots.max_columns = 0
	_shots.icon_mode = ItemList.ICON_MODE_TOP
	_shots.fixed_icon_size = Vector2i(int(THUMB_WIDTH * scale), int(THUMB_WIDTH * scale * 0.6))
	_shots.custom_minimum_size.x = THUMB_WIDTH * 3 * scale
	_shots.item_activated.connect(func(index: int) -> void: shot_opened.emit(_shot_paths[index]))
	_shots.tooltip_text = "Double-click to open a capture."
	_detail_box.add_child(_shots)
	show_record({}, false, "")


## Show [param record] (Store.load_record), {} with no asset; [param changed]: the model changed since its last
## decision; captures are read from [param shots_dir].
func show_record(record: Dictionary, changed: bool, shots_dir: String) -> void:
	var has_asset := not record.is_empty()
	for control: Control in [_status, _comment, _decide, _comment_only, _capture, _details]:
		control.visible = has_asset
	_changed.visible = has_asset and changed
	var status := StringName(String(record.get("status", Store.PENDING)))
	var style := Store.status_style(status)
	_badge.text = style[0] if has_asset else "—"
	_badge.modulate = style[1] if has_asset else Color.WHITE
	_badge.tooltip_text = ("Last decision %s by %s" % [record.get("updated", ""), record.get("author", "")]
			if has_asset and String(record.get("updated", "")) != "" else "No decision yet.")
	for index in _status.item_count:
		if _status.get_item_metadata(index) == status:
			_status.select(index)
	_fill_history(record)
	_fill_shots(record, shots_dir)


func _on_decide() -> void:
	decision_requested.emit(_status.get_item_metadata(_status.selected), _comment.text)
	_comment.clear()


func _fill_history(record: Dictionary) -> void:
	_history.clear()
	var root := _history.create_item()
	var rows: Array = []
	for entry: Dictionary in record.get("history", []):
		rows.append([entry.get("date", ""), entry.get("author", ""), Store.status_style(StringName(String(
				entry.get("status", ""))))[0], entry.get("comment", "")])
	for entry: Dictionary in record.get("comments", []):
		rows.append([entry.get("date", ""), entry.get("author", ""), "comment", entry.get("text", "")])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return String(a[0]) > String(b[0]))
	for row: Array in rows:
		var item := _history.create_item(root)
		for column in 4:
			item.set_text(column, String(row[column]))
		item.set_tooltip_text(3, String(row[3]))


func _fill_shots(record: Dictionary, shots_dir: String) -> void:
	_shots.clear()
	_shot_paths.clear()
	for shot: Dictionary in record.get("shots", []):
		var path := shots_dir.path_join(String(shot.get("file", "")))
		var image := Image.load_from_file(ProjectSettings.globalize_path(path)) if FileAccess.file_exists(path) else null
		var index := _shots.add_item(String(shot.get("date", "")).replace("T", " "),
				ImageTexture.create_from_image(image) if image != null else null)
		_shots.set_item_tooltip(index, "%s — %s%s" % [shot.get("file", ""), shot.get("author", ""),
				(" — " + String(shot["note"])) if String(shot.get("note", "")) != "" else ""])
		_shot_paths.append(path)
