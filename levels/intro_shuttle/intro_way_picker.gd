extends RefCounted
## Where the shuttle comes from, drawn at random for each intro, and kept only if its whole way stays clear of
## every other thing in the system: the other planets and the star (the way never leaves the planet's own
## sphere of influence), the planet's moons (the way stays under their orbits, their radius and a margin
## off) and its orbital stations (worked out along the way, at the times the shuttle passes: they are near
## the low orbit the shuttle crosses). A draw that comes too near is thrown away and another drawn. Reads
## the system's scene files (SystemScenes, StationSites), not the network: the intro plays before it.
## Drawn on the sunlit side (SUN_SPREAD_DEG around the sun's bearing): the opening shot shows the planet lit.

## Draws tried before giving up on a clear one (the clearest is then kept, and a warning printed).
const TRIES := 48
## The draw: at most this far off the sun's bearing, either way (deg).
const SUN_SPREAD_DEG := 60.0
## Points of the way checked.
const SAMPLES := 600
## Least distance kept from a station (m: its space around it, StationSite.DEFAULT_EVA_RADIUS_M) and from a
## moon's surface or the edge of the sphere of influence (m).
const STATION_CLEAR_M := 50000.0
const BODY_CLEAR_M := 1.0e6


## A far bearing (deg) for [param approach] (ShuttleApproach, its landing set) around [param planet], whose
## body key is [param planet_key], the intro starting at the absolute time [param time_s] (s), the sun at
## [param sun_bearing_deg] seen from the landing. Sets it on the approach and returns it. [param rng] draws
## (seeded for a reproducible run).
static func pick(approach: RefCounted, planet: Node3D, planet_key: String, time_s: float, sun_bearing_deg: float,
		rng: RandomNumberGenerator) -> float:
	var system: String = SystemScenes.system_of(planet_key)
	var props: Dictionary = {}
	var orbits: Array = []
	if system != "":
		props = SystemScenes.body_values(system, planet_key)
		for site: StationSite in StationSites.for_body(system, planet_key):
			orbits.append(site.orbit(props))
	var best_bearing: float = 0.0
	var best_gap: float = -INF
	var tries: int = 0
	for i in TRIES:
		tries += 1
		var bearing: float = fposmod(sun_bearing_deg + rng.randf_range(-SUN_SPREAD_DEG, SUN_SPREAD_DEG), 360.0)
		approach.set_far_bearing(bearing)
		var gap: float = _station_gap(approach, planet, orbits, time_s)
		if gap > best_gap:
			best_gap = gap
			best_bearing = bearing
		if gap >= STATION_CLEAR_M:
			break
	approach.set_far_bearing(best_bearing)
	print("[IntroWay] %.0f deg after %d draw(s): %d station(s), the nearest %.0f km off the way" % [
			best_bearing, tries, orbits.size(), best_gap / 1000.0])
	if best_gap < STATION_CLEAR_M:
		push_warning("Intro: no way clear of the stations in %d draws, the clearest passes %.0f km off" % [
				TRIES, best_gap / 1000.0])
	_check_bodies(approach, system, planet_key, props)
	return best_bearing


## The nearest the way comes to any of the stations' [param orbits] (m, INF with none).
static func _station_gap(approach: RefCounted, planet: Node3D, orbits: Array, time_s: float) -> float:
	var gap: float = INF
	if orbits.is_empty():
		return gap
	for i in SAMPLES + 1:
		var t: float = approach.duration_s * float(i) / SAMPLES
		var shuttle: Vector3 = planet.global_transform * approach.position_at(t)
		for orbit: StationOrbit in orbits:
			gap = minf(gap, shuttle.distance_to(orbit.world_position_around(planet, time_s + t)))
	return gap


## Warns if the way (whatever its bearing) reaches a moon's orbit or leaves the planet's sphere of
## influence, where the other planets and the star are: the way's pace (ShuttleApproach) would need changing.
static func _check_bodies(approach: RefCounted, system: String, planet_key: String, props: Dictionary) -> void:
	var reach: float = 0.0
	for i in SAMPLES + 1:
		reach = maxf(reach, approach.position_at(approach.duration_s * float(i) / SAMPLES).length())
	reach += BODY_CLEAR_M
	var semi_major: float = 0.5 * (float(props.get("orbit_periapsis_au", 0.0))
			+ float(props.get("orbit_apoapsis_au", 0.0))) * KeplerOrbit.AU_M
	var soi: float = Planet.laplace_soi(semi_major, float(props.get("orbit_mass_earths", 0.0)) * Planet.MASS_EARTH,
			float(props.get("orbit_primary_mass_kg", 0.0)))
	if soi > 0.0 and reach > soi:
		push_warning("Intro: the way leaves %s's sphere of influence (%.0f km out of %.0f km)" % [
				planet_key, reach / 1000.0, soi / 1000.0])
	if system == "":
		return
	var known: Dictionary = {}
	for key: String in SystemScenes.body_keys(system):
		known[key] = true
		if SystemScenes.parent_key_of(key, known) != planet_key:
			continue
		var moon: Dictionary = SystemScenes.body_values(system, key)
		var nearest: float = float(moon.get("orbit_periapsis_au", 0.0)) * KeplerOrbit.AU_M - SystemScenes.radius_of(moon)
		if reach > nearest:
			push_warning("Intro: the way reaches %s's orbit (%.0f km out, the moon down to %.0f km)" % [
					key, reach / 1000.0, nearest / 1000.0])
