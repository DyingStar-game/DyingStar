extends GutTest
## What is waited for before a planet goes (PlanetTerrain._join_worker_tasks): the tasks that run on its
## PlanetData and that nothing waited for.


## A profile being computed is waited for, thrown away, and its line set aside again: profiled anew if a
## terrain comes back to the planet.
func test_grade_profiles_being_computed_are_waited_for_and_set_aside() -> void:
	var data := PlanetData.new()
	var ran := [false]
	var road := {"feature_id": 7}
	var tiles := {12: true}
	data._grade_pending[7] = {"task_id": WorkerThreadPool.add_task(func() -> void: ran[0] = true),
			"result_ref": [null, 0], "road": road, "tiles": tiles}
	data.join_grade_jobs()
	assert_true(ran[0], "waited for")
	assert_true(data._grade_pending.is_empty())
	assert_eq(data._grade_starved, [{"road": road, "tiles": tiles}] as Array[Dictionary])
	assert_false(data._grade_stop, "the next profiles read the terrain again")


func test_the_line_bake_being_read_is_waited_for() -> void:
	var data := PlanetData.new()
	var ran := [false]
	data._bake_read_task = WorkerThreadPool.add_task(func() -> void: ran[0] = true)
	data.join_grade_jobs()
	assert_true(ran[0])
	assert_eq(data._bake_read_task, -1)


func test_nothing_running_is_nothing_to_wait_for() -> void:
	var data := PlanetData.new()
	data.join_grade_jobs()
	assert_true(data._grade_starved.is_empty())
