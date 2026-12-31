class_name CrowdGround
extends RefCounted

## The planet's ground under a village's crowd: a village is laid flat, its ground is not quite (half a metre up or down
## along M0001's streets). Read from the terrain's heights, which the server and the clients share, not from collisions,
## which a client only has around itself. Each spot is read once, the first time someone walks there. Any thread.

## Size (m) of a spot: one height each.
const CELL_M := 1.0
## Ground farther than this (m) from the village's own level is not a street's (a cliff, a hole, a tile not loaded).
const REACH_M := 3.0
## The heights are read again after this long (ms), twice: the ground is levelled under the buildings as they come.
const AGAIN_MS: Array[int] = [5000, 30000]

var _data: PlanetData = null
var _to_planet := Transform3D.IDENTITY
var _to_village := Transform3D.IDENTITY
var _road_cells: Dictionary = {}  # Vector2i -> true
var _heights: Dictionary = {}  # Vector2i -> float
var _made_ms := 0
var _again := 0
var _lock := Mutex.new()


## [param to_planet]: from the village's frame to the terrain's; [param roads]: LayoutRoads.of its layout.
static func of(data: PlanetData, to_planet: Transform3D, roads: Array) -> CrowdGround:
	var out := CrowdGround.new()
	out._data = data
	out._to_planet = to_planet
	out._to_village = to_planet.affine_inverse()
	out._made_ms = Time.get_ticks_msec()
	for road: Dictionary in roads:
		out._pave(road["points"], float(road["width"]) * 0.5)
	return out


func is_at(to_planet: Transform3D) -> bool:
	return _to_planet.is_equal_approx(to_planet)


## Stand on the ground each citizen of [param pos] whose [param skip] is 0 and who is not upstairs.
func stand(pos: PackedVector3Array, skip: PackedByteArray, only: Variant = null) -> PackedVector3Array:
	_lock.lock()
	if _again < AGAIN_MS.size() and Time.get_ticks_msec() - _made_ms > AGAIN_MS[_again]:
		_again += 1
		_heights.clear()
	for c: int in (only if only != null else pos.size()):
		if skip[c] == 0 and pos[c].y < CrowdFloors.LOW_M:
			var cell := Vector2i(floori(pos[c].x / CELL_M), floori(pos[c].z / CELL_M))
			var y: float = _heights.get(cell, INF)
			if y == INF:
				y = _read(cell)
				_heights[cell] = y
			pos[c].y = y
	_lock.unlock()
	return pos


func _read(cell: Vector2i) -> float:
	var at := Vector3((cell.x + 0.5) * CELL_M, 0.0, (cell.y + 0.5) * CELL_M)
	var way := (_to_planet * at).normalized()
	var ground := _data.sample_height_for_direction(way, -1, -1, Vector2i(-1, -1), null, -1, null, 0.0, CrackCarve.NONE)
	var y := (_to_village * (way * (_data.radius + ground))).y
	if not is_finite(y) or absf(y) > REACH_M:
		return 0.0
	return y + (RoadTerrain.SURFACE_THICKNESS_M if _road_cells.has(cell) else 0.0)


## Marks the spots a road covers.
func _pave(points: PackedVector2Array, half: float) -> void:
	for i in points.size() - 1:
		var steps := maxi(ceili(points[i].distance_to(points[i + 1]) / (CELL_M * 0.5)), 1)
		var side := (points[i + 1] - points[i]).normalized().orthogonal()
		for k in steps + 1:
			var mid := points[i].lerp(points[i + 1], float(k) / steps)
			var across := -half
			while across <= half:
				var p := mid + side * across
				_road_cells[Vector2i(floori(p.x / CELL_M), floori(p.y / CELL_M))] = true
				across += CELL_M * 0.5
