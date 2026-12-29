extends GutTest
## Faster walks made out of a filmed one: longer and quicker steps, feet that stay where they stand, and a box kept where it is.

const ClipPaces := preload("res://test/animation/clip_paces.gd")
const ClipSeams := preload("res://test/animation/clip_seams.gd")
const DsAnimations := preload("res://tools/ds_animations.gd")
const BODY_SCENE := preload("res://assets/_universe/characters/humanoids/man_ddurieux.glb")
const LEFT_HAND := ClipSeams.LEGS_FROM - 2
## A foot leaves the ground a millimetre in a frame: one that touches it is nearer than this.
const ON_GROUND_M := 0.0005
## And slides no faster than this (m/s): less than a millimetre a frame.
const SLIDE := 0.05

var _rig: ClipSeams.Rig


func before_each() -> void:
	var body: Node3D = BODY_SCENE.instantiate()
	add_child_autofree(body)
	_rig = ClipSeams.Rig.new(body.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D)


func _filmed(clip_name: String) -> ClipSeams.Clip:
	var animation: Animation = load(DsAnimations.FOLDER.path_join(clip_name + ".res"))
	var clip: ClipSeams.Clip = ClipSeams.read(animation, 1.0 / animation.step, _rig)
	clip.loops = true
	clip.belt = Vector3(0.0, 0.0, -float(animation.get_meta(ClipSeams.GROUND_SPEED)))
	ClipSeams.measure(clip, _rig)
	return clip


## The point of the foot that touches the ground: its heel, or the tip of its toes once the heel is up.
func _touches(foot: Transform3D, side: int) -> Vector3:
	var rest: Basis = _rig.skeleton.get_bone_global_rest(_rig.feet[side]).basis
	var heel: Vector3 = foot * (rest.inverse() * Vector3(0.0, -_rig.ankle, -ClipPaces.HEEL_M))
	var toes: Vector3 = foot * _rig.toes[side]
	return heel if heel.y < toes.y else toes


## How long a foot stays on the ground (s), and the fastest it slides meanwhile (m/s). The moment it leaves or lands is left out:
## it grazes the ground, already on its way.
func _slides(clip: ClipSeams.Clip, side: int) -> Vector2:
	var found: Vector2 = Vector2.ZERO
	var count: int = clip.frames - 1
	for frame in count:
		var points: PackedVector3Array = []
		var highest: float = 0.0
		for step in range(-1, 3):
			points.append(_touches(clip.feet[side][posmod(frame + step, count)], side))
			highest = maxf(highest, points[-1].y)
		var from: Vector3 = points[1]
		var to: Vector3 = points[2]
		if highest > ON_GROUND_M or from.distance_to(to) > 0.1:  # in the air, or from its heel to its toes
			continue
		found.x += 1.0 / clip.fps
		found.y = maxf(found.y, (Vector2(to.x - from.x, to.z - from.z) * clip.fps - Vector2(clip.belt.x, clip.belt.z)).length())
	return found


func test_steps_grow_as_much_as_they_quicken() -> void:
	var walk: ClipSeams.Clip = _filmed("ds_walk")
	var filmed_s: float = (walk.frames - 1) / walk.fps
	for speed: float in [1.0, 1.5, 3.0]:
		var faster: ClipSeams.Clip = ClipPaces.pace(walk, speed, _rig)
		var lasts: float = (faster.frames - 1) / faster.fps
		assert_almost_eq(faster.belt.length(), speed, 1e-4, "the ground goes at the speed asked for (m/s)")
		var quicker: float = filmed_s / lasts
		var longer: float = speed * lasts / (walk.belt.length() * filmed_s)
		assert_almost_eq(quicker / longer, 1.0, 0.05, "%.1f m/s: %.2f times quicker, %.2f times longer" % [speed, quicker, longer])
		assert_lt(faster.hips[0].distance_to(faster.hips[-1]), 1e-6, "it ends where it starts")


func test_feet_on_the_ground_go_with_it() -> void:
	for clip_name: String in ["ds_walk", "ds_walk_with_box"]:
		var walk: ClipSeams.Clip = _filmed(clip_name)
		for speed: float in [1.0, 1.5, 2.0, 3.0]:
			var faster: ClipSeams.Clip = ClipPaces.pace(walk, speed, _rig)
			for side in 2:
				var slides: Vector2 = _slides(faster, side)
				var share: float = slides.x / ((faster.frames - 1) / faster.fps)
				assert_gt(share, 0.3, "%s at %.1f m/s, foot %d: on the ground long enough to be measured" % [clip_name, speed, side])
				assert_lt(slides.y, SLIDE, "%s at %.1f m/s, foot %d does not slide (m/s)" % [clip_name, speed, side])


func test_a_foot_never_goes_through_the_ground() -> void:
	var walk: ClipSeams.Clip = _filmed("ds_walk")
	for speed: float in [1.0, 2.0, 3.0]:
		var faster: ClipSeams.Clip = ClipPaces.pace(walk, speed, _rig)
		var lowest: float = INF
		for side in 2:
			for frame in faster.frames:
				lowest = minf(lowest, _touches(faster.feet[side][frame], side).y)
		assert_between(lowest, -0.004, 0.004, "at %.1f m/s the lowest foot is on the ground (m)" % speed)


func test_the_stride_starts_at_the_same_moment() -> void:
	# The game goes from one pace to another without starting the step again: a foot has to be at the same stage in all of them.
	var walk: ClipSeams.Clip = _filmed("ds_walk")
	for speed: float in [1.0, 2.0, 3.0]:
		var faster: ClipSeams.Clip = ClipPaces.pace(walk, speed, _rig)
		for side in 2:
			assert_almost_eq(wrapf(_middle_of_stance(faster, side) - _middle_of_stance(walk, side), -0.5, 0.5), 0.0, 0.08,
					"%.1f m/s, foot %d stands in the middle of the same part of the stride" % [speed, side])


## The middle of the time the foot is on the ground, as a part of the stride.
func _middle_of_stance(clip: ClipSeams.Clip, side: int) -> float:
	var sum: Vector2 = Vector2.ZERO
	for frame in clip.frames - 1:
		var speed: Vector3 = ClipSeams._foot_speed(clip, side, frame) - clip.belt
		if Vector2(speed.x, speed.z).length() < 0.3:
			sum += Vector2.from_angle(TAU * frame / (clip.frames - 1))
	return sum.angle() / TAU


func test_hands_keep_the_box_where_it_was() -> void:
	var walk: ClipSeams.Clip = _filmed("ds_walk_with_box")
	var faster: ClipSeams.Clip = ClipPaces.pace(walk, 1.5, _rig)
	var chest: int = ClipSeams.JOINTS.find(&"Chest")
	var reach: Array[Vector2] = [Vector2(INF, -INF), Vector2(INF, -INF)]  # per clip: least and most, from the chest to the hands (m)
	var apart: Array[Vector2] = [Vector2(INF, -INF), Vector2(INF, -INF)]
	for i in 2:
		var clip: ClipSeams.Clip = [walk, faster][i]
		for frame in clip.frames:
			var hands: Vector3 = (clip.joints[frame][LEFT_HAND] + clip.joints[frame][LEFT_HAND + 1]) * 0.5
			var far: float = hands.distance_to(clip.joints[frame][chest])
			reach[i] = Vector2(minf(reach[i].x, far), maxf(reach[i].y, far))
			apart[i] = Vector2(minf(apart[i].x, clip.holds[frame].z), maxf(apart[i].y, clip.holds[frame].z))
	assert_lt(reach[0].distance_to(reach[1]), 0.006, "the box is held as far from the chest as filmed (m)")
	assert_lt(apart[0].distance_to(apart[1]), 0.006, "and stays as wide (m)")


func test_someone_who_hurries_swings_their_arms() -> void:
	var walk: ClipSeams.Clip = _filmed("ds_walk")
	var swings: Array[float] = []
	for clip: ClipSeams.Clip in [walk, ClipPaces.pace(walk, 1.5, _rig), ClipPaces.pace(walk, 2.5, _rig)]:
		var span: Vector2 = Vector2(INF, -INF)
		for frame in clip.frames:
			span = Vector2(minf(span.x, clip.joints[frame][LEFT_HAND].z), maxf(span.y, clip.joints[frame][LEFT_HAND].z))
		swings.append(span.y - span.x)
	assert_gt(swings[1], swings[0] + 0.1, "at 1.5 m/s the hand goes further back and forth than in a stroll (m)")
	assert_gt(swings[2], swings[1] + 0.05, "and further still at 2.5")
