class_name CrowdScene
extends RefCounted

## Where the drawn citizens of a village are now, as everyone is to see them: the plan of each (CrowdPlan), a step aside
## for the players they would walk into (CrowdAvoid), and a step apart from each other (CrowdSeparation). The clients draw
## this and the server places the bodies of the citizens near a player on it, so they are the same citizens at the same
## places. Pure.

## A citizen that moved less than this since the last look has no heading (m).
const STILL_M := 0.03
## A citizen who moved farther than this between two looks (m) did not walk it (a new hour, a reset): shown there at once.
const JUMP_M := 4.0


## The bounds of a village's crowd for the renderer: a flat box of [param reach_m] around the village's centre. Its
## instances move every look and the renderer's own bounds may lag a frame behind (nothing drawn until they catch up).
static func bounds(reach_m: float) -> AABB:
	return AABB(Vector3(-reach_m, -50.0, -reach_m), Vector3(2.0 * reach_m, 150.0, 2.0 * reach_m))


## `{ pos: PackedVector3Array, hidden: PackedByteArray, activity: PackedInt32Array, dir: PackedVector3Array }` (dir: where
## each one is heading, flat and unit, zero when still or on the first call) for the citizens 0..snapshot.drawn()-1,
## in the village's frame ([param players_local]: the players' positions in it). [param prev]: the `pos` of the last call
## (empty the first time), from which each one's heading comes. [param held]: the citizens lent to a talking NPC
## (CrowdBorrows): they are not drawn (nor given a body), their place is the NPC's.
static func positions(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, hour: float, players_local: Array,
		prev: PackedVector3Array, held: PackedInt32Array = PackedInt32Array()) -> Dictionary:
	var n := snapshot.drawn() if not places.is_empty() else 0
	var pos := PackedVector3Array()
	var dir := PackedVector3Array()
	var hidden := PackedByteArray()
	var activity := PackedInt32Array()
	pos.resize(n)
	dir.resize(n)
	hidden.resize(n)
	activity.resize(n)
	for c in n:
		var plan := snapshot.plan(c, hour, places, routes)
		var at: Vector3 = plan["pos"]
		if not bool(plan["hidden"]):
			at += CrowdAvoid.offset(at, players_local)
		pos[c] = at
		hidden[c] = 1 if bool(plan["hidden"]) else 0
		activity[c] = int(plan["activity"])
		if prev.size() == n:
			var moved := Vector3(at.x - prev[c].x, 0.0, at.z - prev[c].z)
			dir[c] = moved.normalized() if moved.length() > STILL_M else Vector3.ZERO
	for c in held:
		if c >= 0 and c < n:
			hidden[c] = 1
	var eased := CrowdSeparation.offsets(pos, dir, hidden)
	for c in n:
		pos[c] += eased[c]
	return { "pos": pos, "hidden": hidden, "activity": activity, "dir": dir }
