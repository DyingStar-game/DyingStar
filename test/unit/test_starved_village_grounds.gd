extends GutTest
## The villages whose elevation tile nobody loads (a server knows all 118 of tarsis_3, a player is near two):
## looked at a few at a time, and only those round a chunk about to be built. Looked at all together they
## stopped the server 80-110 ms every 2 s, and at every frame a chunk waited to load (prod, 2026-12-23).

const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0
const EXPORT_NSIDE := 1024
const NO_TILES := "res://does_not_exist_chunks"
const VILLAGES := 24


## [param n] villages a degree apart (~110 km, so a tile each), a bed and a building's pad for each.
func _terrain(n: int) -> PlanetTerrain:
	var data := PlanetData.new()
	data.radius = RADIUS
	data.max_quadtree_depth = 14
	data.export_nside = EXPORT_NSIDE
	data.relief_signature = "relief-test"
	data.chunk_heightmaps_dir = NO_TILES  # every tile unreadable
	for i in n:
		data.register_village_bed(VillageBed.record("village:%d" % i, float(i), 10.0, 0.0, 200.0, 200.0))
		data.register_pad(PadBed.record("prop:%d" % i, float(i), 10.0, 0.0, 8.0, 8.0, 8.0, 0.0))
	var t: PlanetTerrain = autofree(PlanetTerrain.new())
	t.planet_data = data
	t.is_server = true
	return t


func _tile(i: int) -> int:
	return HEALPix.vec2pix_nest(EXPORT_NSIDE, HEALPix.lonlat2vec(float(i), 10.0))


func test_a_village_and_its_buildings_wait_for_one_tile() -> void:
	var data := _terrain(3).planet_data
	assert_eq(data._beds_starved.size(), 3)
	assert_eq(data._pads_starved.size(), 3)
	var tiles := data.starved_pad_tiles()
	tiles.sort()
	var expected: Array[int] = [_tile(0), _tile(1), _tile(2)]
	expected.sort()
	assert_eq(tiles, expected, "each tile once")


func test_a_tile_is_looked_at_once_a_retry() -> void:
	var data := _terrain(1).planet_data
	var looked := {}
	assert_true(data._still_waiting_tile(data._beds_wait_tile, "village:0", looked))
	assert_eq(looked, {_tile(0): false})
	looked[_tile(0)] = true  # what the look found is what the next ones are told
	assert_false(data._still_waiting_tile(data._pads_wait_tile, "prop:0", looked))


func test_a_retry_of_one_tile_leaves_the_others_waiting() -> void:
	var data := _terrain(3).planet_data
	data.chunk_heightmaps_dir = ""  # the tiles are there
	data.retry_starved_pads({_tile(1): true})
	assert_false(data._pads_starved.has("prop:1"), "measured")
	assert_true(data.village_bed_in_flight("village:1"), "its ground is being prepared")
	assert_true(data._pads_starved.has("prop:0") and data._pads_starved.has("prop:2"), "not asked for")
	assert_true(data._beds_starved.has("village:0") and data._beds_starved.has("village:2"))
	data.join_village_bed_jobs()


func test_a_chunk_looks_only_at_the_villages_round_it() -> void:
	var data := _terrain(VILLAGES).planet_data
	var finest := 1 << 14
	var chunk := HEALPix.vec2pix_nest(finest, HEALPix.lonlat2vec(5.0, 10.0))
	assert_eq(data.starved_pad_tiles_near(finest, chunk), [_tile(5)] as Array[int])
	for nb: int in HEALPix.get_neighbors_nest(EXPORT_NSIDE, _tile(5)).values():
		assert_eq(data.starved_pad_tiles_near(EXPORT_NSIDE, nb), [_tile(5)] as Array[int], "from the tile beside it too")
	assert_true(data.starved_pad_tiles_near(finest, HEALPix.vec2pix_nest(finest, HEALPix.lonlat2vec(5.5, 10.0))).is_empty(),
			"none for a chunk away from every village")
	assert_eq(data.starved_pad_tiles_near(EXPORT_NSIDE >> 4, 0), data.starved_pad_tiles(), "a coarse chunk holds many: all")


func test_the_villages_round_a_chunk_are_caught_up_before_it_is_built() -> void:
	var t := _terrain(3)
	var data := t.planet_data
	var finest := 1 << 14
	var chunk := HEALPix.vec2pix_nest(finest, HEALPix.lonlat2vec(1.0, 10.0))
	var looked := {}
	t._catch_up_starved_pads_near(finest, chunk, looked)
	assert_eq(looked, {_tile(1): true})
	data.chunk_heightmaps_dir = ""  # the tiles arrive
	t._catch_up_starved_pads_near(finest, chunk, looked)
	assert_true(data._pads_starved.has("prop:1"), "already looked at in this drain")
	t._catch_up_starved_pads_near(finest, chunk, {})
	assert_false(data._pads_starved.has("prop:1"), "caught up by the next one")
	assert_true(data.village_bed_pending_for_chunk(finest, chunk), "and the chunk waits for the village's ground")
	data.join_village_bed_jobs()


func test_a_pass_is_spread_over_the_steps_and_forgets_nobody() -> void:
	var t := _terrain(VILLAGES)
	var data := t.planet_data
	data.chunk_heightmaps_dir = ""  # all the tiles are there: a pad to measure each, ms of work
	t._poll_starved_pads()
	assert_gt(data._pads_starved.size(), 0, "not all in one step")
	assert_lt(data._pads_starved.size(), VILLAGES, "but one at least")
	var steps := 1
	while not data._pads_starved.is_empty() and steps < VILLAGES + 5:
		t._poll_starved_pads()
		steps += 1
	assert_true(data._pads_starved.is_empty(), "every one in the same pass, without waiting for the next period")
	assert_true(data._beds_starved.is_empty())
	data.join_village_bed_jobs()


func test_a_pass_over_tiles_still_missing_waits_for_the_next_period() -> void:
	var t := _terrain(3)
	while t._pad_retry_tiles.is_empty() and t._next_pad_retry_ms == 0:
		t._poll_starved_pads()
	for _i in 5:
		t._poll_starved_pads()
	assert_true(t._pad_retry_tiles.is_empty(), "the pass is over")
	t._poll_starved_pads()
	assert_true(t._pad_retry_tiles.is_empty(), "and no other starts before its time")
	assert_eq(t.planet_data._pads_starved.size(), 3)
	t._next_pad_retry_ms = 0  # two seconds later
	t.planet_data.chunk_heightmaps_dir = ""
	for _i in 5:
		t._poll_starved_pads()
	assert_true(t.planet_data._pads_starved.is_empty())
	t.planet_data.join_village_bed_jobs()
