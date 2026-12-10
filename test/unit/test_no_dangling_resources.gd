extends GutTest
## Every scene and resource names files that exist, and nothing the game ships reads from assets_blender/.
##
## A pull request is tested on its own base: one that still names a material another pull request moved passes
## alone, and the build of the merged develop drew it without its material (the loose wheel's tyre after the
## material library moved its materials, playtest 2026-12-09). Godot falls back on the uid when the path is gone,
## but only while that uid still exists; a path without one loads nothing. assets_blender/ holds the Blender
## sources: the build deletes it before the export (build-client.yaml), so a texture read from there is missing
## in every build while it shows in the editor (the iron ore drew without its texture).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_no_dangling_resources.gd -gexit

## Where the scanned scenes and resources live.
const ROOTS: PackedStringArray = ["res://assets", "res://scenes", "res://levels", "res://server", "res://ui", "res://nova",
		"res://xr", "res://tools", "res://addons/dyingstar"]
## The Blender sources, deleted before the export.
const BLENDER_ONLY := "res://assets_blender/"

var _ext_path := RegEx.create_from_string("^\\[ext_resource [^\\]]*path=\"(res://[^\"]+)\"")


## Every .tscn and .tres under [param folder].
func _files(folder: String, out: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() in ["tscn", "tres"]:
			out.append(folder.path_join(file))
	for sub in DirAccess.get_directories_at(folder):
		if not sub.begins_with("."):
			_files(folder.path_join(sub), out)


## The res:// paths of [param path]'s ext_resources: its header, read up to the first node or resource.
func _ext_paths(path: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line()
		if line.begins_with("[node") or line.begins_with("[sub_resource") or line.begins_with("[resource"):
			break
		var found := _ext_path.search(line)
		if found != null:
			out.append(found.get_string(1))
	return out


func _scanned() -> PackedStringArray:
	var files: PackedStringArray = []
	for root in ROOTS:
		if DirAccess.dir_exists_absolute(root):
			_files(root, files)
	return files


func test_every_ext_resource_exists() -> void:
	var files := _scanned()
	assert_gt(files.size(), 500, "the project's scenes and resources were found")
	var dangling: PackedStringArray = []
	for file in files:
		for target in _ext_paths(file):
			if not FileAccess.file_exists(target):
				dangling.append("%s -> %s" % [file, target])
	assert_eq(dangling.size(), 0, "named but gone (point them at the file's new place):\n  " + "\n  ".join(dangling))


func test_nothing_shipped_reads_the_blender_sources() -> void:
	var from_blender: PackedStringArray = []
	for file in _scanned():
		for target in _ext_paths(file):
			if target.begins_with(BLENDER_ONLY):
				from_blender.append("%s -> %s" % [file, target])
	assert_eq(from_blender.size(), 0, "deleted before the export, missing in every build (move the file under "
			+ "assets/, a library map beside its material):\n  " + "\n  ".join(from_blender))
