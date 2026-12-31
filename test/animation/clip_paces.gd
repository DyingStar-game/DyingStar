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
## The feet come first: one on the ground goes back exactly as fast as the character goes forward, on its heel, on its sole, then on
## the ball of the foot with the toes bent. The hips are as high as the legs that carry them allow. The knees bend as they do at
## that speed: a little as the weight comes on them, more as the foot left behind pushes off, most as it swings past the other.

const ClipSeams := preload("res://test/animation/clip_seams.gd")
const KeypointsMotion := preload("res://test/animation/keypoints_motion.gd")

## The keys of a faster walk, per second: a quick step filmed at 30 would be a dozen poses.
const FPS := 60.0
## The tables' speeds (m/s); between two of them, a value in between.
const SPEEDS: PackedFloat32Array = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
## The stride, against that law: past 2 m/s people have about the longest steps they can take, and quicken them.
const STRIDE: PackedFloat32Array = [1.0, 1.0, 1.0, 1.0, 0.98, 0.94]
## How much of the stride a foot spends on the ground.
const GROUND_SHARE: PackedFloat32Array = [0.71, 0.655, 0.615, 0.58, 0.545, 0.51]
## How far behind the filmed one it is all that time (m).
const BEHIND: PackedFloat32Array = [0.0, 0.045, 0.068, 0.085, 0.092, 0.10]
## When its heel comes up, as a share of that time.
const HEEL_OFF: PackedFloat32Array = [0.80, 0.70, 0.62, 0.58, 0.55, 0.53]
## The tilt of the foot against the filmed one: the heel up, then the toes up as it lands.
const HEEL_UP: PackedFloat32Array = [1.0, 1.35, 1.6, 1.75, 1.85, 1.9]
const TOES_UP: PackedFloat32Array = [1.0, 1.1, 1.2, 1.25, 1.3, 1.3]
## How far the hips go up and down (m).
const BOB: PackedFloat32Array = [0.022, 0.044, 0.054, 0.060, 0.060, 0.058]
## How far they sway from side to side, against the filmed stroll, where the weight goes all the way over each foot.
const SWAY: PackedFloat32Array = [1.0, 0.85, 0.72, 0.66, 0.62, 0.6]
## The trunk forward (deg), and how far the shoulders turn with the arms, and the hips with the legs, either way (deg).
const LEAN: PackedFloat32Array = [0.0, 1.8, 3.5, 5.3, 7.0, 8.8]
const SHOULDERS: PackedFloat32Array = [0.0, 2.0, 4.0, 5.5, 6.5, 7.5]
const HIPS_TURN: PackedFloat32Array = [0.0, 2.0, 4.0, 5.5, 7.0, 8.0]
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
## The least a knee is bent (deg): as its foot lands, then once the body's weight is on it.
const LANDS_BENT := 11.5
const STANDS_BENT: PackedFloat32Array = [11.0, 11.0, 11.0, 12.0, 14.0, 16.0]
## How much it is as the foot, left behind, leaves the ground, the heel coming up for that, and at most as it swings past.
const LEAVES_BENT: PackedFloat32Array = [34.0, 36.0, 37.0, 38.0, 39.0, 39.0]
const SWINGS_BENT: PackedFloat32Array = [50.0, 57.0, 61.0, 64.0, 66.0, 68.0]
## It starts to bend for that after this much of the time on the ground, and bends the most after this much of the time in the air.
const PUSHES_FROM := 0.58
const SWINGS_MOST := 0.32
## The foot goes on tipping up for this much of the time in the air.
const TIPS_FOR := 0.25
## And its knee, which gives as the foot lands, is the straightest within this much of that time before.
const GIVES_FROM := 0.2
## How gently the heel begins to come up (rad), and how steep the foot stands at most (rad).
const HEEL_GENTLY := 0.07
const STEEPEST := 1.15
## The toes bend this far (rad), then the foot stands on their tip; it is so far past where they bend, as a share of the way there
## from under the ankle. The game's feet are the same (BodyFeetNative: ToesBend, BareToes).
const TOES_BEND := 0.5934
const TOES_PAST := 0.5
## A foot in the air clears the ground by this much (m), halfway.
const CLEARS_M := 0.015
## The filmed small movements above the hips, faster than this (per second), are left out: they would come faster still.
const STEADY_HZ := 4.5
## How far behind the ankle the heel touches the ground (m).
const HEEL_M := 0.05
const TRUNK: Dictionary = {&"Hips": 0.25, &"Spine": 0.5, &"Chest": 0.75, &"UpperChest": 1.0, &"Neck": 0.5, &"Head": 0.0}


## What a filmed foot does over the stride (phases: 0 to 1 is the whole loop).
class Foot extends RefCounted:
	var lands: float
	var leaves: float  # after `lands`: past 1 when the loop starts while the foot is on the ground
	var turns: PackedVector3Array = []  # per frame, how it is turned: its heel up, about up from straight ahead, to its side (rad)
	var across: PackedFloat32Array = []  # per frame: where it is from side to side (m)
	var goes: PackedFloat32Array = []  # per frame: how far over the ground it has gone since the loop starts (m)
	var stride: float  # and over the whole loop
	var knee: PackedVector3Array = []  # the way the knee points, as waves (see _waves)
	var stands: Vector3  # on the ground: `across`, how it is turned about up and to its side
	var middle: float  # where it is on the ground halfway through, from the hips' average place, forward (m)
	var tips: float  # when its heel is the highest, in the air, as `leaves`
	# In the faster walk, as it leaves the ground, then as it lands: how it is tilted (its heel up, rad), how much its knee is bent
	# (rad) and how far forward its ankle is (m): (that, how fast it grows then, per second).
	var leaves_tilted: Vector2
	var leaves_bent: Vector2
	var leaves_at: Vector2
	var lands_bent: Vector2
	var lands_at: Vector2


## A foot at a moment of the faster walk.
class Step extends RefCounted:
	var since: float  # 0 to 1 while it is on the ground, 1 to 2 while it is in the air
	var at: Vector3  # where its ankle would be if it stood flat there, on the ground (m)
	var turn: Vector3  # as Foot.turns
	var lift: float = 0.0  # how high above the ground its lowest point is (m)


## The faster walk: what was filmed and what the speed makes of it.
class Gait extends RefCounted:
	var rig: ClipSeams.Rig
	var speed: float
	var lasts: float  # the whole stride (s)
	var share: float  # of it, how much each foot spends on the ground
	var feet: Array[Foot]
	var body: Dictionary  # see _body
	var holding: bool  # the hands hold something
	var lower: float = 0.0  # how much lower the hips are for the legs to reach (m, below 0)


## The walk of `walk` (a loop filmed on a treadmill, see ClipSeams.close_loop) at `speed` (m/s), starting at the same moment
## of the stride. No slower than it was filmed.
static func pace(walk: ClipSeams.Clip, speed: float, rig: ClipSeams.Rig) -> ClipSeams.Clip:
	var filmed: float = walk.belt.length()
	var out: ClipSeams.Clip = ClipSeams.Clip.new()
	out.fps = FPS
	out.loops = true
	out.grounded = true
	out.belt = walk.belt / filmed * speed
	out.frames = int(round((walk.frames - 1) / walk.fps / sqrt(speed / filmed) * _at(STRIDE, speed) * FPS)) + 1  # the last one is the first
	var gait: Gait = Gait.new()
	gait.rig = rig
	gait.speed = speed
	gait.lasts = (out.frames - 1) / FPS
	gait.feet = [_foot(walk, 0, rig), _foot(walk, 1, rig)]
	gait.share = minf(_at(GROUND_SHARE, speed), minf(gait.feet[0].leaves - gait.feet[0].lands, gait.feet[1].leaves - gait.feet[1].lands))
	gait.holding = _holding(walk)
	gait.body = _body(walk, maxi(2, int(STEADY_HZ * gait.lasts)), rig)
	_even_out(gait)
	for frame in out.frames - 1:
		gait.lower = minf(gait.lower, _room(gait, float(frame) / (out.frames - 1)))
	for foot in gait.feet:
		gait.lower = minf(gait.lower, _room(gait, _lands(foot, gait.share) + 1e-5))
	for side in 2:
		_find_ends(gait, side)
	for frame in out.frames - 1:
		var phase: float = float(frame) / (out.frames - 1)
		var posture: Array = _posture(gait, phase)
		out.hips.append(posture[0])
		out.turns.append(_with_legs(gait, phase, posture, walk.turns[0]))
	out.hips.append(out.hips[0])
	out.turns.append(out.turns[0].duplicate())
	ClipSeams.measure(out, rig)
	return out


## Has each leg reach as far ahead of its hip as the other as its foot lands. One foot was filmed some 3 cm ahead of the other, all
## along: in longer steps it would hold the hips down, and the other leg bent.
static func _even_out(gait: Gait) -> void:
	var middle: float = (gait.feet[0].middle + gait.feet[1].middle) * 0.5
	var hips: Array[float] = []
	for side in 2:
		hips.append(_hip_joints(gait, _posture(gait, _lands(gait.feet[side], gait.share)))[side].z)
	for side in 2:
		gait.feet[side].middle = middle + (hips[side] - hips[1 - side]) * 0.5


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
	var level: Basis = _level(side, rig)
	var thigh: Basis = rig.skeleton.get_bone_global_rest(rig.joints[ClipSeams.LEGS_FROM + side]).basis
	var middle: float = 0.0
	var ways: PackedVector3Array = []
	var place: PackedFloat32Array = []
	for frame in count:
		middle += walk.hips[frame].z / count
	for frame in count:
		var at: Transform3D = walk.feet[side][frame]
		var turn: Vector3 = (at.basis * level.inverse()).orthonormalized().get_euler(EULER_ORDER_YXZ)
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
	foot.tips = foot.leaves
	for i in 41:
		var at: float = foot.leaves + (1.0 - span) * i / 40.0
		if _sample_turn(foot.turns, at * count).x > _sample_turn(foot.turns, foot.tips * count).x:
			foot.tips = at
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
	return foot


## The foot's bone when it stands flat and points straight ahead.
static func _level(side: int, rig: ClipSeams.Rig) -> Basis:
	return Basis(Vector3.UP, -rig.balls[side].z) * rig.skeleton.get_bone_global_rest(rig.feet[side]).basis.orthonormalized()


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


# --- The feet -------------------------------------------------------------------------------------------------------------

## Where the ankle is when the foot is tilted (rad, heel up above 0) on the ground: how high (m), and how far forward of where it is
## on the same foot standing flat. It stands on its heel, or on the ball of the foot, or on the tip of its toes once they are bent as
## far as they go. `round_off`: how much of the corner between the first two is rounded (m), for a foot in the air.
static func _from_flat(tilt: float, side: int, rig: ClipSeams.Rig, round_off: float = 0.0) -> Vector2:
	var ball: Vector3 = rig.balls[side]
	var past: float = maxf(tilt - TOES_BEND, 0.0)
	var on_ball: Vector2 = Vector2(ball.y * cos(tilt) + ball.x * sin(tilt), ball.x * (1.0 - cos(tilt)) + ball.y * sin(tilt))
	on_ball += Vector2(sin(past), 1.0 - cos(past)) * ball.x * TOES_PAST
	var on_heel: Vector2 = Vector2(ball.y * cos(tilt) - HEEL_M * sin(tilt), -HEEL_M * (1.0 - cos(tilt)) + ball.y * sin(tilt))
	var apart: float = (on_ball.x - on_heel.x) * 0.5
	return Vector2((on_ball.x + on_heel.x) * 0.5 + sqrt(apart * apart + round_off * round_off), on_ball.y if tilt > 0.0 else on_heel.y)


## The foot as the film has it at a moment of the faster walk: standing on ground that goes back under it, or, in the air, how it is
## turned and how far to its side it passes (see _step for the rest).
static func _filmed_step(gait: Gait, side: int, phase: float) -> Step:
	var foot: Foot = gait.feet[side]
	var count: int = foot.turns.size()
	var step: Step = Step.new()
	step.since = _since_landing(foot, phase, gait.share)
	var filmed: float = _filmed_at(foot, step.since, gait.speed) * count
	var turn: Vector3 = _sample_turn(foot.turns, filmed)
	var air: float = clampf(step.since - 1.0, 0.0, 1.0)
	var aloft: float = smoothstep(0.0, 0.3, air) * smoothstep(1.0, 0.7, air)
	if air > 0.0 and filmed < foot.tips * count:
		turn.x = _sample_turn(foot.turns, foot.tips * count).x  # it left with its heel higher than filmed: that goes on
	var tilt: float = signf(turn.x) * maxf(absf(turn.x) - FLAT * (1.0 - aloft), 0.0)
	tilt *= _at(HEEL_UP, gait.speed) if tilt > 0.0 else _at(TOES_UP, gait.speed)
	# Every filmed foot stands a little on its side, as the cameras' points have it: on the ground it is flat.
	step.turn = Vector3(tilt, lerpf(foot.stands.y, turn.y, aloft), (turn.z - foot.stands.z) * aloft)
	var ahead: float = foot.middle - _at(BEHIND, gait.speed) - gait.speed * gait.lasts * gait.share * (minf(step.since, 1.0) - 0.5)
	step.at = Vector3(lerpf(foot.stands.x, _sample(foot.across, filmed), aloft), 0.0, (gait.body["hips"][0] as Vector3).z + ahead)
	return step


## The foot at a moment of the faster walk, the hip of its leg being at `hip`. It comes up on its toes as the knee bends to push off.
## In the air it goes in one sweep to where it lands, as high as the knee, folding and unfolding, takes it.
static func _step(gait: Gait, side: int, phase: float, hip: Vector3) -> Step:
	var foot: Foot = gait.feet[side]
	var step: Step = _filmed_step(gait, side, phase)
	if step.since > 0.5 and step.since <= 1.0:
		var bend: float = lerpf(_at(STANDS_BENT, gait.speed), _at(LEAVES_BENT, gait.speed),
				pow(maxf(step.since - PUSHES_FROM, 0.0) / (1.0 - PUSHES_FROM), 2.0))
		var more: float = _tilt_for(gait, side, step, hip, _leg(deg_to_rad(bend), gait.rig)) - step.turn.x
		step.turn.x += (more + sqrt(more * more + HEEL_GENTLY * HEEL_GENTLY)) * 0.5 * smoothstep(0.5, 0.6, step.since)
		step.turn.x = minf(step.turn.x, STEEPEST)
	elif step.since > 1.0:
		var air: float = step.since - 1.0
		step.turn.x = lerpf(foot.leaves_tilted.x, step.turn.x, smoothstep(0.0, 0.5, air)) + _run_on(gait, foot.leaves_tilted.y, air, TIPS_FOR)
		var third: float = gait.lasts * (1.0 - gait.share) / 3.0
		step.at.z += bezier_interpolate(foot.leaves_at.x, foot.leaves_at.x + foot.leaves_at.y * third,
				foot.lands_at.x - foot.lands_at.y * third, foot.lands_at.x, air) - _ankle(step, side, gait.rig).z
		var ankle: Vector3 = _ankle(step, side, gait.rig)
		var far: float = _leg(_swing_bend(gait, side, air), gait.rig)
		var raised: float = hip.y - sqrt(maxf(far * far - Vector2(ankle.x - hip.x, ankle.z - hip.z).length_squared(), 0.0)) - ankle.y
		var clears: float = CLEARS_M * sin(PI * air)
		step.lift = clears + (raised - clears + sqrt(pow(raised - clears, 2.0) + clears * clears)) * 0.5
	return step


## How much the knee is bent (rad) at a moment of the time in the air (0 to 1): on from where it was as the foot left the ground, to its
## most, and back to where it is as the foot lands.
static func _swing_bend(gait: Gait, side: int, air: float) -> float:
	var foot: Foot = gait.feet[side]
	var most: float = deg_to_rad(_at(SWINGS_BENT, gait.speed))
	if air < SWINGS_MOST:
		var run: float = foot.leaves_bent.y * gait.lasts * (1.0 - gait.share) * SWINGS_MOST / 3.0
		var from: float = foot.leaves_bent.x
		return bezier_interpolate(from, from + minf(run, most - from), most, most, air / SWINGS_MOST)
	var lands: float = foot.lands_bent.x
	return bezier_interpolate(most, most, lands, lands, (air - SWINGS_MOST) / (1.0 - SWINGS_MOST)) \
			- _run_on(gait, foot.lands_bent.y, 1.0 - air, GIVES_FROM)


## What a movement that starts from rest lacks to go on at `rate` (per second), so long after it left or before it lands (`air`, a share
## of the time in the air): all of it at first, nothing after `within`.
static func _run_on(gait: Gait, rate: float, air: float, within: float) -> float:
	return rate * air * gait.lasts * (1.0 - gait.share) * pow(maxf(1.0 - air / within, 0.0), 2.0)


## Finds how the foot leaves the ground and lands: what it does in the air goes from the one to the other.
static func _find_ends(gait: Gait, side: int) -> void:
	var foot: Foot = gait.feet[side]
	var steps: PackedVector3Array = []  # its tilt, the knee's bend, how far forward the ankle is
	for since: float in [0.0, 0.02, 0.98, 1.0]:
		var phase: float = _lands(foot, gait.share) + clampf(since, 1e-5, 1.0 - 1e-5) * gait.share
		var hip: Vector3 = _hip_joints(gait, _posture(gait, phase))[side]
		var step: Step = _step(gait, side, phase, hip)
		var ankle: Vector3 = _ankle(step, side, gait.rig)
		steps.append(Vector3(step.turn.x, _bend(ankle.distance_to(hip), gait.rig), ankle.z))
	var lands: Vector3 = (steps[1] - steps[0]) / (0.02 * gait.share * gait.lasts)
	var leaves: Vector3 = (steps[3] - steps[2]) / (0.02 * gait.share * gait.lasts)
	foot.leaves_tilted = Vector2(steps[3].x, maxf(leaves.x, 0.0))
	foot.leaves_bent = Vector2(steps[3].y, maxf(leaves.y, 0.0))
	foot.leaves_at = Vector2(steps[3].z, leaves.z)
	foot.lands_bent = Vector2(steps[0].y, maxf(lands.y, 0.0))
	foot.lands_at = Vector2(steps[0].z, lands.z)


## Where the ankle of a foot is.
static func _ankle(step: Step, side: int, rig: ClipSeams.Rig) -> Vector3:
	var aloft: float = clampf(step.since - 1.0, 0.0, 1.0)
	var from_flat: Vector2 = _from_flat(step.turn.x, side, rig, 0.015 * smoothstep(0.0, 0.3, aloft) * smoothstep(1.0, 0.7, aloft))
	return step.at + Basis(Vector3.UP, step.turn.y) * Vector3(0.0, 0.0, from_flat.y) + Vector3(0.0, from_flat.x + step.lift, 0.0)


## How the foot has to be tilted (rad), its toes staying where they are, for its ankle to be `far` from the hip.
static func _tilt_for(gait: Gait, side: int, step: Step, hip: Vector3, far: float) -> float:
	var tried: Step = Step.new()
	tried.at = step.at
	var least: float = 0.0
	var most: float = STEEPEST
	for i in 16:
		var tilt: float = (least + most) * 0.5
		tried.turn = Vector3(tilt, step.turn.y, step.turn.z)
		if _ankle(tried, side, gait.rig).distance_to(hip) > far:
			least = tilt
		else:
			most = tilt
	return most


## How far over the ground the foot has gone at a moment of the filmed stride (m), on and on from one stride to the next.
static func _sample_way(foot: Foot, phase: float) -> float:
	var count: int = foot.goes.size()
	var at: float = phase * count
	var i: int = int(floor(at + 1e-4))
	var ways: PackedFloat32Array = []
	for near in range(i - 1, i + 3):
		ways.append(foot.goes[posmod(near, count)] + foot.stride * floorf(float(near) / count))
	return cubic_interpolate(ways[1], ways[2], ways[0], ways[3], at - i)


## When the foot lands (a phase) if it is on the ground for `share` of the stride: about the same middle as filmed.
static func _lands(foot: Foot, share: float) -> float:
	return (foot.lands + foot.leaves - share) * 0.5


## The moment of the stride counted from the foot's landing: 0 to 1 while it is on the ground, 1 to 2 while it is in the air.
static func _since_landing(foot: Foot, phase: float, share: float) -> float:
	var since: float = fposmod(phase - _lands(foot, share), 1.0)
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


## [the hips' place, every bone's rotation (skeleton space)] at a moment of the faster walk, the legs aside.
static func _posture(gait: Gait, phase: float) -> Array:
	var middle: Vector3 = gait.body["hips"][0]
	var place: Vector3 = _wave(gait.body["hips"], phase)
	place.x = middle.x + (place.x - middle.x) * _at(SWAY, gait.speed)
	place.y = middle.y + _bob(gait.feet, phase) * _at(BOB, gait.speed) * 0.5 + gait.lower
	var turned: Dictionary = _posed(gait.body, phase, gait.rig)[0]
	if not gait.holding:
		_hurry(turned, gait.feet, phase, gait.speed, gait.rig)
	return [place, turned]


## Leans the trunk, turns the shoulders and the hips and swings the arms as `speed` asks; the arms hang as they did and the head stays
## level.
static func _hurry(turned: Dictionary, feet: Array[Foot], phase: float, speed: float, rig: ClipSeams.Rig) -> void:
	var skeleton: Skeleton3D = rig.skeleton
	var lean: float = deg_to_rad(_at(LEAN, speed))
	var swings: Array[float] = []
	for side in 2:
		swings.append(cos(TAU * (phase - feet[1 - side].lands - ARM_LAG)))
	var shoulders: float = deg_to_rad(_at(SHOULDERS, speed)) * (swings[1] - swings[0]) * 0.5
	var hips: float = deg_to_rad(_at(HIPS_TURN, speed)) * (cos(TAU * (phase - feet[1].lands)) - cos(TAU * (phase - feet[0].lands))) * 0.5
	for bone_name in TRUNK:
		var bone: int = skeleton.find_bone(bone_name)
		var much: float = TRUNK[bone_name]
		var turn: float = shoulders * much if bone_name != &"Hips" else hips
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


## Where the two hip joints are, in a posture.
static func _hip_joints(gait: Gait, posture: Array) -> Array[Vector3]:
	var joints: Array[Vector3] = []
	for side in 2:
		joints.append((posture[0] as Vector3) + (posture[1][gait.rig.hips] as Quaternion)
				* gait.rig.skeleton.get_bone_rest(gait.rig.joints[ClipSeams.LEGS_FROM + side]).origin)
	return joints


## How much higher the hips could be (m, below 0: how much lower they must) for the legs that carry the body to reach their feet. One
## that is left behind does not count, its heel comes up, nor one on its way, which goes as far as it can.
static func _room(gait: Gait, phase: float) -> float:
	var room: float = INF
	var joints: Array[Vector3] = _hip_joints(gait, _posture(gait, phase))
	for side in 2:
		var step: Step = _filmed_step(gait, side, phase)
		if step.since > 0.5:
			continue
		var longest: float = _leg(deg_to_rad(lerpf(LANDS_BENT, _at(STANDS_BENT, gait.speed), smoothstep(0.05, 0.3, step.since))), gait.rig)
		var way: Vector3 = joints[side] - _ankle(step, side, gait.rig)
		room = minf(room, sqrt(maxf(longest * longest - way.x * way.x - way.z * way.z, 0.0)) - way.y)
	return room + gait.lower


## From the hip to the ankle when the knee bends by so much (rad).
static func _leg(bend: float, rig: ClipSeams.Rig) -> float:
	return sqrt(rig.leg.length_squared() + 2.0 * rig.leg.x * rig.leg.y * cos(bend))


## How much the knee is bent (rad) when the ankle is so far from the hip.
static func _bend(far: float, rig: ClipSeams.Rig) -> float:
	return acos(clampf((far * far - rig.leg.length_squared()) / (2.0 * rig.leg.x * rig.leg.y), -1.0, 1.0))


## The bones' rotations relative to their parents, the legs bent so that the feet are where they have to be, the toes flat on the
## ground under a raised heel. `keyed`: the bones that move, with the toes.
static func _with_legs(gait: Gait, phase: float, posture: Array, keyed: Dictionary) -> Dictionary:
	var rig: ClipSeams.Rig = gait.rig
	var skeleton: Skeleton3D = rig.skeleton
	var turned: Dictionary = posture[1]
	var joints: Array[Vector3] = _hip_joints(gait, posture)
	var toes: Dictionary = {}
	for side in 2:
		var upper: int = rig.joints[ClipSeams.LEGS_FROM + side]
		var lower: int = rig.joints[ClipSeams.LEGS_FROM + 2 + side]
		var step: Step = _step(gait, side, phase, joints[side])
		var way: Vector3 = _ankle(step, side, rig) - joints[side]
		var far: float = minf(way.length(), rig.leg.x + rig.leg.y - 1e-4)
		var along: Vector3 = way.normalized()
		var ahead: Vector3 = _wave(gait.feet[side].knee, phase)
		var bends: Vector3 = (ahead - along * ahead.dot(along)).normalized()
		var down: float = (rig.leg.x * rig.leg.x - rig.leg.y * rig.leg.y + far * far) / (2.0 * far)
		var knee: Vector3 = along * down + bends * sqrt(maxf(rig.leg.x * rig.leg.x - down * down, 0.0))
		turned[upper] = KeypointsMotion.aim(skeleton, upper, lower, knee, bends)
		turned[lower] = KeypointsMotion.aim(skeleton, lower, rig.feet[side], along * far - knee, bends)
		var foot: Basis = Basis.from_euler(step.turn, EULER_ORDER_YXZ) * _level(side, rig)
		turned[rig.feet[side]] = foot.get_rotation_quaternion()
		var bent: float = clampf(step.turn.x, 0.0, TOES_BEND) * smoothstep(0.4, 0.0, step.since - 1.0)
		var bone: int = skeleton.find_bone(StringName(KeypointsMotion.SIDES[side] + "Toes"))
		var across: Vector3 = (foot.inverse() * (Basis(Vector3.UP, step.turn.y) * Vector3.RIGHT)).normalized()
		toes[bone] = Quaternion(across, -bent) * skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
	var turns: Dictionary = {}
	for bone in rig.order:
		var parent: int = skeleton.get_bone_parent(bone)
		var above: Quaternion = turned[parent] if parent != -1 else Quaternion()
		if toes.has(bone):
			turns[bone] = toes[bone]
			turned[bone] = above * (toes[bone] as Quaternion)
		elif keyed.has(bone):
			turns[bone] = (above.inverse() * (turned[bone] as Quaternion)).normalized()
		else:
			turned[bone] = above * skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
	return turns
