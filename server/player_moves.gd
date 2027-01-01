extends RefCounted

## SERVER: players and NPCs moved from the admin map. An admin orders it from the universe simulator; the game
## server holding the player takes the order (MissionHeartbeat, every few seconds) and puts them on the ground
## there, as a teleporter does. Used by path (no class_name).

## Above the ground they arrive (m): the terrain under them may still be coming.
const LIFT_M := 1.0


## Take the orders for [param players] ({uuid -> body}) and carry them out. [param call] is the simulator's
## internal API: func(method, path, body) -> {ok, data | error}. Returns how many were moved.
static func sync(call: Callable, players: Dictionary) -> int:
	var held: Array = players.keys().filter(func(id: String) -> bool: return is_instance_valid(players[id]))
	if held.is_empty():
		return 0
	var answer: Dictionary = await call.call(HTTPClient.METHOD_POST, "/player-moves", {"players": held})
	if not bool(answer.get("ok", false)):
		return 0
	var moved := 0
	for order: Dictionary in orders_of(answer.get("data")):
		var body: Variant = players.get(order["player"])
		var planet := PlanetRegistry.find_by_name(order["planet"])
		if not is_instance_valid(body) or planet == null or planet.planet_terrain == null \
				or not body.has_method("server_teleport_to"):
			continue
		body.server_teleport_to(planet, above(planet.planet_terrain.surface_point_for_direction(order["direction"])))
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


## Where one stands over [param ground], a point of the surface in the planet's frame. Pure.
static func above(ground: Vector3) -> Vector3:
	return ground + ground.normalized() * LIFT_M
