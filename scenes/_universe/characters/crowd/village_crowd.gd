class_name VillageCrowd
extends Node3D

## CLIENT: a village's background crowd. Asks the plan where everyone is (CrowdScene, a few times a second) and hands it to
## who draws them: real people close by (CrowdNear), real bodies further (CrowdFar), capsules for those whose body is not
## baked yet (CrowdCapsules). Each citizen is [CrowdPlan] of (seed, number, hour, places);
## the seed and the size are the village's replicated `crowd_seed` and `crowd_size` (the server states them, see
## CrowdSnapshot), so every client draws the same people and the server can place a body where one stands.
##
## Child of the village (poi_villages.gd): the places are local to it.

## How many times a second the citizens are moved. Higher = smoother and dearer.
@export var update_hz: float = 4.0
## How many times a second the far bodies (CrowdFar) are slid between two looks of the plan: they are moved by the CPU.
@export var far_hz: float = 15.0
## Every this many seconds the cost of the crowd is printed (drawn, update time); 0 = never.
@export var log_every_s: float = 5.0

var _snapshot: CrowdSnapshot = null
var _places: Array = []
var _routes: CrowdRoutes = null
var _capsules := CrowdCapsules.new()
var _since_update := 0.0
var _since_log := 0.0
var _last_cost_us := 0
var _last_said: String = ""
var _reach_m: float = 1000.0
## Where the citizens were at the last look: their headings come from it.
var _last: PackedVector3Array = PackedVector3Array()
## The citizens lent to a talking NPC (PoiVillages.crowd_held): not drawn.
var _held := PackedInt32Array()
var _hidden_now := PackedByteArray()
var _yaw := PackedFloat32Array()
var _far := CrowdFar.new()
var _near := CrowdNear.new()
var _since_far := 0.0
var _since_look_s := 1.0
var _far_cost_us := 0


func _ready() -> void:
	_capsules.name = "Citizens"
	add_child(_capsules)
	_far.name = "Far"
	add_child(_far)
	_near.name = "Near"
	add_child(_near)


## Draw [param snapshot] over [param places] of the village [param village_name] whose radius is [param radius_m]; a
## size that did not change moves nothing but the citizens. What it is made of is said once, and again when it changes.
func show_crowd(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes = null, village_name: String = "",
		radius_m: float = 0.0) -> void:
	_snapshot = snapshot
	var village := get_parent()
	if village != null and village.has_method(&"crowd_day_length_s"):
		_snapshot.day_s = float(village.call(&"crowd_day_length_s"))
	_places = places
	_routes = routes
	var budget := snapshot.drawn()
	var count := budget if not places.is_empty() else 0
	var reach := radius_m if radius_m > 0.0 else 1000.0
	_reach_m = reach
	_capsules.setup(count, reach)
	_far.configure(snapshot.village_seed(), count, reach)
	_say(village_name, snapshot, budget, count)
	_update()


func _say(village_name: String, snapshot: CrowdSnapshot, budget: int, count: int) -> void:
	var kinds := { "home": 0, "work": 0, "leisure": 0 }
	for place: Dictionary in _places:
		kinds[place["kind"]] += 1
	var streets := _routes.node_count() if _routes != null else 0
	var line := "[VillageCrowd] %s: crowd %d, budget %d, %d drawn, places %s, %d street nodes" % [
			village_name, snapshot.size, budget, count, kinds, streets]
	if line == _last_said:
		return
	_last_said = line
	if _places.is_empty():
		push_warning(line + " -- NO PLACE: nobody is drawn (the village's layout was not read or lists none)")
	else:
		print(line)


## The citizens lent to a talking NPC: they are not drawn while it is them (CrowdBorrows).
func set_held(held: PackedInt32Array) -> void:
	_held = held
	if _snapshot != null:
		_update()


## The citizen a player looks at (a ray in the world's frame), or -1: citizens have no collision on the client, so they are
## picked by the plan's positions (CrowdPick).
func pick(world_from: Vector3, world_dir: Vector3, max_m: float) -> int:
	if _last.is_empty():
		return -1
	return CrowdPick.along(to_local(world_from), (global_basis.inverse() * world_dir).normalized(), max_m, _last, _hidden_now)


## How many citizens are drawn now.
func drawn() -> int:
	return _capsules.count()


func _process(delta: float) -> void:
	if _snapshot == null or drawn() == 0:
		return
	_since_update += delta
	_since_look_s += delta
	_far.poll_bakes()
	_near.glide(delta)
	_since_far += delta
	if _since_far >= 1.0 / maxf(far_hz, 1.0):
		_since_far = 0.0
		var started := Time.get_ticks_usec()
		_far.place(clampf(_since_update * maxf(update_hz, 0.1), 0.0, 1.0))
		_far_cost_us = Time.get_ticks_usec() - started
	if _since_update >= 1.0 / maxf(update_hz, 0.1):
		_since_update = 0.0
		_update()
	_capsules.slide(clampf(_since_update * maxf(update_hz, 0.1), 0.0, 1.0))
	if log_every_s > 0.0:
		_since_log += delta
		if _since_log >= log_every_s:
			_since_log = 0.0
			print("[VillageCrowd] %s: %d drawn of %d, moved in %d us, far %d us (%d/%d looks baked), %d puppets (%d shown)" % [
					get_parent().name, drawn(), _snapshot.size, _last_cost_us, _far_cost_us, _far.ready_count(),
					CrowdLooks.VARIANTS, _near.active_count(), _near.shown_count()])


## The hour of the village's day (0..24) at the shared reference time.
func hour_now() -> float:
	return CrowdPlan.hour_at(Globals.reference_time(), _snapshot.day_s if _snapshot != null else CrowdPlan.DAY_LENGTH_S)


## The positions, in this village's frame, of the players (and characters) close enough to be walked into.
func _players_near() -> Array:
	var out: Array = []
	var reach := _reach_m + 30.0
	for node: Node in get_tree().get_nodes_in_group("player"):
		var body := node as Node3D
		if body == null:
			continue
		var local := to_local(body.global_position)
		if local.length() <= reach:
			out.append(local)
	return out


## The real bodies: heading and speed of each citizen, the puppets of the nearest, the far copies of the others.
func _tiers(before: PackedVector3Array, pos: PackedVector3Array, hidden: PackedByteArray, dir: PackedVector3Array) -> void:
	var n := pos.size()
	var dt := maxf(_since_look_s, 0.05)
	_since_look_s = 0.0
	if _yaw.size() != n:
		_yaw.resize(n)
		_yaw.fill(0.0)
	var speed := PackedFloat32Array()
	speed.resize(n)
	for c in n:
		# The heading is the scene's (CrowdScene: one rule for client and server); the pace, what was walked since.
		if c < dir.size() and dir[c] != Vector3.ZERO:
			_yaw[c] = atan2(-dir[c].x, -dir[c].z)
		if c < before.size():
			var length := Vector2(pos[c].x - before[c].x, pos[c].z - before[c].z).length()
			if length < CrowdScene.JUMP_M:
				speed[c] = length / dt
	var camera := get_viewport().get_camera_3d()
	var viewer := to_local(camera.global_position) if camera != null else Vector3(1e9, 0.0, 1e9)
	_near.update(_snapshot.village_seed(), viewer, pos, hidden, speed, _yaw, _far.variant_of, _far.height_of)
	_far.retarget(before if before.size() == n else pos, pos, hidden, _near.covered(), _yaw)
	_since_far = 1.0  # place at once


func _update() -> void:
	var started := Time.get_ticks_usec()
	var scene := CrowdScene.positions(_snapshot, _places, _routes, hour_now(), _players_near(), _last, _held)
	var before: PackedVector3Array = _last
	_last = scene["pos"]
	_hidden_now = scene["hidden"]
	_tiers(before, scene["pos"], scene["hidden"], scene["dir"])
	_capsules.draw(before, scene["pos"], scene["hidden"], scene["activity"],
			func(citizen: int) -> bool: return _far.is_ready(_far.variant_of(citizen)))
	_last_cost_us = Time.get_ticks_usec() - started
