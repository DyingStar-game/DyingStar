extends RefCounted
## SERVER: what Horizon sends this server — the objects near what it simulates, not its whole zones — and
## the points that decide it (Horizon: ds_game_server/src/interest.rs).
##
## A server used to be sent every object of its zones at start and kept them all as data for its lifetime
## (PropRegistry): on a mining planet, ~3 300 rocks more per wave of players, never given back
## (test/perf/server_memory_soak, 2026-12-02). Now, as GORC does for the clients:
## * this server publishes where it needs the world ([code]props/interest[/code]: its players, its NPCs, the
##   players asleep for a hand-over, the vehicles still rolling), planet-local, whenever one of them moved
##   [code][streaming] interest_min_move_m[/code] (or changed its speed by as much a second) or the set
##   changed, at most once a second. With how fast each goes: Horizon reads from its database what lies ahead;
## * Horizon sends what lies within 1.2 × its type's existence distance of a point that this server does not
##   hold yet, whole subtrees, then [code]server/interest_ready {seq, skipped}[/code]. [code]skipped[/code]:
##   the points (by index) whose surroundings it could not read yet, or that go too fast for it to. Not
##   acknowledged, and published again;
## * the server lets go of what has been far from every point for a while (GameServer._interest_release_sweep,
##   [code]props/released[/code]) and gets it again when someone comes back.
## Until Horizon answers in that mode ([code]near[/code]), nothing changes: it sends the whole zones and the
## server keeps them. Horizon answers "zones" when its [code]server_interest[/code] is off.

## How long without any answer before the server takes Horizon for one that does not know interest (sends
## the whole zones): the gates (covered) stop waiting then.
const ANSWER_GRACE_MS := 10000
## Until Horizon answers, the points are published again this often: a publish sent before the link was up,
## or before Horizon was ready for this server, is lost.
const ASK_AGAIN_MS := 3000
## Bodies of these types still moving are points too: what they roll into must exist.
const MOVING_TYPES: Array[String] = ["vehicle"]
## Most publishes kept waiting for their acknowledgement. Horizon answers the latest within a publish or
## two; one that never answers (an older Horizon) left every publish here, each with every point, for the
## server's lifetime.
const IN_FLIGHT_MAX: int = 16

## How long Horizon has to say what stands at a point (locate). A player waits for it.
const LOCATE_TIMEOUT_S := 2.0

## The game server (server.gd), untyped: an autoload-free RefCounted must not name gameplay classes.
var agent: Node = null
## Horizon sends by interest: what is not held near a point acknowledged by interest_ready does not exist.
var active: bool = false
## Horizon answered once, whatever the mode.
var answered: bool = false
var min_move_m: float = 25.0
var min_interval_ms: int = 1000
var check_interval_ms: int = 250
var _seq: int = 0
var _next_check_ms: int = 0
var _last_publish_ms: int = -1000000
## Since when an answer is waited for: the first publish to this Horizon. -1 before any.
var _first_publish_ms: int = -1
## Body key (instance id) -> [planet uuid, Vector3 local, Vector3 velocity] as last published.
var _published: Dictionary = {}
## Horizon skipped some of the last points: publish them again, moved or not.
var _republish: bool = false
## seq -> points it carried, in the order published, until acknowledged.
var _in_flight: Dictionary = {}
## The points of the last acknowledged publish: [planet uuid, Vector3 local].
var _acked: Array = []
## request_id -> uuids of a fetch not answered yet.
var _fetches: Dictionary = {}
## request_id -> who waits for the answer of a locate (a Callable taking the object's Dictionary).
var _locates: Dictionary = {}
var _locates_asked: int = 0


func _init(server: Node = null) -> void:
	agent = server
	min_move_m = SettingsManager._server_ini_number("streaming", "interest_min_move_m", 25.0)


## Is the protocol on from this side ([streaming] interest, default on): announced in the serverinfo.
static func announced() -> bool:
	return SettingsManager._server_ini_number("streaming", "interest", 1.0) != 0.0


## Horizon just connected — another one, or the same restarted: it knows none of our points, and what the
## previous one acknowledged says nothing of what this one has read. All published again at the next tick.
func reset() -> void:
	answered = false
	_published = {}
	_acked = []
	_in_flight.clear()
	_fetches.clear()
	_next_check_ms = 0
	_last_publish_ms = -1000000
	if _first_publish_ms != -1:
		_first_publish_ms = Time.get_ticks_msec()


## Every frame: publish the points when they changed enough.
func tick() -> void:
	if agent == null or not announced():
		return
	var now: int = Time.get_ticks_msec()
	if now < _next_check_ms:
		return
	_next_check_ms = now + check_interval_ms
	var points: Dictionary = current_points()
	# Until Horizon answers once, ask again even with nothing to publish: a server that starts empty has no
	# point that could change, and without an answer it never learns Horizon is in interest mode — a joining
	# player's building was then never fetched (the player waited for it forever, 2026-12-02 minikube).
	var ask: bool = not answered and now - _last_publish_ms >= ASK_AGAIN_MS
	if not ask and (not _changed(points) or now - _last_publish_ms < min_interval_ms):
		return
	_publish(points, now)


## Where this server needs the world: key -> [planet uuid ("" in space), Vector3 planet-local (universe
## in space), Vector3 velocity]. Players, players asleep for a hand-over, and the MOVING_TYPES bodies still
## awake.
func current_points() -> Dictionary:
	var out: Dictionary = {}
	var bodies: Array = agent.players_list.values()
	for dormant_uuid in agent._dormant_players:
		bodies.append(agent._dormant_players[dormant_uuid]["node"])
	for t in MOVING_TYPES:
		for body in agent.props_list.get(t, {}).values():
			if body is RigidBody3D and not (body as RigidBody3D).freeze and not (body as RigidBody3D).sleeping:
				bodies.append(body)
	for b in bodies:
		if not is_instance_valid(b) or not (b is Node3D) or not (b as Node).is_inside_tree():
			continue
		out[(b as Object).get_instance_id()] = frame_of(b as Node3D) + [velocity_of(b as Node3D)]
	return out


## [planet uuid, planet-local position] of [param node]; ["", universe position] in open space.
func frame_of(node: Node3D) -> Array:
	var planet = agent._planet_ancestor_of(node)
	if planet == null:
		return ["", node.global_position + agent._anchor_offset(node)]
	return [str(planet.uuid), node.global_position]


## How fast [param node] goes in its world, m/s: as what carries it, the outermost (a truck parked in a ship
## goes with the ship), else by itself (on foot, god mode).
static func velocity_of(node: Node3D) -> Vector3:
	var velocity: Vector3 = (node as CharacterBody3D).velocity if node is CharacterBody3D else Vector3.ZERO
	var above: Node = node
	while above != null:
		if above is RigidBody3D:
			velocity = (above as RigidBody3D).linear_velocity
		above = above.get_parent()
	return velocity if velocity.is_finite() else Vector3.ZERO


func _changed(points: Dictionary) -> bool:
	if _republish or points.size() != _published.size():
		return true
	var limit2: float = min_move_m * min_move_m
	for k in points:
		var was: Variant = _published.get(k)
		if was == null or str(was[0]) != str(points[k][0]):
			return true
		if (was[1] as Vector3).distance_squared_to(points[k][1]) > limit2:
			return true
		# Nothing is read around who goes too fast: one that stops dead must say so, moved or not.
		if (was[2] as Vector3).distance_squared_to(points[k][2]) > limit2:
			return true
	return false


func _publish(points: Dictionary, now: int) -> void:
	_seq += 1
	_published = points
	_republish = false
	_last_publish_ms = now
	if _first_publish_ms == -1:
		_first_publish_ms = now
	var wire: Array = []
	var frames: Array = []
	for k in points:
		var p: Vector3 = points[k][1]
		var point: Dictionary = {"planet": str(points[k][0]), "x": p.x, "y": p.y, "z": p.z}
		var v: Vector3 = points[k][2]
		if v.length_squared() > 1.0:  # most stand still: nothing to say
			point.merge({"vx": v.x, "vy": v.y, "vz": v.z})
		wire.append(point)
		frames.append(points[k])
	_in_flight[_seq] = frames
	_in_flight.erase(_seq - IN_FLIGHT_MAX)  # one in, the oldest out: seqs are consecutive
	ServerNetwork.send_message({"namespace": "props", "event": "interest",
		"data": {"seq": _seq, "points": wire}}, "interest")


## server/interest_ready: Horizon sent what lies near the points of [code]seq[/code] (mode "near") but those
## of [code]skipped[/code], or it sends whole zones ("zones").
func on_ready(data: Dictionary) -> void:
	answered = true
	var mode: String = str(data.get("mode", "near"))
	if mode != "near":
		if active:
			print("[Interest] Horizon sends whole zones again")
		active = false
		_in_flight.clear()  # whole zones: no publish will be acknowledged, and they kept piling up
		return
	if not active:
		print("[Interest] Horizon sends what lies near this server's points (interest mode)")
	active = true
	var seq: int = int(data.get("seq", 0))
	if _in_flight.has(seq):
		var skipped: Dictionary = {}
		for index in data.get("skipped", []):
			skipped[int(index)] = true  # JSON brings floats
		_acked = []
		for i in (_in_flight[seq] as Array).size():
			if not skipped.has(i):
				_acked.append(_in_flight[seq][i])
		_republish = _republish or not skipped.is_empty()
	for s in _in_flight.keys():
		if int(s) <= seq:
			_in_flight.erase(s)


## May an object this server does not hold exist all the same? Not once Horizon said it sends whole zones, nor
## when it never answered within ANSWER_GRACE_MS (an older Horizon). A spawn must not replace it then
## (NetworkOrchestrator._create_event).
func may_hold_back() -> bool:
	if not announced() or active or answered:
		return announced() and active
	return _first_publish_ms == -1 or Time.get_ticks_msec() - _first_publish_ms <= ANSWER_GRACE_MS


## Has Horizon sent everything that lies near planet-local [param pos] of [param planet_uuid] ("" = space)?
## True when it sends whole zones (or never answered within ANSWER_GRACE_MS: an older Horizon). The decisions
## that create an object when they find none (a chunk's mining zone) wait for it.
func covered(planet_uuid: String, pos: Vector3) -> bool:
	if not announced() or not active:
		if answered or _first_publish_ms == -1:
			return true
		return Time.get_ticks_msec() - _first_publish_ms > ANSWER_GRACE_MS
	var reach2: float = (min_move_m * 2.0) * (min_move_m * 2.0)
	for p in _acked:
		if str(p[0]) == planet_uuid and (p[1] as Vector3).distance_squared_to(pos) <= reach2:
			return true
	return false


## The acknowledged points of [param world] ("space" or a planet uuid), in that world's coordinates: what
## the release sweep keeps things near. Points published but not acknowledged yet count too — the objects
## near them may still be on their way, and releasing what is near one would be churn.
func points_of(world: String) -> Array:
	var planet_uuid: String = "" if world == "space" else world
	var out: Array = []
	for p in _published.values():
		if str(p[0]) == planet_uuid:
			out.append(p[1])
	for p in _acked:
		if str(p[0]) == planet_uuid:
			out.append(p[1])
	return out


## Is [param pos] of [param world] ("space" or a planet uuid) within [param reach] m of one of its points
## (points_of)? [param level] brings each point down to sea level first (a cave not fitted yet, see
## GameServer._stream_level_viewer). [param cache] keeps the points per world over one sweep.
func near_point(world: String, pos: Vector3, reach: float, level: bool, cache: Dictionary) -> bool:
	if not cache.has(world):
		cache[world] = points_of(world)
	var reach2: float = reach * reach
	for v in cache[world]:
		var at: Variant = agent._stream_level_viewer(world, v) if level else v
		if at != null and (at as Vector3).distance_squared_to(pos) <= reach2:
			return true
	return false


## Ask Horizon for objects this server does not hold, wherever they are in its zones (a teleporter's
## destination): they arrive as initial_object, then server/fetch_done. No-op once Horizon said it sends whole
## zones (it holds nothing back then).
func fetch(uuids: Array) -> void:
	# Only a Horizon that said it sends whole zones holds nothing back. One that has not answered yet may
	# well be in interest mode (and an older one ignores the message).
	if not announced() or (answered and not active) or uuids.is_empty():
		return
	var request_id: String = "%d-%d" % [Time.get_ticks_usec(), _fetches.size()]
	_fetches[request_id] = uuids
	ServerNetwork.send_message({"namespace": "props", "event": "fetch",
		"data": {"request_id": request_id, "uuids": uuids}}, "fetch")
	print("[Interest] fetching %s" % [uuids])


## Is [param uuid] asked for, and not answered yet?
func fetching(uuid: String) -> bool:
	return _fetches.values().any(func(uuids: Array) -> bool: return uuids.has(uuid))


func on_fetch_done(data: Dictionary) -> void:
	var uuids = _fetches.get(str(data.get("request_id", "")))
	_fetches.erase(str(data.get("request_id", "")))
	print("[Interest] fetch done: %s object(s) for %s" % [data.get("sent", 0), uuids])


## Ask Horizon which object of [param object_type] stands within [param within] m of the vertical of
## [param local] on [param planet_uuid], in our zones or not: [param told] is called once with {object_uuid,
## object_type, world: {planet ("" = space), x, y, z}, object_data}, or {} when there is none or no answer in
## time (an older Horizon). Only told: nothing is created here. Needed whatever the mode: whole zones are
## still only ours.
func locate(object_type: String, planet_uuid: String, local: Vector3, within: float, told: Callable) -> void:
	_ask_where({"object_type": object_type, "within": within,
		"point": {"planet": planet_uuid, "x": local.x, "y": local.y, "z": local.z}}, told)


## The same for a given object, [param uuid]: whether it still exists, and in which world it is.
func locate_object(uuid: String, told: Callable) -> void:
	_ask_where({"object_uuid": uuid}, told)


func _ask_where(what: Dictionary, told: Callable) -> void:
	_locates_asked += 1
	var request_id: String = str(_locates_asked)
	_locates[request_id] = told
	what["request_id"] = request_id
	ServerNetwork.send_message({"namespace": "props", "event": "locate", "data": what}, "locate")
	var timer: SceneTreeTimer = (Engine.get_main_loop() as SceneTree).create_timer(LOCATE_TIMEOUT_S)
	timer.timeout.connect(_on_locate_late.bind(request_id))


func on_located(data: Dictionary) -> void:
	var found: Variant = data.get("object")
	_tell(str(data.get("request_id", "")), found if found is Dictionary else {})


func _on_locate_late(request_id: String) -> void:
	if _locates.has(request_id):
		push_warning("[Interest] Horizon did not say within %.0f s what stands there, or where it is" % LOCATE_TIMEOUT_S)
		_tell(request_id, {})


func _tell(request_id: String, found: Dictionary) -> void:
	var told: Variant = _locates.get(request_id)
	_locates.erase(request_id)
	if told is Callable and (told as Callable).is_valid():
		(told as Callable).call(found)


## Tell Horizon this server let go of [param uuids] (after sending their last state).
static func send_released(uuids: PackedStringArray) -> void:
	if uuids.is_empty():
		return
	ServerNetwork.send_message({"namespace": "props", "event": "released", "data": Array(uuids)}, "released")
