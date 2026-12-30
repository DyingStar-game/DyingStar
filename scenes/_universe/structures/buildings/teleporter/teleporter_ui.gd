class_name TeleporterUI
extends Panel

## The teleporter's screen: System → Body → Destination, or coordinates typed by hand.
##
## PRESENTATION ONLY. It emits [signal teleport_requested] and knows nothing about the network, the
## server or how a landing is worked out — same division as the mining depot's screen, which is a
## Panel with two buttons and a signal.
##
## THE COORDINATE FIELDS ARE THE TRUTH. Picking something in the list FILLS them; the button always
## sends what they hold. So there is never a question of which of the two won, and adjusting a POI by
## a few degrees is just editing a number rather than a separate mode.
##
## Built in code rather than as a scene, like [StarMap]: the project has no shared theme, so a screen
## laid out by hand would be a pile of per-scene sub-resources nobody can restyle later.

## A destination was validated. The payload is [method TeleportDestination.to_payload].
signal teleport_requested(payload: Dictionary)

const FONT_PATH: String = "res://assets/fonts/Xolonium/Xolonium-Regular.ttf"
const BG_COLOR: Color = Color(0.06, 0.07, 0.09, 0.92)
const ACCENT: Color = Color(1.0, 0.73, 0.03)  # the project's amber
const DIM: Color = Color(0.62, 0.66, 0.72)
const WARN: Color = Color(1.0, 0.45, 0.35)

var _system: String = ""
var _body_key: String = ""
var _all_dests: Array[TeleportDestination] = []
var _shown_dests: Array[TeleportDestination] = []
## The station picked in the list. It has no coordinates to type, so the fields are emptied, and it is
## what TELEPORT sends for as long as they stay empty — typing coordinates goes back to a manual trip.
var _picked_station: TeleportDestination = null
var _enabled: bool = true

var _system_list: ItemList
var _body_list: ItemList
var _dest_list: Tree
var _filter: LineEdit
var _lon: LineEdit
var _lat: LineEdit
var _height: LineEdit
var _mode: OptionButton
var _status: Label
var _go_button: Button


## Build the screen: called by the Teleporter when the camera first comes near (Gui3D.defer_build), no
## longer as the cabin streams in. The headless server never builds it (nothing to draw, no font).
func build() -> void:
	if _status != null:
		return  # built already
	custom_minimum_size = Vector2(1400, 720)
	_build()


# ---------------------------------------------------------------------------------------------
# Public API — used by Teleporter
# ---------------------------------------------------------------------------------------------

## True while a text field has the keyboard. PlayerClient reads this (through the screen) to stop the
## game acting on what is being typed: most gameplay POLLS the Input singleton, which a focused
## LineEdit cannot consume, so typing "1750" into the height would otherwise equip the mining tool.
func is_typing() -> bool:
	for field: LineEdit in [_filter, _lon, _lat, _height]:
		if field != null and field.has_focus():
			return true
	return false


## Screen view contract (ScreenLock): what its user is looking at, for the players watching.
func view_state() -> Dictionary:
	build()  # built on first need, whoever asks (Teleporter._build_ui, a watcher, a test)
	return {"system": _system, "body": _body_key, "filter": _filter.text, "lon": _lon.text,
			"lat": _lat.text, "height": _height.text, "mode": _mode.selected,
			"station": _picked_station.label if _picked_station != null else "", "status": _status.text,
			"open": _open_headings()}


## The headings of the destination tree that are unfolded, by their text.
func _open_headings() -> Array:
	var out: Array = []
	var root: TreeItem = _dest_list.get_root()
	for heading: TreeItem in (root.get_children() if root != null else []):
		if not heading.collapsed:
			out.append(heading.get_text(0))
	return out


## Screen view contract (ScreenLock): show what the user of this teleporter is looking at. The lists
## are rebuilt only when the system, the body or the filter changed (the view is repeated every second).
func apply_view_state(view: Dictionary) -> void:
	build()
	var system := str(view.get("system", ""))
	if system != "" and system != _system:
		for i: int in range(_system_list.item_count):
			if str(_system_list.get_item_metadata(i)) == system:
				_system_list.select(i)
				_on_system_picked(i)
	var body := str(view.get("body", ""))
	if body != "" and body != _body_key:
		for i: int in range(_body_list.item_count):
			if str(_body_list.get_item_metadata(i)) == body:
				_body_list.select(i)
				_on_body_picked(i)
	if str(view.get("filter", "")) != _filter.text:
		_filter.text = str(view.get("filter", ""))
		_apply_filter()
	_lon.text = str(view.get("lon", ""))
	_lat.text = str(view.get("lat", ""))
	_height.text = str(view.get("height", ""))
	_mode.select(clampi(int(view.get("mode", 0)), 0, _mode.item_count - 1))
	var station := str(view.get("station", ""))
	_picked_station = null
	for dest: TeleportDestination in _all_dests:
		if station != "" and dest.label == station and dest.is_station():
			_picked_station = dest
	_status.text = str(view.get("status", ""))
	var open: Array = view.get("open") if view.get("open") is Array else []
	var root: TreeItem = _dest_list.get_root()
	for heading: TreeItem in (root.get_children() if root != null else []):
		heading.collapsed = not open.has(heading.get_text(0))


func set_enabled(on: bool) -> void:
	_enabled = on
	_refresh_buttons()
	if not on:
		_say("Teleporter switched off (Globals.ENABLED_DEV_TOOLS).", WARN)


func load_systems(systems: PackedStringArray, preferred: String) -> void:
	build()  # built on first need, whoever asks (Teleporter._build_ui, a watcher, a test)
	_system_list.clear()
	var pick: int = 0
	for i: int in range(systems.size()):
		_system_list.add_item(systems[i].capitalize())
		_system_list.set_item_metadata(i, systems[i])
		if systems[i] == preferred:
			pick = i
	if _system_list.item_count == 0:
		_say("No system scenes found under %s." % SystemScenes.SYSTEMS_ROOT, WARN)
		return
	_system_list.select(pick)
	_on_system_picked(pick)


# ---------------------------------------------------------------------------------------------
# Interaction
# ---------------------------------------------------------------------------------------------

func _on_system_picked(index: int) -> void:
	_system = str(_system_list.get_item_metadata(index))
	_body_list.clear()
	var rows: Array[Dictionary] = TeleportCatalog.bodies(_system)
	for i: int in range(rows.size()):
		# Moons are indented under their planet: the list is already sorted parent-first, so the
		# indent alone carries the hierarchy without a second widget. The mark tells a planet (○), a
		# moon (●) and a giant (◌) apart.
		var prefix: String = "    " if rows[i]["is_moon"] else ""
		_body_list.add_item("%s%s  %s" % [prefix, TeleportCatalog.body_mark(rows[i]), rows[i]["label"]])
		_body_list.set_item_metadata(i, str(rows[i]["key"]))
	if _body_list.item_count > 0:
		var first: int = TeleportCatalog.preferred_body_index(rows)
		_body_list.select(first)
		_body_list.ensure_current_is_visible()
		_on_body_picked(first)


func _on_body_picked(index: int) -> void:
	_body_key = str(_body_list.get_item_metadata(index))
	_picked_station = null  # a station of the body just left must not be what TELEPORT sends next
	_all_dests = TeleportCatalog.destinations(_body_key)
	_apply_filter()


## The destinations by heading (TeleportCatalog.grouped), each heading a folded row with its arrow:
## a click opens it, and so does activating it from the keyboard or a gamepad (it is selectable, or a
## pad could never reach a destination under a folded heading). A filter being typed opens every
## heading, so what it found is in sight.
func _apply_filter() -> void:
	_shown_dests = TeleportCatalog.filter(_all_dests, _filter.text)
	_dest_list.clear()
	var root: TreeItem = _dest_list.create_item()
	var filtering: bool = _filter.text.strip_edges() != ""
	for group: Array in TeleportCatalog.grouped(_shown_dests):
		var dests: Array[TeleportDestination] = group[1]
		var heading: TreeItem = _dest_list.create_item(root)
		heading.set_text(0, "%s  (%d)" % [tr(str(group[0])), dests.size()])
		heading.set_custom_color(0, ACCENT)
		heading.collapsed = not filtering
		for dest: TeleportDestination in dests:
			var row: TreeItem = _dest_list.create_item(heading)
			var label: String = dest.label
			if dest.detail != "":
				label += "   —   %s" % dest.detail
			row.set_text(0, label)
			row.set_metadata(0, dest)
	var poi_count: int = 0
	for dest: TeleportDestination in _all_dests:
		if dest.kind in [TeleportDestination.Kind.POI, TeleportDestination.Kind.SIGHT]:
			poi_count += 1
	if poi_count == 0:
		# Said plainly, because it is the normal case: nearly every body has no POI at all, and an empty list with no explanation reads as a bug.
		_say("%s has no surveyed POI — the entries below are computed for any body." % _body_key, DIM)
	else:
		_say("%d POI on %s." % [poi_count, _body_key], DIM)


func _on_dest_picked() -> void:
	var row: TreeItem = _dest_list.get_selected()
	var dest: TeleportDestination = row.get_metadata(0) if row != null else null
	if dest == null:
		return
	if dest.is_station():
		_picked_station = dest
		for field: LineEdit in [_lon, _lat, _height]:
			field.text = ""
		_say("%s. Players only: vehicles in the cabin stay behind." % dest.label, DIM)
		return
	_picked_station = null
	_lon.text = "%.5f" % dest.lon
	_lat.text = "%.5f" % dest.lat
	_height.text = "%.1f" % dest.height
	_mode.select(0 if dest.height_mode == TeleportDestination.Height.GROUND else 1)
	_say(dest.describe(), DIM)


func _on_go_pressed() -> void:
	if not _enabled:
		return
	var dest: TeleportDestination = _typed_destination()
	if dest == null:
		return
	release_fields()
	teleport_requested.emit(dest.to_payload())
	_say("Sent: %s" % dest.describe(), ACCENT)


## What the fields currently describe, or null with the reason shown on screen.
func _typed_destination() -> TeleportDestination:
	if _body_key == "":
		_say("Pick a body first.", WARN)
		return null
	if _picked_station != null and _lon.text == "" and _lat.text == "" and _height.text == "":
		return _picked_station
	var picked: TreeItem = _dest_list.get_selected()
	var from_list: TeleportDestination = picked.get_metadata(0) if picked != null else null
	var dest: TeleportDestination = TeleportDestination.new(
			from_list.label if from_list != null else "Manual",
			_body_key,
			_to_float(_lon.text), _to_float(_lat.text), _to_float(_height.text),
			TeleportDestination.Height.GROUND if _mode.selected == 0 \
					else TeleportDestination.Height.SEA,
			TeleportDestination.Kind.MANUAL)
	if not dest.is_valid():
		_say("Longitude must be -180..180, latitude -90..90.", WARN)
		return null
	return dest


## Give the keyboard back to the game. Called by the cabin when Escape is pressed, and by the
## buttons once a trip is sent.
func release_fields() -> void:
	for field: LineEdit in [_filter, _lon, _lat, _height]:
		if field != null and field.has_focus():
			field.release_focus()


func _refresh_buttons() -> void:
	if _go_button != null:
		_go_button.disabled = not _enabled


func _say(message: String, colour: Color) -> void:
	if _status == null:
		return
	_status.text = message
	_status.add_theme_color_override("font_color", colour)


static func _to_float(text: String) -> float:
	var trimmed: String = text.strip_edges().replace(",", ".")
	return float(trimmed) if trimmed.is_valid_float() else NAN


# ---------------------------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------------------------

func _build() -> void:
	var bg := StyleBoxFlat.new()
	bg.bg_color = BG_COLOR
	bg.set_border_width_all(2)
	bg.border_color = ACCENT * Color(1, 1, 1, 0.5)
	add_theme_stylebox_override("panel", bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 28)
	add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	margin.add_child(column)

	column.add_child(_title("TELEPORTER"))

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(columns)

	_system_list = ItemList.new()
	columns.add_child(_titled_column("SYSTEM", _system_list, 1))
	_system_list.item_selected.connect(_on_system_picked)

	_body_list = ItemList.new()
	columns.add_child(_titled_column("BODY", _body_list, 2))
	_body_list.item_selected.connect(_on_body_picked)

	_filter = _filter_field()
	_dest_list = Tree.new()
	_dest_list.hide_root = true
	_dest_list.item_selected.connect(_on_dest_picked)
	_dest_list.item_activated.connect(_on_dest_activated)
	# A click anywhere on a heading opens or closes it, not only on its arrow.
	_dest_list.gui_input.connect(_on_dest_list_input)
	columns.add_child(_titled_column("DESTINATION", _dest_list, 3, _filter))

	column.add_child(_coordinate_row())

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(0, 48)
	column.add_child(_status)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 14)
	column.add_child(buttons)
	_go_button = Button.new()
	_go_button.text = "TELEPORT"
	_go_button.custom_minimum_size = Vector2(260, 64)
	_go_button.pressed.connect(_on_go_pressed)
	buttons.add_child(_go_button)
	_refresh_buttons()


func _coordinate_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_lon = _number_field("longitude")
	_lat = _number_field("latitude")
	_height = _number_field("height (m)")
	row.add_child(_label("LON", DIM))
	row.add_child(_lon)
	row.add_child(_label("LAT", DIM))
	row.add_child(_lat)
	row.add_child(_label("HEIGHT", DIM))
	row.add_child(_height)
	_mode = OptionButton.new()
	_mode.add_item("above ground")
	_mode.add_item("above sea level")
	row.add_child(_mode)
	return row


## The destinations' filter, made to be seen: framed in the accent colour, saying what it does. Players
## did not notice the plain field over the list (2026-10-13).
func _filter_field() -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = tr("%%TELEPORT_FILTER_HINT")
	field.custom_minimum_size = Vector2(0, 44)
	field.clear_button_enabled = true
	for state: String in ["normal", "focus"]:
		var frame := StyleBoxFlat.new()
		frame.bg_color = Color(0.10, 0.11, 0.14)
		frame.border_color = ACCENT if state == "focus" else ACCENT * Color(1, 1, 1, 0.6)
		frame.set_border_width_all(2)
		frame.set_corner_radius_all(4)
		frame.content_margin_left = 10
		frame.content_margin_right = 10
		field.add_theme_stylebox_override(state, frame)
	field.text_changed.connect(func(_t: String) -> void: _apply_filter())
	field.text_submitted.connect(func(_t: String) -> void: _on_go_pressed())
	return field


## Enter / A on a row: a heading opens or closes, a destination is the jump.
func _on_dest_activated() -> void:
	var row: TreeItem = _dest_list.get_selected()
	if row != null and row.get_child_count() > 0:
		row.collapsed = not row.collapsed
		return
	_on_dest_picked()
	_on_go_pressed()


## A left click on a heading opens or closes it (the click is taken: it neither selects nor activates).
func _on_dest_list_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_LEFT:
		return
	var item: TreeItem = _dest_list.get_item_at_position(click.position)
	if item != null and item.get_child_count() > 0:
		item.collapsed = not item.collapsed
		_dest_list.accept_event()


func _number_field(placeholder: String) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.custom_minimum_size = Vector2(190, 44)
	field.text_submitted.connect(func(_t: String) -> void: _on_go_pressed())
	return field


func _titled_column(title: String, list: Control, stretch: int,
		extra: Control = null) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_stretch_ratio = float(stretch)
	box.add_theme_constant_override("separation", 10)
	box.add_child(_label(title, ACCENT))
	if extra != null:
		box.add_child(extra)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if list is ItemList:
		(list as ItemList).allow_reselect = true
	box.add_child(list)
	return box


func _title(text: String) -> Label:
	var label := _label(text, ACCENT)
	label.add_theme_font_size_override("font_size", 34)
	return label


func _label(text: String, colour: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", colour)
	if ResourceLoader.exists(FONT_PATH):
		label.add_theme_font_override("font", load(FONT_PATH))
	return label
