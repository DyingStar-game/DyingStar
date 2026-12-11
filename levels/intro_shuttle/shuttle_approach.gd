extends RefCounted
## The ARES shuttle's way down to a village, as a pure function of time: where it stands and which way it
## faces, in the planet's own frame (a child of the planet node), from far out in space to standing on its
## legs beside the village. Written as a film's shot list, each part of it a curve of the time:
##
## - Far out, it comes along a line that grazes the planet (tangent to its low orbit), not straight at it:
##   the planet grows off the nose and slides into the side windows.
## - Low orbit: the shuttle leans on its side (ROLL_KEYS), the planet's horizon across the windows of one
##   side, then rolls over to show it to the other side.
## - The way down through the air: two wide S turns (STURN_*), the shuttle banking into each.
## - A wide turn around the village (sweep_deg, SWEEP_*), the village on the inside of the turn, then a
##   straight final, level, and a vertical landing.
## The bank is not written: it follows how fast the heading turns (BANK_*), so a turn and its bank agree.
## The altitude is counted above the ground of the landing point all the way (never the relief under the
## shuttle: flying over a canyon must not make it bob).
## No physics and no state: the same time gives the same pose, which the server will need to agree with.

## Altitude and ground left at the point where the far line meets the low orbit (m).
const INSERTION_ALTITUDE_M := 4.2e5
const INSERTION_GROUND_M := 2.3e6
## [part of the duration, altitude above the landing point in metres]: change them to change the pace.
const ALTITUDE_KEYS: Array = [
	[0.0, 16.0e6], [0.05, 9.5e6], [0.10, 5.2e6], [0.15, 2.4e6], [0.19, 1.05e6], [0.22, 5.6e5],
	[0.25, INSERTION_ALTITUDE_M], [0.265, 3.95e5], [0.30, 3.5e5], [0.35, 2.9e5], [0.40, 2.2e5], [0.45, 1.5e5],
	[0.50, 1.0e5], [0.55, 6.2e4], [0.60, 3.6e4], [0.65, 1.9e4], [0.70, 9.5e3], [0.74, 5.4e3],
	[0.78, 3.4e3], [0.82, 2.2e3], [0.86, 1.4e3], [0.90, 800.0], [0.93, 380.0], [0.955, 130.0],
	[0.975, 38.0], [0.99, 6.0], [1.0, 0.0],
]
## [part of the duration, ground left to the landing point in metres], from the insertion on. Before it the
## ground left is the far line's own (see _far_ground_m): nothing to write.
const GROUND_KEYS: Array = [
	[0.25, INSERTION_GROUND_M], [0.265, 2.09e6], [0.30, 1.84e6], [0.35, 1.51e6], [0.40, 1.18e6], [0.45, 8.6e5],
	[0.50, 5.8e5], [0.55, 3.6e5], [0.60, 2.05e5], [0.65, 1.05e5], [0.70, 4.8e4], [0.74, 2.4e4],
	[0.78, 1.35e4], [0.82, 8.6e3], [0.86, 6.0e3], [0.90, 3.6e3], [0.93, 1.5e3], [0.955, 330.0],
	[0.975, 25.0], [0.99, 0.0], [1.0, 0.0],
]
## [part of the duration, roll in degrees, + = right side down] in space, where no turn gives a bank: leaning
## to the left as the planet comes, over to the right in orbit, level again before the air. The lean is
## the horizon's own dip at that altitude, give or take: it puts the horizon across the side windows (more,
## and they show nothing but ground).
const ROLL_KEYS: Array = [
	[0.0, -30.0], [0.07, -36.0], [0.17, -46.0], [0.25, -34.0], [0.28, -32.0], [0.33, 0.0], [0.375, 34.0],
	[0.41, 30.0], [0.455, 0.0], [1.0, 0.0],
]
## [part of the duration, degrees] the nose is held lower than the way: the planet in the front window at the start.
const NOSE_KEYS: Array = [[0.0, 16.0], [0.08, 12.0], [0.18, 0.0], [1.0, 0.0]]
## The S turns: between these parts of the duration, this many half waves, each this far off the straight
## way as seen from the landing point (degrees).
const STURN_FROM := 0.47
const STURN_TO := 0.72
const STURN_HALF_WAVES := 2.0
const STURN_DEG := 8.0
## The turn around the village: sweep_deg is turned between these parts of the duration.
const SWEEP_FROM := 0.745
const SWEEP_TO := 0.925
## The turn around the village is never shorter or longer than this (degrees): see set_far_bearing.
const SWEEP_MIN_DEG := 90.0
const SWEEP_MAX_DEG := 180.0
## Bank: BANK_MAX_DEG at most, reached as the heading turns much faster than BANK_REF_DEG_S (degrees per
## second); the turn is read over BANK_WINDOW_S each side (s), which keeps the bank from twitching; none
## under BANK_OFF_BELOW_M of altitude (the landing is level), all of it above BANK_FULL_ABOVE_M.
const BANK_MAX_DEG := 55.0
const BANK_REF_DEG_S := 3.5
const BANK_WINDOW_S := 3.0
const BANK_OFF_BELOW_M := 150.0
const BANK_FULL_ABOVE_M := 600.0
## Added to a length before its logarithm, so the last key can be 0 (metres).
const LOG_OFFSET_M := 20.0
## The pitch follows the way down above NOSE_DOWN_ABOVE_M, and is level below NOSE_LEVEL_BELOW_M (m).
const NOSE_DOWN_ABOVE_M := 3.0e5
const NOSE_LEVEL_BELOW_M := 3.0e3
## Never quite vertical (degrees).
const MAX_PITCH_DEG := 88.0
## Under HEADING_HELD_BELOW_M the nose keeps the final heading (the last metres are vertical: the way gives
## none); above HEADING_FREE_ABOVE_M it follows the way (m).
const HEADING_HELD_BELOW_M := 120.0
const HEADING_FREE_ABOVE_M := 500.0
## Time step of the finite differences that give the direction of motion and the speed (s).
const VELOCITY_DT_S := 0.25

## The whole way, in seconds.
var duration_s: float = 300.0
## Unit direction of the landing point from the planet's centre, planet-local.
var landing_dir: Vector3 = Vector3.UP
## Where the shuttle comes from on its final, seen from the landing point (degrees clockwise from north).
## It lands facing the other way.
var approach_bearing_deg: float = 0.0
## Degrees turned around the village before the final: + = the village on the left (a left turn). The far
## way comes from approach_bearing_deg + sweep_deg.
var sweep_deg: float = 105.0
## The planet's reference radius (m).
var radius: float = 6356000.0
## (unit direction) -> distance of the ground from the centre, in metres. Null: the radius. Read once, at
## the landing point.
var ground: Callable
## Height of the shuttle's origin above the ground it stands on (its legs' feet are 2.9 m under it).
var leg_height_m: float = 2.9

var _altitude: Track = Track.new(ALTITUDE_KEYS, LOG_OFFSET_M)
var _ground_left: Track = null
var _roll: Track = Track.new(ROLL_KEYS)
var _nose: Track = Track.new(NOSE_KEYS)
var _landing_radius: float = -1.0


## A curve through [part of the duration, value] keys: a monotone cubic (Fritsch-Carlson), so it never
## overshoots a key; in log space when [param log_offset] >= 0 (lengths over many orders of magnitude).
class Track:
	extends RefCounted
	var _us: PackedFloat64Array = PackedFloat64Array()
	var _values: PackedFloat64Array = PackedFloat64Array()
	var _tangents: PackedFloat64Array = PackedFloat64Array()
	var _log_offset: float = -1.0

	func _init(keys: Array, log_offset: float = -1.0) -> void:
		_log_offset = log_offset
		var n: int = keys.size()
		_us.resize(n)
		_values.resize(n)
		_tangents.resize(n)
		for i in n:
			_us[i] = float(keys[i][0])
			_values[i] = log(float(keys[i][1]) + log_offset) if log_offset >= 0.0 else float(keys[i][1])
		var slopes: PackedFloat64Array = PackedFloat64Array()
		slopes.resize(n - 1)
		for i in n - 1:
			slopes[i] = (_values[i + 1] - _values[i]) / (_us[i + 1] - _us[i])
		_tangents[0] = slopes[0]
		_tangents[n - 1] = slopes[n - 2]
		for i in range(1, n - 1):
			_tangents[i] = 0.0 if slopes[i - 1] * slopes[i] <= 0.0 else (slopes[i - 1] + slopes[i]) * 0.5
		for i in n - 1:
			if is_zero_approx(slopes[i]):
				_tangents[i] = 0.0
				_tangents[i + 1] = 0.0
				continue
			var a: float = _tangents[i] / slopes[i]
			var b: float = _tangents[i + 1] / slopes[i]
			var h: float = a * a + b * b
			if h > 9.0:
				var k: float = 3.0 / sqrt(h)
				_tangents[i] = k * a * slopes[i]
				_tangents[i + 1] = k * b * slopes[i]

	func at(u: float) -> float:
		var n: int = _us.size()
		var x: float = clampf(u, _us[0], _us[n - 1])
		var i: int = 0
		while i < n - 2 and x > _us[i + 1]:
			i += 1
		var span: float = _us[i + 1] - _us[i]
		var s: float = (x - _us[i]) / span
		var s2: float = s * s
		var s3: float = s2 * s
		var value: float = (2.0 * s3 - 3.0 * s2 + 1.0) * _values[i] + (s3 - 2.0 * s2 + s) * span * _tangents[i] \
				+ (-2.0 * s3 + 3.0 * s2) * _values[i + 1] + (s3 - s2) * span * _tangents[i + 1]
		return maxf(exp(value) - _log_offset, 0.0) if _log_offset >= 0.0 else value


## Come from [param bearing_deg] (clockwise from north, seen from the landing point) while far: the turn
## around the village takes the shuttle from there to its final. Kept between SWEEP_MIN_DEG and
## SWEEP_MAX_DEG, on the side that asks the least: a far way close to the final's still turns SWEEP_MIN_DEG.
func set_far_bearing(bearing_deg: float) -> void:
	var off: float = wrapf(bearing_deg - approach_bearing_deg, -180.0, 180.0)
	var side: float = 1.0 if off >= 0.0 else -1.0
	sweep_deg = side * clampf(absf(off), SWEEP_MIN_DEG, SWEEP_MAX_DEG)


## Altitude above the landing point after [param t] seconds (metres, 0 once landed).
func altitude_at(t: float) -> float:
	return _altitude.at(_part(t))


## Ground still to cover before the landing point after [param t] seconds (metres along the surface).
func ground_left_at(t: float) -> float:
	return _ground_track().at(_part(t))


## Where the shuttle's origin is after [param t] seconds, planet-local.
func position_at(t: float) -> Vector3:
	var u: float = _part(t)
	var arc: float = _ground_track().at(u) / radius
	var from: Vector3 = _heading(landing_dir, approach_bearing_deg + sweep_deg * _sweep_left(u) + _s_turn_deg(u))
	var dir: Vector3 = (landing_dir * cos(arc) + from * sin(arc)).normalized()
	return dir * (_landing_ground() + leg_height_m + _altitude.at(u))


## Speed along the way after [param t] seconds (m/s).
func speed_at(t: float) -> float:
	return _motion(t).length() / (2.0 * VELOCITY_DT_S)


## The shuttle's planet-local transform after [param t] seconds: its nose (-Z) along the way while it is
## far, level near the ground; rolled by ROLL_KEYS and by the bank of its turns.
func pose_at(t: float) -> Transform3D:
	var pos: Vector3 = position_at(t)
	var dir: Vector3 = pos.normalized()
	var motion: Vector3 = _motion(t)
	var altitude: float = altitude_at(t)
	var level: Vector3 = _level_heading(t, dir)
	var pitch: float = 0.0
	if motion.length_squared() > 1e-12:
		var down_way: float = atan2(-motion.dot(dir), maxf(motion.dot(level), 0.0))
		pitch = clampf(down_way, 0.0, deg_to_rad(MAX_PITCH_DEG)) * _nose_down_share(altitude)
	pitch = minf(pitch + deg_to_rad(_nose.at(_part(t))), deg_to_rad(MAX_PITCH_DEG))
	var forward: Vector3 = (level * cos(pitch) - dir * sin(pitch)).normalized()
	var up: Vector3 = (dir * cos(pitch) + level * sin(pitch)).normalized()
	var right: Vector3 = forward.cross(up).normalized()
	var roll: float = deg_to_rad(roll_deg_at(t))
	var rolled_up: Vector3 = up * cos(roll) + right * sin(roll)
	var rolled_right: Vector3 = right * cos(roll) - up * sin(roll)
	return Transform3D(Basis(rolled_right, rolled_up, -forward), pos)


## The roll after [param t] seconds (degrees, + = right side down): the written one and the turn's bank.
func roll_deg_at(t: float) -> float:
	var share: float = smoothstep(BANK_OFF_BELOW_M, BANK_FULL_ABOVE_M, altitude_at(t))
	return _roll.at(_part(t)) - BANK_MAX_DEG * tanh(turn_rate_deg_at(t) / BANK_REF_DEG_S) * share


## How fast the heading turns after [param t] seconds (degrees per second, + = to the left), read over
## BANK_WINDOW_S each side.
func turn_rate_deg_at(t: float) -> float:
	var dir: Vector3 = position_at(t).normalized()
	var before: Vector3 = _flat(_motion(t - BANK_WINDOW_S), dir)
	var after: Vector3 = _flat(_motion(t + BANK_WINDOW_S), dir)
	if before.length_squared() < 1e-6 or after.length_squared() < 1e-6:
		return 0.0
	return rad_to_deg(before.signed_angle_to(after, dir)) / (2.0 * BANK_WINDOW_S)


## The level direction the nose keeps: the way's own, and the final's under HEADING_HELD_BELOW_M.
func _level_heading(t: float, dir: Vector3) -> Vector3:
	var final_heading: Vector3 = _flat(-_heading(landing_dir, approach_bearing_deg), dir).normalized()
	var flat: Vector3 = _flat(_motion(t), dir)
	if flat.length_squared() < 1e-6:
		return final_heading
	var held: float = 1.0 - smoothstep(HEADING_HELD_BELOW_M, HEADING_FREE_ABOVE_M, altitude_at(t))
	var mixed: Vector3 = flat.normalized().lerp(final_heading, held)
	return mixed.normalized() if mixed.length_squared() > 1e-6 else final_heading


## Where the shuttle goes between VELOCITY_DT_S before and after [param t] (a vector, metres).
func _motion(t: float) -> Vector3:
	var at: float = clampf(t, VELOCITY_DT_S, duration_s - VELOCITY_DT_S)
	return position_at(at + VELOCITY_DT_S) - position_at(at - VELOCITY_DT_S)


func _part(t: float) -> float:
	return clampf(t / maxf(duration_s, 0.001), 0.0, 1.0)


## 1 before the turn around the village, 0 after it (a quintic ease: the turn starts and ends without a jolt).
static func _sweep_left(u: float) -> float:
	var x: float = clampf((u - SWEEP_FROM) / (SWEEP_TO - SWEEP_FROM), 0.0, 1.0)
	return 1.0 - x * x * x * (x * (x * 6.0 - 15.0) + 10.0)


## The S turns' offset at that part of the duration (degrees as seen from the landing point), eased in and out.
static func _s_turn_deg(u: float) -> float:
	if u <= STURN_FROM or u >= STURN_TO:
		return 0.0
	var x: float = (u - STURN_FROM) / (STURN_TO - STURN_FROM)
	var edge: float = minf(minf(x, 1.0 - x) * STURN_HALF_WAVES, 1.0)
	return STURN_DEG * edge * edge * (3.0 - 2.0 * edge) * sin(PI * STURN_HALF_WAVES * x)


## The ground left along the time: the far line's at each altitude key before the insertion (it depends on
## the planet's radius, so it is made at the first question), then the written keys.
func _ground_track() -> Track:
	if _ground_left == null:
		var keys: Array = []
		for key: Array in ALTITUDE_KEYS:
			if float(key[0]) < float(GROUND_KEYS[0][0]):
				keys.append([key[0], _far_ground_m(float(key[1]))])
		keys.append_array(GROUND_KEYS)
		_ground_left = Track.new(keys, LOG_OFFSET_M)
	return _ground_left


## Ground left at [param altitude] on the far line, tangent to the low orbit at the insertion point.
func _far_ground_m(altitude: float) -> float:
	return INSERTION_GROUND_M + acos(clampf((radius + INSERTION_ALTITUDE_M) / (radius + altitude), -1.0, 1.0)) * radius


## 1 far out (the nose follows the way down), 0 near the ground (level), in between on a log scale.
static func _nose_down_share(altitude: float) -> float:
	var lo: float = log(NOSE_LEVEL_BELOW_M)
	var hi: float = log(NOSE_DOWN_ABOVE_M)
	return clampf((log(maxf(altitude, 1.0)) - lo) / (hi - lo), 0.0, 1.0)


## The ground's distance from the centre at the landing point (read once).
func _landing_ground() -> float:
	if _landing_radius < 0.0:
		_landing_radius = float(ground.call(landing_dir)) if ground.is_valid() else radius
	return _landing_radius


## [param v] without its part along [param dir].
static func _flat(v: Vector3, dir: Vector3) -> Vector3:
	return v - dir * v.dot(dir)


## The level direction at [param dir] towards [param bearing_deg] (clockwise from the planet's north).
static func _heading(dir: Vector3, bearing_deg: float) -> Vector3:
	var north: Vector3 = Vector3.UP - dir * dir.dot(Vector3.UP)
	if north.length_squared() < 1e-12:
		north = Vector3.FORWARD - dir * dir.dot(Vector3.FORWARD)
	north = north.normalized()
	var east: Vector3 = north.cross(dir)
	var b: float = deg_to_rad(bearing_deg)
	return (north * cos(b) + east * sin(b)).normalized()
