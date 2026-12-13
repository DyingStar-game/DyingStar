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
const BODY_RADIUS_M := 0.25
const BODY_HEIGHT_M := 1.7

var _shape: RID = RID()
var _bodies: Dictionary = {}  # citizen -> RID
var _last: Dictionary = {}  # citizen -> the world position it had
var _spare: Array[RID] = []
## The citizens' positions at the last beat (their headings come from it).
var _last_scene: PackedVector3Array = PackedVector3Array()


## Pure: the citizens that need a body and where (world), among those of [param scene] (CrowdScene.positions: where the
## drawn citizens are, in the village's frame, asleep and indoors ones left out): `{ citizen: Vector3 }`. [param players]
## are world positions, [param xform] the village's transform.
static func wanted(scene: Dictionary, xform: Transform3D, players: Array, reach: float = REACH_M) -> Dictionary:
	var out: Dictionary = {}
	if players.is_empty():
		return out
	var reach2 := reach * reach
	var lift := Vector3(0.0, BODY_HEIGHT_M * 0.5, 0.0)
	var pos: PackedVector3Array = scene["pos"]
	var hidden: PackedByteArray = scene["hidden"]
	for citizen in pos.size():
		if hidden[citizen] != 0:
			continue  # asleep in their room (a player's too, maybe) or inside at work: nobody to bump into
		var world: Vector3 = xform * (pos[citizen] + lift)
		for p: Vector3 in players:
			if world.distance_squared_to(p) <= reach2:
				out[citizen] = world
				break
		if out.size() >= POOL_MAX:
			break
	return out


## One beat: where the drawn citizens are now (they step aside for the [param players], and from each other), and a body
## for those near a player.
func step(space: RID, snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, xform: Transform3D, hour: float,
		players: Array, dt: float, held: PackedInt32Array = PackedInt32Array()) -> void:
	var inverse := xform.affine_inverse()
	var locals: Array = players.map(func(p: Vector3) -> Vector3: return inverse * p)
	var scene := CrowdScene.positions(snapshot, places, routes, hour, locals, _last_scene, held)
	_last_scene = scene["pos"]
	apply(space, wanted(scene, xform, players), dt)


## Gives the citizens of [param wanted] their bodies in [param space] (moved to where they are, with the speed that gets
## them there so a player is pushed rather than jolted), and takes the others' away. [param dt]: seconds since the last call.
func apply(space: RID, wanted_now: Dictionary, dt: float) -> void:
	for citizen: int in _bodies.keys():
		if not wanted_now.has(citizen):
			var rid: RID = _bodies[citizen]
			PhysicsServer3D.body_set_collision_layer(rid, 0)
			_spare.append(rid)
			_bodies.erase(citizen)
			_last.erase(citizen)
	for citizen: int in wanted_now:
		var rid: RID = _bodies[citizen] if _bodies.has(citizen) else _take(space)
		_bodies[citizen] = rid
		var at: Vector3 = wanted_now[citizen]
		var velocity := ((at - (_last[citizen] as Vector3)) / dt) if _last.has(citizen) and dt > 0.0 else Vector3.ZERO
		_last[citizen] = at
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, at))
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, velocity)


## How many bodies are in play (for the log and the tests).
func in_play() -> int:
	return _bodies.size()


## Gives every body back to the physics server.
func release() -> void:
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
