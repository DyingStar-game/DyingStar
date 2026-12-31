extends GutTest
## The crowds of several villages worked out at the same time, as a server with players in several villages does.

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
## The fewest worked out in two parts.
const COUNT := CrowdScene.PART + 1
## No village answers for this long (ms): they wait for each other. Not a limit on them all: they are two for each thread of the
## machine, and 160 of them took more than 20 s on the CI's 80 threads.
const STUCK_MS := 60000


func _crowd(village: int, count: int = COUNT) -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.identity_seed = "villages-%d" % village
	out.size = count
	out.draw_cap = count
	out.day_s = 90000.0
	return out


## More villages at once than the pool has workers, each waiting for parts of its own: the lock they shared, and their parts'
## low priority, left no worker for the parts and froze the game for good.
func test_more_villages_than_workers_all_get_their_answer() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	CrowdSeparation.warm()
	var crowds: Array[CrowdSnapshot] = []
	var alone: Array = []
	var viewer := [routes.node_at(3, 0.0)]
	for v in 3:
		crowds.append(_crowd(v))
		CrowdScene.prepare(crowds[v], places, routes)
		alone.append(CrowdScene.positions(crowds[v], places, routes, 19.5, viewer, PackedVector3Array(), PackedInt32Array(), viewer))
	var answers: Array = []
	var tasks: Array[int] = []
	for i in OS.get_processor_count() * 2:
		var answer: Array = []
		answers.append(answer)
		tasks.append(PerfTasks.add_task("test:village", func() -> void:
			answer.append(CrowdScene.positions(crowds[i % 3], places, routes, 19.5, viewer, PackedVector3Array(), PackedInt32Array(), viewer))))
	var since := Time.get_ticks_msec()
	var answered := 0
	while answered < tasks.size():
		var now_answered := tasks.filter(func(id: int) -> bool: return WorkerThreadPool.is_task_completed(id)).size()
		if now_answered > answered:
			answered = now_answered
			since = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - since > STUCK_MS:
			fail_test("the villages wait for each other: %d of %d answered" % [answered, tasks.size()])
			return
		await get_tree().process_frame
	for i in tasks.size():
		PerfTasks.wait(tasks[i], "test")
		assert_eq(answers[i][0], alone[i % 3], "the same as alone")


## A few citizens asked for first leave holes in the days: nobody may then look at them all from several threads.
func test_a_crowd_with_holes_is_not_ready() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var crowd := _crowd(9, 40)
	crowd.plan(0, 12.0, places, routes)
	crowd.plan(39, 12.0, places, routes)
	assert_false(crowd.has_days(places, routes))
	CrowdScene.prepare(crowd, places, routes)
	assert_true(crowd.has_days(places, routes))
	assert_true(crowd.is_prepared(places, routes))


func test_a_crowd_that_grows_keeps_the_days_it_had_and_asks_for_the_others() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var small := _crowd(9, 40)
	CrowdScene.prepare(small, places, routes)
	var same := _crowd(9, 40)
	same.adopt(small)
	assert_true(same.has_days(places, routes))
	var big := _crowd(9, 60)
	big.adopt(small)
	assert_false(big.has_days(places, routes))
	CrowdScene.prepare(big, places, routes)
	assert_true(big.has_days(places, routes))
