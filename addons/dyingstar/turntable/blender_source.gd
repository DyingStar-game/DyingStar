@tool
extends RefCounted

## "Open in Blender" for an asset of the TurnTable's list. A model whose Blender source is in the repository
## opens that source: the .blend under assets_blender/ at the model's own path
## (res://assets/x/crate.glb -> res://assets_blender/x/crate.blend). A model with no source opens in an empty
## Blender scene with the model imported, to look at it. A Godot scene (.tscn) is not a model: nothing to open.
##
## Blender is the one set in Editor Settings > FileSystem > Import > Blender > Blender Path. With none set, a
## .blend still opens with the program the system opens .blend files with; importing a model needs the path.
##
## Pure but for launch(): the file lookups are handed in, so it is unit-tested without the files.

## Where the models' Blender sources live, at the same path as the model under ASSETS.
const SOURCES := "res://assets_blender/"
const ASSETS := "res://assets/"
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


## The .blend [param asset_path] is made from, "" when the repository has none. [param exists] tells whether a
## file exists (res:// path -> bool); FileAccess.file_exists when not given.
static func source_of(asset_path: String, exists: Callable = Callable()) -> String:
	if asset_path.get_extension().to_lower() == "blend":
		return asset_path
	if not asset_path.begins_with(ASSETS):
		return ""
	var source := SOURCES + asset_path.trim_prefix(ASSETS).get_basename() + ".blend"
	var found: bool = exists.call(source) if exists.is_valid() else FileAccess.file_exists(source)
	return source if found else ""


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
	return can_open(asset_path) and source_of(asset_path) == "" and editor_executable() == ""


## Open [param asset_path] in Blender. Returns what happened, to show the user: {"ok": bool, "text": String}.
static func launch(asset_path: String) -> Dictionary:
	if not can_open(asset_path):
		return _said(false, "%s is a Godot scene, not a model: open one of its models in Blender." % asset_path.get_file())
	var source := source_of(asset_path)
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
	return _said(true, "Blender opens and imports %s in an empty scene (it has no .blend source in assets_blender/)."
			% asset_path.get_file())


static func _said(ok: bool, text: String) -> Dictionary:
	return {"ok": ok, "text": text}
