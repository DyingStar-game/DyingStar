class_name VillageCrowds
extends RefCounted

## SERVER: the background crowd of each village, read from the universe simulator and kept (services ADR on the
## population). The server is the one place that decides which crowd exists: it places the collision bodies where a
## player can touch a citizen and checks whom a player speaks to, then hands the same [CrowdSnapshot] to the clients
## so they draw exactly those citizens.
##
## Asked by MissionHeartbeat, now and then, like [MachineBreakdowns]. The simulator moves its figures once a
## simulation step (an hour), and its `crowd` only moves when the village really changed: a snapshot is replaced
## only by one of a later revision, and a village that does not answer keeps the one it had.

## Village uuid -> CrowdSnapshot.
static var _known: Dictionary = {}


## The snapshot held for [param village_id], or null.
static func of(village_id: String) -> CrowdSnapshot:
	return _known.get(village_id) as CrowdSnapshot


## Reads the villages [param village_ids] through [param call], the simulator's internal API:
## func(method, path, body) -> {ok, data | error} (MissionHeartbeat.usim_internal: the path is under
## `/api/internal`). Returns the villages whose crowd changed (a later revision).
static func sync(call: Callable, village_ids: Array) -> Array[String]:
	var changed: Array[String] = []
	for id: Variant in village_ids:
		var village: String = str(id)
		var answer: Dictionary = await call.call(HTTPClient.METHOD_GET, "/villages/%s/population" % village.uri_encode(), {})
		if not bool(answer.get("ok", false)):
			continue
		var fresh := CrowdSnapshot.from_facts(answer.get("data"))
		if fresh != null and fresh.village_id == village and taken(_known.get(village), fresh):
			_known[village] = fresh
			changed.append(village)
	return changed


## Whether [param fresh] replaces [param held]: nothing held, or a later step. The same step changes nothing; an
## older one (a slow answer that came late) is never taken back. Pure.
static func taken(held: Variant, fresh: CrowdSnapshot) -> bool:
	return held == null or fresh.revision > (held as CrowdSnapshot).revision


## Forget everything (a test, or a server that loads another planet).
static func clear() -> void:
	_known.clear()
