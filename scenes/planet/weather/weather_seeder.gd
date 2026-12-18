class_name WeatherSeeder
extends Node
## SERVER: decides the dust walls and devils the weather draws over its planet (its parent) and networks them, once.
##
## They used to be drawn on every machine from the relief's hashes, the time, the solar hour and the service's air
## (WeatherRelief.walls_near, devils_near): the same numbers everywhere, so in principle the same walls. But only the
## server's count for the game -- the village alarm, and the gusts that slam a door -- and a light prop a devil lifts
## or a wall pushes needs the server's physics (ddurieux, 2026-12-01). So the server draws them here, as before, and
## makes each a networked prop of pure data: a natural wall a ForcedDustWall (age0 0), a devil a DustDevilProp.
## In a game every machine then reads the props (ClimateWeather.networked): the drawing, the wind, the dust, the
## sound, the alarm. Nothing pushes anything yet: the props carry what the physics will need.
##
## Around each player every EVERY_S (walls and devils), around each village every VILLAGE_EVERY_S (walls only: its
## alarm), the walls born within AHEAD_S included so the alarm can forecast them. A prop's uuid is stable (its draw:
## a cell's for a day, or for a devil's life), so a wall seen from two places, or again after a restart, is made once.
## A prop ends itself at its dies_at (ForcedDustWall, DustDevilProp: queue_free, which deletes it for Horizon too).

## How often the walls and devils around the players are drawn, seconds of real time.
const EVERY_S := 5.0
## How often the walls around the villages are drawn, seconds (a wall takes minutes to cross one).
const VILLAGE_EVERY_S := 30.0
## How far around a player the devils are drawn (m): past the distance their props reach a client
## (items_def/dust_devil_def.json, 10 km), with a margin for a devil that walks into it.
const DEVIL_RANGE_M := 12000.0
## How far ahead the walls are made (s): the village alarm's forecast (VillageAlarm.LOOKAHEAD_S).
const AHEAD_S := 600.0
## A prop's entry kept this long past its end (s), so a late look does not make it again.
const FORGET_AFTER_S := 120.0

## TEST: the server ini's `[debug] wall_hour=<local solar hour>` (17.5: the walls' hour, WeatherRelief.WALL_FROM_H
## + WALL_SPREAD_H) draws the natural walls round every player and village as at that hour of the afternoon,
## whatever the time: real walls of the relief (its cells, cliffs, air), networked as in play, to test them without
## waiting for the evening. Under 0 (the default): off.
var wall_hour: float = SettingsManager._server_ini_number("debug", "wall_hour", -1.0)
## When wall_hour began (s, the shared clock), -1 before the first draw.
var _wall_hour_from: float = -1.0

var _planet: Planet = null
## uuid -> dies_at of the props made (or found) over the planet.
var _made: Dictionary = {}
var _since: float = 0.0
var _since_villages: float = VILLAGE_EVERY_S
## How many walls were networked so far, and villages watched last time (for the log lines).
var _walls_made: int = 0
var _villages_seen: int = -1


func _ready() -> void:
	name = "WeatherSeeder"
	_planet = get_parent() as Planet
	set_process(_planet != null and GameOrchestrator.is_server())
	if is_processing() and wall_hour >= 0.0:
		print("[WeatherSeeder] !! %s: [debug] wall_hour=%s -- the natural walls drawn as at that solar hour, not now's."
				% [_planet.name, wall_hour])


func _process(delta: float) -> void:
	_since += delta
	_since_villages += delta
	if _since < EVERY_S:
		return
	_since = 0.0
	var villages := _since_villages >= VILLAGE_EVERY_S
	if villages:
		_since_villages = 0.0
	seed_now(villages)


## Draw the walls and devils around the players (and the villages' walls when [param villages]) and network the
## ones not made yet.
func seed_now(villages: bool) -> void:
	var weather := _planet.current_weather_source() as ClimateWeather
	if weather == null or weather.profile == null or not weather.local_enabled or _planet.planet_data == null \
			or _planet.uuid == "":
		return
	var t := ClimateWeather.now()
	_know_existing(t)
	var before := _made.size()
	var walls_before := _walls_made
	var players := _player_places()
	var village_places := _village_places() if villages else []
	if villages and village_places.size() != _villages_seen:
		_villages_seen = village_places.size()
		print("[WeatherSeeder] %s: watching %d village(s) for their walls" % [_planet.name, _villages_seen])
	var places := players + village_places
	var sun_lon := weather.sun_over(_planet).x
	for place: Vector2 in places:
		var ahead := 0.0
		if wall_hour >= 0.0:
			# The hour runs on from wall_hour as the server runs: a wall lives its life, then the next ones come.
			if _wall_hour_from < 0.0:
				_wall_hour_from = t
			var hour := wall_hour + (t - _wall_hour_from) / maxf(weather.profile.rotation_period_s, 1.0) * 24.0
			ahead = fposmod(hour - WeatherRelief.solar_hours(place.x, sun_lon), 24.0)
		for at: float in [t, t + AHEAD_S]:
			for wall: Dictionary in weather.computed_walls_at(_planet, place, at, ahead):
				_make_wall(wall, at, weather.profile.radius_m)
	for place: Vector2 in players:
		for devil: Dictionary in weather.computed_devils_near(_planet, place, DEVIL_RANGE_M, t):
			_make_devil(devil, t, weather.profile.radius_m)
	var made := _made.size() - before
	if made > 0:
		var walls := _walls_made - walls_before
		print("[WeatherSeeder] %s: %d wall(s), %d devil(s) networked (%d player(s), %d place(s))" % [
				_planet.name, walls, made - walls, players.size(), places.size()])


func _make_wall(wall: Dictionary, t: float, radius_m: float) -> void:
	var uuid := ForcedDustWall.natural_uuid(_planet.uuid, int(wall["id"]))
	if _made.has(uuid):
		return
	var at_local := HEALPix.lonlat2vec(float(wall["lon"]), float(wall["lat"])) * radius_m
	var data := ForcedDustWall.natural_spawn_data(_planet.uuid, wall, t, at_local, radius_m)
	_made[uuid] = float(data["dies_at"])
	_walls_made += 1
	NetworkOrchestrator.spawn_prop_authoritative(data)


func _make_devil(devil: Dictionary, t: float, radius_m: float) -> void:
	var uuid := DustDevilProp.stable_uuid(_planet.uuid, int(devil["id"]))
	if _made.has(uuid):
		return
	var at_local := HEALPix.lonlat2vec(float(devil["lon"]), float(devil["lat"])) * radius_m
	var data := DustDevilProp.spawn_data(_planet.uuid, devil, t, at_local)
	_made[uuid] = float(data["dies_at"])
	NetworkOrchestrator.spawn_prop_authoritative(data)


## The props already over the planet (made before a restart, persisted and sent back) are known, and the entries
## of the ones long over are dropped.
func _know_existing(t: float) -> void:
	for group: StringName in [ForcedDustWall.GROUP, DustDevilProp.GROUP]:
		for node: Node in get_tree().get_nodes_in_group(group):
			if node.get_parent() != _planet:
				continue
			var net := PropSync.of(node)
			if net != null and net.uuid != "":
				_made[net.uuid] = float(node.get("dies_at"))
	for uuid: String in _made.keys():
		if float(_made[uuid]) + FORGET_AFTER_S < t:
			_made.erase(uuid)


## Where the players on this planet stand, (lon, lat) in degrees. On the server each planet is the origin of its own
## world: a player's position is read against its own planet.
func _player_places() -> Array:
	var out := []
	var agent: Node = NetworkOrchestrator.network_agent
	var players: Dictionary = agent.get("players_list") if agent != null and "players_list" in agent else {}
	for player: Variant in players.values():
		if not (is_instance_valid(player) and player is Node3D) or Planet.of(player as Node) != _planet:
			continue
		var dir := _planet.local_dir_of((player as Node3D).global_position)
		if not dir.is_zero_approx():
			out.append(HEALPix.vec2lonlat(dir))
	return out


## Where the planet's villages stand, (lon, lat) in degrees, asleep or not: the server's prop registry (every
## village it was sent, in its planet's frame), else PlanetTerrain.village_zones (the ones with a layout only).
func _village_places() -> Array:
	var out := []
	var agent: Node = NetworkOrchestrator.network_agent
	var registry: Variant = agent.get("prop_registry") if agent != null and "prop_registry" in agent else null
	if registry != null and "entries" in registry:
		for entry: Dictionary in (registry.entries as Dictionary).values():
			if str(entry.get("type", "")) == "poi_village" and str(entry.get("world", "")) == _planet.uuid \
					and entry.get("pos") is Vector3 and not (entry["pos"] as Vector3).is_zero_approx():
				out.append(HEALPix.vec2lonlat((entry["pos"] as Vector3).normalized()))
		if not out.is_empty():
			return out
	var terrain: Variant = _planet.get("planet_terrain")
	if terrain == null or not is_instance_valid(terrain) or not terrain.has_method("village_zones"):
		return out
	for zone: Dictionary in terrain.village_zones():
		var at: Vector3 = zone["local_pos"]
		if not at.is_zero_approx():
			out.append(HEALPix.vec2lonlat(at.normalized()))
	return out
