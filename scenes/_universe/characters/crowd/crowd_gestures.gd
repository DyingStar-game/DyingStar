extends RefCounted

## CLIENT: gestures of a frightened crowd that the game's animations do not have as such, cut out of those they have: a face
## behind the hands, a fall in full run and getting up again. One library for all (the light bodies' textures, CrowdBody, and the
## real people's players, CrowdNear), made once. Used by path (no class_name).

const ANIMATIONS := preload("res://assets/_universe/characters/humanoids/man_ddurieux_animations.res")
const LIBRARY := &"crowd"
const KEYS_A_SECOND := 24.0
## Two pieces melt into each other over this long (s).
const MELT_S := 0.16
## How long somebody who falls is held up (s): Fall and Trip last that.
const FALL_S := 2.7
const _ARMS: Array[String] = ["LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
		"RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand"]
const _LEFT: Array[String] = ["LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand", "UpperChest", "Neck", "Head"]

static var _library: AnimationLibrary = null
static var _lock := Mutex.new()


## Any thread.
static func library() -> AnimationLibrary:
	_lock.lock()
	if _library == null:
		var made := AnimationLibrary.new()
		# [animation, from (s), to (s; before `from`: backwards), how long (s)]
		made.add_animation(&"Shield", _cut([[&"Crying", 1.0, 1.9, 1.3], [&"Crying", 1.9, 1.0, 1.3]], true))
		made.add_animation(&"RunShield", _cut([[&"Jog_Fwd", 0.0, INF, INF]], true, &"Crying", 1.4, _LEFT))
		made.add_animation(&"Dismay", _cut([[&"ds_idle", 0.0, INF, INF]], true, &"Idle_TalkingPhone", 1.0, _ARMS))
		made.add_animation(&"Fall", _cut([[&"Slide_Start", 0.0, INF, 0.8], [&"Slide", 0.0, 1.0, 1.0], [&"Slide_Exit", 0.0, INF, 0.9]], false))
		made.add_animation(&"Trip", _cut([[&"Death02", 0.2, 1.35, 1.0], [&"Crawl_Exit", 0.0, 1.5, 1.7]], false))
		made.add_animation(&"Kneel", _cut([[&"Fixing_Kneeling", 1.2, 2.8, 1.6], [&"Fixing_Kneeling", 2.8, 1.2, 1.6]], true))
		made.add_animation(&"Angry", _cut([[&"Counter_Angry", 0.0, INF, INF]], true))
		made.add_animation(&"Press", _cut([[&"Push", 0.2, 0.7, 1.1], [&"Push", 0.7, 0.2, 1.1]], true))
		_library = made
	_lock.unlock()
	return _library


## The animation called [param clip] in CrowdBody.CLIPS: one of these ("crowd/...") or one of the game's.
static func animation(clip: StringName) -> Animation:
	var own := String(LIBRARY) + "/"
	return library().get_animation(String(clip).trim_prefix(own)) if String(clip).begins_with(own) else ANIMATIONS.get_animation(clip)


## The pieces one after the other; the [param bones] held as [param over] has them at [param over_at] (s).
static func _cut(pieces: Array, loops: bool, over := &"", over_at := 0.0, bones: Array[String] = []) -> Animation:
	var out := Animation.new()
	var total := 0.0
	for piece: Array in pieces:
		var whole := ANIMATIONS.get_animation(piece[0]).length
		if piece[2] == INF:
			piece[2] = whole
		if piece[3] == INF:
			piece[3] = whole
		total += piece[3]
	out.length = total
	out.loop_mode = Animation.LOOP_LINEAR if loops else Animation.LOOP_NONE
	var first := ANIMATIONS.get_animation(pieces[0][0])
	var keys := maxi(ceili(total * KEYS_A_SECOND), 2)
	for t in first.get_track_count():
		var type := first.track_get_type(t)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var path := first.track_get_path(t)
		var held := over != &"" and type == Animation.TYPE_ROTATION_3D and bones.has(String(path.get_concatenated_subnames()))
		var track := out.add_track(type)
		out.track_set_path(track, path)
		if held:
			out.rotation_track_insert_key(track, 0.0, _at(over, path, type, over_at))
			continue
		for k in keys + 1:
			var time := total * k / keys
			var into := time
			var p := 0
			while p < pieces.size() - 1 and into >= pieces[p][3]:
				into -= pieces[p][3]
				p += 1
			var piece: Array = pieces[p]
			var value: Variant = _at(piece[0], path, type, lerpf(piece[1], piece[2], clampf(into / piece[3], 0.0, 1.0)))
			if p > 0 and into < MELT_S:
				var last: Array = pieces[p - 1]
				var was: Variant = _at(last[0], path, type, last[2])
				if type == Animation.TYPE_ROTATION_3D:
					value = (was as Quaternion).slerp(value, into / MELT_S)
				else:
					value = (was as Vector3).lerp(value, into / MELT_S)
			if type == Animation.TYPE_ROTATION_3D:
				out.rotation_track_insert_key(track, time, value)
			else:
				out.position_track_insert_key(track, time, value)
	return out


static func _at(clip: StringName, path: NodePath, type: Animation.TrackType, time: float) -> Variant:
	var from := ANIMATIONS.get_animation(clip)
	var t := from.find_track(path, type)
	# Its very end is its first frame, for one that loops.
	time = clampf(time, 0.0, from.length - 0.001)
	if type == Animation.TYPE_ROTATION_3D:
		return from.rotation_track_interpolate(t, time) if t >= 0 else Quaternion.IDENTITY
	return from.position_track_interpolate(t, time) if t >= 0 else Vector3.ZERO
