extends GutTest
## LaneLoader: with few processor threads the chunks' files are read beside the worker pool, never by it.

const LaneLoader := preload("res://scenes/globals/lane_loader.gd")
const DIR := "user://test_lane_loader"


func before_each() -> void:
	LaneLoader.processors = 4
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	LaneLoader.processors = OS.get_processor_count()
	for file: String in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(file))
	DirAccess.remove_absolute(DIR)


func _files(n: int) -> PackedStringArray:
	var out: PackedStringArray = []
	for i in n:
		var res := Curve.new()
		res.resource_name = "curve %d" % i
		out.append(DIR.path_join("c%d.res" % i))
		ResourceSaver.save(res, out[i])
	return out


func _idle() -> bool:
	return LaneLoader._lanes == 0


func test_every_file_asked_for_is_read_and_let_go_of() -> void:
	var paths := _files(20)
	for path in paths:
		assert_eq(LaneLoader.request(path, ResourceLoader.CACHE_MODE_IGNORE), OK)
		assert_ne(LaneLoader.status(path), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE)
	assert_between(LaneLoader._lanes, 0, LaneLoader.LANES)
	await wait_until(_idle, 10.0)
	var refs: Array[WeakRef] = []
	for i in paths.size():
		assert_eq(LaneLoader.status(paths[i]), ResourceLoader.THREAD_LOAD_LOADED)
		var res := LaneLoader.take(paths[i])
		assert_eq(res.resource_name, "curve %d" % i)
		refs.append(weakref(res))
		assert_eq(LaneLoader.status(paths[i]), ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "taken")
	await wait_process_frames(2)
	assert_eq(refs.filter(func(r: WeakRef) -> bool: return r.get_ref() != null).size(), 0, "nothing kept in memory")


## The freeze itself: every worker held, the reads still end.
func test_the_files_are_read_with_every_worker_held() -> void:
	var release := Semaphore.new()
	var held: Array[int] = []
	for i in 64:
		held.append(WorkerThreadPool.add_task(release.wait))
	var path := _files(1)[0]
	LaneLoader.request(path, ResourceLoader.CACHE_MODE_IGNORE)
	await wait_until(func() -> bool: return LaneLoader.status(path) == ResourceLoader.THREAD_LOAD_LOADED, 5.0)
	assert_not_null(LaneLoader.take(path))
	for id in held:
		release.post()
	for id in held:
		WorkerThreadPool.wait_for_task_completion(id)


func test_a_file_left_is_forgotten_whenever_it_is_left() -> void:
	var paths := _files(12)
	for path in paths:
		LaneLoader.request(path, ResourceLoader.CACHE_MODE_IGNORE)
	for path in paths:
		LaneLoader.leave(path)
	await wait_until(_idle, 10.0)
	assert_true(LaneLoader._status.is_empty() and LaneLoader._read.is_empty() and LaneLoader._left.is_empty())


func test_a_file_that_is_not_there_is_refused() -> void:
	assert_ne(LaneLoader.request(DIR.path_join("none.res")), OK)
	assert_true(LaneLoader._status.is_empty())


func test_bigger_machines_read_on_the_pool() -> void:
	LaneLoader.processors = LaneLoader.POOL_MIN_THREADS
	var path := _files(1)[0]
	assert_eq(LaneLoader.request(path, ResourceLoader.CACHE_MODE_IGNORE), OK)
	assert_true(LaneLoader._status.is_empty(), "ResourceLoader's own")
	await wait_until(func() -> bool: return LaneLoader.status(path) == ResourceLoader.THREAD_LOAD_LOADED, 5.0)
	assert_not_null(LaneLoader.take(path))
