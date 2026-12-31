class_name CrowdBorrowServer
extends Node

## SERVER: lends a citizen of a village's background crowd to a talking NPC. A player asks to talk to citizen N of a village
## ("crowd_talk" action); this checks it against the same plan the clients draw (CrowdScene), takes a free "parleur" of this
## server from [CrowdBorrows], puts the parleur's body where the citizen stands and says who it stands for: the `lent` player
## property, by which the players' clients dress it (PlayerClient) and the NPC's client, through the NPC gateway, plays the
## citizen's persona. The
## citizen is hidden on every client meanwhile (the village's `crowd_held`). When the talk is over the parleur walks to
## where the plan has the citizen by now, and the two are exchanged there (or at once if nobody sees it): the parleur goes
## back where it was, itself again, and the citizen shows again.
##
## The brain stays in the NPC client: this only does what the world's authority does (who stands where, what they look like).
##
## A parleur is an NPC of this server whose name starts with [constant PARLEUR_PREFIX] (the definition the NPC client keeps
## for them is named so). Bound by server.gd: `crowd_borrow := CrowdBorrowServer.new()`, added as a child.

## The villages (their group, PoiVillages.GROUP).
const POI_VILLAGES := preload("res://scenes/_universe/structures/urban/poi_villages.gd")
## The NPCs that may play a citizen are named after this.
const PARLEUR_PREFIX := "Parleur"
const CrowdTies := preload("res://scenes/_universe/characters/crowd/crowd_ties.gd")
## A player must stand within this of the citizen to talk to them (m, world).
const TALK_REACH_M := 4.5
## A player this far from their talk (m) has walked away from it.
const WALK_AWAY_M := 14.0
## How often the table is looked at (s).
const TICK_S := 1.0
## An exchange is not seen if no player is within this of the parleur and of the citizen's place (m).
const WATCH_M := 70.0
## Nor when the parleur stands this near (m) to the citizen's place.
const SWAP_M := 0.7
## The parleur is sent again after a citizen whose place moved this much (m).
const FOLLOW_M := 1.5

## A guard this near (m) hears what a citizen says.
const GUARD_HEARS_M := 12.0

## A citizen becomes an NPC for good ([method settle]) only with no player this near (m): nobody sees the exchange.
const SETTLE_UNSEEN_M := 25.0

## What `lent` says for the next server ([method adopt]): the place held in the crowd, and where a parleur goes back to.
const PLACE_KEY := "n"
const ORIGIN_KEY := "x"
## A village this server has had for less than this (s) keeps hidden those it came with: who stands for them may still be on the way.
const VILLAGE_SETTLES_S := 5.0

## Hooks into the server, bound by server.gd (a group scan by default, for tests and tools).
## func(uuid: String) -> Node3D: the body of a player or NPC, null when it is not on this server.
var body_of: Callable = func(uuid: String) -> Node3D:
	for node: Node in bodies.call():
		if str(node.get("client_uuid")) == uuid:
			return node as Node3D
	return null
## func() -> Array: every body (players and NPCs) on this server.
var bodies: Callable = func() -> Array: return get_tree().get_nodes_in_group("player")

## func(uuid: String) -> Node: what a body may hang from, null when it is not on this server.
var frame_of: Callable = func(uuid: String) -> Node: return _village(uuid)

var _table := CrowdBorrows.new()
## npc uuid -> where it was, to put it back: { parent: Node, local: Vector3 }.
var _origin: Dictionary = {}
## npc uuid -> the lines said so far in its talk ([method _lines_said]), to notice a word.
var _said: Dictionary = {}
## npc uuid -> where it was sent to walk back (village-local).
var _walks: Dictionary = {}
## npc uuid -> the citizen it has become for good: { village: uuid, citizen: int, body: instance id }.
var _settled: Dictionary = {}
## village uuid -> { node: instance id, since: when this server got it, is_new: bool }.
var _villages: Dictionary = {}
var _answers := 0
var _known: Dictionary = {}  # the parleurs seen at the last look


func _ready() -> void:
	var timer := Timer.new()
	timer.wait_time = TICK_S
	timer.autostart = true
	timer.timeout.connect(_tick)
	add_child(timer)


## The "crowd_talk" action of [param player] (the node): `{ "village": uuid, "citizen": number }`.
func talk(player: Node, data: Dictionary) -> void:
	var who := str(player.get("client_uuid"))
	var village := _village(str(data.get("village", "")))
	var citizen := int(data.get("citizen", -1))
	if village == null or citizen < 0:
		_tell(player, { "ok": false, "why": "unknown" })
		return
	if _storm(village):
		_tell(player, { "ok": false, "why": "storm" })  # everyone runs for shelter
		return
	var uuid := str(PropSync.of(village).uuid)
	var snapshot: CrowdSnapshot = VillageCrowds.snapshot_for(uuid, str(village.name))
	if snapshot == null or citizen >= snapshot.drawn():
		_tell(player, { "ok": false, "why": "unknown" })
		return
	var seen := _where(village, snapshot, citizen)
	if seen.is_empty() or (player as Node3D).global_position.distance_to(seen["world"]) > TALK_REACH_M:
		_tell(player, { "ok": false, "why": "too_far" })
		return
	_sync_parleurs()
	var result := _table.request(who, uuid, citizen, _now(), _nearest_first(seen["world"]))
	if not bool(result["ok"]):
		print("[CrowdBorrow] %s refused for citizen %d: %s (%d parleurs here, %d free)" % [who, citizen, result["why"],
				_table.parleur_count(), _table.free_count()])
		_tell(player, result)
		return
	if not bool(result["joined"]):
		if not _lend(str(result["npc"]), village, snapshot, citizen, seen, player as Node3D, float(data.get("yaw", 0.0))):
			_table.remove_parleur(str(result["npc"]))
			_tell(player, { "ok": false, "why": "no_parleur" })
			return
		_hold(village, uuid)
	_tell(player, { "ok": true, "npc": result["npc"] })


## The "crowd_settle" action of [param npc], an NPC: it is `{ "village": uuid, "citizen": number }` from now on, a citizen
## talked to so often that its client keeps an NPC for them (services/npc, client/settlers.rs). It takes their place in the
## village for as long as it is in the game, and lives there as any villager. Nothing is answered: the `lent` property tells
## it, and its client asks again until then.
func settle(npc: Node, data: Dictionary) -> void:
	var id := str(npc.get("client_uuid"))
	var village := _village(str(data.get("village", "")))
	var who := int(data.get("citizen", -1))  # the person, wherever the transfers are by now (CrowdRules.PLACES)
	var citizen := CrowdRules.place_of(who) if who >= 0 else -1
	if _settled.has(id) or village == null or citizen < 0 or _storm(village):
		return
	var uuid := str(PropSync.of(village).uuid)
	var snapshot: CrowdSnapshot = VillageCrowds.snapshot_for(uuid, str(village.name))
	if snapshot == null or citizen >= snapshot.drawn():
		return
	var seen := _where(village, snapshot, citizen)  # {} while somebody else stands for them, too
	if seen.is_empty() or _is_watched(seen["world"]):
		return
	_settled[id] = { "village": uuid, "citizen": citizen, "body": npc.get_instance_id() }
	_stand.call_deferred(npc, village, seen["local"], 0.0, (seen["local"] as Vector3) + Vector3.BACK)
	npc.call("server_send_properties_to_client", { "lent": _lent(village, snapshot, citizen, who) })
	_hold(village, uuid)
	print("[CrowdBorrow] citizen %d of %s is %s for good" % [citizen, village.name, npc.get("player_display_name")])


## [param npc] was just handed over by another server, standing for the citizen [param lent] tells of: it still does, and a talk
## goes on with those who are near it.
func adopt(npc: Node3D, lent: Dictionary) -> void:
	var id := str(npc.get("client_uuid"))
	var uuid := str(lent.get("v", ""))
	var citizen := int(lent.get(PLACE_KEY, -1))
	var village := _village(uuid)
	if village == null or citizen < 0:
		npc.call("server_send_properties_to_client", { "lent": null })
		return
	if not _is_parleur(npc):
		_settled[id] = { "village": uuid, "citizen": citizen, "body": npc.get_instance_id() }
	elif _table.adopt(id, uuid, citizen, _talkers_near(npc), _now()):
		_origin[id] = _origin_from(lent.get(ORIGIN_KEY))
		_said[id] = -1
	else:
		npc.call("server_send_properties_to_client", { "lent": null })
		return
	_hold(village, uuid)
	print("[CrowdBorrow] citizen %d of %s came with %s from another server" % [citizen, village.name, npc.get("player_display_name")])


func _talkers_near(npc: Node3D) -> Array:
	return bodies.call().filter(func(b: Node) -> bool:
		return not bool(b.get("is_npc")) and (b as Node3D).global_position.distance_to(npc.global_position) <= TALK_REACH_M) \
				.map(func(b: Node) -> String: return str(b.get("client_uuid")))


## Where a parleur stands, as another server can read it; {} when it hangs from nothing they share.
func _origin_wire(npc: Node3D) -> Dictionary:
	var sync := PropSync.of(npc.get_parent())
	var frame := sync.uuid if sync != null else str(npc.get_parent().get("uuid"))
	return { "p": frame, "at": [npc.position.x, npc.position.y, npc.position.z] }


func _origin_from(wire: Variant) -> Dictionary:
	var frame: Node = frame_of.call(str(wire["p"])) if wire is Dictionary else null
	var at: Array = wire["at"] if wire is Dictionary else []
	return { "parent": frame, "local": Vector3(at[0], at[1], at[2]) } if frame != null else {}


func _is_watched(at: Vector3) -> bool:
	return bodies.call().any(func(b: Node) -> bool:
		return not bool(b.get("is_npc")) and (b as Node3D).global_position.distance_to(at) < SETTLE_UNSEEN_M)


## The settled whose body left (or came back as another) are of the crowd again, until they ask again.
func _sync_settled() -> void:
	for id: String in _settled.keys():
		var body := _player(id)
		if body != null and body.get_instance_id() == int(_settled[id]["body"]):
			continue
		var uuid: String = _settled[id]["village"]
		_settled.erase(id)
		_hold(_village(uuid), uuid)


## Tell the clients who of [param village] the crowd does not draw: the lent and the settled.
func _hold(village: Node3D, uuid: String) -> void:
	if village == null or village.has_meta(CharpyBody.ZONE_FROZEN_META):
		return  # another server's to say
	var held := _held(uuid)
	var was_new: bool = _villages.get(uuid, {}).get("is_new", true)
	var is_new := _is_new_here(village, uuid)
	if is_new:
		for citizen in CrowdBorrows.held_from_wire(str(village.get("crowd_held"))):
			if not held.has(citizen):
				held.append(citizen)
		held.sort()
	village.call("server_set_crowd_held", CrowdBorrows.wire_of(held), was_new and not is_new)


func _is_new_here(village: Node3D, uuid: String) -> bool:
	var known: Dictionary = _villages.get(uuid, {})
	if known.get("node") != village.get_instance_id():
		known = { "node": village.get_instance_id(), "since": _now() }
		_villages[uuid] = known
	known["is_new"] = _now() < float(known["since"]) + VILLAGE_SETTLES_S
	return known["is_new"]


## A village that came from another server hides those who stood in for its citizens there: only those who came along stay so.
func _sync_villages() -> void:
	var here := {}
	for node: Node in get_tree().get_nodes_in_group(POI_VILLAGES.GROUP):
		var sync := PropSync.of(node)
		if sync != null and sync.uuid != "":
			here[sync.uuid] = true
			_hold(node as Node3D, sync.uuid)
	for uuid: String in _villages.keys():
		if not here.has(uuid):
			_villages.erase(uuid)


func _held(uuid: String) -> PackedInt32Array:
	var all := _table.held(uuid)
	for s: Dictionary in _settled.values():
		if s["village"] == uuid:
			all.append(int(s["citizen"]))
	all.sort()
	return all


## The parleurs, the nearest to [param at] first: one already there hears at once, one from another village takes seconds.
func _nearest_first(at: Vector3) -> Array:
	var ids: Array = _known.keys()
	var far := {}
	for id: String in ids:
		var body := _player(id)
		far[id] = body.global_position.distance_to(at) if body != null else INF
	ids.sort_custom(func(a: String, b: String) -> bool: return far[a] < far[b])
	return ids


func _tick() -> void:
	_sync_parleurs()
	_sync_settled()
	_sync_villages()
	var now := _now()
	# Words and walking away.
	for npc_id: String in _origin.keys():
		var borrow := _table.borrow_of_npc(npc_id)
		var npc := _player(npc_id)
		if borrow.is_empty() or npc == null:
			continue
		if _storm(_village(str(borrow["village"]))):
			for p: String in borrow["players"]:
				_table.leave(p, now)
			continue
		var said := _lines_said(npc, borrow["players"])
		if said != int(_said.get(npc_id, -1)):
			var first: bool = int(_said.get(npc_id, -1)) < 0
			_said[npc_id] = said
			if not first:
				_table.spoke(borrow["village"], int(borrow["citizen"]), now)
				_stop_walk(npc)
		for p: String in borrow["players"]:
			var body := _player(p)
			if body == null or body.global_position.distance_to(npc.global_position) > WALK_AWAY_M:
				_table.leave(p, now)
	for npc_id: String in _origin.keys():
		if bool(_table.borrow_of_npc(npc_id).get("ended", false)):
			_walk_back(npc_id)
	for b: Dictionary in _table.tick(now, _unseen)["returned"]:
		_hand_back(str(b["npc"]))
		_hold(_village(str(b["village"])), str(b["village"]))


## Whether the storm alarm sounds in [param village]: nobody stays to talk.
func _storm(village: Node3D) -> bool:
	return village != null and str(village.get("alarm")) != String(VillageAlarm.OFF)


## Whether the parleur and its citizen can be exchanged without a player noticing: one is where the other should be, or
## nobody is near either.
func _unseen(village: String, citizen: int) -> bool:
	var npc := _player(str(_table.borrow_of(village, citizen)["npc"]))
	var home := _home(village, citizen)
	if npc == null or home.is_empty() or npc.global_position.distance_to(home["world"]) <= SWAP_M:
		return true
	for node: Node in bodies.call():
		var body := node as Node3D
		if body != null and not bool(node.get("is_npc")) and minf(body.global_position.distance_to(npc.global_position),
				body.global_position.distance_to(home["world"])) <= WATCH_M:
			return false
	return true


## Send the parleur to where the plan has its citizen now (they may be walking too).
func _walk_back(npc_id: String) -> void:
	var npc := _player(npc_id)
	var borrow := _table.borrow_of_npc(npc_id)
	var home := _home(str(borrow["village"]), int(borrow["citizen"]))
	if npc == null or home.is_empty():
		return
	var last: Variant = _walks.get(npc_id)
	if last != null and (last as Vector3).distance_to(home["local"]) < FOLLOW_M and npc.get("npc_go_to_position") != null:
		return
	_walks[npc_id] = home["local"]
	npc.set("npc_face_position", null)
	npc.set("npc_go_to_position", (npc.get_parent() as Node3D).global_transform.affine_inverse() * (home["world"] as Vector3))


## Spoken to on its way back: it stays.
func _stop_walk(npc: Node3D) -> void:
	if _walks.erase(str(npc.get("client_uuid"))):
		npc.set("npc_go_to_position", null)


## Where the plan has [param citizen] now, shown or not: `{ local, world }`, {} when it cannot tell.
func _home(village: String, citizen: int) -> Dictionary:
	var node := _village(village)
	var snapshot: CrowdSnapshot = VillageCrowds.snapshot_for(village, str(node.name)) if node != null else null
	return _where(node, snapshot, citizen, true) if snapshot != null and citizen < snapshot.drawn() else {}


## Put the parleur [param npc_id] where [param seen] says the citizen stands, as them, and tell it who it is. It arrives
## the way they were facing ([param yaw], as the asking client drew them), then turns to [param player].
func _lend(npc_id: String, village: Node3D, snapshot: CrowdSnapshot, citizen: int, seen: Dictionary, player: Node3D,
		yaw: float) -> bool:
	var npc := _player(npc_id)
	if npc == null:
		return false
	_origin[npc_id] = { "parent": npc.get_parent(), "local": npc.position }
	var origin := _origin_wire(npc)
	_stand.call_deferred(npc, village, seen["local"], yaw if is_finite(yaw) else 0.0, village.to_local(player.global_position))
	_said[npc_id] = -1
	var lent := _lent(village, snapshot, citizen)
	lent.merge(_around(village, snapshot, seen["local"]))
	lent.merge(convoy_of(snapshot, citizen))
	lent[ORIGIN_KEY] = origin
	npc.call("server_send_properties_to_client", { "lent": lent })
	return true


## Who holds the place [param citizen], for whoever stands for them: the clients dress it, the NPC's client plays their
## persona. [param who]: the person, when it is not whoever holds it today (-1).
func _lent(village: Node3D, snapshot: CrowdSnapshot, citizen: int, who: int = -1) -> Dictionary:
	var seed_value := snapshot.village_seed()
	var look := CrowdLooks.appearance(seed_value, CrowdLooks.variant_of(seed_value, citizen))
	var places: Array = CrowdPlaces.of_scene(str(village.get("spawn_scene")))
	var work := CrowdStatus.work_of(seed_value, citizen, places)
	var scene := str(places[work].get("scene", "")) if work >= 0 else ""
	var routes: CrowdRoutes = CrowdPlaces.routes_of_scene(str(village.get("spawn_scene")))
	var plan := CrowdPlan.profile(seed_value, citizen, places, routes, snapshot.day_s, snapshot.rules)
	if who < 0:
		who = snapshot.holder(citizen, places, routes)
	var lent := { "c": who, PLACE_KEY: citizen, "v": str(PropSync.of(village).uuid), "s": seed_value, "g": "f" if look.is_female() else "m",
			"k": scene, "r": CrowdStatus.of(seed_value, citizen, scene, snapshot.statuses) }
	lent.merge(day_of(plan))
	var known: Array = []
	for holder in heads_among(snapshot, places):
		var held: Dictionary = snapshot.heads[known.size()]
		if holder == citizen:
			lent["o"] = held
		known.append(_person(snapshot, holder, places).merged({ "t": held["t"], "n": "" if held.get("f", false) else held["n"] }))
	if not known.is_empty():
		lent["p"] = known
	var ties := ties_of(snapshot, citizen, places, routes)
	if not ties.is_empty():
		lent["b"] = ties
	return lent


## Whom [param citizen] is tied to (CrowdTies), by the number of who holds the place now: `[{ "c", "g": "f"|"m", "r": bond }]`.
static func ties_of(snapshot: CrowdSnapshot, citizen: int, places: Array, routes: CrowdRoutes) -> Array:
	var seed_value := snapshot.village_seed()
	var holder := func(c: int) -> int: return snapshot.holder(c, places, routes)
	var is_female := func(c: int) -> bool: return CrowdLooks.appearance(seed_value, CrowdLooks.variant_of(seed_value, c)).is_female()
	var is_new := func(c: int) -> bool: return convoy_of(snapshot, c).has("a")
	return CrowdTies.of(seed_value, citizen, snapshot.drawn(), holder, is_female, is_new).map(func(t: Dictionary) -> Dictionary:
		return { "c": holder.call(t["place"]), "g": "f" if is_female.call(t["place"]) else "m", "r": t["bond"] })


## The citizens who hold CrowdSnapshot.heads (the companies headed, the village's offices), in its order: the village's
## first executives, fewer when it has not as many. Pure.
static func heads_among(snapshot: CrowdSnapshot, places: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for c in snapshot.size:
		if out.size() >= snapshot.heads.size():
			break
		if _is(CrowdStatus.EXECUTIVE, snapshot, c, places):
			out.append(c)
	return out


## [param citizen] as the others know them, for the NPC's client to name: `{ "c": number, "g": "f"|"m", "k": workplace }`. For
## those with a post of their own: nobody is transferred from one, so the place and the person have one number. Pure.
static func _person(snapshot: CrowdSnapshot, citizen: int, places: Array) -> Dictionary:
	var seed_value := snapshot.village_seed()
	var look := CrowdLooks.appearance(seed_value, CrowdLooks.variant_of(seed_value, citizen))
	var work := CrowdStatus.work_of(seed_value, citizen, places)
	return { "c": citizen, "g": "f" if look.is_female() else "m", "k": str(places[work].get("scene", "")) if work >= 0 else "" }


static func _is(status: String, snapshot: CrowdSnapshot, citizen: int, places: Array) -> bool:
	var work := CrowdStatus.work_of(snapshot.village_seed(), citizen, places)
	var scene := str(places[work].get("scene", "")) if work >= 0 else ""
	return CrowdStatus.of(snapshot.village_seed(), citizen, scene, snapshot.statuses) == status


## What goes on around the citizen who stands at [param local], as they would tell it: a guard who hears them, an officer's
## inspection.
func _around(village: Node3D, snapshot: CrowdSnapshot, local: Vector3) -> Dictionary:
	var out := {}
	var now := Globals.reference_time()
	if now >= snapshot.rules.inspection_from and now < snapshot.rules.inspection_to:
		out["i"] = true
	if snapshot.work_is_short:
		out["l"] = true
	var places: Array = CrowdPlaces.of_scene(str(village.get("spawn_scene")))
	var scene: Dictionary = village.call("crowd_scene_now", snapshot)
	var pos: PackedVector3Array = scene.get("pos", PackedVector3Array())
	for c in pos.size():
		if scene["hidden"][c] == 0 and pos[c].distance_squared_to(local) < GUARD_HEARS_M * GUARD_HEARS_M \
				and _is(CrowdStatus.GUARD, snapshot, c, places):
			out["q"] = true
			out["u"] = _person(snapshot, c, places)
			break
	return out


## What the convoy of refugees is to [param citizen]: "y" it came these days, "a" and they came with it, "z" it comes soon and
## they leave with it. Pure.
static func convoy_of(snapshot: CrowdSnapshot, citizen: int) -> Dictionary:
	var out := {}
	var moves := snapshot.is_mover(citizen)
	if not snapshot.rules.has_passed(snapshot.reference, snapshot.sun_s, snapshot.day_s):
		if moves and snapshot.rules.convoy_at > 0.0:
			out["z"] = true
	elif snapshot.reference - snapshot.sun_s < snapshot.convoy_talk_to:
		out["y"] = true
		if moves:
			out["a"] = true
	return out


## The day of a citizen, for the NPC who is them for good: where they live and work (local to the village), when they wake, stop
## working and sleep, and the hours added to it all. Empty for one with no home.
static func day_of(plan: CrowdPlan.Profile) -> Dictionary:
	if not plan.has_home:
		return {}
	var at := func(p: Vector3) -> Array: return [snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(p.z, 0.1)]
	var hour := func(h: float) -> float: return snappedf(h, 0.01)
	return { "h": at.call(plan.door), "w": at.call(plan.work_at + (plan.yard if plan.outdoors else Vector3.ZERO)),
			"t": [hour.call(plan.wake), hour.call(plan.end), hour.call(plan.sleep), plan.lag] }


## Stand [param npc] at [param local] of [param village], facing [param yaw] (0 = +Z), then have it turn to
## [param toward] (village-local). A body's front is its -Z.
func _stand(npc: Node3D, village: Node3D, local: Vector3, yaw: float, toward: Vector3) -> void:
	if not is_instance_valid(npc) or not is_instance_valid(village):
		return
	npc.set("npc_go_to_position", null)
	npc.global_basis = village.global_basis.orthonormalized() * Basis(Vector3.UP, yaw + PI)
	npc.call("server_teleport_to", village, local)
	npc.set("npc_face_position", toward)


## The citizen shows again: the parleur is itself again and goes back where it was.
func _hand_back(npc_id: String) -> void:
	var npc := _player(npc_id)
	var origin: Dictionary = _origin.get(npc_id, {})
	_origin.erase(npc_id)
	_said.erase(npc_id)
	_walks.erase(npc_id)
	if npc == null:
		return
	npc.set("npc_go_to_position", null)
	# The walk back was ours, not its client's: no arrival to tell.
	npc.call("server_send_properties_to_client", { "lent": null, "npc_arrived": false })
	if not origin.is_empty():
		if is_instance_valid(origin["parent"]):
			npc.call_deferred("server_teleport_to", origin["parent"], origin["local"])


## Where the citizen is now: `{ local, world }` (village frame and world), as the clients draw them; {} when not seen,
## unless [param hidden_too].
func _where(village: Node3D, snapshot: CrowdSnapshot, citizen: int, hidden_too: bool = false) -> Dictionary:
	var scene: Dictionary = village.call("crowd_scene_now", snapshot)
	if scene.is_empty() or (not hidden_too and (scene["hidden"] as PackedByteArray)[citizen] != 0):
		return {}
	var local: Vector3 = (scene["pos"] as PackedVector3Array)[citizen]
	return { "local": local, "world": village.global_transform * local }


## Register the NPCs that are parleurs, forget those that went.
func _sync_parleurs() -> void:
	var here: Dictionary = {}
	for node: Node in bodies.call():
		if _is_parleur(node):
			here[str(node.get("client_uuid"))] = true
	for id: String in here:
		_table.add_parleur(id)
	for id: String in _known.keys():
		if not here.has(id):
			var village := str(_table.borrow_of_npc(id).get("village", ""))
			_table.remove_parleur(id)
			_origin.erase(id)
			_said.erase(id)
			_walks.erase(id)
			if village != "":
				_hold(_village(village), village)  # nobody stands for the citizen any more: the crowd draws them again
	_known = here


static func _is_parleur(node: Node) -> bool:
	return bool(node.get("is_npc")) and str(node.get("player_display_name")).begins_with(PARLEUR_PREFIX)


## How many lines [param npc] and the players it talks with have said: it moves for as long as somebody speaks.
func _lines_said(npc: Node, players: Array) -> int:
	var total := int(npc.get("lines_said"))
	for uuid: Variant in players:
		var body := _player(str(uuid))
		if body != null:
			total += int(body.get("lines_said"))
	return total


func _village(uuid: String) -> Node3D:
	for node: Node in get_tree().get_nodes_in_group(POI_VILLAGES.GROUP):
		var s := PropSync.of(node)
		if s != null and s.uuid == uuid:
			return node as Node3D
	return null


func _player(uuid: String) -> Node3D:
	return body_of.call(uuid)


## Numbered: the player's properties are sent again at each of their changes, a refusal must be said once.
func _tell(player: Node, answer: Dictionary) -> void:
	_answers += 1
	answer["n"] = "%d-%d" % [Time.get_ticks_msec(), _answers]
	player.call("server_send_properties_to_client", { "crowd_talk": answer })


func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0
