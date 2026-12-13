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
## The simulation step of these figures (0 while the engine is off: nothing moves).
var revision: int = 0
## Length of the village's day (s): the planet's (PoiVillages.crowd_day_length_s). Not on the wire: each machine reads its
## own planet, which is the same one. Set by whoever holds the snapshot before asking for plans.
var day_s: float = CrowdPlan.DAY_LENGTH_S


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
	return out


## The two properties a village replicates (items_def/poi_village_def.json, channel 6: to the clients and servers
## near it, once a second at most, and only what changed): the seed and the size. About 60 bytes. The revision
## orders the snapshots on the SERVER (it never goes back to an older one); a client has no use for it. Sent when
## the size changes and to whoever comes within range of the village, never on a timer of its own.
const PROP_SEED := "crowd_seed"
const PROP_SIZE := "crowd_size"
const PROP_CAP := "crowd_cap"
## The citizens lent to a talking NPC ("3,17", CrowdBorrows.held_wire): replicated apart, it changes with each talk.
const PROP_HELD := "crowd_held"


func to_wire() -> Dictionary:
	return { PROP_SEED: identity_seed, PROP_SIZE: size, PROP_CAP: draw_cap }


## A snapshot of [param village] from the properties [method to_wire] sent (revision 0: it does not know it).
static func from_wire(village: String, wire: Dictionary) -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.village_id = village
	out.identity_seed = str(wire.get(PROP_SEED, ""))
	out.size = maxi(0, int(wire.get(PROP_SIZE, 0)))
	out.draw_cap = maxi(0, int(wire.get(PROP_CAP, 0)))
	return out


## Whether [param wire] says something a holder of this snapshot does not know yet.
func differs_from_wire(wire: Dictionary) -> bool:
	return (str(wire.get(PROP_SEED, "")) != identity_seed or int(wire.get(PROP_SIZE, 0)) != size
			or int(wire.get(PROP_CAP, 0)) != draw_cap)


## The snapshot as a plain dictionary (all four fields), for the server's own bookkeeping, and back.
func to_dict() -> Dictionary:
	return { "village_id": village_id, "identity_seed": identity_seed, "size": size, "revision": revision, "draw_cap": draw_cap }


static func from_dict(d: Dictionary) -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.village_id = str(d.get("village_id", ""))
	out.identity_seed = str(d.get("identity_seed", ""))
	out.size = maxi(0, int(d.get("size", 0)))
	out.revision = maxi(0, int(d.get("revision", 0)))
	out.draw_cap = maxi(0, int(d.get("draw_cap", 0)))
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
	return CrowdPlan.plan(village_seed(), citizen, hour, places, routes, day_s)


## Whether [param other] is the very same crowd (same village, seed, size and step).
func same_as(other: CrowdSnapshot) -> bool:
	return (other != null and village_id == other.village_id and identity_seed == other.identity_seed
			and size == other.size and revision == other.revision and draw_cap == other.draw_cap)
