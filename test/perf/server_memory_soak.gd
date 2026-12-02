extends Node
## Soak: does the dedicated server give its memory back when players leave?
##
## Boots the REAL dedicated server and plays Horizon in-process (same trick as server_ingest_bench:
## JSON round trip + ServerNetwork.dispatch_horizon_message). Then, SOAK_CYCLES times:
##   arrive  SOAK_PLAYERS human players (add_prop/player), at the captured village and at random spots
##           up to SOAK_SPREAD_M around it — a new set of spots every cycle, as players roam;
##   walk    SOAK_WALK_S seconds, each player forward, a new heading every 30 s (player/move);
##   leave   remove_player for all of them (what Horizon sends on a disconnect);
##   idle    SOAK_IDLE_S seconds with nobody on the server.
## Every SOAK_SAMPLE_S it writes a CSV line: process RSS (/proc/self/status), Godot's own allocator
## (Performance MEMORY_STATIC), object / node / orphan counts, physics, players, registry, terrain.
## At the end of every idle it writes a node census (by script or class) and the size of every
## Dictionary/Array script variable of the server, its terrain, the planet data and every autoload,
## each compared with the baseline taken before the first cycle: what grew and never came back down.
##
## Run with:
##   GODOT_EDITOR_CUSTOM_FEATURES=dedicated_server godot --headless --path . \
##     res://test/perf/server_memory_soak.tscn srvini=<server.ini copy, another port>
## Output: user://server_memory_soak.txt (SOAK lines) and user://server_memory_soak.csv.
## SOAK_TAG is appended to both file names. SOAK_HOLD_S keeps the process alive (idle) after the last
## cycle, for probes from outside (gdb).

const PLANET_SCENE := "scenes/systems/tarsis/tarsis_3.tscn"
const PLANET_ORBIT := Vector3(8.0e10, 0.0, 2.0e10)
const PAYLOADS := "user://server_ingest_payloads.json"
const PLAYER_DATA := {
	"action": "land:1", "carry_prompt": "", "carrying": false, "floating": false, "head": 0.3,
	"head_yaw": 0.0, "is_npc": false, "mining_tool": false, "name": "soak", "parent_id": "",
	"perforating": false, "position": {"x": 0.0, "y": 0.0, "z": 0.0}, "rotation": {"x": 0.0, "y": 0.0, "z": 0.0},
	"seat": "", "spawn_appartment_id": "", "stance": 0.0, "tools": "", "type": "player", "uuid": "",
}

static var out_file: FileAccess = null
static var csv_file: FileAccess = null

var _server: Node = null
var _planet: Node = null
var _planet_uuid: String = "_planet_SandBox"
var _ground_pos: Vector3 = Vector3(4465613.947, 2669284.115, -3663506.259)
var _items: Array = []
var _t0_ms: int = 0
var _phase: String = "boot"
var _cycle: int = 0
var _next_sample_ms: int = 0
var _sample_s: float = 5.0
var _baseline_sizes: Dictionary = {}
var _baseline_census: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _move_seq: int = 0


func say(t: String) -> void:
	if out_file == null:
		out_file = FileAccess.open("user://server_memory_soak%s.txt" % OS.get_environment("SOAK_TAG"), FileAccess.WRITE)
	out_file.store_line(t)
	out_file.flush()
	print(t)


func _env_i(key: String, def: int) -> int:
	var v: String = OS.get_environment(key)
	return int(v) if v != "" else def


func _ready() -> void:
	get_tree().current_scene = null
	_rng.seed = _env_i("SOAK_SEED", 12345)
	_sample_s = float(_env_i("SOAK_SAMPLE_S", 5))
	_t0_ms = Time.get_ticks_msec()
	say("SOAK start pid=%d dedicated_server=%s" % [OS.get_process_id(), str(OS.has_feature("dedicated_server"))])
	say("SOAK mem at _ready (autoloads in): %s" % _mem_line())
	_run.call_deferred()


func _process(_d: float) -> void:
	if Time.get_ticks_msec() >= _next_sample_ms and _server != null:
		_next_sample_ms = Time.get_ticks_msec() + int(_sample_s * 1000.0)
		_sample()


func _run() -> void:
	if not _load_payloads():
		get_tree().quit(1)
		return
	if not await _wait_until(func():
		_server = NetworkOrchestrator.network_agent
		return _server != null and is_instance_valid(_server) and _server.get("universe_scene") != null,
		60000, "server up"):
		get_tree().quit(1)
		return
	say("SOAK mem server up: %s" % _mem_line())
	if not await _make_planet():
		get_tree().quit(1)
		return
	say("SOAK mem planet + zone: %s" % _mem_line())
	await _seconds(10.0)
	say("SOAK mem planet + zone + 10 s: %s" % _mem_line())
	_phase = "village"
	if _env_i("SOAK_VILLAGE", 1) == 1:
		await _ingest_village()
	_horizon({"namespace": "server", "event": "initial_object_end", "data": {}})
	_phase = "settle"
	await _seconds(float(_env_i("SOAK_SETTLE_S", 90)))
	_baseline_sizes = _container_sizes()
	_baseline_census = _census()
	_sample()
	say("SOAK baseline %s" % _mem_line())
	var cycles: int = _env_i("SOAK_CYCLES", 6)
	for c in cycles:
		_cycle = c + 1
		await _one_cycle()
		_report_growth("after cycle %d idle" % _cycle)
	var hold: int = _env_i("SOAK_HOLD_S", 0)
	if hold > 0:
		_phase = "hold"
		say("SOAK holding %d s for outside probes (pid %d)" % [hold, OS.get_process_id()])
		await _seconds(float(hold))
		_report_growth("after hold")
	say("SOAK done %s" % _mem_line())
	get_tree().quit(0)


# --- the cycle ----------------------------------------------------------------------------------

func _one_cycle() -> void:
	var n: int = _env_i("SOAK_PLAYERS", 24)
	var spread: float = float(_env_i("SOAK_SPREAD_M", 15000))
	var uuids: Array[String] = []
	_phase = "arrive"
	var up0: Vector3 = _ground_pos.normalized()
	for i in n:
		var uuid: String = "soak%04d-%04d-4000-8000-000000000000" % [_cycle, i]
		var dir: Vector3 = up0
		if i >= n / 3:  # a third at the village, the rest spread around it
			var east: Vector3 = up0.cross(Vector3.UP).normalized()
			var north: Vector3 = east.cross(up0)
			var r: float = spread * sqrt(_rng.randf())
			var a: float = _rng.randf() * TAU
			dir = (_ground_pos + (east * cos(a) + north * sin(a)) * r).normalized()
		else:
			var east2: Vector3 = up0.cross(Vector3.UP).normalized()
			dir = (_ground_pos + east2 * float(i) * 4.0).normalized()
		var surf: Vector3 = _planet.planet_terrain.surface_point_for_direction(dir)
		var p: Vector3 = surf + dir * 2.0 + PLANET_ORBIT
		var od: Dictionary = PLAYER_DATA.duplicate(true)
		od["uuid"] = uuid
		od["name"] = "soak_%d_%d" % [_cycle, i]
		od["position"] = {"x": p.x, "y": p.y, "z": p.z}
		_horizon({"namespace": "server", "event": "add_prop",
			"data": {"object_uuid": uuid, "object_type": "player", "object_data": od}})
		uuids.append(uuid)
		await get_tree().process_frame
	say("SOAK cycle %d: %d players live" % [_cycle, _server.players_list.size()])
	_phase = "walk"
	var walk_s: float = float(_env_i("SOAK_WALK_S", 240))
	var t_end: int = Time.get_ticks_msec() + int(walk_s * 1000.0)
	var next_turn: int = 0
	while Time.get_ticks_msec() < t_end:
		var now: int = Time.get_ticks_msec()
		var turn: bool = now >= next_turn
		if turn:
			next_turn = now + 30000
		for uuid in uuids:
			_send_move(uuid, turn)
		await _seconds(1.0)
	_sample()
	var census_live: Dictionary = _census()
	_phase = "leave"
	for uuid in uuids:
		_horizon({"namespace": "server", "event": "remove_player",
			"data": {"object_uuid": uuid, "object_type": "player"}})
	await get_tree().process_frame
	_sample()
	say("SOAK cycle %d: players left, live census top: %s" % [_cycle, _census_top(census_live, _baseline_census, 12)])
	_phase = "idle"
	await _seconds(float(_env_i("SOAK_IDLE_S", 300)))
	_sample()


## A forward walk on a heading picked at random in the player's own tangent plane (planet-local
## rotation, frame null = the player's parent, as a client that does not name it).
var _headings: Dictionary = {}

func _send_move(uuid: String, turn: bool) -> void:
	var player: Node3D = _server.players_list.get(uuid)
	if player == null or not is_instance_valid(player):
		return
	if turn or not _headings.has(uuid):
		var up: Vector3 = player.position.normalized()
		var b: Basis = Basis(up, _rng.randf() * TAU) * player.basis.orthonormalized()
		_headings[uuid] = b.get_euler()
	var rot: Vector3 = _headings[uuid]
	_move_seq += 1
	_horizon({"namespace": "player", "event": "move", "player_id": uuid,
		"data": {"pos": {"x": 0.0, "y": -1.0}, "rot": {"x": rot.x, "y": rot.y, "z": rot.z}, "seq": _move_seq}})


# --- boot ---------------------------------------------------------------------------------------

func _load_payloads() -> bool:
	var path: String = OS.get_environment("BENCH_PAYLOADS") if OS.get_environment("BENCH_PAYLOADS") != "" else PAYLOADS
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		say("SOAK no payloads at %s (server_ingest_bench capture); running without the village" % path)
		return true
	var saved: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	var uuids: Dictionary = {}
	for it in saved["items"]:
		uuids[str(it["object_uuid"])] = true
	for it in saved["items"]:
		var pid: String = str(it["object_data"].get("parent_id", ""))
		if pid != "" and not uuids.has(pid):
			_planet_uuid = pid
			break
	_items = _parents_first(saved["items"], uuids)
	for it in _items:
		var od: Dictionary = it["object_data"]
		if str(it["object_type"]) == "cargo_depot" and str(od.get("parent_id", "")) == _planet_uuid:
			_ground_pos = Vector3(od["position"]["x"], od["position"]["y"], od["position"]["z"])
			break
	say("SOAK payloads %d items on planet %s" % [_items.size(), _planet_uuid])
	return true


static func _parents_first(items: Array, uuids: Dictionary) -> Array:
	var depth: Dictionary = {}
	var by_uuid: Dictionary = {}
	for it in items:
		by_uuid[str(it["object_uuid"])] = it
	for it in items:
		var d: int = 0
		var cur: Dictionary = it
		while d < 16:
			var pid: String = str(cur["object_data"].get("parent_id", ""))
			if not uuids.has(pid):
				break
			d += 1
			cur = by_uuid[pid]
		depth[str(it["object_uuid"])] = d
	var out: Array = items.duplicate()
	out.sort_custom(func(a, b): return depth[str(a["object_uuid"])] < depth[str(b["object_uuid"])])
	return out


func _make_planet() -> bool:
	_horizon({"namespace": "server", "event": "initial_object", "data": {
		"object_uuid": _planet_uuid, "object_type": "planets", "object_data": {
			"scenename": PLANET_SCENE, "name": "SandBox", "parent_id": "",
			"positions": [{"x": PLANET_ORBIT.x, "y": PLANET_ORBIT.y, "z": PLANET_ORBIT.z}]}}})
	_planet = _server.props_list["planets"].get(_planet_uuid)
	if _planet == null:
		say("SOAK planet not created")
		return false
	if not await _wait_until(func(): return _planet.get("planet_terrain") != null, 60000, "planet terrain"):
		return false
	_horizon({"namespace": "server", "event": "zone", "server_uuid": "soak-server", "server_name": "soak",
		"data": {"zones": [{"id": "soak-zone", "world": "planet", "planet_uuid": _planet_uuid, "planet_name": "SandBox"}]}})
	return true


func _ingest_village() -> void:
	var batch: int = 0
	for it in _items:
		_horizon({"namespace": "server", "event": "initial_object", "data": (it as Dictionary).duplicate(true)})
		batch += 1
		if batch >= 8:
			batch = 0
			await get_tree().process_frame
	say("SOAK village ingested: registry=%d" % _server.prop_registry.entries.size())


# --- measures -----------------------------------------------------------------------------------

func _horizon(message: Dictionary) -> void:
	ServerNetwork.dispatch_horizon_message(JSON.parse_string(JSON.stringify(message)))


func _seconds(s: float) -> void:
	var end: int = Time.get_ticks_msec() + int(s * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _wait_until(cond: Callable, timeout_ms: int, what: String) -> bool:
	var t0: int = Time.get_ticks_msec()
	while not cond.call():
		await get_tree().process_frame
		if Time.get_ticks_msec() - t0 > timeout_ms:
			say("SOAK timeout waiting for %s" % what)
			return false
	say("SOAK %s after %d ms" % [what, Time.get_ticks_msec() - t0])
	return true


## VmRSS, VmHWM, RssAnon, RssFile (kB) of this process.
func _proc_status() -> Dictionary:
	var out: Dictionary = {}
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return out
	while true:
		var line: String = f.get_line()
		if line == "" and f.eof_reached():
			break
		for k in ["VmRSS", "VmHWM", "RssAnon", "RssFile", "Threads"]:
			if line.begins_with(k + ":"):
				out[k] = int(line.split(":")[1].strip_edges().split(" ")[0])
	f.close()
	return out


func _mem_line() -> String:
	var st: Dictionary = _proc_status()
	return "rss=%d MiB anon=%d MiB static=%d MiB objects=%d nodes=%d orphans=%d" % [
		int(st.get("VmRSS", 0)) / 1024, int(st.get("RssAnon", 0)) / 1024,
		int(Performance.get_monitor(Performance.MEMORY_STATIC)) >> 20,
		int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))]


func _sample() -> void:
	if csv_file == null:
		csv_file = FileAccess.open("user://server_memory_soak%s.csv" % OS.get_environment("SOAK_TAG"), FileAccess.WRITE)
		csv_file.store_line("t_s,cycle,phase,rss_mib,hwm_mib,anon_mib,file_mib,threads,static_mib,static_max_mib,"
			+ "objects,resources,nodes,orphans,phys_active,players,registry,live_props,chunks,pinned,residency,fps,"
			+ "tile_cache_mib,tiles,modifier_mib,modifier_tiles")
	var st: Dictionary = _proc_status()
	var live: int = 0
	for t in _server.props_list:
		var d = _server.props_list[t]
		if d is Dictionary:
			live += (d as Dictionary).size()
	var terrain = _planet.planet_terrain if _planet != null else null
	var chunks: int = (terrain.get("_server_collision_chunks") as Dictionary).size() if terrain != null else 0
	var pinned: int = (terrain.get("_pinned_chunks") as Dictionary).size() if terrain != null else 0
	var res: int = (terrain.get("_residency_keys") as Dictionary).size() if terrain != null else 0
	var pd = terrain.get("planet_data") if terrain != null else null
	var tile_mib: float = float(pd.get("_cache_bytes")) / 1048576.0 if pd != null else 0.0
	var tiles: int = (pd.get("_chunk_images") as Dictionary).size() if pd != null else 0
	var mod_mib: float = float(pd.get("_modifier_bytes")) / 1048576.0 if pd != null else 0.0
	var mods: int = (pd.get("_modifier_tiles") as Dictionary).size() if pd != null else 0
	csv_file.store_line("%.0f,%d,%s,%.0f,%.0f,%.0f,%.0f,%d,%.0f,%.0f,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%.0f,%.1f,%d,%.1f,%d" % [
		(Time.get_ticks_msec() - _t0_ms) / 1000.0, _cycle, _phase,
		int(st.get("VmRSS", 0)) / 1024.0, int(st.get("VmHWM", 0)) / 1024.0,
		int(st.get("RssAnon", 0)) / 1024.0, int(st.get("RssFile", 0)) / 1024.0, int(st.get("Threads", 0)),
		Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		Performance.get_monitor(Performance.MEMORY_STATIC_MAX) / 1048576.0,
		int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		_server.players_list.size(), _server.prop_registry.entries.size(), live, chunks, pinned, res,
		Performance.get_monitor(Performance.TIME_FPS), tile_mib, tiles, mod_mib, mods])
	csv_file.flush()


## Node count by script file (or class), over the whole tree.
func _census() -> Dictionary:
	var out: Dictionary = {}
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var s: Script = n.get_script()
		var key: String = s.resource_path.get_file() if s != null and s.resource_path != "" else n.get_class()
		out[key] = int(out.get(key, 0)) + 1
		for c in n.get_children(true):
			stack.append(c)
	return out


func _census_top(now: Dictionary, base: Dictionary, k: int) -> String:
	var diffs: Array = []
	for key in now:
		var d: int = int(now[key]) - int(base.get(key, 0))
		if d != 0:
			diffs.append([key, d])
	for key in base:
		if not now.has(key):
			diffs.append([key, -int(base[key])])
	diffs.sort_custom(func(a, b): return absi(a[1]) > absi(b[1]))
	var parts: PackedStringArray = []
	for i in mini(k, diffs.size()):
		parts.append("%s%+d" % [diffs[i][0], diffs[i][1]])
	return ", ".join(parts)


## owner.var -> size, for every Dictionary / Array / Packed* script variable of the long-lived objects.
func _container_sizes() -> Dictionary:
	var owners: Dictionary = {"server": _server}
	if _planet != null:
		owners["planet"] = _planet
		var terrain = _planet.get("planet_terrain")
		if terrain != null:
			owners["terrain"] = terrain
			var pd = terrain.get("planet_data")
			if pd != null:
				owners["planet_data"] = pd
	if _server.get("prop_registry") != null:
		owners["registry"] = _server.prop_registry
	for c in get_tree().root.get_children():
		if c != self and c.get_script() != null:
			owners["/" + c.name] = c
	var out: Dictionary = {}
	for oname in owners:
		var o: Object = owners[oname]
		for p in o.get_property_list():
			if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
				continue
			var v = o.get(p["name"])
			var n: int = -1
			if v is Dictionary:
				n = (v as Dictionary).size()
			elif v is Array:
				n = (v as Array).size()
			elif typeof(v) >= TYPE_PACKED_BYTE_ARRAY and typeof(v) <= TYPE_PACKED_VECTOR4_ARRAY:
				n = v.size()
			if n >= 0:
				out["%s.%s" % [oname, p["name"]]] = n
	return out


func _report_growth(title: String) -> void:
	say("SOAK ---- %s: %s" % [title, _mem_line()])
	var now: Dictionary = _container_sizes()
	var grown: Array = []
	for k in now:
		var d: int = int(now[k]) - int(_baseline_sizes.get(k, 0))
		if d > 0:
			grown.append([k, int(_baseline_sizes.get(k, 0)), int(now[k])])
	grown.sort_custom(func(a, b): return a[2] - a[1] > b[2] - b[1])
	for g in grown.slice(0, 40):
		say("SOAK   grew %-60s %7d -> %7d" % [g[0], g[1], g[2]])
	say("SOAK   census vs baseline: %s" % _census_top(_census(), _baseline_census, 25))
	say("SOAK   orphans: %s" % _orphans())


## Orphan nodes (alive, in no tree), counted by script or class and by their own name.
func _orphans() -> String:
	var by: Dictionary = {}
	for id in Node.get_orphan_node_ids():
		var n: Object = instance_from_id(id)
		if n == null:
			continue
		var s: Script = n.get_script()
		var key: String = (s.resource_path.get_file() if s != null and s.resource_path != "" else n.get_class()) \
				+ ":" + str((n as Node).name)
		by[key] = int(by.get(key, 0)) + 1
	var keys: Array = by.keys()
	keys.sort_custom(func(a, b): return by[a] > by[b])
	var parts: PackedStringArray = []
	for k in keys.slice(0, 20):
		parts.append("%s x%d" % [k, by[k]])
	return ", ".join(parts)
