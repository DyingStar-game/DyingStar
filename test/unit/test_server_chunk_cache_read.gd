extends GutTest
## PlanetTerrain._server_submit_cache_read / _server_take_cache_read: a server reads its cached chunk
## collisions on ResourceLoader's threads and gives every read back. A ResourceLoader.load inside a
## WorkerThreadPool task (what it did before) never freed what it read on Godot 4.7.2: every chunk the
## server ever read stayed in memory with its Jolt mesh (heaptrack, server_memory_soak, 2026-12-02).

const PLANET := "test_chunk_cache_read"
const KEY := "hp_n8192_p214258545"

var _terrain: Node
var _cache: ChunkDiskCache


func before_each() -> void:
	_cache = ChunkDiskCache.new(PLANET, "v1", "user://test_prebaked_collision/")
	var shape := ConcavePolygonShape3D.new()
	var faces := PackedVector3Array()
	faces.resize(30000)  # ~350 KB: a leak of 40 reads would show
	for i in faces.size():
		faces[i] = Vector3(i % 7, i % 11, i % 13)
	shape.set_faces(faces)
	_cache.save_collision(KEY, 0, shape)
	_terrain = load("res://scenes/planet/planet_terrain.gd").new()
	_terrain._chunk_cache = _cache


func after_each() -> void:
	_terrain.free()
	_cache.clean_all_cache()


## Reads KEY once through the server's path; the entry once it has nothing left to run.
func _read_once() -> Dictionary:
	assert_true(_terrain._server_submit_cache_read(KEY, 214258545, 64), "the read is under way")
	var entry: Dictionary = _terrain._server_chunk_tasks[KEY]
	var deadline := Time.get_ticks_msec() + 10000
	while entry.has("read_path") and Time.get_ticks_msec() < deadline:
		if _terrain._server_take_cache_read(KEY, entry):
			break
		OS.delay_msec(1)
	if int(entry["task_id"]) >= 0:
		WorkerThreadPool.wait_for_task_completion(entry["task_id"])
	_terrain._server_chunk_tasks.erase(KEY)
	return entry


func test_the_cached_shape_is_read_and_prepared_off_the_main_thread() -> void:
	var entry := _read_once()
	assert_false(entry.has("read_path"), "collected")
	var shape := entry["result_ref"][0] as ConcavePolygonShape3D
	assert_not_null(shape, "the cached shape")
	assert_true(shape.backface_collision, "prepared on a worker (prepare_chunk_shape)")


func test_reads_give_back_what_they_read() -> void:
	_read_once()  # warm-up: first-use allocations
	var objects := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var memory := OS.get_static_memory_usage()
	for i in 40:
		_read_once()
	assert_lt(int(Performance.get_monitor(Performance.OBJECT_COUNT)) - objects, 5, "no shape left behind")
	if memory > 0:  # 0 on a release build, where Godot does not count it
		assert_lt(OS.get_static_memory_usage() - memory, 2 * 1024 * 1024, "~14 MB if the 40 reads leaked")


func test_an_evicted_read_is_collected_and_ends() -> void:
	assert_true(_terrain._server_submit_cache_read(KEY, 214258545, 64))
	var entry: Dictionary = _terrain._server_chunk_tasks[KEY]
	entry["evicted"] = true
	var deadline := Time.get_ticks_msec() + 10000
	var done := false
	while not done and Time.get_ticks_msec() < deadline:
		done = _terrain._server_take_cache_read(KEY, entry)
		OS.delay_msec(1)
	assert_true(done, "finished, nothing to prepare")
	assert_false(entry.has("read_path"), "collected all the same")
	assert_eq(int(entry["task_id"]), -1, "no task started")
