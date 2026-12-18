@tool
extends EditorPlugin

const MainPanel = preload("res://addons/dyingstar/main_panel.tscn")
const ServerPropsIO = preload("res://addons/dyingstar/server_props_io.gd")
const PropSyncInspector = preload("res://addons/dyingstar/prop_sync_inspector.gd")
const SharedMaterialRebuild = preload("res://addons/dyingstar/shared_material_rebuild.gd")
const AtmosphereProfiles = preload("res://addons/dyingstar/build_atmosphere_profiles.gd")
const BuildIdExport = preload("res://addons/dyingstar/build_id_export.gd")
const GarmentImporter = preload("res://addons/dyingstar/garment_importer.gd")

const ITEM_IMPORT := 0
const ITEM_EXPORT := 1
const ITEM_CLEAR := 2
const ITEM_UPDATE_DEFS := 3
const ITEM_VIEW_DEFS := 4
const ITEM_UPDATE_DEFS_LOCAL := 5
const ITEM_REBUILD_MATERIALS := 6
const ITEM_REBUILD_ATMOSPHERES := 7
const ITEM_DYINGSTAR_COLOURS := 8
const ITEM_RESTORE_COLOURS := 9
const ITEM_LIBRARY_AT_START := 10
const ITEM_TURNTABLE := 11

## The editor in the game's colours, those of dyingstar-game.com: its near-black warm background
## (--background) behind the docks, its amber (--primary) as the accent. The preset comes first:
## while it is a named one, the editor writes that preset's colours over the two below.
const EDITOR_COLOURS := {
	"interface/theme/follow_system_theme": false,
	"interface/theme/use_system_accent_color": false,
	"interface/theme/color_preset": "Custom",
	"interface/theme/base_color": Color("151413"),
	"interface/theme/accent_color": Color("ffba08"),
}
## In EDITOR_METADATA_SECTION: the developer's own colours, kept while the game's are in use, and
## whether the game's were given to this developer's editor once already.
const THEME_BACKUP_KEY := "editor_colours_before"
const COLOURS_GIVEN_KEY := "editor_colours_given_once"
## What each developer chooses for this plugin is kept in this section of the project's editor metadata
## (never committed).
const EDITOR_METADATA_SECTION := "dyingstar"
## In that section: whether the asset library opens when the editor starts. It does unless the
## developer unticks it in the menu.
const LIBRARY_AT_START_KEY := "asset_library_opens_at_start"

## Local horizonserver checkout, next to this project: the PRIMARY source of the network definitions
## (no network, same branch as the server you run). GitHub is the fallback when it is absent.
const HORIZON_PROPS_DIR := "../horizonserver/ds_genericprops/props"

## The asset library's panel (bottom panel tab "Library"). Loaded by path at start-up, not preloaded: if
## it fails to load, the menu and the importers of this plugin must still come up.
const ASSET_LIBRARY_PANEL := "res://addons/dyingstar/asset_library/asset_library_panel.gd"
## The Library button's icon: the first of these editor icons that this editor has.
const LIBRARY_ICONS: Array[StringName] = [&"AssetLib", &"ResourcePreloader", &"Filesystem", &"FileList"]
## Opening the library at start: seconds left to the editor to lay itself out before each try, and
## how many tries.
const LIBRARY_OPEN_DELAY := 2.0
const LIBRARY_OPEN_ATTEMPTS := 3
## Distance of the Library button from the corner of the 3D view, in pixels at 100 % editor scale.
const LIBRARY_BUTTON_MARGIN := 14
## The Asset TurnTable, this plugin's main screen (a tab beside 2D, 3D, Script). Loaded by path at start-up,
## like the library: if it fails to load, the rest of the plugin still comes up.
const TURNTABLE := "res://addons/dyingstar/turntable/turntable.gd"
## What takes the requests Blender's Dying Star menu leaves for the TurnTable ("Open in the TurnTable").
const TURNTABLE_REQUESTS := "res://addons/dyingstar/turntable/external_request.gd"
## The name of that main screen, as the editor's tab shows it and set_main_screen_editor() takes it.
const TURNTABLE_SCREEN := "TurnTable"
## The two main-screen tabs the TurnTable's tab goes between (their text, English and French editors).
const TAB_SCRIPT: Array[String] = ["Script"]
const TAB_GAME: Array[String] = ["Game", "Jeu"]

## GitHub source of the network definitions (<type>_def.json), when there is no local horizonserver.
const DEFS_API := "https://api.github.com/repos/DyingStar-game/horizonserver/contents/ds_genericprops/props?ref=develop"
const DEFS_HEADERS := ["User-Agent: dyingstar-godot-plugin", "Accept: application/vnd.github+json"]
## Fallback type list when the GitHub API listing is rate-limited (403): each file is then fetched
## by its own api.github.com contents URL. The listing is preferred when available (discovers new types).
const DEFS_KNOWN := ["box", "building", "cargo_depot", "cave", "city", "crate_container", "discovery", "food", "mining_depot",
	"miningrock", "miningzone", "planet", "player", "poi_village", "shelf", "spawnbuilding", "star",
	"storagewarehouse", "tool", "vehicle", "vehicle_component", "vehicle_lift", "vehicle_lift_platform",
	"vehicle_lift_platformsystem", "weather_field", "weather_system"]

var main_panel_instance
var _menu_button: MenuButton = null
var _ds_popup: PopupMenu = null  # the menu when hosted in an editor MenuBar
var _tool_menu_added := false
var _file_dialog: EditorFileDialog = null
var _dialog_mode := ""  # "import" or "export"
var _http: HTTPRequest = null
var _defs_loading := false
var _defs_ready := false  # whether Import/Export are allowed (items_def/ updated, or current accepted)
var _defs_abort := false  # set by "Keep current defs" to stop the in-progress download
var _inspector_plugin: EditorInspectorPlugin = null
var _build_id_export: EditorExportPlugin = null
var _garment_importer: EditorImportPlugin = null
var _asset_library: Control = null
var _library_button: Button = null
var _library_button_in_toolbar := false
var _turntable: Control = null
## material.json dates already built once, by material: a material whose build leaves its resource as it was
## (or fails) is not built again at every change of the project's files.
var _materials_built := {}


func _enable_plugin() -> void:
	pass


func _disable_plugin() -> void:
	pass


func _enter_tree() -> void:
	var GlobalsScript := preload("res://scenes/globals/globals.gd")
	if GlobalsScript.is_stargrot_explorer():
		load(GlobalsScript.STARGROT_LIFETIME).prepare(true)  # load(), not preload(): see Globals._ready()
	main_panel_instance = MainPanel.instantiate()
	add_control_to_bottom_panel(main_panel_instance, "DyingStar")
	_add_asset_library()
	_add_turntable()
	_http = HTTPRequest.new()
	_http.timeout = 20.0  # never hang forever (would lock _defs_loading and the menus)
	EditorInterface.get_base_control().add_child(_http)
	_install_menu()
	_inspector_plugin = PropSyncInspector.new()
	add_inspector_plugin(_inspector_plugin)
	_build_id_export = BuildIdExport.new()
	add_export_plugin(_build_id_export)
	_garment_importer = GarmentImporter.new()
	add_import_plugin(_garment_importer)
	# Nothing about the network definitions happens at start, not even a question: most developers never
	# touch them, and those who work on the network update them from the DyingStar menu. The items_def/
	# files alone decide whether Import/Export are usable — this MUST be set here, or they would stay
	# greyed out forever since no update runs at startup.
	_defs_ready = ServerPropsIO.has_network_defs()
	_refresh_menu_state()
	_use_dyingstar_colours_once.call_deferred()
	EditorInterface.get_resource_filesystem().filesystem_changed.connect(_on_project_files_changed)


## The "Library" tab: the project's models, scenes, materials, textures, sounds and shaders by kind and
## by tag, to drag into the 3D view (addons/dyingstar/asset_library/).
func _add_asset_library() -> void:
	var panel_script := load(ASSET_LIBRARY_PANEL) as Script
	if panel_script == null or not panel_script.can_instantiate():
		push_warning("DyingStar: the asset library could not be loaded, its tab is left out.")
		return
	_asset_library = panel_script.new()
	add_control_to_bottom_panel(_asset_library, "Library")
	# Its tab is one word among the bottom panel's many: a button in the 3D view itself, where level
	# design happens, opens and closes it.
	_library_button = Button.new()
	_library_button.text = "Library"
	_library_button.toggle_mode = true
	_library_button.tooltip_text = ("Show or hide the asset library: the project's models, scenes, materials, textures\n"
			+ "and sounds, to drag into the scene.")
	var theme := EditorInterface.get_editor_theme()
	for icon: StringName in LIBRARY_ICONS:
		if theme != null and theme.has_icon(icon, &"EditorIcons"):
			_library_button.icon = theme.get_icon(icon, &"EditorIcons")
			break
	_library_button.toggled.connect(_on_library_button_toggled)
	_place_library_button()
	_asset_library.visibility_changed.connect(_on_library_visibility_changed)
	if _library_opens_at_start():
		_open_library_once_ready()


## The "TurnTable" main screen: one asset at a time, turned, framed, inspected (addons/dyingstar/turntable/).
## It browses the library's own list, and the library's "Open in TurnTable" brings an asset to it.
func _add_turntable() -> void:
	var script := load(TURNTABLE) as Script
	if script == null or not script.can_instantiate():
		push_warning("DyingStar: the Asset TurnTable could not be loaded, its tab is left out.")
		return
	_turntable = script.new()
	_turntable.visible = false
	if is_instance_valid(_asset_library) and _asset_library.has_method("models"):
		_turntable.library_entries = _asset_library.models
		_asset_library.turntable_requested.connect(_open_in_turntable)
	EditorInterface.get_editor_main_screen().add_child(_turntable)
	_place_turntable_tab.call_deferred()
	var requests_script := load(TURNTABLE_REQUESTS) as Script
	if requests_script != null and requests_script.can_instantiate():
		var requests: Node = requests_script.new()
		requests.asset_requested.connect(_open_exported_in_turntable)
		add_child(requests)  # freed with the plugin


## The editor puts a plugin's tab after its own (2D, 3D, Script, Game, AssetLib): this one goes between Game and
## Script, with the tools of a work session. The editor has no official way to order the tabs: the button is
## found by its text beside the two others and moved; if this editor is not built that way, it stays at the end.
func _place_turntable_tab() -> void:
	await get_tree().process_frame  # the editor makes the tab's button after the plugin is in
	var ours := _find_button(EditorInterface.get_base_control(), [TURNTABLE_SCREEN])
	if ours == null or ours.get_parent() == null:
		return
	var row := ours.get_parent()
	var script_tab := _find_button(row, TAB_SCRIPT, false)
	var game_tab := _find_button(row, TAB_GAME, false)
	if script_tab == null or game_tab == null:
		return
	var between := maxi(script_tab.get_index(), game_tab.get_index())
	row.move_child(ours, between if ours.get_index() > between else between - 1)


## The first Button under [param from] whose text is one of [param texts]; [param deep] searches the whole subtree,
## otherwise the direct children only.
func _find_button(from: Node, texts: Array[String], deep: bool = true) -> Button:
	for child in from.get_children():
		if child is Button and (child as Button).text in texts:
			return child
		if deep:
			var found := _find_button(child, texts)
			if found != null:
				return found
	return null


## Show the TurnTable's tab with the asset at [param path] on it.
func _open_in_turntable(path: String) -> void:
	if not is_instance_valid(_turntable):
		return
	EditorInterface.set_main_screen_editor(TURNTABLE_SCREEN)
	_turntable.open(path)


## Show in the TurnTable an asset another program just wrote ([param path], asked for by Blender's Dying Star
## menu): the editor has not seen the file yet, so it is scanned for and imported first.
func _open_exported_in_turntable(path: String) -> void:
	var files := EditorInterface.get_resource_filesystem()
	files.scan()
	while files.is_scanning():
		await get_tree().process_frame
	await get_tree().process_frame  # what the scan found is imported as it ends
	# A material published from Blender a moment ago has no resource yet: built now, and the model relinked,
	# or it would show without it.
	if build_new_materials():
		await get_tree().process_frame  # the relinking reimport runs deferred
		while files.is_scanning():
			await get_tree().process_frame
	# The scan may end before the file Blender just wrote is imported again: imported now, or the TurnTable would
	# miss a new model, or show the previous export of one it knew.
	# A material is a resource of the project, not an imported file: built above if new, never reimported.
	var imported := path.get_extension().to_lower() not in ["tres", "res", "material"]
	if imported and (not ResourceLoader.exists(path) or _import_is_older(path)):
		files.update_file(path)
		files.reimport_files(PackedStringArray([path]))
	if not ResourceLoader.exists(path):
		push_warning("DyingStar: %s was asked for in the TurnTable and is not in the project." % path)
		return
	# The editor keeps the scenes it loaded: the TurnTable would be handed the copy of the previous export.
	ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	_open_in_turntable(path)
	var window := EditorInterface.get_base_control().get_window()
	window.grab_focus()
	DisplayServer.window_request_attention(window.get_window_id())


## Whether the file at [param path] changed after its last import (its .import is rewritten by each import).
static func _import_is_older(path: String) -> bool:
	var settings := path + ".import"
	return not FileAccess.file_exists(settings) 			or FileAccess.get_modified_time(path) > FileAccess.get_modified_time(settings)


## The project's files changed (a scan ended): build the library materials published since.
func _on_project_files_changed() -> void:
	build_new_materials.call_deferred()


## Build the library materials published since their resource was last written (Blender's Add to Library,
## a pull) and relink the models that use them: what "DyingStar > Rebuild shared materials" does, on its own,
## once per material.json. Returns whether a build ran.
func build_new_materials() -> bool:
	if EditorInterface.get_resource_filesystem().is_scanning():
		return false  # the textures are not imported yet; the end of the scan calls again
	var new_ones := PackedStringArray()
	for material_name in SharedMaterialRebuild.unbuilt_materials():
		var stamp := FileAccess.get_modified_time(SharedMaterialRebuild.manifest_path(material_name))
		if _materials_built.get(material_name, -1) != stamp:
			_materials_built[material_name] = stamp
			new_ones.append(material_name)
	if new_ones.is_empty():
		return false
	print("[DyingStar] Library material(s) published and not built yet: %s. Building them." % ", ".join(new_ones))
	SharedMaterialRebuild.new().run()
	SharedMaterialRebuild.mark_built(new_ones)
	return true


func _has_main_screen() -> bool:
	return true


func _make_visible(visible: bool) -> void:
	if is_instance_valid(_turntable):
		_turntable.visible = visible


func _library_opens_at_start() -> bool:
	return bool(EditorInterface.get_editor_settings().get_project_metadata(
			EDITOR_METADATA_SECTION, LIBRARY_AT_START_KEY, true))


## Open the library once the editor has settled. The editor lays its panels out after the plugins are
## in, and closes what was opened before that; and while it reads the project, the index the library
## lists is still being filled. Asked again once if the editor closed it all the same.
func _open_library_once_ready() -> void:
	var file_system := EditorInterface.get_resource_filesystem()
	for attempt in LIBRARY_OPEN_ATTEMPTS:
		await get_tree().create_timer(LIBRARY_OPEN_DELAY).timeout
		while file_system.is_scanning():
			await get_tree().process_frame
		if not is_instance_valid(_asset_library) or _asset_library.is_visible_in_tree():
			return
		make_bottom_panel_item_visible(_asset_library)


## The menu's tick: whether the library opens by itself when the editor starts. Each developer's own
## choice, kept in this project's editor metadata.
func _toggle_library_at_start() -> void:
	var at_start := not _library_opens_at_start()
	EditorInterface.get_editor_settings().set_project_metadata(EDITOR_METADATA_SECTION, LIBRARY_AT_START_KEY, at_start)
	for pm: PopupMenu in [_ds_popup, (_menu_button.get_popup() if is_instance_valid(_menu_button) else null)]:
		if pm != null and pm.get_item_index(ITEM_LIBRARY_AT_START) >= 0:
			pm.set_item_checked(pm.get_item_index(ITEM_LIBRARY_AT_START), at_start)
	_status("DyingStar: the asset library %s when the editor starts." % ("opens" if at_start else "stays closed"))


## In the bottom left corner of the 3D view, over the scene. The editor has no official place there: the
## button is hung on the control that holds the first 3D viewport. If this editor is not built that way,
## it goes to the 3D view's toolbar instead.
func _place_library_button() -> void:
	var viewport := EditorInterface.get_editor_viewport_3d(0)
	var holder: Control = null
	if viewport != null and viewport.get_parent() != null:
		holder = viewport.get_parent().get_parent() as Control
	if holder == null:
		_library_button.theme_type_variation = &"FlatButton"
		add_control_to_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, _library_button)
		_library_button_in_toolbar = true
		return
	var margin := LIBRARY_BUTTON_MARGIN * EditorInterface.get_editor_scale()
	holder.add_child(_library_button)
	# Held by the bottom left corner and growing away from it, whatever the view's size.
	_library_button.anchor_left = 0.0
	_library_button.anchor_right = 0.0
	_library_button.anchor_top = 1.0
	_library_button.anchor_bottom = 1.0
	_library_button.grow_horizontal = Control.GROW_DIRECTION_END
	_library_button.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_library_button.offset_left = margin
	_library_button.offset_bottom = -margin


func _on_library_button_toggled(pressed: bool) -> void:
	if pressed:
		make_bottom_panel_item_visible(_asset_library)
	else:
		hide_bottom_panel()


## The button shows whether the library is open, however it was opened or closed.
func _on_library_visibility_changed() -> void:
	if is_instance_valid(_library_button) and is_instance_valid(_asset_library):
		_library_button.set_pressed_no_signal(_asset_library.is_visible_in_tree())


func _exit_tree() -> void:
	var file_system := EditorInterface.get_resource_filesystem()
	if file_system.filesystem_changed.is_connected(_on_project_files_changed):
		file_system.filesystem_changed.disconnect(_on_project_files_changed)
	if is_instance_valid(_turntable):
		_turntable.get_parent().remove_child(_turntable)
		_turntable.queue_free()
		_turntable = null
	if is_instance_valid(_library_button):
		if _library_button_in_toolbar:
			remove_control_from_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, _library_button)
		elif _library_button.get_parent() != null:
			_library_button.get_parent().remove_child(_library_button)
		_library_button.queue_free()
		_library_button = null
	if is_instance_valid(_asset_library):
		remove_control_from_bottom_panel(_asset_library)
		_asset_library.queue_free()
		_asset_library = null
	remove_control_from_bottom_panel(main_panel_instance)
	if is_instance_valid(main_panel_instance):
		main_panel_instance.queue_free()
		main_panel_instance = null
	_remove_menu()
	if _inspector_plugin != null:
		remove_inspector_plugin(_inspector_plugin)
		_inspector_plugin = null
	if _build_id_export != null:
		remove_export_plugin(_build_id_export)
		_build_id_export = null
	if _garment_importer != null:
		remove_import_plugin(_garment_importer)
		_garment_importer = null
	if is_instance_valid(_file_dialog):
		_file_dialog.queue_free()
		_file_dialog = null
	if is_instance_valid(_http):
		_http.queue_free()
		_http = null


## The main screen's name: the plugin has one main screen, the Asset TurnTable, and the editor labels its tab
## with this.
func _get_plugin_name():
	return TURNTABLE_SCREEN


func _get_plugin_icon():
	var theme := EditorInterface.get_editor_theme()
	if theme != null and theme.has_icon(&"Camera3D", &"EditorIcons"):
		return theme.get_icon(&"Camera3D", &"EditorIcons")
	return null


# ── "DyingStar" top menu (sits just before Help/Aide in the editor menu bar) ──

func _install_menu() -> void:
	var base := EditorInterface.get_base_control()
	# Strategy A — the editor uses a MenuBar (Godot 4.3+): add our PopupMenu as a top menu.
	var menubar := _find_by_class(base, "MenuBar")
	if menubar != null:
		_ds_popup = PopupMenu.new()
		_ds_popup.name = "DyingStar"
		_fill_popup(_ds_popup)
		menubar.add_child(_ds_popup)
		var idx := _menubar_index(menubar, ["Help", "Aide"])
		if idx >= 0:
			menubar.move_child(_ds_popup, idx)  # sit right before Help/Aide
		print("DyingStar: menu added to the editor MenuBar.")
		return
	# Strategy B — a row of MenuButton/Button: sit right before the Help/Aide entry.
	var help := _find_menu_label(base, ["Help", "Aide"])
	if help != null and help.get_parent() != null:
		_menu_button = MenuButton.new()
		_menu_button.text = "DyingStar"
		_menu_button.flat = true
		_fill_popup(_menu_button.get_popup())
		help.get_parent().add_child(_menu_button)
		help.get_parent().move_child(_menu_button, help.get_index())
		print("DyingStar: menu added before '%s' in the editor menu row." % help.text)
		return
	# Strategy C — fallback to Project > Tools.
	push_warning("DyingStar: editor menu bar not found, using Project > Tools fallback.")
	add_tool_menu_item("DyingStar — Import server props…", _on_import)
	add_tool_menu_item("DyingStar — Export server props…", _on_export)
	add_tool_menu_item("DyingStar — Clear server props", _on_clear)
	if _local_defs_dir() != "":
		add_tool_menu_item("DyingStar — Update network definitions (horizonserver)", _sync_defs_local)
	add_tool_menu_item("DyingStar — Update network definitions (GitHub)", _on_update_defs)
	add_tool_menu_item("DyingStar — View network definitions…", _on_view_defs)
	add_tool_menu_item("DyingStar — Rebuild shared materials", _rebuild_shared_materials)
	add_tool_menu_item("DyingStar — Rebuild atmosphere profiles", _rebuild_atmosphere_profiles)
	_tool_menu_added = true


func _fill_popup(pm: PopupMenu) -> void:
	pm.add_item("Import server props from JSON…", ITEM_IMPORT)
	pm.add_item("Export server props to JSON…", ITEM_EXPORT)
	pm.add_separator()
	pm.add_item("Clear server props (build clean)", ITEM_CLEAR)
	pm.add_separator()
	pm.add_item("Update network definitions from horizonserver (%s)" % HORIZON_PROPS_DIR.get_base_dir().get_base_dir(),
		ITEM_UPDATE_DEFS_LOCAL)
	pm.set_item_tooltip(pm.get_item_index(ITEM_UPDATE_DEFS_LOCAL),
		"Copy the <type>_def.json files of %s into res://%s/." % [_local_defs_path(), ServerPropsIO.DEFS_DIR.trim_prefix("res://")])
	pm.add_item("Update network definitions from GitHub", ITEM_UPDATE_DEFS)
	pm.add_item("View network definitions…", ITEM_VIEW_DEFS)
	pm.add_separator()
	_add_item_with_icon(pm, &"StandardMaterial3D", "Rebuild shared materials", ITEM_REBUILD_MATERIALS)
	pm.set_item_tooltip(pm.get_item_index(ITEM_REBUILD_MATERIALS),
		"After adding or changing a material.json: regenerate the shared material library, then reimport\n"
		+ "the models that still show one of its materials unlinked. A pull request checks it was done.")
	_add_item_with_icon(pm, &"Environment", "Rebuild atmosphere profiles", ITEM_REBUILD_ATMOSPHERES)
	pm.set_item_tooltip(pm.get_item_index(ITEM_REBUILD_ATMOSPHERES),
		"After the system data changes (services/resourcesDynamic/data/system/tarsis.json): regenerate every\n"
		+ "body's AtmosphereProfile — scattering, pressure, scale height — in scenes/planet/atmospheres/.")
	pm.add_separator()
	_add_item_with_icon(pm, &"Camera3D", "Asset TurnTable", ITEM_TURNTABLE)
	pm.set_item_tooltip(pm.get_item_index(ITEM_TURNTABLE),
		"Inspect a 3D asset before it enters the game: turn it, frame it, read its geometry and materials, record a\n"
		+ "validation. Also opens from the asset library (\"Open in TurnTable\").")
	pm.add_check_item("Open the asset library at start", ITEM_LIBRARY_AT_START)
	pm.set_item_checked(pm.get_item_index(ITEM_LIBRARY_AT_START), _library_opens_at_start())
	pm.set_item_tooltip(pm.get_item_index(ITEM_LIBRARY_AT_START),
		"Show the Library tab of the bottom panel as soon as the editor has read the project. Your own choice,\n"
		+ "kept for this project.")
	_add_item_with_icon(pm, &"Theme", "Use DyingStar colours", ITEM_DYINGSTAR_COLOURS)
	pm.set_item_tooltip(pm.get_item_index(ITEM_DYINGSTAR_COLOURS),
		"Put this editor in the game's colours (the website's dark background and amber). It changes your own editor\n"
		+ "settings, for every project you open with this Godot.")
	pm.add_item("Restore my editor colours", ITEM_RESTORE_COLOURS)
	pm.id_pressed.connect(_on_menu_id)
	_refresh_menu_state()


func _remove_menu() -> void:
	if is_instance_valid(_ds_popup):
		_ds_popup.queue_free()
		_ds_popup = null
	if is_instance_valid(_menu_button):
		_menu_button.queue_free()
		_menu_button = null
	if _tool_menu_added:
		remove_tool_menu_item("DyingStar — Import server props…")
		remove_tool_menu_item("DyingStar — Export server props…")
		remove_tool_menu_item("DyingStar — Clear server props")
		remove_tool_menu_item("DyingStar — Update network definitions (horizonserver)")
		remove_tool_menu_item("DyingStar — Update network definitions (GitHub)")
		remove_tool_menu_item("DyingStar — View network definitions…")
		remove_tool_menu_item("DyingStar — Rebuild shared materials")
		_tool_menu_added = false


## Depth-first search for the first node of a given class (e.g. "MenuBar").
func _find_by_class(node: Node, klass: String) -> Node:
	if node.is_class(klass):
		return node
	for c in node.get_children():
		var r := _find_by_class(c, klass)
		if r != null:
			return r
	return null


## Index of the MenuBar menu whose title matches one of `labels` (-1 if none).
func _menubar_index(menubar, labels: Array) -> int:
	for i in menubar.get_menu_count():
		if String(menubar.get_menu_title(i)).strip_edges() in labels:
			return i
	return -1


## First Button/MenuButton whose (trimmed) text matches one of `labels` — an editor menu entry.
func _find_menu_label(node: Node, labels: Array) -> Control:
	if node is Button and String((node as Button).text).strip_edges() in labels:
		return node
	for c in node.get_children():
		var r := _find_menu_label(c, labels)
		if r != null:
			return r
	return null


## A menu line led by one of the editor's own icons ([param icon], e.g. the material sphere), or a plain
## line if this editor does not have that icon.
func _add_item_with_icon(pm: PopupMenu, icon: StringName, label: String, id: int) -> void:
	var theme := EditorInterface.get_editor_theme()
	if theme != null and theme.has_icon(icon, &"EditorIcons"):
		pm.add_icon_item(theme.get_icon(icon, &"EditorIcons"), label, id)
	else:
		pm.add_item(label, id)


func _on_menu_id(id: int) -> void:
	match id:
		ITEM_IMPORT:
			_on_import()
		ITEM_EXPORT:
			_on_export()
		ITEM_CLEAR:
			_on_clear()
		ITEM_UPDATE_DEFS:
			_on_update_defs()
		ITEM_UPDATE_DEFS_LOCAL:
			_sync_defs_local()
		ITEM_VIEW_DEFS:
			_on_view_defs()
		ITEM_REBUILD_MATERIALS:
			_rebuild_shared_materials()
		ITEM_REBUILD_ATMOSPHERES:
			_rebuild_atmosphere_profiles()
		ITEM_DYINGSTAR_COLOURS:
			_use_dyingstar_colours()
		ITEM_RESTORE_COLOURS:
			_restore_editor_colours()
		ITEM_LIBRARY_AT_START:
			_toggle_library_at_start()
		ITEM_TURNTABLE:
			EditorInterface.set_main_screen_editor(TURNTABLE_SCREEN)


# ── Actions ──────────────────────────────────────────────────────────────────

func _rebuild_shared_materials() -> void:
	SharedMaterialRebuild.new().run()


## The same as File > Run on build_atmosphere_profiles.gd, one click away.
func _rebuild_atmosphere_profiles() -> void:
	AtmosphereProfiles.new()._run()


## The first time a developer opens the project, the editor takes the game's colours. Once only: a
## developer who went back to their own (DyingStar > Restore my editor colours) keeps them. Never
## without a window (an import, the tests, CI): there is nobody to see colours there.
func _use_dyingstar_colours_once() -> void:
	var settings := EditorInterface.get_editor_settings()
	if DisplayServer.get_name() == "headless" or settings.get_project_metadata(EDITOR_METADATA_SECTION, COLOURS_GIVEN_KEY, false):
		return
	settings.set_project_metadata(EDITOR_METADATA_SECTION, COLOURS_GIVEN_KEY, true)
	_use_dyingstar_colours()


## Put the editor in the game's colours. These are editor settings, not project ones: they are this
## developer's own, for every project opened with this Godot, which is why it is done once and can be
## undone from the menu. The colours in use before are kept, once, to be given back.
func _use_dyingstar_colours() -> void:
	var settings := EditorInterface.get_editor_settings()
	# Kept once: applying again (after the colours changed here) must not take the game's colours for
	# the developer's own. A setting added since is kept the first time it is seen.
	var kept: Variant = settings.get_project_metadata(EDITOR_METADATA_SECTION, THEME_BACKUP_KEY, null)
	var before: Dictionary = kept if kept is Dictionary else {}
	for key: String in EDITOR_COLOURS:
		if not before.has(key):
			before[key] = settings.get_setting(key)
	settings.set_project_metadata(EDITOR_METADATA_SECTION, THEME_BACKUP_KEY, before)
	for key: String in EDITOR_COLOURS:
		settings.set_setting(key, EDITOR_COLOURS[key])
	_status("DyingStar: the editor wears the game's colours (DyingStar > Restore my editor colours to undo).")


## Give the editor back the colours it had before "Use DyingStar colours".
func _restore_editor_colours() -> void:
	var settings := EditorInterface.get_editor_settings()
	var before: Variant = settings.get_project_metadata(EDITOR_METADATA_SECTION, THEME_BACKUP_KEY, null)
	if not before is Dictionary:
		_status("DyingStar: no editor colours to restore, the DyingStar ones were never applied from here.")
		return
	# The preset first: while it is a named one, the editor writes that preset's colours over ours.
	for key: String in EDITOR_COLOURS:
		if (before as Dictionary).has(key):
			settings.set_setting(key, before[key])
	settings.set_project_metadata(EDITOR_METADATA_SECTION, THEME_BACKUP_KEY, null)
	_status("DyingStar: editor colours restored.")


func _on_import() -> void:
	_open_dialog("import")


func _on_export() -> void:
	_open_dialog("export")


func _open_dialog(mode: String) -> void:
	_dialog_mode = mode
	if _file_dialog == null:
		_file_dialog = EditorFileDialog.new()
		_file_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM  # browse outside res:// (e.g. horizonserver)
		_file_dialog.add_filter("*.json", "JSON files")
		_file_dialog.file_selected.connect(_on_file_selected)
		EditorInterface.get_base_control().add_child(_file_dialog)
	_file_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE if mode == "import" else EditorFileDialog.FILE_MODE_SAVE_FILE
	_file_dialog.title = "Import server props JSON" if mode == "import" else "Export server props JSON"
	if mode == "export":
		_file_dialog.current_file = "startup_items.json"
	_file_dialog.popup_centered_ratio(0.6)


func _on_file_selected(path: String) -> void:
	var scene_root := EditorInterface.get_edited_scene_root()
	var res: Dictionary
	if _dialog_mode == "import":
		res = ServerPropsIO.import_from_json(scene_root, path)
		# Select the import root so the designer can frame it with F (objects sit at planetary coords).
		if res.get("ok", false) and res.get("root_node") != null:
			var sel := EditorInterface.get_selection()
			sel.clear()
			sel.add_node(res["root_node"])
	else:
		res = ServerPropsIO.export_to_json(scene_root, path)
	_report(_dialog_mode, res)


func _on_clear() -> void:
	_report("clear", ServerPropsIO.clear(EditorInterface.get_edited_scene_root()))


## Print + a small dialog with the result of an import/export/clear.
func _report(action: String, res: Dictionary) -> void:
	var msg := ""
	if res.get("ok", false):
		msg = "DyingStar %s: OK — %d objects." % [action, int(res.get("count", 0))]
		if res.has("by_type"):
			msg += "\nBy type: %s" % str(res["by_type"])
		if int(res.get("skipped", 0)) > 0:
			msg += "\n%d skipped (see Output)." % int(res["skipped"])
		# Remind where the server actually spawns this scene (the editor keeps the root at 0,0,0).
		var sp = res.get("server_position")
		if sp != null:
			msg += "\nServer spawn (JSON): (%.1f, %.1f, %.1f)" % [
				float(sp.get("x", 0.0)), float(sp.get("y", 0.0)), float(sp.get("z", 0.0))]
			if str(res.get("server_parent_id", "")) != "":
				msg += " under %s" % str(res["server_parent_id"])
			msg += " — edited at (0,0,0)."
	else:
		msg = "DyingStar %s FAILED: %s" % [action, str(res.get("error", "unknown"))]
	print(msg)
	# Persistent feedback in the DyingStar bottom panel.
	if is_instance_valid(main_panel_instance) and main_panel_instance.has_method("show_status"):
		main_panel_instance.show_status(msg)
	var dlg := AcceptDialog.new()
	dlg.title = "DyingStar"
	dlg.dialog_text = msg
	dlg.exclusive = false  # exclusive dialogs collide with the Save-Scene modal -> editor crash
	EditorInterface.get_base_control().add_child(dlg)
	dlg.popup_centered()
	dlg.confirmed.connect(dlg.queue_free)
	dlg.canceled.connect(dlg.queue_free)


# ── Network definitions (items_def/, updated from ../horizonserver or GitHub) ───

func _on_update_defs() -> void:
	_refresh_defs()


## Absolute path of the local horizonserver props directory (may not exist).
func _local_defs_path() -> String:
	return ProjectSettings.globalize_path("res://").path_join(HORIZON_PROPS_DIR).simplify_path()


## The local horizonserver props directory, or "" when there is no checkout next to this project.
func _local_defs_dir() -> String:
	var d := _local_defs_path()
	return d if DirAccess.dir_exists_absolute(d) else ""


## Copy ../horizonserver's <type>_def.json files into items_def/. Local disk: synchronous, no progress.
func _sync_defs_local() -> void:
	if _defs_loading:
		return
	var dir := _local_defs_dir()
	var msg := ""
	if dir == "":
		msg = "FAILED — no local horizonserver at %s." % _local_defs_path()
	else:
		var files := {}
		for fname in DirAccess.get_files_at(dir):
			if fname.ends_with(ServerPropsIO.DEFS_SUFFIX):
				files[fname] = FileAccess.get_file_as_string(dir.path_join(fname))
		var count := ServerPropsIO.write_defs(files)
		if count > 0:
			_on_defs_written()
			msg = "OK — %d type definitions copied from %s into items_def/." % [count, dir]
		else:
			msg = "FAILED — no valid definition in %s; items_def/ left unchanged." % dir
	_status(msg)
	var dlg := AcceptDialog.new()
	dlg.title = "DyingStar — Network definitions"
	dlg.dialog_text = msg
	dlg.exclusive = false  # exclusive dialogs collide with the Save-Scene modal -> editor crash
	EditorInterface.get_base_control().add_child(dlg)
	dlg.confirmed.connect(dlg.queue_free)
	dlg.canceled.connect(dlg.queue_free)
	dlg.popup_centered()


## items_def/ was rewritten: enable Import/Export, show the new files, refresh an open PropSync dropdown.
func _on_defs_written() -> void:
	_defs_ready = true
	_refresh_menu_state()
	EditorInterface.get_resource_filesystem().scan()
	var edited := EditorInterface.get_inspector().get_edited_object()
	if edited != null:
		edited.notify_property_list_changed()


## Fetch the <type>_def.json files from GitHub into items_def/, and refresh the menu state: the
## "… from GitHub" menu item.
func _refresh_defs() -> void:
	if _defs_loading or not is_instance_valid(_http):
		return
	_defs_loading = true
	_defs_abort = false
	_refresh_menu_state()
	# Progress modal with a progress bar: the designer sees the download.
	# NOTE: must NOT be exclusive. An exclusive modal here collides with the
	# editor's own exclusive Save-Scene ProgressDialog if the user saves while
	# this async GitHub fetch is still pending (20s timeout), corrupting the
	# exclusive-window bookkeeping and crashing the editor (SIGSEGV on save).
	var dlg := AcceptDialog.new()
	dlg.title = "DyingStar — Network definitions"
	dlg.exclusive = false
	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(440, 0)
	var lbl := Label.new()
	lbl.text = "Connecting to GitHub…"
	var bar := ProgressBar.new()
	vbox.add_child(lbl)
	vbox.add_child(bar)
	dlg.add_child(vbox)
	EditorInterface.get_base_control().add_child(dlg)
	dlg.get_ok_button().disabled = true  # cannot dismiss while downloading
	# "Keep current defs": skip the download and keep items_def/ (disabled when it is empty).
	var cache_btn := dlg.add_button("Keep current defs", false, "use_cache")
	cache_btn.disabled = not ServerPropsIO.has_network_defs()
	dlg.custom_action.connect(_on_progress_action.bind(dlg))
	dlg.popup_centered(Vector2i(520, 160))
	var count := await _fetch_defs(lbl, bar)
	if _defs_abort:
		return  # the "Keep current defs" button already handled everything
	_defs_loading = false
	if count > 0:
		_on_defs_written()
		_finish_dialog(dlg, lbl, bar,
			"OK — updated %d type definitions from GitHub into items_def/.\nImport / Export are now enabled." % count)
	elif ServerPropsIO.has_network_defs():
		dlg.queue_free()  # close the progress modal; let the designer choose whether to keep items_def/
		_propose_cached()
	else:
		_defs_ready = false
		_finish_dialog(dlg, lbl, bar,
			"FAILED — could not fetch the definitions and items_def/ is empty.\nImport / Export disabled.")
	_refresh_menu_state()


## "Keep current defs" pressed in the progress modal: stop the download and keep items_def/.
func _on_progress_action(action: StringName, dlg: AcceptDialog) -> void:
	if String(action) != "use_cache":
		return
	_defs_abort = true
	_defs_loading = false
	_defs_ready = true
	_refresh_menu_state()
	_status("DyingStar: keeping the network definitions in items_def/ (download skipped).")
	if is_instance_valid(dlg):
		dlg.queue_free()


## Turn the progress modal into its final state (result text + closable OK) and report it.
func _finish_dialog(dlg: AcceptDialog, lbl: Label, bar: ProgressBar, msg: String) -> void:
	lbl.text = msg
	bar.value = bar.max_value
	dlg.get_ok_button().disabled = false
	dlg.confirmed.connect(dlg.queue_free)
	dlg.canceled.connect(dlg.queue_free)
	_status(msg)


## GitHub unreachable but items_def/ has definitions: ask the designer whether to use them.
func _propose_cached() -> void:
	var n := ServerPropsIO.load_network_defs().size()
	var cd := ConfirmationDialog.new()
	cd.title = "DyingStar — Network definitions"
	cd.exclusive = false  # exclusive dialogs collide with the Save-Scene modal -> editor crash
	cd.dialog_text = "Could not reach GitHub.\nUse the current definitions in items_def/ (%d types)?" % n
	cd.get_ok_button().text = "Use current"
	cd.get_cancel_button().text = "Disable"
	EditorInterface.get_base_control().add_child(cd)
	cd.confirmed.connect(_on_use_cached.bind(cd))
	cd.canceled.connect(_on_decline_cached.bind(cd))
	cd.popup_centered()


func _on_use_cached(cd: ConfirmationDialog) -> void:
	_defs_ready = true
	_refresh_menu_state()
	_status("DyingStar: using the network definitions in items_def/ (Import / Export enabled).")
	cd.queue_free()


func _on_decline_cached(cd: ConfirmationDialog) -> void:
	_defs_ready = false
	_refresh_menu_state()
	_status("DyingStar: current definitions declined — Import / Export disabled.")
	cd.queue_free()


func _status(msg: String) -> void:
	print(msg)
	if is_instance_valid(main_panel_instance) and main_panel_instance.has_method("show_status"):
		main_panel_instance.show_status(msg)


## Show the network definitions of items_def/ ({type: [properties]}) in a searchable tree.
func _on_view_defs() -> void:
	var defs := ServerPropsIO.load_network_defs()
	var dlg := AcceptDialog.new()
	dlg.title = "DyingStar — Network definitions (%d types)" % defs.size()
	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(420, 460)
	var search := LineEdit.new()
	search.placeholder_text = "Filter by type or property…"
	search.clear_button_enabled = true
	var tree := Tree.new()
	tree.hide_root = true
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(search)
	vbox.add_child(tree)
	dlg.add_child(vbox)
	EditorInterface.get_base_control().add_child(dlg)
	_populate_defs_tree(tree, defs, "")
	search.text_changed.connect(_on_defs_filter.bind(tree, defs))
	dlg.confirmed.connect(dlg.queue_free)
	dlg.canceled.connect(dlg.queue_free)
	dlg.popup_centered(Vector2i(460, 520))


func _on_defs_filter(text: String, tree: Tree, defs: Dictionary) -> void:
	_populate_defs_tree(tree, defs, text)


## (Re)build the tree: one item per type matching the filter, with its properties as children. A
## type matches if its name contains the filter (then all its properties show), or if any property
## does (then only the matching ones show).
func _populate_defs_tree(tree: Tree, defs: Dictionary, filter: String) -> void:
	tree.clear()
	var root := tree.create_item()
	var f := filter.strip_edges().to_lower()
	var types := defs.keys()
	types.sort()
	for type_name in types:
		var props: Array = defs[type_name]
		var type_match := f == "" or str(type_name).to_lower().contains(f)
		var shown: Array = []
		for p in props:
			if type_match or str(p).to_lower().contains(f):
				shown.append(p)
		if not type_match and shown.is_empty():
			continue
		var ti := tree.create_item(root)
		ti.set_text(0, "%s  (%d)" % [str(type_name), props.size()])
		for p in shown:
			tree.create_item(ti).set_text(0, str(p))
	if root.get_child_count() == 0:
		var msg := "No definitions — run 'Update network definitions' first." if defs.is_empty() else "No match."
		tree.create_item(root).set_text(0, msg)


## Download the props directory listing then each <type>_def.json, and mirror them into items_def/.
## Returns the type count (0 = failure; items_def/ untouched).
func _fetch_defs(lbl: Label, bar: ProgressBar) -> int:
	# List via the GitHub API (1 call) to discover every <type>_def.json; fall back to the built-in
	# list if it fails. File CONTENT is fetched from the SAME api.github.com host (base64): raw
	# .githubusercontent.com times out via Godot's HTTPRequest on some networks (even when curl works).
	lbl.text = "Listing definitions on GitHub…"
	var files: Array = []  # [{name, url}]  url = api.github.com contents URL
	var listed := false  # a real listing: types gone from GitHub may be removed from items_def/
	var r := await _http_req(DEFS_API, DEFS_HEADERS)
	if _http_ok(r):
		var listing = JSON.parse_string((r[3] as PackedByteArray).get_string_from_utf8())
		if typeof(listing) == TYPE_ARRAY:
			for item in listing:
				var n := str(item.get("name", ""))
				if n.ends_with("_def.json"):
					files.append({"name": n, "url": str(item.get("url", ""))})
			listed = not files.is_empty()
	if files.is_empty():
		push_warning("DyingStar defs: API listing unavailable %s — using the built-in list." % _http_status(r))
		for t in DEFS_KNOWN:
			files.append({"name": "%s_def.json" % t, "url": DEFS_API.replace("?ref=", "/%s_def.json?ref=" % t)})
	bar.max_value = max(1, files.size())
	bar.value = 0
	var downloaded := {}  # {"<type>_def.json": text}
	var i := 0
	for fobj in files:
		if _defs_abort:  # "Keep current defs" was pressed
			return 0
		i += 1
		var fname := str(fobj["name"])
		var url := str(fobj["url"])
		lbl.text = "Downloading %s  (%d/%d)" % [fname, i, files.size()]
		bar.value = i
		if url == "":
			continue
		var rf := await _http_req(url, DEFS_HEADERS)
		if not _http_ok(rf):
			push_warning("DyingStar defs: %s failed %s" % [fname, _http_status(rf)])
			continue
		var meta = JSON.parse_string((rf[3] as PackedByteArray).get_string_from_utf8())
		if typeof(meta) != TYPE_DICTIONARY:
			continue
		var b64 := str(meta.get("content", "")).replace("\n", "").replace("\r", "")
		downloaded[fname] = Marshalls.base64_to_utf8(b64)
	# A partial download (rate limit, timeout) or the built-in list must not delete the defs it missed.
	var complete := listed and downloaded.size() == files.size()
	if not complete:
		push_warning("DyingStar defs: %d/%d files downloaded%s; other items_def/ files kept" % [
			downloaded.size(), files.size(), "" if listed else " (built-in list)"])
	return ServerPropsIO.write_defs(downloaded, complete)


## Reuse the SHARED HTTPRequest (created in _enter_tree, which the editor polls correctly; a fresh
## HTTPRequest created inside a coroutine is not polled and times out). [result, code, headers, body] or [].
func _http_req(url: String, headers) -> Array:
	if _http.request(url, headers) != OK:
		return []
	return await _http.request_completed


func _http_ok(r: Array) -> bool:
	return r.size() >= 4 and int(r[0]) == HTTPRequest.RESULT_SUCCESS and int(r[1]) == 200


func _http_status(r: Array) -> String:
	if r.size() < 2:
		return "(no response — connection error)"
	return "(result %d, HTTP %d)" % [int(r[0]), int(r[1])]


## Grey out Import/Export while the network definitions are missing or being fetched, and the
## horizonserver update when there is no local checkout.
func _refresh_menu_state() -> void:
	var ready := _defs_ready and not _defs_loading
	for pm in [_ds_popup, (_menu_button.get_popup() if is_instance_valid(_menu_button) else null)]:
		if pm == null:
			continue
		for id in [ITEM_IMPORT, ITEM_EXPORT]:
			var idx: int = pm.get_item_index(id)
			if idx >= 0:
				pm.set_item_disabled(idx, not ready)
		var local_idx: int = pm.get_item_index(ITEM_UPDATE_DEFS_LOCAL)
		if local_idx >= 0:
			pm.set_item_disabled(local_idx, _defs_loading or _local_defs_dir() == "")
