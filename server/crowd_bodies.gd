class_name CrowdBodies
extends RefCounted

## SERVER: the collision bodies of the background crowd. A player is blocked by what the server's physics holds, so
## the citizens the clients draw must exist here: the same ones, where the clients draw them. Not all of them: a body
## per citizen of a village of tens of thousands would be a physics world of its own, and nobody is near most. Only
## those within [constant REACH_M] of a player have one, taken from a small pool and moved to where [CrowdPlan] puts
## the citizen now (the same plan, the same streets, the same hour as the clients: nothing is sent).
##
## The bodies are kinematic, on the players' layer (Globals.LAYER_PLAYER), and scan nothing: they push a player, the
## player does not push them. They are made with the physics server directly, no node.

## A citizen within this of a player (m) has a body.
const REACH_M := 12.0
## The most bodies a village holds at once.
const POOL_MAX := 96
## And this many more for each player past the first, up to POOL_LIMIT.
const POOL_A_PLAYER := 24
const POOL_LIMIT := 320
## The whole village is looked at once in this many beats; in between, only the citizens this near (m) to a player then: at
## a walk, nobody else can come within REACH_M meanwhile.
const FULL_BEATS := 5
const WATCH_M := 18.0
const BODY_RADIUS_M := 0.25
const BODY_HEIGHT_M := 1.7

var _shape: RID = RID()
var _bodies: Dictionary = {}  # citizen -> RID
var _last: Dictionary = {}  # citizen -> the world position it had
var _spare: Array[RID] = []
## The citizens' positions at the last beat (their headings come from it).
var _last_scene: PackedVector3Array = PackedVector3Array()
## The positions being worked out (step_ahead), and the seconds since bodies were last moved.
var _task := -1
var _result: Array = []
var _since_applied := 0.0
## The citizens to look at until the next look at everyone, and the beats left until then.
var _watched := PackedInt32Array()
var _beats_left := 0


## Pure: the citizens that need a body and where (world), among those of [param scene] (CrowdScene.positions: where the
## drawn citizens are, in the village's frame, asleep and indoors ones left out): `{ citizen: Vector3 }`. [param players]
## are world positions, [param xform] the village's transform. More than the pool holds: the closest to a player.
## [param among]: look at these citizens only (null: all).
static func wanted(scene: Dictionary, xform: Transform3D, players: Array, reach: float = REACH_M, among: Variant = null) -> Dictionary:
	var out: Dictionary = {}
	if players.is_empty():
		return out
	var reach2 := reach * reach
	var lift := Vector3(0.0, BODY_HEIGHT_M * 0.5, 0.0)
	var near: Array = []  # [squared distance to the closest player, citizen, where]
	var pos: PackedVector3Array = scene["pos"]
	var hidden: PackedByteArray = scene["hidden"]
	var by := CrowdScene.by_cell(players, reach)
	for citizen: int in (among if among != null else pos.size()):
		if hidden[citizen] != 0:
			continue  # asleep in their room (a player's too, maybe) or inside at work: nobody to bump into
		var world: Vector3 = xform * (pos[citizen] + lift)
		var d2 := INF
		for p: Vector3 in by.get(Vector2i(floori(world.x / reach), floori(world.z / reach)), []):
			d2 = minf(d2, world.distance_squared_to(p))
		if d2 <= reach2:
			near.append([d2, citizen, world])
	var pool := mini(POOL_MAX + POOL_A_PLAYER * (players.size() - 1), POOL_LIMIT)
	if near.size() > pool:
		near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
		near.resize(pool)
	for entry: Array in near:
		out[entry[1]] = entry[2]
	return out


## One beat: where the drawn citizens are now (they step aside for the [param players], and from each other), and a body
## for those near a player.
func step(space: RID, snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, xform: Transform3D, hour: float,
		players: Array, dt: float, held: PackedInt32Array = PackedInt32Array(), cars: Array = []) -> void:
	var inverse := xform.affine_inverse()
	var locals: Array = players.map(func(p: Vector3) -> Vector3: return inverse * p)
	var scene := CrowdScene.positions(snapshot, places, routes, hour, locals, _last_scene, held, locals, CrowdScene.APART_M, cars)
	_last_scene = scene["pos"]
	apply(space, wanted(scene, xform, players), dt)


## [method step] with the citizens' positions worked out on a worker: each beat applies what the one before asked for. The
## bodies are a beat late, as the drawn citizens are (the clients slide them to the last look).
func step_ahead(space: RID, snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, xform: Transform3D, hour: float,
		players: Array, dt: float, held: PackedInt32Array = PackedInt32Array(), cars: Array = []) -> void:
	CrowdSeparation.warm()
	_since_applied += dt
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return  # a big crowd on a busy machine: at the next beat
		PerfTasks.wait(_task, "crowd_bodies")
		_task = -1
		if not _result.is_empty():
			_last_scene = _result[0]["pos"]
			_watched = _result[1]
			var world: Dictionary = {}  # the village has moved since (its planet turns): placed where it is now
			for citizen: int in _result[2]:
				if not held.has(citizen):  # lent since: a parleur stands there now
					world[citizen] = xform * (_result[2][citizen] as Vector3)
			apply(space, world, _since_applied)
			_since_applied = 0.0
	var inverse := xform.affine_inverse()
	var locals: Array = players.map(func(p: Vector3) -> Vector3: return inverse * p)
	var last := _last_scene
	var lent := held.duplicate()
	var result: Array = []
	_result = result
	var watched := _watched
	var whole := _beats_left <= 0 or last.size() != snapshot.drawn()
	_beats_left = FULL_BEATS - 1 if whole else _beats_left - 1
	_task = PerfTasks.add_task("crowd:bodies", func() -> void:
		if whole:
			var scene := CrowdScene.positions(snapshot, places, routes, hour, locals, last, lent, locals, WATCH_M, cars)
			result.append(scene)
			result.append(watch(scene["pos"], locals))
		else:
			result.append(CrowdScene.positions_of(watched, snapshot, places, routes, hour, locals, last, lent, cars))
			result.append(watched)
		result.append(wanted(result[0], Transform3D.IDENTITY, locals, REACH_M, result[1])), false, "CrowdBodies")


## The citizens within WATCH_M of a player, indoors or not. Pure.
static func watch(pos: PackedVector3Array, players_local: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	var by := CrowdScene.by_cell(players_local, WATCH_M)
	for citizen in pos.size():
		for p: Vector3 in by.get(Vector2i(floori(pos[citizen].x / WATCH_M), floori(pos[citizen].z / WATCH_M)), []):
			if pos[citizen].distance_squared_to(p) <= WATCH_M * WATCH_M:
				out.append(citizen)
				break
	return out


## Gives the citizens of [param wanted] their bodies in [param space] (moved to where they are, with the speed that gets
## them there so a player is pushed rather than jolted), and takes the others' away. [param dt]: seconds since the last call.
func apply(space: RID, wanted_now: Dictionary, dt: float) -> void:
	drop(PackedInt32Array(_bodies.keys().filter(func(c: int) -> bool: return not wanted_now.has(c))))
	for citizen: int in wanted_now:
		var rid: RID = _bodies[citizen] if _bodies.has(citizen) else _take(space)
		_bodies[citizen] = rid
		var at: Vector3 = wanted_now[citizen]
		var velocity := ((at - (_last[citizen] as Vector3)) / dt) if _last.has(citizen) and dt > 0.0 else Vector3.ZERO
		_last[citizen] = at
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, at))
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, velocity)


## Take the bodies of [param citizens] away now: a parleur is put where they stand, and would be pushed.
func drop(citizens: PackedInt32Array) -> void:
	for citizen in citizens:
		if _bodies.has(citizen):
			PhysicsServer3D.body_set_collision_layer(_bodies[citizen], 0)
			_spare.append(_bodies[citizen])
			_bodies.erase(citizen)
			_last.erase(citizen)


## Whether the positions of a beat are being worked out: what they are made from must not change.
func is_busy() -> bool:
	return _task >= 0 and not WorkerThreadPool.is_task_completed(_task)


## How many bodies are in play (for the log and the tests).
func in_play() -> int:
	return _bodies.size()


## Gives every body back to the physics server.
func release() -> void:
	if _task >= 0:
		PerfTasks.wait(_task, "crowd_bodies")
		_task = -1
	_result = []
	for rid: RID in _bodies.values():
		PhysicsServer3D.free_rid(rid)
	for rid: RID in _spare:
		PhysicsServer3D.free_rid(rid)
	if _shape.is_valid():
		PhysicsServer3D.free_rid(_shape)
	_bodies.clear()
	_spare.clear()
	_last.clear()
	_shape = RID()


func _take(space: RID) -> RID:
	var rid: RID
	if _spare.is_empty():
		rid = _make(space)
	else:
		rid = _spare.pop_back()
	PhysicsServer3D.body_set_collision_layer(rid, 1 << (Globals.LAYER_PLAYER - 1))
	return rid


func _make(space: RID) -> RID:
	if not _shape.is_valid():
		_shape = PhysicsServer3D.capsule_shape_create()
		PhysicsServer3D.shape_set_data(_shape, { "radius": BODY_RADIUS_M, "height": BODY_HEIGHT_M })
	var rid := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(rid, PhysicsServer3D.BODY_MODE_KINEMATIC)
	PhysicsServer3D.body_set_space(rid, space)
	PhysicsServer3D.body_add_shape(rid, _shape)
	PhysicsServer3D.body_set_collision_mask(rid, 0)
	return rid
