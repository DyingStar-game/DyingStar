extends GutTest
## TileResidency.prefetch_due: the tiles of a zone that is loading are asked for at once, then again every second, not at every sweep.
## PlanetTerrain._prefetch_zone: a worker asks for them, one task at a time.

const A := Vector2i(8192, 1)
const B := Vector2i(8192, 2)
const C := Vector2i(4096, 1)


func test_each_chunk_is_asked_for_at_once_then_every_second() -> void:
	var asked := {}
	assert_eq(TileResidency.prefetch_due(asked, [A, B], 0), [A, B], "at the first sweep, even at the game's first instant")
	assert_eq(TileResidency.prefetch_due(asked, [A, B], 125), [], "their tiles are on their way")
	assert_eq(TileResidency.prefetch_due(asked, [A, B, C], 250), [C], "a new one at once")
	assert_eq(TileResidency.prefetch_due(asked, [A, B, C], TileResidency.PREFETCH_AGAIN_MS), [A, B], "again, should a download have failed")
	assert_eq(TileResidency.prefetch_due(asked, [C], TileResidency.PREFETCH_AGAIN_MS + 125), [])
	assert_eq(asked.keys(), [C], "a chunk that came, or that no one wants any more, is forgotten")
	assert_eq(TileResidency.prefetch_due(asked, [A, C], TileResidency.PREFETCH_AGAIN_MS + 250), [A, C], "and asked for anew when it is wanted")


func _terrain(source: RemoteTileSource) -> PlanetTerrain:
	var data := PlanetData.new()
	data.export_nside = 64
	data.export_nside_min = 1
	data.chunk_heightmap_res = 8
	data.chunk_is_pyramid = true
	data.remote_source = source
	var terrain := PlanetTerrain.new()
	terrain.planet_data = data
	return terrain


func test_a_worker_asks_one_task_at_a_time() -> void:
	var source := RemoteTileSource.new()
	source.cache_root = "user://test_prefetch/"
	source.planet = "p"
	source.version = "v"
	source.base_url = "http://h"
	source.tile_res = 8
	source.nside_min = 1
	source.nside_max = 64
	source.fetcher = func(_url: String) -> Array: return [404, PackedByteArray()]
	var terrain := _terrain(source)
	source._mutex.lock()  # the worker's first question waits
	terrain._prefetch_zone([Vector2i(64, 1)])
	var task := terrain._prefetch_task
	assert_gt(task, -1, "the main thread does not look at the tiles itself")
	terrain._prefetch_zone([Vector2i(64, 1), Vector2i(64, 2)])
	assert_eq(terrain._prefetch_task, task, "no second task beside the first")
	assert_false(terrain._prefetch_asked.has(Vector2i(64, 2)), "and the new chunk is not taken for one asked for")
	source._mutex.unlock()
	while not WorkerThreadPool.is_task_completed(task):
		OS.delay_msec(1)
	terrain._prefetch_zone([Vector2i(64, 1), Vector2i(64, 2)])
	assert_true(terrain._prefetch_asked.has(Vector2i(64, 2)), "its turn comes at the next sweep")
	terrain._join_worker_tasks()
	assert_eq(terrain._prefetch_task, -1, "the terrain goes with its task joined")
	terrain.free()


func test_a_planet_that_does_not_stream_pays_nothing() -> void:
	var terrain := _terrain(null)
	terrain._prefetch_zone([Vector2i(64, 1)])
	assert_eq(terrain._prefetch_task, -1)
	terrain.free()
