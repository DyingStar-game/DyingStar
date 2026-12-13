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

## Length of a day of the crowd's life (s) when nothing says otherwise (tests, a village on no spinning planet). In the game
## it is the planet's day (PoiVillages.crowd_day_length_s: the rotation the sky and the NPC clock follow), so the crowd and
## the NPCs are at the same hour. The hour of the day is the shared reference clock over it: every machine, the server that
## places the bodies and the clients that draw the citizens, reads the same hour.
const DAY_LENGTH_S := 1440.0

## Hours of the day (0..24) of a citizen's day, before each one's own offset: they wake, set off for work as soon as they
## are out, work until the end of the day, take their evening, and sleep.
const WAKE_HOUR := 6.0
const WORK_END_HOUR := 17.0
const SLEEP_HOUR := 22.0
## A citizen's own shift of those hours is up to this many hours either way (so a village does not move as one).
const MAX_SHIFT_HOURS := 1.5
## A citizen stands and walks within this many metres (each way, a square) of their place, at their own spot: a
## village's crowd is spread over its places instead of stacked on one point. Sleeping, they are at the home itself.
const SCATTER_M := 6.0
## With streets (CrowdRoutes): a citizen stands within this of their place's street node, and walks within this of
## the middle of the street.
const STAND_M := 3.0
const WALK_M := 1.2
## Leaving the room in the morning and going back to it in the evening take this long (s, whatever the length of the day).
## A home with no room listed has no such step.
const DOOR_S := 6.0
## A citizen waits this long (s) at their door before setting off: a few seconds, not a gathering.
const DEPART_DELAY_S := 3.0
## A citizen lingers within this of their own door (m), at home.
const DOORSTEP_M := 0.9
## At work, this share of the citizens is outdoors (a yard, a loading bay, the street in front); the others are inside
## the building, where they are neither drawn nor given a body. A village does not stand in its streets all day.
const OUTSIDE_SHARE := 0.25
## Those outdoors are spread this wide around their workplace (m), not stacked at its door.
const WORK_SPREAD_M := 9.0
## How fast a citizen walks (m/s): a trip takes as long as its length asks, whatever the hour it is (a long way is not a
## run, a short one is not a crawl), within these bounds (s).
const WALK_SPEED_M_S := 1.4
const MIN_WALK_S := 3.0
const MAX_WALK_S := 90.0


## The hour of the crowd's day (0..24) at [param reference_time] (Globals.reference_time(), seconds).
static func hour_at(reference_time: float, day_s: float = DAY_LENGTH_S) -> float:
	return fposmod(reference_time / day_s, 1.0) * 24.0


## Seconds of one hour of a crowd's day of [param day_s] seconds.
static func hour_s(day_s: float = DAY_LENGTH_S) -> float:
	return day_s / 24.0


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


## How long (hours of the crowd's day) the walk from [param a] to [param b] takes at WALK_SPEED_M_S, along the streets of
## [param routes] when there are some: its length over the pace, within the bounds above. Pure.
static func leg_hours(from: int, a: Vector3, to: int, b: Vector3, routes: CrowdRoutes = null, day_s: float = DAY_LENGTH_S) -> float:
	var length := routes.route_length(from, a, to, b) if routes != null and routes.has_roads() else a.distance_to(b)
	var seconds := clampf(length / WALK_SPEED_M_S, MIN_WALK_S, MAX_WALK_S)
	return seconds / hour_s(day_s)


## The plan of one citizen at `hour` (0..24, the village's local hour): `{ "activity": Activity, "pos": Vector3,
## "from": int, "to": int, "hidden": bool }` (`from`/`to`: indices of the places walked between, -1 when none; `hidden`:
## asleep or inside at work, neither drawn nor given a body). A village with no home returns the origin; one with no
## workplace keeps its citizens at leisure. A home that lists `rooms` (CrowdPlaces: `{ room, front }`) gives each citizen
## their own: they sleep in it, come out of its door in the morning, live at their doorstep, and go back in at night.
## A trip lasts as long as its length asks (leg_hours), so a citizen walks at one pace, and every change of movement
## starts where the last one ended.
static func plan(village_seed: int, citizen: int, hour: float, places: Array, routes: CrowdRoutes = null,
		day_s: float = DAY_LENGTH_S) -> Dictionary:
	var home := place_of(village_seed, citizen, KIND_HOME, places, 1)
	var work := place_of(village_seed, citizen, KIND_WORK, places, 2)
	var leisure := place_of(village_seed, citizen, KIND_LEISURE, places, 3)
	if home < 0:
		return { "activity": Activity.SLEEPING, "pos": Vector3.ZERO, "from": -1, "to": -1, "hidden": true }
	if work < 0:
		work = leisure if leisure >= 0 else home
	if leisure < 0:
		leisure = home
	var streets := routes != null and routes.has_roads()
	var rooms: Array = places[home].get("rooms", [])
	var has_room := not rooms.is_empty()
	var room: Dictionary = rooms[int(unit(village_seed, citizen, 8) * rooms.size()) % rooms.size()] if has_room else {}
	var home_pos: Vector3 = places[home]["pos"]
	var door: Vector3 = room["front"] if has_room else (routes.anchor_of(home, home_pos) if streets else home_pos)
	var shift := (unit(village_seed, citizen, 4) * 2.0 - 1.0) * MAX_SHIFT_HOURS
	var spot := scatter(village_seed, citizen)
	var stand := spot * (STAND_M / SCATTER_M) if streets else spot
	var walk := spot * (WALK_M / SCATTER_M) if streets else spot
	var doorstep := spot * (DOORSTEP_M / SCATTER_M) if has_room else stand
	var outdoors := unit(village_seed, citizen, 9) < OUTSIDE_SHARE
	var yard := spot * (WORK_SPREAD_M / SCATTER_M)
	var work_pos: Vector3 = places[work]["pos"]
	# At work: outdoors, by the street in front of the building; indoors, at its wall nearest to that street when the
	# building's ground is known (else its own point), where they go in and out.
	var work_at := work_pos
	if streets:
		var street := routes.anchor_of(work, work_pos)
		if outdoors:
			work_at = street
		elif places[work].has("bounds"):
			work_at = CrowdPlaces.entry_toward(places[work]["bounds"], street, work_pos.y)
	var work_spot := yard if outdoors else Vector3.ZERO
	var leisure_pos: Vector3 = places[leisure]["pos"]
	var h := fposmod(hour, 24.0)
	var wake := WAKE_HOUR + shift
	var end := WORK_END_HOUR + shift
	var sleep := SLEEP_HOUR + shift
	var door_h := DOOR_S / hour_s(day_s) if has_room else 0.0
	var home_at := sleep - door_h
	var to_work := leg_hours(home, door, work, work_at, routes, day_s)
	var to_leisure := leg_hours(work, work_at, leisure, leisure_pos, routes, day_s)
	var to_home := leg_hours(leisure, leisure_pos, home, door, routes, day_s)
	var leave := wake + door_h + DEPART_DELAY_S / hour_s(day_s)
	if h < wake:
		return _asleep(home, places, room)
	if h < wake + door_h:
		return _step(room["room"], door, (h - wake) / door_h, home)
	if h < leave:
		return _stand(Activity.LEISURE, home, door, doorstep, routes, false)
	if h < leave + to_work:
		return _walk(home, work, (h - leave) / to_work, door, work_at, doorstep, work_spot, routes)
	if h < end:
		if not outdoors:
			return _inside(Activity.WORKING, work, work_at)
		return _stand(Activity.WORKING, work, work_at, yard, routes, false)
	if h < end + to_leisure:
		return _walk(work, leisure, (h - end) / to_leisure, work_at, leisure_pos, work_spot, walk, routes)
	if h < home_at - to_home:
		return _stroll(village_seed, citizen, places, leisure, end + to_leisure, h, home_at - to_home, walk, routes, day_s)
	if h < home_at:
		return _walk(leisure, home, (h - (home_at - to_home)) / to_home, leisure_pos, door, walk, doorstep, routes)
	if h < sleep:
		return _step(door, room["room"], (h - home_at) / door_h, home)
	return _asleep(home, places, room)


## Asleep: in the room when the home has some (where nobody sees them), else at the home's own point.
static func _asleep(home: int, places: Array, room: Dictionary) -> Dictionary:
	var at: Vector3 = room["room"] if not room.is_empty() else places[home]["pos"]
	return { "activity": Activity.SLEEPING, "pos": at, "from": -1, "to": home, "hidden": true }


## The few steps between a room and its door, [param t] of the way (0..1): on the move, between two points.
static func _step(a: Vector3, b: Vector3, t: float, home: int) -> Dictionary:
	return { "activity": Activity.COMMUTING, "pos": a.lerp(b, clampf(t, 0.0, 1.0)), "from": home, "to": home, "hidden": false }


## Standing at place [param place], at [param base]: on the street in front of it (its street node) when it has streets
## and [param snap], plus the citizen's own spot.
static func _stand(activity: int, place: int, base: Vector3, spot: Vector3, routes: CrowdRoutes, snap: bool) -> Dictionary:
	var at := base
	if snap and routes != null and routes.has_roads():
		at = routes.anchor_of(place, base)
	return { "activity": activity, "pos": at + spot, "from": -1, "to": place, "hidden": false }


## Inside the building of place [param place] (at [param base]): at work, where nobody sees them.
static func _inside(activity: int, place: int, base: Vector3) -> Dictionary:
	return { "activity": activity, "pos": base, "from": -1, "to": place, "hidden": true }


## The evening at leisure: a walk to and fro between the citizen's own leisure place and another place of the village (the
## route and the pace make the period, rounded so that the citizen is back at the start when the evening ends and sets
## off home from it). Each walks on their own, so the village's evening is spread along its streets, not gathered.
static func _stroll(village_seed: int, citizen: int, places: Array, leisure: int, from_h: float, h: float, to_h: float,
		walk: Vector3, routes: CrowdRoutes, day_s: float = DAY_LENGTH_S) -> Dictionary:
	var to := int(unit(village_seed, citizen, 10) * places.size()) % places.size()
	if to == leisure:
		to = (to + 1) % places.size()
	var a: Vector3 = places[leisure]["pos"]
	var b: Vector3 = places[to]["pos"]
	var window := to_h - from_h
	if window <= 0.02:
		return _stand(Activity.LEISURE, leisure, places[leisure]["pos"], walk, routes, true)
	var length := routes.route_length(leisure, a, to, b) if routes != null and routes.has_roads() else a.distance_to(b)
	var per_hour := WALK_SPEED_M_S * hour_s(day_s)
	var loops := maxi(1, roundi(window / maxf(2.0 * length / per_hour, 0.05)))
	var x := (h - from_h) / (window / loops)
	var out := _walk(leisure, to, 1.0 - absf(2.0 * fposmod(x, 1.0) - 1.0), a, b, walk, walk, routes)
	out["activity"] = Activity.LEISURE
	return out


## On the way from place [param from] (at [param a], the citizen's own spot there [param spot_a]) to place [param to] (at
## [param b], [param spot_b]), [param t] of it (0..1): along the streets when there are some, else straight. The spot
## slides from one end's to the other's, so the citizen never jumps where the walk meets the stand.
static func _walk(from: int, to: int, t: float, a: Vector3, b: Vector3, spot_a: Vector3, spot_b: Vector3,
		routes: CrowdRoutes) -> Dictionary:
	var at := routes.point_at(from, a, to, b, t) if routes != null and routes.has_roads() else a.lerp(b, clampf(t, 0.0, 1.0))
	return { "activity": Activity.COMMUTING, "pos": at + spot_a.lerp(spot_b, clampf(t, 0.0, 1.0)), "from": from, "to": to, "hidden": false }
