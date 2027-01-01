class_name LdTravel
extends RefCounted
## SERVER: the `ld_teleport` key — to the level designers' sandbox and back. No cabin, no screen: one key
## sends the player to the sandbox's arrival, the same key brings them back where they left from.
##
## Where they left from is a player property, `ld_return` (RETURN_KEY), replicated and persisted with the
## player like every property the server sends: it survives a disconnection inside the sandbox and a
## change of game server. Back from the sandbox, the player goes to that frame (a building, a city, a
## planet) at the same local spot; if that frame is gone, to the same spot of its planet; with no planet
## either, to the arrival of the first orbital station of the system.
##
## The sandbox, alone in open space, is as often as not on another game server than the player: Horizon is
## asked where it is (GameServer.locate_object), and the player handed over to the server that holds it. The
## same on the way back.

## The player property holding where the player left from: {} when they are not away.
const RETURN_KEY := "ld_return"
## The system whose first station is the last-resort way back.
const FALLBACK_SYSTEM := "tarsis"
## How long (s) Horizon has to hear the way back before the player is handed over: see _leave.
const HAND_OVER_DELAY_S := 0.5
## Longest wait (ms) for a place of our own zones asked from Horizon because nobody was near it.
const WAKE_TIMEOUT_MS := 5000


## Where [param player] stands, as a way back: its network frame and its spot there, and the planet it is
## on with its spot on it. Pure on the node, for the tests.
static func return_point(player: Node3D) -> Dictionary:
	var point := {"parent": PropSpawn.parent_frame_uuid(player), "pos": _vec_to_list(player.position)}
	var planet: Planet = Planet.of(player)
	if planet != null:
		point["planet"] = planet.uuid
		point["planet_pos"] = _vec_to_list(planet.to_local(player.global_position))
	return point


## Why [param player] cannot travel now, or "" when it can: never from a seat, a pilot's place, a truck's
## bed or a bed.
static func refusal(player: Node) -> String:
	if player.piloting or is_instance_valid(player._seat_node) or player._in_vehicle_bed != null \
			or is_instance_valid(player.lying_on):
		return "seated"
	return ""


## The key was pressed by [param player] (its server role is [param role]).
static func request(role: Object, player: Node3D) -> void:
	var why: String = refusal(player)
	if why != "":
		role.ld_refuse(why)
		return
	if player.hands_item != null:
		role._server_drop_carried_item()  # what is carried stays where it was
	if player.god_mode:
		player.god_mode = false
		player.server_send_properties_to_client({"god_mode": false})
	if LdSandbox.holding(player):
		_go_back(role, player)
	else:
		_go_to_sandbox(role, player)


static func _go_to_sandbox(role: Object, player: Node3D) -> void:
	var server: Node = NetworkOrchestrator.network_agent
	var uuid: String = LdSandbox.sandbox_uuid()
	var place: Dictionary = await _look_for(server, uuid)
	if not _still_there(role, player):
		return
	if place.is_empty() or (place.has("node") and not place["node"] is LdSandbox):
		push_warning("[LevelDesign] %s: the sandbox is on no server" % player.client_uuid)
		role.ld_refuse("unreachable")
		return
	var point: Dictionary = return_point(player)
	var local: Vector3 = LdSandbox.arrival_spot(Time.get_ticks_usec())
	print("[LevelDesign] %s -> sandbox (back to %s)%s" % [player.client_uuid, point,
			"" if place.has("node") else ", on another server"])
	_leave(role, player, place, uuid, local, point)


static func _go_back(role: Object, player: Node3D) -> void:
	var server: Node = NetworkOrchestrator.network_agent
	var point: Dictionary = player.ld_return
	var uuid: String = str(point.get("parent", ""))
	var local: Vector3 = _list_to_vec(point.get("pos"))
	var place: Dictionary = {}
	if uuid != LdSandbox.sandbox_uuid():
		place = await _look_for(server, uuid)
	if place.has("world") and _spot_is_ours(server, point):
		place = {}  # astride a border: Horizon never hands a player back to the server that sends them
	if not place.has("node") and not place.has("world"):
		# The planet is on every server: put down on it here, the player crosses like any walker.
		uuid = str(point.get("planet", ""))
		local = _list_to_vec(point.get("planet_pos"))
		var planet: Node = _find(server, uuid)
		if planet != null:
			place = {"node": planet}
	if place.is_empty():
		for site: StationSite in StationSites.of_system(FALLBACK_SYSTEM):
			place = await _look_for(server, site.uuid())
			if not place.is_empty():
				uuid = site.uuid()
				local = site.arrival_local
				break
	if not _still_there(role, player):
		return
	if place.is_empty():
		push_warning("[LevelDesign] %s: no way back from the sandbox" % player.client_uuid)
		role.ld_refuse("no_return")
		return
	print("[LevelDesign] %s <- sandbox, to %s at %s%s" % [player.client_uuid, uuid, local,
			"" if place.has("node") else ", on another server"])
	_leave(role, player, place, uuid, local, {})


## Send [param player] to [param local] in the frame of [param uuid], found as [param place] (_look_for),
## with [param way_back] as their way back from then on.
static func _leave(role: Object, player: Node3D, place: Dictionary, uuid: String, local: Vector3,
		way_back: Dictionary) -> void:
	var before: Dictionary = player.ld_return
	_set_way_back(player, way_back)
	if place.has("node"):
		player.call_deferred("server_teleport_to", place["node"], local)
		return
	# The other server gets the player as Horizon knows them: it must have heard the way back first, which
	# travels by another channel than the moves.
	await (Engine.get_main_loop() as SceneTree).create_timer(HAND_OVER_DELAY_S).timeout
	if not _still_there(role, player):
		return
	var server: Node = NetworkOrchestrator.network_agent
	var why: String = refusal(player)
	if why == "" and server.is_ours_at(place["world"]):
		why = "unreachable"  # the zones moved meanwhile: the place is ours now, the next press finds it
	if why != "":
		_set_way_back(player, before)
		role.ld_refuse(why)
		return
	server.hand_over_to(player, uuid, local)


static func _set_way_back(player: Node3D, point: Dictionary) -> void:
	player.ld_return = point
	player.server_send_properties_to_client({RETURN_KEY: point})


## Is [param player] still here? They may have quit, or crossed to another server, while Horizon was asked.
static func _still_there(role: Variant, player: Variant) -> bool:
	return is_instance_valid(role) and is_instance_valid(player) and not player.is_queued_for_deletion()


## Does this server simulate the very spot of its planet [param point] (return_point) was taken at?
static func _spot_is_ours(server: Node, point: Dictionary) -> bool:
	if str(point.get("planet", "")) == "":
		return false
	var at: Vector3 = _list_to_vec(point.get("planet_pos"))
	return server.is_ours_at({"planet": point["planet"], "x": at.x, "y": at.y, "z": at.z})


## Where the object [param uuid] is: {node} when this server holds it, {world} (GameServer.is_ours_at) when
## another one simulates it, {} when it is gone or nobody can tell. Answers at once when it is held, after a
## word from Horizon otherwise: await it, then look whether who asked is still there.
static func _look_for(server: Node, uuid: String) -> Dictionary:
	var node: Node = _find(server, uuid)
	if node != null:
		return {"node": node}
	if server == null or uuid == "" or not server.has_method("locate_object"):
		return {}
	var tree := Engine.get_main_loop() as SceneTree
	var answer: Array = []
	server.locate_object(uuid, func(found: Dictionary) -> void: answer.append(found))
	while answer.is_empty():  # never for long: no answer is one too (ServerInterest.LOCATE_TIMEOUT_S)
		await tree.process_frame
		if not is_instance_valid(server):
			return {}
	var world: Dictionary = answer[0].get("world", {})
	if world.is_empty():
		return {}
	if not server.is_ours_at(world):
		return {"world": world}
	# In our zones, but nobody was near it: _find asked for it, it is on its way.
	var until: int = Time.get_ticks_msec() + WAKE_TIMEOUT_MS
	while is_instance_valid(server) and Time.get_ticks_msec() < until:
		if server.prop_registry.has(uuid):
			node = _find(server, uuid)
			if node != null:
				return {"node": node}
		await tree.process_frame
	return {}


## The node of [param uuid] on this server — woken from the registry if it sleeps — or null.
static func _find(server: Node, uuid: String) -> Node:
	if server == null or uuid == "":
		return null
	var node: Node = server._search_parent_node(uuid) if server.has_method("_search_parent_node") else null
	if node == null and server.has_method("wake_prop"):
		node = server.wake_prop(uuid)
	return node


static func _vec_to_list(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _list_to_vec(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	if v is Dictionary:
		return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
	return Vector3.ZERO
