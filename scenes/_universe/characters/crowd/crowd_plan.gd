class_name CrowdPlan
extends RefCounted

## Where a village's background citizen is and what they do, from nothing but (village seed, citizen number,
## hour, the village's places). A **pure function**: no node, no network, no random generator of the engine --
## so the client draws the crowd and the server replays the very same positions (to put a collision body
## where a player can touch someone, or to check whom a player speaks to) without a single message.
##
## Everything is integer-hashed (64-bit integers wrap the same way on every machine), and floats are only
## derived from the hash, so two machines get the same answer to the last bit as long as they read the same
## places and the same hour ([method Globals.reference_time] is the shared clock).

## What a citizen does.
enum Activity { SLEEPING, COMMUTING, WORKING, LEISURE }

## Kinds of place a village lists (its `places`: `{ "kind": String, "pos": Vector3 }`).
const KIND_HOME := "home"
const KIND_WORK := "work"
const KIND_LEISURE := "leisure"

## Length of a day of the crowd's life (s). The hour of the day is the shared reference clock over this: every machine,
## the server that places the bodies and the clients that draw the citizens, reads the same hour.
const DAY_LENGTH_S := 1440.0

## Hours of the day (0..24) between which a citizen sleeps, works and walks, before each one's own offset.
const WAKE_HOUR := 6.0
const WORK_START_HOUR := 8.0
const WORK_END_HOUR := 17.0
const SLEEP_HOUR := 22.0
## A citizen's own shift of those hours is up to this many hours either way (so a village does not move as one).
const MAX_SHIFT_HOURS := 1.5
## Hours spent walking from one place to the next.
const COMMUTE_HOURS := 0.5
## A citizen stands and walks within this many metres (each way, a square) of their place, at their own spot: a
## village's crowd is spread over its places instead of stacked on one point. Sleeping, they are at the home itself.
const SCATTER_M := 6.0
## With streets (CrowdRoutes): a citizen stands within this of their place's street node, and walks within this of
## the middle of the street.
const STAND_M := 3.0
const WALK_M := 1.2


## The hour of the crowd's day (0..24) at [param reference_time] (Globals.reference_time(), seconds).
static func hour_at(reference_time: float) -> float:
	return fposmod(reference_time / DAY_LENGTH_S, 1.0) * 24.0


## 32-bit mix of two integers (SplitMix-style): the one source of "randomness" of the plan.
static func mix(a: int, b: int) -> int:
	var z: int = (a * 0x9E3779B1 + b * 0x85EBCA6B + 0x27D4EB2F) & 0xFFFFFFFF
	z = ((z ^ (z >> 16)) * 0x7FEB352D) & 0xFFFFFFFF
	z = ((z ^ (z >> 15)) * 0x846CA68B) & 0xFFFFFFFF
	return (z ^ (z >> 16)) & 0xFFFFFFFF


## Stable seed of a village from its POI uuid (the same string gives the same seed everywhere).
static func seed_of(village_uuid: String) -> int:
	var h: int = 2166136261
	for i in village_uuid.length():
		h = ((h ^ village_uuid.unicode_at(i)) * 16777619) & 0xFFFFFFFF
	return h


## A float in [0, 1) for (seed, citizen, salt).
static func unit(village_seed: int, citizen: int, salt: int) -> float:
	return float(mix(mix(village_seed, citizen), salt)) / 4294967296.0


## The citizen's own spot around the places they go to. Plain products and sums only (no trigonometry, which two
## machines do not promise to answer to the last bit).
static func scatter(village_seed: int, citizen: int) -> Vector3:
	return Vector3((unit(village_seed, citizen, 5) * 2.0 - 1.0) * SCATTER_M, 0.0, (unit(village_seed, citizen, 6) * 2.0 - 1.0) * SCATTER_M)


## Index of the place of `kind` that a citizen belongs to, or -1 when the village has none of that kind.
static func place_of(village_seed: int, citizen: int, kind: String, places: Array, salt: int) -> int:
	var indices: Array[int] = []
	for i in places.size():
		if places[i].get("kind", "") == kind:
			indices.append(i)
	if indices.is_empty():
		return -1
	return indices[int(unit(village_seed, citizen, salt) * indices.size()) % indices.size()]


## The plan of one citizen at `hour` (0..24, the village's local hour): `{ "activity": Activity, "pos": Vector3,
## "from": int, "to": int }` (`from`/`to`: indices of the places walked between, -1 when none).
## A village with no home returns the origin; one with no workplace keeps its citizens at leisure.
static func plan(village_seed: int, citizen: int, hour: float, places: Array, routes: CrowdRoutes = null) -> Dictionary:
	var home := place_of(village_seed, citizen, KIND_HOME, places, 1)
	var work := place_of(village_seed, citizen, KIND_WORK, places, 2)
	var leisure := place_of(village_seed, citizen, KIND_LEISURE, places, 3)
	if home < 0:
		return { "activity": Activity.SLEEPING, "pos": Vector3.ZERO, "from": -1, "to": -1 }
	if work < 0:
		work = leisure if leisure >= 0 else home
	if leisure < 0:
		leisure = home
	var shift := (unit(village_seed, citizen, 4) * 2.0 - 1.0) * MAX_SHIFT_HOURS
	var spot := scatter(village_seed, citizen)
	var streets := routes != null and routes.has_roads()
	var stand := spot * (STAND_M / SCATTER_M) if streets else spot
	var walk := spot * (WALK_M / SCATTER_M) if streets else spot
	var h := fposmod(hour, 24.0)
	var wake := WAKE_HOUR + shift
	var start := WORK_START_HOUR + shift
	var end := WORK_END_HOUR + shift
	var sleep := SLEEP_HOUR + shift
	if h < wake or h >= sleep:
		return _at(Activity.SLEEPING, home, places)
	if h < start - COMMUTE_HOURS:
		return _at(Activity.LEISURE, home, places, stand, routes)
	if h < start:
		return _walk(home, work, (h - (start - COMMUTE_HOURS)) / COMMUTE_HOURS, places, walk, routes)
	if h < end:
		return _at(Activity.WORKING, work, places, stand, routes)
	if h < end + COMMUTE_HOURS:
		return _walk(work, leisure, (h - end) / COMMUTE_HOURS, places, walk, routes)
	if h < sleep - COMMUTE_HOURS:
		return _at(Activity.LEISURE, leisure, places, stand, routes)
	return _walk(leisure, home, (h - (sleep - COMMUTE_HOURS)) / COMMUTE_HOURS, places, walk, routes)


static func _at(activity: int, place: int, places: Array, spot: Vector3 = Vector3.ZERO, routes: CrowdRoutes = null) -> Dictionary:
	var at: Vector3 = places[place]["pos"]
	if routes != null and routes.has_roads() and activity != Activity.SLEEPING:
		at = routes.anchor_of(place, at)  # on the street in front of the building, not inside it
	return { "activity": activity, "pos": at + spot, "from": -1, "to": place }


static func _walk(from: int, to: int, t: float, places: Array, spot: Vector3, routes: CrowdRoutes = null) -> Dictionary:
	var a: Vector3 = places[from]["pos"]
	var b: Vector3 = places[to]["pos"]
	var at := routes.point_at(from, a, to, b, t) if routes != null and routes.has_roads() else a.lerp(b, clampf(t, 0.0, 1.0))
	return { "activity": Activity.COMMUTING, "pos": at + spot, "from": from, "to": to }
