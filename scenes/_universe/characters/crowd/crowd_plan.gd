class_name CrowdPlan
extends RefCounted

## Where a village's background citizen is and what they do, from nothing but (village seed, citizen number,
## hour, the village's places). A **pure function**: no node, no network, no random generator of the engine --
## so the client draws the crowd and the server replays the very same positions (to put a collision body
## where a player can touch someone, or to check whom a player speaks to) without a single message.
##
## Everything is integer-hashed (64-bit integers wrap the same way on every machine), and floats are only
## derived from the hash, so two machines get the same answer to the last bit as long as they read the same
## places and the same hour (PoiVillages.crowd_time: the shared clock, set to the village's sun).

## What a citizen does.
## A walker heads for the point of their way this far ahead (m).
const AIM_M := 0.8

## From ALARMED on, the storm's siren (CrowdSnapshot.Alert): looking for what comes, STARTLED, FROZEN on the spot, URGING those they
## talk with; WAITING for their turn at a door; FALLEN on the way, HELPING one who
## fell.
enum Activity { SLEEPING, COMMUTING, WORKING, LEISURE, ALARMED, STARTLED, FROZEN, URGING, WAITING, FALLEN, HELPING }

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
const WALK_M := 2.2
## The spot at either end of a walk is reached from the citizen's own line along the street over this length (m), or
## 2.5 times how far it is: nobody hurries sideways.
const EASE_M := 8.0
## People live and work by brigades of this many (the lore: a team leader for ten): the same dormitory, the same hours, the same
## workplace, one behind the other on the way, this long (s) apart.
const BRIGADE := 10
const RANK_S := 1.5
const _BRIGADES := 3000000
## How far a brigade's file is from the middle of the street, as a share of WALK_M; each one a little aside.
const FILE_SHARE := 0.6
## Guards on their rounds: this many beats a village, each with its hours (one of them at night) and its way from the post to
## a corner and back; this share of the guards walk one, all of them under inspection, stopping this share of the time.
const BEATS := 3
const _BEATS := 4000000
const ROUNDS_SHARE := 0.7
const ROUNDS_PAUSE := 0.35
## They set off together this long (hours) after the beat wakes; whoever is there before waits at the post.
const MUSTER_H := 0.6
## Curfew: the itinerant workers are in up to this long (hours) before it; under inspection, it is this much earlier.
const CURFEW_SPREAD_H := 1.0
const STRICT_H := 2.0

## This share of the citizens works at night: their day is the others' half a day later, so a village never empties.
const NIGHT_SHARE := 0.12
## The evening: between two walks a citizen stops this share of the time, in one of the small groups that stand around the
## place (GROUPS_A_PLACE of them, within GROUP_SPREAD_M of its street), on a ring of GROUP_RADIUS_M and facing its middle.
const PAUSE_SHARE := 0.45
const GROUPS_A_PLACE := 14
## With streets, the groups are not around the places but all along the streets: this many meeting points, each within
## CORNER_M of a street node of its own, so nobody pools anywhere (a gathering is for an event).
const CORNERS := 110
const CORNER_M := 5.0
## That many meeting points (and groups a place) for each block of this many citizens, so that a group stays a few people
## however many live there.
const BLOCK := 600
const CORNER_DRAWS := 16
const GROUP_SPREAD_M := 9.0
const GROUP_RADIUS_M := 0.75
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
## On a longer day than DAY_LENGTH_S a walk may take up to this share of it: nobody has to run.
const MAX_WALK_SHARE := 1.0 / 40.0


## The hour of the crowd's day (0..24) at [param reference_time] (s, PoiVillages.crowd_time).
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


## The same for the whole brigade of [param citizen].
static func brigade_unit(village_seed: int, citizen: int, salt: int) -> float:
	return unit(village_seed, _BRIGADES + citizen / BRIGADE, salt)


## The citizen's own spot around the places they go to. Plain products and sums only (no trigonometry, which two
## machines do not promise to answer to the last bit).
static func scatter(village_seed: int, citizen: int) -> Vector3:
	return Vector3((unit(village_seed, citizen, 5) * 2.0 - 1.0) * SCATTER_M, 0.0, (unit(village_seed, citizen, 6) * 2.0 - 1.0) * SCATTER_M)


## Index of the place of `kind` that the draw [param draw] (0..1) gives, or -1 when the village has none of that kind.
static func place_of(draw: float, kind: String, places: Array) -> int:
	var indices: Array[int] = []
	for i in places.size():
		if places[i].get("kind", "") == kind:
			indices.append(i)
	if indices.is_empty():
		return -1
	return indices[int(draw * indices.size()) % indices.size()]


## How long (hours of the crowd's day) the walk from [param a] to [param b] takes at WALK_SPEED_M_S, along the streets of
## [param routes] when there are some: its length over the pace, within the bounds above. Pure.
static func leg_hours(from: int, a: Vector3, to: int, b: Vector3, routes: CrowdRoutes = null, day_s: float = DAY_LENGTH_S) -> float:
	var length := routes.route_length(from, a, to, b) if routes != null and routes.has_roads() else a.distance_to(b)
	var seconds := clampf(length / WALK_SPEED_M_S, MIN_WALK_S, maxf(MAX_WALK_S, day_s * MAX_WALK_SHARE))
	return seconds / hour_s(day_s)


## One walk of a citizen's day, resolved once: between which places, their own spot at each end, and the streets' way.
class Leg:
	extends RefCounted
	var from := -1
	var to := -1
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	var spot_a := Vector3.ZERO
	var spot_b := Vector3.ZERO
	## Their own line along the way, and the share of it taken to leave spot_a for it (and it for spot_b).
	var line := Vector3.ZERO
	var ease := 0.5
	## CrowdRoutes.route(from, a, to, b), or empty without streets (straight line).
	var way: Dictionary = {}


## Everything of a citizen's day that does not depend on the hour: their places, their door, their hours and their walks.
## Made once per citizen (profile) and then only read (at): a village of hundreds is looked at several times a second.
class Profile:
	extends RefCounted
	var has_home := false
	var home := -1
	var work := -1
	var leisure := -1
	var room: Dictionary = {}
	var home_pos := Vector3.ZERO
	var door := Vector3.ZERO
	var doorstep := Vector3.ZERO
	var outdoors := false
	var yard := Vector3.ZERO
	var work_at := Vector3.ZERO
	var leisure_stand := Vector3.ZERO
	## Hours added to the village's (NIGHT_SHARE).
	var lag := 0.0
	## Where they look when they stand: their own way at work or at their door, the middle of their group in the evening.
	var face := Vector3.ZERO
	var face_a := Vector3.ZERO
	var face_b := Vector3.ZERO
	var chat_a := Vector3.ZERO
	var wake := 0.0
	var end := 0.0
	var sleep := 0.0
	var door_h := 0.0
	var home_at := 0.0
	var leave := 0.0
	var to_work := 0.0
	var to_leisure := 0.0
	var to_home := 0.0
	var morning: Leg = null
	var evening: Leg = null
	var back: Leg = null
	## The evening's walk to and fro (null when the evening is too short for one), and how many there and back fit.
	var stroll: Leg = null
	var loops := 1
	## A guard's rounds (null: at their post), and how many in their hours.
	var rounds: Leg = null
	var rounds_from := 0.0
	var laps := 1
	## Whether people are transferred from this post (CrowdStatus.moves_on).
	var moves_on := false
	## The meal at the canteen (-1: at work, with their ration): when they leave for it, the walk, the group they wait in, the door.
	var canteen := -1
	var meal_at := 0.0
	var to_meal := 0.0
	var meal_step := 0.0
	var meal_spot := Vector3.ZERO
	var meal_door := Vector3.ZERO
	var face_meal := Vector3.ZERO
	var meal_out: Leg = null
	var meal_back: Leg = null
	## A day lived otherwise from one midnight to the next (null: the usual one).
	var move: Move = null


## What takes the place of a citizen's whole day (crowd_convoy.gd).
class Move:
	extends RefCounted


	func at(_p: Profile, _hour: float) -> Dictionary:
		return {}


static func _leg(from: int, a: Vector3, to: int, b: Vector3, spot_a: Vector3, spot_b: Vector3, line: Vector3,
		routes: CrowdRoutes) -> Leg:
	var leg := Leg.new()
	leg.from = from
	leg.to = to
	leg.a = a
	leg.b = b
	leg.spot_a = spot_a
	leg.spot_b = spot_b
	leg.line = line
	if routes != null and routes.has_roads():
		leg.way = routes.route(from, a, to, b)
	var length: float = leg.way["cum"][-1] if not leg.way.is_empty() else a.distance_to(b)
	var aside := maxf(spot_a.distance_to(line), spot_b.distance_to(line))
	leg.ease = clampf(maxf(EASE_M, aside * 2.5) / maxf(length, 0.01), 0.02, 0.5)
	return leg


## Whether a citizen is of those who live half a day later than the others.
static func works_at_night(village_seed: int, citizen: int) -> bool:
	return brigade_unit(village_seed, citizen, 14) < NIGHT_SHARE


## Where the village eats and drinks, and the share of it that does: few enough that the street before them is lively, never
## full. The others eat their ration at work, and spend the evening at a street corner.
const CANTEEN := "canteen"
const BAR := "bar"
const CANTEEN_SHARE := 0.12
const BAR_SHARE := 0.03
## Groups that stand before one of them.
const GROUPS_BEFORE := 12
## The meal (hours): when it starts at the earliest and at the latest, the wait before the door, the time inside.
const MEAL_FROM := 11.5
const MEAL_TO := 14.0
const MEAL_WAIT_H := 0.1
const MEAL_INSIDE_H := 0.35
## A canteen so far (hours of walk) that the meal would eat the afternoon: they stay at work.
const MEAL_WALK_MAX_H := 0.75


## The index in [param places] of the building of scene [param scene], -1 without one.
static func _building(places: Array, scene: String) -> int:
	for i in places.size():
		if str(places[i].get("scene", "")) == scene:
			return i
	return -1


## A citizen's spot in one of the groups before the building [param place], from its street, and which way they face there.
static func _spot_before(village_seed: int, citizen: int, place: int, salt: int, routes: CrowdRoutes, pos: Vector3) -> Array:
	var group := 1000000 + 100 * place + int(unit(village_seed, citizen, salt) * GROUPS_BEFORE)
	var middle := _free_middle(village_seed, group, routes.anchor_of(place, Vector3(pos.x, 0.0, pos.z)), routes)
	var out := _way_of(village_seed, citizen, salt + 1)
	return [middle + out * GROUP_RADIUS_M, -out]


## The meal at the canteen of [param p], who works at [param work] from [param work_spot]; nothing when there is none near enough.
static func _plan_meal(p: Profile, village_seed: int, citizen: int, places: Array, work_spot: Vector3, line: Vector3,
		routes: CrowdRoutes, day_s: float) -> void:
	var canteen := _building(places, CANTEEN)
	if canteen < 0 or canteen == p.work or unit(village_seed, citizen, 42) >= CANTEEN_SHARE:
		return
	var pos: Vector3 = places[canteen]["pos"]
	var street := routes.anchor_of(canteen, pos)
	var walk := leg_hours(p.work, p.work_at, canteen, street, routes, day_s)
	if walk > MEAL_WALK_MAX_H:
		return
	var spot := _spot_before(village_seed, citizen, canteen, 43, routes, pos)
	p.canteen = canteen
	p.meal_at = lerpf(MEAL_FROM, MEAL_TO, unit(village_seed, citizen, 45))
	p.to_meal = walk
	p.meal_spot = street + (spot[0] as Vector3)
	p.face_meal = spot[1]
	p.meal_door = CrowdPlaces.entry_toward(places[canteen]["bounds"], street, pos.y) if places[canteen].has("bounds") else street
	p.meal_step = p.meal_spot.distance_to(p.meal_door) / (WALK_SPEED_M_S * hour_s(day_s))
	p.meal_out = _leg(p.work, p.work_at, canteen, street, work_spot, spot[0], line, routes)
	p.meal_back = _leg(canteen, street, p.work, p.work_at, spot[0], work_spot, line, routes)


## Where [param p] is [param x] hours after they left for their meal, {} once they are back at work.
static func _meal(p: Profile, x: float) -> Dictionary:
	if x < p.to_meal:
		return _walk(p.meal_out, x / p.to_meal)
	x -= p.to_meal
	if x < MEAL_WAIT_H:
		return _stand(Activity.LEISURE, p.canteen, p.meal_spot, p.face_meal)
	x -= MEAL_WAIT_H
	if x < p.meal_step:
		return _step(p.meal_spot, p.meal_door, x / p.meal_step, p.canteen)
	x -= p.meal_step
	if x < MEAL_INSIDE_H:
		return _inside(Activity.LEISURE, p.canteen, p.meal_door)
	x -= MEAL_INSIDE_H
	if x < p.meal_step:
		return _step(p.meal_door, p.meal_spot, x / p.meal_step, p.canteen)
	x -= p.meal_step
	return _walk(p.meal_back, x / p.to_meal) if x < p.to_meal else {}


## The rounds of a guard: from the post's street to the corner of their beat and back, for as long as they are on duty. Those of
## a beat have the same hours and the same way: they walk it together.
static func _plan_rounds(p: Profile, village_seed: int, beat: int, work_spot: Vector3, line: Vector3, routes: CrowdRoutes,
		day_s: float) -> void:
	var there := routes.node_at(_corner_node(village_seed, _BEATS + beat, routes), p.work_at.y)
	var length := routes.route_length(p.work, p.work_at, p.leisure, there)
	p.rounds_from = maxf(p.wake + MUSTER_H, p.leave + p.to_work)
	var on_duty := p.end - p.rounds_from
	var lap_h := 2.0 * length / (WALK_SPEED_M_S * hour_s(day_s)) / (1.0 - ROUNDS_PAUSE)
	if length < 10.0 or on_duty <= 0.0:
		return
	p.laps = maxi(1, roundi(on_duty / lap_h))
	p.rounds = _leg(p.work, p.work_at, p.leisure, there, work_spot, line, line, routes)


## Hours added to a citizen's day: their brigade's, and their rank in its file.
static func _shift(village_seed: int, citizen: int, day_s: float) -> float:
	return (brigade_unit(village_seed, citizen, 4) * 2.0 - 1.0) * MAX_SHIFT_HOURS + citizen % BRIGADE * RANK_S / hour_s(day_s)


## A direction along the ground for (seed, a, b): visual only.
static func _way_of(village_seed: int, a: int, b: int) -> Vector3:
	var v := Vector3(unit(village_seed, a, b) - 0.5, 0.0, unit(village_seed, a, b + 100) - 0.5)
	return v.normalized() if v.length_squared() > 1e-6 else Vector3.FORWARD


## The spot of a citizen in a group at place [param place], from the place's street, and which way they face there.
static func _group_spot(village_seed: int, citizen: int, place: int, salt: int) -> Array:
	var group := int(unit(village_seed, citizen, salt) * GROUPS_A_PLACE) + GROUPS_A_PLACE * (citizen / BLOCK) + 1000 * (place + 1)
	var middle := Vector3((unit(village_seed, -group, 12) * 2.0 - 1.0) * GROUP_SPREAD_M, 0.0,
			(unit(village_seed, -group, 13) * 2.0 - 1.0) * GROUP_SPREAD_M)
	var out := _way_of(village_seed, citizen, salt + 1)
	return [middle + out * GROUP_RADIUS_M, -out]


## The street node of meeting point [param corner].
static func _corner_node(village_seed: int, corner: int, routes: CrowdRoutes) -> int:
	return int(unit(village_seed, -1 - corner, 22) * routes.node_count()) % routes.node_count()


## Where the group of meeting point [param corner] stands, from its street node: the first of a few draws with nothing in the
## way (a wall, a conveyor belt), else the middle of the street.
static func _corner_middle(village_seed: int, corner: int, routes: CrowdRoutes) -> Vector3:
	return _free_middle(village_seed, corner, routes.node_at(_corner_node(village_seed, corner, routes), 0.0), routes)


## The same for a group [param corner] that stands by the point [param node] of a street.
static func _free_middle(village_seed: int, corner: int, node: Vector3, routes: CrowdRoutes) -> Vector3:
	var key := Vector2i(village_seed, corner)
	if routes.middles.has(key):
		return routes.middles[key]
	var out := Vector3.ZERO
	for draw in CORNER_DRAWS:
		var middle := _way_of(village_seed, -1 - corner, 23 + 200 * draw) * CORNER_M * (1.0 if draw < CORNER_DRAWS / 2 else 0.5)
		if routes.floors == null or (routes.floors.is_free(node + middle, GROUP_RADIUS_M + 0.4) and routes.floors.is_open(node, node + middle)):
			out = middle
			break
	routes.middles[key] = out
	return out


## A citizen's spot in the group of meeting point [param corner], from its street node, and which way they face there.
static func _corner_spot(village_seed: int, citizen: int, corner: int, salt: int, routes: CrowdRoutes) -> Array:
	var middle := _corner_middle(village_seed, corner, routes)
	var out := _way_of(village_seed, citizen, salt + 1)
	return [middle + out * GROUP_RADIUS_M, -out]


## The day of one citizen over the village's [param places] and streets. A village with no home gives a profile that is
## always asleep at the origin; one with no workplace keeps its citizens at leisure. [param rules]: what the simulator decides
## (null: nothing); [param strict]: a day under inspection.
static func profile(village_seed: int, citizen: int, places: Array, routes: CrowdRoutes = null,
		day_s: float = DAY_LENGTH_S, rules: CrowdRules = null, strict := false) -> Profile:
	var p := Profile.new()
	var home := place_of(brigade_unit(village_seed, citizen, 1), KIND_HOME, places)
	var work := CrowdStatus.work_of(village_seed, citizen, places)
	var leisure := place_of(unit(village_seed, citizen, 3), KIND_LEISURE, places)
	if home < 0:
		return p
	var work_scene := str(places[work].get("scene", "")) if work >= 0 else ""
	var is_guard: bool = CrowdStatus.POSTS.has(work_scene) and CrowdStatus.POSTS[work_scene][1] == CrowdStatus.GUARD
	var beat := int(unit(village_seed, citizen, 48) * BEATS)
	p.moves_on = CrowdStatus.moves_on(village_seed, citizen, work_scene, rules.settled_share if rules != null else 0.0)
	if work < 0:
		work = leisure if leisure >= 0 else home
	if leisure < 0:
		leisure = home
	p.has_home = true
	p.home = home
	p.work = work
	p.leisure = leisure
	var streets := routes != null and routes.has_roads()
	var rooms: Array = places[home].get("rooms", [])
	var has_room := not rooms.is_empty()
	# A dormitory's doors: the brigade's; apartments: each their own.
	var room_draw := brigade_unit(village_seed, citizen, 8) if rooms.size() <= 2 else unit(village_seed, citizen, 8)
	p.room = rooms[int(room_draw * rooms.size()) % rooms.size()] if has_room else {}
	p.home_pos = places[home]["pos"]
	p.door = p.room["front"] if has_room else (routes.anchor_of(home, p.home_pos) if streets else p.home_pos)
	var shift := _shift(village_seed, citizen, day_s)
	p.lag = 12.0 if works_at_night(village_seed, citizen) else 0.0
	if is_guard:
		shift = (unit(village_seed, _BEATS + beat, 4) * 2.0 - 1.0) * MAX_SHIFT_HOURS
		p.lag = 12.0 if beat == 0 else 0.0
	var spot := scatter(village_seed, citizen)
	var stand := spot * (STAND_M / SCATTER_M) if streets else spot
	var walk := spot * (WALK_M / SCATTER_M) if streets else spot
	if streets and not is_guard:
		walk = walk * (1.0 - FILE_SHARE) + scatter(village_seed, _BRIGADES + citizen / BRIGADE) * (WALK_M / SCATTER_M) * FILE_SHARE
	p.face = _way_of(village_seed, citizen, 15)
	p.doorstep = spot * (DOORSTEP_M / SCATTER_M) if has_room else stand
	var on_rounds := streets and is_guard and (strict or unit(village_seed, citizen, 49) < ROUNDS_SHARE)
	p.outdoors = on_rounds or unit(village_seed, citizen, 9) < OUTSIDE_SHARE
	p.yard = spot * (WORK_SPREAD_M / SCATTER_M)
	var work_pos: Vector3 = places[work]["pos"]
	# At work: outdoors, by the street in front of the building; indoors, at its wall nearest to that street when the
	# building's ground is known (else its own point), where they go in and out.
	p.work_at = work_pos
	if streets:
		var street := routes.anchor_of(work, work_pos)
		if p.outdoors:
			p.work_at = street
		elif places[work].has("bounds"):
			p.work_at = CrowdPlaces.entry_toward(places[work]["bounds"], street, work_pos.y)
	var work_spot := p.yard if p.outdoors else Vector3.ZERO
	# The evening is spent at a meeting point of the streets (without streets, around the leisure place).
	var leisure_pos: Vector3 = places[leisure]["pos"]
	var block := CORNERS * (citizen / BLOCK)
	var corner := block + int(unit(village_seed, citizen, 40) * CORNERS)
	if streets:
		leisure_pos = routes.node_at(_corner_node(village_seed, corner, routes), leisure_pos.y)
	p.leisure_stand = leisure_pos
	var group := _corner_spot(village_seed, citizen, corner, 16, routes) if streets else _group_spot(village_seed, citizen, leisure, 16)
	p.chat_a = group[0]
	p.face_a = group[1]
	p.wake = WAKE_HOUR + shift
	p.end = WORK_END_HOUR + shift
	p.sleep = SLEEP_HOUR + shift
	p.door_h = DOOR_S / hour_s(day_s) if has_room else 0.0
	p.to_work = leg_hours(home, p.door, work, p.work_at, routes, day_s)
	p.to_leisure = leg_hours(work, p.work_at, leisure, leisure_pos, routes, day_s)
	p.to_home = leg_hours(leisure, leisure_pos, home, p.door, routes, day_s)
	if rules != null and rules.curfew_hour > 0.0 and p.moves_on and p.lag == 0.0:
		var curfew := rules.curfew_hour - (STRICT_H if strict else 0.0) - brigade_unit(village_seed, citizen, 52) * CURFEW_SPREAD_H
		var soonest := p.end + p.to_leisure + p.to_home + p.door_h + 0.1
		p.sleep = minf(p.sleep, maxf(curfew + citizen % BRIGADE * RANK_S / hour_s(day_s), soonest))
	p.home_at = p.sleep - p.door_h
	p.leave = p.wake + p.door_h + DEPART_DELAY_S / hour_s(day_s)
	p.morning = _leg(home, p.door, work, p.work_at, p.doorstep, work_spot, walk, routes)
	p.evening = _leg(work, p.work_at, leisure, leisure_pos, work_spot, p.chat_a, walk, routes)
	p.back = _leg(leisure, leisure_pos, home, p.door, p.chat_a, p.doorstep, walk, routes)
	if on_rounds:
		_plan_rounds(p, village_seed, beat, work_spot, walk, routes, day_s)
	elif streets:
		_plan_meal(p, village_seed, citizen, places, work_spot, walk, routes, day_s)
	# The evening at leisure: a walk to and fro between the citizen's own leisure place and another place of the village
	# (the route and the pace make the period, rounded so that the citizen is back at the start when the evening ends and
	# sets off home from it). Each walks on their own, so the village's evening is spread along its streets, not gathered.
	var window := (p.home_at - p.to_home) - (p.end + p.to_leisure)
	var other := int(unit(village_seed, citizen, 10) * places.size()) % places.size()
	if other == leisure:
		other = (other + 1) % places.size()
	if window > 0.02:
		var a := leisure_pos
		var b: Vector3 = places[other]["pos"]
		var there := _group_spot(village_seed, citizen, other, 18)
		if streets:
			var next := block + (corner - block + 1 + int(unit(village_seed, citizen, 41) * (CORNERS - 1))) % CORNERS
			b = routes.node_at(_corner_node(village_seed, next, routes), leisure_pos.y)
			there = _corner_spot(village_seed, citizen, next, 18, routes)
			var bar := _building(places, BAR)
			if bar >= 0 and unit(village_seed, citizen, 46) < BAR_SHARE:
				b = routes.anchor_of(bar, places[bar]["pos"])
				there = _spot_before(village_seed, citizen, bar, 47, routes, b)
				other = bar
		p.face_b = there[1]
		var length := routes.route_length(leisure, a, other, b) if streets else a.distance_to(b)
		var per_hour := WALK_SPEED_M_S * hour_s(day_s)
		p.loops = maxi(1, roundi(window * (1.0 - PAUSE_SHARE) / maxf(2.0 * length / per_hour, 0.05)))
		p.stroll = _leg(leisure, a, other, b, p.chat_a, there[0], walk, routes)
	return p


## Where the citizen of [param p] is at [param hour] (0..24, the village's local hour): `{ "activity": Activity,
## "pos": Vector3, "from": int, "to": int, "hidden": bool, "face": Vector3 }` (`face`: where they look, zero when they walk; `aim`: where
## a walker heads, flat;
## `from`/`to`: indices of the places walked between, -1 when
## none; `hidden`: asleep or inside at work, neither drawn nor given a body).
static func at(p: Profile, hour: float) -> Dictionary:
	if not p.has_home:
		return { "activity": Activity.SLEEPING, "pos": Vector3.ZERO, "from": -1, "to": -1, "hidden": true }
	var h := fposmod(hour + p.lag, 24.0)
	if p.move != null:
		return p.move.at(p, h)
	if h < p.wake:
		return _asleep(p)
	if h < p.wake + p.door_h:
		return _step(p.room["room"], p.door, (h - p.wake) / p.door_h, p.home)
	if h < p.leave:
		return _stand(Activity.LEISURE, p.home, p.door + p.doorstep, p.face)
	if h < p.leave + p.to_work:
		return _walk(p.morning, (h - p.leave) / p.to_work)
	if h < p.end:
		if p.canteen >= 0 and h >= p.meal_at:
			var meal := _meal(p, h - p.meal_at)
			if not meal.is_empty():
				return meal
		if p.rounds != null and h >= p.rounds_from:
			return _to_and_fro(p.rounds, (h - p.rounds_from) / ((p.end - p.rounds_from) / p.laps), ROUNDS_PAUSE, Activity.WORKING, p.face, p.face)
		if not p.outdoors:
			return _inside(Activity.WORKING, p.work, p.work_at)
		return _stand(Activity.WORKING, p.work, p.work_at + p.yard, p.face)
	if h < p.end + p.to_leisure:
		return _walk(p.evening, (h - p.end) / p.to_leisure)
	if h < p.home_at - p.to_home:
		if p.stroll == null:
			return _stand(Activity.LEISURE, p.leisure, p.leisure_stand + p.chat_a, p.face_a)
		var from_h := p.end + p.to_leisure
		return _to_and_fro(p.stroll, (h - from_h) / ((p.home_at - p.to_home - from_h) / p.loops), PAUSE_SHARE, Activity.LEISURE,
				p.face_a, p.face_b)
	if h < p.home_at:
		return _walk(p.back, (h - (p.home_at - p.to_home)) / p.to_home)
	if h < p.sleep:
		return _step(p.door, p.room["room"], (h - p.home_at) / p.door_h, p.home)
	return _asleep(p)


## [param x] times the way of [param leg] there and back, with a stop at each end (half of one at the start and at the end),
## [param pause] of the time in all.
static func _to_and_fro(leg: Leg, x: float, pause: float, activity: int, face_a: Vector3, face_b: Vector3) -> Dictionary:
	var there := 1.0 - absf(2.0 * fposmod(x, 1.0) - 1.0)
	var t := (there - pause * 0.5) / (1.0 - pause)
	var out := _walk(leg, t)
	out["activity"] = activity
	if t <= 0.0 or t >= 1.0:
		out["aim"] = Vector3.ZERO
		out["face"] = face_a if t <= 0.0 else face_b
	elif fposmod(x, 1.0) > 0.5:
		out["aim"] = -(out["aim"] as Vector3)
	return out


## The plan of one citizen at [param hour]: their profile and where it puts them, in one go (see at for the answer). Whoever
## asks for many hours of the same citizens keeps the profiles (CrowdSnapshot.plan).
static func plan(village_seed: int, citizen: int, hour: float, places: Array, routes: CrowdRoutes = null,
		day_s: float = DAY_LENGTH_S) -> Dictionary:
	return at(profile(village_seed, citizen, places, routes, day_s), hour)


## Asleep: in the room when the home has some (where nobody sees them), else at the home's own point.
static func _asleep(p: Profile) -> Dictionary:
	var where: Vector3 = p.room["room"] if not p.room.is_empty() else p.home_pos
	return { "activity": Activity.SLEEPING, "pos": where, "from": -1, "to": p.home, "hidden": true }


## The few steps between a room and its door, [param t] of the way (0..1): on the move, between two points.
static func _step(a: Vector3, b: Vector3, t: float, home: int) -> Dictionary:
	return { "activity": Activity.COMMUTING, "pos": a.lerp(b, clampf(t, 0.0, 1.0)), "from": home, "to": home, "hidden": false,
			"aim": Vector3(b.x - a.x, 0.0, b.z - a.z).normalized() }


## Standing at place [param place], at [param where].
static func _stand(activity: int, place: int, where: Vector3, face: Vector3) -> Dictionary:
	return { "activity": activity, "pos": where, "from": -1, "to": place, "hidden": false, "face": face }


## Inside the building of place [param place] (at [param base]): at work, where nobody sees them.
static func _inside(activity: int, place: int, base: Vector3) -> Dictionary:
	return { "activity": activity, "pos": base, "from": -1, "to": place, "hidden": true }


## On the way of [param leg], [param t] of it (0..1): along the streets when there are some, else straight. The citizen's
## leaves the spot they stood at for their own line along the street, then it for the next spot: they never jump where the
## walk meets the stand.
static func _walk(leg: Leg, t: float) -> Dictionary:
	var k := clampf(t, 0.0, 1.0)
	var at := _on_way(leg, k)
	# Where they head: what is a step ahead of them (behind them, at the end).
	var length: float = leg.way["cum"][-1] if not leg.way.is_empty() else leg.a.distance_to(leg.b)
	var step := minf(AIM_M / maxf(length, AIM_M), 1.0)
	var aim := _on_way(leg, k + step) - at if k + step <= 1.0 else at - _on_way(leg, k - step)
	return { "activity": Activity.COMMUTING, "pos": at, "from": leg.from, "to": leg.to, "hidden": false,
			"aim": Vector3(aim.x, 0.0, aim.z).normalized() }


static func _on_way(leg: Leg, k: float) -> Vector3:
	var where := CrowdRoutes.point_on(leg.way, leg.a, leg.b, k) if not leg.way.is_empty() else leg.a.lerp(leg.b, k)
	var spot := leg.line
	if k < leg.ease:
		spot = leg.spot_a.lerp(leg.line, k / leg.ease)
	elif k > 1.0 - leg.ease:
		spot = leg.spot_b.lerp(leg.line, (1.0 - k) / leg.ease)
	return where + spot
