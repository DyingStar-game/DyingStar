extends CrowdPlan.Move

## The day a convoy of refugees passes (CrowdRules.convoy_at), for those whose place in the village it changes the holder of. Those
## who came with the one before leave their dormitory together, wait in front of the depot, and are gone; then the newcomers come
## out of it in a long file, wait before the municipal services to be given a place, and walk to their bunk. A pure function of the
## village and the hour as the rest of the plan; used by path (no class_name).

## Hour of the village's day they pass at: whoever leaves is gone, whoever comes is not there yet.
const PASSES_H := CrowdRules.CONVOY_HOUR
## Those who leave set off this long (hours) before, but for their walk; the last wait before the depot.
const GATHER_H := 0.35
## The first of the newcomers comes out this long (hours) after, one every RANK_S (s) behind the other.
const LANDED_H := 0.05
const RANK_S := 1.6
## The time (hours) each waits before the services.
const REGISTER_H := 0.3
const DEPOT := "cargo_depot"
const SERVICES := "municipal_services"

var _depot := -1
var _depot_door := Vector3.ZERO
var _waits_at := Vector3.ZERO
var _faces := Vector3.ZERO
var _step_h := 0.0
var _out: CrowdPlan.Leg = null
var _out_at := 0.0
var _out_h := 0.0
var _gone_at := 0.0
var _services := -1
var _queue_at := Vector3.ZERO
var _queue_faces := Vector3.ZERO
var _into: CrowdPlan.Leg = null
var _into_at := 0.0
var _into_h := 0.0
var _home: CrowdPlan.Leg = null
var _home_at := 0.0
var _home_h := 0.0


## Give [param p], the usual day of [param citizen], the day of a convoy instead. [param rank]: their place in the file (0 first).
## False, and nothing changed, without a depot and services to go to, or the time for it.
static func plan(p: CrowdPlan.Profile, village_seed: int, citizen: int, rank: int, places: Array, routes: CrowdRoutes, day_s: float) -> bool:
	var depot := CrowdPlan._building(places, DEPOT)
	var services := CrowdPlan._building(places, SERVICES)
	if not p.has_home or depot < 0 or services < 0 or routes == null or not routes.has_roads():
		return false
	var m := new()
	var hour := CrowdPlan.hour_s(day_s)
	var line := CrowdPlan.scatter(village_seed, citizen) * (CrowdPlan.WALK_M / CrowdPlan.SCATTER_M)
	var street := routes.anchor_of(depot, places[depot]["pos"])
	var spot := CrowdPlan._spot_before(village_seed, citizen, depot, 60, routes, places[depot]["pos"])
	m._depot = depot
	m._depot_door = CrowdPlaces.entry_toward(places[depot]["bounds"], street, street.y) if places[depot].has("bounds") else street
	m._waits_at = street + (spot[0] as Vector3)
	m._faces = spot[1]
	m._step_h = maxf(m._waits_at.distance_to(m._depot_door) / (CrowdPlan.WALK_SPEED_M_S * hour), 0.001)
	m._out = CrowdPlan._leg(p.home, p.door, depot, street, p.doorstep, spot[0], line, routes)
	m._out_h = CrowdPlan.leg_hours(p.home, p.door, depot, street, routes, day_s)
	m._out_at = maxf(PASSES_H - GATHER_H - m._out_h - m._step_h + rank * RANK_S / hour * 0.5, p.wake + p.door_h)
	m._gone_at = maxf(PASSES_H - m._step_h * 2.0, m._out_at + m._out_h)
	var office := routes.anchor_of(services, places[services]["pos"])
	var queue := CrowdPlan._spot_before(village_seed, citizen, services, 62, routes, places[services]["pos"])
	m._services = services
	m._queue_at = office + (queue[0] as Vector3)
	m._queue_faces = queue[1]
	m._into = CrowdPlan._leg(depot, street, services, office, m._depot_door - street, queue[0], line, routes)
	m._into_h = CrowdPlan.leg_hours(depot, street, services, office, routes, day_s)
	m._into_at = PASSES_H + LANDED_H + rank * RANK_S / hour
	m._home = CrowdPlan._leg(services, office, p.home, p.door, queue[0], p.doorstep, line, routes)
	m._home_h = CrowdPlan.leg_hours(services, office, p.home, p.door, routes, day_s)
	m._home_at = m._into_at + m._into_h + REGISTER_H
	if m._gone_at + m._step_h > m._into_at:
		return false  # a day so short that the way there takes hours of it
	p.move = m
	return true


## Where they are at [param h]; the day before the convoy is that of who leaves, after it that of who comes.
func at(p: CrowdPlan.Profile, h: float) -> Dictionary:
	if h < p.wake:
		return CrowdPlan._asleep(p)
	if h < p.wake + p.door_h:
		return CrowdPlan._step(p.room["room"], p.door, (h - p.wake) / p.door_h, p.home)
	if h < _out_at:
		return CrowdPlan._stand(CrowdPlan.Activity.LEISURE, p.home, p.door + p.doorstep, p.face)
	if h < _out_at + _out_h:
		return CrowdPlan._walk(_out, (h - _out_at) / _out_h)
	if h < _gone_at:
		return CrowdPlan._stand(CrowdPlan.Activity.LEISURE, _depot, _waits_at, _faces)
	if h < _gone_at + _step_h:
		return CrowdPlan._step(_waits_at, _depot_door, (h - _gone_at) / _step_h, _depot)
	if h < _into_at:
		return CrowdPlan._inside(CrowdPlan.Activity.LEISURE, _depot, _depot_door)
	if h < _into_at + _into_h:
		return CrowdPlan._walk(_into, (h - _into_at) / _into_h)
	if h < _home_at:
		return CrowdPlan._stand(CrowdPlan.Activity.LEISURE, _services, _queue_at, _queue_faces)
	if h < _home_at + _home_h:
		return CrowdPlan._walk(_home, (h - _home_at) / _home_h)
	if h < _home_at + _home_h + p.door_h:
		return CrowdPlan._step(p.door, p.room["room"], (h - _home_at - _home_h) / p.door_h, p.home)
	return CrowdPlan._asleep(p)
