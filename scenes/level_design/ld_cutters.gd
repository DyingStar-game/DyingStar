class_name LdCutters
extends RefCounted
## Which percements cut which volumes. Pure, for the tests. A cutter cuts the solid volumes OF ITS PLAN
## whose bounding box its own meets — never another plan's: a colleague's door must not open a hole in
## your wall. A solid takes at most MAX_PER_SOLID cutters (the nearest first), so a careless pile of
## cutters cannot make one CSG cost seconds.

const MAX_PER_SOLID := 16


## The box a volume whose own box is [param box] (LdVolume.bounds), at [param position] turned by
## [param turn] (a yaw in degrees, or a whole Basis), covers in its plan's frame.
static func plan_aabb(position: Vector3, turn: Variant, box: AABB) -> AABB:
	var b: Basis = turn if turn is Basis else Basis(Vector3.UP, deg_to_rad(float(turn)))
	return Transform3D(b, position) * box


## For each solid, the cutters that cut it: {solid id: [cutter id, ...]}, nearest first. [param volumes]
## is a list of {id, aabb, cut} (one plan's).
static func affected(volumes: Array) -> Dictionary:
	var solids: Array = volumes.filter(func(v: Dictionary) -> bool: return not v["cut"])
	var cutters: Array = volumes.filter(func(v: Dictionary) -> bool: return v["cut"])
	var out := {}
	for solid in solids:
		var box: AABB = solid["aabb"]
		var hits: Array = cutters.filter(func(c: Dictionary) -> bool: return box.intersects(c["aabb"]))
		if hits.is_empty():
			continue
		var centre: Vector3 = box.get_center()
		hits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return centre.distance_squared_to((a["aabb"] as AABB).get_center()) \
					< centre.distance_squared_to((b["aabb"] as AABB).get_center()))
		out[solid["id"]] = hits.slice(0, MAX_PER_SOLID).map(func(c: Dictionary) -> Variant: return c["id"])
	return out
