class_name CrowdRules
extends RefCounted

## What the simulator decides of a village's life and every machine must know alike to draw the same people: how long the
## itinerant workers stay, whom the transfers spare, the curfew, an officer's inspection, a convoy of refugees. The server reads it with the
## crowd's facts and replicates it as one short string (CrowdSnapshot.PROP_RULES); nothing else is sent: who is there on
## which day is worked out from it and the shared clock.

## A citizen is a place in the village (a bunk, a work post: 0..size-1) and whoever holds it now. The one who holds place 17
## for the n-th time is number n * PLACES + 17: their name, colours, size and memories go by that number, their day by the place.
const PLACES := 100000
## Hour of the village's day a convoy passes at.
const CONVOY_HOUR := 10.0

## Real days an itinerant worker stays at most (0: nobody is ever transferred).
var transfer_days := 0.0
## Hour of the village's day the itinerant workers are home by (0: no curfew).
var curfew_hour := 0.0
## Hours the village's day is moved on by, to look at another one (tests, filming); the sky stays as it is.
var hour_shift := 0.0
## An officer's inspection, from and to (unix seconds; to 0: none in sight). It bears on the citizens' whole days that start in it.
var inspection_from := 0.0
var inspection_to := 0.0
## Shares of the workers and foremen among those at the production (CrowdStatus): they hold their post, the others move on.
var settled_share := float(CrowdStatus.AT_PRODUCTION[CrowdStatus.WORKER]) + float(CrowdStatus.AT_PRODUCTION[CrowdStatus.FOREMAN])
## The last convoy of refugees or the next one: a moment (unix seconds; 0: none) of the day it passes on, its rank, and the share
## of the production's posts it changes the people of (they came with the one before, and leave with it).
var convoy_at := 0.0
var convoy_number := 0
var convoy_share := 0.0
## Place -> the citizen who holds it for good (they count for players).
var kept: Dictionary = {}


## The place of citizen [param citizen]. Pure.
static func place_of(citizen: int) -> int:
	return citizen % PLACES


## From the simulator's facts of a village. An older simulator says nothing of it: no rule. Pure.
static func from_facts(facts: Dictionary) -> CrowdRules:
	var out := CrowdRules.new()
	out.transfer_days = clampf(_number(facts.get("transferDays")), 0.0, 3650.0)
	out.curfew_hour = clampf(_number(facts.get("curfewHour")), 0.0, 24.0)
	out.hour_shift = clampf(_number(facts.get("hourShift")), -24.0, 24.0)
	var statuses := CrowdStatus.shares_from(facts.get("statuses"))
	out.settled_share = snappedf(float(statuses[CrowdStatus.WORKER]) + float(statuses[CrowdStatus.FOREMAN]), 0.0001)
	var events: Variant = facts.get("events")
	var inspection: Variant = (events as Dictionary).get("inspection") if events is Dictionary else null
	if inspection is Array and (inspection as Array).size() == 2:
		out.inspection_from = _number(inspection[0])
		out.inspection_to = _number(inspection[1])
	var convoy: Variant = (events as Dictionary).get("convoy") if events is Dictionary else null
	if convoy is Dictionary:
		out.convoy_at = maxf(_number(convoy.get("at")), 0.0)
		out.convoy_number = maxi(int(_number(convoy.get("number"))), 1)
		out.convoy_share = snappedf(clampf(_number(convoy.get("share")), 0.0, 1.0), 0.0001)
	var said: Variant = facts.get("kept")
	out._keep(said if said is Array else [])
	return out


static func _number(v: Variant) -> float:
	return float(v) if (v is float or v is int) and is_finite(float(v)) else 0.0


## The last to hold a place is the one who keeps it.
func _keep(citizens: Array) -> void:
	for c: Variant in citizens:
		var citizen := int(_number(c))
		if citizen >= 0:
			kept[place_of(citizen)] = maxi(citizen, int(kept.get(place_of(citizen), 0)))


func to_wire() -> String:
	var who: Array = kept.values()
	who.sort()
	return ";".join([String.num(transfer_days, 3), String.num(curfew_hour, 2), String.num(settled_share, 4), str(int(inspection_from)),
			str(int(inspection_to)), ",".join(who.map(func(c: int) -> String: return str(c))), String.num(hour_shift, 2),
			str(int(convoy_at)), str(convoy_number), String.num(convoy_share, 4)])


## [member hour_shift] alone, read at every look. Pure.
static func hour_shift_of(wire: String) -> float:
	return wire.get_slice(";", 6).to_float()


static func from_wire(wire: String) -> CrowdRules:
	var out := CrowdRules.new()
	var parts := wire.split(";")
	if parts.size() != 10:
		return out
	out.transfer_days = parts[0].to_float()
	out.curfew_hour = parts[1].to_float()
	out.settled_share = parts[2].to_float()
	out.inspection_from = parts[3].to_float()
	out.inspection_to = parts[4].to_float()
	out._keep(Array(parts[5].split(",", false)).map(func(c: String) -> int: return c.to_int()))
	out.hour_shift = parts[6].to_float()
	out.convoy_at = parts[7].to_float()
	out.convoy_number = parts[8].to_int()
	out.convoy_share = parts[9].to_float()
	return out


## The days of citizens that started at [param day_start] (unix s) are under inspection.
func is_strict(day_start: float) -> bool:
	return inspection_to > 0.0 and day_start >= inspection_from and day_start < inspection_to


## Which of their days (since the epoch) somebody whose hours are [param lag] ahead of the village's is living at
## [param reference] (CrowdSnapshot.reference). It starts at their own midnight: they are asleep, nobody sees it. Pure.
static func day_of(reference: float, day_s: float, lag: float) -> int:
	return floori(reference / day_s + lag / 24.0)


static func start_of(day: int, day_s: float, lag: float) -> float:
	return (day - lag / 24.0) * day_s


## Whether whoever holds [param place] came with a convoy and leaves with the next: the uppermost of the refugees' draws
## (CrowdStatus.of), among those who live by day ([param lag]). Pure.
func comes_by_convoy(village_seed: int, place: int, moves_on: bool, lag: float) -> bool:
	return (convoy_at > 0.0 and moves_on and lag == 0.0
			and CrowdPlan.unit(village_seed, place, CrowdStatus.SALT_STATUS) >= 1.0 - convoy_share)


## The day of the village the convoy passes on, its sun [param sun_s] ahead of the shared time.
func convoy_day(sun_s: float, day_s: float) -> int:
	return day_of(convoy_at + sun_s, day_s, 0.0)


## Whether the convoy has passed at [param reference] (CrowdSnapshot.reference).
func has_passed(reference: float, sun_s: float, day_s: float) -> bool:
	return convoy_at > 0.0 and reference >= (convoy_day(sun_s, day_s) + CONVOY_HOUR / 24.0) * day_s


## Who holds the place [param place] of [method comes_by_convoy]: whom the last convoy that [param passed] brought.
func newcomer(place: int, passed: bool) -> int:
	return place + PLACES * (convoy_number if passed else convoy_number - 1)


## Who holds the place [param place] on [param day]. [param moves_on]: the post is one of those people are transferred from
## (CrowdStatus.moves_on). One in so many leaves each night, never the whole village at once.
func holder(village_seed: int, place: int, moves_on: bool, day: int, day_s: float) -> int:
	if kept.has(place):
		return kept[place]
	if not moves_on or transfer_days <= 0.0:
		return place
	var stay := maxi(1, roundi(transfer_days * 86400.0 / day_s))
	return place + PLACES * ((day + int(CrowdPlan.unit(village_seed, place, 51) * stay)) / stay)
