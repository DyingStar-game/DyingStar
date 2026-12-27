class_name CrowdSnapshot
extends RefCounted

## What a village's background crowd is made of, as the simulator states it at one step: the seed the identities
## are drawn from, how many citizens (numbered 0..size-1) and the step (`revision`) the figures belong to.
##
## Everyone who draws or collides with the crowd MUST hold the same snapshot: the same seed and size give, through
## [CrowdPlan], the same citizens in the same places on every machine. The simulator publishes it in one consistent
## reading (`GET /api/internal/villages/{id}/population`); the game SERVER is the one that reads it and hands it to
## the clients, because the server is who places the collision bodies -- a client that asked the service on its own
## could hold the next step's figures and draw someone the server has no body for. A citizen's number is stable:
## when the size changes only the tail comes or goes, never an identity.

## How many citizens are drawn (and given a body) when the simulator gives no budget for the village.
const DEFAULT_DRAW_CAP := 300

## The village's POI uuid.
var village_id: String = ""
## The simulator's `identitySeed` (a string): [method CrowdPlan.seed_of] turns it into the integer every plan hashes.
var identity_seed: String = ""
## Background citizens: numbered 0..size-1.
var size: int = 0
## The most of them a client draws (the simulator's `crowd_draw_cap` for the village): a display budget, not part
## of who the citizens are. 0 = the client's own default.
var draw_cap: int = 0
## Shares of the statuses among those at the village's production (CrowdStatus). Only the server reads it, for a citizen it
## lends: not on the wire.
var statuses: Dictionary = CrowdStatus.AT_PRODUCTION
## What the simulator decides of their life (transfers, curfew, inspection).
var rules := CrowdRules.new()
## Who heads a company of the power and lives here: `{ "id": corporation, "n": its name, "t": their title }`, then who holds an
## office of the village (`"f": true`, "id" its political entity, "n" its name); the server gives each a citizen
## (CrowdBorrowServer). Until when (unix s) the village talks of the convoy of refugees, whether the site lacks goods to work.
## Only the server reads them: not on the wire.
var heads: Array = []
var convoy_talk_to := 0.0
var work_is_short := false
## The time the day is read at, which whoever looks sets before a look: which day it is, 0: day zero. That of the village's sun
## (PoiVillages.crowd_time), [member sun_s] ahead of the shared time (Globals.reference_time).
var reference := 0.0
var sun_s := 0.0
## The simulation step of these figures (0 while the engine is off: nothing moves).
var revision: int = 0
## Length of the village's day (s): the planet's (PoiVillages.crowd_day_length_s). Not on the wire: each machine reads its
## own planet, which is the same one. Set by whoever holds the snapshot before asking for plans.
var day_s: float = CrowdPlan.DAY_LENGTH_S
## The ground they walk on (null: flat). Not on the wire either: the same terrain on each machine.
var ground: CrowdGround = null
## The village's storm alarm bends its people's day (null: no alarm). Not on the wire: each machine makes it from the
## village's replicated alarm. Set between two looks, never during one.
const Alert := preload("res://scenes/_universe/characters/crowd/crowd_alert.gd")
var alert: Alert = null
var _runs: Array = []
var _runs_key := ""
var _runs_to := -INF
var _schedule: Array = []  # CrowdSnapshot.Alert.schedule
const RUNS_AHEAD_S := 0.6
const Convoy := preload("res://scenes/_universe/characters/crowd/crowd_convoy.gd")


## A snapshot from the simulator's answer ([param facts]: the village population facts), or null when it is not one:
## no village, no seed, a negative figure.
static func from_facts(facts: Variant) -> CrowdSnapshot:
	if not facts is Dictionary:
		return null
	var d: Dictionary = facts
	var village: String = str(d.get("villageId", ""))
	var identity: String = str(d.get("identitySeed", ""))
	var crowd: Variant = d.get("crowd")
	var rev: Variant = d.get("revision")
	if village == "" or identity == "" or not (crowd is int or crowd is float) or not (rev is int or rev is float):
		return null
	if int(crowd) < 0 or int(rev) < 0:
		return null
	var out := CrowdSnapshot.new()
	out.village_id = village
	out.identity_seed = identity
	out.size = int(crowd)
	out.revision = int(rev)
	out.draw_cap = maxi(0, int(d.get("drawCap", 0)))
	out.statuses = CrowdStatus.shares_from(d.get("statuses"))
	out.rules = CrowdRules.from_facts(d)
	var said: Variant = d.get("heads")
	for head: Variant in said if said is Array else []:
		if head is Dictionary and head.has("corporationId"):
			out.heads.append({ "id": str(head["corporationId"]), "n": str(head.get("name", "")), "t": str(head.get("title", "")) })
	var officers: Variant = d.get("officers")
	for officer: Variant in officers if officers is Array else []:
		if officer is Dictionary and officer.has("entityId"):
			out.heads.append({ "id": str(officer["entityId"]), "n": str(officer.get("name", "")), "t": str(officer.get("title", "")),
					"f": true })
	out.work_is_short = bool(d.get("workIsShort", false))
	var events: Variant = d.get("events")
	var convoy: Variant = (events as Dictionary).get("convoy") if events is Dictionary else null
	out.convoy_talk_to = CrowdRules._number((convoy as Dictionary).get("until")) if convoy is Dictionary else 0.0
	return out


## The properties a village replicates (items_def/poi_village_def.json, channel 6: to the clients and servers
## near it, once a second at most, and only what changed): the seed, the size, the rules. About 100 bytes. The revision
## orders the snapshots on the SERVER (it never goes back to an older one); a client has no use for it. Sent when
## the size changes and to whoever comes within range of the village, never on a timer of its own.
const PROP_SEED := "crowd_seed"
const PROP_SIZE := "crowd_size"
const PROP_CAP := "crowd_cap"
const PROP_RULES := "crowd_rules"
## The citizens lent to a talking NPC ("3,17", CrowdBorrows.held_wire): replicated apart, it changes with each talk.
const PROP_HELD := "crowd_held"


func to_wire() -> Dictionary:
	return { PROP_SEED: identity_seed, PROP_SIZE: size, PROP_CAP: draw_cap, PROP_RULES: rules.to_wire() }


## A snapshot of [param village] from the properties [method to_wire] sent (revision 0: it does not know it).
static func from_wire(village: String, wire: Dictionary) -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.village_id = village
	out.identity_seed = str(wire.get(PROP_SEED, ""))
	out.size = maxi(0, int(wire.get(PROP_SIZE, 0)))
	out.draw_cap = maxi(0, int(wire.get(PROP_CAP, 0)))
	out.rules = CrowdRules.from_wire(str(wire.get(PROP_RULES, "")))
	return out


## Whether [param wire] says something a holder of this snapshot does not know yet.
func differs_from_wire(wire: Dictionary) -> bool:
	return (str(wire.get(PROP_SEED, "")) != identity_seed or int(wire.get(PROP_SIZE, 0)) != size
			or int(wire.get(PROP_CAP, 0)) != draw_cap or str(wire.get(PROP_RULES, "")) != rules.to_wire())


## The snapshot as a plain dictionary (what every machine shares), for the server's own bookkeeping, and back.
func to_dict() -> Dictionary:
	return { "village_id": village_id, "identity_seed": identity_seed, "size": size, "revision": revision, "draw_cap": draw_cap,
			"rules": rules.to_wire() }


static func from_dict(d: Dictionary) -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.village_id = str(d.get("village_id", ""))
	out.identity_seed = str(d.get("identity_seed", ""))
	out.size = maxi(0, int(d.get("size", 0)))
	out.revision = maxi(0, int(d.get("revision", 0)))
	out.draw_cap = maxi(0, int(d.get("draw_cap", 0)))
	out.rules = CrowdRules.from_wire(str(d.get("rules", "")))
	return out


## How many of the crowd are drawn, and so have a body: the simulator's budget, else [constant DEFAULT_DRAW_CAP], never
## more than the crowd. The citizens are numbered 0..drawn()-1 whoever asks, client or server.
func drawn() -> int:
	return mini(size, draw_cap if draw_cap > 0 else DEFAULT_DRAW_CAP)


## The integer every [CrowdPlan] of this village hashes.
func village_seed() -> int:
	return CrowdPlan.seed_of(identity_seed)


## The plan of citizen [param citizen] (0..size-1) at [param hour] (0..24) over the village's [param places], along
## its streets when [param routes] has some. An empty plan (the origin, sleeping) for a number the crowd does not have.
func plan(citizen: int, hour: float, places: Array, routes: CrowdRoutes = null) -> Dictionary:
	if citizen < 0 or citizen >= size:
		return { "activity": CrowdPlan.Activity.SLEEPING, "pos": Vector3.ZERO, "from": -1, "to": -1, "hidden": true }
	var day := CrowdPlan.at(_today(citizen, places, routes), hour)
	if alert == null:
		return day
	return alert.bend(_runs[citizen], day) if _runs_key == alert.key() and citizen < _runs.size() else day


## Whether the runs of all those who have set off by now are known.
func _has_runs() -> bool:
	return alert == null or (_runs_key == alert.key() and _runs.size() >= drawn() and _runs_to >= alert.now)


## Work out the run of each one shortly before they set off, a few at each look (one thread: CrowdScene, before a look). All at
## once held the whole crowd still for half a second.
func prepare_runs(places: Array, routes: CrowdRoutes) -> void:
	if _has_runs() or places.is_empty():
		return
	if _runs_key != alert.key() or _runs.size() < drawn():
		_runs = []
		_runs.resize(drawn())
		_runs_key = alert.key()
		_schedule = []
	if routes != null and routes.shelters != null:
		routes.shelters.build(places, routes)
	if not alert.out and _schedule.is_empty():
		_schedule = alert.schedule(_seed_hash, _runs.size(), _today.bind(places, routes), day_s, routes)
	_runs_to = alert.now + RUNS_AHEAD_S
	for c in _runs.size():
		if _runs[c] != null:
			continue
		var planned: Variant = null if alert.out else _schedule[c]
		var from: float = alert.returns(_seed_hash, c) if alert.out else (alert.since if planned == null else planned[0])
		if from <= _runs_to:
			var fallen: Array = []
			if planned != null and planned[7] >= 0:
				fallen = [planned[7], _today(planned[7], places, routes), _schedule[planned[7]]]
			_runs[c] = alert.run_of(_seed_hash, c, _today(c, places, routes), day_s, routes, planned, fallen)


## The citizens' profiles, kept while the village's places, streets and day stay the ones they were made with.
var _profiles: Array[CrowdPlan.Profile] = []
var _made_places: Array = []
var _made_routes: CrowdRoutes = null
var _made_day_s := 0.0
var _made_seed := ""
var _made_rules := ""
## The same people's days under inspection (rules.is_strict), empty when none is in sight.
var _strict: Array[CrowdPlan.Profile] = []
## Place -> its day when a convoy passes (crowd_convoy.gd), for those whose people it changes; worked out with the days.
var _movers: Dictionary = {}
var _movers_known := false
var _seed_hash := 0


## Every citizen before this one has their day (written last, by know_days: a reader of it alone needs no lock).
var _known_to := 0
var _preparing := -1


## Whether everyone's day over [param places] and [param routes] is worked out; if not, a worker starts on it (once). For who
## looks from the main thread (the server's bodies): hundreds of days at once would stall it.
func is_prepared(places: Array, routes: CrowdRoutes) -> bool:
	if _preparing >= 0:
		if not WorkerThreadPool.is_task_completed(_preparing):
			return false
		PerfTasks.wait(_preparing, "crowd_snapshot")
		_preparing = -1
	if has_days(places, routes):
		return true
	if drawn() == 0 or places.is_empty():
		return true
	_preparing = PerfTasks.add_task("crowd:days", CrowdScene.prepare.bind(self, places, routes), false, "CrowdSnapshot")
	return false


## Take over the days [param older] worked out: a citizen's does not depend on the size of the crowd nor on the step.
func adopt(older: CrowdSnapshot) -> void:
	if older == null or older == self or older.identity_seed != identity_seed:
		return
	_profiles = older._profiles.duplicate()
	_made_places = older._made_places
	_made_routes = older._made_routes
	_made_day_s = older._made_day_s
	_made_seed = older._made_seed
	_made_rules = older._made_rules
	_strict = older._strict.duplicate()
	_movers = older._movers
	_movers_known = older._movers_known and older.drawn() == drawn()
	_seed_hash = older._seed_hash
	_known_to = older._known_to


## Whether everyone's day over [param places] and [param routes] is worked out: plan then only reads (several threads may).
func has_days(places: Array, routes: CrowdRoutes) -> bool:
	return _is_made_with(places, routes) and _known_to >= drawn() and _movers_known and _profiles.size() >= size


## Work out everyone's day. One thread at a time, and no other looks at this crowd before has_days says so
## (CrowdScene.prepare holds the lock).
func know_days(places: Array, routes: CrowdRoutes) -> void:
	for c in drawn():
		_profile(c, places, routes)
		if not _strict.is_empty():
			_strict_profile(c)
	_know_movers()
	_known_to = drawn()


## In the file, the nearest numbers follow each other: a brigade leaves its dormitory, and comes, together.
func _know_movers() -> void:
	var file := PackedInt32Array()
	for c in drawn():
		if rules.comes_by_convoy(_seed_hash, c, _profiles[c].moves_on, _profiles[c].lag):
			file.append(c)
	var movers := {}
	for rank in file.size():
		var day := CrowdPlan.profile(_seed_hash, file[rank], _made_places, _made_routes, day_s, rules)
		if Convoy.plan(day, _seed_hash, file[rank], rank, file.size(), _made_places, _made_routes, day_s):
			movers[file[rank]] = day
	_movers = movers
	_movers_known = true


func _is_made_with(places: Array, routes: CrowdRoutes) -> bool:
	return (drawn() > 0 and is_same(places, _made_places) and routes == _made_routes and day_s == _made_day_s
			and identity_seed == _made_seed and _rules_key() == _made_rules)


## What of the rules the days depend on.
func _rules_key() -> String:
	return "%s;%s;%s;%s" % [rules.curfew_hour, rules.settled_share, rules.inspection_to > 0.0,
			rules.convoy_share if rules.convoy_at > 0.0 else 0.0]


func _profile(citizen: int, places: Array, routes: CrowdRoutes) -> CrowdPlan.Profile:
	if not _is_made_with(places, routes):
		_made_places = places
		_made_routes = routes
		_made_day_s = day_s
		_made_seed = identity_seed
		_made_rules = _rules_key()
		_strict.clear()
		_movers = {}
		_movers_known = false
		if rules.inspection_to > 0.0:
			_strict.resize(size)
		_seed_hash = village_seed()
		_profiles.clear()
		_known_to = 0
		_profiles.resize(size)
	if _profiles.size() < size:
		_profiles.resize(size)
	var p := _profiles[citizen]
	if p == null:
		p = CrowdPlan.profile(_seed_hash, citizen, places, routes, day_s, rules)
		_profiles[citizen] = p
	return p


func _strict_profile(citizen: int) -> CrowdPlan.Profile:
	if _strict.size() < size:
		_strict.resize(size)
	if _strict[citizen] == null:
		_strict[citizen] = CrowdPlan.profile(_seed_hash, citizen, _made_places, _made_routes, day_s, rules, true)
	return _strict[citizen]


func set_time(village_time: float, shared_time: float) -> void:
	reference = village_time
	sun_s = village_time - shared_time


## Whether the convoys change who holds the place [param citizen] (days known): not of one who is kept.
func is_mover(citizen: int) -> bool:
	return _movers.has(citizen) and not rules.kept.has(citizen)


## Those who leave with the convoy or come with it, on the day it passes: place -> day.
func movers_today() -> Dictionary:
	return _movers if rules.convoy_at > 0.0 and CrowdRules.day_of(reference, day_s, 0.0) == rules.convoy_day(sun_s, day_s) else {}


## The day [param citizen] is living: under inspection, or when a convoy passes for them, it is another one.
func _today(citizen: int, places: Array, routes: CrowdRoutes) -> CrowdPlan.Profile:
	var p := _profile(citizen, places, routes)
	if is_mover(citizen) and not movers_today().is_empty():
		return _movers[citizen]
	if _strict.is_empty() or not rules.is_strict(
			CrowdRules.start_of(CrowdRules.day_of(reference, day_s, p.lag), day_s, p.lag) - sun_s):
		return p
	return _strict_profile(citizen)


## The day of [param citizen] now ([method CrowdPlan.profile]). One thread at a time, as know_days.
func day_plan(citizen: int, places: Array, routes: CrowdRoutes) -> CrowdPlan.Profile:
	return _today(citizen, places, routes)


## Who holds the place [param citizen] now: the number their name, colours and memories go by (CrowdRules.PLACES).
func holder(citizen: int, places: Array, routes: CrowdRoutes) -> int:
	var p := _profile(citizen, places, routes)
	if is_mover(citizen):
		return rules.newcomer(citizen, rules.has_passed(reference, sun_s, day_s))
	return rules.holder(_seed_hash, citizen, p.moves_on, CrowdRules.day_of(reference, day_s, p.lag), day_s)


var _holders := PackedInt32Array()
var _holders_of := []


## [method holder] of everyone drawn. The same array until somebody may have changed. One thread at a time, days known.
func holders(places: Array, routes: CrowdRoutes) -> PackedInt32Array:
	var key := [floori(2.0 * reference / day_s), rules.has_passed(reference, sun_s, day_s), drawn(), rules.to_wire(), identity_seed]
	if _holders_of != key:
		var out := PackedInt32Array()
		out.resize(drawn() if not places.is_empty() else 0)
		for c in out.size():
			out[c] = holder(c, places, routes)
		_holders = out
		_holders_of = key
	return _holders


## Whether [param other] is the very same crowd (same village, seed, size and step).
func same_as(other: CrowdSnapshot) -> bool:
	return (other != null and village_id == other.village_id and identity_seed == other.identity_seed
			and size == other.size and revision == other.revision and draw_cap == other.draw_cap and rules.to_wire() == other.rules.to_wire())
