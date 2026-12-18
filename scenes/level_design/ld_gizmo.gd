class_name LdGizmo
extends RefCounted
## CLIENT: the handles over the selection, as in Godot's editor — three arrows to slide it along an axis,
## a cube at each end of each axis to push or pull that face, three rings to turn it about an axis. Pure
## (the geometry, the picking, the drag's arithmetic) for the tests; LdTool holds the drag and draws.
##
## Everything is block-local, like the rest of the tool. For one volume the handles follow its own axes;
## for several, the block's. Their size follows the distance, so they stay the same on screen.
##
## A handle is {kind (Kind), axis (0..2), sign (+1 / -1: which end, for a face)}.

enum Kind { MOVE, SCALE, ROTATE }

## X red, Y green, Z blue — Godot's colours, so a level designer reads them at once.
const AXIS_COLOURS: Array[Color] = [Color(0.96, 0.3, 0.33), Color(0.53, 0.86, 0.25), Color(0.25, 0.55, 1.0)]
const HOVER_COLOUR := Color(1.0, 0.86, 0.3)
## The handles' length per metre of distance from the eye, and their bounds (m).
const SCREEN_RATIO := 0.14
const MIN_SIZE_M := 0.2
const MAX_SIZE_M := 40.0
## Where along an axis (in handle lengths) each part sits.
const SHAFT_FROM := 0.18
const TIP_FROM := 0.82
const FACE_AT := 1.18
const RING_RADIUS := 0.72
## How thick the handles are drawn, and how near (in handle lengths) the beam must pass to take one.
const THICKNESS := 0.022
const PICK := 0.07
const FACE_HALF := 0.06
## A ring's steps (deg): plain, and held Shift for the fine one.
const TURN_STEP_DEG := 15.0
const FINE_TURN_STEP_DEG := 1.0


## The handles' length for an eye at [param eye] looking at [param pivot].
static func size_for(eye: Vector3, pivot: Vector3) -> float:
	return clampf(eye.distance_to(pivot) * SCREEN_RATIO, MIN_SIZE_M, MAX_SIZE_M)


## The handle the ray from [param origin] along [param dir] takes, nearest first, or {}: {kind, axis, sign,
## t}. The handles stand at [param pivot] along [param frame]'s axes, [param s] long; the faces' cubes only
## when [param can_scale].
static func pick(origin: Vector3, dir: Vector3, pivot: Vector3, frame: Basis, s: float, can_scale: bool) -> Dictionary:
	var d: Vector3 = dir.normalized()
	var best := {}
	var best_t: float = INF
	for i in 3:
		var ax: Vector3 = frame[i].normalized()
		var seg: Dictionary = ray_segment(origin, d, pivot + ax * s * SHAFT_FROM, pivot + ax * s)
		if not seg.is_empty() and float(seg["dist"]) <= s * PICK and float(seg["t"]) < best_t:
			best_t = seg["t"]
			best = {"kind": Kind.MOVE, "axis": i, "sign": 1, "t": best_t}
		if can_scale:
			for sign in [1, -1]:
				var centre: Vector3 = pivot + ax * s * FACE_AT * sign
				var inv := Transform3D(frame.orthonormalized(), centre).affine_inverse()
				var hit: Dictionary = LdAim.ray_box(inv * origin, inv.basis * d, LdShapes.local_aabb(Vector3.ONE * s * FACE_HALF * 2.4))
				if not hit.is_empty() and float(hit["t"]) < best_t:
					best_t = hit["t"]
					best = {"kind": Kind.SCALE, "axis": i, "sign": sign, "t": best_t}
		var denom: float = d.dot(ax)
		if absf(denom) > 1e-5:
			var t: float = (pivot - origin).dot(ax) / denom
			if t > 0.0 and t < best_t:
				var r: float = (origin + d * t).distance_to(pivot)
				if absf(r - s * RING_RADIUS) <= s * PICK:
					best_t = t
					best = {"kind": Kind.ROTATE, "axis": i, "sign": 1, "t": best_t}
	return best


## How close the ray (unit [param dir]) passes to the segment [param a]..[param b]: {dist, t (along the
## ray)}, or {} when the closest point is behind the eye.
static func ray_segment(origin: Vector3, dir: Vector3, a: Vector3, b: Vector3) -> Dictionary:
	var u: Vector3 = b - a
	var w: Vector3 = origin - a
	var uu: float = u.dot(u)
	var ud: float = u.dot(dir)
	var denom: float = uu - ud * ud
	var k: float = 0.0
	if denom > 1e-9:
		k = clampf((u.dot(w) - ud * dir.dot(w)) / denom, 0.0, 1.0)
	var on_seg: Vector3 = a + u * k
	var t: float = (on_seg - origin).dot(dir)
	if t <= 0.0:
		return {}
	return {"dist": (origin + dir * t).distance_to(on_seg), "t": t}


## Where along the line through [param pivot] of unit direction [param ax] the ray comes closest: the
## signed distance from the pivot, or null when the ray runs along the line.
static func line_param(origin: Vector3, dir: Vector3, pivot: Vector3, ax: Vector3) -> Variant:
	var d: Vector3 = dir.normalized()
	var w: Vector3 = pivot - origin
	var ad: float = ax.dot(d)
	var denom: float = 1.0 - ad * ad
	if denom < 1e-6:
		return null
	return (ad * d.dot(w) - ax.dot(w)) / denom


## Where the ray meets the ring's plane (through [param pivot], normal [param ax]), as a direction from
## the pivot in that plane, or null when the eye looks along the plane or away from it.
static func ring_point(origin: Vector3, dir: Vector3, pivot: Vector3, ax: Vector3) -> Variant:
	var d: Vector3 = dir.normalized()
	var denom: float = d.dot(ax)
	if absf(denom) < 1e-5:
		return null
	var t: float = (pivot - origin).dot(ax) / denom
	if t <= 0.0:
		return null
	var v: Vector3 = origin + d * t - pivot
	return v if v.length_squared() > 1e-8 else null


## The signed angle (rad) about [param ax] from [param from] to [param to] (both in its plane).
static func turn_between(from: Vector3, to: Vector3, ax: Vector3) -> float:
	return atan2(from.cross(to).dot(ax), from.dot(to))


## A drag's step on an axis: [param travel] m on the grid of [param grid].
static func snap_travel(travel: float, grid: float) -> float:
	return snappedf(travel, grid)


## A ring's turn [param angle] (rad) on its step, fine when [param fine].
static func snap_turn(angle: float, fine: bool) -> float:
	var step: float = deg_to_rad(FINE_TURN_STEP_DEG if fine else TURN_STEP_DEG)
	return snappedf(angle, step)


## A face pushed by [param travel] m (out positive) on [param axis] of a volume of [param size] turned by
## [param frame]: {size, shift (block-local, of its centre)}, the opposite face staying put; a cylinder
## stays round. Within LdShapes' bounds.
static func pushed_face(size: Vector3, frame: Basis, axis: int, sign: int, travel: float, round_shape: bool) -> Dictionary:
	var grown: Vector3 = size
	var side: float = clampf(size[axis] + travel, LdShapes.MIN_SIDE_M, LdShapes.MAX_SIDE_M)
	var moved: float = side - size[axis]
	grown[axis] = side
	if round_shape and axis != 1:
		grown.x = side
		grown.z = side
	return {"size": grown, "shift": frame.orthonormalized()[axis] * (moved * 0.5 * sign)}


# ── Drawing ──────────────────────────────────────────────────────────────────────────────────────

## Draw the handles into [param mesh] (triangles, coloured by vertex): [param hovered] lit.
static func draw(mesh: ImmediateMesh, material: Material, pivot: Vector3, frame: Basis, s: float, can_scale: bool,
		hovered: Dictionary) -> void:
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, material)
	var w: float = s * THICKNESS
	for i in 3:
		var ax: Vector3 = frame[i].normalized()
		var colour: Color = _colour(i, Kind.MOVE, 1, hovered)
		_bar(mesh, pivot + ax * s * SHAFT_FROM, pivot + ax * s * TIP_FROM, w, colour)
		_cone(mesh, pivot + ax * s * TIP_FROM, pivot + ax * s, s * 0.06, colour)
		if can_scale:
			for sign in [1, -1]:
				_cube(mesh, pivot + ax * s * FACE_AT * sign, frame.orthonormalized(), s * FACE_HALF, _colour(i, Kind.SCALE, sign, hovered))
		_ring(mesh, pivot, ax, s * RING_RADIUS, w * 0.8, _colour(i, Kind.ROTATE, 1, hovered))
	mesh.surface_end()


static func _colour(axis: int, kind: int, sign: int, hovered: Dictionary) -> Color:
	var lit: bool = not hovered.is_empty() and int(hovered["kind"]) == kind and int(hovered["axis"]) == axis \
			and int(hovered.get("sign", 1)) == sign
	return HOVER_COLOUR if lit else AXIS_COLOURS[axis]


static func _tri(mesh: ImmediateMesh, a: Vector3, b: Vector3, c: Vector3, colour: Color) -> void:
	for p in [a, b, c]:
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(p)


static func _quad(mesh: ImmediateMesh, a: Vector3, b: Vector3, c: Vector3, d: Vector3, colour: Color) -> void:
	_tri(mesh, a, b, c, colour)
	_tri(mesh, a, c, d, colour)


## Two unit vectors square to [param n] and to each other.
static func _across(n: Vector3) -> Array[Vector3]:
	var u: Vector3 = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	return [u, n.cross(u).normalized()]


static func _bar(mesh: ImmediateMesh, a: Vector3, b: Vector3, w: float, colour: Color) -> void:
	var n: Vector3 = (b - a).normalized()
	var uv: Array[Vector3] = _across(n)
	var u: Vector3 = uv[0] * w
	var v: Vector3 = uv[1] * w
	var ring: Array[Vector3] = [u + v, u - v, -u - v, -u + v]
	for k in 4:
		var p: Vector3 = ring[k]
		var q: Vector3 = ring[(k + 1) % 4]
		_quad(mesh, a + p, b + p, b + q, a + q, colour)


static func _cone(mesh: ImmediateMesh, base: Vector3, tip: Vector3, r: float, colour: Color) -> void:
	var n: Vector3 = (tip - base).normalized()
	var uv: Array[Vector3] = _across(n)
	for k in 10:
		var a0: float = TAU * k / 10.0
		var a1: float = TAU * (k + 1) / 10.0
		var p: Vector3 = base + (uv[0] * cos(a0) + uv[1] * sin(a0)) * r
		var q: Vector3 = base + (uv[0] * cos(a1) + uv[1] * sin(a1)) * r
		_tri(mesh, p, q, tip, colour)
		_tri(mesh, q, p, base, colour.darkened(0.25))


static func _cube(mesh: ImmediateMesh, centre: Vector3, frame: Basis, h: float, colour: Color) -> void:
	var c: Array[Vector3] = []
	for i in 8:
		c.append(centre + frame * Vector3(h if i & 1 else -h, h if i & 2 else -h, h if i & 4 else -h))
	for f in [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]:
		_quad(mesh, c[f[0]], c[f[1]], c[f[2]], c[f[3]], colour)


static func _ring(mesh: ImmediateMesh, centre: Vector3, n: Vector3, r: float, w: float, colour: Color) -> void:
	var uv: Array[Vector3] = _across(n)
	const SEGMENTS := 48
	for k in SEGMENTS:
		var a0: float = TAU * k / SEGMENTS
		var a1: float = TAU * (k + 1) / SEGMENTS
		_bar(mesh, centre + (uv[0] * cos(a0) + uv[1] * sin(a0)) * r, centre + (uv[0] * cos(a1) + uv[1] * sin(a1)) * r, w, colour)
