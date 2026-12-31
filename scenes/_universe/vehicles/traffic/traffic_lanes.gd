class_name TrafficLanes
extends RefCounted

## Where trucks drive in a village: its layout's roads (never its paths), kept to the right, one line a direction where the
## road is wide enough for two trucks, the middle of it where it is not. And the loops they make, since a truck does not turn
## round on the spot: a road that leaves another one and comes back to it (the crushers' by the avenue). Pure: the same roads
## give the same lanes on every machine.

## The road types trucks take: paths and trails are the walkers'.
const DRIVEN: PackedStringArray = ["highway", "road"]
## Room for one truck in its lane (m): a road at least twice as wide has two.
const LANE_M := 2.8
## The middle of a lane is at most this far from the road's (m).
const ASIDE_MOST_M := 3.0
## The turns' radius (m): what a corner is rounded to when there is room, and the least a truck can do (its front wheels
## at 30 degrees, 2.3 m ahead of the rear ones, is 4.0 m) with a margin.
const RADIUS_M := 7.0
const RADIUS_LEAST_M := 4.6
## Points of a road within this of the line between their neighbours (m) are not corners.
const LEVEL_M := 0.06
## Room kept between a truck and what stands along the road (m).
const MARGIN_M := 0.3
## A road's end this close to another road's line (m) is on it.
const JOIN_M := 1.0


## Whether two trucks can meet on a road [param width] wide.
static func is_two_way(width: float) -> bool:
	return width >= 2.0 * LANE_M


## How far right of the road's middle a truck drives (m).
static func aside(width: float) -> float:
	return minf(width * 0.25, ASIDE_MOST_M) if is_two_way(width) else 0.0


## Every lane of [param roads] (LayoutRoads.of): `{ "road": int, "forward": bool, "two_way": bool, "track": TrafficTrack }`,
## in the roads' order, the way they are drawn first.
static func lanes(roads: Array) -> Array:
	var out: Array = []
	for i in roads.size():
		if not DRIVEN.has(roads[i]["road_type"]):
			continue
		var width := float(roads[i]["width"])
		var middle: PackedVector2Array = roads[i]["points"]
		for forward: bool in [true, false]:
			var line := middle if forward else _reversed(middle)
			out.append({ "road": i, "forward": forward, "two_way": is_two_way(width),
					"track": TrafficTrack.through(beside(corners_of(line), aside(width)), RADIUS_M, false) })
	return out


## The loops of [param roads]: `{ "branch": int, "main": int, "forward": bool, "track": TrafficTrack }`: along the road
## `branch` (the way it is drawn, or the other), then back to its start along `main`, which both its ends are on.
static func loops(roads: Array) -> Array:
	var out: Array = []
	for b in roads.size():
		if not DRIVEN.has(roads[b]["road_type"]):
			continue
		var line: PackedVector2Array = roads[b]["points"]
		for m in roads.size():
			if m == b or not DRIVEN.has(roads[m]["road_type"]):
				continue
			var main: PackedVector2Array = roads[m]["points"]
			if LayoutRoads.distance_to_line(line[0], main) > JOIN_M or LayoutRoads.distance_to_line(line[-1], main) > JOIN_M:
				continue
			for forward: bool in [true, false]:
				var there := line if forward else _reversed(line)
				out.append({ "branch": b, "main": m, "forward": forward, "track": _loop(there, float(roads[b]["width"]),
						between(main, there[-1], there[0]), float(roads[m]["width"])) })
	return out


## Whether a truck can drive [param track]: its turns wide enough, and nothing of [param walls] in its way.
static func is_drivable(track: TrafficTrack, walls: TrafficWalls, truck: BackgroundTruck) -> bool:
	return track.points.size() > 1 and track.tightest_m >= RADIUS_LEAST_M and track.is_clear(walls, truck, MARGIN_M)


static func _loop(there: PackedVector2Array, there_width: float, back: PackedVector2Array, back_width: float) -> TrafficTrack:
	var a := beside(corners_of(there), aside(there_width))
	var b := beside(corners_of(back), aside(back_width))
	var first := _meet(a[-2], a[-1], b[0], b[1])
	var last := _meet(b[-2], b[-1], a[0], a[1])
	a[-1] = first
	b[0] = first
	b[-1] = last
	a[0] = last
	a.append_array(b)
	return TrafficTrack.through(a, RADIUS_M, true)


## Where the line through [param a], [param b] meets the one through [param c], [param d]; halfway from b to c when they
## go the same way.
static func _meet(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> Vector2:
	var u := (b - a).normalized()
	var w := (d - c).normalized()
	var cross := u.cross(w)
	if absf(cross) < 0.05:
		return b.lerp(c, 0.5)
	return a + u * ((c - a).cross(w) / cross)


## The points of [param line] where it turns, its ends included (Douglas-Peucker, LEVEL_M).
static func corners_of(line: PackedVector2Array) -> PackedVector2Array:
	var keep := PackedByteArray()
	keep.resize(line.size())
	keep[0] = 1
	keep[-1] = 1
	var spans: Array[Vector2i] = [Vector2i(0, line.size() - 1)]
	while not spans.is_empty():
		var span: Vector2i = spans.pop_back()
		var far := LEVEL_M
		var at := -1
		for i in range(span.x + 1, span.y):
			var d := line[i].distance_to(Geometry2D.get_closest_point_to_segment(line[i], line[span.x], line[span.y]))
			if d > far:
				far = d
				at = i
		if at >= 0:
			keep[at] = 1
			spans.append(Vector2i(span.x, at))
			spans.append(Vector2i(at, span.y))
	var out := PackedVector2Array()
	for i in line.size():
		if keep[i] == 1:
			out.append(line[i])
	return out


## [param line] moved [param by] metres to the right of the way it goes (x east, z south: a village seen from above).
static func beside(line: PackedVector2Array, by: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in line.size():
		var u := (line[i] - line[maxi(i - 1, 0)]).normalized() if i > 0 else (line[1] - line[0]).normalized()
		var w := (line[mini(i + 1, line.size() - 1)] - line[i]).normalized() if i < line.size() - 1 else u
		var right := Vector2(-u.y, u.x) + Vector2(-w.y, w.x)
		# Along the bisector, longer by the turn, so that both straights stay at the same distance.
		out.append(line[i] + right * (2.0 * by / maxf(right.length_squared(), 0.2)))
	return out


## The part of [param line] from its point nearest to [param a] to the one nearest to [param b], in that order.
static func between(line: PackedVector2Array, a: Vector2, b: Vector2) -> PackedVector2Array:
	var from := _along(line, a)
	var to := _along(line, b)
	if from > to:
		return _reversed(between(line, b, a))
	var out := PackedVector2Array()
	var along := 0.0
	for i in line.size() - 1:
		var span := line[i].distance_to(line[i + 1])
		if span > 0.0:
			if from >= along and from <= along + span and out.is_empty():
				out.append(line[i].lerp(line[i + 1], (from - along) / span))
			if to >= along and to <= along + span:
				out.append(line[i].lerp(line[i + 1], (to - along) / span))
				return out
			if not out.is_empty():
				out.append(line[i + 1])
		along += span
	return out


static func _along(line: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	var out := 0.0
	var along := 0.0
	for i in line.size() - 1:
		var q := Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])
		if p.distance_to(q) < best:
			best = p.distance_to(q)
			out = along + line[i].distance_to(q)
		along += line[i].distance_to(line[i + 1])
	return out


static func _reversed(line: PackedVector2Array) -> PackedVector2Array:
	var out := line.duplicate()
	out.reverse()
	return out
