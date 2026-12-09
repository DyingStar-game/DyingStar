class_name CharpyImpact
extends RefCounted
## Charpy, layer 1 (measure): the energy a collision dissipates, from what the physics gives at a contact.
##
## A collision of two bodies loses E = 1/2 * mu * v_n^2 * (1 - e^2), where v_n is how fast the two contact
## points close along the contact normal, mu the reduced mass of the pair (m1 * m2 / (m1 + m2), the whole
## mass of the body against an immovable wall) and e the coefficient of restitution. With the vehicle rule
## e = min(1, v0 / v_n) (Batista, arXiv physics/0601168, eq. 17: v0 ~ 4 km/h for cars, the speed under
## which a crush springs back), it reduces to E = 1/2 * mu * (v_n^2 - v0^2) above v0, and nothing under it.
##
## Jolt also gives an impulse per contact, but Godot computes it ahead of the solver with Jolt's
## EstimateCollisionResponse, exact for two bodies alone and not when more touch at once: it only serves
## as a cross-check here, E = 1/2 * J_n * v_n * (1 - e). The velocities are read before the solver: exact.

## Default closing speed under which a collision leaves nothing (m/s): 4 km/h.
const V0_DEFAULT_MS := 4.0 / 3.6


## The coefficient of restitution of a collision closing at [param closing_ms] (m/s), with the vehicle rule
## e = min(1, v0 / v): 1 (all given back) up to [param v0_ms], then less and less.
static func restitution(closing_ms: float, v0_ms: float = V0_DEFAULT_MS) -> float:
	if closing_ms <= v0_ms or closing_ms <= 0.0:
		return 1.0
	return v0_ms / closing_ms


## The mass a body offers at a contact point along [param normal]: 1 / (1/m + (r x n) . I^-1 (r x n)).
## [param inv_mass] 1/m (0 = immovable), [param inv_inertia] the world-space inverse inertia tensor,
## [param arm] from the centre of mass to the point (m). Returns INF for an immovable body.
## A blow off the centre of mass turns the body as well as pushing it, so it meets less mass.
static func effective_mass(inv_mass: float, inv_inertia: Basis, arm: Vector3, normal: Vector3) -> float:
	var k := effective_inverse_mass(inv_mass, inv_inertia, arm, normal)
	return INF if k <= 0.0 else 1.0 / k


## 1 / [method effective_mass]: 0 for an immovable body, so two of them add up into a pair's.
static func effective_inverse_mass(inv_mass: float, inv_inertia: Basis, arm: Vector3, normal: Vector3) -> float:
	if inv_mass <= 0.0:
		return 0.0
	var rn := arm.cross(normal)
	return maxf(inv_mass + rn.dot(inv_inertia * rn), 0.0)


## The reduced mass of a pair from the two inverse masses (1/m, or the effective ones; 0 = immovable).
## 0 when neither can move (nothing to dissipate).
static func pair_mass(inv1: float, inv2: float) -> float:
	var k := inv1 + inv2
	return 0.0 if k <= 0.0 else 1.0 / k


## The energy (J) a collision of reduced mass [param mu] (kg) closing at [param closing_ms] (m/s) dissipates.
static func energy_from_speed(mu: float, closing_ms: float, v0_ms: float = V0_DEFAULT_MS) -> float:
	if mu <= 0.0 or closing_ms <= v0_ms:
		return 0.0
	return 0.5 * mu * (closing_ms * closing_ms - v0_ms * v0_ms)


## The same energy (J) from the normal impulse [param normal_impulse] (N.s) the contact exchanged.
## Only a cross-check: Jolt's impulse is an estimate (see the class doc).
static func energy_from_impulse(normal_impulse: float, closing_ms: float, v0_ms: float = V0_DEFAULT_MS) -> float:
	if normal_impulse <= 0.0 or closing_ms <= v0_ms:
		return 0.0
	return 0.5 * normal_impulse * closing_ms * (1.0 - restitution(closing_ms, v0_ms))


## How fast two contact points close along [param normal] (m/s, > 0 = closing), Godot's convention: the
## normal of a contact points from the other body towards this one ([param v_self], [param v_other] the
## velocities of the two points).
static func closing_speed(v_self: Vector3, v_other: Vector3, normal: Vector3) -> float:
	return (v_other - v_self).dot(normal)
