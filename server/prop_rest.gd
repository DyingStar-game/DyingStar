class_name PropRest
extends RefCounted
## SERVER: how a free prop (a rock, a crate...) was when it was put to sleep, and how it comes back.
##
## At rest, it comes back asleep: on its support, its collider in the world, and nothing to simulate or replicate until
## something touches it. All of them used to come back awake at a player's approach: 370 rocks at the bottom of a mine
## trembled for 16 s, some 2 200 poses a second (prod, 2026-12-22). In motion, it comes back awake, at its speed.
##
## The state is the replicated "motion" of the prop (PropSync.server_motion), which Horizon saves with its pose: []
## at rest, [x, y, z] its linear speed (m/s) in its parent's frame while it moves. A prop saved before that field, or by
## a Horizon that does not know it, has none: it is at rest if something holds it up (see [method supported]).
##
## Jolt wakes what an awake body touches, and so a whole heap from one push. It does not wake what lay on a body that is
## taken away or cut: [method wake_neighbours] does.

## On a held body that was lying still: the physics step it was held from. Let go, it is asleep (GameServer._finish_rest).
const REST_META := "_to_rest"
## On a held body that was moving: the speed (m/s, world) it goes on at, once let go.
const HELD_SPEED_META := "_ground_hold_speed"
## Speed refresh (ms) of a prop that keeps moving: a server that stops finds it at most this old.
const REFRESH_MS := 1000
## Step (m/s) the speed is rounded to.
const SPEED_STEP := 0.1
## How far down (m) a prop's support may be: what settles stays within a few mm of it.
const SUPPORT_REACH_M := 0.05
## A body this close (m) touched the one that goes.
const TOUCH_M := 0.03

# The overlap queries' parameters and results, made once (main thread only, each read before the next query).
static var _query := PhysicsShapeQueryParameters3D.new()
static var _support_hit := _result_of(1)  # one is enough to hold a prop up
static var _touch_hits := _result_of(32)  # what a body that goes touches


## The "motion" of a body moving at [param velocity] (world) under [param parent].
static func motion_of(velocity: Vector3, parent: Node) -> Array:
	var local := velocity
	if parent is Node3D:
		local = (parent as Node3D).global_basis.orthonormalized().inverse() * velocity
	local = local.snapped(Vector3.ONE * SPEED_STEP)
	return [local.x, local.y, local.z]


## True when [param motion] says the prop was moving. An unknown one (null) does not.
static func is_moving(motion: Variant) -> bool:
	return motion is Array and (motion as Array).size() == 3


## The speed (world) [param motion] gives a body under [param parent]; none at rest or unknown.
static func velocity_from(motion: Variant, parent: Node) -> Vector3:
	if not is_moving(motion):
		return Vector3.ZERO
	var local := Vector3(float(motion[0]), float(motion[1]), float(motion[2]))
	return (parent as Node3D).global_basis.orthonormalized() * local if parent is Node3D else local


## May [param body] come back asleep? Not a prop known to be moving, nor one whose parent Horizon has yet to be told
## (its first tick says it, and an asleep body has none).
static func may_rest(body: RigidBody3D) -> bool:
	var sync := PropSync.of(body)
	return sync != null and not is_moving(sync.server_motion) \
			and sync.server_last_parent_id == PropSpawn.parent_frame_uuid(body)


## Is something right under [param body]: ground, floor, another prop? In open space nothing falls: always true.
static func supported(body: RigidBody3D) -> bool:
	var planet: Node = body.get_parent()
	while planet != null and not (planet is Planet):
		planet = planet.get_parent()
	if planet == null:
		return true
	var up := (body.global_position - (planet as Node3D).global_position).normalized()
	for part: Array in _parts(body):
		var at: Transform3D = part[1]
		at.origin -= up * SUPPORT_REACH_M
		if _touching(body.get_world_3d(), part[0], at, 0.0, body.collision_mask, [body.get_rid()], _support_hit) > 0:
			return true
	return false


## [param body] was on its way to sleep: it comes back awake instead, at [param speed] (world). False when it was not.
static func move_on(body: RigidBody3D, speed: Vector3) -> bool:
	if not body.has_meta(REST_META):
		return false
	body.remove_meta(REST_META)
	body.set_meta(HELD_SPEED_META, speed)
	return true


## Wake what touches [param body], which is about to leave or to change shape. Done once the current calls are over:
## the physics space cannot be asked from a physics callback, where some props are freed.
static func wake_neighbours(body: RigidBody3D) -> void:
	if not body.is_inside_tree():
		return
	var parts := _parts(body)
	if not parts.is_empty():
		_wake_touching.call_deferred(body.get_world_3d(), parts, body.collision_mask, body.get_rid())


static func _wake_touching(world: World3D, parts: Array, mask: int, own: RID) -> void:
	for part: Array in parts:
		for i in _touching(world, part[0], part[1], TOUCH_M, mask, [own], _touch_hits):
			var other := _touch_hits.get_collider(i) as RigidBody3D
			if other == null:
				continue
			if not move_on(other, Vector3.ZERO) and not other.freeze:
				other.sleeping = false


## [shape, world transform] of each collider of [param body] that is in the physics world.
static func _parts(body: RigidBody3D) -> Array:
	var out := []
	for child in body.get_children():
		var node := child as CollisionShape3D
		if node != null and node.shape != null and not node.disabled:
			out.append([node.shape, node.global_transform])
	return out


## How many bodies [param shape] at [param at] overlaps, written into [param hits] (its size is the limit).
static func _touching(world: World3D, shape: Shape3D, at: Transform3D, margin: float, mask: int, exclude: Array[RID],
		hits: PhysicsIntersectShapeResult3D) -> int:
	var space := world.direct_space_state if world != null else null
	if space == null:
		return 0
	_query.shape = shape
	_query.transform = at
	_query.margin = margin
	_query.collision_mask = mask
	_query.exclude = exclude
	return hits.get_intersection_count() if space.intersect_shape_into(_query, hits) else 0


static func _result_of(limit: int) -> PhysicsIntersectShapeResult3D:
	var hits := PhysicsIntersectShapeResult3D.new()
	hits.max_intersections = limit
	return hits
