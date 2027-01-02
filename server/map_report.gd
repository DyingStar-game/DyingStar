extends RefCounted

## SERVER: what this game server holds, said to the universe simulator for the admin map: the zones it
## simulates and the caves dug on its planets, their plan worked out as the game digs it. Used by path.

## Plans laid out at most per report: laying one out takes a few milliseconds.
const NEW_PLANS := 4

## Cave signature -> its plan.
static var _plans: Dictionary = {}


## Tell the simulator. [param agent] is the game server (its zones, name and players); [param call] the
## simulator's internal API: func(method, path, body) -> {ok, data | error}.
static func sync(call: Callable, agent: Node) -> void:
	if agent == null or str(agent.serverinfo_name) == "":
		return
	var players: int = agent.players_list.values().filter(func(p: Variant) -> bool:
		return is_instance_valid(p) and not bool(p.get("is_npc"))).size()
	await call.call(HTTPClient.METHOD_PUT, "/game-map", {
		"server": {"name": str(agent.serverinfo_name), "players": players, "zones": zones_of(agent.server_zones)},
		"caves": _caves(agent),
	})


## The server's zones as the map takes them: {planet (null in space), bounds (null: the whole)}. Pure.
static func zones_of(zones: Array) -> Array:
	return zones.map(func(zone: Dictionary) -> Dictionary:
		var on_planet: bool = str(zone.get("world", "")) == "planet"
		return {"planet": str(zone.get("planet_name", "")) if on_planet else null, "bounds": zone.get("bounds")})


## A cave's plan ([param graph], CaveLayoutV8.layout) in the planet's frame through [param frame]. Pure.
static func plan_of(graph: Dictionary, frame: Transform3D) -> Dictionary:
	return {
		"rooms": graph.rooms.map(func(room: Dictionary) -> Dictionary:
			return {"name": CaveLayoutV8.NAMES.get(room.archetype, room.archetype), "at": _v(frame * (room.a as Vector3)),
				"radius": snappedf(maxf(room.size.x, room.size.z), 0.1)}),
		"galleries": graph.links.map(func(link: Dictionary) -> Dictionary:
			return {"width": snappedf(link.width, 0.1),
				"points": Array(link.points).map(func(p: Vector3) -> Array: return _v(frame * p))}),
	}


static func _caves(agent: Node) -> Array:
	var out: Array = []
	var left := NEW_PLANS
	for planet: Variant in agent.props_list.get("planets", {}).values():
		var body := planet as Planet
		if body == null or body.planet_data == null or body.planet_terrain == null:
			continue
		for site: CavePlacement in _sites(body):
			if site == null:
				continue
			var key := site.signature()
			if not _plans.has(key):
				if left == 0:
					continue
				left -= 1
				_plans[key] = plan_of(CaveLayoutV8.layout(site.profile.snapshot(site.seed)), site.cave_transform())
			var cave: Dictionary = (_plans[key] as Dictionary).duplicate()
			cave.merge({"planet": str(body.planet_data.planet_name), "id": site.placement_id,
				"name": site.resource_name if site.resource_name != "" else site.placement_id,
				"entrance": _v(site.surface_transform().origin)})
			out.append(cave)
	return out


## The caves of a planet: those it ships with, and those saved on it that this server registered.
static func _sites(planet: Planet) -> Array:
	var registry: CavePlanetRegistry = planet.planet_terrain.stargrot_registry
	return planet.planet_data.cave_placements + (registry.networked_sites() if registry != null else [])


static func _v(v: Vector3) -> Array:
	return [snappedf(v.x, 0.1), snappedf(v.y, 0.1), snappedf(v.z, 0.1)]
