class_name CrowdStatus
extends RefCounted

## What each citizen of a village is in ARES's order (the narrative documentation: itinerant workers are more than eight
## in ten, one guard for fifty inhabitants), and which of them hold the few posts of the village's services. Drawn from
## the village's seed and their number alone, like the rest of their life (CrowdPlan): nothing is stored nor sent.

const ITINERANT := "itinerant"
const REFUGEE := "refugee"
const WORKER := "worker"
const FOREMAN := "foreman"
const GUARD := "guard"
const EXECUTIVE := "executive"

## The posts of the services: scene of the building -> [share of the village working there, their status]. Everybody else
## works at the village's production (the mine, the depot, the garage), brigade by brigade.
const POSTS := {
	"guard_post": [0.015, GUARD],
	"security_fire_station": [0.005, GUARD],
	"infirmary": [0.006, WORKER],
	"canteen": [0.012, WORKER],
	"bar": [0.004, WORKER],
	"retail_shop": [0.006, WORKER],
	"school": [0.004, WORKER],
	"municipal_services": [0.008, WORKER],
	"town_hall": [0.005, EXECUTIVE],
	"geology_department": [0.004, EXECUTIVE],
	"mine_administration": [0.008, EXECUTIVE],
}
## Of those at the production: who is not an itinerant worker, when the simulator does not say (it decides: a village that
## takes refugees in has more of them).
const AT_PRODUCTION := { REFUGEE: 0.05, WORKER: 0.03, FOREMAN: 0.03 }

const _SALT_STATUS := 50


## The index in [param places] of where [param citizen] works, -1 when there is nowhere. Pure.
static func work_of(village_seed: int, citizen: int, places: Array) -> int:
	var production: Array[int] = []
	var draw := CrowdPlan.unit(village_seed, citizen, 2)
	var held := 0.0
	for i in places.size():
		if places[i].get("kind", "") != CrowdPlan.KIND_WORK:
			continue
		var scene := str(places[i].get("scene", ""))
		if not POSTS.has(scene):
			production.append(i)
			continue
		held += float(POSTS[scene][0])
		if draw < held:
			return i
	if production.is_empty():
		return -1
	# A brigade works, and walks to work, together.
	return production[int(CrowdPlan.brigade_unit(village_seed, citizen, 2) * production.size()) % production.size()]


## Those of the first [param count] citizens who work in a building whose scene's name starts with [param scenes]. Pure.
static func staff_of(village_seed: int, count: int, places: Array, scenes: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	for c in count:
		var work := work_of(village_seed, c, places)
		if work >= 0 and str(places[work].get("scene", "")).begins_with(scenes):
			out.append(c)
	return out


## The status of [param citizen], who works at [param work_scene] (a scene's name, "" for nowhere), in a village whose
## production has [param shares] of each. Refugees are drawn from the other end: more of them makes nobody lose their
## place, they stand where itinerant workers did. Pure.
static func of(village_seed: int, citizen: int, work_scene: String, shares: Dictionary = AT_PRODUCTION) -> String:
	if POSTS.has(work_scene):
		return POSTS[work_scene][1]
	var draw := CrowdPlan.unit(village_seed, citizen, _SALT_STATUS)
	if draw >= 1.0 - float(shares.get(REFUGEE, 0.0)):
		return REFUGEE
	for status: String in [WORKER, FOREMAN]:
		draw -= float(shares.get(status, 0.0))
		if draw < 0.0:
			return status
	return ITINERANT


## Whether [param citizen]'s post is one people are transferred from: itinerant workers and refugees, never the few who have
## a place of their own ([param settled_share]: workers and foremen of the production). Pure.
static func moves_on(village_seed: int, citizen: int, work_scene: String, settled_share: float) -> bool:
	return not POSTS.has(work_scene) and CrowdPlan.unit(village_seed, citizen, _SALT_STATUS) >= settled_share


## The simulator's `statuses` ([param said]) as [method of] takes them; the lore's when it says nothing (an older one). Pure.
static func shares_from(said: Variant) -> Dictionary:
	if not said is Dictionary or (said as Dictionary).is_empty():
		return AT_PRODUCTION
	var out := {}
	for status: String in AT_PRODUCTION:
		var share: Variant = said.get(status)
		out[status] = clampf(float(share), 0.0, 1.0) if share is float or share is int else 0.0
	return out
