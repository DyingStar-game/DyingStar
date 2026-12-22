class_name ClientColliderRange
extends RefCounted
## CLIENT: keeps the static bodies of far scenery out of the physics space, and puts them back as the
## camera comes near. The bridge decks and the village fences of a planet.
##
## A client simulates nothing: the server moves every body, its own player's included. Its colliders
## are there only for a few queries made around the player: the footstep and dust probes, the eye kept
## out of walls, the weather's shelter and masks (160 m), the carry marker. A deck 3 km away is never
## asked about, yet every query paid for it: at 8e10 m from the origin the Jolt broadphase is float32,
## its boxes are kilometres wide, and every body in the space is a candidate to reject. Bridges are
## kept for every chunk that owns their span, down to LOD 3; a city's fences are a thousand boxes.
##
## Out of the space the body stays in the tree, drawn as before; only the physics forgets it, the way
## PropDormancy rests far props. Each tracked body comes with its box, in the frame the camera is given
## in (PlanetTerrain: the planet's local frame).

## A body comes back into the space when the camera is this close to its box (m). Wide enough for the
## widest query made around the player: the weather masks' 160 m sphere.
const IN_M: float = 250.0
## ...and leaves it past this distance (m): the gap keeps a body at the edge from flipping each pass.
const OUT_M: float = 300.0
## How often (ms) the distances are looked at again. A body 250 m away needs seconds to come within
## reach of any query, even at a truck's speed.
const INTERVAL_MS: int = 500
## A move in or out of the space slower than this (ms) is printed: it should cost microseconds, and a
## stall met near a bridge has to be able to clear it, or name it, without the perf heartbeat on.
const SLOW_MOVE_MS: float = 5.0

var _boxes: Dictionary = {}  # CollisionObject3D -> AABB, in the camera's frame
var _out: Dictionary = {}    # CollisionObject3D -> true while out of the space
var _next_ms: int = 0


## Look after [param body], whose collision lies within [param box] (the camera's frame), and put it
## where it belongs now. [param cam]: the camera, or Vector3.ZERO when unknown (then it stays in).
func track(body: CollisionObject3D, box: AABB, cam: Vector3) -> void:
	if body == null:
		return
	_boxes[body] = box
	_apply(body, box, cam)


## The camera is at [param cam]: bodies come in or go out, every INTERVAL_MS at most.
func update(cam: Vector3) -> void:
	var now := Time.get_ticks_msec()
	if now < _next_ms:
		return
	_next_ms = now + INTERVAL_MS
	for body: Variant in _boxes.keys():
		if not is_instance_valid(body):
			_boxes.erase(body)
			_out.erase(body)
			continue
		_apply(body as CollisionObject3D, _boxes[body], cam)


## How many bodies are looked after, and how many of them are out of the space now.
func tracked_count() -> int:
	return _boxes.size()


func out_count() -> int:
	return _out.size()


func is_out(body: CollisionObject3D) -> bool:
	return _out.has(body)


## Distance (m) from [param p] to the nearest point of [param box]; 0 inside it.
static func distance_to_box(p: Vector3, box: AABB) -> float:
	return p.distance_to(p.clamp(box.position, box.end))


func _apply(body: CollisionObject3D, box: AABB, cam: Vector3) -> void:
	if not body.is_inside_tree():
		return
	var dist := 0.0 if cam == Vector3.ZERO else distance_to_box(cam, box)
	var t0 := Time.get_ticks_usec()
	if not _out.has(body):
		if dist <= OUT_M:
			return
		_set_space(body, RID())
		_out[body] = true
	elif dist < IN_M:
		_set_space(body, body.get_world_3d().space)
		_out.erase(body)
	else:
		return
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	if ms > SLOW_MOVE_MS:
		print("[FarColliders] %s %s the physics space in %.1f ms (%.0f m from the camera)"
				% [body.name, "out of" if _out.has(body) else "back into", ms, dist])


static func _set_space(body: CollisionObject3D, space: RID) -> void:
	if body is PhysicsBody3D:
		PhysicsServer3D.body_set_space(body.get_rid(), space)
	else:
		PhysicsServer3D.area_set_space(body.get_rid(), space)
