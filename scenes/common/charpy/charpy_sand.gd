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
##
## The dust the air already carries hits too: a dust wall brings the sand of the whole plain it crossed, not
## only what the local wind lifts. Its load is the weather's dust_tau (the optical depth of the dust), and each
## unit of it adds DUST_LOAD_PER_TAU of a storm's wear, as long as the wind is strong enough to drive grains.
## A wall (tau ~8 in its thick part, ~3 min of it at 10-18 m/s) thus wears ~30 % of the windward side in one
## crossing: a few walls take the paint off, where a clear storm takes two hours.

## Extra wear per unit of the air's dust optical depth (dust_tau), on top of the local saltation. 0 = only the
## sand the local wind lifts wears; higher = dusty air (a dust wall) sandblasts harder.
const DUST_LOAD_PER_TAU := 1.25


## How much of a body (0..1 of worn out) a second of wind of [param wind_ms] wears, over a ground whose
## grains start to move at [param threshold_ms], the air carrying a dust load of [param dust_tau] (optical
## depth), the body keeping [param wind_factor] (0..1) of the wind, [param full_wear_s] the seconds a clear
## full storm takes to wear it out.
static func wear_per_s(wind_ms: float, threshold_ms: float, wind_factor: float, full_wear_s: float,
		dust_tau: float = 0.0) -> float:
	if full_wear_s <= 0.0 or wind_factor <= 0.0:
		return 0.0
	var drive := DustLift.saltation_rate(wind_ms * clampf(wind_factor, 0.0, 1.0), threshold_ms)
	return drive * (1.0 + DUST_LOAD_PER_TAU * maxf(dust_tau, 0.0)) / full_wear_s


## The side of a body the sand hits, in the body's frame: where the wind comes from. [param wind_world]
## (m/s, world) blowing, [param body_basis] the body's global basis. ZERO in calm air.
static func from_side(wind_world: Vector3, body_basis: Basis) -> Vector3:
	if wind_world.length_squared() < 1e-6:
		return Vector3.ZERO
	return (body_basis.orthonormalized().inverse() * -wind_world).normalized()
