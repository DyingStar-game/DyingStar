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
