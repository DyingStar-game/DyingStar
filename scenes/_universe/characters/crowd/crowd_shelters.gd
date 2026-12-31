extends RefCounted

## Where the people of a village take shelter from a storm: every door of its buildings, and from anywhere the shortest way on foot
## to the nearest of them, round the walls and the fences. Read from the layout, as the places (CrowdPlaces); the same
## on every machine: whole numbers, and ties broken by the order. CrowdRoutes.shelters; used by path (no class_name).

## Size (m) of a cell of the map.
const CELL_M := 1.0
## Someone keeps this far from a wall (m).
const BODY_M := 0.35
## The map goes this far past the buildings and the streets (m).
const MARGIN_M := 40.0
## A door is walked up to from this far out (m), and gone through up to this far in.
const FRONT_M := 1.3
const INSIDE_M := 0.9
## What stands between these heights (m) is in the way.
const LOW_M := 0.7
const HIGH_M := 1.7
## Steps to the next cell, straight and across.
const STRAIGHT := 10
const ACROSS := 14
const FAR := 1 << 30
## What a cell holds: nothing (0), a wall (1), a fence.
const FENCE := 2
const _DX: Array[int] = [1, -1, 0, 0, 1, 1, -1, -1]
const _DZ: Array[int] = [0, 0, 1, -1, 1, -1, 1, -1]
## A way is straightened by looking this many cells ahead at a time.
const LOOK := 4

## Per door: the point in front of it and the one inside.
var fronts := PackedVector3Array()
var insides := PackedVector3Array()
var _x0 := 0
var _z0 := 0
var _w := 0
var _h := 0
var _solid := PackedByteArray()
## Per cell: how far the nearest door is, the next cell towards it (-1: a door's), and which door.
var _cost := PackedInt32Array()
var _next := PackedInt32Array()
var _door := PackedInt32Array()
## What build draws it from: [Transform3D in the layout, size] of what stands in the way and of the holes for doors, the fences'
## closed panels, the streets.
var _boxes: Array = []
var _holes: Array = []
var _panels: Array = []
var _roads: Array = []
var _built := false


## What [param layout] (not in the tree) puts in the way, and its doors: its items are [param items], its streets [param roads]
## (LayoutRoads). The map itself is drawn later (build: half a second, on a worker).
static func of_layout(layout: Node, items: Array, roads: Array) -> RefCounted:
	var made: RefCounted = new()
	made._roads = roads
	for item: Node in items:
		for node: Node in item.find_children("*", "CSGBox3D", true, false):
			var box := node as CSGBox3D
			var frame: Transform3D = LayoutLine.frame_in(box, layout)
			var half := box.size.y * 0.5
			if frame.origin.y - half > HIGH_M or frame.origin.y + half < LOW_M:
				continue
			if str(box.name).to_lower().contains("door"):
				made._holes.append([frame, box.size])
			elif box.operation == CSGShape3D.OPERATION_UNION:
				made._boxes.append([frame, box.size])
		for node: Node in item.find_children("*", "CollisionShape3D", true, false):
			var shape := (node as CollisionShape3D).shape as BoxShape3D
			if shape == null or not node.get_parent() is StaticBody3D:
				continue
			var frame: Transform3D = LayoutLine.frame_in(node, layout)
			if frame.origin.y - shape.size.y * 0.5 <= HIGH_M and frame.origin.y + shape.size.y * 0.5 >= LOW_M:
				made._boxes.append([frame, shape.size])
	for node: Node in layout.find_children("*", "Path3D", true, false):
		if node is VillageFence:
			var fence := node as VillageFence
			var posts: PackedVector2Array = VillageFence.resample(fence.polyline_in(layout), fence.post_spacing_m)
			var open := VillageFence.open_panels(posts, roads)
			for k in posts.size() - 1:
				if not open[k]:
					made._panels.append([posts[k], posts[k + 1]])
	return made


func is_built() -> bool:
	return _built


## Draw the map, once. [param places] and [param routes]: a place of work without a door of its own (a garage, a mine) is gone into
## at the wall nearest to the street. One thread at a time (CrowdScene's lock).
func build(places: Array, routes: CrowdRoutes) -> void:
	if _built:
		return
	for hole: Array in _holes:
		_add_door(hole[0], hole[1])
	for i in places.size():
		if not places[i].has("bounds"):
			continue
		var ground: Rect2 = (places[i]["bounds"] as Rect2).grow(FRONT_M * 2.0)
		if Array(fronts).any(func(at: Vector3) -> bool: return ground.has_point(Vector2(at.x, at.z))):
			continue
		var at: Vector3 = places[i]["pos"]
		var entry := CrowdPlaces.entry_toward(places[i]["bounds"], routes.anchor_of(i, at), 0.0)
		fronts.append(entry)
		insides.append(entry)
	_lay(_roads)
	for panel: Array in _panels:
		_block_line(panel[0], panel[1])
	_spread()
	_boxes.clear()
	_holes.clear()
	_panels.clear()
	_built = true


## A hole in a wall: out of it is the side where no box stands.
func _add_door(frame: Transform3D, size: Vector3) -> void:
	var out := frame.basis.z if size.z <= size.x else frame.basis.x
	out = Vector3(out.x, 0.0, out.z).normalized()
	var reach := minf(size.x, size.z) * 0.5
	var at := Vector3(frame.origin.x, 0.0, frame.origin.z)
	var here := at + out * (reach + FRONT_M)
	var there := at - out * (reach + FRONT_M)
	if _in_a_box(here) == _in_a_box(there):
		return  # inside a building, or a door that leads nowhere
	if _in_a_box(here):
		out = -out
		here = there
	fronts.append(here)
	insides.append(at - out * INSIDE_M)


func _in_a_box(at: Vector3) -> bool:
	for b: Array in _boxes:
		var local: Vector3 = (b[0] as Transform3D).affine_inverse() * Vector3(at.x, (b[0] as Transform3D).origin.y, at.z)
		if absf(local.x) < b[1].x * 0.5 and absf(local.z) < b[1].z * 0.5:
			return true
	return false


func _lay(roads: Array) -> void:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for at in fronts:
		lo = lo.min(Vector2(at.x, at.z))
		hi = hi.max(Vector2(at.x, at.z))
	for road: Dictionary in roads:
		for p: Vector2 in road["points"]:
			lo = lo.min(p)
			hi = hi.max(p)
	if lo.x > hi.x:
		return
	_x0 = floori((lo.x - MARGIN_M) / CELL_M)
	_z0 = floori((lo.y - MARGIN_M) / CELL_M)
	_w = ceili((hi.x + MARGIN_M) / CELL_M) - _x0
	_h = ceili((hi.y + MARGIN_M) / CELL_M) - _z0
	_solid.resize(_w * _h)
	for b: Array in _boxes:
		var frame: Transform3D = b[0]
		var half := Vector2(b[1].x * 0.5 + BODY_M, b[1].z * 0.5 + BODY_M)
		var inverse := frame.affine_inverse()
		var r := half.length()
		for z in range(maxi(floori((frame.origin.z - r) / CELL_M) - _z0, 0), mini(ceili((frame.origin.z + r) / CELL_M) - _z0, _h)):
			for x in range(maxi(floori((frame.origin.x - r) / CELL_M) - _x0, 0), mini(ceili((frame.origin.x + r) / CELL_M) - _x0, _w)):
				var local := inverse * Vector3((x + _x0 + 0.5) * CELL_M, frame.origin.y, (z + _z0 + 0.5) * CELL_M)
				if absf(local.x) < half.x and absf(local.z) < half.y:
					_solid[z * _w + x] = 1


func _block_line(a: Vector2, b: Vector2) -> void:
	var steps := ceili(a.distance_to(b) / (CELL_M * 0.4))
	for i in steps + 1:
		var at := a.lerp(b, float(i) / maxi(steps, 1))
		var cell := _cell(Vector3(at.x, 0.0, at.y))
		if cell >= 0:
			_solid[cell] = FENCE


func _cell(at: Vector3) -> int:
	var x := floori(at.x / CELL_M) - _x0
	var z := floori(at.z / CELL_M) - _z0
	return z * _w + x if x >= 0 and z >= 0 and x < _w and z < _h else -1


func _middle(cell: int) -> Vector3:
	return Vector3((cell % _w + _x0 + 0.5) * CELL_M, 0.0, (cell / _w + _z0 + 0.5) * CELL_M)


## From every door at once, the nearest first (buckets by distance: the steps are at most ACROSS long).
func _spread() -> void:
	_cost.resize(_w * _h)
	_cost.fill(FAR)
	_next.resize(_w * _h)
	_next.fill(-1)
	_door.resize(_w * _h)
	_door.fill(-1)
	var turns := ACROSS + 1
	var buckets: Array = []
	for i in turns:
		buckets.append(PackedInt32Array())
	var first := PackedInt32Array()
	for d in fronts.size():
		# Something may stand right before the door (a fence): closer to it then, never a hole through that thing.
		for part: float in [1.0, 0.8, 0.65, 0.5]:
			var closer := insides[d].lerp(fronts[d], part)
			var free := _cell(closer)
			if free >= 0 and _solid[free] == 0:
				fronts[d] = closer
				break
		var cell := _cell(fronts[d])
		if cell >= 0 and _cost[cell] != 0:
			_solid[cell] = 0
			_cost[cell] = 0
			_door[cell] = d
			first.append(cell)
	buckets[0] = first
	var steps: Array[int] = []
	for k in 8:
		steps.append(_DZ[k] * _w + _DX[k])
	var at_cost := 0
	var empty := 0
	while empty < turns:
		var now: PackedInt32Array = buckets[at_cost % turns]
		if now.is_empty():
			empty += 1
			at_cost += 1
			continue
		empty = 0
		buckets[at_cost % turns] = PackedInt32Array()
		for cell in now:
			if _cost[cell] != at_cost:
				continue
			var x := cell % _w
			var z := cell / _w
			if x == 0 or z == 0 or x == _w - 1 or z == _h - 1:
				continue
			for k in 8:
				var to := cell + steps[k]
				if _solid[to] != 0:
					continue
				var cost := at_cost + (STRAIGHT if k < 4 else ACROSS)
				if cost >= _cost[to]:
					continue
				# Not across the corner of a wall.
				if k >= 4 and (_solid[cell + _DX[k]] != 0 or _solid[cell + _DZ[k] * _w] != 0):
					continue
				_cost[to] = cost
				_next[to] = cell
				_door[to] = _door[cell]
				var bucket: PackedInt32Array = buckets[cost % turns]
				bucket.append(to)
				buckets[cost % turns] = bucket
		at_cost += 1


## The way from [param at] to the nearest door and through it (CrowdRoutes.route's `{ points, cum }`), {} when there is none.
func way_in(at: Vector3) -> Dictionary:
	var cell := _open_cell(at) if _built else -1
	if cell < 0:
		return {}
	var door := _door[cell]
	var cells := PackedInt32Array([cell])
	while _next[cell] >= 0:
		cell = _next[cell]
		cells.append(cell)
	var points := PackedVector3Array([at])
	if cells[0] != _cell(at):  # they stood too close to something
		var first := _middle(cells[0])
		points.append(Vector3(first.x, at.y, first.z))
	var from := 0
	while from < cells.size() - 1:
		var to := mini(from + 1, cells.size() - 1)
		while to < cells.size() - 1 and _sees(cells[from], cells[mini(to + LOOK, cells.size() - 1)]):
			to = mini(to + LOOK, cells.size() - 1)
		var p := _middle(cells[to])
		if to < cells.size() - 1:
			points.append(Vector3(p.x, at.y, p.z))
		from = to
	points.append(Vector3(fronts[door].x, at.y, fronts[door].z))
	points.append(Vector3(insides[door].x, at.y, insides[door].z))
	return _measured(points)


## Whether [param at] is out of doors and free, a place one can walk to a door from.
func is_free(at: Vector3) -> bool:
	var cell := _cell(at) if _built else -1
	return cell >= 0 and _cost[cell] < FAR


## [the nearest door on foot from [param at], how far it is (m, roughly)]; [-1, 0.0] when there is none.
func door_of(at: Vector3) -> Array:
	var cell := _open_cell(at) if _built else -1
	return [_door[cell], _cost[cell] * CELL_M / STRAIGHT] if cell >= 0 else [-1, 0.0]


## The same, the other way: out of the nearest door and to [param to].
func way_out(to: Vector3) -> Dictionary:
	var way := way_in(to)
	if way.is_empty():
		return way
	var points: PackedVector3Array = way["points"]
	points.reverse()
	return _measured(points)


static func _measured(points: PackedVector3Array) -> Dictionary:
	var cum := PackedFloat64Array([0.0])
	for k in range(1, points.size()):
		cum.append(cum[k - 1] + points[k - 1].distance_to(points[k]))
	return { "points": points, "cum": cum }


## The cell of [param at], or the closest around that leads to a door, on this side of the fences if any; -1 for none.
func _open_cell(at: Vector3) -> int:
	var here := _cell(at)
	var beyond := -1
	for r in 12:
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r:
					continue
				var cell := _cell(at + Vector3(dx, 0.0, dz) * CELL_M)
				if cell < 0 or _cost[cell] >= FAR:
					continue
				if here < 0 or _sees(here, cell, FENCE):
					return cell
				if beyond < 0:
					beyond = cell
	return beyond


## Whether nothing stands between two cells ([param least] FENCE: no fence).
func _sees(a: int, b: int, least := 1) -> bool:
	var ax := a % _w
	var az := a / _w
	var dx := b % _w - ax
	var dz := b / _w - az
	var steps := maxi(absi(dx), absi(dz)) * 2
	var was_x := ax
	var was_z := az
	for i in range(1, steps + 1 if least == 1 else steps):
		var x := ax + floori(float(dx * i) / steps + 0.5)
		var z := az + floori(float(dz * i) / steps + 0.5)
		if _solid[z * _w + x] >= least:
			return false
		# Nor between two things that touch by a corner.
		if x != was_x and z != was_z and (_solid[z * _w + was_x] >= least or _solid[was_z * _w + x] >= least):
			return false
		was_x = x
		was_z = z
	return true
