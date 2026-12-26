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


## Out of the way of a vehicle: this much farther than its side (m), a body and a margin; and felt this many times as far
## from its middle, so that those ahead spread instead of lining up along it.
const CAR_SIDE_M := 0.7
const CAR_FELT := 2.2
## They start to move this long (s) before it is on them, and within CAR_AHEAD_M of one that stands.
const CAR_AHEAD_S := 2.5
const CAR_AHEAD_M := 1.5
## The place it takes up reaches this far ahead (s of its way): the crowd is worked out a few times a second and shown a
## moment later, and the vehicle has moved on by then.
const CAR_LEAD_S := 0.7
## A vehicle this far above or below (m) is not on their street.
const CAR_FLOOR_M := 4.0


## A vehicle as the crowd sees it: [param frame], its frame in the village's (nose to -Z); [param box], what it takes up in
## its own; [param velocity], in the village's (m/s). [where, nose's way, half its width with the margin, how far it is felt ahead,
## and behind, its front, its back].
static func car(frame: Transform3D, box: AABB, velocity: Vector3) -> Array:
	var way := Vector3(-frame.basis.z.x, 0.0, -frame.basis.z.z).normalized()
	var middle := frame * Vector3(box.get_center().x, 0.0, 0.0)
	var pace := velocity.dot(way)
	var front := -box.position.z + 0.3 + maxf(pace, 0.0) * CAR_LEAD_S
	var back := box.end.z + 0.3 + maxf(-pace, 0.0) * CAR_LEAD_S
	return [middle, way, box.size.x * 0.5 + CAR_SIDE_M, front + CAR_AHEAD_M + maxf(pace, 0.0) * CAR_AHEAD_S,
			back + CAR_AHEAD_M + maxf(-pace, 0.0) * CAR_AHEAD_S, front, back]


## The step a citizen at [param pos] takes aside for the vehicles [param cars] ([method car], same frame as pos).
static func cars_offset(pos: Vector3, cars: Array) -> Vector3:
	var out := Vector3.ZERO
	for c: Array in cars:
		var way: Vector3 = c[1]
		var from: Vector3 = pos - (c[0] as Vector3)
		var along := from.dot(way)
		if along > c[3] or along < -c[4] or absf(from.y) > CAR_FLOOR_M:
			continue
		var right := Vector3(-way.z, 0.0, way.x)
		var aside := from.dot(right)
		var side: float = c[2]
		if absf(aside) >= side * CAR_FELT:
			continue
		var near := 1.0
		if along > c[5]:
			near = (c[3] - along) / (c[3] - c[5])
		elif along < -c[6]:
			near = (c[4] + along) / (c[4] - c[6])
		out += right * ((1.0 if aside >= 0.0 else -1.0) * (side - absf(aside) / CAR_FELT) * near)
	return out


## What it takes to get a citizen at [param pos] out of the vehicles themselves, once everyone has stepped apart.
static func out_of_cars(pos: Vector3, cars: Array) -> Vector3:
	var out := Vector3.ZERO
	for c: Array in cars:
		var way: Vector3 = c[1]
		var from: Vector3 = pos - (c[0] as Vector3)
		var along := from.dot(way)
		var right := Vector3(-way.z, 0.0, way.x)
		var aside := from.dot(right)
		var side: float = c[2] - 0.35
		if along < c[5] and along > -c[6] and absf(aside) < side and absf(from.y) <= CAR_FLOOR_M:
			out += right * ((1.0 if aside >= 0.0 else -1.0) * (side - absf(aside)))
	return out
