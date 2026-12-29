extends GutTest
## A height read within half a texel of its tile's border blends the tile across it. While that one is on its way the
## reading is not final: what is laid from it waits (a line's profile, a chunk's ground), or two machines that got
## their tiles in another order keep two grounds. Measured on tarsis_3: ten lines, up to 1.3 m (2026-12-23).
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_tile_border_wait.gd -gexit

const FakeTileCache := preload("res://test/unit/fake_tile_cache.gd")
const CACHE := "user://test_border_wait/"
const RES := 8
const NSIDE := 8
## Four sisters of level NSIDE, pruned: read from their parent.
const PARENT := 25

var _bytes := {}


func after_all() -> void:
	RemoteTileSource._remove_tree(CACHE)


## Another height a tile, the levels 4 and 8 published; [param pruned] are not.
func _planet(pruned: Array[Vector2i]) -> PlanetData:
	_bytes = {}
	for ns: int in [4, NSIDE]:
		for ip in 12 * ns * ns:
			if not pruned.has(Vector2i(ip, ns)):
				_bytes[Vector2i(ip, ns)] = FakeTileCache.flat_u16(RES, 0.2 + 0.6 * float((ip * 37) % 101) / 101.0)
	var pd := PlanetData.new()
	pd.planet_name = "border"
	pd.export_nside = NSIDE
	pd.export_nside_min = 4
	pd.chunk_heightmap_res = RES
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = CACHE  # read tile by tile
	pd.radius = 20000.0
	pd.max_height = 100.0
	pd.remote_source = FakeTileCache.make(CACHE, "border", RES, 4, NSIDE, _bytes)
	return pd


## Takes the tile off the disk (still published), or brings it back.
func _put(pd: PlanetData, tile: Vector2i, here: bool) -> void:
	var path := pd.remote_source.tile_cache_path(tile.y, tile.x)
	if here:
		AtomicFile.write_buffer(path, FakeTileCache.envelope(_bytes[tile]))
	else:
		DirAccess.remove_absolute(path)


## A direction of tile ([param ip], NSIDE) at a hundredth of a texel of its east border.
func _by_the_border(ip: int) -> Vector3:
	var grid := HEALPix.get_pixel_grid(NSIDE, ip, RES * 100)
	var east: int = HEALPix.get_neighbors_nest(NSIDE, ip)["E"]
	var to := HEALPix.pix2vec_nest(NSIDE, east)
	var best := Vector3.ZERO
	for d: Vector3 in [grid[RES * 50][1], grid[RES * 50][RES * 100 - 1], grid[1][RES * 50], grid[RES * 100 - 1][RES * 50]]:
		if d.dot(to) > best.dot(to):
			best = d
	return best


func test_a_height_blended_with_a_tile_on_its_way_says_so() -> void:
	var ip := 100
	var across := Vector2i(int(HEALPix.get_neighbors_nest(NSIDE, ip)["E"]), NSIDE)
	var dir := _by_the_border(ip)
	assert_eq(HEALPix.vec2pix_nest(NSIDE, dir), ip)
	var whole := _planet([])
	var final_h: float = whole.grade_height_sampler().call(dir)
	var pd := _planet([])
	_put(pd, across, false)
	var frame := pd.make_tile_frame()
	pd.climb_reset()
	var early: float = pd.grade_height_sampler(frame).call(dir)
	assert_ne(early, final_h, "its own edge stood in for the tile across")
	assert_eq(frame.awaited, [across] as Array[Vector2i])
	assert_gt(pd.climb_count(), 0, "a chunk built from it is not kept on disk")
	assert_eq(pd.height_ready_at(dir), 0, "nor is anything put down there")
	assert_eq(pd.height_ready_at(HEALPix.pix2vec_nest(NSIDE, ip)), 1, "away from the border nothing is missing")
	assert_gt(pd.remote_source.stat_requested, 0, "and the tile is asked for")
	_put(pd, across, true)
	assert_eq(pd.height_ready_at(dir), 1)
	frame = pd.make_tile_frame()
	assert_eq(pd.grade_height_sampler(frame).call(dir), final_h)
	assert_true(frame.awaited.is_empty())


func test_a_tile_pruned_or_lost_is_not_waited_for() -> void:
	var ip := 100
	var across := Vector2i(int(HEALPix.get_neighbors_nest(NSIDE, ip)["E"]), NSIDE)
	var pd := _planet([across])
	var frame := pd.make_tile_frame()
	pd.grade_height_sampler(frame).call(_by_the_border(ip))
	assert_true(frame.awaited.is_empty(), "never published: every machine reads the same without it")
	pd = _planet([])
	_put(pd, across, false)
	pd.remote_source._misses[pd.remote_source.tile_url(NSIDE, across.x)] = true
	assert_eq(pd.height_ready_at(_by_the_border(ip)), 1, "announced and answered 404: waiting would never end")


## The pruned tiles of a chunk's set read their parent, blended with the parent's own neighbours: a finer set is all
## there without them.
func test_a_chunk_waits_for_what_its_pruned_tiles_blend() -> void:
	var pruned: Array[Vector2i] = []
	for k in 4:
		pruned.append(Vector2i(PARENT * 4 + k, NSIDE))
	var pd := _planet(pruned)
	var beside := {}
	for t in TileResidency.chunk_tile_set(pd, NSIDE, PARENT * 4):
		if t.x >> 2 != PARENT:
			beside[Vector2i(t.x >> 2, 4)] = true
	assert_gt(beside.size(), 1)
	assert_true(TileResidency.request_chunk_tiles(pd, NSIDE, PARENT * 4), "with all of them here")
	for up: Vector2i in beside:
		pd = _planet(pruned)
		_put(pd, up, false)
		assert_false(TileResidency.request_chunk_tiles(pd, NSIDE, PARENT * 4), "%s is missing" % up)
		_put(pd, up, true)
		assert_true(TileResidency.request_chunk_tiles(pd, NSIDE, PARENT * 4), "%s is here" % up)


func test_a_line_along_a_border_waits_for_the_tile_across() -> void:
	var ip := 100
	var across := Vector2i(int(HEALPix.get_neighbors_nest(NSIDE, ip)["E"]), NSIDE)
	# From the tile's middle to its border.
	var a := HEALPix.pix2vec_nest(NSIDE, ip)
	var b := _by_the_border(ip)
	var cl := PackedVector2Array()
	var cum := PackedFloat64Array()
	var pd := _planet([])
	for k in 41:
		var ll := HEALPix.vec2lonlat(a.lerp(b, k / 40.0).normalized())
		cl.append(Vector2(ll.x, ll.y))
		cum.append(k / 40.0 * a.angle_to(b) * pd.radius)
	var road := {"feature_id": 3, "centerline": cl, "_cum_lengths": cum, "road_type": "railway", "tracks": 1}
	pd._grade_submit(road, {ip: true})
	assert_eq(pd.retry_starved_grade_profiles(true), PackedInt32Array([3]), "all here: laid at once")
	var final_z: PackedFloat64Array = pd._grade_profiles[3]["knots_z"]

	pd = _planet([])
	_put(pd, across, false)
	pd._grade_submit(road, {ip: true})
	assert_true(pd.retry_starved_grade_profiles(true).is_empty(), "the tile across is on its way")
	assert_eq(pd._grade_starved.size(), 1)
	assert_true(pd.grade_profiles_incomplete())
	assert_true(pd.retry_starved_grade_profiles(true).is_empty(), "still")
	assert_true(pd._grade_pending.is_empty(), "and nothing is computed meanwhile")
	_put(pd, across, true)
	pd.retry_starved_grade_profiles(true)
	assert_eq(pd.retry_starved_grade_profiles(true), PackedInt32Array([3]))
	assert_eq(pd._grade_profiles[3]["knots_z"], final_z, "the same line as with every tile from the start")
	assert_false(pd.grade_profiles_incomplete())
