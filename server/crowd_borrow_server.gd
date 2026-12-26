class_name CrowdBorrowServer
extends Node

## SERVER: lends a citizen of a village's background crowd to a talking NPC. A player asks to talk to citizen N of a village
## ("crowd_talk" action); this checks it against the same plan the clients draw (CrowdScene), takes a free "parleur" of this
## server from [CrowdBorrows], puts the parleur's body where the citizen stands, in the citizen's look, and tells it who it
## is (the `lent` player property, relayed by the NPC gateway to the NPC's client, which plays the citizen's persona). The
## citizen is hidden on every client meanwhile (the village's `crowd_held`). When the talk is over the parleur walks to
## where the plan has the citizen by now, and the two are exchanged there (or at once if nobody sees it): the parleur goes
## back where it was, in its own look, and the citizen shows again.
##
## The brain stays in the NPC client: this only does what the world's authority does (who stands where, what they look like).
##
## A parleur is an NPC of this server whose name starts with [constant PARLEUR_PREFIX] (the definition the NPC client keeps
## for them is named so). Bound by server.gd: `crowd_borrow := CrowdBorrowServer.new()`, added as a child.

## The villages (their group, PoiVillages.GROUP).
const POI_VILLAGES := preload("res://scenes/_universe/structures/urban/poi_villages.gd")
## The NPCs that may play a citizen are named after this.
const PARLEUR_PREFIX := "Parleur"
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

## Hooks into the server, bound by server.gd (a group scan by default, for tests and tools).
## func(uuid: String) -> Node3D: the body of a player or NPC, null when it is not on this server.
var body_of: Callable = func(uuid: String) -> Node3D:
	for node: Node in bodies.call():
		if str(node.get("client_uuid")) == uuid:
			return node as Node3D
	return null
## func() -> Array: every body (players and NPCs) on this server.
var bodies: Callable = func() -> Array: return get_tree().get_nodes_in_group("player")

var _table := CrowdBorrows.new()
## npc uuid -> where it was and how it looked, to put it back: { parent: Node, local: Vector3, look: String }.
var _origin: Dictionary = {}
## npc uuid -> the lines said so far in its talk ([method _lines_said]), to notice a word.
var _said: Dictionary = {}
## npc uuid -> where it was sent to walk back (village-local).
var _walks: Dictionary = {}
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
	var result := _table.request(who, uuid, citizen, _now())
	if not bool(result["ok"]):
		_tell(player, result)
		return
	if not bool(result["joined"]):
		if not _lend(str(result["npc"]), village, snapshot, citizen, seen, player as Node3D, float(data.get("yaw", 0.0))):
			_table.remove_parleur(str(result["npc"]))
			_tell(player, { "ok": false, "why": "no_parleur" })
			return
		village.call("server_set_crowd_held", _table.held_wire(uuid))
	_tell(player, { "ok": true, "npc": result["npc"] })


func _tick() -> void:
	_sync_parleurs()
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
		var v := _village(str(b["village"]))
		if v != null:
			v.call("server_set_crowd_held", _table.held_wire(str(b["village"])))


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
	var seed_value := snapshot.village_seed()
	var look := CrowdLooks.appearance(seed_value, CrowdLooks.variant_of(seed_value, citizen))
	var places: Array = CrowdPlaces.of_scene(str(village.get("spawn_scene")))
	var work := CrowdPlan.place_of(seed_value, citizen, CrowdPlan.KIND_WORK, places, 2)
	_origin[npc_id] = { "parent": npc.get_parent(), "local": npc.position, "look": _look_of(npc) }
	_stand.call_deferred(npc, village, seen["local"], yaw if is_finite(yaw) else 0.0, village.to_local(player.global_position))
	_set_look(npc, look.encode())
	_said[npc_id] = -1
	npc.call("server_send_properties_to_client", { "lent": {
		"c": citizen, "v": str(PropSync.of(village).uuid), "s": seed_value, "g": "f" if look.is_female() else "m",
		"k": str(places[work].get("scene", "")) if work >= 0 else "" } })
	return true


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
		if str(origin["look"]) != "":
			_set_look(npc, str(origin["look"]))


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
		if bool(node.get("is_npc")) and str(node.name).begins_with(PARLEUR_PREFIX):
			here[str(node.get("client_uuid"))] = true
	for id: String in here:
		_table.add_parleur(id)
	for id: String in _known.keys():
		if not here.has(id):
			_table.remove_parleur(id)
			_origin.erase(id)
	_known = here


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


## The look an NPC wears now (its replicated `appearance`), to give it back.
func _look_of(npc: Node) -> String:
	var a: Variant = npc.get("appearance")
	return str(a) if a != null else ""


func _set_look(npc: Node, text: String) -> void:
	npc.call("server_set_appearance", text)


## Numbered: the player's properties are sent again at each of their changes, a refusal must be said once.
func _tell(player: Node, answer: Dictionary) -> void:
	_answers += 1
	answer["n"] = "%d-%d" % [Time.get_ticks_msec(), _answers]
	player.call("server_send_properties_to_client", { "crowd_talk": answer })


func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0
