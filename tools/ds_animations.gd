extends Node

## Our own animations: where they are, what sets them apart from the bought library's (Quaternius' UAL), and how they get into the
## game. Each is a file of FOLDER named with PREFIX (ds_walk.res): what the game plays without that prefix is still to be made by
## us. test/animation/mocap_edit_build.gd writes them from motion-capture takes.
##
## Run as a scene, this puts them in the library the characters play (LIBRARY), takes out of it the bought ones they replace
## (REPLACED), and says which of the others the game still plays:
##   godot --headless --path . res://tools/ds_animations.tscn
## To run again once a file comes or goes. One that changes needs nothing: the library refers to the files.

const FOLDER := "res://assets/_universe/characters/humanoids/animations"
const PREFIX := "ds_"
const LIBRARY := "res://assets/_universe/characters/humanoids/man_ddurieux_animations.res"
const BODY := "res://assets/_universe/characters/humanoids/man_ddurieux.glb"
## The bought ones ours play instead of. A rebuild of the library (addons/dyingstar/build_retargeted_animations.gd) leaves them out.
const REPLACED: Array[StringName] = [&"Idle", &"Idle_LookAround", &"Idle_FoldArms", &"Walk", &"Walk_Carry"]
## Where the game names the clips it plays (named_in).
const GAME_FOLDERS: Array[String] = ["res://scenes", "res://levels", "res://ui"]


func _ready() -> void:
	var library := load(LIBRARY) as AnimationLibrary
	var body: Node3D = (load(BODY) as PackedScene).instantiate()
	var skeleton := body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	put_in(library, skeleton, String(body.get_path_to(skeleton)))
	body.free()
	var status: int = ResourceSaver.save(library, LIBRARY)
	print("[ds_animations] %d animations in %s, %d of them ours (%s)" % [library.get_animation_list().size(), LIBRARY.get_file(),
			files().size(), error_string(status)])
	var named: Dictionary = named_in(GAME_FOLDERS)
	var bought: PackedStringArray = []
	for clip_name: StringName in library.get_animation_list():
		if named.has(clip_name) and not String(clip_name).begins_with(PREFIX):
			bought.append(clip_name)
	print("[ds_animations] still to be made by us, %d the game names: %s" % [bought.size(), ", ".join(bought)])
	get_tree().quit(status)


## Our animations: the paths of their files.
static func files() -> PackedStringArray:
	var found: PackedStringArray = []
	for file in DirAccess.get_files_at(FOLDER):
		if file.begins_with(PREFIX) and file.get_extension() == "res":
			found.append(FOLDER.path_join(file))
	return found


## Puts our animations in the library, takes out of it the ones they replace, and has each of the others say where every bone is
## (complete). `prefix`: the skeleton's path in their tracks. Again on the same library, it changes nothing.
static func put_in(library: AnimationLibrary, skeleton: Skeleton3D, prefix: String) -> void:
	for clip_name in library.get_animation_list():
		if REPLACED.has(clip_name) or String(clip_name).begins_with(PREFIX):
			library.remove_animation(clip_name)
		else:
			complete(library.get_animation(clip_name), skeleton, prefix)
	for path in files():
		library.add_animation(StringName(path.get_file().get_basename()), load(path) as Animation)


## Holds at rest the bones the animation says nothing about, all but the root, which nothing moves: a bone without a track keeps
## whatever the animation before it did there. `prefix`: the skeleton's path in its tracks. Returns those bones.
static func complete(animation: Animation, skeleton: Skeleton3D, prefix: String) -> PackedStringArray:
	var held: PackedStringArray = []
	for bone in skeleton.get_bone_count():
		var path: NodePath = NodePath("%s:%s" % [prefix, skeleton.get_bone_name(bone)])
		if skeleton.get_bone_parent(bone) == -1 or animation.find_track(path, Animation.TYPE_ROTATION_3D) != -1:
			continue
		var track: int = animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(track, path)
		animation.rotation_track_insert_key(track, 0.0, skeleton.get_bone_rest(bone).basis.get_rotation_quaternion())
		held.append(skeleton.get_bone_name(bone))
	return held


## Every name written &"so" in the scripts, scenes and resources of `folders`: name -> the first file it is in. A clip's is among
## them, whatever plays it.
static func named_in(folders: Array[String]) -> Dictionary:
	var literal: RegEx = RegEx.create_from_string("&\"(\\w+)\"")
	var named: Dictionary = {}
	var pending: Array[String] = folders.duplicate()
	while not pending.is_empty():
		var folder: String = pending.pop_back()
		for inside in DirAccess.get_directories_at(folder):
			pending.append(folder.path_join(inside))
		for file in DirAccess.get_files_at(folder):
			if not file.get_extension() in ["gd", "tscn", "tres"]:
				continue
			var path: String = folder.path_join(file)
			for found in literal.search_all(FileAccess.get_file_as_string(path)):
				if not named.has(StringName(found.get_string(1))):
					named[StringName(found.get_string(1))] = path
	return named
