extends CrowdPlan.Move

## The day a convoy of refugees passes (CrowdRules.convoy_at), for those whose place in the village it changes the holder of. Those
## who came with the one before leave their dormitories, queue along the street that ends at the depot, and are gone; then the
## newcomers come out of it in a long file, queue before the municipal services to be given a place, and walk to their bunk. A
## pure function of the village and the hour as the rest of the plan; used by path (no class_name).

## Hour of the village's day they pass at: whoever leaves is gone, whoever comes is not there yet.
const PASSES_H := CrowdRules.CONVOY_HOUR
## Those who leave are in the queue this long (hours) before.
const GATHER_H := 0.35
## The first of the newcomers comes out this long (hours) after.
const LANDED_H := 0.02
## One goes in or out every that many seconds.
const RANK_S := 1.6
## The first at the services waits this long (hours) for them to open.
const REGISTER_H := 0.3
## The queue: this many metres a head (they stand by twos or so), and how wide, as a share of a walker's own line.
const HEAD_M := 0.5
const WIDTH_SHARE := 0.35
const DEPOT := "cargo_depot"
const SERVICES := "municipal_services"


## A walk with a stop in a queue at its end: [member place_k] of the way they stand, until it is their turn at the door.
class Queue:
	extends RefCounted
	var leg: CrowdPlan.Leg = null
	var to := -1
	var from_h := 0.0
	var walk_h := 0.0
	var place_k := 1.0
	var turn_h := 0.0

	## When they reach their place in it, and the door.
	func there_h() -> float:
		return from_h + walk_h * place_k

	func done_h() -> float:
		return turn_h + walk_h * (1.0 - place_k)

	func at(h: float) -> Dictionary:
		if h < there_h():
			return CrowdPlan._walk(leg, (h - from_h) / walk_h)
		if h >= turn_h:
			return CrowdPlan._walk(leg, place_k + (h - turn_h) / walk_h)
		var here := CrowdPlan._walk(leg, place_k)
		return CrowdPlan._stand(CrowdPlan.Activity.LEISURE, to, here["pos"], here["aim"])


var _depot := -1
var _depot_door := Vector3.ZERO
var _out: Queue = null
var _into: Queue = null
var _home: CrowdPlan.Leg = null
var _home_h := 0.0


## Give [param p], the usual day of [param citizen], the day of a convoy instead. [param rank]: their place in the file (0 first) of
## [param count]. False, and nothing changed, without a depot and services to go to, or the time for it.
static func plan(p: CrowdPlan.Profile, village_seed: int, citizen: int, rank: int, count: int, places: Array, routes: CrowdRoutes,
		day_s: float) -> bool:
	var depot := CrowdPlan._building(places, DEPOT)
	var services := CrowdPlan._building(places, SERVICES)
	if not p.has_home or depot < 0 or services < 0 or routes == null or not routes.has_roads():
		return false
	var m := new()
	var each_h := RANK_S / CrowdPlan.hour_s(day_s)
	var line := CrowdPlan.scatter(village_seed, citizen) * (CrowdPlan.WALK_M / CrowdPlan.SCATTER_M) * WIDTH_SHARE
	var street := routes.anchor_of(depot, places[depot]["pos"])
	m._depot = depot
	m._depot_door = CrowdPlaces.entry_toward(places[depot]["bounds"], street, street.y) if places[depot].has("bounds") else street
	var door := m._depot_door - street
	m._out = _queue(p.home, p.door, depot, street, p.doorstep, door, line, rank, routes, day_s)
	m._out.turn_h = PASSES_H - (count - rank) * each_h - m._out.walk_h * (1.0 - m._out.place_k)
	m._out.from_h = PASSES_H - count * each_h - GATHER_H - m._out.walk_h + rank * each_h * 0.5
	var office := routes.anchor_of(services, places[services]["pos"])
	var office_door := Vector3.ZERO
	if places[services].has("bounds"):
		office_door = CrowdPlaces.entry_toward(places[services]["bounds"], office, office.y) - office
	m._into = _queue(depot, street, services, office, door, office_door, line, rank, routes, day_s)
	m._into.from_h = PASSES_H + LANDED_H + rank * each_h
	m._into.turn_h = PASSES_H + LANDED_H + m._into.walk_h + REGISTER_H + rank * each_h
	m._home = CrowdPlan._leg(services, office, p.home, p.door, office_door, p.doorstep, line, routes)
	m._home_h = CrowdPlan.leg_hours(services, office, p.home, p.door, routes, day_s)
	# A day so short that the way takes hours of it, or somebody up too late.
	if m._out.from_h < p.wake + p.door_h or m._out.there_h() > m._out.turn_h or m._into.there_h() > m._into.turn_h:
		return false
	p.move = m
	return true


static func _queue(from: int, a: Vector3, to: int, b: Vector3, spot_a: Vector3, spot_b: Vector3, line: Vector3, rank: int,
		routes: CrowdRoutes, day_s: float) -> Queue:
	var q := Queue.new()
	q.leg = CrowdPlan._leg(from, a, to, b, spot_a, spot_b, line, routes)
	q.to = to
	q.walk_h = CrowdPlan.leg_hours(from, a, to, b, routes, day_s)
	q.place_k = 1.0 - clampf((2.0 + rank * HEAD_M) / maxf(routes.route_length(from, a, to, b), 1.0), 0.0, 0.9)
	return q


## Where they are at [param h]; the day before the convoy is that of who leaves, after it that of who comes.
func at(p: CrowdPlan.Profile, h: float) -> Dictionary:
	if h < p.wake:
		return CrowdPlan._asleep(p)
	if h < p.wake + p.door_h:
		return CrowdPlan._step(p.room["room"], p.door, (h - p.wake) / p.door_h, p.home)
	if h < _out.from_h:
		return CrowdPlan._stand(CrowdPlan.Activity.LEISURE, p.home, p.door + p.doorstep, p.face)
	if h < _out.done_h():
		return _out.at(h)
	if h < _into.from_h:
		return CrowdPlan._inside(CrowdPlan.Activity.LEISURE, _depot, _depot_door)
	if h < _into.done_h():
		return _into.at(h)
	h -= _into.done_h()
	if h < _home_h:
		return CrowdPlan._walk(_home, h / _home_h)
	if h < _home_h + p.door_h:
		return CrowdPlan._step(p.door, p.room["room"], (h - _home_h) / p.door_h, p.home)
	return CrowdPlan._asleep(p)
