class_name LdAim
extends RefCounted
## CLIENT: what the level designer's beam points at, computed in the BLOCK's frame, in doubles, without
## the physics engine. Pure, for the tests.
##
## Why not a physics ray: the sandbox stands at 1.5e11 m, where Jolt's broadphase rounds to kilometres
## and a ray's hit point is float32 — useless for snapping a wall to a quarter of a metre. Here the ray and
## every volume are brought into the block's frame (a few km at most) and intersected analytically: the
## floor's plane, and each volume's box.
##
## A volume is aimed at through the boxes of its parts (exact for boxes, rooms and curved walls, a close
## box for a cylinder or a ramp): the inside of a room, the gap of an arc, are not the volume.

## How far (m) the beam reaches.
const REACH_M := 250.0
## A volume this much (m) behind the floor's hit still wins it: a flat disc lying on the floor, or a slab
## whose top is the floor's own plane, is what the beam means — the floor is everywhere else.
const FLOOR_TIE_M := 0.002


## The first thing the ray from [param origin] along [param dir] (both block-local) meets within
## [param reach]: {hit: bool, point, normal (block-local), volume (the entry's "node", or null for the
## floor), t (distance), part_transform and part_size (the part hit, for a volume)}. [param volumes] is a
## list of {node, transform (block-local), size} — one entry per part of a volume, its node the volume.
static func cast(origin: Vector3, dir: Vector3, volumes: Array, reach: float = REACH_M) -> Dictionary:
	var d: Vector3 = dir.normalized()
	var best := {"hit": false, "t": reach}
	# The floor: its top is the plane y = 0, over the block's square.
	if d.y < -1e-6:
		var t: float = -origin.y / d.y
		if t > 0.0 and t < best["t"]:
			var p: Vector3 = origin + d * t
			if absf(p.x) <= LdSandbox.HALF_SIZE_M and absf(p.z) <= LdSandbox.HALF_SIZE_M:
				best = {"hit": true, "t": t, "point": p, "normal": Vector3.UP, "volume": null}
	for entry in volumes:
		var frame: Transform3D = entry["transform"]
		var inv: Transform3D = frame.affine_inverse()
		var local_hit: Dictionary = ray_box(inv * origin, (inv.basis * d), LdShapes.local_aabb(entry["size"]))
		if local_hit.is_empty():
			continue
		var on_floor: bool = best["hit"] and best["volume"] == null
		var limit: float = float(best["t"]) + (FLOOR_TIE_M if on_floor else 0.0)
		if float(local_hit["t"]) >= limit:
			continue
		best = {
			"hit": true, "t": local_hit["t"], "point": origin + d * float(local_hit["t"]),
			"normal": (frame.basis * (local_hit["normal"] as Vector3)).normalized(), "volume": entry["node"],
			"part_transform": frame, "part_size": entry["size"],
		}
	return best


## Where the ray [param origin] + t [param dir] enters [param box] (t >= 0): {t, normal}, or {} when it
## misses. [param dir] need not be unit: t is in its units (a rigid frame keeps it at one).
static func ray_box(origin: Vector3, dir: Vector3, box: AABB) -> Dictionary:
	var t_near := -INF
	var t_far := INF
	var normal := Vector3.ZERO
	for axis in 3:
		var o: float = origin[axis]
		var v: float = dir[axis]
		var lo: float = box.position[axis]
		var hi: float = box.end[axis]
		if absf(v) < 1e-9:
			if o < lo or o > hi:
				return {}
			continue
		var t1: float = (lo - o) / v
		var t2: float = (hi - o) / v
		var n := Vector3.ZERO
		n[axis] = -1.0
		if t1 > t2:
			var swap: float = t1
			t1 = t2
			t2 = swap
			n[axis] = 1.0
		if t1 > t_near:
			t_near = t1
			normal = n
		t_far = minf(t_far, t2)
		if t_near > t_far:
			return {}
	if t_far < 0.0:
		return {}
	if t_near < 0.0:
		return {}  # the eye is inside the box: aim through it, at what lies beyond
	return {"t": t_near, "normal": normal}


## Where the ray meets the horizontal plane y = [param height] ahead of it, or null.
static func on_level(origin: Vector3, dir: Vector3, height: float) -> Variant:
	if absf(dir.y) < 1e-6:
		return null
	var t: float = (height - origin.y) / dir.y
	if t <= 0.0 or t > REACH_M * 4.0:
		return null
	return origin + dir * t


## The height (block-local y) the ray points at above [param base_centre]: where it meets the vertical
## plane through that point that faces the eye. Null when the eye looks along that plane.
static func height_at(origin: Vector3, dir: Vector3, base_centre: Vector3) -> Variant:
	var facing := Vector3(origin.x - base_centre.x, 0.0, origin.z - base_centre.z)
	if facing.length_squared() < 1e-6:
		return null
	facing = facing.normalized()
	var denom: float = dir.dot(facing)
	if absf(denom) < 1e-6:
		return null
	var t: float = (base_centre - origin).dot(facing) / denom
	if t <= 0.0:
		return null
	return (origin + dir * t).y
