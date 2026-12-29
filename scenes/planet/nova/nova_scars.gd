extends RefCounted
## What a crash does to the scatter (forest first): the scar a wreck leaves, and nothing else.
##
## Every machine lays the same plants (NovaScatter), so a crash is told by its WAY alone: points on the ground, how high the
## wreck's belly was over each, when it passed there, how wide it is. Which plants fall, where their trunk breaks, which way they
## go down and how they lie is worked out from that and from the plant's own place -- on the graphics card for what is drawn
## (foliage_cull.glsl, fell), here for the colliders (felled). A crash of three hundred trees is about a kilobyte (to_data), and a
## player who arrives later sees it as it lies, without playing it again: only its age counts.
## A scar stays for good, or its plants grow again (keep_s, regrow_s).
##
## Scar: {id, body, number (0..6.28, its own shape), half_m, keep_s, regrow_s, start (the clock's s), points (PackedVector3Array, the
## planet's frame, on the ground), belly (m over the ground, a point each), at (s since the start, a point each), burn (0, or the
## grass fire it starts, crash_fire.gdshaderinc), burn_from (m along)}.
## Loaded by path (no class_name).

## Most segments sent to the graphics card at once.
const MAX_SEGMENTS := 128
## Under this height (m) of its belly over the ground, the wreck leaves no trunk to bump into.
const TRUNK_M := 3.0

## The scars' clock (s): it runs with the game's time (the server's, once crashes come from it).
static var clock := 0.0
## Counts the changes, for who keeps something worked out from the scars.
static var version := 0

static var _scars: Array[Dictionary] = []
static var _next := 1
static var _mutex := Mutex.new()


## Adds [param scar] (see above; "id", "number" and "start" are given when it has none). Returns its id.
static func add(scar: Dictionary) -> int:
	var s := scar.duplicate()
	_mutex.lock()
	s["id"] = int(s.get("id", _next))
	_next = maxi(_next, int(s.id)) + 1
	s["number"] = float(s.get("number", fmod(float(s.id) * 2.399963, TAU)))
	s["start"] = float(s.get("start", clock))
	s["half_m"] = float(s.get("half_m", 6.0))
	s["keep_s"] = float(s.get("keep_s", 0.0))
	s["regrow_s"] = float(s.get("regrow_s", 60.0))
	s["burn"] = float(s.get("burn", 0.0))
	s["burn_from"] = float(s.get("burn_from", 0.0))
	var points: PackedVector3Array = s.points
	var along := PackedFloat32Array([0.0])
	var middle := Vector3.ZERO
	for i in points.size():
		middle += points[i] / points.size()
		if i > 0:
			along.append(along[i - 1] + points[i].distance_to(points[i - 1]))
	var reach := 0.0
	for p in points:
		reach = maxf(reach, p.distance_to(middle))
	s["along"] = s.get("along", along)  # measured flat, when it is told
	s["middle"] = middle
	s["reach"] = reach + maxf(s.half_m + 6.0, s.burn)
	_scars.append(s)
	version += 1
	_mutex.unlock()
	return int(s.id)


static func remove(id: int) -> void:
	_mutex.lock()
	_scars = _scars.filter(func(s: Dictionary) -> bool: return int(s.id) != id)
	version += 1
	_mutex.unlock()


static func clear() -> void:
	_mutex.lock()
	_scars = []
	version += 1
	_mutex.unlock()


## The scars of [param body] that come within [param reach] (m) of [param at] (the planet's frame), nearest first.
static func near(body: String, at: Vector3, reach: float) -> Array[Dictionary]:
	_mutex.lock()
	var out: Array[Dictionary] = _scars.filter(func(s: Dictionary) -> bool:
		return (body == "" or str(s.get("body", "")) == body) and (s.middle as Vector3).distance_to(at) < reach + float(s.reach))
	_mutex.unlock()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a.middle as Vector3).distance_squared_to(at) < (b.middle as Vector3).distance_squared_to(at))
	return out


## How much of its half width a scar has there (foliage_cull.glsl, scar_edge: the same).
static func edge(along: float, side: float, number: float) -> float:
	return 0.84 + 0.10 * sin(along * 0.21 + number) + 0.08 * sin(along * 0.53 + number * 1.7 + side * 2.0)


## Where [param at] (the planet's frame) lies on [param scar]: {off (m from its middle line), side (-1, 1), along (m), belly (m),
## age (s since the wreck passed, under 0: not yet)}.
static func place(scar: Dictionary, at: Vector3) -> Dictionary:
	var points: PackedVector3Array = scar.points
	var up := at.normalized()
	var best := {"off": INF}
	for i in points.size() - 1:
		var ab := (points[i + 1] - points[i]).slide(up)
		var ap := (at - points[i]).slide(up)
		var t := clampf(ap.dot(ab) / maxf(ab.length_squared(), 1e-3), 0.0, 1.0)
		var off := ap.distance_to(ab * t)
		if off < float(best.off):
			best = {"off": off, "side": signf((ap - ab * t).dot(ab.cross(up))), "along": lerpf(scar.along[i], scar.along[i + 1], t),
					"belly": lerpf(scar.belly[i], scar.belly[i + 1], t), "age": clock - float(scar.start) - lerpf(scar.at[i], scar.at[i + 1], t)}
	return best


## Whether the trunk that stood at [param at] on [param body] is down: no collider for it any more, from the crash's first
## moment (the wreck and what it throws do not stumble on what they are about to break). Any thread.
static func felled(scars: Array[Dictionary], at: Vector3) -> bool:
	for s in scars:
		if (s.middle as Vector3).distance_to(at) > float(s.reach):
			continue
		var p := place(s, at)
		if float(p.off) <= float(s.half_m) * edge(float(p.along), float(p.side), float(s.number)) and float(p.belly) < TRUNK_M \
				and (float(s.keep_s) <= 0.0 or float(p.age) < float(s.keep_s)):
			return true
	return false


## The segments of the scars near [param at], for the graphics card (foliage_cull.glsl, Seg: 20 floats each), counted from
## [param anchor]; the wreck's place is told by how long ago it passed.
static func segments(scars: Array[Dictionary], anchor: Vector3) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for s in scars:
		var points: PackedVector3Array = s.points
		var since := clock - float(s.start)
		for i in points.size() - 1:
			if out.size() >= MAX_SEGMENTS * 20:
				return out
			var a := Vector3(points[i] - anchor)
			var b := Vector3(points[i + 1] - anchor)
			var up := points[i].normalized()
			out.append_array([a.x, a.y, a.z, s.along[i], b.x, b.y, b.z, s.along[i + 1], up.x, up.y, up.z, s.half_m,
					since - s.at[i], since - s.at[i + 1], s.belly[i], s.belly[i + 1], s.number, s.keep_s, s.regrow_s,
					s.burn if s.along[i] >= s.burn_from - 0.1 else 0.0])
	return out


## [param scar] as it is sent and kept: the points in centimetres from the first one.
static func to_data(scar: Dictionary) -> Dictionary:
	var points: PackedVector3Array = scar.points
	var first := points[0].round()
	var way: Array[int] = []
	for i in points.size():
		var d := (points[i] - first) * 100.0
		way.append_array([roundi(d.x), roundi(d.y), roundi(d.z), roundi(scar.belly[i] * 10.0), roundi(scar.at[i] * 1000.0)])
	return {"id": scar.id, "body": scar.get("body", ""), "from": [first.x, first.y, first.z], "way": way, "half_m": scar.half_m,
			"start": scar.start, "keep_s": scar.keep_s, "regrow_s": scar.regrow_s, "number": snappedf(scar.number, 0.0001),
			"burn": snappedf(scar.burn, 0.001), "burn_from": snappedf(scar.burn_from, 0.01)}


static func from_data(data: Dictionary) -> Dictionary:
	var first := Vector3(data.from[0], data.from[1], data.from[2])
	var out := data.duplicate()
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	var way: Array = data.way
	for i in range(0, way.size() - 4, 5):
		points.append(first + Vector3(way[i], way[i + 1], way[i + 2]) / 100.0)
		belly.append(float(way[i + 3]) / 10.0)
		at.append(float(way[i + 4]) / 1000.0)
	out.erase("from")
	out.erase("way")
	out.merge({"points": points, "belly": belly, "at": at}, true)
	return out
