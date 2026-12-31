extends Node

## Makes the game's own animations out of motion-capture takes, and a scene to look at them and edit them in the editor.
##
## Every multi-camera keypoints take found under `takes_dir` (<take>/<take>_kp3d.npz, written by
## tools/character/mocap/triangulate.py) is converted for our character and saved as one Animation file in
## `out_dir`, ds_<take>.res (the prefix of our own animations, see tools/ds_animations.gd), its tracks named as the game's
## AnimationPlayer wants them. `scene_path` gets the character, an AnimationPlayer holding them all and a floor: open it
## in the editor, select the AnimationPlayer and pick an animation. Keys can be moved, changed or deleted, the clip trimmed;
## saving the scene saves the Animation files, the very ones the game plays.
##
##   godot --headless --path . res://test/animation/mocap_edit_build.tscn -- --takes=/path/to/session
##       [--out=res://assets/_universe/characters/humanoids/animations] [--scene=res://test/animation/mocap_edit.tscn] [--in-place]
##       [--trims=/path/to/trims.json]
## With an `--out=` and no `--scene=` (a trial), the scene is written beside the animations: the game's own is left alone.
##
## Trimming: a JSON file (default <takes>/trims.json) keeps part of a take and can rename it:
##   {"take_10": {"start": 1.5, "end": 6.2, "name": "carry_box"}, "take_03": {"start": 2.0}}
## Seconds are those of the untrimmed take (the Animation panel's timeline). The kept part starts at the middle
## of the scene, where the character stands on its first frame, facing the way it faces on average. A take can give several clips,
## each under its own name:
##   {"idle_with_box": {"take": "lift_box_floor", "start": 9.4, "end": 12.1, "loop": true}}
##
## Following one another: the same file says which clips are loops and what each is played between; they are then cut inside
## those seconds and joined without a jump (see clip_seams.gd for the keys and what they do):
##   {"idle": {"start": 7.9, "end": 13.1, "loop": true}, "walk": {"start": 4.0, "end": 11.1, "loop": "stride", "starts_like": "idle"},
##    "idle_2": {"start": 4.3, "end": 12.8, "from": "idle", "to": "idle"}}
## A gesture that takes something off the ground or lays it there gets markers on its timeline: the part worth playing, and when
## the hands have it or let go of it (see clip_gesture.gd).
##
## Faster walks: "paces" makes some out of a walk filmed on a treadmill, one per speed (m/s), named after it (walk_150 for 1.5 m/s;
## see clip_paces.gd):
##   {"walk": {"start": 4.0, "end": 11.1, "loop": "stride", "paces": [1.0, 1.5, 2.0]}}
##
## Building again overwrites the Animation files: edits made in the editor are lost, keep a copy of those to keep. A clip that is
## new or gone is put in the library the characters play, or taken out of it, by res://tools/ds_animations.tscn.

const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const ClipSeams := preload("res://test/animation/clip_seams.gd")
const ClipGesture := preload("res://test/animation/clip_gesture.gd")
const ClipPaces := preload("res://test/animation/clip_paces.gd")
const DsAnimations := preload("res://tools/ds_animations.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")

## Folder holding one sub-folder per take (<take>/<take>_kp3d.npz); `--takes=` on the command line wins.
@export_global_dir var takes_dir: String = ""
## Folder (res://) the converted Animation files are written to; `--out=` wins.
@export_dir var out_dir: String = DsAnimations.FOLDER
## Scene (res://) to write, with the character and its animations; `--scene=` wins.
@export_file("*.tscn") var scene_path: String = "res://test/animation/mocap_edit.tscn"
## JSON file of the parts to keep, per take: {"<take>": {"start": s, "end": s, "name": "<animation>"}}, every key
## optional, and of what they are played between ("loop", "starts_like", "from", "to": see clip_seams.gd); with "take", the key is
## the clip's name instead of its take's; "paces" asks for faster versions of a walk (m/s). Empty = <takes_dir>/trims.json when
## there is one. `--trims=` wins.
@export_global_file("*.json") var trims_path: String = ""
## Drop the hips' travel across the floor (keeps their height and sway), as a game clip driven by the character
## controller needs. Off keeps the takes as filmed.
@export var in_place: bool = false


func _ready() -> void:
	var options: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		options[arg.get_slice("=", 0)] = arg.substr(arg.find("=") + 1)
	takes_dir = options.get("--takes", takes_dir)
	trims_path = options.get("--trims", trims_path)
	in_place = in_place or options.has("--in-place")
	if options.has("--out"):
		out_dir = options["--out"]
		scene_path = out_dir.path_join(scene_path.get_file())
	scene_path = options.get("--scene", scene_path)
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
	# As in the game (human_puppet.tscn), the AnimationPlayer animates from the body: the same files play in both.
	var prefix: String = String(body.get_path_to(skeleton))

	var trims: Dictionary = _read_trims()
	for clip_name in trims:
		var take_name: String = trims[clip_name].get("take", clip_name)
		if not takes.has(takes_dir.path_join(take_name).path_join(take_name + "_kp3d.npz")):
			push_error("[MocapEdit] trims: '%s' is made from no take of the session" % clip_name)
	var library: AnimationLibrary = AnimationLibrary.new()
	var rig: ClipSeams.Rig = ClipSeams.Rig.new(skeleton)
	var to_join: Dictionary = {}  # animation name -> the whole take, as a ClipSeams.Clip
	var wishes: Dictionary = {}  # animation name -> what trims.json asks of it
	for take in takes:
		var whole = null  # the take converted from end to end: every clip joined to others is cut from it
		var clips: Dictionary = _clips_of(take, trims)
		for clip_name in clips:
			var trim: Dictionary = clips[clip_name]
			var joined: bool = _is_joined(trim)
			var kept: String = ""
			var result = whole
			if not joined or whole == null:
				var capture = KeypointsMotion.load_capture(take)
				if capture.error != "":
					push_error("[MocapEdit] %s: %s" % [clip_name, capture.error])
					continue
				kept = "" if joined else _trim(capture, trim)
				result = KeypointsMotion.convert(capture, skeleton, prefix, in_place)
				if result.error != "":
					push_error("[MocapEdit] %s: %s" % [clip_name, result.error])
					continue
			if joined:
				whole = result
				to_join[clip_name] = ClipSeams.read(result.animation, result.fps, rig)
				wishes[clip_name] = trim
			else:
				_keep(library, clip_name, result.animation, result.fps, kept, skeleton, prefix)
	var chained: Dictionary = ClipSeams.chain(to_join, wishes, rig)
	if chained["error"] != "":
		push_error("[MocapEdit] trims: %s" % chained["error"])
		return 1
	for clip_name in chained["clips"]:
		var clip: ClipSeams.Clip = chained["clips"][clip_name]
		_keep_joined(library, clip_name, clip, ", " + String(chained["notes"][clip_name]), rig, prefix)
		for speed in wishes[clip_name].get("paces", []):
			if float(speed) < clip.belt.length() or clip.belt == Vector3.ZERO:
				push_error("[MocapEdit] %s: no walk at %s m/s out of one filmed at %.2f" % [clip_name, speed, clip.belt.length()])
				continue
			var faster: ClipSeams.Clip = ClipPaces.pace(clip, float(speed), rig)
			_keep_joined(library, "%s_%03d" % [clip_name, roundi(float(speed) * 100.0)], faster, ClipPaces.note(faster), rig, prefix)
	if library.get_animation_list().is_empty():
		return 1

	var player: AnimationPlayer = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	root.add_child(player)
	player.owner = root
	player.root_node = player.get_path_to(body)
	player.add_animation_library(&"", library)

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
	print("MOCAPEDIT wrote %s with %d animations" % [scene_path, library.get_animation_list().size()])
	return 0


## The clips made from a take: name -> what is asked of it (nothing, for a take no one names).
func _clips_of(take: String, trims: Dictionary) -> Dictionary:
	var take_name: String = take.get_file().trim_suffix("_kp3d.npz")
	var own: Dictionary = trims.get(take_name, {})
	var own_name: String = own.get("name", take_name)
	var clips: Dictionary = {own_name: own}
	for clip_name in trims:
		if trims[clip_name].get("take", "") == take_name:
			clips[clip_name] = (trims[clip_name] as Dictionary).duplicate()
			clips[clip_name].erase("take")
			if _is_joined(own):  # then it is placed by it: see ClipSeams.chain
				clips[clip_name]["take"] = own_name
	return clips


## Whether a clip is cut and joined to others, or only trimmed.
func _is_joined(trim: Dictionary) -> bool:
	return ClipSeams.is_loop(trim) or trim.has("from") or trim.has("to")


## Writes a clip that was cut and joined to others, with its markers, and saves it.
func _keep_joined(library: AnimationLibrary, clip_name: String, clip: ClipSeams.Clip, note: String, rig: ClipSeams.Rig,
		prefix: String) -> void:
	var animation: Animation = ClipSeams.write(clip, prefix, rig)
	_keep(library, clip_name, animation, clip.fps, note + ClipGesture.mark(animation, clip), rig.skeleton, prefix)


## Saves an animation as a file of its own, under the prefix of our own animations, and puts it in the library.
func _keep(library: AnimationLibrary, clip_name: String, animation: Animation, fps: float, note: String, skeleton: Skeleton3D,
		prefix: String) -> void:
	clip_name = DsAnimations.PREFIX + clip_name
	DsAnimations.complete(animation, skeleton, prefix)
	var path: String = out_dir.path_join(clip_name + ".res")
	var saved: int = ResourceSaver.save(animation, path)
	if saved != OK:
		push_error("[MocapEdit] cannot save %s (%s)" % [path, error_string(saved)])
		return
	# Loaded back from its file, the animation stays a file of its own in the scene (not a copy inside it).
	var kept: Animation = ResourceLoader.load(path, "Animation", ResourceLoader.CACHE_MODE_REPLACE)
	library.add_animation(StringName(clip_name), kept)
	print("MOCAPEDIT %s: %d frames @ %.0f fps (%.2f s)%s -> %s" % [clip_name, int(round(kept.length * fps)) + 1, fps, kept.length, note, path])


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
