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

## Test tiers without the simulator: `DS_CROWD_FORCE=M0001=5000,F0001=300` gives those villages (by name) that many
## citizens, whatever the simulator says (or does not, when it is not deployed). A debugging aid for measuring the
## cost of a crowd; unset in normal operation.
const ENV_FORCE := "DS_CROWD_FORCE"
static var _forced: Dictionary = {}
static var _forced_read: bool = false
static var _forced_snapshots: Dictionary = {}  # village id -> CrowdSnapshot


## `name=size` pairs separated by commas -> { name: size }; what is not a pair of a name and a size >= 0 is left out. Pure.
static func parse_forced(text: String) -> Dictionary:
	var out: Dictionary = {}
	for pair: String in text.split(",", false):
		var parts := pair.split("=")
		if parts.size() == 2 and parts[0].strip_edges() != "" and parts[1].strip_edges().is_valid_int() and int(parts[1]) >= 0:
			out[parts[0].strip_edges()] = int(parts[1])
	return out


## The snapshot to give village [param village_id] named [param village_name]: the forced one when its name is in
## DS_CROWD_FORCE (revision 0, a seed made of its uuid), else the simulator's, else null.
static func snapshot_for(village_id: String, village_name: String) -> CrowdSnapshot:
	if not _forced_read:
		_forced = parse_forced(OS.get_environment(ENV_FORCE))
		_forced_read = true
	if _forced.has(village_name):
		if _forced_snapshots.has(village_id):
			return _forced_snapshots[village_id]
		var out := CrowdSnapshot.new()
		out.village_id = village_id
		out.identity_seed = "forced:" + village_id
		out.size = int(_forced[village_name])
		_forced_snapshots[village_id] = out  # one and the same: it holds its citizens' days (CrowdSnapshot.is_prepared)
		return out
	return of(village_id)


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
		var held: CrowdSnapshot = _known.get(village) as CrowdSnapshot
		if fresh != null and fresh.village_id == village and taken(held, fresh):
			fresh.adopt(held)
			_known[village] = fresh
			if not fresh.same_as(held):
				changed.append(village)
	return changed


## Whether [param fresh] replaces [param held]: nothing held, or the same step or a later one. The same step may
## carry other figures (a village started over at another size does not move the simulator's clock); an older one
## (a slow answer that came late) is never taken back. Pure.
static func taken(held: Variant, fresh: CrowdSnapshot) -> bool:
	return held == null or fresh.revision >= (held as CrowdSnapshot).revision


## The uuids of the villages among [param nodes] (poi_villages): the ones this server holds, those a player is near
## (Horizon sends a server what lies near its players). Pure.
static func uuids_of(nodes: Array) -> Array[String]:
	var out: Array[String] = []
	for node: Variant in nodes:
		var sync: PropSync = PropSync.of(node as Node) if node is Node else null
		if sync != null and sync.uuid != "" and not out.has(sync.uuid):
			out.append(sync.uuid)
	return out


## [method sync] for the villages this server holds in [param tree]: nobody near a village, no call for it.
static func sync_tree(call: Callable, tree: SceneTree) -> Array[String]:
	return await sync(call, uuids_of(tree.get_nodes_in_group(&"poi_villages")))


## Forget everything (a test, or a server that loads another planet).
static func clear() -> void:
	_known.clear()
