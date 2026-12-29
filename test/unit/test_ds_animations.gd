extends GutTest
## Our own animations, the files of DsAnimations.FOLDER: each moves or holds the whole body, loops close, a walk goes as fast as it
## says, and a gesture that takes or lays something says when.

const ClipGesture := preload("res://test/animation/clip_gesture.gd")
const ClipSeams := preload("res://test/animation/clip_seams.gd")
const DsAnimations := preload("res://tools/ds_animations.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")

var _rig: ClipSeams.Rig
var _files: PackedStringArray


func before_all() -> void:
	for file in DirAccess.get_files_at(DsAnimations.FOLDER):
		if file.get_extension() == "res":
			_files.append(DsAnimations.FOLDER.path_join(file))


func before_each() -> void:
	var body: Node3D = BODY_SCENE.instantiate()
	add_child_autofree(body)
	_rig = ClipSeams.Rig.new(body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D)


func _read(animation: Animation) -> ClipSeams.Clip:
	return ClipSeams.read(animation, 1.0 / animation.step, _rig)


func test_every_file_has_our_prefix() -> void:
	assert_gt(_files.size(), 10, "our animations are found")
	for path in _files:
		assert_true(path.get_file().begins_with(DsAnimations.PREFIX), "%s says that we made it" % path.get_file())


func test_the_whole_body_is_moved_or_held() -> void:
	# A bone without a track keeps what the animation before it did there.
	for path in _files:
		var animation: Animation = load(path)
		var missing: PackedStringArray = []
		var bones: Dictionary = {}
		for track in animation.get_track_count():
			if animation.track_get_type(track) == Animation.TYPE_ROTATION_3D:
				bones[StringName(animation.track_get_path(track).get_concatenated_subnames())] = true
		for bone in DsAnimations.BODY_BONES:
			if not bones.has(bone):
				missing.append(bone)
		assert_eq(", ".join(missing), "", "%s leaves no bone out" % path.get_file())


func test_loops_close() -> void:
	for path in _files:
		var animation: Animation = load(path)
		if animation.loop_mode == Animation.LOOP_NONE:
			continue
		var worst: float = 0.0
		for track in animation.get_track_count():
			var last: int = animation.track_get_key_count(track) - 1
			if animation.track_get_type(track) == Animation.TYPE_ROTATION_3D:
				worst = maxf(worst, (animation.track_get_key_value(track, 0) as Quaternion).angle_to(animation.track_get_key_value(track, last)))
			else:
				worst = maxf(worst, (animation.track_get_key_value(track, 0) as Vector3).distance_to(animation.track_get_key_value(track, last)))
		assert_lt(worst, 1e-3, "%s ends on the pose it starts on" % path.get_file())


func test_walks_go_as_fast_as_they_say() -> void:
	var walks: int = 0
	for path in _files:
		var animation: Animation = load(path)
		if not animation.has_meta(ClipSeams.GROUND_SPEED):
			continue
		walks += 1
		var clip: ClipSeams.Clip = _read(animation)
		var speeds: Array[float] = []
		for side in 2:
			for frame in range(1, clip.frames - 1):
				if (clip.feet[side][frame] as Transform3D).origin.y < _rig.ankle + 0.006:
					speeds.append(-ClipSeams._foot_speed(clip, side, frame).z)
		speeds.sort()
		var says: float = animation.get_meta(ClipSeams.GROUND_SPEED)
		assert_almost_eq(speeds[speeds.size() / 2], says, says * 0.05, "%s: how fast a foot on the ground goes back (m/s)" % path.get_file())
		if path.get_file().get_basename().right(3).is_valid_int():
			assert_almost_eq(says, path.get_file().get_basename().right(3).to_float() / 100.0, 1e-3, "%s is named after it" % path.get_file())
	assert_gt(walks, 5, "walks were measured")


func test_walks_worked_out_say_their_feet_are_right() -> void:
	# The game leaves those where they are, and puts the filmed ones, which are a few millimetres off, on the ground itself.
	for path in _files:
		var animation: Animation = load(path)
		var worked_out: bool = path.get_file().get_basename().right(3).is_valid_int()
		assert_eq(bool(animation.get_meta(ClipSeams.GROUNDED, false)), worked_out, "%s: are its feet exactly on the ground?" % path.get_file())


func test_a_gesture_says_when_the_hands_take_or_lay() -> void:
	for clip_name: String in ["ds_lift_box_floor", "ds_place_box_floor"]:
		var animation: Animation = load(DsAnimations.FOLDER.path_join(clip_name + ".res"))
		for marker: StringName in [ClipGesture.START, ClipGesture.HANDS, ClipGesture.END]:
			assert_true(animation.has_marker(marker), "%s has its marker '%s'" % [clip_name, marker])
		var at: Vector3 = Vector3(animation.get_marker_time(ClipGesture.START), animation.get_marker_time(ClipGesture.HANDS),
				animation.get_marker_time(ClipGesture.END))
		assert_between(at.y - at.x, 1.0, 4.0, "%s: from the first move to the hands on the box (s)" % clip_name)
		assert_between(at.z - at.y, 1.0, 4.0, "%s: and to standing up again" % clip_name)
		var clip: ClipSeams.Clip = _read(animation)
		var heights: Array[float] = []
		for part in 3:
			heights.append(clip.joints[roundi(at[part] * clip.fps)][ClipSeams.LEGS_FROM - 2].y)
		assert_lt(heights[1], 0.4, "%s: the hands are on a box that stands on the ground (m)" % clip_name)
		assert_gt(minf(heights[0], heights[2]), 0.85, "%s: and up before and after (m)" % clip_name)


func test_only_what_goes_to_the_ground_is_such_a_gesture() -> void:
	# Folded arms bring the wrists as near each other as a box does.
	for clip_name: String in ["ds_idle_5", "ds_walk_with_box", "ds_idle"]:
		var animation: Animation = load(DsAnimations.FOLDER.path_join(clip_name + ".res"))
		assert_eq(ClipGesture.find(_read(animation)), Vector3i.ZERO, "%s has nothing to mark" % clip_name)
