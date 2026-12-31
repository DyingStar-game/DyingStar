extends RefCounted

## CLIENT: what ARES's guards do to those they come across: a guard who has stopped checks the badge of whoever stands by them,
## orders the player to move on, and home once the curfew has rung. It moves nobody (the plan of the crowd places everyone, the
## same on every machine): who faces whom, a gesture, words. Used by path (no class_name).

## Where they work (CrowdStatus.staff_of).
const SCENES: Array[String] = ["guard_post", "security_fire_station"]
## A guard speaks to the player, and to a citizen, this near (m).
const PLAYER_M := 4.0
const CITIZEN_M := 3.5
## At most this many of them at once, the nearest to the player: a street, not a chorus.
const CHECKS := 3
## The curfew is over at this hour.
const CURFEW_TO_H := 5.0
## Whom a guard deals with, when it is the player.
const PLAYER := -1
const CHECK := ["%%GUARD_CHECK_1", "%%GUARD_CHECK_2", "%%GUARD_CHECK_3"]
const ANSWER := ["%%GUARD_ANSWER_1", "%%GUARD_ANSWER_2", "%%GUARD_ANSWER_3"]
const MOVE_ON := ["%%GUARD_MOVE_ON_1", "%%GUARD_MOVE_ON_2"]
const CURFEW := ["%%GUARD_CURFEW_1", "%%GUARD_CURFEW_2"]


## The guards among the first [param count] citizens: citizen -> true. Pure.
static func of(village_seed: int, count: int, places: Array) -> Dictionary:
	var out := {}
	for scenes in SCENES:
		for c in CrowdStatus.staff_of(village_seed, count, places, scenes):
			out[c] = true
	return out


## Whom each guard deals with: guard -> a citizen (one who stands still does), or PLAYER (on their way too). [param near]: [_, citizen] of
## those close by, the
## nearest first; [param player]: their feet, INF for nobody. Nobody deals with two at once. Pure.
static func checks(guards: Dictionary, near: Array, pos: PackedVector3Array, walks: PackedByteArray, player: Vector3) -> Dictionary:
	var out := {}
	var taken := {}
	for entry: Array in near:
		var g: int = entry[1]
		if out.size() >= CHECKS:
			break
		if not guards.has(g):
			continue
		if not taken.has(PLAYER) and pos[g].distance_to(player) <= PLAYER_M:
			out[g] = PLAYER
			taken[PLAYER] = true
			continue
		if walks[g] != 0:
			continue
		var least := CITIZEN_M
		var whom := g
		for other: Array in near:
			var c: int = other[1]
			var d := pos[g].distance_to(pos[c])
			if d < least and not guards.has(c) and not taken.has(c) and walks[c] == 0:
				least = d
				whom = c
		if whom != g:
			out[g] = whom
			taken[whom] = true
	return out


## Whether the curfew of [param curfew_hour] (0: none) holds at [param hour]. Pure.
static func is_curfew(hour: float, curfew_hour: float) -> bool:
	return curfew_hour > 0.0 and (hour >= curfew_hour or hour < CURFEW_TO_H)


## Those who deal with each other turn to each other ([param yaw], as VillageCrowd._headings writes it), the guard with the
## gesture of whoever gives orders; those on their way ([param walks]) go on. [param player]: their feet.
static func face(dealing: Dictionary, pos: PackedVector3Array, yaw: PackedFloat32Array, activity: PackedInt32Array, walks: PackedByteArray,
		player: Vector3) -> void:
	for g: int in dealing:
		if walks[g] != 0:
			continue
		var whom: int = dealing[g]
		var to: Vector3 = (player if whom == PLAYER else pos[whom]) - pos[g]
		yaw[g] = atan2(to.x, to.z)
		activity[g] = CrowdPlan.Activity.URGING
		if whom != PLAYER:
			yaw[whom] = atan2(-to.x, -to.z)
