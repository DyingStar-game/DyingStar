extends RefCounted

## SERVER: players and NPCs moved from the admin map. An admin orders it from the universe simulator; the game
## server holding the player takes the order (MissionHeartbeat, every few seconds) and puts them on the ground
## there, as a teleporter does. Used by path (no class_name).

## Above the ground they arrive (m): the terrain under them may still be coming.
const LIFT_M := 1.0


## Take the orders for [param players] ({uuid -> body}) and carry them out. [param call] is the simulator's
## internal API: func(method, path, body) -> {ok, data | error}. Returns how many were moved.
static func sync(call: Callable, tree: SceneTree, players: Dictionary) -> int:
	var held: Array = players.keys().filter(func(id: String) -> bool: return is_instance_valid(players[id]))
	if held.is_empty():
		return 0
	var answer: Dictionary = await call.call(HTTPClient.METHOD_POST, "/player-moves", {"players": held})
	if not bool(answer.get("ok", false)):
		return 0
	var moved := 0
	for order: Dictionary in orders_of(answer.get("data")):
		var body: Variant = players.get(order["player"])
		var planet := _planet(tree, order["planet"])
		if not is_instance_valid(body) or planet == null or not body.has_method("server_teleport_to"):
			continue
		body.server_teleport_to(planet, ground_at(planet.planet_data, order["direction"]))
		print("[PlayerMove] %s moved from the admin map" % order["player"])
		moved += 1
	return moved


## The simulator's answer ([param data]: {items: [{playerId, planet, x, y, z}]}) as [{player, planet,
## direction}]; what lacks one of them is left out. Pure.
static func orders_of(data: Variant) -> Array:
	var out: Array = []
	var rows: Variant = data.get("items") if data is Dictionary else null
	if not (rows is Array):
		return out
	for row: Variant in rows:
		if not (row is Dictionary) or str(row.get("playerId", "")) == "" or str(row.get("planet", "")) == "":
			continue
		var direction := Vector3(float(row.get("x", 0.0)), float(row.get("y", 0.0)), float(row.get("z", 0.0)))
		if direction.is_zero_approx():
			continue
		out.append({"player": str(row["playerId"]), "planet": str(row["planet"]), "direction": direction.normalized()})
	return out


## Where one stands on [param data]'s ground in [param direction], in the planet's frame.
static func ground_at(data: PlanetData, direction: Vector3) -> Vector3:
	var height: float = data.sample_height_for_direction(direction, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0,
			CrackCarve.NONE)
	return direction * (data.radius + height + LIFT_M)


static func _planet(tree: SceneTree, planet_name: String) -> Planet:
	for node: Node in tree.get_nodes_in_group(&"planet"):
		var planet := node as Planet
		if planet != null and planet.planet_data != null and str(planet.planet_data.planet_name) == planet_name:
			return planet
	return null
