extends RefCounted

## Makes faster walks out of a filmed one: longer and quicker steps, as someone who hurries.
##
## A treadmill films one speed. Played faster, its short steps turn into a scurry (220 of them a minute at 1.5 m/s). People who
## hurry lengthen their steps about as much as they quicken them: both grow here by the square root of what the speed grows by
## (0.41 m and 72 a minute at 0.5 m/s, 0.71 m and 126 at 1.5). The filmed walk is kept, event for event: when each foot lands,
## stands flat, comes up on its toes and passes by the other, how it points and how high it goes, how the hips, the back and
## the head go with it. What a filmed stroll cannot say comes from how people walk at each speed (the tables below): a foot spends
## less of the stride on the ground, the heel comes up sooner and higher, the hips bob more, the trunk leans, the arms swing.
## Hands that hold a box keep it where it was filmed: nothing changes above the hips.
##
## The feet come first: one on the ground goes back exactly as fast as the character goes forward, its heel, its sole or the tip
## of its toes on the floor. The hips are then as high as the legs allow, and the knees bend for the feet to be reached.

const ClipSeams := preload("res://test/animation/clip_seams.gd")
const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")

## The keys of a faster walk, per second: a quick step filmed at 30 would be a dozen poses.
const FPS := 60.0
## The tables' speeds (m/s); between two of them, a value in between.
const SPEEDS: PackedFloat32Array = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
## How much of the stride a foot spends on the ground.
const GROUND_SHARE: PackedFloat32Array = [0.71, 0.655, 0.615, 0.58, 0.55, 0.525]
## How far behind the filmed one it is all that time (m): in a stroll the foot passes under the hips halfway through, a leg that
## drives the body on is left further back.
const BEHIND: PackedFloat32Array = [0.0, 0.03, 0.065, 0.085, 0.1, 0.115]
## When its heel comes up, as a share of that time.
const HEEL_OFF: PackedFloat32Array = [0.80, 0.70, 0.62, 0.58, 0.55, 0.53]
## The tilt of the foot against the filmed one: the heel up, then the toes up as it lands.
const HEEL_UP: PackedFloat32Array = [1.0, 1.35, 1.6, 1.75, 1.85, 1.9]
const TOES_UP: PackedFloat32Array = [1.0, 1.1, 1.2, 1.25, 1.3, 1.3]
## How far the hips go up and down (m).
const BOB: PackedFloat32Array = [0.022, 0.034, 0.047, 0.060, 0.070, 0.076]
## How far they sway from side to side, against the filmed stroll, where the weight goes all the way over each foot.
const SWAY: PackedFloat32Array = [1.0, 0.85, 0.72, 0.66, 0.62, 0.6]
## The trunk forward (deg), and how far the shoulders turn with the arms, either way (deg).
const LEAN: PackedFloat32Array = [0.0, 1.8, 3.5, 5.3, 7.0, 8.8]
const SHOULDERS: PackedFloat32Array = [0.0, 2.0, 4.0, 5.5, 6.5, 7.5]
## The arms' swing from the back to the front (deg), the bend it adds to the elbows and the one it adds as they come forward.
const ARM_SWING: PackedFloat32Array = [4.0, 19.0, 31.0, 41.0, 49.0, 55.0]
const ELBOW_BENT: PackedFloat32Array = [0.0, 1.0, 4.0, 10.0, 20.0, 32.0]
const ELBOW_SWING: PackedFloat32Array = [0.0, 5.0, 10.0, 14.0, 17.0, 20.0]
## An arm is furthest forward this much of the stride after the other side's foot lands.
const ARM_LAG := 0.03
## A foot that goes slower than this over the ground (m/s) stands on it.
const STILL := 0.3
## A foot tilted by less than this (rad) is flat: the filmed ones never are quite.
const FLAT := 0.045
## No leg that carries the body is straighter than this (deg of bend at the knee): as it lands, then once the weight is on it.
const STRAIGHTEST := Vector2(4.0, 11.0)
## How gently a leg on its way comes to that (m).
const NEAR_STRAIGHT_M := 0.012
## Then, left behind, it bends again before the foot leaves: the bend at the knee (deg) halfway through its time on the ground, at
## three quarters of it, and as it leaves. The heel comes up for that, whatever the filmed one did.
const PUSHES_OFF := Vector3(11.0, 10.0, 34.0)
## How gently the heel begins to (rad).
const HEEL_GENTLY := 0.07
## The filmed small movements above the hips, faster than this (per second), are left out: they would come faster still.
const STEADY_HZ := 4.5
## How far behind the ankle the heel touches the ground (m).
const HEEL_M := 0.05
const TRUNK: Dictionary = {&"Hips": 0.25, &"Spine": 0.5, &"Chest": 0.75, &"UpperChest": 1.0, &"Neck": 0.5, &"Head": 0.0}


## What a filmed foot does over the stride (phases: 0 to 1 is the whole loop).
class Foot extends RefCounted:
	var lands: float
	var leaves: float  # after `lands`: past 1 when the loop starts while the foot is on the ground
	var turns: PackedVector3Array = []  # per frame: how it is turned from its rest: heel up, outward, to its side (rad)
	var across: PackedFloat32Array = []  # per frame: where it is from side to side (m)
	var goes: PackedFloat32Array = []  # per frame: how far over the ground it has gone since the loop starts (m)
	var stride: float  # and over the whole loop
	var knee: PackedVector3Array = []  # the way the knee points, as waves (see _waves)
	var stands: Vector3  # on the ground: `across`, how it is turned outward and to its side
	var lift: float  # how high above the ground its lowest point goes (m)
	var middle: float  # where it is on the ground halfway through, from the hips' average place, forward (m)


## The walk of `walk` (a loop filmed on a treadmill, see ClipSeams.close_loop) at `speed` (m/s), starting at the same moment
## of the stride. No slower than it was filmed.
static func pace(walk: ClipSeams.Clip, speed: float, rig: ClipSeams.Rig) -> ClipSeams.Clip:
	var filmed: float = walk.belt.length()
	var count: int = walk.frames - 1  # the last one is the first
	var out: ClipSeams.Clip = ClipSeams.Clip.new()
	out.fps = FPS
	out.loops = true
	out.belt = walk.belt / filmed * speed
	out.frames = int(round(count / walk.fps / sqrt(speed / filmed) * FPS)) + 1
	var lasts: float = (out.frames - 1) / FPS
	var feet: Array[Foot] = [_foot(walk, 0, rig), _foot(walk, 1, rig)]
	var holding: bool = _holding(walk)
	var body: Dictionary = _body(walk, maxi(2, int(STEADY_HZ * lasts)), rig)
	var share: float = minf(_at(GROUND_SHARE, speed), minf(feet[0].leaves - feet[0].lands, feet[1].leaves - feet[1].lands))
	var steps: Array = []  # per frame: the left and the right foot's Transform3D
	var hips: PackedVector3Array = []
	var trunks: Array[Array] = []  # per frame: every bone's rotation, skeleton space
	var room: PackedFloat32Array = []  # how high the hips could be, against where they would go
	for frame in out.frames - 1:
		var phase: float = float(frame) / (out.frames - 1)
		var place: Vector3 = _wave(body["hips"], phase)
		var middle: Vector3 = body["hips"][0]
		place = Vector3(middle.x + (place.x - middle.x) * _at(SWAY, speed), middle.y + _bob(feet, phase) * _at(BOB, speed) * 0.5, place.z)
		var turned: Array = _posed(body, phase, rig)
		if not holding:
			_hurry(turned[0], feet, phase, speed, rig)
		hips.append(place)
		trunks.append(turned)
		steps.append([_step(feet[0], phase, share, speed, lasts, middle.z, rig, 0), _step(feet[1], phase, share, speed, lasts, middle.z, rig, 1)])
		room.append(_room(steps[frame], feet, phase, share, _hip_joints(place, turned[0], rig), rig))
	var lower: float = 0.0
	for height in room:
		lower = minf(lower, height)
	for frame in out.frames - 1:
		hips[frame].y += lower
	for side in 2:
		_push_off(steps, hips, trunks, feet[side], side, share, rig)
	for frame in out.frames - 1:
		out.hips.append(hips[frame])
		var phase: float = float(frame) / (out.frames - 1)
		out.turns.append(_with_legs(hips[frame], trunks[frame], steps[frame], feet, phase, share, walk.turns[0], rig))
	out.hips.append(out.hips[0])
	out.turns.append(out.turns[0].duplicate())
	ClipSeams.measure(out, rig)
	return out


## What was made, for the log.
static func note(clip: ClipSeams.Clip) -> String:
	var lasts: float = (clip.frames - 1) / clip.fps
	return ", %.2f m/s, %.0f steps a minute of %.2f m" % [clip.belt.length(), 120.0 / lasts, clip.belt.length() * lasts * 0.5]


## A table's value at a speed.
static func _at(table: PackedFloat32Array, speed: float) -> float:
	for i in SPEEDS.size() - 1:
		if speed <= SPEEDS[i + 1]:
			return lerpf(table[i], table[i + 1], clampf(inverse_lerp(SPEEDS[i], SPEEDS[i + 1], speed), 0.0, 1.0))
	return table[-1]


## Whether the hands hold something between them all along.
static func _holding(walk: ClipSeams.Clip) -> bool:
	for hold in walk.holds:
		if hold.z > ClipSeams.HOLDING_M:
			return false
	return true


# --- The filmed walk ------------------------------------------------------------------------------------------------------

static func _foot(walk: ClipSeams.Clip, side: int, rig: ClipSeams.Rig) -> Foot:
	var foot: Foot = Foot.new()
	var count: int = walk.frames - 1
	var rest: Basis = rig.skeleton.get_bone_global_rest(rig.feet[side]).basis
	var thigh: Basis = rig.skeleton.get_bone_global_rest(rig.joints[ClipSeams.LEGS_FROM + side]).basis
	var middle: float = 0.0
	var ways: PackedVector3Array = []
	var place: PackedFloat32Array = []
	for frame in count:
		middle += walk.hips[frame].z / count
	for frame in count:
		var at: Transform3D = walk.feet[side][frame]
		var turn: Vector3 = (at.basis * rest.inverse()).orthonormalized().get_euler(EULER_ORDER_YXZ)
		foot.turns.append(turn)
		foot.across.append(at.origin.x)
		place.append(at.origin.z - _from_flat(turn.x, side, rig).y - middle)
		foot.goes.append(place[frame] - walk.belt.z * frame / walk.fps)
		var bones: Array = ClipSeams._bones(walk.hips[frame], walk.turns[frame], rig)
		var knee: Vector3 = Basis(bones[0][rig.joints[ClipSeams.LEGS_FROM + side]] as Quaternion) * (thigh.inverse() * Vector3.BACK)
		ways.append(Vector3(knee.x, 0.0, knee.z).normalized())
	foot.knee = _waves(ways, 2)
	_find_steps(foot, walk)
	var span: float = foot.leaves - foot.lands
	var stands: Array[PackedFloat32Array] = [[], [], []]
	for i in 21:
		var at: float = (foot.lands + span * lerpf(0.25, 0.75, i / 20.0)) * count
		stands[0].append(_sample(foot.across, at))
		stands[1].append(_sample_turn(foot.turns, at).y)
		stands[2].append(_sample_turn(foot.turns, at).z)
		foot.middle += _sample(place, at) / 21.0
	for part in 3:
		stands[part].sort()
		foot.stands[part] = stands[part][10]
	for i in 21:
		var at: float = (foot.leaves + (1.0 - span) * i / 20.0) * count
		var above: float = _sample_height(walk, side, at) - _from_flat(_sample_turn(foot.turns, at).x, side, rig).x
		foot.lift = maxf(foot.lift, above)
	return foot


## When the foot lands and when it leaves the ground: the longest time it stays still over it.
static func _find_steps(foot: Foot, walk: ClipSeams.Clip) -> void:
	var count: int = walk.frames - 1
	foot.stride = -walk.belt.z * count / walk.fps
	var speeds: PackedFloat32Array = []
	for frame in count:
		speeds.append((_sample_way(foot, float(frame + 1) / count) - _sample_way(foot, float(frame - 1) / count)) * walk.fps * 0.5)
	var longest: int = 0
	for start in count:
		if speeds[start] > STILL or speeds[(start + count - 1) % count] <= STILL:
			continue
		var length: int = 1
		while length < count and speeds[(start + length) % count] <= STILL:
			length += 1
		if length > longest:
			longest = length
			var before: float = speeds[(start + count - 1) % count]
			var after: float = speeds[(start + length) % count]
			var last: float = speeds[(start + length - 1) % count]
			foot.lands = (start - inverse_lerp(speeds[start], before, STILL)) / count
			foot.leaves = (start + length - 1 + inverse_lerp(last, after, STILL)) / count


## The body above the legs, over the stride: per bone its average rotation and the waves it makes about it, and the hips' place.
static func _body(walk: ClipSeams.Clip, waves: int, rig: ClipSeams.Rig) -> Dictionary:
	var count: int = walk.frames - 1
	var bones: Dictionary = {}
	for bone in walk.turns[0]:
		var sum: Quaternion = Quaternion(0.0, 0.0, 0.0, 0.0)
		for frame in count:
			var q: Quaternion = walk.turns[frame][bone]
			sum += q if q.dot(walk.turns[0][bone]) >= 0.0 else -q
		sum = sum.normalized()
		var away: PackedVector3Array = []
		for frame in count:
			away.append(ClipSeams._turn_vector(sum.inverse() * (walk.turns[frame][bone] as Quaternion)))
		bones[bone] = [sum, _waves(away, waves)]
	return {"bones": bones, "hips": _waves(walk.hips.slice(0, count), waves), "root": rig.hips}


## A periodic signal as its average and its first `waves` waves: [average, nothing, cosine, sine, cosine, sine…].
static func _waves(values: PackedVector3Array, waves: int) -> PackedVector3Array:
	var parts: PackedVector3Array = []
	for wave in waves + 1:
		var even: Vector3 = Vector3.ZERO
		var odd: Vector3 = Vector3.ZERO
		for i in values.size():
			even += values[i] * cos(TAU * wave * i / values.size())
			odd += values[i] * sin(TAU * wave * i / values.size())
		var share: float = (1.0 if wave == 0 else 2.0) / values.size()
		parts.append(even * share)
		parts.append(odd * share)
	return parts


static func _wave(parts: PackedVector3Array, phase: float) -> Vector3:
	var value: Vector3 = parts[0]
	for wave in range(1, parts.size() / 2):
		value += parts[wave * 2] * cos(TAU * wave * phase) + parts[wave * 2 + 1] * sin(TAU * wave * phase)
	return value


## A value between two frames of a loop.
static func _sample(values: PackedFloat32Array, at: float) -> float:
	var count: int = values.size()
	var i: int = int(floor(at))
	return cubic_interpolate(values[posmod(i, count)], values[posmod(i + 1, count)], values[posmod(i - 1, count)],
			values[posmod(i + 2, count)], at - i)


static func _sample_turn(values: PackedVector3Array, at: float) -> Vector3:
	var count: int = values.size()
	var i: int = int(floor(at))
	return values[posmod(i, count)].cubic_interpolate(values[posmod(i + 1, count)], values[posmod(i - 1, count)],
			values[posmod(i + 2, count)], at - i)


static func _sample_height(walk: ClipSeams.Clip, side: int, at: float) -> float:
	var count: int = walk.frames - 1
	var i: int = int(floor(at))
	return lerpf((walk.feet[side][posmod(i, count)] as Transform3D).origin.y, (walk.feet[side][posmod(i + 1, count)] as Transform3D).origin.y,
			at - i)


# --- The feet -------------------------------------------------------------------------------------------------------------

## Where the ankle is when the foot is tilted (rad, heel up above 0) with its toes or its heel on the ground: how high (m),
## and how far forward of where it is on the same foot standing flat. `round_off`: how much of the corner between the two is
## rounded (m), for a foot in the air.
static func _from_flat(tilt: float, side: int, rig: ClipSeams.Rig, round_off: float = 0.0) -> Vector2:
	var tip: Vector3 = rig.skeleton.get_bone_global_rest(rig.feet[side]).basis * rig.toes[side]  # from the ankle
	var on_toes: Vector2 = Vector2(-tip.y * cos(tilt) + tip.z * sin(tilt), tip.z - tip.y * sin(tilt) - tip.z * cos(tilt))
	var on_heel: Vector2 = Vector2(-tip.y * cos(tilt) - HEEL_M * sin(tilt), -HEEL_M - tip.y * sin(tilt) + HEEL_M * cos(tilt))
	var apart: float = (on_toes.x - on_heel.x) * 0.5
	return Vector2((on_toes.x + on_heel.x) * 0.5 + sqrt(apart * apart + round_off * round_off), on_toes.y if tilt > 0.0 else on_heel.y)


## The foot at a moment of the stride: standing still on ground that goes back at `speed`, or on its way to its next step.
static func _step(foot: Foot, phase: float, share: float, speed: float, lasts: float, middle: float, rig: ClipSeams.Rig,
		side: int) -> Transform3D:
	var count: int = foot.turns.size()
	var since: float = _since_landing(foot, phase, share)  # 0 to 1 on the ground, 1 to 2 in the air
	var filmed: float = _filmed_at(foot, since, speed) * count
	var turn: Vector3 = _sample_turn(foot.turns, filmed)
	var air: float = clampf(since - 1.0, 0.0, 1.0)
	var aloft: float = smoothstep(0.0, 0.3, air) * smoothstep(1.0, 0.7, air)
	var tilt: float = signf(turn.x) * maxf(absf(turn.x) - FLAT * (1.0 - aloft), 0.0)
	tilt *= _at(HEEL_UP, speed) if tilt > 0.0 else _at(TOES_UP, speed)
	# Every filmed foot stands a little on its side, as the cameras' points have it: on the ground it is flat.
	turn = Vector3(tilt, lerpf(foot.stands.y, turn.y, aloft), (turn.z - foot.stands.z) * aloft)
	var ankle: Vector2 = _from_flat(tilt, side, rig, 0.015 * aloft)
	var back: float = foot.middle - _at(BEHIND, speed) - speed * lasts * share * (minf(since, 1.0) - 0.5)
	if air > 0.0:
		var from: float = _sample_way(foot, foot.leaves)
		var gone: float = clampf(inverse_lerp(from, _sample_way(foot, foot.lands + 1.0), _sample_way(foot, filmed / count)), 0.0, 1.0)
		back += speed * lasts * (gone - air * (1.0 - share))
	var across: float = lerpf(foot.stands.x, _sample(foot.across, filmed), aloft)
	var spot: Vector3 = Vector3(across, ankle.x + foot.lift * sin(PI * air) * aloft, middle + back)
	spot += Basis(Vector3.UP, turn.y) * Vector3(0.0, 0.0, ankle.y)
	var rest: Basis = rig.skeleton.get_bone_global_rest(rig.feet[side]).basis
	return Transform3D(Basis.from_euler(turn, EULER_ORDER_YXZ) * rest, spot)


## How far over the ground the foot has gone at a moment of the filmed stride (m), on and on from one stride to the next.
static func _sample_way(foot: Foot, phase: float) -> float:
	var count: int = foot.goes.size()
	var at: float = phase * count
	var i: int = int(floor(at + 1e-4))
	var from: float = foot.goes[posmod(i, count)] + foot.stride * floorf(float(i) / count)
	var to: float = foot.goes[posmod(i + 1, count)] + foot.stride * floorf(float(i + 1) / count)
	return lerpf(from, to, at - i)


## The moment of the stride counted from the foot's landing: 0 to 1 while it is on the ground (`share` of the stride, about the
## same middle as filmed), 1 to 2 while it is in the air.
static func _since_landing(foot: Foot, phase: float, share: float) -> float:
	var lands: float = (foot.lands + foot.leaves - share) * 0.5
	var since: float = fposmod(phase - lands, 1.0)
	return since / share if since < share else 1.0 + (since - share) / (1.0 - share)


## The filmed moment (a phase) that goes with it: the heel comes up sooner than filmed.
static func _filmed_at(foot: Foot, since: float, speed: float) -> float:
	var span: float = foot.leaves - foot.lands
	if since > 1.0:
		return foot.leaves + (since - 1.0) * (1.0 - span)
	var up: float = _at(HEEL_OFF, speed)
	var filmed: float = HEEL_OFF[0]
	return foot.lands + span * (since / up * filmed if since < up else 1.0 - (1.0 - since) / (1.0 - up) * (1.0 - filmed))


# --- The body -------------------------------------------------------------------------------------------------------------

## How high the hips are in their bob: 1 when one foot, flat, carries the body, -1 between two steps.
static func _bob(feet: Array[Foot], phase: float) -> float:
	var middle: float = (feet[0].lands + feet[0].leaves) * 0.5
	var other: float = (feet[1].lands + feet[1].leaves) * 0.5
	var half: float = middle + wrapf(other - middle - 0.5, -0.5, 0.5) * 0.5  # midway between what the two feet say
	return cos(TAU * 2.0 * (phase - half + 0.01))


## Every bone's rotation (skeleton space) and place at a moment of the stride, as filmed.
static func _posed(body: Dictionary, phase: float, rig: ClipSeams.Rig) -> Array:
	var turns: Dictionary = {}
	for bone in body["bones"]:
		turns[bone] = (body["bones"][bone][0] as Quaternion) * ClipSeams._turn(_wave(body["bones"][bone][1], phase))
	return ClipSeams._bones(_wave(body["hips"], phase), turns, rig)


## Leans the trunk, turns the shoulders and swings the arms as `speed` asks; the arms hang as they did and the head stays level.
static func _hurry(turned: Dictionary, feet: Array[Foot], phase: float, speed: float, rig: ClipSeams.Rig) -> void:
	var skeleton: Skeleton3D = rig.skeleton
	var lean: float = deg_to_rad(_at(LEAN, speed))
	var swings: Array[float] = []
	for side in 2:
		swings.append(cos(TAU * (phase - feet[1 - side].lands - ARM_LAG)))
	var shoulders: float = deg_to_rad(_at(SHOULDERS, speed)) * (swings[1] - swings[0]) * 0.5
	for bone_name in TRUNK:
		var bone: int = skeleton.find_bone(bone_name)
		var much: float = TRUNK[bone_name]
		var turn: float = shoulders * (much if bone_name != &"Hips" else 0.0)
		turned[bone] = Quaternion(Vector3.UP, turn) * Quaternion(Vector3.RIGHT, lean * much) * (turned[bone] as Quaternion)
	for side in 2:
		var upper: int = rig.joints[4 + side]
		var lower: int = rig.joints[6 + side]
		var forward: float = deg_to_rad(_at(ARM_SWING, speed)) * 0.5 * swings[side]
		var swing: Quaternion = Quaternion(Vector3.UP, shoulders) * Quaternion(Vector3.RIGHT, -forward)
		turned[upper] = swing * (turned[upper] as Quaternion)
		var bend: float = deg_to_rad(_at(ELBOW_BENT, speed) + _at(ELBOW_SWING, speed) * (0.5 + 0.5 * swings[side]))
		var hinge: Vector3 = skeleton.get_bone_rest(lower).basis.get_rotation_quaternion() * (rig.limits[lower]["flex"] as Vector3)
		var folded: Quaternion = Quaternion(((turned[upper] as Quaternion) * hinge).normalized(), bend) * swing
		for bone in rig.order:
			if bone == lower or _is_under(skeleton, bone, lower):
				turned[bone] = folded * (turned[bone] as Quaternion)


static func _is_under(skeleton: Skeleton3D, bone: int, above: int) -> bool:
	while bone != -1 and bone != above:
		bone = skeleton.get_bone_parent(bone)
	return bone == above


## Where the two hip joints are.
static func _hip_joints(hips: Vector3, turned: Dictionary, rig: ClipSeams.Rig) -> Array[Vector3]:
	var joints: Array[Vector3] = []
	for side in 2:
		joints.append(hips + (turned[rig.hips] as Quaternion) * rig.skeleton.get_bone_rest(rig.joints[ClipSeams.LEGS_FROM + side]).origin)
	return joints


## How much higher the hips could be (m, below 0: how much lower they must) for the legs that carry the body to reach their feet. One
## that is left behind does not count, its heel comes up, nor one on its way, which goes as far as it can.
static func _room(steps: Array, feet: Array[Foot], phase: float, share: float, joints: Array[Vector3], rig: ClipSeams.Rig) -> float:
	var room: float = INF
	for side in 2:
		var since: float = _since_landing(feet[side], phase, share)
		if since > 0.5:
			continue
		var longest: float = _leg(deg_to_rad(lerpf(STRAIGHTEST.x, STRAIGHTEST.y, smoothstep(0.05, 0.3, since))), rig)
		var way: Vector3 = joints[side] - (steps[side] as Transform3D).origin
		room = minf(room, sqrt(maxf(longest * longest - way.x * way.x - way.z * way.z, 0.0)) - way.y)
	return room


## Brings the heel up, all along the second half of the foot's time on the ground, as much as the bend of the knee asks, and lets it
## come back to what it does in the air once the foot has left.
static func _push_off(steps: Array, hips: PackedVector3Array, trunks: Array[Array], foot: Foot, side: int, share: float,
		rig: ClipSeams.Rig) -> void:
	var count: int = steps.size()
	var more: PackedFloat32Array = []
	var last: Vector2 = Vector2.ZERO  # the latest moment on the ground, and how much more the heel is up then
	for frame in count:
		var since: float = _since_landing(foot, float(frame) / count, share)
		more.append(0.0)
		if since <= 0.5 or since > 1.0:
			continue
		var bend: float = lerpf(PUSHES_OFF.x, PUSHES_OFF.y, smoothstep(0.5, 0.75, since))
		if since > 0.75:
			bend = lerpf(PUSHES_OFF.y, PUSHES_OFF.z, pow((since - 0.75) * 4.0, 2.0))
		var hip: Vector3 = _hip_joints(hips[frame], trunks[frame][0], rig)[side]
		var short: float = _heel_more(steps[frame][side], hip, _leg(deg_to_rad(bend), rig), side, rig)
		more[frame] = (short + sqrt(short * short + HEEL_GENTLY * HEEL_GENTLY)) * 0.5 * smoothstep(0.5, 0.6, since)
		if since > last.x:
			last = Vector2(since, more[frame])
	for frame in count:
		var since: float = _since_landing(foot, float(frame) / count, share)
		if since > 1.0:
			more[frame] = last.y * (1.0 - smoothstep(0.0, 0.45, since - 1.0))
		if more[frame] > 0.0:
			steps[frame][side] = _tipped(steps[frame][side], more[frame], side, rig)


## How much more the foot has to turn about the tip of its toes (rad, below 0 when it could turn less) for the ankle to be `far`
## from the hip.
static func _heel_more(foot: Transform3D, hip: Vector3, far: float, side: int, rig: ClipSeams.Rig) -> float:
	var least: float = -0.3
	var most: float = 1.1
	for step in 16:
		var angle: float = (least + most) * 0.5
		if _tipped(foot, angle, side, rig).origin.distance_to(hip) > far:
			least = angle
		else:
			most = angle
	return most


## The foot turned about the tip of its toes, the heel up.
static func _tipped(foot: Transform3D, angle: float, side: int, rig: ClipSeams.Rig) -> Transform3D:
	var tip: Vector3 = foot * rig.toes[side]
	var ahead: Vector3 = tip - foot.origin
	ahead.y = 0.0
	var turn: Basis = Basis(Vector3.UP.cross(ahead).normalized(), angle)
	return Transform3D(turn * foot.basis, tip + turn * (foot.origin - tip))


## From the hip to the ankle when the knee bends by so much (rad).
static func _leg(bend: float, rig: ClipSeams.Rig) -> float:
	return sqrt(rig.leg.length_squared() + 2.0 * rig.leg.x * rig.leg.y * cos(bend))


## The bones' rotations relative to their parents, the legs bent so that the feet are where they have to be.
static func _with_legs(hips: Vector3, posed: Array, steps: Array, feet: Array[Foot], phase: float, share: float, keyed: Dictionary,
		rig: ClipSeams.Rig) -> Dictionary:
	var skeleton: Skeleton3D = rig.skeleton
	var turned: Dictionary = posed[0]
	var joints: Array[Vector3] = _hip_joints(hips, turned, rig)
	for side in 2:
		var upper: int = rig.joints[ClipSeams.LEGS_FROM + side]
		var lower: int = rig.joints[ClipSeams.LEGS_FROM + 2 + side]
		var foot: Transform3D = steps[side]
		var since: float = _since_landing(feet[side], phase, share)
		var longest: float = _leg(deg_to_rad(STRAIGHTEST.x), rig)
		var way: Vector3 = foot.origin - joints[side]
		var far: float = minf(way.length(), longest)
		if since > 1.0:  # on its way: no further than the leg goes, nearing it gently
			var near: float = NEAR_STRAIGHT_M * sin(PI * (since - 1.0))
			far = (way.length() + longest) * 0.5 - sqrt(pow((way.length() - longest) * 0.5, 2.0) + near * near)
		var along: Vector3 = way.normalized()
		var ahead: Vector3 = _wave(feet[side].knee, phase)
		var bends: Vector3 = (ahead - along * ahead.dot(along)).normalized()
		var down: float = (rig.leg.x * rig.leg.x - rig.leg.y * rig.leg.y + far * far) / (2.0 * far)
		var knee: Vector3 = along * down + bends * sqrt(maxf(rig.leg.x * rig.leg.x - down * down, 0.0))
		turned[upper] = _aim(skeleton, upper, lower, knee, bends)
		turned[lower] = _aim(skeleton, lower, rig.feet[side], along * far - knee, bends)
		turned[rig.feet[side]] = foot.basis.get_rotation_quaternion()
	var turns: Dictionary = {}
	for bone in rig.order:
		var parent: int = skeleton.get_bone_parent(bone)
		var above: Quaternion = turned[parent] if parent != -1 else Quaternion()
		if keyed.has(bone):
			turns[bone] = (above.inverse() * (turned[bone] as Quaternion)).normalized()
		else:
			turned[bone] = above * skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
	return turns


## The rotation (skeleton space) of a leg's bone that goes along `along` to the next one, its front turned to `ahead`.
static func _aim(skeleton: Skeleton3D, bone: int, next: int, along: Vector3, ahead: Vector3) -> Quaternion:
	var rest: Transform3D = skeleton.get_bone_global_rest(bone)
	var was: Basis = KeypointsMotion._frame(skeleton.get_bone_global_rest(next).origin - rest.origin, Vector3.BACK)
	var now: Basis = KeypointsMotion._frame(along, ahead)
	return (now * was.inverse()).get_rotation_quaternion() * rest.basis.get_rotation_quaternion()
