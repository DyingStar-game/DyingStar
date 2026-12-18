extends GutTest
## PerfTasks.wait / wait_group from the main thread while workers read meshes back. The RenderingServer answers a
## worker only when the main thread flushes its queue, so a main thread held in the pool's own wait never answers,
## and the game froze for good (2026-12-16, both cold starts with 4 CPUs). A return of that fault does not fail
## these tests: it hangs them.

## More tasks than the pool can run at once, whatever the machine: the last one starts only once others end.
const CROWD := 64


func _quad() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(1, 2, 3), Vector3(4, 5, 6), Vector3(7, 8, 9)])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func test_a_task_that_reads_a_mesh_back_is_answered() -> void:
	var mesh := _quad()
	var read := [0]
	var id: int = PerfTasks.add_task("test:read_back", func() -> void:
		read[0] = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size())
	assert_eq(PerfTasks.wait(id, "test"), OK)
	assert_eq(read[0], 3, "the worker got its arrays")


func test_a_task_queued_behind_read_backs_gets_its_turn() -> void:
	var mesh := _quad()
	var ids: Array[int] = []
	for i in CROWD:
		ids.append(PerfTasks.add_task("test:crowd", func() -> void: mesh.surface_get_arrays(0)))
	var ran := [false]
	var last: int = PerfTasks.add_task("test:last", func() -> void: ran[0] = true)
	assert_eq(PerfTasks.wait(last, "test"), OK)
	assert_true(ran[0], "the task behind the crowd ran")
	for id in ids:
		assert_eq(PerfTasks.wait(id, "test"), OK)


func test_a_group_that_reads_meshes_back_is_answered() -> void:
	var mesh := _quad()
	var mutex := Mutex.new()
	var sum := [0]
	var id: int = PerfTasks.add_group_task("test:group_read_back", func(_i: int) -> void:
		var count: int = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size()
		mutex.lock()
		sum[0] += count
		mutex.unlock(), CROWD)
	PerfTasks.wait_group(id, "test")
	assert_eq(sum[0], 3 * CROWD)


## Tasks that hold every place the pool has for them until [param gate] is posted [constant CROWD] times: what is
## queued behind them does not start. Returns their ids once the pool is full.
func _hold_the_pool(gate: Semaphore) -> Array[int]:
	var ids: Array[int] = []
	for i in CROWD:
		ids.append(PerfTasks.add_task("test:hold", gate.wait))
	OS.delay_msec(50)
	return ids


func _let_go(gate: Semaphore, ids: Array[int]) -> void:
	for i in CROWD:
		gate.post()
	for id in ids:
		PerfTasks.wait(id, "test")


## The running tasks wait for the main thread, the main thread for a task queued behind them: the game froze for
## good (2026-12-16, 2 CPUs, as the intro was made). Waited for, a claimable one is done by the main thread.
func test_a_claimable_task_no_worker_started_is_done_by_the_main_thread() -> void:
	var gate := Semaphore.new()
	var held := _hold_the_pool(gate)
	var by: Array[int] = []
	var id: int = PerfTasks.add_claimable_task("test:claimed", func() -> void: by.append(OS.get_thread_caller_id()))
	assert_eq(PerfTasks.wait(id, "test"), OK)
	assert_eq(by, [OS.get_main_thread_id()] as Array[int], "done here, the pool still held")
	assert_false(PerfTasks._claims.has(id) or PerfTasks._unjoined.has(id), "nothing kept of it")
	_let_go(gate, held)
	# Its turn in the pool comes now: not done twice, and the pool's own record of it released.
	while not WorkerThreadPool.is_task_completed(id):
		OS.delay_msec(1)
	assert_eq(by.size(), 1, "done once")
	PerfTasks.wait(PerfTasks.add_claimable_task("test:next", func() -> void: pass), "test")
	assert_false(PerfTasks._done_here.has(id), "released")


func test_a_claimable_task_a_worker_started_is_waited_for() -> void:
	var started := Semaphore.new()
	var by: Array[int] = []
	var id: int = PerfTasks.add_claimable_task("test:started", func() -> void:
		started.post()
		OS.delay_msec(30)
		by.append(OS.get_thread_caller_id()))
	started.wait()
	assert_eq(PerfTasks.wait(id, "test"), OK)
	assert_eq(by.size(), 1, "done once")
	assert_ne(by[0], OS.get_main_thread_id(), "by the worker that had it")


## The pool answers "not completed" for ever of a task already waited for: the wait must not poll it.
func test_waiting_twice_comes_back() -> void:
	var id: int = PerfTasks.add_task("test:twice", func() -> void: pass)
	assert_eq(PerfTasks.wait(id, "test"), OK)
	assert_eq(PerfTasks.wait(id, "test"), ERR_INVALID_PARAMETER)
	assert_engine_error("Invalid Task ID")


func test_nothing_is_kept_of_a_task_waited_for() -> void:
	var before: int = PerfTasks._unjoined.size()
	var id: int = PerfTasks.add_task("test:kept", func() -> void: pass)
	var group: int = PerfTasks.add_group_task("test:kept_group", func(_i: int) -> void: pass, 4)
	assert_eq(PerfTasks._unjoined.size(), before + 2)
	PerfTasks.wait(id, "test")
	PerfTasks.wait_group(group, "test")
	assert_eq(PerfTasks._unjoined.size(), before)


func test_a_thread_that_reads_a_mesh_back_is_answered() -> void:
	var mesh := _quad()
	var read := [0]
	var thread: Thread = PerfTasks.start_thread("test:thread", func() -> void:
		read[0] = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size())
	PerfTasks.wait_thread(thread)
	assert_eq(read[0], 3, "the thread got its arrays")
	assert_false(thread.is_started(), "joined")
	PerfTasks.wait_thread(thread)  # joined already, or never started: nothing to wait for
	PerfTasks.wait_thread(null)


## A noise texture is finished by the main thread only, which is held here: the loading thread must not wait for it
## (2026-12-17, the game left while the biomes were being read). The fault hangs this test.
func test_a_thread_that_loads_what_the_main_thread_must_finish_is_answered() -> void:
	var path := "user://test_waitable_load.tres"
	var made := NoiseTexture2D.new()
	made.noise = FastNoiseLite.new()
	ResourceSaver.save(made, path)
	made = null
	var loaded: Array = [null]
	var thread: Thread = PerfTasks.start_thread("test:load", func() -> void: loaded[0] = PerfTasks.load_waitable(path))
	PerfTasks.wait_thread(thread)
	assert_true(loaded[0] is NoiseTexture2D)
	await wait_process_frames(2)
	assert_eq(ResourceLoader.load_threaded_get_status(path), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "ended since")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## A load nobody wants any more is let go of when it ends, and the game does not quit under it.
func test_a_load_left_is_collected_later() -> void:
	var path := "res://assets/_universe/environment/terrain/road_corundum_melted_side.tres"
	for quitting: bool in [false, true]:
		ResourceLoader.load_threaded_request(path, "", false, ResourceLoader.CACHE_MODE_IGNORE)
		PerfTasks.leave_load(path)
		assert_eq(PerfTasks._loads_left.size(), 1, "not waited for")
		if quitting:
			PerfTasks.join_lasting_threads()
		else:
			await wait_until(func() -> bool: return PerfTasks._loads_left.is_empty(), 10.0)
		assert_true(PerfTasks._loads_left.is_empty())
		assert_eq(ResourceLoader.load_threaded_get_status(path), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "let go of")


## The same, the main thread held by what the loading thread has locked (another planet's biomes).
func test_a_lock_held_by_a_loading_thread_is_got() -> void:
	var mutex := Mutex.new()
	var held := Semaphore.new()
	var thread: Thread = PerfTasks.start_thread("test:locked_load", func() -> void:
		mutex.lock()
		held.post()
		PerfTasks.load_waitable("res://assets/_universe/environment/terrain/lake_surface.tres")
		mutex.unlock())
	held.wait()
	PerfTasks.lock_serving(mutex)
	mutex.unlock()
	PerfTasks.wait_thread(thread)
	assert_false(thread.is_started())


## The terrain keeps the thread in the very array its action writes to: joined, it must let go of it, or no chunk's
## mesh would ever be freed.
func test_a_joined_thread_lets_go_of_its_action() -> void:
	assert_null(_saved_then_dropped().get_ref(), "freed with its array")


func _saved_then_dropped() -> WeakRef:
	var mesh := _quad()
	var result: Array = [mesh, null]
	result[1] = PerfTasks.start_thread("test:cycle", func() -> void: result[0].surface_get_arrays(0))
	PerfTasks.wait_thread(result[1])
	return weakref(mesh)


## More threads reading back than the pool has workers: the engine's own waits, which answer no read-back, still
## find a worker. WorkerThreadPool's wait stands for them here (it hangs when the pool is held).
func test_threads_reading_back_leave_the_pool_free() -> void:
	var mesh := _quad()
	var threads: Array[Thread] = []
	for i in CROWD:
		threads.append(PerfTasks.start_thread("test:crowd", func() -> void: mesh.surface_get_arrays(0)))
	var ran := [0]
	var group := WorkerThreadPool.add_group_task(func(_i: int) -> void: ran[0] = 1, 1, -1, true)
	WorkerThreadPool.wait_for_group_task_completion(group)
	assert_eq(ran[0], 1)
	for thread in threads:
		PerfTasks.wait_thread(thread)


## A chunk's cache file is written off the pool: write_mesh_pending called inside a pool task is the freeze above.
func test_the_terrain_saves_its_meshes_off_the_pool() -> void:
	var source := FileAccess.get_file_as_string("res://scenes/planet/planet_terrain.gd")
	var lines := source.split("\n")
	var calls := 0
	for i in lines.size():
		if "write_mesh_pending(" in lines[i].get_slice("#", 0):
			calls += 1
			assert_string_contains(lines[i - 1], "PerfTasks.start_thread(")
	assert_gt(calls, 0, "the save is still made there")


## Nova's images and models are read back off the pool too, and a massif's tiles, which ask for the ground's colour on
## pool workers, wait for those images: three tiles and the models held the four workers of a small machine
## (2026-12-17).
func test_nova_reads_its_images_and_models_off_the_pool() -> void:
	var body := FileAccess.get_file_as_string("res://scenes/planet/nova/nova_body.gd")
	assert_string_contains(body, "PerfTasks.start_lasting_thread(\"nova:read_descs\"")
	assert_string_contains(body, "PerfTasks.start_lasting_thread(\"nova:textures\"")
	var field := FileAccess.get_file_as_string("res://scenes/planet/volcano/dm_fine_field.gd")
	assert_string_contains(field, "nova.means_ready")


## The pool's own waits, in a script of the game, are the fault above waiting to come back.
func test_the_game_waits_through_perf_tasks() -> void:
	var found: PackedStringArray = []
	for dir: String in ["res://scenes", "res://levels", "res://ui"]:
		_raw_waits(dir, found)
	assert_eq(found, PackedStringArray(), "wait through PerfTasks.wait / wait_group")


func _raw_waits(dir: String, found: PackedStringArray) -> void:
	for sub: String in DirAccess.get_directories_at(dir):
		_raw_waits(dir.path_join(sub), found)
	for file: String in DirAccess.get_files_at(dir):
		var path := dir.path_join(file)
		if not file.ends_with(".gd") or path == "res://scenes/globals/perf_tasks.gd":
			continue
		var line_no := 0
		for line: String in FileAccess.get_file_as_string(path).split("\n"):
			line_no += 1
			if "WorkerThreadPool.wait_for_" in line.get_slice("#", 0):
				found.append("%s:%d" % [path, line_no])
