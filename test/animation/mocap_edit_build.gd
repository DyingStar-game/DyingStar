extends Node

## Builds a scene to look at and edit motion-capture takes in the editor's Animation panel.
##
## Every multi-camera keypoints take found under `takes_dir` (<take>/<take>_kp3d.npz, written by
## tools/character/mocap/triangulate.py) is converted for our character and saved as one Animation file in
## `out_dir`; `scene_path` gets the character, an AnimationPlayer holding them all (library "mocap") and a floor.
## Open that scene in the editor, select the AnimationPlayer and pick a take: keys can be moved, changed or
## deleted, the clip trimmed, and saving the scene saves the Animation files.
##
##   godot --headless --path . res://test/animation/mocap_edit_build.tscn -- --takes=/path/to/session
##       [--out=res://test/animation/mocap_takes] [--scene=res://test/animation/mocap_edit.tscn] [--in-place]
##       [--trims=/path/to/trims.json]
##
## Trimming: a JSON file (default <takes>/trims.json) keeps part of a take and can rename it:
##   {"take_10": {"start": 1.5, "end": 6.2, "name": "carry_box"}, "take_03": {"start": 2.0}}
## Seconds are those of the untrimmed take (the Animation panel's timeline). The kept part starts at the middle
## of the scene, where the character stands on its first frame, facing the way it faces on average.
##
## Building again overwrites the Animation files: edits made in the editor are lost, keep a copy of those to keep.

const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")

## Folder holding one sub-folder per take (<take>/<take>_kp3d.npz); `--takes=` on the command line wins.
@export_global_dir var takes_dir: String = ""
## Folder (res://) the converted Animation files are written to; `--out=` wins.
@export_dir var out_dir: String = "res://test/animation/mocap_takes"
## Scene (res://) to write, with the character and the takes; `--scene=` wins.
@export_file("*.tscn") var scene_path: String = "res://test/animation/mocap_edit.tscn"
## JSON file of the parts to keep, per take: {"<take>": {"start": s, "end": s, "name": "<animation>"}}, every key
## optional; empty = <takes_dir>/trims.json when there is one. `--trims=` wins.
@export_global_file("*.json") var trims_path: String = ""
## Drop the hips' travel across the floor (keeps their height and sway), as a game clip driven by the character
## controller needs. Off keeps the takes as filmed.
@export var in_place: bool = false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--takes="):
			takes_dir = arg.trim_prefix("--takes=")
		elif arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--scene="):
			scene_path = arg.trim_prefix("--scene=")
		elif arg.begins_with("--trims="):
			trims_path = arg.trim_prefix("--trims=")
		elif arg == "--in-place":
			in_place = true
	var status: int = _build()
	get_tree().quit(status)


func _build() -> int:
	var takes: PackedStringArray = _find_takes()
	if takes.is_empty():
		push_error("[MocapEdit] no <take>/<take>_kp3d.npz under '%s'" % takes_dir)
		return 1
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))

	var root: Node3D = Node3D.new()
	root.name = "MocapEdit"
	add_child(root)
	var body: Node3D = BODY_SCENE.instantiate()
	body.name = "Body"
	root.add_child(body)
	body.owner = root
	var skeleton: Skeleton3D = body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	# The AnimationPlayer animates from the scene's root: the tracks go through "Body".
	var prefix: String = String(root.get_path_to(skeleton))

	var trims: Dictionary = _read_trims()
	var library: AnimationLibrary = AnimationLibrary.new()
	for take in takes:
		var take_name: String = take.get_file().trim_suffix("_kp3d.npz")
		var capture = KeypointsMotion.load_capture(take)
		if capture.error != "":
			push_error("[MocapEdit] %s: %s" % [take_name, capture.error])
			continue
		var trim: Dictionary = trims.get(take_name, {})
		var kept: String = _trim(capture, trim)
		take_name = String(trim.get("name", take_name))
		var result = KeypointsMotion.convert(capture, skeleton, prefix, in_place)
		if result.error != "":
			push_error("[MocapEdit] %s: %s" % [take_name, result.error])
			continue
		var path: String = out_dir.path_join(take_name + ".res")
		var saved: int = ResourceSaver.save(result.animation, path)
		if saved != OK:
			push_error("[MocapEdit] cannot save %s (%s)" % [path, error_string(saved)])
			continue
		# Loaded back from its file, the animation stays a file of its own in the scene (not a copy inside it).
		var animation: Animation = ResourceLoader.load(path, "Animation", ResourceLoader.CACHE_MODE_REPLACE)
		library.add_animation(StringName(take_name), animation)
		print("MOCAPEDIT %s: %d frames @ %.0f fps (%.2f s)%s -> %s" % [take_name, result.frames, result.fps, animation.length,
				kept, path])
	if library.get_animation_list().is_empty():
		return 1

	var player: AnimationPlayer = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	root.add_child(player)
	player.owner = root
	player.add_animation_library(&"mocap", library)

	var floor_mesh: MeshInstance3D = MeshInstance3D.new()
	floor_mesh.name = "Floor"
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(8.0, 8.0)
	var floor_material: StandardMaterial3D = StandardMaterial3D.new()
	floor_material.albedo_color = Color(0.55, 0.55, 0.5)
	plane.material = floor_material
	floor_mesh.mesh = plane
	root.add_child(floor_mesh)
	floor_mesh.owner = root

	var scene: PackedScene = PackedScene.new()
	var packed: int = scene.pack(root)
	if packed == OK:
		packed = ResourceSaver.save(scene, scene_path)
	if packed != OK:
		push_error("[MocapEdit] cannot write %s (%s)" % [scene_path, error_string(packed)])
		return 1
	print("MOCAPEDIT wrote %s with %d takes (library 'mocap')" % [scene_path, library.get_animation_list().size()])
	return 0


## The trims file as a Dictionary (empty when there is none).
func _read_trims() -> Dictionary:
	var path: String = trims_path if trims_path != "" else takes_dir.path_join("trims.json")
	if not FileAccess.file_exists(path):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (data is Dictionary):
		push_error("[MocapEdit] %s is not a JSON object: no take is trimmed" % path)
		return {}
	return data


## Keeps the capture's frames between trim["start"] and trim["end"] (seconds, either optional). Returns a note
## for the log.
func _trim(capture: RefCounted, trim: Dictionary) -> String:
	if not (trim.has("start") or trim.has("end")):
		return ""
	var count: int = KeypointsMotion.POINT_COUNT
	var first: int = clampi(int(round(float(trim.get("start", 0.0)) * capture.fps)), 0, capture.frames - 2)
	var last: int = clampi(int(round(float(trim.get("end", 1e9)) * capture.fps)), first + 1, capture.frames - 1)
	capture.points = capture.points.slice(first * count, (last + 1) * count)
	capture.valid = capture.valid.slice(first * count, (last + 1) * count)
	capture.finger_axes = capture.finger_axes.slice(first * 10, (last + 1) * 10)
	capture.frames = last - first + 1
	return ", kept %.2f-%.2f s" % [first / capture.fps, last / capture.fps]


## Every <take>/<take>_kp3d.npz under takes_dir, sorted by take name.
func _find_takes() -> PackedStringArray:
	var found: PackedStringArray = []
	var dir: DirAccess = DirAccess.open(takes_dir)
	if dir == null:
		return found
	var names: PackedStringArray = dir.get_directories()
	names.sort()
	for take_name in names:
		var path: String = takes_dir.path_join(take_name).path_join(take_name + "_kp3d.npz")
		if FileAccess.file_exists(path):
			found.append(path)
	return found
