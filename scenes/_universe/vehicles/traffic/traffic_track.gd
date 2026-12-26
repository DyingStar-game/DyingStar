class_name TrafficTrack
extends RefCounted

## The line a truck's rear axle follows on the ground: straights joined by arcs of circles, so that its heading (the line's
## own direction) never jumps. From the corners it is given, with sums, products, quotients and square roots only: the same
## bits on every machine (the engine's trigonometry does not promise that). Pure, read by any thread.

## A straight has a point at least this often (m), and an arc one every so much turn (the share of a full step, below).
const STEP_M := 1.0
const ARC_STEP_M := 0.2
## Two corners closer than this (m) are one.
const SAME_M := 0.01
## Turning less than this (sine) is going straight.
const STRAIGHT := 1e-6

var points := PackedVector2Array()
## The unit direction at each point, and the turn there (1/m, positive to the right).
var ways := PackedVector2Array()
var turns := PackedFloat64Array()
## Metres from the start at each point.
var cum := PackedFloat64Array()
var closed := false
## The tightest arc of the track (m), INF without any.
var tightest_m := INF


## The track through [param corners] (x, z), each rounded to [param radius_m] or as near to it as its straights allow.
static func through(corners: PackedVector2Array, radius_m: float, is_closed: bool) -> TrafficTrack:
	var out := TrafficTrack.new()
	out.closed = is_closed
	var kept := _distinct(corners, is_closed)
	var n := kept.size()
	if n < 2 or (is_closed and n < 3):
		return out
	var cuts := _cuts(kept, radius_m, is_closed)
	var first := 0 if is_closed else 1
	var start := kept[0]
	if is_closed:
		# From the middle of the straight before the first corner.
		start = _toward(kept[n - 1], kept[0], cuts[n - 1]).lerp(_toward(kept[0], kept[n - 1], cuts[0]), 0.5)
	var at := start
	for i in range(first, n if is_closed else n - 1):
		var before := kept[(i - 1 + n) % n]
		var after := kept[(i + 1) % n]
		out._straight(at, _toward(kept[i], before, cuts[i]))
		at = out._arc(before, kept[i], after, cuts[i])
	out._straight(at, start if is_closed else kept[n - 1])
	return out


func length() -> float:
	return cum[-1] if not cum.is_empty() else 0.0


## `[where, way, turn]` at [param s] metres from the start (round again past the end of a closed one).
func at(s: float) -> Array:
	var along := fposmod(s, length()) if closed else clampf(s, 0.0, length())
	var k := clampi(cum.bsearch(along, false), 1, cum.size() - 1)
	var span := cum[k] - cum[k - 1]
	var t := (along - cum[k - 1]) / span if span > 0.0 else 0.0
	return [points[k - 1].lerp(points[k], t), ways[k - 1].lerp(ways[k], t).normalized(), turns[k - 1] if t < 0.5 else turns[k]]


## Whether [param truck] on this track touches nothing of [param walls], [param margin] (m) kept all around it.
func is_clear(walls: TrafficWalls, truck: BackgroundTruck, margin: float) -> bool:
	return first_touch(walls, truck, margin) == Vector2.INF


## Where it first would, or Vector2.INF. Its body turns about its rear axle: the nose sweeps out of the line.
func first_touch(walls: TrafficWalls, truck: BackgroundTruck, margin: float) -> Vector2:
	var back := -(truck.box.end.z - truck.rear_axle_z) - margin
	var front := truck.rear_axle_z - truck.box.position.z + margin
	for i in points.size():
		if not walls.is_clear(points[i], ways[i], back, front, truck.box.size.x * 0.5 + margin):
			return points[i]
	return Vector2.INF


static func _distinct(corners: PackedVector2Array, is_closed: bool) -> PackedVector2Array:
	var out := PackedVector2Array()
	for c in corners:
		if out.is_empty() or out[-1].distance_to(c) > SAME_M:
			out.append(c)
	if is_closed and out.size() > 1 and out[0].distance_to(out[-1]) <= SAME_M:
		out.remove_at(out.size() - 1)
	return out


static func _toward(from: Vector2, to: Vector2, by: float) -> Vector2:
	return from + (to - from).normalized() * by


## The tangent of half the turn at [param b]: how far from the corner an arc of radius 1 starts.
static func _half_tangent(a: Vector2, b: Vector2, c: Vector2) -> float:
	var u := (b - a).normalized()
	var w := (c - b).normalized()
	var cross := absf(u.cross(w))
	return cross / maxf(1.0 + u.dot(w), 1e-9) if cross > STRAIGHT else 0.0


## How much of its straights each corner's arc takes (m): what the radius asks, less where two arcs share a short straight.
static func _cuts(kept: PackedVector2Array, radius_m: float, is_closed: bool) -> PackedFloat64Array:
	var n := kept.size()
	var asked := PackedFloat64Array()
	for i in n:
		var inner := is_closed or (i > 0 and i < n - 1)
		asked.append(_half_tangent(kept[(i - 1 + n) % n], kept[i], kept[(i + 1) % n]) * radius_m if inner else 0.0)
	var out := asked.duplicate()
	for i in (n if is_closed else n - 1):
		var j := (i + 1) % n
		var room := kept[i].distance_to(kept[j])
		var want := asked[i] + asked[j]
		if want > room:
			out[i] = minf(out[i], asked[i] * room / want)
			out[j] = minf(out[j], asked[j] * room / want)
	return out


func _add(p: Vector2, way: Vector2, turn: float) -> void:
	cum.append(cum[-1] + points[-1].distance_to(p) if not points.is_empty() else 0.0)
	points.append(p)
	ways.append(way)
	turns.append(turn)


func _straight(a: Vector2, b: Vector2) -> void:
	var span := a.distance_to(b)
	if span < 1e-6:
		return
	var way := (b - a) / span
	var steps := maxi(ceili(span / STEP_M), 1)
	for i in range(0 if points.is_empty() else 1, steps + 1):
		_add(a.lerp(b, float(i) / steps), way, 0.0)


## The arc that leaves the straight to [param b] [param cut] before it and joins the next one as far after. Returns its end.
## A circle's arc is exactly a weighted parabola through the corner, the weight being the cosine of half the turn.
func _arc(a: Vector2, b: Vector2, c: Vector2, cut: float) -> Vector2:
	var tangent := _half_tangent(a, b, c)
	if tangent == 0.0 or cut <= 0.0:
		return b
	var u := (b - a).normalized()
	var w := (c - b).normalized()
	var radius := cut / tangent
	tightest_m = minf(tightest_m, radius)
	var side := signf(u.cross(w))
	var from := b - u * cut
	var to := b + w * cut
	var centre := from + Vector2(-u.y, u.x) * side * radius
	var weight := sqrt((1.0 + u.dot(w)) * 0.5)
	var steps := maxi(ceili(from.distance_to(to) / ARC_STEP_M), 2)
	for i in range(0 if points.is_empty() else 1, steps + 1):
		var t := float(i) / steps
		var k0 := (1.0 - t) * (1.0 - t)
		var k1 := 2.0 * t * (1.0 - t) * weight
		var k2 := t * t
		var p := (from * k0 + b * k1 + to * k2) / (k0 + k1 + k2)
		var out := (p - centre).normalized() * -side
		_add(p, Vector2(-out.y, out.x) * -1.0, side / radius)
	return to
