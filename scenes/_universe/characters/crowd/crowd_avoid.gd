class_name CrowdAvoid
extends RefCounted

## A citizen steps aside for the players they would walk into. Pure: the same positions give the same step, so the server
## (which places the citizen's body) and a client (which draws them) agree as far as they agree on where the players are.
##
## The step is the gentlest that works: from [constant REACH_M] away a player is felt, and the nearer, the more the
## citizen is pushed straight away from them, so that however close the plan takes them they end no nearer than
## [constant GAP_M] to the player's centre (a body's width and a half, with room to pass). Sums and products only.

## A player this near (m, on the ground) makes a citizen step aside.
const REACH_M := 1.6
## The nearest a citizen ends up to a player's centre (m), even when the plan walks them right through it.
const GAP_M := 0.9
## A player this far above or below (m) is on another floor: not felt.
const FLOOR_M := 2.5
## The most a citizen is moved (m), whatever the number of players around.
const MAX_STEP_M := 1.4


## The step (in [param pos]'s frame, along the ground) a citizen at [param pos] takes for [param players] (positions in
## that same frame; y up).
static func offset(pos: Vector3, players: Array) -> Vector3:
	var out := Vector3.ZERO
	var k := GAP_M / REACH_M
	for p: Vector3 in players:
		if absf(p.y - pos.y) > FLOOR_M:
			continue
		var away := Vector3(pos.x - p.x, 0.0, pos.z - p.z)
		var d := away.length()
		if d >= REACH_M:
			continue
		# Right on the player: any way is as good, but the same way for everyone.
		var dir := away / d if d > 0.0001 else Vector3(1.0, 0.0, 0.0)
		out += dir * ((REACH_M - d) * k)
	return out.limit_length(MAX_STEP_M)
