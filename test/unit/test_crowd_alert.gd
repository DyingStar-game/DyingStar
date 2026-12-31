extends GutTest
## CrowdAlert: at the storm alarm a village's crowd runs indoors, stays there, and comes out again.
##
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_alert.gd

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const DAY_S := 90000.0
## The evening of the village: everyone out.
const RAISED := DAY_S * 19.5 / 24.0
const COUNT := 1200

var _places: Array = []
var _routes: CrowdRoutes = null


func before_all() -> void:
	_places = CrowdPlaces.of_scene(VILLAGE)
	_routes = CrowdPlaces.routes_of_scene(VILLAGE)


func _crowd() -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.identity_seed = "alert"
	out.size = COUNT
	out.draw_cap = COUNT
	out.day_s = DAY_S
	return out


func _look(snapshot: CrowdSnapshot, alarm: String, since: float, now: float, prev := PackedVector3Array()) -> Dictionary:
	snapshot.alert = CrowdSnapshot.Alert.of(alarm, since, -1.0, now)
	return CrowdScene.positions(snapshot, _places, _routes, CrowdPlan.hour_at(now, DAY_S), [], prev)


func _outside(scene: Dictionary) -> int:
	return COUNT - (scene["hidden"] as PackedByteArray).count(1)


func test_the_streets_empty_then_fill_again() -> void:
	var crowd := _crowd()
	var before := _outside(_look(crowd, "off", 0.0, RAISED))
	assert_gt(before, COUNT / 2)
	assert_between(_outside(_look(crowd, "warning", RAISED, RAISED + 15.0)), 1, before - 1)
	assert_eq(_outside(_look(crowd, "warning", RAISED, RAISED + 160.0)), 0, "all in")
	assert_eq(_outside(_look(crowd, "during", RAISED, RAISED + 3000.0)), 0)
	var over := RAISED + 3600.0
	assert_eq(_outside(_look(crowd, "off", over, over)), 0, "nobody is out at once")
	assert_between(_outside(_look(crowd, "off", over, over + 45.0)), 1, before - 1)
	var after := _look(crowd, "off", over, over + CrowdSnapshot.Alert.OVER_S - 1.0)
	assert_eq(after, _look(_crowd(), "off", 0.0, over + CrowdSnapshot.Alert.OVER_S - 1.0), "back to their day, as if nothing had been")


func test_nobody_jumps() -> void:
	for phase: Array in [["warning", 0.0], ["off", 3600.0]]:
		var crowd := _crowd()
		var from: float = RAISED + phase[1]
		var last := {}
		var jumps := 0
		for step in 500:
			var now := from + step * 0.4
			var scene := _look(crowd, phase[0], from, now)
			if not last.is_empty():
				for c in COUNT:
					if scene["hidden"][c] == 0 and last["hidden"][c] == 0:
						var way: Vector3 = scene["pos"][c] - last["pos"][c]
						jumps += 1 if Vector2(way.x, way.z).length() > CrowdScene.JUMP_M else 0
			last = scene
		assert_lt(jumps, 3, "%s: %d jumps" % [phase[0], jumps])


func test_the_server_sees_the_same_people_from_a_few_of_them() -> void:
	var now := RAISED + 20.0
	var whole := _look(_crowd(), "warning", RAISED, now)
	var few := _crowd()
	few.alert = CrowdSnapshot.Alert.of("warning", RAISED, -1.0, now)
	var only := PackedInt32Array(range(0, COUNT, 2))
	var part := CrowdScene.positions_of(only, few, _places, _routes, CrowdPlan.hour_at(now, DAY_S), [], whole["pos"], PackedInt32Array())
	for c in only:
		assert_eq(part["hidden"][c], whole["hidden"][c])
		assert_lt((part["pos"][c] as Vector3).distance_to(whole["pos"][c]), 3.0)
		if is_failing():
			return


func test_what_it_costs_once() -> void:
	var crowd := _crowd()
	crowd.size = 6000
	crowd.draw_cap = 6000
	CrowdScene.prepare(crowd, _places, _routes)
	crowd.alert = CrowdSnapshot.Alert.of("warning", RAISED, -1.0, RAISED)
	var started := Time.get_ticks_usec()
	crowd.prepare_runs(_places, _routes)
	var ms := (Time.get_ticks_usec() - started) / 1000.0
	print("[Alert] first runs of 6000 in %.0f ms, %d doors" % [ms, _routes.shelters.fronts.size()])
	assert_lt(ms, 6000.0)


func test_the_closest_door_round_the_walls() -> void:
	var made := CrowdRoutes.Shelters.of_layout(autofree(Node3D.new()), [], [])
	made._roads = [{ "points": PackedVector2Array([Vector2(-20.0, -20.0), Vector2(20.0, 20.0)]) }]
	# A house 10 m wide whose door looks to -z, and a wall in front of who comes from behind.
	made._boxes = [[Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)), Vector3(10.0, 2.0, 6.0)]]
	made._holes = [[Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, -3.0)), Vector3(1.2, 2.2, 0.4)]]
	made.build([], null)
	assert_eq(made.fronts.size(), 1)
	assert_lt(made.fronts[0].z, -4.0, "out of the house")
	assert_gt(made.insides[0].z, -3.0, "in it")
	var way: Dictionary = made.way_in(Vector3(0.0, 0.0, 10.0))
	var points: PackedVector3Array = way["points"]
	assert_eq(points[-1], made.insides[0])
	assert_between(float(way["cum"][-1]), 16.0, 28.0)
	for k in points.size() - 2:
		for i in 20:
			var at := points[k].lerp(points[k + 1], i / 20.0)
			assert_false(absf(at.x) < 5.0 and absf(at.z) < 3.0, "through the wall at %s" % at)
	var back: Dictionary = made.way_out(Vector3(0.0, 0.0, 10.0))
	assert_eq(back["points"][0], made.insides[0])


func test_they_go_indoors_near_where_they_were() -> void:
	var crowd := _crowd()
	_look(crowd, "warning", RAISED, RAISED + 20.0)
	var lengths: Array = []
	var stuck := 0
	for run: Array in crowd._runs:
		if run[2] != null:
			lengths.append(run[2].way["cum"][-1])
		elif run[1] == 0.0 and not CrowdPlan.at(crowd._profile(crowd._runs.find(run), _places, _routes), CrowdPlan.hour_at(run[0], DAY_S))["hidden"]:
			stuck += 1
	lengths.sort()
	print("[Alert] ways: median %.0f m, 90 %% %.0f m, longest %.0f m; %d without a door" % [lengths[lengths.size() / 2], lengths[int(lengths.size() * 0.9)], lengths[-1], stuck])
	assert_lt(lengths[lengths.size() / 2], 60.0)
	assert_lt(stuck, 5)


func _count(scene: Dictionary, what: CrowdPlan.Activity) -> int:
	return (scene["activity"] as PackedInt32Array).count(what)


func test_the_news_spreads_and_each_takes_it_their_own_way() -> void:
	var crowd := _crowd()
	var heard := func(after: float) -> int:
		var scene := _look(crowd, "warning", RAISED, RAISED + after)
		var n := 0
		for c in COUNT:
			if scene["activity"][c] >= CrowdPlan.Activity.ALARMED or scene["aim"][c].length() > 1.5:
				n += 1
		return n
	assert_eq(heard.call(-0.01), 0)
	var few: int = heard.call(0.8)
	var many: int = heard.call(2.0)
	var all: int = heard.call(4.3)
	print("[Alert] heard: %d after 0.8 s, %d after 2 s, %d after 4.3 s" % [few, many, all])
	assert_between(few, 1, all / 3)
	assert_gt(many, few * 2)
	assert_gt(all, many)
	var scene := _look(crowd, "warning", RAISED, RAISED + 3.0)
	for what: CrowdPlan.Activity in [CrowdPlan.Activity.ALARMED, CrowdPlan.Activity.STARTLED, CrowdPlan.Activity.FROZEN, CrowdPlan.Activity.URGING]:
		assert_gt(_count(scene, what), 20, "some of mood %d" % what)
	var later := _look(crowd, "warning", RAISED, RAISED + CrowdSnapshot.Alert.REACT_S + 0.1)
	var still := _count(later, CrowdPlan.Activity.ALARMED) + _count(later, CrowdPlan.Activity.FROZEN)
	assert_between(still, 1, COUNT / 50, "all have run but a few who linger")


func test_they_turn_to_the_storm() -> void:
	var crowd := _crowd()
	var storm := Vector3(0.6, 0.0, 0.8)
	crowd.alert = CrowdSnapshot.Alert.of("warning", RAISED, -1.0, RAISED + 4.0)
	crowd.alert.storm = storm
	var scene := CrowdScene.positions(crowd, _places, _routes, CrowdPlan.hour_at(RAISED + 4.0, DAY_S), [], PackedVector3Array())
	var towards := 0
	var looking := 0
	for c in COUNT:
		if scene["activity"][c] == CrowdPlan.Activity.ALARMED or scene["activity"][c] == CrowdPlan.Activity.FROZEN:
			looking += 1
			towards += 1 if (scene["face"][c] as Vector3).dot(storm) > 0.85 else 0
	assert_gt(looking, 50)
	assert_gt(float(towards) / looking, 0.7)


func test_they_wait_their_turn_at_the_doors() -> void:
	var crowd := CrowdSnapshot.new()
	crowd.identity_seed = "alert"
	crowd.size = 6000
	crowd.draw_cap = 6000
	crowd.day_s = DAY_S
	var waiting := 0
	var close := 0
	var there := 0
	for after: float in [14.0, 20.0]:
		var scene := _look(crowd, "warning", RAISED, RAISED + after)
		waiting += _count(scene, CrowdPlan.Activity.WAITING)
		for front: Vector3 in _routes.shelters.fronts:
			var by: Array = []
			for c in 6000:
				if scene["hidden"][c] == 0 and Vector2(scene["pos"][c].x - front.x, scene["pos"][c].z - front.z).length() < 6.0:
					by.append(scene["pos"][c])
			for a in by.size():
				there += 1
				for b in by.size():
					if a != b and Vector2(by[a].x - by[b].x, by[a].z - by[b].z).length() < 0.35:
						close += 1
						break
	var worst := 0.0
	for run: Array in crowd._runs:
		if run != null and run[2] != null:
			worst = maxf(worst, run[0] + run[1] - RAISED)
	print("[Alert] %d waiting; at the doors %d, %d on top of another; the last one in after %.0f s" % [waiting, there, close, worst])
	assert_gt(waiting, 100)
	assert_lt(float(close) / there, 0.15)
	assert_lt(worst, 150.0)


func test_some_fall_and_some_help() -> void:
	var crowd := CrowdSnapshot.new()
	crowd.identity_seed = "alert"
	crowd.size = 6000
	crowd.draw_cap = 6000
	crowd.day_s = DAY_S
	_look(crowd, "warning", RAISED, RAISED + 11.0)
	var falls := 0
	var helps := 0
	var c := -1
	var faller := -1
	for run: Variant in crowd._runs:
		c += 1
		if run == null or run[2] == null or (run[9] as Array).is_empty():
			continue
		if run[9][2] == CrowdPlan.Activity.FALLEN:
			falls += 1
			faller = c
		else:
			helps += 1
	print("[Alert] %d fall, %d help" % [falls, helps])
	assert_gt(falls, 20)
	assert_gt(helps, 5)
	# One of them: in step from the run to the ground and up again, never a jump.
	var run: Array = crowd._runs[faller]
	var hour := CrowdPlan.hour_at(RAISED, DAY_S)
	var last := Vector3.INF
	var beats := 0
	for k in 60:
		var time: float = run[9][0] - 1.0 + k * 0.08
		crowd.alert = CrowdSnapshot.Alert.of("warning", RAISED, -1.0, time)
		var plan := crowd.plan(faller, hour, _places, _routes)
		if last != Vector3.INF:
			assert_lt(last.distance_to(plan["pos"]), 0.45)
		last = plan["pos"]
		if plan.has("beat"):
			beats += 1
			assert_between(plan["beat"], 0.0, 1.0)
	assert_between(beats, 30, 36)


func test_nobody_runs_through_a_fence() -> void:
	var panels: Array = []
	for fence: Dictionary in LayoutFences.of(VILLAGE):
		var posts: PackedVector2Array = fence["points"]
		for k in posts.size() - 1:
			panels.append([posts[k], posts[k + 1]])
	assert_gt(panels.size(), 100)
	var tried := 0
	var through := 0
	# At several hours: where they stand is not the same.
	for hour: float in [8.0, 12.5, 19.5]:
		var crowd := _crowd()
		var raised := DAY_S * hour / 24.0
		_look(crowd, "warning", raised, raised + 20.0)
		for run: Array in crowd._runs:
			if run[2] == null:
				continue
			tried += 1
			if _crosses(run[2].way["points"], panels):
				through += 1
	print("[Alert] %d runs, %d through a fence" % [tried, through])
	assert_gt(tried, 500)
	assert_eq(through, 0)


func _crosses(points: PackedVector3Array, panels: Array) -> bool:
	for k in points.size() - 1:
		var a := Vector2(points[k].x, points[k].z)
		var b := Vector2(points[k + 1].x, points[k + 1].z)
		for panel: Array in panels:
			if Geometry2D.segment_intersects_segment(a, b, panel[0], panel[1]) != null:
				return true
	return false


## Pushed a hair, they were taken for walkers, who step to their right: they went round in small circles.
func test_those_who_stopped_stay_still() -> void:
	var crowd := CrowdSnapshot.new()
	crowd.identity_seed = "alert"
	crowd.size = 6000
	crowd.draw_cap = 6000
	crowd.day_s = DAY_S
	var last := PackedVector3Array()
	var went: Dictionary = {}  # citizen -> how far in all
	var looks := 0
	for i in 7:
		var scene := _look(crowd, "warning", RAISED, RAISED + 1.6 + i * 0.25, last)
		var pos: PackedVector3Array = scene["pos"]
		if i > 0:
			looks += 1
			for c in pos.size():
				if scene["activity"][c] >= CrowdPlan.Activity.ALARMED:
					went[c] = float(went.get(c, 0.0)) + pos[c].distance_to(last[c])
		last = pos
	var speeds: Array = went.values()
	speeds.sort()
	var median: float = speeds[speeds.size() / 2] / (looks * 0.25)
	print("[Alert] %d stopped, median %.2f m/s" % [speeds.size(), median])
	assert_gt(speeds.size(), 1000)
	assert_lt(median, 0.2)
