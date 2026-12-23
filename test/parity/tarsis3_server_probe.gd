extends Node
## tarsis_3's ground on the REAL dedicated server (GameOrchestrator boots it, Horizon is played in-process as in
## test/perf/server_ingest_bench.gd): at each place, how long until the server says there is ground (what a body and a player
## wait for), what a ray meets at that very moment, and what it meets once all is built. A difference is a body let go over a
## hole, or on the wrong ground. An NPC is then left there and must still stand on it.
##
##     GODOT_EDITOR_CUSTOM_FEATURES=dedicated_server godot --headless --path . \
##         res://test/parity/tarsis3_server_probe.tscn -- places=name:lon,lat;... [expect=tarsis3_probe's out]

const PLANET_SCENE := "scenes/systems/tarsis/tarsis_3.tscn"
## Compiled once the server is up: it names the terrain's classes.
const PROBE := "res://test/parity/tarsis3_probe.gd"
const PLANET_UUID := "_planet_SandBox"
## Seconds after which everything round a place is taken as built.
const SETTLE_S := 12.0

var _server: Node
var _planet: Node3D
var _follows := false
var _out: FileAccess
var _worst_ms := 0.0
## Place -> what a player's machine draws at the spots round it (expect=).
var _drawn := {}
var _last_us := 0


func _ready() -> void:
	get_tree().current_scene = null  # the orchestrator's switch to its own scene would free this one
	_run.call_deferred()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_us > 0:
		_worst_ms = maxf(_worst_ms, (now - _last_us) / 1000.0)
	_last_us = now


func say(text: String) -> void:
	print(text)
	if _out != null:
		_out.store_line(text)
		_out.flush()


func _horizon(message: Dictionary) -> void:
	ServerNetwork.dispatch_horizon_message(JSON.parse_string(JSON.stringify(message)))


func _until(done: Callable, seconds: float) -> float:
	var t0 := Time.get_ticks_msec()
	while not done.call():
		await get_tree().process_frame
		if Time.get_ticks_msec() - t0 > seconds * 1000.0:
			return -1.0
	return Time.get_ticks_msec() - t0


func _run() -> void:
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		args[a.get_slice("=", 0)] = a.substr(a.find("=") + 1)
	if args.has("out"):
		_out = FileAccess.open(str(args.out), FileAccess.WRITE)
	_follows = args.has("follow")
	say("[server] dedicated_server=%s" % OS.has_feature("dedicated_server"))
	await _until(func() -> bool:
		_server = NetworkOrchestrator.network_agent
		return is_instance_valid(_server) and _server.get("universe_scene") != null, 60.0)
	_horizon({"namespace": "server", "event": "initial_object", "data": {"object_uuid": PLANET_UUID, "object_type": "planets",
			"object_data": {"scenename": PLANET_SCENE, "name": "SandBox", "parent_id": "",
			"positions": [{"x": 8.0e10, "y": 0.0, "z": 2.0e10}]}}})
	_planet = _server.props_list["planets"].get(PLANET_UUID)
	var ms: float = await _until(func() -> bool: return _planet != null and _planet.get("planet_terrain") != null, 60.0)
	say("[server] planet up after %.0f ms" % ms)
	if ms < 0.0:
		get_tree().quit(1)
		return
	_horizon({"namespace": "server", "event": "zone", "server_uuid": "probe", "server_name": "probe", "data": {"zones": [
			{"id": "probe-zone", "world": "planet", "planet_uuid": PLANET_UUID, "planet_name": "SandBox"}]}})
	if args.has("expect"):
		for line in FileAccess.get_file_as_string(str(args.expect)).split("\n"):
			if line.begins_with("[drawn] "):
				_drawn[line.get_slice(" ", 1).trim_suffix(":")] = line.get_slice(": ", 1).strip_edges().split(" ")
	var n := 0
	for spec: String in str(args.get("places", "")).split(";", false):
		var nside: int = 1 << _planet.planet_terrain.planet_data.max_quadtree_depth
		await _place(spec.get_slice(":", 0), load(PROBE).dir_of(spec.get_slice(":", 1), nside), n)
		n += 1
	say("[end]")
	get_tree().quit(0)


func _place(name: String, dir: Vector3, n: int) -> void:
	var terrain: Node = _planet.planet_terrain
	var data: PlanetData = terrain.planet_data
	var low := dir * (data.radius + 3000.0)
	_worst_ms = 0.0
	_horizon({"namespace": "server", "event": "prewarm", "data": {"planet_uuid": PLANET_UUID, "ttl_ms": 3600000,
			"positions": [{"x": low.x, "y": low.y, "z": low.z}]}})
	var ms: float = await _until(func() -> bool: return terrain.has_collision_under(_planet.to_global(low)), 180.0)
	if ms < 0.0:
		say("[server] %s: NO GROUND after 180 s" % name)
		return
	await get_tree().physics_frame  # the space takes the bodies added in this frame
	await get_tree().physics_frame
	var first := _ray(dir, data.radius)
	var worst := _worst_ms
	_worst_ms = 0.0
	await get_tree().create_timer(SETTLE_S).timeout
	var last := _ray(dir, data.radius)
	say(("[server] %s: ground said ready after %.0f ms (longest frame %.0f ms, then %.0f); met at once %.2f m on %s, "
			+ "once settled %.2f m on %s%s") % [
			name, ms, worst, _worst_ms, first[0], first[1], last[0], last[1], "" if absf(first[0] - last[0]) < 0.01 else "  <-- WRONG GROUND"])
	if _drawn.has(name):
		_against(name, dir, data.radius)
	await _stand(name, dir, last[0] + data.radius, n)


## follow=1: where the NPC is four times a second, and the ground over and under it.
func _follow(name: String, uuid: String, height: float) -> void:
	var terrain: Node = _planet.planet_terrain
	for k in 100:
		await get_tree().create_timer(0.25).timeout
		var who: Node3D = _server.players_list.get(uuid)
		if who == null:
			continue
		var at := _planet.to_local(who.global_position)
		say("[follow] %s %.2f s: %.1f m from the start's height, speed %.1f, floor %s, under it %s, over it %s, ground ready %s" % [name,
				0.25 * (k + 1), at.length() - height, (who as CharacterBody3D).velocity.length(), (who as CharacterBody3D).is_on_floor(),
				_met(who, at, -900.0), _met(who, at, 900.0), terrain.has_collision_under(who.global_position)])


## The rock the vertical through [param who] meets, from 1 m over its feet [param at] (planet frame), [param way] m on: how far, its
## slope (over 90 deg: a face that leans over), its tile. A ray from the sky would stop on a crystal leaning over someone.
func _met(who: Node3D, at: Vector3, way: float) -> String:
	var up := at.normalized()
	var query := PhysicsRayQueryParameters3D.create(_planet.to_global(at + up), _planet.to_global(at + up * (1.0 + way)))
	query.collision_mask = 0xFFFFFFFF
	query.exclude = [(who as CollisionObject3D).get_rid()]
	var hit := _planet.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return "nothing"
	return "%.1f m (%.0f deg, %s)" % [_planet.to_local(hit.position).distance_to(at + up) + signf(way),
			rad_to_deg((_planet.global_basis.inverse() * (hit.normal as Vector3)).angle_to(up)), str((hit.collider as Node).name).right(12)]


## What the server has at the spots round a place against what a player's machine draws there (tarsis3_probe, expect=).
func _against(name: String, dir: Vector3, radius: float) -> void:
	var gaps: Array[float] = []
	var through := 0
	var at: Array = load(PROBE).spots(dir, radius)
	for k in at.size():
		var met: Array = _ray(at[k], radius)
		if not str(_drawn[name][k]).is_valid_float():
			continue
		if met[1] == "nothing":
			through += 1
		else:
			gaps.append(absf(met[0] - float(_drawn[name][k])))
	gaps.sort()
	@warning_ignore("integer_division")
	var median: float = gaps[gaps.size() / 2] if not gaps.is_empty() else INF
	say("[server] %s: against what a player sees at %d spots, off by %.2f m (median), %.2f m (worst), %d with no ground%s" % [name,
			at.size(), median, gaps[-1] if not gaps.is_empty() else INF, through,
			"" if through == 0 and median < 0.5 else "  <-- NOT THE SAME GROUND"])
	if median < 0.5:
		return
	# Built again now, by the same planet: was the one that stands made too early, or is the planet another?
	var data: PlanetData = _planet.planet_terrain.planet_data
	var nside := 1 << data.max_quadtree_depth
	var ipix := HEALPix.vec2pix_nest(nside, dir)
	var shape := PlanetChunk.generate_collision_shape_healpix(data, nside, ipix, data.collision_col_res_for(nside))
	var mesh := TriangleMesh.new()
	mesh.create_from_faces(shape.get_faces())
	var centre := PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(nside, ipix) * radius)
	var hit := mesh.intersect_ray(dir * (radius + 12000.0) - centre, -dir)
	say("[server] %s: chunk %d built again: %.2f m, provisional %d; ground %s" % [name, ipix,
			((hit.position as Vector3) + centre).length() - radius if not hit.is_empty() else INF, data.climb_count(),
			load(PROBE).ground_of(data)])


## [altitude of what a ray from 12 km up meets, its body's name].
func _ray(dir: Vector3, radius: float) -> Array:
	var state := _planet.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(_planet.to_global(dir * (radius + 12000.0)), _planet.to_global(dir * (radius - 3000.0)))
	query.collision_mask = 0xFFFFFFFF
	var hit := state.intersect_ray(query)
	if hit.is_empty():
		return [-1.0, "nothing"]
	return [_planet.to_local(hit.position).length() - radius, (hit.collider as Node).name]


func _stand(name: String, dir: Vector3, height: float, n: int) -> void:
	var p := dir * (height + 1.5)
	var uuid := "bench0001-0000-4000-8000-%012d" % n
	_horizon({"namespace": "server", "event": "add_prop", "data": {"object_uuid": uuid, "object_type": "player", "object_data": {
			"action": "land:1", "carry_prompt": "", "carrying": false, "floating": false, "head": 0.3, "head_yaw": 0.0, "is_npc": true,
			"mining_tool": false, "name": "npc", "parent_id": PLANET_UUID, "perforating": false,
			"position": {"x": p.x, "y": p.y, "z": p.z}, "rotation": {"x": 0.0, "y": 1.708, "z": 0.0},
			"seat": "", "spawn_appartment_id": "", "stance": 0.0, "tools": "", "type": "player", "uuid": uuid}}})
	if _follows:
		await _follow(name, uuid, height)
	await get_tree().create_timer(6.0).timeout
	var who: Node3D = _server.players_list.get(uuid)
	if who == null:
		say("[server] %s: the NPC never came" % name)
		return
	var now := _planet.to_local(who.global_position)
	say("[server] %s: an NPC left 1.5 m up stands %.2f m over that ground, %.1f m aside" % [name, now.length() - height,
			(now - dir * now.dot(dir)).length()])
	if absf(now.length() - height) < 1.0:
		return
	# It slid down a slope, or went through the ground: followed until it stops.
	var from := now
	for wait in 10:
		await get_tree().create_timer(2.0).timeout
		now = _planet.to_local(who.global_position)
		if now.distance_to(from) < 0.5:
			break
		from = now
	say("[server] %s: it went on to %.1f m lower, %.1f m aside; under it %s, over it %s" % [name, height - now.length(),
			(now - dir * now.dot(dir)).length(), _met(who, now, -900.0), _met(who, now, 900.0)])
