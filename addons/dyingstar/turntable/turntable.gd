@tool
extends VBoxContainer

## Asset TurnTable: the DyingStar plugin's main screen to inspect and validate a 3D asset before it enters the
## game. Opened from the asset library ("Open in TurnTable") or from its own tab; it shows one model or 3D
## scene on a turntable, with guides, and lets the reader turn, frame and look at it from named views.
##
## This node only puts the parts together and loads the asset; each part is its own file:
##   turntable_stage.gd    the 3D view (the library's stage, with a turntable)
##   turntable_camera.gd   mouse and keys on the view
##   turntable_gizmos.gd   grid, axes, bounding box, pivot, dimensions
##   asset_browser.gd      the library's models, to go from one to the next
##   asset_report.gd       what the asset is made of (pure)
##   inspector_panel.gd    that report, in tabs
##   turntable_view_modes.gd  wireframe, normals, faces, materials, UV checker… on the copy only
##   turntable_parts.gd    one level of detail forced, decals and collision meshes on or off, on the copy only
##   turntable_lighting.gd the game's sky and sun (scenes/common/game_look.gd), and inspection lightings
##   quality_rules.gd / quality_check.gd / quality_panel.gd  the automatic check and its "Quality" tab
##   review_store.gd / review_service.gd / review_client.gd  the asset's review, kept in the Discord forum of
##                         asset reviews through service-social, and the reviewer's account
##   review_panel.gd / turntable_capture.gd  the review bar and its captures
##
## Nothing is ever written to the asset: it is loaded like the library loads a preview (on a thread, its
## scripts taken off, asset_thumbnailer.gd), and a load that froze the editor once is never tried again.

const Stage := preload("res://addons/dyingstar/turntable/turntable_stage.gd")
const Gizmos := preload("res://addons/dyingstar/turntable/turntable_gizmos.gd")
const CameraInput := preload("res://addons/dyingstar/turntable/turntable_camera.gd")
const Browser := preload("res://addons/dyingstar/turntable/asset_browser.gd")
const Loader := preload("res://addons/dyingstar/asset_library/asset_thumbnailer.gd")
const Units := preload("res://addons/dyingstar/turntable/turntable_units.gd")
const Report := preload("res://addons/dyingstar/turntable/asset_report.gd")
const ViewModes := preload("res://addons/dyingstar/turntable/turntable_view_modes.gd")
const Inspector := preload("res://addons/dyingstar/turntable/inspector_panel.gd")
const Lighting := preload("res://addons/dyingstar/turntable/turntable_lighting.gd")
const Rules := preload("res://addons/dyingstar/turntable/quality_rules.gd")
const Check := preload("res://addons/dyingstar/turntable/quality_check.gd")
const QualityPanel := preload("res://addons/dyingstar/turntable/quality_panel.gd")
const Store := preload("res://addons/dyingstar/turntable/review_store.gd")
const ReviewPanel := preload("res://addons/dyingstar/turntable/review_panel.gd")
const ReviewService := preload("res://addons/dyingstar/turntable/review_service.gd")
const ReviewClient := preload("res://addons/dyingstar/turntable/review_client.gd")
const AssetCredit := preload("res://addons/dyingstar/turntable/asset_credit.gd")
const CreditDialog := preload("res://addons/dyingstar/turntable/credit_dialog.gd")
const Lineage := preload("res://addons/dyingstar/asset_library/asset_lineage.gd")
const MaterialSource := preload("res://addons/dyingstar/turntable/material_source.gd")
const Capture := preload("res://addons/dyingstar/turntable/turntable_capture.gd")
const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")
const Parts := preload("res://addons/dyingstar/turntable/turntable_parts.gd")
const MaterialPreview := preload("res://addons/dyingstar/turntable/material_preview.gd")

## An asset was put on the turntable (its path), or the turntable emptied ("").
signal asset_opened(path: String)

## Backgrounds behind the asset: name, colour, whether the game lighting's sky shows instead. The grey is an 18 %
## grey card.
const BACKGROUNDS := [
	["Backdrop: game sky", Color(0.08, 0.078, 0.075), true],
	["Backdrop: dark", Color(0.08, 0.078, 0.075), false],
	["Backdrop: grey card (18 %)", Color(0.46, 0.46, 0.46), false],
	["Backdrop: white", Color(0.82, 0.82, 0.82), false],
]
## The turntable's speed range, degrees per second (negative: the other way).
const MAX_SPIN_DEG := 120.0

## Returns the library's model and scene entries (handed in by the plugin).
var library_entries: Callable:
	set(value):
		library_entries = value
		if _browser != null:
			_browser.provider = value

var _path := ""
var _stage: Stage
var _view: SubViewportContainer
var _gizmos: Gizmos
var _browser: Browser
var _loader: Loader
var _title: Label
var _status: Label
var _spin: Button
var _spin_speed: HSlider
var _guides: MenuButton
var _modes: ViewModes
var _mode_picker: OptionButton
var _inspector: Inspector
var _lighting: Lighting
var _sun_row: Array[Control] = []
var _quality: QualityPanel
var _review: ReviewPanel
var _parts: Parts
var _lod_picker: OptionButton
var _decals: CheckButton
var _collisions: CheckButton
## The dimensions guide's switch in the wireframe views and in the others (ViewModes.WIREFRAMES): their labels
## sit on the lines a wireframe is read for, so those views start without them; the Guides menu brings them back.
var _dimensions_in := {true: false, false: true}
var _wire_view := false
## The asset's report (asset_report.read), {} with nothing on show.
var _report: Dictionary = {}
## The quality check's issues for the asset on show.
var _issues: Array = []
## The asset's review (review_service.record_of), {} with nothing on show.
var _record: Dictionary = {}
var _reviews: ReviewClient
## The asset's credit in the toolbar (AssetCredit.status_of), and the window that edits it.
var _credit: Button
var _credit_status: Dictionary = {}
var _credit_dialog: CreditDialog
## What a tool makes of the asset, or what it was made from (asset_lineage.gd), and the other file to open.
var _lineage: Button
var _lineage_other := ""
## Shown for a model with no material of its own; opens the first scene that dresses it.
var _no_material: Button
var _dressing_scene := ""
## A message is on its way to the forum: no second one meanwhile.
var _sending := false


func _ready() -> void:
	if get_child_count() > 0:
		return
	name = "TurnTable"
	# The editor would translate a few words of our own and leave the rest: the tool stays in English like the
	# rest of the plugin.
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_loader = Loader.new()
	add_child(_loader)
	_build()


## Put the model or 3D scene at [param path] on the turntable; a material, on the preview bust
## (material_preview.gd).
func open(path: String) -> void:
	_path = path
	_browser.set_current(path)
	_title.text = path.get_file()
	_title.tooltip_text = path
	_say("Loading %s…" % path.get_file())
	var material: Material = null
	var model := path
	if MaterialPreview.is_material(path):
		material = await _loader.load_asset(path) as Material
		if _path != path:
			return
		if material == null:
			_stage.clear()
			_say("%s cannot be shown: it holds no material." % path)
			asset_opened.emit("")
			return
		model = MaterialPreview.PREVIEW_MODEL
	var node: Node3D = await _loader.stage_node(model)
	if _path != path:  # another asset was asked for meanwhile
		if node != null:
			node.free()
		_loader.settle(model)
		return
	if node == null:
		_stage.clear()
		_say("%s cannot be shown: not a 3D model or scene, too large, or it stopped the editor once." % model)
		asset_opened.emit("")
		return
	if material != null:
		MaterialPreview.dress(node, material)
	_stage.show_node(node)
	_loader.settle(model)
	if material != null:
		_say("%s on the preview bust: rounded forms and sharp edges. It follows the bust's UVs, not its tile size."
				% path.get_file())
	else:
		_say(Units.UNIT_NOTE)
	asset_opened.emit(path)


## The asset on show, or "".
func current_path() -> String:
	return _path


## What the asset on show is made of (asset_report.read), {} with nothing on show.
func report() -> Dictionary:
	return _report


func _build() -> void:
	# The view first: the toolbar's view modes and the inspector's swatches read what it builds.
	var view := _build_view()
	add_child(_build_toolbar())
	add_child(_build_lighting_bar())
	var columns := HSplitContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(columns)
	_browser = Browser.new()
	_browser.provider = library_entries
	_browser.asset_chosen.connect(open)
	_browser.message.connect(_say)
	columns.add_child(_browser)
	var right := HSplitContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(view)
	_inspector = Inspector.new()
	_inspector.colour_of = _modes.colour_of
	_inspector.material_picked.connect(func(material: Material) -> void: _modes.pick_material(material))
	right.add_child(_inspector)
	_quality = QualityPanel.new()
	_quality.rules_file_requested.connect(_write_rules_file)
	_inspector.tabs().add_child(_quality)
	columns.add_child(right)
	_review = ReviewPanel.new()
	_review.decision_requested.connect(_on_decision)
	_review.comment_requested.connect(_on_comment)
	_review.capture_requested.connect(_on_capture)
	_review.shot_opened.connect(func(path: String) -> void: OS.shell_open(ProjectSettings.globalize_path(path)))
	_review.account_requested.connect(_on_account_requested)
	add_child(_review)
	_reviews = ReviewClient.new()
	_reviews.record_ready.connect(_on_record_ready)
	_reviews.account_changed.connect(_show_account)
	_reviews.account_changed.connect(_on_account_changed)
	_reviews.message.connect(_notify)
	add_child(_reviews)
	_reviews.restore.call_deferred()
	_status = Label.new()
	_status.modulate.a = 0.7
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # a long message wraps, never widens the editor
	_status.text = "Pick a model in the list, or use \"Open in TurnTable\" in the asset library."
	add_child(_status)


func _build_view() -> Control:
	_view = SubViewportContainer.new()
	_view.stretch = true
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_view.focus_mode = Control.FOCUS_CLICK
	_view.mouse_default_cursor_shape = Control.CURSOR_DRAG
	_view.gui_input.connect(_on_view_input)
	_stage = Stage.new()
	_stage.msaa_3d = Viewport.MSAA_4X
	_view.add_child(_stage)
	_gizmos = Gizmos.new()
	_stage.add_child(_gizmos)
	_gizmos.attach_to(_stage.table())
	_modes = ViewModes.new(_stage)
	_parts = Parts.new(_stage)
	_lighting = Lighting.new(_stage)
	_lighting.set_backdrop(BACKGROUNDS[0][1], BACKGROUNDS[0][2])
	_stage.asset_shown.connect(_on_asset_shown)
	_stage.asset_cleared.connect(_on_asset_cleared)
	var hint := Label.new()
	# The lens it looks through, said: the game's reference (ADR 0032), the one a player sees an asset by.
	hint.text = "%s  |  FOV %d° vertical" % [CameraInput.HINT, roundi(_stage.camera().fov)]
	hint.modulate.a = 0.55
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 8)
	_view.add_child(hint)
	return _view


func _build_toolbar() -> Control:
	# A row that wraps: on one line, the two bars asked more width than a 1080p screen leaves between the editor's
	# docks, and the editor grew past the screen (its bottom out of sight).
	var bar := HFlowContainer.new()
	_title = Label.new()
	_title.text = "No asset"
	_title.custom_minimum_size.x = 220 * _scale()
	_title.clip_text = true
	bar.add_child(_title)
	_credit = Button.new()
	_credit.flat = true
	_credit.visible = false
	_credit.pressed.connect(_on_credit_pressed)
	bar.add_child(_credit)
	_lineage = Button.new()
	_lineage.flat = true
	_lineage.visible = false
	_lineage.modulate = Color(0.6, 0.8, 1.0)
	_lineage.pressed.connect(func() -> void:
		if _lineage_other != "":
			open(_lineage_other))
	bar.add_child(_lineage)
	_no_material = Button.new()
	_no_material.flat = true
	_no_material.visible = false
	_no_material.modulate = Color(0.98, 0.72, 0.25)
	_no_material.pressed.connect(func() -> void:
		if _dressing_scene != "":
			open(_dressing_scene))
	bar.add_child(_no_material)
	bar.add_child(VSeparator.new())
	_spin = Button.new()
	_spin.toggle_mode = true
	_spin.text = "Turn"
	_spin.tooltip_text = "Turn the asset on the turntable (the light stays)."
	_spin.icon = _icon(&"Play")
	_spin.toggled.connect(func(on: bool) -> void:
		_stage.spinning = on
		_spin.icon = _icon(&"Pause" if on else &"Play"))
	bar.add_child(_spin)
	_spin_speed = HSlider.new()
	_spin_speed.min_value = -MAX_SPIN_DEG
	_spin_speed.max_value = MAX_SPIN_DEG
	_spin_speed.step = 5.0
	_spin_speed.value = Stage.DEFAULT_SPIN_DEG
	_spin_speed.custom_minimum_size.x = 110 * _scale()
	_spin_speed.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_spin_speed.tooltip_text = "Turntable speed, degrees per second (left: the other way)."
	_spin_speed.value_changed.connect(func(value: float) -> void: _stage.spin_speed_deg = value)
	bar.add_child(_spin_speed)
	var reset := Button.new()
	reset.text = "0°"
	reset.tooltip_text = "Put the turntable back at its start."
	reset.pressed.connect(func() -> void: _stage.set_angle(0.0))
	bar.add_child(reset)
	bar.add_child(VSeparator.new())
	for view: Array in [[&"front", "Front"], [&"right", "Side"], [&"top", "Top"], [&"three_quarter", "3/4"]]:
		var button := Button.new()
		button.text = view[1]
		button.flat = true
		button.pressed.connect(_stage_look.bind(view[0]))
		bar.add_child(button)
	var frame := Button.new()
	frame.text = "Frame"
	frame.icon = _icon(&"ZoomReset")
	frame.tooltip_text = "Frame the whole asset again (F)."
	frame.pressed.connect(func() -> void: _stage.frame())
	bar.add_child(frame)
	bar.add_child(VSeparator.new())
	_guides = MenuButton.new()
	_guides.text = "Guides"
	_guides.flat = false
	var popup := _guides.get_popup()
	popup.hide_on_checkable_item_selection = false
	for guide: StringName in Gizmos.ALL:
		popup.add_check_item(String(guide).capitalize())
		popup.set_item_metadata(popup.item_count - 1, guide)
	popup.about_to_popup.connect(_sync_guides_menu)
	popup.index_pressed.connect(_on_guide_pressed)
	bar.add_child(_guides)
	_mode_picker = OptionButton.new()
	for index in ViewModes.MODES.size():
		var mode: Array = ViewModes.MODES[index]
		_mode_picker.add_item(mode[1])
		_mode_picker.set_item_metadata(index, mode[0])
		_mode_picker.set_item_tooltip(index, ViewModes.HELP[mode[0]])
	_mode_picker.tooltip_text = "How the asset is drawn: as in the game, or a technical view (nothing is written to it)."
	_mode_picker.item_selected.connect(func(index: int) -> void: _on_mode_picked(_mode_picker.get_item_metadata(index)))
	bar.add_child(_mode_picker)
	var background := OptionButton.new()
	background.tooltip_text = "What stands behind the asset."
	for entry: Array in BACKGROUNDS:
		background.add_item(entry[0])
	background.item_selected.connect(func(index: int) -> void:
		_lighting.set_backdrop(BACKGROUNDS[index][1], BACKGROUNDS[index][2]))
	bar.add_child(background)
	return bar


## The second row: how the asset is lit. The game's daylight first (planet, height and bearing of its star),
## then the inspection lightings; every change rebuilds the stage's own lighting, nothing else.
func _build_lighting_bar() -> Control:
	var bar := HFlowContainer.new()  # wraps, as the toolbar does
	var title := Label.new()
	title.text = "Lighting"
	bar.add_child(title)
	var picker := OptionButton.new()
	for index in Lighting.MODES.size():
		picker.add_item(Lighting.MODES[index][1])
		picker.set_item_metadata(index, Lighting.MODES[index][0])
		picker.set_item_tooltip(index, Lighting.MODES[index][2])
	picker.tooltip_text = Lighting.MODES[0][2]
	bar.add_child(picker)
	var planet := OptionButton.new()
	planet.tooltip_text = "Whose air the sun crosses: the planet's atmosphere profile (scenes/planet/atmospheres/)."
	for index in Lighting.profiles().size():
		var entry: Array = Lighting.profiles()[index]
		planet.add_item(entry[1])
		planet.set_item_metadata(index, entry[0])
	planet.item_selected.connect(func(index: int) -> void: _lighting.set_profile(planet.get_item_metadata(index)))
	bar.add_child(planet)
	var elevation := _labelled_slider(bar, "Sun height", -10.0, 90.0, Lighting.DEFAULT_ELEVATION,
			"Height of the star above the horizon, degrees (0: sunrise or sunset, under 0: after sunset).")
	elevation.value_changed.connect(func(value: float) -> void:
		_lighting.elevation_deg = value
		_lighting.apply())
	var azimuth := _labelled_slider(bar, "Bearing", 0.0, 360.0, Lighting.DEFAULT_AZIMUTH,
			"Where the star stands around the asset, degrees.")
	azimuth.value_changed.connect(func(value: float) -> void:
		_lighting.azimuth_deg = value
		_lighting.apply())
	var shadows := CheckButton.new()
	shadows.text = "Shadows"
	shadows.button_pressed = true
	shadows.toggled.connect(func(on: bool) -> void:
		_lighting.shadows = on
		_lighting.apply())
	bar.add_child(shadows)
	_sun_row = [planet, elevation.get_meta(&"label"), elevation, azimuth.get_meta(&"label"), azimuth]
	picker.item_selected.connect(func(index: int) -> void:
		_lighting.mode = picker.get_item_metadata(index)
		picker.tooltip_text = Lighting.MODES[index][2]
		_lighting.apply()
		_show_sun_controls(_lighting.mode == Lighting.GAME))
	# What of the asset is drawn: on this row, the first one is full.
	bar.add_child(VSeparator.new())
	_lod_picker = OptionButton.new()
	_lod_picker.item_selected.connect(func(index: int) -> void: _on_lod_picked(_lod_picker.get_item_metadata(index)))
	bar.add_child(_lod_picker)
	_decals = CheckButton.new()
	_decals.text = "Decals"
	_decals.button_pressed = true
	_decals.toggled.connect(func(on: bool) -> void: _parts.set_decals(on))
	bar.add_child(_decals)
	_collisions = CheckButton.new()
	_collisions.text = "Collisions"
	_collisions.toggled.connect(func(on: bool) -> void: _parts.set_collisions(on))
	bar.add_child(_collisions)
	_show_parts()
	return bar


## The level picker, the decals and the collisions switches, for the asset on show.
func _show_parts() -> void:
	_lod_picker.clear()
	_lod_picker.add_item("LOD: as in the game")
	_lod_picker.set_item_metadata(0, Parts.AUTO)
	_lod_picker.select(0)
	var triangles: Dictionary = _report.get("lods", {})
	for level in _parts.levels():
		_lod_picker.add_item("LOD%d (%s triangles)" % [level, Inspector.thousands(triangles.get(level, 0))])
		_lod_picker.set_item_metadata(_lod_picker.item_count - 1, level)
		if level == _parts.level():
			_lod_picker.select(_lod_picker.item_count - 1)
	_lod_picker.disabled = _parts.levels().is_empty()
	_lod_picker.tooltip_text = ("Show one level of detail at any distance (meshes named _LOD0 … _LOD3), or let the "
			+ "distance pick it as in the game." if not _parts.levels().is_empty()
			else "No level of detail named _LOD0 … _LOD3 in this asset: the engine's own LODs, if any, act as in the game.")
	_decals.disabled = not _parts.has_decals()
	_decals.set_pressed_no_signal(_parts.decals_shown())
	_decals.tooltip_text = ("Show or hide the asset's decals (logos, markings projected on its surfaces)."
			if _parts.has_decals() else "This asset has no decal.")
	_collisions.disabled = not _parts.has_collisions()
	_collisions.set_pressed_no_signal(_parts.collisions_shown())
	_collisions.tooltip_text = ("Show or hide the asset's collision meshes (named Col_… or …-colonly): the game hides "
			+ "them or turns them into shapes." if _parts.has_collisions() else "This asset has no collision mesh.")


func _on_lod_picked(level: int) -> void:
	_parts.set_level(level)
	if level == Parts.AUTO:
		_say("Levels of detail as in the game: picked by distance.")
	else:
		_say("LOD%d shown at any distance: %s triangles." % [level,
				Inspector.thousands(_report.get("lods", {}).get(level, 0))])


func _on_mode_picked(mode: StringName) -> void:
	_modes.set_mode(mode)
	_lighting.true_colour = ViewModes.TRUE_COLOUR.has(mode)
	_lighting.apply()
	_mode_picker.tooltip_text = ViewModes.HELP[mode]
	var wire := ViewModes.WIREFRAMES.has(mode)
	if wire != _wire_view:
		_dimensions_in[_wire_view] = _gizmos.is_shown(Gizmos.DIMENSIONS)
		_gizmos.set_shown(Gizmos.DIMENSIONS, _dimensions_in[wire])
		_wire_view = wire


## The planet and the star's height and bearing only mean something for the game lighting.
func _show_sun_controls(on: bool) -> void:
	for control in _sun_row:
		control.visible = on


func _labelled_slider(bar: Container, caption: String, low: float, high: float, start: float,
		tip: String) -> HSlider:
	var label := Label.new()
	label.text = caption
	label.tooltip_text = tip
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.add_child(label)
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = 1.0
	slider.value = start
	slider.tooltip_text = tip
	slider.custom_minimum_size.x = 120 * _scale()
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.set_meta(&"label", label)  # shown and hidden with it
	bar.add_child(slider)
	return slider


func _on_asset_shown(node: Node3D, bounds: AABB) -> void:
	_gizmos.fit(bounds)
	_lighting.fit(bounds)
	# Read first: a view mode lays its own materials on the copy, and the report must see the asset's.
	_report = Report.read(node)
	_modes.take(node)
	_parts.take(node)
	_show_parts()
	_inspector.show_report(_report)
	if MaterialPreview.is_material(_path):
		# The quality check and the review judge a model: the bust under a material is not one. Its credit is the
		# material's own, read from its manifest.
		_issues = []
		_show_issues()
		_show_credit()
		_record = {}
		_show_record()
		return
	_issues = Check.check(_report, Rules.load_rules(), _facts(_path))
	_show_issues()
	_show_credit()
	_show_lineage()
	_show_material_source()
	_record = ReviewService.offline_record(_path, ReviewPanel.READING)
	_show_record()
	_reviews.load_record(_path)


func _on_asset_cleared() -> void:
	_modes.take(null)
	_parts.take(null)
	_report = {}
	_show_parts()
	_inspector.show_report(_report)
	_issues = []
	_show_issues()
	_credit.visible = false
	_lineage.visible = false
	_no_material.visible = false
	_record = {}
	_show_record()


## What the report cannot know about the file: its credit and its import settings.
func _facts(path: String) -> Dictionary:
	var facts := {
		"needs_credit": Catalog.needs_credit(path),
		"credit": Catalog.credit_source(path, func(folder: String) -> PackedStringArray:
				return DirAccess.get_files_at(folder)),
		"generate_lods": null,
	}
	var settings := ConfigFile.new()
	if settings.load(path + ".import") == OK and settings.has_section_key("params", "meshes/generate_lods"):
		facts["generate_lods"] = bool(settings.get_value("params", "meshes/generate_lods"))
	return facts


## The asset's credit in the toolbar: whose it is, missing (red), malformed (orange), or not asked (a scene).
func _show_credit() -> void:
	_credit_status = AssetCredit.status_of(_path, func(folder: String) -> PackedStringArray:
			return DirAccess.get_files_at(folder), func(file: String) -> String: return FileAccess.get_file_as_string(file))
	var file := String(_credit_status["file"])
	var authors := ", ".join(_credit_status["authors"] as PackedStringArray)
	_credit.visible = true
	_credit.disabled = false
	match _credit_status["state"]:
		AssetCredit.MISSING:
			_credit.text = "✖ No credit"
			_credit.modulate = Color(1.0, 0.45, 0.4)
			_credit.tooltip_text = "The asset has no credit file: the credits check fails on a pull request that " \
					+ "adds it. Click to add it."
		AssetCredit.MALFORMED:
			_credit.text = "⚠ Credit to fix"
			_credit.modulate = Color(0.98, 0.72, 0.25)
			_credit.tooltip_text = "%s, %s. Click to fix it." % [file, _credit_status["problem"]]
		AssetCredit.CREDITED:
			_credit.text = "✔ Credit: %s" % authors
			_credit.modulate = Color(0.55, 0.85, 0.6)
			_credit.tooltip_text = "%s. Click to add an author or fix it." % file
		AssetCredit.ELSEWHERE:
			_credit.text = "✔ Credit: %s" % (authors if authors != "" else file.get_file())
			_credit.modulate = Color(0.55, 0.85, 0.6)
			_credit.tooltip_text = "Credited by %s (a material's manifest or a library's licence). Click to show it." % file
			if file.get_file() == Catalog.MATERIAL_MANIFEST:
				_credit.tooltip_text = "Credited by the material's manifest (%s): its author is changed in Blender, " \
						% file + "Material > Dying Star Library > Metadata. Click to show the file."
				if _credit_status["problem"] != "":
					_credit.text = "⚠ Credit: %s" % authors
					_credit.modulate = Color(0.98, 0.72, 0.25)
					_credit.tooltip_text += "\nTo put in a credit form: %s" % _credit_status["problem"]
		_:
			var scene := _path.get_extension().to_lower() in ["tscn", "scn"]
			_credit.text = "Credit: from its models" if scene else "Credit: not asked (.%s)" % _path.get_extension()
			_credit.modulate = Color(1, 1, 1, 0.55)
			_credit.disabled = true
			_credit.tooltip_text = "The credits check asks a credit of the sounds, models (.glb, .blend…) and textures " \
					+ "under res://assets/. A scene's credits, or a .mesh's, are those of the models they come from."


## Whether the asset was made by a tool from another (edit that one) or is the source of one (run the tool after
## a change): read from the tools at each asset, a few dozen small scripts.
func _show_lineage() -> void:
	var said := Lineage.describe(_path, Lineage.scan())
	_lineage.visible = said["short"] != ""
	_lineage.text = said["short"]
	_lineage_other = String(said["other"])
	_lineage.tooltip_text = String(said["long"]) + ("\nClick to open %s." % _lineage_other.get_file()
			if _lineage_other != "" else "")
	_lineage.disabled = _lineage_other == ""


## A model exported with no material at all shows white here, as the file is: say so, and name the scene that
## lays its materials on it when there is one (the vehicle lift's), to open that one instead.
func _show_material_source() -> void:
	_dressing_scene = ""
	_no_material.visible = MaterialSource.has_no_material(_path)
	if not _no_material.visible:
		return
	var scenes := MaterialSource.scan(_path)
	if scenes.is_empty():
		_no_material.text = "⚠ No material"
		_no_material.disabled = true
		_no_material.tooltip_text = "This model was exported without any material, and no scene lays one on it: it " \
				+ "is white in the game too. Export it again from Blender with its materials (the library's mat_…)."
		return
	_dressing_scene = scenes[0]
	_no_material.disabled = false
	_no_material.text = "⚠ No material: see %s" % _dressing_scene.get_file()
	_no_material.tooltip_text = ("This model was exported without any material: its look is set in its scene%s (%s). "
			+ "Click to open %s.") % ["s" if scenes.size() > 1 else "", ", ".join(scenes), _dressing_scene.get_file()]


func _on_credit_pressed() -> void:
	if _credit_status.get("state") == AssetCredit.ELSEWHERE:
		EditorInterface.select_file(String(_credit_status["file"]))
		return
	if _credit_dialog == null:
		_credit_dialog = CreditDialog.new()
		_credit_dialog.saved.connect(_on_credit_saved)
		add_child(_credit_dialog)
	_credit_dialog.edit(_path, AssetCredit.file_to_edit(_path, _credit_status))


func _on_credit_saved(file: String) -> void:
	_show_credit()
	_issues = Check.check(_report, Rules.load_rules(), _facts(_path))
	_show_issues()
	EditorInterface.get_resource_filesystem().scan()
	_notify("Credit written: %s. The credits list (assets/credits.json) is rebuilt by the pull request's bot." % file,
			false)


func _show_issues() -> void:
	_quality.show_issues(_issues, FileAccess.file_exists(Rules.RULES_FILE), not _report.is_empty())
	var counts := Check.summary(_issues)
	var tab := _inspector.tabs().get_tab_idx_from_control(_quality)
	var flagged: int = counts["errors"] + counts["warnings"]
	_inspector.tabs().set_tab_title(tab, "Quality (%d)" % flagged if flagged > 0 else "Quality")


func _show_record() -> void:
	var changed := bool(_record.get("reviewed", false)) \
			and Store.changed_since_decision(_record, Store.fingerprint_of(_path))
	if not _record.is_empty():
		_record["shots"] = _waiting_shots(_path)
	_review.show_record(_record, changed, ReviewService.captures_dir(_path) if not _record.is_empty() else "")


func _on_record_ready(asset: String, record: Dictionary) -> void:
	if asset == _path and not _report.is_empty():
		_record = record
		_show_record()


func _show_account() -> void:
	_review.set_account({"signed_in": _reviews.is_signed_in(), "signing_in": _reviews.is_signing_in(),
			"name": _reviews.account_name(), "reviewer": _reviews.is_reviewer()})


## Signed in or out: the history of the asset on show may now be read, or not any more.
func _on_account_changed() -> void:
	if not _reviews.is_signing_in() and _path != "" and not _report.is_empty():
		_reviews.load_record(_path)


func _on_account_requested() -> void:
	if _reviews.is_signed_in() or _reviews.is_signing_in():
		_reviews.sign_out()
		_say("Signed out of the asset reviews.")
	else:
		_reviews.sign_in()


func _on_decision(status: StringName, text: String) -> void:
	var refused := validation_refused(status, _credit_status)
	if refused != "":
		_notify(refused, true)
		return
	await _send(status, text)


## Why [param status] cannot be written for an asset whose credit is [param credit] (AssetCredit.status_of), ""
## when it can: an asset is not Validated without its credit (the team's rule); a scene or a .mesh, whose credits
## are its models', is not asked for one.
static func validation_refused(status: StringName, credit: Dictionary) -> String:
	if status != Store.VALIDATED:
		return ""
	match credit.get("state"):
		AssetCredit.MISSING:
			return "Not Validated: the asset has no credit. Add it first (the credit button next to its name)."
		AssetCredit.MALFORMED:
			return "Not Validated: its credit has a line to fix (%s). Fix it first (the credit button next to its name)." \
					% credit.get("problem", "")
	return ""


func _on_comment(text: String) -> void:
	await _send(&"", text)


## Send a decision ([param status]) or a comment to the asset's post, with the captures waiting (the first
## ReviewService.CAPTURES_MAX), which are dropped here once sent.
func _send(status: StringName, text: String) -> void:
	if _record.is_empty() or _sending:
		return
	_sending = true
	var path := _path
	var shots := _waiting_shots(path).slice(0, ReviewService.CAPTURES_MAX)
	var captures: PackedStringArray = []
	for shot: Dictionary in shots:
		var bytes := FileAccess.get_file_as_bytes(ReviewService.captures_dir(path).path_join(shot["file"]))
		captures.append(Marshalls.raw_to_base64(bytes))
	_say("Writing to the forum…")
	var body := ReviewService.write_body(path, status, text, _issues, Store.fingerprint_of(path), _commit(), captures,
			ReviewService.authors_of(path))
	var written: bool = await _reviews.write(body)
	_sending = false
	if not written:
		return
	for shot: Dictionary in shots:
		DirAccess.remove_absolute(ReviewService.captures_dir(path).path_join(shot["file"]))
	if path == _path:
		_review.clear_comment()
		_show_record()


func _on_capture() -> void:
	if _record.is_empty():
		return
	var path := _path
	var file_name: String = await Capture.take(_stage, _gizmos, ReviewService.captures_dir(path))
	if file_name == "" or path != _path:
		_say("The capture could not be saved." if file_name == "" else "Capture saved (another asset is shown now).")
		return
	_say("Capture kept: it goes with the next comment or decision (History shows the captures waiting).")
	_show_record()


## The captures of [param asset] waiting to be sent, oldest first, as the review bar lists them.
func _waiting_shots(asset: String) -> Array:
	var folder := ReviewService.captures_dir(asset)
	var files := Array(DirAccess.get_files_at(folder)) if DirAccess.dir_exists_absolute(folder) else []
	files = files.filter(func(file: String) -> bool: return file.get_extension().to_lower() == "jpg")
	files.sort()
	return files.map(func(file: String) -> Dictionary:
		return {"file": file, "date": file.get_basename().replace("_", " "), "author": "",
				"note": "waiting: sent with the next message"})


## The game commit the asset was looked at on (git's HEAD), "" when git cannot tell.
func _commit() -> String:
	var output: Array = []
	if OS.execute("git", ["-C", ProjectSettings.globalize_path("res://"), "rev-parse", "HEAD"], output) != 0:
		return ""
	var commit := String(output[0]).strip_edges() if not output.is_empty() else ""
	return commit if commit.is_valid_hex_number() and commit.length() >= 7 else ""


func _write_rules_file() -> void:
	Store.ensure_root()
	var file := FileAccess.open(Rules.RULES_FILE, FileAccess.WRITE)
	if file == null:
		_say("Cannot write %s (%s)." % [Rules.RULES_FILE, error_string(FileAccess.get_open_error())])
		return
	file.store_string(Rules.template() + "\n")
	file.close()
	_say("Written: %s. Edit it to tune the rules; the check reads it each time an asset is shown." % Rules.RULES_FILE)
	_show_issues()


func _stage_look(view: StringName) -> void:
	_stage.look_from(view)


func _sync_guides_menu() -> void:
	var popup := _guides.get_popup()
	for index in popup.item_count:
		popup.set_item_checked(index, _gizmos.is_shown(popup.get_item_metadata(index)))


func _on_guide_pressed(index: int) -> void:
	var popup := _guides.get_popup()
	var guide: StringName = popup.get_item_metadata(index)
	_gizmos.set_shown(guide, not _gizmos.is_shown(guide))
	popup.set_item_checked(index, _gizmos.is_shown(guide))


func _on_view_input(event: InputEvent) -> void:
	if CameraInput.handle(_stage, event, _view.size.y):
		_view.accept_event()


func _say(text: String) -> void:
	if _status != null:
		_status.text = text


## Say [param text] on the status line and as an editor notification (bottom right), a warning when
## [param warning]: what the asset reviews answer (sign-in, writing) must not go unseen.
func _notify(text: String, warning: bool) -> void:
	_say(text)
	if Engine.is_editor_hint():
		EditorInterface.get_editor_toaster().push_toast(text,
				EditorToaster.SEVERITY_WARNING if warning else EditorToaster.SEVERITY_INFO)


func _icon(icon_name: StringName) -> Texture2D:
	if not Engine.is_editor_hint():
		return null
	var theme := EditorInterface.get_editor_theme()
	return theme.get_icon(icon_name, &"EditorIcons") if theme != null and theme.has_icon(icon_name, &"EditorIcons") else null


func _scale() -> float:
	return EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
