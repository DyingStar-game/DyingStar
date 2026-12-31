class_name CrowdFloors
extends RefCounted

## What stands a little above a village's ground where people walk -- the slab around a building, a ramp, a doorstep -- so
## that the crowd walks on it and not in it. Read from the collision shapes of the layout's buildings (the file every machine
## holds), not from the world: a client has no collisions there, and the server and the clients must agree. Pure once made.

## Size (m) of a cell: one height each.
const CELL_M := 0.25
## A floor is between these heights over the village's ground (m): under, the street hides it; over, one does not step on it.
const LOW_M := 0.03
const HIGH_M := 0.6
## What stands in the way of someone's body, between HIGH_M and this (m): walls, belts, machines.
const HEAD_M := 1.7
const CUTS_M: Array[float] = [0.7, 1.1, 1.5]
## A surface steeper than this (the up part of its normal) is a wall.
const FLAT := 0.75

var _heights: Dictionary = {}  # Vector2i -> float
var _solid: Dictionary = {}  # Vector2i -> true


## Adds the shapes of [param item] (a building of the layout), [param layout] being the village's frame.
func add_item(item: Node, layout: Node) -> void:
	for node: Node in item.find_children("*", "CollisionShape3D", true, false):
		var holder := node as CollisionShape3D
		if holder.disabled or not holder.get_parent() is PhysicsBody3D:
			continue
		var frame: Transform3D = LayoutLine.frame_in(holder, layout)
		if holder.shape is BoxShape3D:
			add_box(frame, (holder.shape as BoxShape3D).size)
		elif holder.shape is ConcavePolygonShape3D:
			add_faces(frame * (holder.shape as ConcavePolygonShape3D).get_faces())


func add_box(frame: Transform3D, size: Vector3) -> void:
	var h := size * 0.5
	add_faces(frame * PackedVector3Array([Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z),
			Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)]))


## Adds the triangles of [param faces] (3 points each, the village's frame): those one can stand on, and what is in the way.
func add_faces(faces: PackedVector3Array) -> void:
	for i in range(0, faces.size() - 2, 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		if maxf(a.y, maxf(b.y, c.y)) < LOW_M or minf(a.y, minf(b.y, c.y)) > HEAD_M:
			continue
		for y in CUTS_M:
			_cut(a, b, c, y)
		var normal := (b - a).cross(c - a)
		if absf(normal.y) < FLAT * normal.length() or normal.length_squared() < 1e-10:
			continue
		var x0 := floori(minf(a.x, minf(b.x, c.x)) / CELL_M)
		var x1 := floori(maxf(a.x, maxf(b.x, c.x)) / CELL_M)
		var z0 := floori(minf(a.z, minf(b.z, c.z)) / CELL_M)
		var z1 := floori(maxf(a.z, maxf(b.z, c.z)) / CELL_M)
		var around := (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
		for x in range(x0, x1 + 1):
			for z in range(z0, z1 + 1):
				var px := (x + 0.5) * CELL_M
				var pz := (z + 0.5) * CELL_M
				var u := ((px - a.x) * (c.z - a.z) - (c.x - a.x) * (pz - a.z)) / around
				var v := ((b.x - a.x) * (pz - a.z) - (px - a.x) * (b.z - a.z)) / around
				if u < -0.001 or v < -0.001 or u + v > 1.001:
					continue
				var y := a.y + u * (b.y - a.y) + v * (c.y - a.y)
				var cell := Vector2i(x, z)
				if y > HIGH_M and y <= HEAD_M:
					_solid[cell] = true
				elif y >= LOW_M and y <= HIGH_M:
					_heights[cell] = maxf(y, _heights.get(cell, 0.0))


## Marks the cells under the line where the triangle crosses height [param y].
func _cut(a: Vector3, b: Vector3, c: Vector3, y: float) -> void:
	var ends: Array[Vector3] = []
	for edge: Array in [[a, b], [b, c], [c, a]]:
		var from: Vector3 = edge[0]
		var to: Vector3 = edge[1]
		if (from.y > y) != (to.y > y):
			ends.append(from.lerp(to, (y - from.y) / (to.y - from.y)))
	if ends.size() < 2:
		return
	var steps := ceili(ends[0].distance_to(ends[1]) / (CELL_M * 0.5))
	for i in steps + 1:
		var at := ends[0].lerp(ends[1], float(i) / maxi(steps, 1))
		_solid[Vector2i(floori(at.x / CELL_M), floori(at.z / CELL_M))] = true


## Whether nothing stands in the way within [param radius] (m) of [param at].
func is_free(at: Vector3, radius: float) -> bool:
	var r := ceili(radius / CELL_M)
	var cx := floori(at.x / CELL_M)
	var cz := floori(at.z / CELL_M)
	for x in range(-r, r + 1):
		for z in range(-r, r + 1):
			if x * x + z * z <= r * r and _solid.has(Vector2i(cx + x, cz + z)):
				return false
	return true


## Whether one can walk straight from [param a] to [param b].
func is_open(a: Vector3, b: Vector3) -> bool:
	var steps := ceili(a.distance_to(b) / CELL_M)
	for i in steps + 1:
		if not is_free(a.lerp(b, float(i) / maxi(steps, 1)), CELL_M):
			return false
	return true


func is_empty() -> bool:
	return _heights.is_empty()


## The height of the floor at [param at] (0: the ground), eased over a cell so that a step is a stride and not a jump.
func height_at(at: Vector3) -> float:
	var x := at.x / CELL_M - 0.5
	var z := at.z / CELL_M - 0.5
	var cx := floori(x)
	var cz := floori(z)
	var fx := x - cx
	var fz := z - cz
	return lerpf(lerpf(_heights.get(Vector2i(cx, cz), 0.0), _heights.get(Vector2i(cx + 1, cz), 0.0), fx),
			lerpf(_heights.get(Vector2i(cx, cz + 1), 0.0), _heights.get(Vector2i(cx + 1, cz + 1), 0.0), fx), fz)
