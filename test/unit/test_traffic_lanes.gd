extends GutTest
## Where background trucks drive (TrafficLanes, TrafficTrack) and when they are there (TrafficRun).
##
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_traffic_lanes.gd

const VILLAGE := "res://scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const SQUARE: Array[Vector2] = [Vector2(0, 0), Vector2(40, 0), Vector2(40, 40), Vector2(0, 40)]


func _road(points: Array, width: float, type: String = "road") -> Dictionary:
	return { "road_type": type, "width": width, "points": PackedVector2Array(points) }


func test_a_truck_keeps_to_the_right() -> void:
	var lanes := TrafficLanes.lanes([_road([Vector2(0, 0), Vector2(100, 0)], 12.0)])
	assert_eq(lanes.size(), 2, "one a direction")
	# Seen from above, x to the east and z to the south: the right of who goes east is south.
	assert_almost_eq((lanes[0]["track"] as TrafficTrack).points[0], Vector2(0, 3), Vector2.ONE * 1e-6)
	assert_almost_eq((lanes[1]["track"] as TrafficTrack).points[0], Vector2(100, -3), Vector2.ONE * 1e-6)


func test_a_narrow_road_has_one_line_and_a_path_none() -> void:
	var lanes := TrafficLanes.lanes([_road([Vector2(0, 0), Vector2(50, 0)], 3.0), _road([Vector2(0, 9), Vector2(50, 9)], 6.0, "path")])
	assert_eq(lanes.size(), 2)
	for lane: Dictionary in lanes:
		assert_false(lane["two_way"])
		assert_eq(int(lane["road"]), 0)
		assert_almost_eq((lane["track"] as TrafficTrack).points[0].y, 0.0, 1e-9)


func test_the_turns_are_arcs_of_the_radius_asked() -> void:
	var track := TrafficTrack.through(PackedVector2Array(SQUARE), 8.0, true)
	assert_almost_eq(track.tightest_m, 8.0, 1e-9)
	assert_almost_eq(track.length(), 160.0 - 64.0 + TAU * 8.0, 0.02, "four straights and one whole circle")
	for i in track.points.size():
		if track.turns[i] != 0.0 and track.points[i].x > 32.0 and track.points[i].y < 8.0:
			assert_almost_eq(track.points[i].distance_to(Vector2(32, 8)), 8.0, 1e-9, "on the circle")
		assert_almost_eq(track.ways[i].length(), 1.0, 1e-9)


func test_the_heading_never_jumps() -> void:
	for corners: Array in [SQUARE, [Vector2(0, 0), Vector2(0, 40), Vector2(40, 40), Vector2(40, 0)]]:
		var track := TrafficTrack.through(PackedVector2Array(corners), 8.0, true)
		var s := 0.0
		var before: Array = track.at(0.0)
		while s < track.length() * 1.1:
			s += 0.1
			var now: Array = track.at(s)
			assert_lt((now[1] as Vector2).distance_to(before[1]), 0.02, "a degree at most each 10 cm, at %.1f m" % s)
			assert_almost_eq((now[0] as Vector2).distance_to(before[0]), 0.1, 0.002)
			assert_gt((((now[0] as Vector2) - before[0]).normalized()).dot(now[1]), 0.999, "it goes where it looks")
			before = now
			if is_failing():
				return


func test_the_villages_loop_can_be_driven_both_ways() -> void:
	TrafficLayout.read_now(VILLAGE)
	var layout := TrafficLayout.of(VILLAGE)
	var truck := BackgroundTruck.data()
	assert_false(layout.walls.is_empty())
	var loops := TrafficLanes.loops(layout.roads)
	assert_eq(loops.size(), 2, "the crushers' road, both ways")
	for loop: Dictionary in loops:
		var track: TrafficTrack = loop["track"]
		gut.p("loop %s: %.0f m, tightest %.1f m, touches at %s" % [loop["forward"], track.length(), track.tightest_m,
				track.first_touch(layout.walls, truck, TrafficLanes.MARGIN_M)])
		assert_gte(track.tightest_m, TrafficLanes.RADIUS_LEAST_M)
		assert_true(TrafficLanes.is_drivable(track, layout.walls, truck))
		for i in track.points.size():
			var off := INF
			for r in [loop["branch"], loop["main"]]:
				var road: Dictionary = layout.roads[r]
				off = minf(off, LayoutRoads.distance_to_line(track.points[i], road["points"]) - float(road["width"]) * 0.5)
			assert_lt(off, 0.0, "the axle's middle on the road, at %s" % track.points[i])


func test_a_wall_across_the_road_is_seen() -> void:
	var track := TrafficTrack.through(PackedVector2Array([Vector2(0, 0), Vector2(60, 0)]), 8.0, false)
	var walls := TrafficWalls.new()
	assert_true(track.is_clear(walls, BackgroundTruck.data(), 0.3))
	walls.add_hull(Transform3D(Basis.IDENTITY, Vector3(30, 2, 1.1)) * TrafficWalls.points_of(_box(Vector3(0.4, 4, 0.4))))
	assert_false(track.is_clear(walls, BackgroundTruck.data(), 0.3), "a post 90 cm from the middle")
	walls = TrafficWalls.new()
	walls.add_hull(Transform3D(Basis.IDENTITY, Vector3(30, 2, 1.8)) * TrafficWalls.points_of(_box(Vector3(0.4, 4, 0.4))))
	assert_true(track.is_clear(walls, BackgroundTruck.data(), 0.3), "beside the truck")


func _box(size: Vector3) -> BoxShape3D:
	var out := BoxShape3D.new()
	out.size = size
	return out


func test_a_round_is_smooth_and_comes_back() -> void:
	var run := TrafficRun.of(TrafficTrack.through(PackedVector2Array(SQUARE), 8.0, true))
	var dt := 1.0 / 60.0
	var start := 1.8e9 - fposmod(1.8e9, run.period_s)
	var before := run.at(start)
	var fastest := 0.0
	assert_eq(float(before["speed"]), 0.0)
	for i in ceili((run.period_s + 1.0) / dt):
		var now := run.at(start + (i + 1) * dt)
		var moved := (now["rear"] as Vector2).distance_to(before["rear"])
		assert_lt(moved, TrafficRun.SPEED_M_S * dt * 1.01, "no jump, the round's end included")
		assert_lt(absf(float(now["speed"]) - float(before["speed"])) / dt, TrafficRun.BRAKE_M_S2 * 1.05)
		assert_lt(float(now["speed"]) ** 2 * absf(float(run.track.at(now["s"])[2])), TrafficRun.ASIDE_M_S2 * 1.2)
		fastest = maxf(fastest, now["speed"])
		before = now
		if is_failing():
			return
	assert_gt(fastest, 5.0)
	assert_almost_eq((run.at(start + 7.0)["rear"] as Vector2), run.at(start + 7.0 + run.period_s * 3.0)["rear"], Vector2.ONE * 1e-4)


func test_a_round_is_the_same_worked_out_twice() -> void:
	TrafficLayout.read_now(VILLAGE)
	var roads := TrafficLayout.of(VILLAGE).roads
	var a := TrafficRun.of(TrafficLanes.loops(roads)[0]["track"])
	var b := TrafficRun.of(TrafficLanes.loops(roads.duplicate(true))[0]["track"])
	for time in [0.0, 12.5, 1.8e9, 1.8e9 + 31.25]:
		assert_eq(a.at(time), b.at(time), "to the bit")
