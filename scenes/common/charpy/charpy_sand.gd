class_name CharpySand
extends RefCounted
## Charpy, layer 10 (weather): how fast the wind's sand wears a body left out in it. Pure maths, no scene:
## CharpyWeathering reads the weather and the shelter, this says the wear.
##
## The sand that wears is the sand the wind lifts: the saltation of the ground's grains (DustLift, Owen's
## flux over the ground's threshold, gusts included), 0 in calm air, 1 in a storm at twice the threshold.
## A body under a roof or in a lee keeps only ShelterProbe's wind_factor of the wind, and so of the sand.
## Real time: no time compression (decided 2026-12-08). A storm at full saltation wears a body out in
## full_wear_s; the breezes of a fine day, under the threshold, lift no sand and wear nothing.


## How much of a body (0..1 of worn out) a second of wind of [param wind_ms] wears, over a ground whose
## grains start to move at [param threshold_ms], the body keeping [param wind_factor] (0..1) of the wind,
## [param full_wear_s] the seconds a full storm takes to wear it out.
static func wear_per_s(wind_ms: float, threshold_ms: float, wind_factor: float, full_wear_s: float) -> float:
	if full_wear_s <= 0.0 or wind_factor <= 0.0:
		return 0.0
	return DustLift.saltation_rate(wind_ms * clampf(wind_factor, 0.0, 1.0), threshold_ms) / full_wear_s


## The side of a body the sand hits, in the body's frame: where the wind comes from. [param wind_world]
## (m/s, world) blowing, [param body_basis] the body's global basis. ZERO in calm air.
static func from_side(wind_world: Vector3, body_basis: Basis) -> Vector3:
	if wind_world.length_squared() < 1e-6:
		return Vector3.ZERO
	return (body_basis.orthonormalized().inverse() * -wind_world).normalized()
