@tool  # editor tools cast with it too (SceneScatter): without @tool it would be a placeholder there
class_name ReusableRay
extends RefCounted
## A ray query whose parameters and result are made once and reused (Godot 4.8's intersect_ray_into).
## The allocating intersect_ray() built a Dictionary per call, and PhysicsRayQueryParameters3D.create()
## per call costs more than the Dictionary it saves (test/perf/eye_sweep_bench.gd, 2026-12-11: a missed
## ray 0.25 us with intersect_ray, 0.16 us into a reused result, 0.58 us with new parameters each time).
##
## One per script, in a static var, so another script's ray never overwrites it; main thread only (the
## physics step and the code it calls). [member hit] holds the LAST cast that hit: a miss returns false
## and leaves it as it was, so read it only after cast() returned true, and copy what you keep before
## casting again.
##
##   static var _ray := ReusableRay.new()
##   if _ray.cast(space, from, to, Globals.MASK_OBSTACLE, [body.get_rid()]):
##       var where: Vector3 = _ray.hit.position

## The reused query: set anything cast() does not (collide_with_areas, hit_from_inside...) once on it.
var query := PhysicsRayQueryParameters3D.new()
## What the last cast that hit found: position, normal, collider, collider_id, collider_rid,
## collider_shape, collider_face_index.
var hit := PhysicsIntersectRayResult3D.new()


## Cast from [param from] to [param to] against [param mask], ignoring the RIDs in [param exclude].
## True when something was hit, and [member hit] then describes it.
func cast(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int = 0xFFFFFFFF,
		exclude: Array = []) -> bool:
	query.from = from
	query.to = to
	query.collision_mask = mask
	query.exclude = exclude
	return space.intersect_ray_into(query, hit)
