class_name ParkedBodies
extends Node3D

## SERVER: the collision bodies of a village's parked background trucks, where the clients draw them (ParkedPoses). Child of
## the village: they turn with its planet as its buildings do. On the vehicles' layer, made of the same hulls as a player's
## truck, so a player, a crate or another truck meets what they see. They do not move: hitting one is hitting a wall. Known
## to the NPCs' navigation as a parked truck is.

var _plan := ParkedPoses.new()
var _bodies: Array[StaticBody3D] = []
var _shapes: Array[ConvexPolygonShape3D] = []


## Give the trucks their bodies: see ParkedPoses.ask.
func hold(village_seed: int, scene_path: String, ground: CrowdGround, places: Array, routes: CrowdRoutes) -> void:
	if _plan.ask(village_seed, scene_path, ground, places, routes):
		set_physics_process(true)


func bodies() -> Array[StaticBody3D]:
	return _bodies


func _physics_process(delta: float) -> void:
	if _plan.poll(delta):
		_place()
	elif _plan.is_settled():
		set_physics_process(false)


func _place() -> void:
	while _bodies.size() > _plan.poses.size():
		NpcNavCache.clear_static_obstacle(_bodies[-1])
		_bodies.pop_back().queue_free()
	for i in _plan.poses.size():
		if i == _bodies.size():
			_bodies.append(_make(i))
		elif _bodies[i].transform.is_equal_approx(_plan.poses[i]):
			continue
		_bodies[i].transform = _plan.poses[i]
		if not _bodies[i].is_inside_tree():
			add_child(_bodies[i])
		_tell_npcs(_bodies[i])


func _make(i: int) -> StaticBody3D:
	if _shapes.is_empty():
		for hull in BackgroundTruck.data().hulls:
			var shape := ConvexPolygonShape3D.new()
			shape.points = hull
			_shapes.append(shape)
	var body := StaticBody3D.new()
	body.name = "ParkedTruck%d" % i
	body.collision_layer = 1 << (Globals.LAYER_VEHICLE - 1)
	body.collision_mask = 0
	for shape in _shapes:
		var holder := CollisionShape3D.new()
		holder.shape = shape
		body.add_child(holder)
	return body


func _tell_npcs(body: StaticBody3D) -> void:
	var box := BackgroundTruck.data().box
	var lo := box.position
	var hi := box.end
	NpcNavCache.set_static_obstacle(body, PackedVector3Array([Vector3(lo.x, 0.0, lo.z), Vector3(hi.x, 0.0, lo.z),
			Vector3(hi.x, 0.0, hi.z), Vector3(lo.x, 0.0, hi.z)]), lo.y, box.size.y, true)
	NpcNavCache.invalidate_around_all(body.global_position, Vector2(box.size.x, box.size.z).length() * 0.5 + 2.0)


func _exit_tree() -> void:
	_plan.drop()
	for body in _bodies:
		NpcNavCache.clear_static_obstacle(body)
