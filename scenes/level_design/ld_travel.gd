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
## For now the sandbox must be on the player's own game server: a player whose server does not hold it is
## told so (the cross-server trip is a later step).

## The player property holding where the player left from: {} when they are not away.
const RETURN_KEY := "ld_return"
## The system whose first station is the last-resort way back.
const FALLBACK_SYSTEM := "tarsis"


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
	var sandbox: Node = _find(server, LdSandbox.sandbox_uuid())
	if not (sandbox is LdSandbox):
		push_warning("[LevelDesign] %s: the sandbox is not on this server" % player.client_uuid)
		role.ld_refuse("unreachable")
		return
	var point: Dictionary = return_point(player)
	player.ld_return = point
	player.server_send_properties_to_client({RETURN_KEY: point})
	print("[LevelDesign] %s -> sandbox (back to %s)" % [player.client_uuid, point])
	player.call_deferred("server_teleport_to", sandbox, LdSandbox.arrival_spot(Time.get_ticks_usec()))


static func _go_back(role: Object, player: Node3D) -> void:
	var server: Node = NetworkOrchestrator.network_agent
	var point: Dictionary = player.ld_return
	var frame: Node = _find(server, str(point.get("parent", "")))
	var local: Vector3 = _list_to_vec(point.get("pos"))
	if frame == null or LdSandbox.holding(frame):
		frame = _find(server, str(point.get("planet", "")))
		local = _list_to_vec(point.get("planet_pos"))
	if frame == null:
		var station: OrbitalStation = _fallback_station(server)
		if station != null:
			frame = station
			local = station.arrival_position()
	if frame == null:
		push_warning("[LevelDesign] %s: no way back from the sandbox" % player.client_uuid)
		role.ld_refuse("no_return")
		return
	player.ld_return = {}
	player.server_send_properties_to_client({RETURN_KEY: {}})
	print("[LevelDesign] %s <- sandbox, to %s at %s" % [player.client_uuid, frame.name, local])
	player.call_deferred("server_teleport_to", frame, local)


## The node of [param uuid] on this server — woken from the registry if it sleeps — or null.
static func _find(server: Node, uuid: String) -> Node:
	if server == null or uuid == "":
		return null
	var node: Node = server._search_parent_node(uuid) if server.has_method("_search_parent_node") else null
	if node == null and server.has_method("wake_prop"):
		node = server.wake_prop(uuid)
	return node


static func _fallback_station(server: Node) -> OrbitalStation:
	for site in StationSites.of_system(FALLBACK_SYSTEM):
		var station: OrbitalStation = Teleporter.find_station(server, site.uuid())
		if station != null:
			return station
	return null


static func _vec_to_list(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _list_to_vec(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	if v is Dictionary:
		return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
	return Vector3.ZERO
