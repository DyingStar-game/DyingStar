class_name TrafficParking
extends RefCounted

## Where the background trucks of a village are parked: rows beside its garages, on bare ground, off the roads and off what
## stands there. Which bays are taken, and how straight each driver parked, are drawn from the village's seed (CrowdPlan's
## integer draws): the server, which gives them their bodies, and every client get the same trucks. Pure, any thread.

## How many trucks a village has (drawn between the two), if there is room.
const FEWEST := 6
const MOST := 8
## A row beside a garage: how far its first truck is from the wall, from one truck to the next, and how many (m).
const FROM_WALL_M := 2.6
const EVERY_M := 3.3
const A_ROW := 4
## The rows, by how far the trucks' noses are behind the garage's front (m).
const ROWS_M: Array[float] = [1.0, 7.0]
## Room kept around a parked truck (m), and from the edge of a road (the crowd's evening groups, which stand by the roads,
## may ask for more).
const MARGIN_M := 0.7
const OFF_ROAD_M := 1.0
## How badly they park: sideways and lengthways (m), and off the row's line (m a metre).
const ASIDE_M := 0.25
const ALONG_M := 0.45
const ASKEW := 0.05
## This share backed in.
const BACKED_IN := 0.3

const _SALT_COUNT := 60
const _SALT_BAY := 61
const _SALT_ASIDE := 62
const _SALT_ALONG := 63
const _SALT_ASKEW := 64
const _SALT_BACK := 65


## Every bay a truck fits in, in a fixed order: `{ "nose": Vector2, "way": Vector2 }`, where the front of a truck goes and
## which way it looks (x, z of the layout). [param places]: the crowd's places, whose people walk from the street straight to
## the building (CrowdPlaces); [param routes] their streets. Both may be left out.
static func bays(layout: TrafficLayout, truck: BackgroundTruck, places: Array = [], routes: CrowdRoutes = null) -> Array:
	var out: Array = []
	var ways := walked(places, routes)
	for garage: Dictionary in layout.garages:
		var frame: Transform3D = garage["frame"]
		var box: Rect2 = garage["box"]
		var way := _flat(frame.basis.x).normalized()
		for beside: int in [1, -1]:
			for row in ROWS_M:
				for i in A_ROW:
					var z := box.end.y + FROM_WALL_M + i * EVERY_M if beside > 0 else box.position.y - FROM_WALL_M - i * EVERY_M
					var nose := _flat(frame * Vector3(box.end.x - row, 0.0, z))
					var wall := box.end.y if beside > 0 else box.position.y
					var from := _flat(frame * Vector3(box.end.x - row - 1.0, 0.0, wall + 0.6 * beside))
					var to := nose - way
					# Nothing between the garage and the bay: past a wall is another building's inside.
					if layout.walls.is_clear(from, (to - from).normalized(), 0.0, from.distance_to(to), 0.3) \
							and _fits(nose, way, layout, truck, ways):
						out.append({ "nose": nose, "way": way })
	return out


## The parked trucks of the village: `{ "rear": Vector2, "way": Vector2 }` each, the middle of their rear axle and where
## their nose looks (unit). A truck's number is its index.
static func parked(village_seed: int, layout: TrafficLayout, truck: BackgroundTruck, places: Array = [],
		routes: CrowdRoutes = null) -> Array:
	var free := bays(layout, truck, places, routes)
	var order: Array = range(free.size())
	var draws: Array = order.map(func(i: int) -> float: return CrowdPlan.unit(village_seed, i, _SALT_BAY))
	order.sort_custom(func(a: int, b: int) -> bool: return draws[a] < draws[b] or (draws[a] == draws[b] and a < b))
	var count := FEWEST + int(CrowdPlan.unit(village_seed, 0, _SALT_COUNT) * (MOST - FEWEST + 1))
	var out: Array = []
	for i: int in order.slice(0, count):
		var bay: Dictionary = free[i]
		var way: Vector2 = bay["way"]
		var side := Vector2(-way.y, way.x)
		var length := truck.box.size.z
		var middle: Vector2 = bay["nose"] - way * (length * 0.5 + ALONG_M * CrowdPlan.unit(village_seed, i, _SALT_ALONG))
		middle += side * ASIDE_M * _swing(village_seed, i, _SALT_ASIDE)
		way = (way + side * ASKEW * _swing(village_seed, i, _SALT_ASKEW)).normalized()
		if CrowdPlan.unit(village_seed, i, _SALT_BACK) < BACKED_IN:
			way = -way
		out.append({ "rear": middle - way * (truck.rear_axle_z - truck.box.get_center().z), "way": way })
	return out


## The straight lines the crowd walks between a street and a building: `[from, to, yard]` each, `yard` being how far (m, east
## and south) from `from` the people working outdoors there stand.
static func walked(places: Array, routes: CrowdRoutes) -> Array:
	var out: Array = []
	if routes == null or not routes.has_roads():
		return out
	for place: Dictionary in places:
		var node := routes.nearest_node(place["pos"])
		var street := routes.node_at(node, 0.0)
		var door: Vector3 = CrowdPlaces.entry_toward(place["bounds"], street, 0.0) if place.has("bounds") else place["pos"]
		out.append([_flat(street), _flat(door), CrowdPlan.WORK_SPREAD_M if place["kind"] == CrowdPlan.KIND_WORK else 0.0])
	return out


static func _fits(nose: Vector2, way: Vector2, layout: TrafficLayout, truck: BackgroundTruck, ways: Array) -> bool:
	var length := truck.box.size.z
	var half := truck.box.size.x * 0.5
	if not layout.walls.is_clear(nose, way, -length - ALONG_M - MARGIN_M, MARGIN_M, half + ASIDE_M + MARGIN_M, true):
		return false
	for back: float in [0.0, 0.5, 1.0]:
		var at := nose - way * length * back
		for road: Dictionary in layout.roads:
			var clear := maxf(float(road["width"]) * 0.5 + OFF_ROAD_M, CrowdPlan.CORNER_M + CrowdPlan.GROUP_RADIUS_M)
			if LayoutRoads.distance_to_line(at, road["points"]) < clear + half:
				return false
		for line: Array in ways:
			if at.distance_to(Geometry2D.get_closest_point_to_segment(at, line[0], line[1])) < half + CrowdPlan.WALK_M + MARGIN_M:
				return false
			var off := (at - (line[0] as Vector2)).abs()
			if line[2] > 0.0 and maxf(off.x, off.y) < float(line[2]) + half + MARGIN_M:
				return false
	return true


static func _swing(village_seed: int, i: int, salt: int) -> float:
	return 2.0 * CrowdPlan.unit(village_seed, i, salt) - 1.0


static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)
