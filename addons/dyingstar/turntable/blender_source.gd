@tool
extends RefCounted

## "Open in Blender" for an asset of the TurnTable's list. The models' Blender sources are not in the repository:
## they live in a folder of this machine, 3D-Assets on the team's Nextcloud, which mirrors res://assets/
## (res://assets/x/crate.glb <- 3D-Assets/x/crate.blend). A model whose source is there opens that source. A model
## with no source, or on a machine that has not said where the sources are, opens in an empty Blender scene with
## the model imported, to look at it. A Godot scene (.tscn) is not a model: nothing to open.
##
## The sources' folder is this machine's own: it is kept in the editor's metadata of the project, never in a
## file of the repository.
##
## Blender is the one set in Editor Settings > FileSystem > Import > Blender > Blender Path. With none set, a
## .blend still opens with the program the system opens .blend files with; importing a model needs the path.
##
## Pure but for launch(): the file lookups are handed in, so it is unit-tested without the files.

## The game's models: a model's Blender source is at the same path under the sources' folder.
const ASSETS := "res://assets/"
## Where the editor keeps the sources' folder of this machine, and whether it was already asked for.
const METADATA_SECTION := "dyingstar_turntable"
const SOURCES_KEY := "model_sources"
## The Nextcloud folder that mirrors res://assets/.
const MODELS_FOLDER := "3D-Assets"

## Whether the sources' folder was asked for since the editor started and not given: not asked again until the
## next start (someone without the Nextcloud is not asked at every model).
static var _declined := false
## The model files Blender opens or imports.
const MODEL_EXTENSIONS: PackedStringArray = ["blend", "glb", "gltf", "fbx", "obj"]
## The editor setting that holds Blender's executable.
const BLENDER_PATH_SETTING := "filesystem/import/blender/blender_path"
## What Blender runs to import a model in an empty scene: the model's path follows "--". The start scene is
## emptied by removing its objects, not by loading an empty file: loaded from a script in a Blender window, the
## new file left the import's objects behind (only a stray node of the astronaut showed).
const IMPORT_SCRIPT := "import bpy, sys; p = sys.argv[sys.argv.index('--') + 1]; " \
		+ "[bpy.data.objects.remove(o) for o in list(bpy.data.objects)]; e = p.rsplit('.', 1)[-1].lower(); " \
		+ "(bpy.ops.import_scene.gltf if e in ('glb', 'gltf') else bpy.ops.import_scene.fbx if e == 'fbx' " \
		+ "else bpy.ops.wm.obj_import)(filepath=p)"


## Whether Blender has anything to open for [param asset_path]: a model, not a scene.
static func can_open(asset_path: String) -> bool:
	return asset_path.get_extension().to_lower() in MODEL_EXTENSIONS


## The .blend [param asset_path] is made from, "" when [param sources] (the sources' folder, a path on the disk)
## has none or is not known. [param exists] tells whether a file exists (path -> bool); FileAccess.file_exists
## when not given.
static func source_of(asset_path: String, sources: String, exists: Callable = Callable()) -> String:
	if asset_path.get_extension().to_lower() == "blend":
		return asset_path
	if sources == "" or not asset_path.begins_with(ASSETS):
		return ""
	var source := sources.path_join(asset_path.trim_prefix(ASSETS).get_basename() + ".blend")
	var found: bool = exists.call(source) if exists.is_valid() else FileAccess.file_exists(source)
	return source if found else ""


## The sources' folder of this machine, "" when it was never said or is not there any more.
static func sources_folder() -> String:
	if not Engine.is_editor_hint():
		return ""
	var folder := String(EditorInterface.get_editor_settings().get_project_metadata(METADATA_SECTION, SOURCES_KEY, ""))
	return models_folder(folder) if folder != "" and DirAccess.dir_exists_absolute(folder) else ""


## The models' folder of [param folder] as picked: the Nextcloud's own folder holds them in its 3D-Assets, taken
## then; any other folder is the models' own. [param has_folder] tells whether a folder exists (path -> bool).
static func models_folder(folder: String, has_folder: Callable = Callable()) -> String:
	var inside := folder.path_join(MODELS_FOLDER)
	var found: bool = has_folder.call(inside) if has_folder.is_valid() else DirAccess.dir_exists_absolute(inside)
	return inside if found else folder


## Keep [param folder] as the sources' folder of this machine.
static func set_sources_folder(folder: String) -> void:
	if Engine.is_editor_hint():
		EditorInterface.get_editor_settings().set_project_metadata(METADATA_SECTION, SOURCES_KEY, folder)


## Whether to ask where the sources are: on a machine whose sources' folder is not set (never given, or moved
## since), once for the whole TurnTable. A popup closed without an answer is not shown again until the next start.
static func asks_for_folder() -> bool:
	return Engine.is_editor_hint() and sources_folder() == "" and not _declined


## Whether to ask where the sources are before opening [param asset_path]: a model of the game, when
## asks_for_folder().
static func asks_for_sources(asset_path: String) -> bool:
	if not can_open(asset_path) or not asset_path.begins_with(ASSETS) or asset_path.get_extension().to_lower() == "blend":
		return false
	return asks_for_folder()


## Remember that the sources' folder was asked for and [param given] or not: declined, it is not asked again
## until the editor starts again.
static func sources_were_asked(given: bool) -> void:
	_declined = not given


## [param res_path] as a path on the disk, with backslashes when [param windows].
static func disk_path(res_path: String, windows: bool = OS.get_name() == "Windows") -> String:
	var path := ProjectSettings.globalize_path(res_path)
	return path.replace("/", "\\") if windows else path


## What Blender is started with: the [param source] .blend to open, or with none, the script that imports
## [param asset_path] in an empty scene.
static func arguments(asset_path: String, source: String, windows: bool = OS.get_name() == "Windows") -> PackedStringArray:
	if source != "":
		return [disk_path(source, windows)]
	return ["--python-expr", IMPORT_SCRIPT, "--", disk_path(asset_path, windows)]


## Blender's executable from the editor setting [param setting] (a file, or the folder that holds it), "" when
## it is not set or not found.
static func executable(setting: String, windows: bool = OS.get_name() == "Windows") -> String:
	var path := setting.strip_edges()
	if path == "":
		return ""
	if DirAccess.dir_exists_absolute(path):
		path = path.path_join("blender.exe" if windows else "blender")
	return path if FileAccess.file_exists(path) else ""


## Blender's executable as the editor setting names it, "" when it is not set or not found.
static func editor_executable() -> String:
	if not Engine.is_editor_hint():
		return ""
	return executable(String(EditorInterface.get_editor_settings().get_setting(BLENDER_PATH_SETTING)))


## Whether opening [param asset_path] needs Blender's executable that the editor does not know yet: a model with
## no .blend source has to be imported by Blender itself (a .blend opens with the system's program).
static func needs_executable(asset_path: String) -> bool:
	return can_open(asset_path) and source_of(asset_path, sources_folder()) == "" and editor_executable() == ""


## Open [param asset_path] in Blender. Returns what happened, to show the user: {"ok": bool, "text": String}.
static func launch(asset_path: String) -> Dictionary:
	if not can_open(asset_path):
		return _said(false, "%s is a Godot scene, not a model: open one of its models in Blender." % asset_path.get_file())
	var source := source_of(asset_path, sources_folder())
	var blender := editor_executable()
	if blender == "":
		if source != "" and OS.shell_open(disk_path(source)) == OK:
			return _said(true, "Blender opens %s (it takes a few seconds)." % source.get_file())
		return _said(false, ("Set Blender's executable in Editor Settings > FileSystem > Import > Blender > Blender "
				+ "Path to open %s in Blender.") % asset_path.get_file())
	if OS.create_process(blender, arguments(asset_path, source)) == -1:
		return _said(false, "Blender could not be started: %s" % blender)
	if source != "":
		return _said(true, "Blender opens %s (it takes a few seconds)." % source.get_file())
	return _said(true, "Blender opens and imports %s in an empty scene (%s)." % [asset_path.get_file(), _no_source()])


## Why a model had no source to open, in the user's terms.
static func _no_source() -> String:
	if sources_folder() == "":
		return "the Blender sources' folder is not set: right click > Blender sources folder…"
	return "no .blend at its path in the Blender sources"


static func _said(ok: bool, text: String) -> Dictionary:
	return {"ok": ok, "text": text}
