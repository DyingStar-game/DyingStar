@tool
extends VBoxContainer

## The TurnTable's bottom bar: the asset's review as the Discord forum of asset reviews keeps it
## (review_service.record_of). Its status as a badge, its post in Discord, a warning when the model changed since
## the last decision, the status and comment to write; then its buttons in the order a review goes: History (the
## decisions and comments so far, and the captures waiting to be sent, shown below), Comment (a comment alone),
## Capture (a clean capture, sent with the next message), Write decision (status + comment); and the reviewer's
## account. Writing takes a signed-in account with the reviewer role: otherwise the buttons say why they are off.
## It only shows and asks: the TurnTable reads and writes the review.

const Store := preload("res://addons/dyingstar/turntable/review_store.gd")

## Write a decision.
signal decision_requested(status: StringName, comment: String)
## Add a comment without a decision (the captures waiting go with it).
signal comment_requested(text: String)
## Take a clean capture of the view, to send with the next message.
signal capture_requested
## Open a capture (its file path).
signal shot_opened(path: String)
## Sign in, or out when signed in (or stop a sign-in waiting for its code).
signal account_requested

## The "error" of a review being read (review_service.offline_record): shown as a wait, not as offline.
const READING := "reading…"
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
var _post: Button
var _account: Button
var _post_url := ""
## The review on show (review_service.record_of), {} with no asset.
var _record: Dictionary = {}
## The account as review_client.gd knows it: signed_in, signing_in, name, reviewer.
var _account_state := {"signed_in": false, "signing_in": false, "name": "", "reviewer": false}


func _init() -> void:
	name = "Review"
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var row := HFlowContainer.new()  # wraps on a narrow screen rather than widening the editor past it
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
	_post = Button.new()
	_post.text = "Open post"
	_post.tooltip_text = "The asset's post in the Discord forum of asset reviews, where the team talks about it."
	_post.pressed.connect(func() -> void: OS.shell_open(_post_url))
	row.add_child(_post)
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
	_details.tooltip_text = "Show the decisions and comments of this asset, and the captures waiting to be sent."
	_details.toggled.connect(func(on: bool) -> void: _detail_box.visible = on)
	row.add_child(_details)
	_comment_only = Button.new()
	_comment_only.text = "Comment"
	_comment_only.pressed.connect(func() -> void:
		if _comment.text.strip_edges() != "" or not _shot_paths.is_empty():
			comment_requested.emit(_comment.text))
	row.add_child(_comment_only)
	_capture = Button.new()
	_capture.text = "Capture"
	_capture.tooltip_text = "Save the view as it is, without guides: it goes with the next comment or decision."
	_capture.pressed.connect(func() -> void: capture_requested.emit())
	row.add_child(_capture)
	_decide = Button.new()
	_decide.text = "Write decision"
	_decide.pressed.connect(_on_decide)
	row.add_child(_decide)
	row.add_child(VSeparator.new())
	_account = Button.new()
	_account.pressed.connect(func() -> void: account_requested.emit())
	row.add_child(_account)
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
	set_account(_account_state)


## Show [param record] (review_service.record_of), {} with no asset; [param changed]: the model changed since its
## last decision; the captures waiting to be sent (record["shots"]) are read from [param shots_dir].
func show_record(record: Dictionary, changed: bool, shots_dir: String) -> void:
	_record = record
	var has_asset := not record.is_empty()
	for control: Control in [_status, _comment, _decide, _comment_only, _capture, _details, _account]:
		control.visible = has_asset
	_changed.visible = has_asset and changed
	_post_url = String(record.get("url", ""))
	_post.visible = has_asset and _post_url != ""
	var status := StringName(String(record.get("status", Store.PENDING)))
	var style := Store.status_style(status)
	var online := bool(record.get("online", false))
	var reading := String(record.get("error", "")) == READING
	_badge.text = "—" if not has_asset else (style[0] if online else ("…" if reading else "offline"))
	_badge.modulate = style[1] if has_asset and online else Color.WHITE
	if not has_asset:
		_badge.tooltip_text = ""
	elif not online:
		_badge.tooltip_text = "The asset reviews could not be read: %s" % record.get("error", "")
	elif String(record.get("history_hidden", "")) != "":
		_badge.tooltip_text = String(record["history_hidden"])
	elif String(record.get("updated", "")) != "":
		_badge.tooltip_text = "Last decision %s by %s" % [record["updated"], record.get("author", "")]
	else:
		_badge.tooltip_text = "No decision yet."
	for index in _status.item_count:
		if _status.get_item_metadata(index) == status:
			_status.select(index)
	_fill_history(record)
	_fill_shots(record, shots_dir)
	_update_writing()


## Show the account (review_client.gd): [param state] has signed_in, signing_in, name and reviewer.
func set_account(state: Dictionary) -> void:
	_account_state = state
	if state.get("signing_in", false):
		_account.text = "Waiting for the code… (cancel)"
		_account.tooltip_text = "Confirm the code in the browser that opened, or click to stop."
	elif state.get("signed_in", false):
		_account.text = "%s (sign out)" % state.get("name", "")
		_account.tooltip_text = "Signed in to the DyingStar tools accounts%s. Click to sign out." % (
				"" if state.get("reviewer", false) else ", without the asset-reviewer role")
	else:
		_account.text = "Sign in"
		_account.tooltip_text = "Sign in (Discord) to see the history and write decisions (a code to confirm in the browser)."
	_update_writing()


## Empty the comment, once what it said was written.
func clear_comment() -> void:
	_comment.clear()


## Comment and Write decision on or off, with the reason in their tooltip.
func _update_writing() -> void:
	var why := ""
	if _record.is_empty():
		why = "No asset on show."
	elif not _record.get("online", false):
		why = "The asset reviews could not be read: %s" % _record.get("error", "")
	elif not _record.get("enabled", false):
		why = "The service keeps no asset reviews on this environment."
	elif not _account_state.get("signed_in", false):
		why = "Sign in first (the account button at the end of this bar)."
	elif not _account_state.get("reviewer", false):
		why = "Your account has no asset-reviewer role: ask an admin for it."
	_decide.disabled = why != ""
	_comment_only.disabled = why != ""
	_decide.tooltip_text = why if why != "" else \
			"Write the status and the comment in the asset's post, with the issues seen now, the file's fingerprint and the captures waiting."
	_comment_only.tooltip_text = why if why != "" else \
			"Add the comment (and the captures waiting) to the asset's post without changing its status."


func _on_decide() -> void:
	if not _decide.disabled:
		decision_requested.emit(_status.get_item_metadata(_status.selected), _comment.text)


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
	var hidden := String(record.get("history_hidden", ""))
	if hidden != "":
		var note := _history.create_item(root)
		note.set_text(3, hidden)
		note.set_tooltip_text(3, hidden)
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
