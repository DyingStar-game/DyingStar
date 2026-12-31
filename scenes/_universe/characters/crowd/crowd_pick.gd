class_name CrowdPick
extends RefCounted

## Which citizen a player is looking at: the nearest one a ray passes within [constant RADIUS_M] of, among those drawn.
## The citizens have no collision on the client, so they are picked by this, from where the crowd draws them. Pure.

## How close (m) the ray passes to a citizen's axis for it to be them (a body is about 0.25 m wide; a little more is forgiving).
const RADIUS_M := 0.45
## A citizen is this tall (m): the ray may pass anywhere from their feet to their head (the body the server gives them).
const HEIGHT_M := CrowdBodies.BODY_HEIGHT_M


## The index of the citizen the ray [param from] -> [param dir] (unit) meets within [param max_m], or -1. [param pos]: their
## feet, [param hidden]: 1 = not there (asleep, inside, lent).
static func along(from: Vector3, dir: Vector3, max_m: float, pos: PackedVector3Array, hidden: PackedByteArray) -> int:
	var best := -1
	var best_t := INF
	for c in pos.size():
		if c < hidden.size() and hidden[c] != 0:
			continue
		var t := _distance_along(from, dir, pos[c])
		if t < 0.0 or t > max_m or t >= best_t:
			continue
		if _miss(from, dir, t, pos[c]) <= RADIUS_M:
			best = c
			best_t = t
	return best


## How far along the ray the citizen's axis is nearest (the horizontal distance's foot), -1 if behind.
static func _distance_along(from: Vector3, dir: Vector3, feet: Vector3) -> float:
	var to := Vector3(feet.x - from.x, 0.0, feet.z - from.z)
	var flat := Vector3(dir.x, 0.0, dir.z)
	var flat_len := flat.length()
	if flat_len < 0.0001:
		return -1.0
	var along := to.dot(flat / flat_len)
	return along / flat_len


## Horizontal distance from the citizen's axis to the ray at [param t], zero if the ray is outside their height there.
static func _miss(from: Vector3, dir: Vector3, t: float, feet: Vector3) -> float:
	var at := from + dir * t
	if at.y < feet.y - 0.1 or at.y > feet.y + HEIGHT_M:
		return INF
	return Vector2(at.x - feet.x, at.z - feet.z).length()
