extends GutTest
## The feet on the ground (BodyIK): over the game's own clips a carrying foot stays where it is set down, on the ground's
## slope; and every gait's own speed, which the playback follows (CharacterAnimator.CLIP_SPEED), is the clip's.

const ANIMATOR := preload("res://scenes/_universe/characters/humanoids/character_animator.gd")
const DT: float = 1.0 / 60.0
const RADIUS: float = 0.25  # the player's capsule

var _puppet: Node3D
var _anim: AnimationPlayer
var _skeleton: Skeleton3D
var _rig: BodyIK
## How far (degrees) an ankle was stretched past the rest pose, folded, and the toes bent, at most, over the last walk.
var _stretched: float
var _folded: float
var _toes_bent: float


func before_each() -> void:
	_puppet = (load("res://scenes/_universe/characters/humanoids/human_puppet.tscn") as PackedScene).instantiate()
	_puppet.basis = Basis(Vector3.UP, PI)  # as player.tscn has it
	add_child_autofree(_puppet)
	_anim = _puppet.get_node("AnimationPlayer")
	_anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_skeleton = _puppet.find_children("*", "Skeleton3D", true, false)[0]
	_rig = BodyIK.attach(_skeleton)


## Leg [param side] (0 left, 1 right) as the rig has it now (BodyFeetNative.LegNow).
func _leg(side: int) -> Dictionary:
	return _rig._feet.LegNow(side)


## [the sole's lowest point over the ground, how far what touches it goes while the foot carries, both in cm at worst but
## for the 2 % worst frames, share of the time a foot carries] of [param clip] played at [param pace], the body going
## [param velocity] (its own axes: x right, y ahead, m/s) over a ground that rises by [param slope] degrees ahead.
func _walk(clip: String, pace: float, velocity: Vector2, slope: float) -> Array:
	var normal := Vector3(0.0, cos(deg_to_rad(slope)), sin(deg_to_rad(slope)))
	var at := Vector3.ZERO
	var was: Array = [null, null]
	var gaps: Array[float] = []
	var slides: Array[float] = [0.0]
	var gone: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var carried: int = 0
	_stretched = 0.0
	_folded = 0.0
	_toes_bent = 0.0
	_anim.play(clip)
	for frame in 300:
		at += Vector3(velocity.x, 0.0, -velocity.y) * DT
		at.y = -normal.z * at.z / normal.y + RADIUS * (1.0 / normal.y - 1.0)  # a capsule on a slope hangs over it
		_anim.advance(DT * pace)
		var to_parent: Transform3D = Transform3D(Basis.IDENTITY, at) * LocalFrame.of(_skeleton, _puppet.get_parent())
		_rig.drive(1.0, to_parent, 1, to_parent.basis.inverse() * Vector3(velocity.x, 0.0, -velocity.y), 0.0)
		_rig.look_for_ground(null, Transform3D.IDENTITY, RADIUS, DT)
		_rig._process_modification_with_delta(DT)
		for i in 2:
			var leg: Dictionary = _leg(i)
			var foot: Transform3D = _skeleton.get_bone_global_pose(leg.foot)
			foot.basis = foot.basis.orthonormalized()
			var toes: Quaternion = _skeleton.get_bone_pose_rotation(leg.toes)
			var tip: Vector3 = leg.ball + toes * (leg.toes_rest as Quaternion).inverse() * (leg.ahead as Vector3) * (leg.past as float)
			var sole: Array = [to_parent * (foot * leg.heel), to_parent * (foot * leg.ball), to_parent * (foot * tip)]
			var low: int = 0
			for point in 3:
				if (sole[point] as Vector3).dot(normal) < (sole[low] as Vector3).dot(normal) - 0.001:
					low = point
			if frame > 90 and leg.carries and leg.weight >= 1.0:
				carried += 1
				var shin: Vector3 = _skeleton.get_bone_global_pose(leg.lower).origin - foot.origin
				var ankle: float = rad_to_deg((foot.basis * leg.ahead).angle_to(shin) - leg.rest_ankle)
				_stretched = maxf(_stretched, ankle)
				_folded = maxf(_folded, -ankle)
				_toes_bent = maxf(_toes_bent, rad_to_deg(leg.toes_rest.angle_to(toes)))
				gaps.append(100.0 * absf((sole[low] as Vector3).dot(normal)))
				if was[i] != null:
					gone[i] += (sole[low] - was[i][low]).slide(normal)
					slides.append(100.0 * gone[i].length())
				was[i] = sole
			else:
				was[i] = null
				gone[i] = Vector3.ZERO
	gaps.sort()
	slides.sort()
	return [gaps[int(gaps.size() * 0.98)] if not gaps.is_empty() else INF, slides[int(slides.size() * 0.98)], carried / 418.0]


func test_standing_feet_are_on_the_ground_and_still() -> void:
	for clip: String in ["ds_idle", "ds_idle_2", "Idle_Talking", "Crouch_Idle"]:
		var got: Array = _walk(clip, 1.0, Vector2.ZERO, 0.0)
		assert_lt(got[0], 0.5, "%s: the soles on the ground (cm)" % clip)
		assert_lt(got[1], 0.5, "%s: and still (cm)" % clip)
		assert_gt(got[2], 0.98, "%s: both feet carry" % clip)


func test_a_body_at_rest_brings_its_feet_together() -> void:
	_walk("Idle_Talking", 1.0, Vector2.ZERO, 0.0)
	var wide: float = (_leg(0).target as Vector3).distance_to(_leg(1).target)
	_rig.stance = 0.5
	var got: Array = _walk("Idle_Talking", 1.0, Vector2.ZERO, 0.0)
	var closer: float = (_leg(0).target as Vector3).distance_to(_leg(1).target)
	assert_between(closer / wide, 0.4, 0.75, "from %.2f m to %.2f m apart, by a small step each" % [wide, closer])
	assert_lt(got[0], 0.5, "the soles on the ground still (cm)")
	assert_lt(got[1], 0.5, "and still (cm)")


# Was (2026-12-29): between 90 and 250 degrees a second one foot stayed where it was for good, its leg wound up by half a turn.
func test_the_feet_step_after_a_body_that_turns() -> void:
	for rate: float in [20.0, -60.0, 90.0, 130.0, -180.0, 250.0, 400.0]:
		var steps: Array[int] = [0, 0]
		var stood: Array[bool] = [true, true]
		var twisted: float = 0.0
		var nobody: int = 0
		_rig.rest()
		_anim.play("ds_idle")
		for frame in 240:
			_anim.advance(DT)
			var to_parent := Transform3D(Basis(Vector3.UP, deg_to_rad(rate) * DT * frame), Vector3.ZERO) \
					* LocalFrame.of(_skeleton, _puppet.get_parent())
			var clip: Array = [_heading(0), _heading(1)]
			_rig.drive(1.0, to_parent, 1, Vector3.ZERO, deg_to_rad(rate))
			_rig.look_for_ground(null, Transform3D.IDENTITY, RADIUS, DT)
			_rig._process_modification_with_delta(DT)
			for i in 2:
				twisted = maxf(twisted, absf(rad_to_deg(angle_difference(clip[i], _heading(i)))))
				steps[i] += int(stood[i] and not _leg(i).carries)
				stood[i] = _leg(i).carries
			nobody += int(not stood[0] and not stood[1])
		gut.p("%4.0f deg/s: %s steps, twisted by %.0f deg at most, %d frames on no foot" % [rate, steps, twisted, nobody])
		assert_lt(twisted, 65.0, "at %.0f deg/s no foot is left behind (deg from where the clip points it)" % rate)
		assert_almost_eq(steps[0], steps[1], 1, "one foot after the other")
		assert_gt(steps[0], 0, "and they step")
		assert_lt(nobody, 8, "one of them on the ground (frames)")


## Where foot [param side] points, in the skeleton's space (radians about its up).
func _heading(side: int) -> float:
	var leg: Dictionary = _leg(side)
	var ahead: Vector3 = _skeleton.get_bone_global_pose(leg.foot).basis.orthonormalized() * leg.ahead
	return atan2(ahead.x, ahead.z)


func test_walking_feet_stay_where_they_land() -> void:
	for case: Array in [["ds_walk", 1.0, Vector2(0, 0.49), 0.0], ["ds_walk", 1.4, Vector2(0, 0.69), 0.0],
			["ds_walk", 1.0, Vector2(0, 0.49), 15.0], ["ds_walk", 1.0, Vector2(0, 0.49), -15.0], ["ds_walk_with_box", 1.0, Vector2(0, 0.475), 0.0],
			["Walk_Bwd", 1.5, Vector2(0, -1.5), 0.0], ["Walk_Bwd", 2.0, Vector2(0, -2.0), 0.0], ["Walk_L", 1.5, Vector2(-1.0, 0), 0.0],
			["Crouch_Fwd", 1.35, Vector2(0, 1.0), 0.0]]:
		var got: Array = _walk(case[0], case[1], case[2], case[3])
		var what: String = "%s at %.1f m/s, slope %.0f" % [case[0], (case[2] as Vector2).length(), case[3]]
		gut.p("%s: gap %.2f cm, slide %.2f cm, carries %.0f %%" % [what, got[0], got[1], 100.0 * got[2]])
		# (On a steep slope a foot of a slow walk comes down the last 4 cm in 3 frames, counted as carrying already.)
		assert_lt(got[0], 2.0 if case[3] == 0.0 else 3.5, "%s: a carrying foot on the ground (cm)" % what)
		assert_lt(got[1], 1.6, "%s: and still there (cm)" % what)
		assert_gt(got[2], 0.35, "%s: a foot carries a good part of the time" % what)


# Was (2026-12-29): laid flat and let go of late, a foot left behind had its leg drawn straight from midstance on.
func test_feet_that_are_where_the_ground_is_are_left_there() -> void:
	# A step at 3 m/s ends off a steep climb: the leg left behind falls short of it, whatever the clip, and the foot has left.
	for case: Array in [["ds_walk_100", 1.0, [0.0, 12.0, -12.0]], ["ds_walk_200", 2.0, [0.0, 12.0, -12.0]],
			["ds_walk_300", 3.0, [0.0, 6.0, -12.0]], ["ds_walk_with_box_100", 1.0, [0.0, 12.0, -12.0]]]:
		_rig.grounded = 1.0
		var moved: Vector2 = _moved(case[0], case[1])
		# (A foot that leaves the ground is held one frame longer.)
		assert_lt(moved.x, 0.008, "%s: on flat ground no joint of the legs is moved (m)" % case[0])
		assert_lt(moved.y, 1.0, "%s: nor turned (deg)" % case[0])
		for slope: float in case[2]:
			var got: Array = _walk(case[0], 1.0, Vector2(0, case[1]), slope)
			var what: String = "%s, slope %.0f" % [case[0], slope]
			gut.p("%s: gap %.2f cm, slide %.2f cm, carries %.0f %%" % [what, got[0], got[1], 100.0 * got[2]])
			assert_lt(got[0], 2.0, "%s: a carrying foot on the ground (cm)" % what)
			assert_lt(got[1], 1.6, "%s: and still there (cm)" % what)
			assert_gt(got[2], 0.3, "%s: a foot carries a good part of the time" % what)


## How far the rig moves (m) and turns (deg) the joints of the legs of [param clip], at most, on flat ground: past the first second.
## The toes' own turn is left out: the rig lets go of them in its own time.
func _moved(clip: String, speed: float) -> Vector2:
	var most := Vector2.ZERO
	var bones: Array[int] = [_skeleton.find_bone("Hips")]
	var toes: Array[int] = [_leg(0).toes, _leg(1).toes]
	for i in 2:
		bones.append_array([_leg(i).upper, _leg(i).lower, _leg(i).foot, _leg(i).toes])
	_rig.rest()
	_anim.play(clip)
	for frame in 150:
		_anim.advance(DT)
		var was: Array = bones.map(func(bone: int) -> Transform3D: return _skeleton.get_bone_global_pose(bone))
		var to_parent: Transform3D = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -speed * DT * frame)) \
				* LocalFrame.of(_skeleton, _puppet.get_parent())
		_rig.drive(1.0, to_parent, 1, to_parent.basis.inverse() * Vector3(0.0, 0.0, -speed), 0.0)
		_rig.look_for_ground(null, Transform3D.IDENTITY, RADIUS, DT)
		_rig._process_modification_with_delta(DT)
		for i in bones.size():
			var now: Transform3D = _skeleton.get_bone_global_pose(bones[i])
			if frame > 60:
				most.x = maxf(most.x, now.origin.distance_to(was[i].origin))
				if bones[i] not in toes:
					most.y = maxf(most.y, rad_to_deg(now.basis.get_rotation_quaternion().angle_to(was[i].basis.get_rotation_quaternion())))
	return most


func test_an_ankle_bends_as_an_ankle_does() -> void:
	for case: Array in [["ds_walk", 1.0, 0.49, 0.0], ["ds_walk_150", 0.93, 1.4, 1.0]]:
		for slope: float in [0.0, 12.0, 20.0, -15.0]:
			var what: String = "%s, slope %.0f" % [case[0], slope]
			_rig.grounded = case[3]
			_walk(case[0], case[1], Vector2(0, case[2]), slope)
			assert_lt(_stretched, 40.0, "%s: no carrying foot on pointe (degrees)" % what)
			assert_lt(_folded, 37.0, "%s: nor its shin down on it" % what)
			assert_lt(_toes_bent, 35.0, "%s: nor its shoe folded in two" % what)


func test_a_foot_stands_on_its_shoe() -> void:
	var bare: Vector3 = _leg(0).ball
	_skeleton.set_meta(&"soles", Vector3(-0.02, -0.01, 0.09))
	_rig.remeasure(_skeleton)
	var foot: Basis = _skeleton.get_bone_global_rest(_leg(0).foot).basis.orthonormalized()
	assert_almost_eq((foot * (_leg(0).ball - bare)).y, -0.01, 1e-4, "a sole of 1 cm under the ball")
	assert_almost_eq(_leg(0).past, 0.09, 1e-6, "its tip 9 cm past it")
	var got: Array = _walk("ds_idle", 1.0, Vector2.ZERO, 0.0)
	assert_lt(got[0], 0.5, "that sole is what touches the ground (cm)")
	var ankle: Vector3 = _skeleton.get_bone_global_pose(_leg(0).foot).origin
	var rest: Vector3 = _skeleton.get_bone_global_rest(_leg(0).foot).origin
	assert_almost_eq(ankle.y - rest.y, 0.02, 0.006, "and the ankle stands that much higher, the heel's 2 cm")


func test_each_gait_is_played_at_its_own_speed() -> void:
	var clips := CharacterAnimationSet.new()
	for clip: StringName in [clips.walk_left, clips.walk_right, clips.crouch_fwd, clips.crouch_bwd, clips.crouch_left,
			clips.crouch_right, clips.prone_fwd, clips.prone_bwd, clips.prone_left, clips.prone_right]:
		assert_has(ANIMATOR.CLIP_SPEED, clip, "the clip's own speed is known: %s" % clip)
		assert_almost_eq(float(ANIMATOR.CLIP_SPEED.get(clip, 0.0)), _own_speed(clip), 0.06, "%s goes at that speed (m/s)" % clip)


## How fast (m/s) the lower foot of [param clip] goes back under the body: the median of its speed along each axis, heel or
## ball, whichever is the lowest.
func _own_speed(clip: StringName) -> float:
	var length: float = _anim.get_animation(clip).length
	var steps: int = 120
	_anim.play(clip, 0.0)
	var was: Array = []
	var xs: Array[float] = []
	var zs: Array[float] = []
	for k in steps + 1:
		_anim.seek(length * k / steps, true)
		var points: Array[Vector3] = []
		for leg: Dictionary in [_leg(0), _leg(1)]:
			var foot: Transform3D = _skeleton.get_bone_global_pose(leg.foot)
			foot.basis = foot.basis.orthonormalized()
			points.append(foot * leg.heel)
			points.append(foot * leg.ball)
		if not was.is_empty():
			var low: int = 0
			for i in 4:
				if was[i].y < was[low].y:
					low = i
			xs.append((points[low].x - was[low].x) * steps / length)
			zs.append((points[low].z - was[low].z) * steps / length)
		was = points
	xs.sort()
	zs.sort()
	return Vector2(xs[steps / 2], zs[steps / 2]).length()


func test_the_slope_is_learned_from_the_way_gone() -> void:
	var rise := Vector3(0.25, 0.0, -0.4)  # m per m, along x and z
	var at := Vector3.ZERO
	var random := RandomNumberGenerator.new()
	random.seed = 7
	var way: float = 0.0
	_rig.drive(1.0, Transform3D.IDENTITY, 1, Vector3.ZERO, 0.0)
	_rig._process_modification_with_delta(DT)
	for step in 120:
		way += random.randf_range(-0.2, 0.2)
		at += Vector3(cos(way), 0.0, sin(way)) * 0.03
		at.y = rise.dot(at)
		_rig.drive(1.0, Transform3D(Basis.IDENTITY, at), 1, Vector3.ZERO, 0.0)
	assert_lt(_rig._feet.Rise().distance_to(rise), 0.04, "after 3.6 m that wind, the ground's slope is known: %s" % _rig._feet.Rise())
	at.y += 0.17
	at.x += 0.1
	_rig.drive(1.0, Transform3D(Basis.IDENTITY, at), 1, Vector3.ZERO, 0.0)
	assert_lt(_rig._feet.Rise().distance_to(rise), 0.04, "a step is no slope")
	_rig.drive(1.0, Transform3D(Basis.IDENTITY, at + Vector3(40, 0, 0)), 1, Vector3.ZERO, 0.0)
	assert_eq(_rig._feet.Rise(), Vector3.ZERO, "elsewhere, nothing is known of the ground")


# Was (2026-12-25): the slope learned before a ride was still the ground's where one got off.
func test_a_slope_stays_where_it_was_learned() -> void:
	var rise := Vector3(0.25, 0.0, -0.4)
	var at := Vector3.ZERO
	_rig.drive(1.0, Transform3D.IDENTITY, 1, Vector3.ZERO, 0.0)
	_rig._process_modification_with_delta(DT)
	for step in 120:
		at += Vector3(cos(step * 0.05), 0.0, sin(step * 0.05)) * 0.03
		at.y = rise.dot(at)
		_rig.drive(1.0, Transform3D(Basis.IDENTITY, at), 1, Vector3.ZERO, 0.0)
	_rig.drive(1.0, Transform3D(Basis.IDENTITY, Vector3(7.0, 0.0, 0.0)), 2, Vector3.ZERO, 0.0)
	assert_lt(_rig._feet.Rise().distance_to(rise), 0.04, "over a threshold, another frame, the same ground under the other foot")
	_rig.rest()  # seated: driven elsewhere
	_rig.drive(1.0, Transform3D(Basis.IDENTITY, Vector3(7.0, 0.0, 0.0)), 3, Vector3.ZERO, 0.0)
	assert_eq(_rig._feet.Rise(), Vector3.ZERO, "off a ride, nothing is known of the ground")


# Was (2026-12-25): a foot held where the body no longer was stretched its leg back there, for a quarter of a second.
func test_a_body_put_elsewhere_has_its_feet_under_it() -> void:
	for jump: Vector3 in [Vector3(30.0, 0.0, 8.0), Vector3(0.0, 0.0, -0.6)]:
		_walk("ds_idle", 1.0, Vector2.ZERO, 0.0)
		var there: Transform3D = Transform3D(Basis.IDENTITY, jump) * LocalFrame.of(_skeleton, _puppet.get_parent())
		var aside: float = 0.0
		var down: float = 0.0
		var usual: float = _rig._feet.Drop()
		for frame in 20:
			_anim.advance(DT)
			var clip: Array = [0, 1].map(func(i: int) -> Vector3: return _skeleton.get_bone_global_pose(_leg(i).foot).origin)
			_rig.drive(1.0, there, 1, Vector3.ZERO, 0.0)
			_rig.look_for_ground(null, Transform3D.IDENTITY, RADIUS, DT)
			_rig._process_modification_with_delta(DT)
			for i in 2:
				aside = maxf(aside, ((_leg(i).target as Vector3) - clip[i]).slide(Vector3.UP).length())
			down = maxf(down, _rig._feet.Drop())
		assert_lt(aside, 0.03, "%.1f m further, no foot is held behind (m)" % jump.length())
		assert_lt(down, usual + 0.01, "nor the hips brought down for it (m)")


func test_the_bed_of_a_truck_that_drives_is_where_it_is_drawn() -> void:
	var truck := RigidBody3D.new()
	truck.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	truck.freeze = true
	truck.collision_layer = 1 << 2
	var bed := CollisionShape3D.new()
	bed.shape = BoxShape3D.new()
	(bed.shape as BoxShape3D).size = Vector3(4.0, 0.2, 6.0)
	bed.position.y = -0.1
	truck.add_child(bed)
	add_child_autofree(truck)
	truck.global_position = Vector3(300.0, 20.0, 0.0)
	await wait_physics_frames(2)
	remove_child(_puppet)
	truck.add_child(_puppet)
	_anim.play("ds_idle")
	_anim.advance(0.5)
	# A frame of a truck that climbs at 20 m/s: the physics has not seen it yet.
	truck.global_transform = Transform3D(Basis(Vector3.RIGHT, 0.02), truck.global_position + Vector3(0.0, 0.06, -0.33))
	_rig.drive(1.0, LocalFrame.of(_skeleton, truck), 1, Vector3.ZERO, 0.0)
	_rig.look_for_ground(truck.get_world_3d().direct_space_state, _skeleton.global_transform, RADIUS, DT)
	for leg: Dictionary in [_leg(0), _leg(1)]:
		assert_true(leg.met, "the bed is under the foot")
		assert_almost_eq(leg.ground_at.y, 0.0, 0.002, "at the feet of who stands in it")
		assert_gt(leg.ground_normal.y, 0.99999, "and level for them")
	truck.remove_child(_puppet)
	add_child(_puppet)


func test_the_hips_come_down_only_as_far_as_a_leg_needs() -> void:
	assert_eq(_rig._feet.DropFor(Vector3(0, 0.95, 0), Vector3(0, 0.07, 0), 0.9), 0.0, "a leg that reaches asks nothing")
	assert_almost_eq(_rig._feet.DropFor(Vector3(0, 0.95, 0), Vector3(0, -0.05, 0), 0.9), 0.1, 1e-5, "straight down: what is missing")
	var hip := Vector3(0.1, 0.95, 0.0)
	var ankle := Vector3(0.1, -0.05, 0.3)
	var down: float = _rig._feet.DropFor(hip, ankle, 0.9)
	assert_almost_eq((hip - Vector3(0, down, 0)).distance_to(ankle), 0.9, 1e-5, "aside: the leg just reaches once the hips are down")


func test_a_short_leg_lifts_its_heel() -> void:
	var ankle := Vector3(0.0, 0.06, -0.13)  # from the ball, the foot flat, pointing to +Z
	var hip := Vector3(0.0, 0.93, 0.25)
	var side := Vector3.UP.cross(Vector3.BACK).normalized()
	assert_eq(_rig._feet.HeelLift(hip, ankle, side, 1.2), 0.0, "a leg that reaches leaves the foot flat")
	var turn: float = _rig._feet.HeelLift(hip, ankle, side, 0.92)
	var lifted: Vector3 = Basis(side, turn) * ankle
	assert_almost_eq(lifted.distance_to(hip), 0.92, 1e-4, "the ankle comes to where the leg reaches")
	assert_gt(lifted.y, ankle.y, "by its heel going up")
