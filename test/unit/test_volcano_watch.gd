extends GutTest
## The volcanoes out of reach cost nothing: a planet's approach holds 50-90 of them, VolcanoPlume.MAX_FULL are
## drawn and VolcanoSound.VOICES heard, and the others have no frame code until the camera comes near
## (volcano_watch.gd). The fine ground asks its worker again in proportion to the tiles it wants (DmFineField).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_volcano_watch.gd

const VolcanoSoundScript := preload("res://scenes/audio/volcano/volcano_sound.gd")
const SOUNDS_PATH := "res://scenes/audio/volcano/volcano_sounds.tres"
const RADIUS := 6356000.0
const COUNT := 75
## Gap between two volcanoes of the row (m).
const GAP_M := 10000.0

var _root: Node3D
var _cam: Camera3D


## A relief whose every tile holds some ground: the quadtree alone.
class FlatRelief:
	extends DmFineField.Relief

	func touches(_x0: float, _y0: float, _size: float, _within := false) -> bool:
		return true


## A massif whose record is still downloading (names < 0), then known to cover everything.
class LateMassif:
	extends DmFineField.Relief
	var names := -1

	func _pack_tile_names(_x: float, _y: float) -> int:
		return names

	func mask_at(_x: float, _y: float) -> float:
		return 1.0


func before_each() -> void:
	_root = Node3D.new()
	add_child_autofree(_root)
	_cam = Camera3D.new()
	_root.add_child(_cam)
	_cam.make_current()


func _data() -> PlanetData:
	var pd := PlanetData.new()
	pd.planet_name = "volcano_watch"
	pd.radius = RADIUS
	return pd


## COUNT volcanoes in a row along +X, GAP_M apart, the first at the origin, each with its sound.
func _row() -> Array[VolcanoPlume]:
	var out: Array[VolcanoPlume] = []
	var data := _data()
	for k in COUNT:
		var v := VolcanoRelief.prepare(VolcanoRelief.debug_record("stratovolcano", Vector2(0.1 * k, 0.0), {"seed": k}))
		v.name = "v%d" % k
		var plume := VolcanoPlume.create(data, v, v.c * RADIUS)
		var holder := Node3D.new()
		holder.position = Vector3(GAP_M * k, 0.0, 0.0)
		holder.add_child(plume)
		var sound: VolcanoSound = VolcanoSoundScript.new()
		sound.name = "Sound"
		sound.sounds = load(SOUNDS_PATH)
		sound._plume = plume
		holder.add_child(sound)
		_root.add_child(holder)
		out.append(plume)
	return out


func _sound_of(plume: VolcanoPlume) -> VolcanoSound:
	return plume.get_parent().get_node("Sound") as VolcanoSound


## The volcanoes of the row with a frame code running, plume or sound.
func _awake(row: Array[VolcanoPlume], sounds: bool) -> Array[int]:
	var out: Array[int] = []
	for k in row.size():
		if (_sound_of(row[k]) as Node if sounds else row[k] as Node).is_processing():
			out.append(k)
	return out


func _settle(seconds: float = 0.6) -> void:
	await wait_seconds(seconds)


func test_volcanoes_out_of_reach_have_no_frame_code() -> void:
	_cam.position = Vector3(0.0, VolcanoPlume.MAX_VIEW_M * 4.0, 0.0)
	var row := _row()
	await _settle()
	assert_eq(_awake(row, false), [] as Array[int], "no plume runs")
	assert_eq(_awake(row, true), [] as Array[int], "no sound runs")
	for plume: VolcanoPlume in row:
		assert_false(_sound_of(plume)._ash.is_processing(), "nor any ash fall")
		assert_false(plume._box.visible, "nor is any smoke drawn")


func test_the_nearest_ones_wake_and_the_ones_left_behind_rest() -> void:
	_cam.position = Vector3(0.0, VolcanoPlume.MAX_VIEW_M * 4.0, 0.0)
	var row := _row()
	await _settle()
	_cam.position = Vector3(0.0, 2000.0, 0.0)
	await _settle()
	assert_eq(_awake(row, false), [0, 1, 2] as Array[int], "the three nearest are drawn")
	assert_eq(_awake(row, true), [0, 1, 2] as Array[int], "and heard")
	assert_eq(VolcanoPlume.nearest(), row[0])
	_cam.position = Vector3(GAP_M * 40.2, 2000.0, 0.0)
	await _settle(1.5)
	assert_eq(_awake(row, false), [39, 40, 41] as Array[int], "three others once there")
	assert_eq(_awake(row, true), [39, 40, 41] as Array[int], "the first ones fell silent")
	assert_eq(VolcanoPlume.nearest(), row[40])


func test_a_volcano_that_leaves_gives_its_place() -> void:
	_cam.position = Vector3(0.0, 2000.0, 0.0)
	var row := _row()
	await _settle()
	row[0].get_parent().free()
	row.remove_at(0)
	await _settle()
	assert_eq(_awake(row, false), [0, 1, 2] as Array[int], "the fourth took the place")


func test_every_drawn_plume_may_be_heard() -> void:
	# A sound wakes with its plume only: the plumes drawn must hold the ones heard.
	assert_lte(VolcanoSoundScript.VOICES, VolcanoPlume.MAX_FULL)
	var sounds: VolcanoSoundSet = load(SOUNDS_PATH)
	assert_lte(maxf(sounds.explosion_range_m, sounds.rumble_range_m), VolcanoPlume.MAX_VIEW_M)


func test_a_sound_rests_only_once_everything_has_died_away() -> void:
	_cam.position = Vector3(0.0, 2000.0, 0.0)
	var row := _row()
	await _settle()
	var sound := _sound_of(row[0])
	sound._quake_len = 2.0
	sound._quake_age = 0.0
	sound._ash.level = 0.5
	_cam.position = Vector3(0.0, VolcanoPlume.MAX_VIEW_M * 4.0, 0.0)
	await _settle()
	assert_true(sound.is_processing(), "the quake still shakes, the ash still fades")
	sound._quake_age = 10.0
	sound._ash.level = 0.0
	sound._ash._envelope = 0.0
	await _settle()
	assert_false(sound.is_processing(), "then nothing is left to do")


func _field() -> DmFineField:
	var rel := FlatRelief.new()
	rel.key = "flat"
	rel.data = _data()
	return autofree(DmFineField.build(rel, StandardMaterial3D.new())) as DmFineField


func test_the_fine_ground_looks_again_in_proportion_to_its_tiles() -> void:
	assert_eq(DmFineField.refresh_step(DmFineField.LEVELS.size() - 1), DmFineField.REFRESH_M, "underfoot: as before")
	assert_eq(DmFineField.refresh_step(0), 1536.0, "where only the coarsest tiles are wanted")
	var field := _field()
	var ground := {}
	field._collect_wanted(ground, Vector2.ZERO, 0.0, {})
	assert_eq(ground.step, DmFineField.REFRESH_M)
	assert_false(ground.same)
	var high := {}
	field._collect_wanted(high, Vector2.ZERO, 300000.0, ground.wanted)
	assert_eq(high.step, 1536.0)
	assert_false(high.same)
	assert_gt((high.wanted as Dictionary).size(), 0, "the massif is still drawn from up there")
	var again := {}
	field._collect_wanted(again, Vector2(50.0, 0.0), 300000.0, high.wanted)
	assert_true(again.same, "the same tiles a little further on")


func test_a_late_look_changes_a_tile_by_the_same_share_at_every_level() -> void:
	for level in DmFineField.LEVELS.size() - 1:
		var size: float = DmFineField.LEVELS[level][0]
		assert_lt(DmFineField.refresh_step(level) / (DmFineField.SPLIT * size), 0.05, "level %d" % level)


func test_a_relief_out_of_reach_could_not_want_a_tile() -> void:
	var v := VolcanoRelief.prepare(VolcanoRelief.debug_record("cinder_cone", Vector2(10.0, 5.0),
			{"seed": 914, "relief": VolcanoRelief.RELIEF_DM}))
	if v.dm == null or v.native == null:
		pending("no C# assembly")
		return
	var rel: DmFineField.Relief = DmFineField.relief_of_volcano(_data(), v)
	var field: DmFineField = autofree(DmFineField.build(rel, StandardMaterial3D.new()))
	var rested := 0
	for km in range(60, 200, 3):
		for turn in 8:
			var at: Vector2 = Vector2.from_angle(TAU * turn / 8.0) * km * 1000.0
			var eye := rel.dir_at(at.x, at.y) * RADIUS
			var out := {}
			field._collect_wanted(out, rel.plane_of(eye), 0.0, {})
			if rel.out_of_reach(eye):
				rested += 1
				assert_eq((out.wanted as Dictionary).size(), 0, "a tile wanted at %d km, at rest" % km)
	assert_gt(rested, 100, "the far ones do rest")
	assert_false(rel.out_of_reach(v.c * RADIUS), "over the volcano")
	assert_true(rel.out_of_reach(-v.c * RADIUS), "from the other side of the planet")


func test_a_massif_still_downloading_is_asked_again() -> void:
	var rel := LateMassif.new()
	rel.key = "late"
	rel.zone_key = "late"
	rel.data = _data()
	var field: DmFineField = autofree(DmFineField.build(rel, StandardMaterial3D.new()))
	var out := {}
	field._collect_wanted(out, Vector2.ZERO, 300000.0, {})
	assert_eq((out.wanted as Dictionary).size(), 0)
	assert_true(out.unanswered, "no answer is not a no")
	rel.names = 1
	field._collect_wanted(out, Vector2.ZERO, 300000.0, {})
	assert_gt((out.wanted as Dictionary).size(), 0, "nothing was remembered: the massif is there")
	assert_false(out.unanswered)
	rel._touch.clear()
	rel.names = 0
	field._collect_wanted(out, Vector2.ZERO, 300000.0, {})
	assert_eq((out.wanted as Dictionary).size(), 0, "a tile that names no massif holds none of it")
	assert_false(out.unanswered)


func _terrain_with_row(data: PlanetData) -> PlanetTerrain:
	var terrain: PlanetTerrain = autofree(PlanetTerrain.new())
	terrain.planet_data = data
	for k in COUNT:
		var v := VolcanoRelief.prepare(VolcanoRelief.debug_record("stratovolcano", Vector2(2.0 * k, 0.0), {"seed": k}))
		terrain._volcano_nodes[k] = {"node": null, "chunks": {}, "vol": v, "fx": true, "nothing": false}
	return terrain


func test_only_the_volcanoes_near_the_eye_are_built() -> void:
	var data := _data()
	var terrain := _terrain_with_row(data)
	# 2 degrees apart: 222 km. From the first one's summit, only the next is within BUILD_M (375 km).
	var first: Vector3 = (terrain._volcano_nodes[0]["vol"] as VolcanoRelief.Volcano).c
	terrain._look_at_volcanoes(first * RADIUS)
	assert_eq(terrain._volcano_build_queue.keys(), [0, 1])
	# Very high above it: its fine ground is still drawn, the others are out of sight.
	terrain._volcano_build_queue.clear()
	terrain._look_at_volcanoes(first * (RADIUS + 2000000.0))
	assert_eq(terrain._volcano_build_queue.keys(), [0])
	# Gone to the other end of the row: what waited is forgotten, what was built is freed.
	var node := Node3D.new()
	_root.add_child(node)
	terrain._volcano_nodes[1]["node"] = node
	var last: Vector3 = (terrain._volcano_nodes[COUNT - 1]["vol"] as VolcanoRelief.Volcano).c
	terrain._look_at_volcanoes(last * RADIUS)
	assert_false(terrain._volcano_build_queue.has(0))
	assert_true(node.is_queued_for_deletion(), "left behind: freed")
	assert_null(terrain._volcano_nodes[1]["node"])
	# And back: built again.
	terrain._look_at_volcanoes(first * RADIUS)
	assert_true(terrain._volcano_build_queue.has(1))


func test_a_volcano_is_built_before_it_can_be_seen_and_kept_a_little_longer() -> void:
	var v := VolcanoRelief.prepare(VolcanoRelief.debug_record("stratovolcano", Vector2.ZERO, {"seed": 1}))
	assert_gt(VolcanoFeatures.BUILD_M, VolcanoPlume.MAX_VIEW_M, "before its smoke is drawn")
	assert_gt(VolcanoFeatures.BUILD_UNDER_M, DmFineField.FAR_M + 1.42 * float(DmFineField.LEVELS[0][0]) + 20000.0,
			"before its fine ground is")
	var limit := v.c * (RADIUS + VolcanoFeatures.BUILD_M * 1.1)
	var aside := Vector3(limit.x, limit.y, limit.z) + v.c.cross(Vector3.UP).normalized() * 400000.0
	assert_false(VolcanoFeatures.in_reach(v, aside, RADIUS, false))
	assert_false(VolcanoFeatures.in_reach(v, v.c * RADIUS * -1.0, RADIUS, true), "the other side of the planet")
	var edge := v.c.rotated(v.c.cross(Vector3.UP).normalized(), VolcanoFeatures.BUILD_M * 1.1 / RADIUS) * RADIUS
	assert_false(VolcanoFeatures.in_reach(v, edge, RADIUS, false), "not built yet there")
	assert_true(VolcanoFeatures.in_reach(v, edge, RADIUS, true), "but kept there")


func test_no_authored_lake_is_hidden() -> void:
	var before := LavaSettings.simulated_craters
	LavaSettings.simulated_craters = false
	var v := VolcanoRelief.prepare(VolcanoRelief.debug_record("stratovolcano", Vector2.ZERO, {"has_lava_lake": 1}))
	assert_true(VolcanoFeatures.in_reach(v, v.c * RADIUS * 3.0, RADIUS, false))
	LavaSettings.simulated_craters = before


## A planet left while its fine tiles are queued behind other work: none of them is built, nor waited for.
func test_a_field_left_builds_no_queued_tile() -> void:
	var field: DmFineField = autofree(DmFineField.new())
	var gate := Semaphore.new()
	var held: Array[int] = []
	for i in 64:
		held.append(PerfTasks.add_task("test:hold", gate.wait))
	OS.delay_msec(50)
	var tile := {"dead": false, "task": true}
	tile.job = PerfTasks.add_claimable_task("dm:fine_tile", field._build_tile.bind(tile, 0.0, 0.0, 0))
	field._tiles["0_0_0"] = tile
	field._collect_task = PerfTasks.add_claimable_task("dm:collect",
			field._collect_wanted.bind({}, Vector2.ZERO, 0.0, {}))
	field._exit_tree()  # with the pool held, a wait for the tasks' turn would never come back
	assert_false(tile.has("job"))
	assert_eq(field._collect_task, -1)
	for i in held.size():
		gate.post()
	for id in held:
		PerfTasks.wait(id, "test")
