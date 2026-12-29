extends Node3D

## Measures how far a converted take is from what was filmed, instead of judging it by eye: where the wrists and the
## ankles are, how much the elbows and knees bend, which way the palms and every phalanx point, how much all of it
## trembles and how far a foot that stays put slides.
##
##   godot --headless --path . res://test/animation/mocap_check.tscn -- --keypoints=<take>_kp3d.npz
##       [--person-arms] [--from=100 --to=110] [--dump=/path/hands.bin]
##
## --from / --to print those frames' hands one by one. --dump writes the character's arm and hand joints back in the
## capture's space (float32: frames x 2 sides x (shoulder, elbow, the hand's 21 points) x 3), to draw them over the
## pictures.

const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")

var _skeleton: Skeleton3D
var _tips: Dictionary = {}  # finger name with its side -> its tip in the last phalanx's frame


func _ready() -> void:
	var options: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		options[arg.get_slice("=", 0)] = arg.get_slice("=", 1)
	var body: Node3D = BODY_SCENE.instantiate()
	add_child(body)
	_skeleton = body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var capture = KeypointsMotion.load_capture(options.get("--keypoints", ""))
	if capture.error != "":
		print("CHECK error: %s" % capture.error)
		get_tree().quit(1)
		return
	var as_filmed: bool = options.has("--person-arms")
	var prefix: String = String(body.get_path_to(_skeleton))
	var result = KeypointsMotion.convert(capture, _skeleton, prefix, false)
	if as_filmed:
		KeypointsMotion.stretch_arms(capture, _skeleton, result.arm_ratio)
		result = KeypointsMotion.convert(capture, _skeleton, prefix, false, 1.0, 0.0, 0.0, true)
	var player: AnimationPlayer = AnimationPlayer.new()
	add_child(player)
	player.root_node = player.get_path_to(body)
	var library: AnimationLibrary = AnimationLibrary.new()
	library.add_animation(&"take", result.animation)
	player.add_animation_library(&"check", library)
	player.play(&"check/take")
	player.pause()
	_find_tips()
	_measure(capture, result, player, options)
	get_tree().quit()


func _measure(capture: RefCounted, result: RefCounted, player: AnimationPlayer, options: Dictionary) -> void:
	var to_skeleton: Transform3D = result.capture_to_skeleton
	var to_capture: Transform3D = to_skeleton.affine_inverse()
	var dumped: PackedFloat32Array = []
	var gaps: Dictionary = {}  # what is measured -> one value a frame (both hands together)
	var tracks: Dictionary = {}  # what may tremble -> the directions, frame after frame
	var feet: Array = [[], []]  # per side, per frame: [the character's ankle, the filmed one]
	for frame in capture.frames:
		player.seek(minf(float(frame) / capture.fps, player.current_animation_length - 1e-4), true)  # the very end is the start: it loops
		_skeleton.force_update_all_bone_transforms()
		var palms: Array[Vector3] = []
		var filmed_palms: Array[Vector3] = []
		var wrists: Array[Vector3] = []
		var filmed_wrists: Array[Vector3] = []
		var line: String = ""
		for side in 2:
			var name: String = KeypointsMotion.SIDES[side]
			var rig: PackedVector3Array = _arm_points(name)
			var filmed: PackedVector3Array = _filmed_points(capture, to_skeleton, frame, side)
			for p in rig:
				var q: Vector3 = to_capture * p
				dumped.append_array(PackedFloat32Array([q.x, q.y, q.z]))
			_add(gaps, "wrist off where it was filmed (cm)", rig[2].distance_to(filmed[2]) * 100.0)
			var bend: float = rad_to_deg((rig[1] - rig[0]).angle_to(rig[2] - rig[1]))
			var filmed_bend: float = rad_to_deg((filmed[1] - filmed[0]).angle_to(filmed[2] - filmed[1]))
			_add(gaps, "%s elbow bend, character (deg)" % name.to_lower(), bend)
			_add(gaps, "%s elbow bend, person (deg)" % name.to_lower(), filmed_bend)
			_add(tracks, name + " upper arm", (rig[1] - rig[0]).normalized())
			_add(tracks, name + " forearm", (rig[2] - rig[1]).normalized())
			var normal: Vector3 = _palm_normal(rig, side)
			var filmed_normal: Vector3 = _palm_normal(filmed, side)
			_add(gaps, "palm turned away from the filmed one (deg)", rad_to_deg(normal.angle_to(filmed_normal)))
			_add(tracks, name + " palm", normal)
			var knuckle: Vector3 = _palm_axes(filmed, side) * (_palm_axes(rig, side).transposed() * (rig[4] - rig[2]))
			_add(gaps, "thumb's knuckle off the filmed one, in the hand (cm)", knuckle.distance_to(filmed[4] - filmed[2]) * 100.0)
			for finger in 5:
				for segment in 3:
					var a: int = 3 + finger * 4 + segment
					var kind: String = "thumb" if finger == 0 else "fingers"
					_add(gaps, "%s, phalanx %d off the filmed direction (deg)" % [kind, segment + 1],
							rad_to_deg((rig[a + 1] - rig[a]).angle_to(filmed[a + 1] - filmed[a])))
					_add(tracks, "%s %s" % [name, kind], (rig[a + 1] - rig[a]).normalized(), "%d %d" % [finger, segment])
			palms.append((rig[2] + rig[11]) * 0.5)
			filmed_palms.append((filmed[2] + filmed[11]) * 0.5)
			wrists.append(rig[2])
			filmed_wrists.append(filmed[2])
			line += " | %s wrist off %4.1f cm, elbow %3.0f (filmed %3.0f), palm off %3.0f deg" % [name.to_lower(),
					rig[2].distance_to(filmed[2]) * 100.0, bend, filmed_bend, rad_to_deg(normal.angle_to(filmed_normal))]
		for side in 2:
			var leg: PackedVector3Array = []
			var filmed_leg: PackedVector3Array = []
			var seen: bool = true
			for bone in KeypointsMotion.LEG_BONES:
				leg.append(_skeleton.get_bone_global_pose(_skeleton.find_bone(KeypointsMotion.SIDES[side] + bone)).origin)
			for k in [KeypointsMotion.L_HIP, KeypointsMotion.L_KNEE, KeypointsMotion.L_ANKLE]:
				var point: int = frame * KeypointsMotion.POINT_COUNT + k + side
				filmed_leg.append(to_skeleton * capture.points[point])
				seen = seen and capture.valid[point] == 1
			if not seen:
				continue
			var knee: float = rad_to_deg((leg[1] - leg[0]).angle_to(leg[2] - leg[1]))
			var filmed_knee: float = rad_to_deg((filmed_leg[1] - filmed_leg[0]).angle_to(filmed_leg[2] - filmed_leg[1]))
			_add(gaps, "ankle off where it was filmed (cm)", leg[2].distance_to(filmed_leg[2]) * 100.0)
			_add(gaps, "hip off where it was filmed (cm)", leg[0].distance_to(filmed_leg[0]) * 100.0)
			_add(gaps, "knee off where it was filmed (cm)", leg[1].distance_to(filmed_leg[1]) * 100.0)
			_add(gaps, "knee bent otherwise than filmed (deg)", absf(knee - filmed_knee))
			feet[side].append([leg[2], filmed_leg[2]])
			line += " | %s ankle off %4.1f cm, knee %3.0f (filmed %3.0f)" % [KeypointsMotion.SIDES[side].to_lower(),
					leg[2].distance_to(filmed_leg[2]) * 100.0, knee, filmed_knee]
		var line_head: String = _measure_head(capture, to_skeleton, frame, gaps)
		var between: Vector3 = filmed_wrists[0] - filmed_wrists[1]
		var turned: float = rad_to_deg((wrists[0] - wrists[1]).angle_to(between))
		if between.length() < KeypointsMotion.HANDS_TOGETHER_M.x:
			_add(gaps, "hands together: distance between them off by (cm)",
					absf(wrists[0].distance_to(wrists[1]) - between.length()) * 100.0)
			_add(gaps, "hands together: line between them turned by (deg)", turned)
		if frame >= int(options.get("--from", "1")) and frame <= int(options.get("--to", "0")):
			print("CHECK %4d | palms apart %5.1f cm (filmed %5.1f), turned %2.0f deg%s%s" % [frame, palms[0].distance_to(palms[1]) * 100.0,
					filmed_palms[0].distance_to(filmed_palms[1]) * 100.0, turned, line, line_head])
	for what in gaps:
		var values: Array = gaps[what]
		values.sort()
		print("CHECK %-52s median %5.1f   95 %% under %5.1f   worst %5.1f" % [what, values[values.size() / 2],
				values[values.size() * 95 / 100], values[values.size() - 1]])
	for bone_name in result.limited:
		var limited: Array = result.limited[bone_name]
		print("CHECK brought back inside its joint, %-17s on %4d frames, by %3.0f deg at most (bend %d, side %d, twist %d)" % [
				bone_name, limited[0], limited[1], limited[2][0], limited[2][1], limited[2][2]])
	_print_trembling(tracks)
	_print_sliding(feet, capture.fps)
	if options.has("--dump"):
		var file: FileAccess = FileAccess.open(options["--dump"], FileAccess.WRITE)
		file.store_buffer(dumped.to_byte_array())


## The middle of the ears, as the retarget's rest head carries it, and the middle of the shoulders against the filmed ones.
func _measure_head(capture: RefCounted, to_skeleton: Transform3D, frame: int, gaps: Dictionary) -> String:
	var b: int = frame * KeypointsMotion.POINT_COUNT
	for k in [KeypointsMotion.L_EAR, KeypointsMotion.R_EAR, KeypointsMotion.L_SHOULDER, KeypointsMotion.R_SHOULDER]:
		if capture.valid[b + k] == 0:
			return ""
	var rest: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	var head: int = _skeleton.find_bone(&"Head")
	var ears: Vector3 = _skeleton.get_bone_global_pose(head) * (_skeleton.get_bone_global_rest(head).affine_inverse()
			* ((rest[KeypointsMotion.L_EAR] + rest[KeypointsMotion.R_EAR]) * 0.5))
	var shoulders: Vector3 = (_skeleton.get_bone_global_pose(_skeleton.find_bone(&"LeftUpperArm")).origin
			+ _skeleton.get_bone_global_pose(_skeleton.find_bone(&"RightUpperArm")).origin) * 0.5
	var filmed_ears: Vector3 = to_skeleton * ((capture.points[b + KeypointsMotion.L_EAR] + capture.points[b + KeypointsMotion.R_EAR]) * 0.5)
	var filmed_shoulders: Vector3 = to_skeleton * ((capture.points[b + KeypointsMotion.L_SHOULDER]
			+ capture.points[b + KeypointsMotion.R_SHOULDER]) * 0.5)
	var off: float = ears.distance_to(filmed_ears) * 100.0
	var turned: float = rad_to_deg((ears - shoulders).angle_to(filmed_ears - filmed_shoulders))
	_add(gaps, "head off where it was filmed (cm)", off)
	_add(gaps, "shoulders' middle off where it was filmed (cm)", shoulders.distance_to(filmed_shoulders) * 100.0)
	_add(gaps, "shoulders to head, turned from the filmed way (deg)", turned)
	return " | head off %4.1f cm, turned %3.0f deg, shoulders off %4.1f cm (head %s, filmed %s)" % [off, turned,
			shoulders.distance_to(filmed_shoulders) * 100.0, _cm(ears - shoulders), _cm(filmed_ears - filmed_shoulders)]


func _cm(v: Vector3) -> String:
	return "%.0f %.0f %.0f" % [v.x * 100.0, v.y * 100.0, v.z * 100.0]


## How much each direction changes course from one frame to the next: a steady or evenly moving limb gives 0.
func _print_trembling(tracks: Dictionary) -> void:
	var by_name: Dictionary = {}
	for key in tracks:
		var directions: Array = tracks[key]
		for i in range(1, directions.size() - 1):
			var course: Vector3 = (directions[i + 1] as Vector3) - 2.0 * (directions[i] as Vector3) + (directions[i - 1] as Vector3)
			_add(by_name, String(key).get_slice("#", 0), rad_to_deg(course.length()))
	for name in by_name:
		var values: Array = by_name[name]
		values.sort()
		print("CHECK trembling, %-24s median %.2f deg a frame, 95 %% under %.2f" % [name, values[values.size() / 2],
				values[values.size() * 95 / 100]])


## How far the character's ankle moves over half a second while the filmed one stays within a centimetre.
func _print_sliding(feet: Array, fps: float) -> void:
	var span: int = int(round(0.5 * fps))
	var slides: Array[float] = []
	for side in 2:
		for i in range(0, feet[side].size() - span):
			var still: bool = true
			for j in range(i, i + span + 1):
				still = still and (feet[side][j][1] as Vector3).distance_to(feet[side][i][1]) < 0.01
			if still:
				slides.append((feet[side][i + span][0] as Vector3).distance_to(feet[side][i][0]) * 100.0)
	slides.sort()
	if not slides.is_empty():
		print("CHECK a planted foot slides, over half a second (cm)       median %5.1f   95 %% under %5.1f   worst %5.1f" % [
				slides[slides.size() / 2], slides[slides.size() * 95 / 100], slides[slides.size() - 1]])


func _add(into: Dictionary, what: String, value: Variant, part: String = "") -> void:
	var key: String = what if part == "" else what + "#" + part
	if not into.has(key):
		into[key] = []
	(into[key] as Array).append(value)


## Out of the palm.
func _palm_normal(p: PackedVector3Array, side: int) -> Vector3:
	var normal: Vector3 = (p[7] - p[2]).cross(p[19] - p[2]).normalized()
	return normal if side == 1 else -normal


func _palm_axes(p: PackedVector3Array, side: int) -> Basis:
	var y: Vector3 = (p[11] - p[2]).normalized()
	var z: Vector3 = _palm_normal(p, side)
	z = (z - y * z.dot(y)).normalized()
	return Basis(y.cross(z), y, z)


## Shoulder, elbow, then the hand's 21 points (wrist first) of the character's `side`, skeleton space.
func _arm_points(side: String) -> PackedVector3Array:
	var out: PackedVector3Array = []
	for bone in ["UpperArm", "LowerArm", "Hand"]:
		out.append(_skeleton.get_bone_global_pose(_skeleton.find_bone(side + bone)).origin)
	for finger in KeypointsMotion.FINGERS:
		var last: Transform3D
		for segment in (KeypointsMotion.THUMB_BONES if finger == "Thumb" else KeypointsMotion.FINGER_BONES):
			last = _skeleton.get_bone_global_pose(_skeleton.find_bone(side + finger + segment))
			out.append(last.origin)
		out.append(last * (_tips[side + finger] as Vector3))
	return out


func _filmed_points(capture: RefCounted, to_skeleton: Transform3D, frame: int, side: int) -> PackedVector3Array:
	var b: int = frame * KeypointsMotion.POINT_COUNT
	var out: PackedVector3Array = [to_skeleton * capture.points[b + KeypointsMotion.L_SHOULDER + side],
			to_skeleton * capture.points[b + KeypointsMotion.L_ELBOW + side]]
	for k in 21:
		out.append(to_skeleton * capture.points[b + KeypointsMotion.HAND_BASE[side] + k])
	return out


## The fingertips, one segment beyond the last joint as the retarget's rest hand has them.
func _find_tips() -> void:
	var rest: PackedVector3Array = KeypointsMotion.rest_keypoints(_skeleton)
	for side in 2:
		for finger in KeypointsMotion.FINGERS.size():
			var name: String = KeypointsMotion.SIDES[side] + KeypointsMotion.FINGERS[finger]
			var last: Transform3D = _skeleton.get_bone_global_rest(_skeleton.find_bone(name + "Distal"))
			_tips[name] = last.affine_inverse() * rest[KeypointsMotion.HAND_BASE[side] + 4 + finger * 4]
