class_name StarMapVoyage
extends RefCounted
## SandBox's journey round its star since its orbit was set going in DyingStar, for the system chart:
## where it started, the stretch of orbit it has covered, how far that is and how many turns.
##
## The orbit is a pure function of absolute time (KeplerOrbit.position_at), so the journey needs nothing
## from the network: every client works out the same figure from the same clock.

## When SandBox's orbit was first set going: 2026-06-13, 20:00 Paris time (18:00 UTC), Unix seconds.
const START_UNIX := 1781373600.0
## The chart's key of the body whose journey is shown (its scene file, scenes/systems/tarsis/).
const BODY_KEY := "tarsis_3"
## Chords summed per turn to measure the distance: 516.9 million km per turn, measured short of the true
## arc by about a ten-millionth (some 50 km a turn).
const SAMPLES_PER_TURN := 4096
## Points of the drawn arc per turn: a smooth curve at system scale, and few enough to rebuild often.
const ARC_POINTS_PER_TURN := 1024
## A turn and a half at most is drawn: past a full turn, the arc is the whole ring anyway.
const ARC_MAX_POINTS := 1536

var _orbit: KeplerOrbit
var _step: float = 0.0
# The distance from START_UNIX to the sample _done, summed chord by chord as time moves on: a frame adds
# the chords it crossed, not the whole journey again.
var _done: int = 0
var _summed: float = 0.0
var _last := Vector3.ZERO


func _init(orbit: KeplerOrbit) -> void:
	_orbit = orbit
	var period: float = orbit.period_seconds() if orbit != null else 0.0
	_step = period / float(SAMPLES_PER_TURN)
	_restart()


## Metres travelled from START_UNIX to Unix time [param t]; 0 before the start.
func travelled_m(t: float) -> float:
	if _orbit == null or _step <= 0.0 or t <= START_UNIX:
		return 0.0
	var due: int = int(floor((t - START_UNIX) / _step))
	if due < _done:
		_restart()  # the clock went back (a debug time offset): measured again from the start
	while _done < due:
		_done += 1
		var p: Vector3 = _orbit.position_at(START_UNIX + float(_done) * _step)
		_summed += p.distance_to(_last)
		_last = p
	return _summed + _orbit.position_at(t).distance_to(_last)


## Turns round the star since the start, at Unix time [param t].
func turns(t: float) -> float:
	var period: float = _orbit.period_seconds() if _orbit != null else 0.0
	return maxf(t - START_UNIX, 0.0) / period if period > 0.0 else 0.0


## Where the body was at the start, in the orbit's frame (metres from the star).
func start_position() -> Vector3:
	return _orbit.position_at(START_UNIX) if _orbit != null else Vector3.ZERO


## The orbit covered from the start to Unix time [param t], in the orbit's frame (metres).
func arc_points(t: float) -> PackedVector3Array:
	var points := PackedVector3Array()
	if _orbit == null or t <= START_UNIX:
		return points
	var n: int = clampi(int(ceil(turns(t) * float(ARC_POINTS_PER_TURN))), 2, ARC_MAX_POINTS)
	var from: float = maxf(START_UNIX, t - _orbit.period_seconds() * float(ARC_MAX_POINTS) / float(ARC_POINTS_PER_TURN))
	for i: int in range(n + 1):
		points.append(_orbit.position_at(lerpf(from, t, float(i) / float(n))))
	return points


## [param value] with two decimals, the decimal mark of [param locale] ("0,99" in French).
static func decimal_text(value: float, locale: String) -> String:
	var text: String = "%.2f" % value
	return text.replace(".", ",") if locale.begins_with("fr") else text


## Whether [param turns] takes the plural in [param locale]: French from two up, English but for one.
static func turns_plural(turns_done: float, locale: String) -> bool:
	if locale.begins_with("fr"):
		return turns_done >= 2.0
	return decimal_text(turns_done, locale) != "1.00"


func _restart() -> void:
	_done = 0
	_summed = 0.0
	_last = start_position()
