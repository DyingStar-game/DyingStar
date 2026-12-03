class_name LdPivot
extends RefCounted
## The PIVOT a level designer works from: the point of a volume its position is read and typed at, that
## stays put when a size or a turn is typed, and that carries the handles (LdGizmo) — its centre, or the
## middle of one of its faces. A setting of the tool, picked in the edit window (LdEditor) and kept from
## one session to the next (LdPrefs); never stored on the volume: each level designer has their own.
## Pure, for the tests.
##
## A pivot is a Vector3i, each axis -1, 0 or +1: where on the volume's box, along its own axes.

const CENTRE := Vector3i(0, 0, 0)
const BOTTOM := Vector3i(0, -1, 0)
## What a level designer starts on: the centre, where a volume's position has always been read. (BOTTOM is
## the one that makes a volume typed taller keep its foot, and its Y its floor's.)
const DEFAULT := CENTRE
## The pivots offered, in the order the edit window shows them: [pivot, its name's key].
const ALL: Array = [
	[CENTRE, "%%LD_PIVOT_CENTRE"], [BOTTOM, "%%LD_PIVOT_BOTTOM"], [Vector3i(0, 1, 0), "%%LD_PIVOT_TOP"],
	[Vector3i(-1, 0, 0), "%%LD_PIVOT_LEFT"], [Vector3i(1, 0, 0), "%%LD_PIVOT_RIGHT"],
	[Vector3i(0, 0, -1), "%%LD_PIVOT_FRONT"], [Vector3i(0, 0, 1), "%%LD_PIVOT_BACK"],
]


## A pivot from anything kept in a file: one of ALL, or DEFAULT.
static func valid(value: Variant) -> Vector3i:
	if value is Vector3i:
		for spec: Array in ALL:
			if spec[0] == value:
				return value
	return DEFAULT


## The localisation key of [param pivot]'s name.
static func name_key(pivot: Vector3i) -> String:
	for spec: Array in ALL:
		if spec[0] == pivot:
			return spec[1]
	return ALL[0][1]


## Where [param pivot] is on [param box], in the box's own frame.
static func in_box(box: AABB, pivot: Vector3i) -> Vector3:
	return box.get_center() + Vector3(pivot) * box.size * 0.5


## Where [param pivot] is for a volume filling [param box] (its own frame) placed by [param frame].
static func point(frame: Transform3D, box: AABB, pivot: Vector3i) -> Vector3:
	return frame * in_box(box, pivot)


## The origin a volume turned by [param basis] and filling [param box] must have for its [param pivot] to
## be at [param at]: what holds the pivot still while the size or the turn changes.
static func origin_for(at: Vector3, basis: Basis, box: AABB, pivot: Vector3i) -> Vector3:
	return at - basis * in_box(box, pivot)
