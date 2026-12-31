class_name TrafficWalls
extends RefCounted

## What a truck would drive into or park on in a village: everything of its layout's collision shapes between just over the
## ground and a truck's roof, on a grid. CrowdFloors answers the same for a person, by radius and up to 1.7 m, and sees only
## the tops of the boxes; a truck is a long rectangle, and a wall made of a box must stop it. Read from the layout's file,
## as the server and the clients hold it. Pure once made; made on any thread.

## Size (m) of a cell.
const CELL_M := 0.25
## A truck rolls over what is lower than this (m) and passes under what is higher than HIGH_M.
const LOW_M := 0.25
const HIGH_M := 2.1
## A floor above this (m) is not the ground: nothing is parked half on a slab.
const SLAB_M := 0.03

var _solid: Dictionary = {}  # Vector2i -> true
var _slab: Dictionary = {}  # Vector2i -> true


## What the buildings [param items] of [param layout] collide with: `[shape, its frame in the layout]` each, the shape being a
## Shape3D, or the points of a hull for a blockout's CSG (most of the village's buildings have no other collision; what is
## cut out of one counts as solid). This part reads the nodes (main thread), and does nothing dear.
static func shapes_of(items: Array, layout: Node) -> Array:
	var out: Array = []
	for item: Node in items:
		for node: Node in item.find_children("*", "CollisionShape3D", true, false):
			var holder := node as CollisionShape3D
			if holder.disabled or holder.shape == null or not holder.get_parent() is PhysicsBody3D:
				continue
			out.append([holder.shape, LayoutLine.frame_in(holder, layout)])
		for node: Node in item.find_children("*", "CSGShape3D", true, false):
			var root := node as CSGShape3D
			if not root.use_collision or root.get_parent() is CSGShape3D:
				continue
			for part: Node in [root] + root.find_children("*", "CSGPrimitive3D", true, false):
				var points := _blockout_points(part)
				if not points.is_empty():
					out.append([points, LayoutLine.frame_in(part, layout)])
	return out


## The hull of one piece of a CSG blockout, in its own frame; none for a piece cut out, a combiner, or an unknown kind.
static func _blockout_points(part: Node) -> PackedVector3Array:
	if not part is CSGPrimitive3D or (part as CSGPrimitive3D).operation != CSGShape3D.OPERATION_UNION:
		return PackedVector3Array()
	if part is CSGBox3D:
		return _box_points((part as CSGBox3D).size * 0.5)
	if part is CSGCylinder3D:
		var round_part := part as CSGCylinder3D
		return _box_points(Vector3(round_part.radius, round_part.height * 0.5, round_part.radius))
	if part is CSGSphere3D:
		return _box_points(Vector3.ONE * (part as CSGSphere3D).radius)
	if part is CSGPolygon3D and (part as CSGPolygon3D).mode == CSGPolygon3D.MODE_DEPTH:
		var out := PackedVector3Array()
		for p in (part as CSGPolygon3D).polygon:
			out.append(Vector3(p.x, p.y, 0.0))
			out.append(Vector3(p.x, p.y, -(part as CSGPolygon3D).depth))
		return out
	if part is CSGMesh3D and (part as CSGMesh3D).mesh != null:
		var box := (part as CSGMesh3D).mesh.get_aabb()
		return Transform3D(Basis.IDENTITY, box.get_center()) * _box_points(box.size * 0.5)
	push_warning("[TrafficWalls] %s: a %s is not read, trucks may touch it" % [part.name, part.get_class()])
	return PackedVector3Array()


## The grid of [param shapes] ([method shapes_of]).
static func of_shapes(shapes: Array) -> TrafficWalls:
	var out := TrafficWalls.new()
	for entry: Array in shapes:
		var frame: Transform3D = entry[1]
		if entry[0] is ConcavePolygonShape3D:
			out.add_faces(frame * (entry[0] as ConcavePolygonShape3D).get_faces())
		else:
			out.add_hull(frame * points_of(entry[0]))
	return out


static func _box_points(half: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var box := AABB(-half, half * 2.0)
	for i in 8:
		out.append(box.get_endpoint(i))
	return out


## The points a convex shape is the hull of (a round one: of its box). Points are their own.
static func points_of(shape: Variant) -> PackedVector3Array:
	if shape is PackedVector3Array:
		return shape
	if shape is ConvexPolygonShape3D:
		return (shape as ConvexPolygonShape3D).points
	var half := Vector3.ZERO
	if shape is BoxShape3D:
		half = (shape as BoxShape3D).size * 0.5
	elif shape is SphereShape3D:
		half = Vector3.ONE * (shape as SphereShape3D).radius
	elif shape is CylinderShape3D or shape is CapsuleShape3D:
		half = Vector3(shape.get("radius"), float(shape.get("height")) * 0.5, shape.get("radius"))
	else:
		return PackedVector3Array()
	return _box_points(half)


func add_hull(points: PackedVector3Array) -> void:
	if points.is_empty():
		return
	var low := INF
	var high := -INF
	var flat := PackedVector2Array()
	for p in points:
		low = minf(low, p.y)
		high = maxf(high, p.y)
		flat.append(Vector2(p.x, p.z))
	var into: Variant = _where(low, high)
	if into != null:
		_fill(Geometry2D.convex_hull(flat), into)


## [param faces]: triangles, 3 points each.
func add_faces(faces: PackedVector3Array) -> void:
	for i in range(0, faces.size() - 2, 3):
		var low := minf(faces[i].y, minf(faces[i + 1].y, faces[i + 2].y))
		var high := maxf(faces[i].y, maxf(faces[i + 1].y, faces[i + 2].y))
		var into: Variant = _where(low, high)
		if into == null:
			continue
		var from := LOW_M if is_same(into, _solid) else SLAB_M
		var cut := _above(_above(PackedVector3Array([faces[i], faces[i + 1], faces[i + 2]]), from, 1.0), -HIGH_M, -1.0)
		var flat := PackedVector2Array()
		for p in cut:
			flat.append(Vector2(p.x, p.z))
		if flat.size() >= 2:
			_fill(flat, into)


## Which grid what stands from [param low] to [param high] (m) goes in; null: neither.
func _where(low: float, high: float) -> Variant:
	if low >= HIGH_M or high <= SLAB_M:
		return null
	return _solid if high > LOW_M else _slab


## The part of the polygon [param points] whose height times [param sign_of] is over [param y].
static func _above(points: PackedVector3Array, y: float, sign_of: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		var ha := a.y * sign_of - y
		var hb := b.y * sign_of - y
		if ha >= 0.0:
			out.append(a)
		if (ha >= 0.0) != (hb >= 0.0):
			out.append(a.lerp(b, ha / (ha - hb)))
	return out


## Marks in [param into] the cells of a convex polygon, its edges included (a wall seen from above is only an edge).
static func _fill(polygon: PackedVector2Array, into: Dictionary) -> void:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in polygon.size():
		var a := polygon[i]
		var b := polygon[(i + 1) % polygon.size()]
		lo = lo.min(a)
		hi = hi.max(a)
		var steps := maxi(ceili(a.distance_to(b) / (CELL_M * 0.5)), 1)
		for k in steps + 1:
			into[cell_of(a.lerp(b, float(k) / steps))] = true
	for x in range(floori(lo.x / CELL_M), floori(hi.x / CELL_M) + 1):
		for z in range(floori(lo.y / CELL_M), floori(hi.y / CELL_M) + 1):
			var cell := Vector2i(x, z)
			if not into.has(cell) and _inside(polygon, (Vector2(cell) + Vector2(0.5, 0.5)) * CELL_M):
				into[cell] = true


static func _inside(polygon: PackedVector2Array, p: Vector2) -> bool:
	var side := 0.0
	for i in polygon.size():
		var a := polygon[i]
		var cross := (polygon[(i + 1) % polygon.size()] - a).cross(p - a)
		if absf(cross) < 1e-9:
			continue
		if side * cross < 0.0:
			return false
		side = signf(cross)
	return side != 0.0


static func cell_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL_M), floori(p.y / CELL_M))


func is_empty() -> bool:
	return _solid.is_empty()


## Whether nothing is in the rectangle from [param back] to [param front] (m along [param way], unit, from [param at]) and
## [param half] wide each side. [param flat]: no slab either.
func is_clear(at: Vector2, way: Vector2, back: float, front: float, half: float, flat: bool = false) -> bool:
	var side := Vector2(-way.y, way.x)
	var steps := ceili((front - back) / (CELL_M * 0.7))
	var across := ceili(2.0 * half / (CELL_M * 0.7))
	for i in steps + 1:
		var along := at + way * lerpf(back, front, float(i) / steps)
		for k in across + 1:
			var cell := cell_of(along + side * lerpf(-half, half, float(k) / across))
			if _solid.has(cell) or (flat and _slab.has(cell)):
				return false
	return true
