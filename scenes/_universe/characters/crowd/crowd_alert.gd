extends RefCounted

## A village's crowd during its storm alarm (VillageAlarm): from the warning on, everyone out of doors runs to the nearest door
## and stays in; once it is over they come out one after the other and walk to where their day has them by then. Pure, like
## the plan it bends: the same alarm, village and citizen give the same run on the server and on every client. Used by path
## (no class_name): CrowdSnapshot.alert.

## The news goes from a few who hear first, one about every NEWS_M, to the others around at this speed (m/s), for NEWS_S at most; each
## takes up to LATE_S more to hear.
const NEWS_M := 45.0
const NEWS_M_S := 9.0
const NEWS_S := 3.5
const LATE_S := 0.7
## What they do then, a share of them each: some run at once, some stay frozen, some start; the others look for what comes. Those who
## were talking with someone urge them, half of the time.
const BOLTS := 0.15
const FREEZES := 0.2
const STARTS := 0.15
## The longest anybody takes to react (s), but for those who linger.
const REACT_S := NEWS_S + LATE_S + 5.5
## One in so many cannot move for much longer (s), and runs in alone when the street is empty: only those with a door this near (m).
const LINGERS := 0.012
const LINGER_S := [25.0, 60.0]
const LINGER_M := 60.0
## Through a door go this many a second; the others wait in front of it, in a half circle of CROWDED_M2 (m2) for each.
const DOOR_A_S := 5.0
const CROWDED_M2 := 0.5
## At a door too many run to, they press through faster, so that its queue lasts about this long (s) at most.
const QUEUE_S := 75.0
## The first THRESHOLD of them stand on the last DOORSTEP_M (m) of the way: the door itself.
const THRESHOLD := 3.0
const DOORSTEP_M := 1.4
## Slower than this (m/s), they wait rather than walk.
const SHUFFLE_M_S := 0.6
## While they wait: the share that urges the others on, and how often the rest look back at the storm (s).
const URGING_SHARE := 0.25
const LOOK_BACK_S := 5.0
## How fast they run (m/s), each at their own pace up to RUN_MORE times it.
const RUN_M_S := 3.0
const RUN_MORE := 1.25
## They come out over this long (s) once it is over.
const RETURN_S := 90.0
## Where a citizen will be this long after coming out is where they first head for (s).
const GUESS_S := 40.0
## And everyone is back to their day after this (s).
const OVER_S := RETURN_S + 400.0
## One in so many falls on the way: held up FALL_S (s), never closer than CLEAR_M to the queue at the door. Those of the nearest
## FRIENDS who come by meanwhile stop to help.
const FALLS := 0.045
const FALL_S := preload("res://scenes/_universe/characters/crowd/crowd_gestures.gd").FALL_S
const CLEAR_M := 3.0
const FRIENDS := 5
const FRIENDS_M := 12.0
## A helper stops this far short of them (m), and lets go this long after they are up (s).
const BESIDE_M := 0.8
const AFTER_S := 0.3
## A fall goes on this far (m) over this long (s).
const TUMBLE_M := 1.0
const TUMBLE_S := 0.7
const _SALT_FALL := 57
const _SALT_LINGER := 59
const _SALT_REACT := 50
const _SALT_PACE := 51
const _SALT_RETURN := 52
const _SALT_NOTICE := 53
const _SALT_MOOD := 54
const _SALT_TURN := 55
const _SALT_NEWS := 56

enum Mood { LOOKS, BOLTS, FREEZES, STARTS, URGES }

## Taking shelter, or coming back.
var out := false
## When that began, and now (s, Globals.reference_time).
var since := 0.0
var now := 0.0
## Where the storm comes from, in the village's frame (flat, unit; zero: unknown). Only for how they look (facing).
var storm := Vector3.ZERO
## How hard the wind blows ahead of it (0..1). Only for how they look (CrowdLooks.clip_of).
var gust := 0.0


## The alert of a village whose alarm is [param alarm] since [param alarm_since], first raised at [param raised] (-1:
## unknown), at time [param time]; null when its people live their day.
static func of(alarm: String, alarm_since: float, raised: float, time: float) -> RefCounted:
	var over := alarm == String(VillageAlarm.OFF)
	if over and (alarm_since <= 0.0 or time - alarm_since > OVER_S):
		return null
	var made: RefCounted = new()
	made.out = over
	made.since = alarm_since if over or raised < 0.0 else raised
	made.now = time
	return made


## What tells one run of the village from the next.
func key() -> String:
	return "%s %f" % ["out" if out else "in", since]


## When citizen [param c] comes out once it is over (s).
func returns(village_seed: int, c: int) -> float:
	return since + CrowdPlan.unit(village_seed, c, _SALT_RETURN) * RETURN_S


## What everyone does at the siren: per citizen [when they hear it (s), when they run (s), when they go through the door (s), their
## pace (m/s), their mood, how many a second go through that door, where they are, the one who falls that they may help (-1: nobody)], or
## null for those
## indoors. [param day_of]: func(c) -> their CrowdPlan.Profile. Worked out once an
## alarm, for all: they queue at the doors.
func schedule(village_seed: int, count: int, day_of: Callable, day_s: float, routes: CrowdRoutes) -> Array:
	var out: Array = []
	out.resize(count)
	var hour := CrowdPlan.hour_at(since, day_s)
	var at_door: Dictionary = {}  # door -> [[arrival, citizen]]
	for c in count:
		var p: CrowdPlan.Profile = day_of.call(c)
		var plan := CrowdPlan.at(p, hour)
		if plan["hidden"]:
			plan = CrowdPlan.at(p, CrowdPlan.hour_at(since + REACT_S, day_s))  # out of their door meanwhile?
			if plan["hidden"]:
				continue
		var heard := since + _news(village_seed, plan["pos"]) + CrowdPlan.unit(village_seed, c, _SALT_NOTICE) * LATE_S
		plan = CrowdPlan.at(p, CrowdPlan.hour_at(heard, day_s))
		var mood := _mood(village_seed, c, plan.get("face", Vector3.ZERO) != Vector3.ZERO and plan["activity"] == CrowdPlan.Activity.LEISURE)
		var slow := CrowdPlan.unit(village_seed, c, _SALT_REACT)
		var loss := 1.6 + slow * slow * 3.0
		match mood:
			Mood.BOLTS: loss = 0.3 + slow * 0.4
			Mood.STARTS: loss = 2.4 + slow
			Mood.FREEZES: loss = 3.0 + slow * 2.5
		var pace := RUN_M_S * lerpf(1.0, RUN_MORE, CrowdPlan.unit(village_seed, c, _SALT_PACE))
		var there: Array = routes.shelters.door_of(plan["pos"]) if routes != null and routes.shelters != null else [-1, 0.0]
		if there[0] >= 0 and there[1] < LINGER_M and CrowdPlan.unit(village_seed, c, _SALT_LINGER) < LINGERS:
			mood = Mood.FREEZES
			loss = lerpf(LINGER_S[0], LINGER_S[1], slow)
		var arrives: float = heard + loss + there[1] / pace
		out[c] = [heard, heard + loss, arrives, pace, mood, DOOR_A_S, plan["pos"], -1]
		if there[0] >= 0:
			(at_door.get_or_add(there[0], []) as Array).append([arrives, c])
	for door: int in at_door:
		var queue: Array = at_door[door]
		queue.sort()
		var flow := maxf(DOOR_A_S, queue.size() / QUEUE_S)
		var free := -INF
		for one: Array in queue:
			free = maxf(one[0], free + 1.0 / flow)
			out[one[1]][2] = free
			out[one[1]][5] = flow
		_befriend(village_seed, queue, out)
	return out


## Who may help whom, among those who run to one door ([param queue]: [arrival, citizen]): written in [param out].
static func _befriend(village_seed: int, queue: Array, out: Array) -> void:
	for one: Array in queue:
		var f: int = one[1]
		if not _falls(village_seed, f):
			continue
		var near: Array = []
		for other: Array in queue:
			var c: int = other[1]
			var d2: float = (out[c][6] as Vector3).distance_squared_to(out[f][6])
			if c != f and d2 < FRIENDS_M * FRIENDS_M and out[c][7] < 0 and not _falls(village_seed, c):
				near.append([d2, c])
		near.sort()
		for k in mini(near.size(), FRIENDS):
			out[near[k][1]][7] = f


static func _falls(village_seed: int, c: int) -> bool:
	return CrowdPlan.unit(village_seed, c, _SALT_FALL) < FALLS


## The fall of citizen [param c] on their way [param leg]: [when (s), how much of the way is left then (m)], or [] when they do not.
static func _fall_of(village_seed: int, c: int, planned: Array, leg: CrowdPlan.Leg) -> Array:
	if not _falls(village_seed, c):
		return []
	var length := _length(leg)
	var left := length * (0.75 - 0.5 * CrowdPlan.unit(village_seed, c, _SALT_FALL + 1))
	var at: float = planned[1] + (length - left) / planned[3]
	return [at, left] if left > _queue_m(maxf(planned[2] - at, 0.0) * planned[5]) + CLEAR_M else []


## How long the news takes to reach [param at] (s): from the nearest of those who hear first.
static func _news(village_seed: int, at: Vector3) -> float:
	var x := floori(at.x / NEWS_M)
	var z := floori(at.z / NEWS_M)
	var nearest := INF
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := ((x + dx) * 73856093) ^ ((z + dz) * 19349663)
			var first := Vector2(x + dx + CrowdPlan.unit(village_seed, key, _SALT_NEWS),
					z + dz + CrowdPlan.unit(village_seed, key, _SALT_NEWS + 1)) * NEWS_M
			nearest = minf(nearest, first.distance_squared_to(Vector2(at.x, at.z)))
	return minf(sqrt(nearest) / NEWS_M_S, NEWS_S)


static func _mood(village_seed: int, c: int, talking: bool) -> Mood:
	var draw := CrowdPlan.unit(village_seed, c, _SALT_MOOD)
	if draw < BOLTS:
		return Mood.BOLTS
	if draw < BOLTS + FREEZES:
		return Mood.FREEZES
	if draw < BOLTS + FREEZES + STARTS:
		return Mood.STARTS
	return Mood.URGES if talking and draw < 0.75 else Mood.LOOKS


## The run of citizen [param c]: [when it starts (s), how long it lasts (s), its way (CrowdPlan.Leg; null: they stay in
## until its end)], then, at the siren, [when they hear it (s), their pace (m/s), their mood, where they turn to look (zero: nowhere),
## when they turn (s), how many a second go through their door, what stops them on the way ([when (s), how long (s), CrowdPlan.Activity,
## where
## they look], [] for nothing)]. Worked out once a run (CrowdSnapshot). [param planned]: theirs of [method schedule] (null: indoors).
## [param fallen]: [citizen, their profile, theirs of the schedule] of the one they may help, or [].
func run_of(village_seed: int, c: int, p: CrowdPlan.Profile, day_s: float, routes: CrowdRoutes, planned: Variant = null,
		fallen: Array = []) -> Array:
	if out:
		return _way_back(returns(village_seed, c), p, day_s, routes)
	if planned == null:
		return [since, 0.0, null]
	var leg := _leg(CrowdPlan.at(p, CrowdPlan.hour_at(planned[0], day_s)), routes)
	if leg == null:
		return [planned[1], 0.0, null]
	var turn := CrowdPlan.unit(village_seed, c, _SALT_TURN)
	var look := Vector3.ZERO
	if storm != Vector3.ZERO and planned[4] != Mood.BOLTS and planned[4] != Mood.URGES:
		look = (storm + Vector3(-storm.z, 0.0, storm.x) * (turn - 0.5) * 0.9).normalized()
	var stop: Array = []
	var fall := _fall_of(village_seed, c, planned, leg)
	if not fall.is_empty():
		stop = [fall[0], FALL_S, CrowdPlan.Activity.FALLEN, Vector3.ZERO]
	elif not fallen.is_empty():
		stop = _help(village_seed, planned, leg, fallen, day_s, routes)
	var lasts := maxf(planned[2] - planned[1], _length(leg) / float(planned[3]) + (stop[1] if not stop.is_empty() else 0.0))
	return [planned[1], maxf(lasts, 0.5), leg, planned[0], planned[3], planned[4], look, float(planned[0]) + 0.3 + turn * 0.9, planned[5],
			stop]


## The stop of one who comes by while [param fallen] is on the ground; [] when they do not.
func _help(village_seed: int, planned: Array, leg: CrowdPlan.Leg, fallen: Array, day_s: float, routes: CrowdRoutes) -> Array:
	var theirs: Array = fallen[2]
	var way := _leg(CrowdPlan.at(fallen[1], CrowdPlan.hour_at(theirs[0], day_s)), routes)
	var fall := _fall_of(village_seed, fallen[0], theirs, way) if way != null else []
	if fall.is_empty():
		return []
	var lies := CrowdPlan._on_way(way, 1.0 - (float(fall[1]) - TUMBLE_M) / _length(way))
	var length := _length(leg)
	var left := float(fall[1]) - TUMBLE_M + BESIDE_M
	if left >= length:
		return []
	var at: float = planned[1] + (length - left) / planned[3]
	var until: float = fall[0] + FALL_S + AFTER_S
	if at < fall[0] or at > until - 0.9:
		return []
	var to := lies - CrowdPlan._on_way(leg, 1.0 - left / length)
	if to.length() > 2.0 * BESIDE_M:
		return []  # another way
	return [at, until - at, CrowdPlan.Activity.HELPING, Vector3(to.x, 0.0, to.z).normalized()]


func _way_back(from: float, p: CrowdPlan.Profile, day_s: float, routes: CrowdRoutes) -> Array:
	var lasts := GUESS_S
	var leg: CrowdPlan.Leg = null
	var needs := 0.0
	# Their day goes on meanwhile: the way to where it has them when they get there, however long that way is.
	for again in 6:
		lasts = maxf(lasts, needs)
		leg = _leg(CrowdPlan.at(p, CrowdPlan.hour_at(from + lasts, day_s)), routes)
		if leg == null:
			return [from, lasts, null]
		needs = maxf(_length(leg) / CrowdPlan.WALK_SPEED_M_S, CrowdPlan.MIN_WALK_S)
		if needs <= lasts:
			break
	# A short way: they come out later, not slower.
	return [from + maxf(lasts - needs, 0.0), minf(needs, lasts), leg]


## Where that citizen is now: their day's answer ([param plan], CrowdPlan.at), or that of their [param run]
## (run_of; null before they set off).
func bend(run: Variant, plan: Dictionary) -> Dictionary:
	if run == null:  # not yet
		return _inside(plan) if out else plan
	var t := (now - float(run[0])) / maxf(float(run[1]), 0.001)
	var leg: CrowdPlan.Leg = run[2]
	if out:
		if t >= 1.0:
			return plan
		if t < 0.0 or leg == null:
			return _inside(plan)
		return CrowdPlan._walk(leg, t)
	if leg == null:
		return plan if t < 0.0 else _inside(plan)
	if t >= 1.0:
		return _inside(plan)
	if t < 0.0:
		return plan if now < float(run[3]) else _at_a_loss(run, plan)
	return _to_the_door(run, t)


## Stopped by the siren, before they run.
func _at_a_loss(run: Array, plan: Dictionary) -> Dictionary:
	var what := CrowdPlan.Activity.ALARMED
	match run[5]:
		Mood.STARTS: what = CrowdPlan.Activity.STARTLED
		Mood.FREEZES: what = CrowdPlan.Activity.FROZEN
		Mood.URGES: what = CrowdPlan.Activity.URGING
	var face: Vector3 = plan.get("face", Vector3.ZERO)
	if run[6] != Vector3.ZERO and now >= float(run[7]):
		face = run[6]
	return { "activity": what, "pos": (run[2] as CrowdPlan.Leg).a, "from": -1, "to": plan["to"], "hidden": false, "face": face }


## On their way in, [param t] of its time (0..1): they run, then wait behind those who go in before them.
func _to_the_door(run: Array, t: float) -> Dictionary:
	var leg: CrowdPlan.Leg = run[2]
	var length := _length(leg)
	var stop: Array = run[9]
	var gone := now - float(run[0])
	var stopped := -1.0  # since when (s)
	var tumbled := 0.0
	if not stop.is_empty() and now >= float(stop[0]):
		var held := minf(now - float(stop[0]), stop[1])
		gone -= held
		if held < float(stop[1]):
			stopped = held
		if stop[2] == CrowdPlan.Activity.FALLEN:
			var u := 1.0 - minf(held / TUMBLE_S, 1.0)
			tumbled = TUMBLE_M * (1.0 - u * u)
	var left := length - float(run[4]) * gone - tumbled
	var before := (1.0 - t) * float(run[1]) * float(run[8])  # how many go in before them
	var circle := sqrt(before * CROWDED_M2 * 2.0 / PI)
	var queue := _queue_m(before)
	if stopped >= 0.0:
		left = maxf(left, queue)  # held where they are, wherever the queue is by then
	var out_now := CrowdPlan._walk(leg, 1.0 - clampf(maxf(left, queue), 0.0, length) / length)
	if stopped >= 0.0:
		out_now["activity"] = stop[2]
		out_now["face"] = stop[3] if stop[3] != Vector3.ZERO else out_now["aim"]
		out_now["aim"] = Vector3.ZERO
		if stop[2] == CrowdPlan.Activity.FALLEN:
			out_now["beat"] = stopped / FALL_S
		return out_now
	if left > queue:
		out_now["aim"] = (out_now["aim"] as Vector3) * 2.0  # a run (CrowdScene's `aim`)
		return out_now
	var speed := float(run[8]) * ((DOORSTEP_M / THRESHOLD if before < THRESHOLD else 0.0) + CROWDED_M2 / (PI * maxf(circle, 0.1)))
	if queue >= length or speed < SHUFFLE_M_S:
		# Some urge those before them; the others look back at the storm now and then, each in their own time.
		var own := (float(run[7]) - float(run[3]) - 0.3) / 0.9  # 0..1, theirs (run_of's `turn`)
		out_now["activity"] = CrowdPlan.Activity.URGING if own > 1.0 - URGING_SHARE else CrowdPlan.Activity.WAITING
		out_now["face"] = out_now["aim"]
		if own <= 1.0 - URGING_SHARE and storm != Vector3.ZERO and fposmod(now / LOOK_BACK_S + own * 7.0, 1.0) < 0.35:
			out_now["face"] = storm
		out_now["aim"] = Vector3.ZERO
	return out_now


## How far from the door one waits (m) with [param before] people to go in first: as far as they fill a half circle.
static func _queue_m(before: float) -> float:
	return minf(before / THRESHOLD, 1.0) * DOORSTEP_M + sqrt(before * CROWDED_M2 * 2.0 / PI)


static func _inside(plan: Dictionary) -> Dictionary:
	return { "activity": plan["activity"], "pos": plan["pos"], "from": -1, "to": plan["to"], "hidden": true }


## The way between the nearest door and where [param plan] (CrowdPlan.at) has them; null for those indoors, or with no door to go to.
func _leg(plan: Dictionary, routes: CrowdRoutes) -> CrowdPlan.Leg:
	if plan["hidden"] or routes == null or routes.shelters == null:
		return null
	var way: Dictionary = routes.shelters.way_out(plan["pos"]) if out else routes.shelters.way_in(plan["pos"])
	if way.is_empty():
		return null
	var leg := CrowdPlan.Leg.new()
	leg.way = way
	leg.a = way["points"][0]
	leg.b = way["points"][-1]
	leg.ease = 0.02
	return leg


static func _length(leg: CrowdPlan.Leg) -> float:
	return leg.way["cum"][-1]
