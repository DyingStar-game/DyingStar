extends GutTest
## PlanetData's decoded modifier tiles (get_chunk_modifiers): least recently READ evicted first, with
## an order kept by the Dictionary itself (a read moves its key to the end) so that an eviction takes
## the first key instead of scanning the cache under _modifier_mutex. The scan, once per tile evicted,
## held the lock while the dust sea map's planet-wide sweep filled the cache: the main thread's ground
## queries waited up to 2.6 s (preprod 2026-11-30). test/perf/dust_sea_contention_probe.tscn measures it.
## The height tiles' cache (_chunk_images, _evict_lru under _cache_mutex) keeps the same order.

## A tile weight that fits three in the budget, not four.
const RAW: int = PlanetData.MAX_MODIFIER_CACHE_BYTES / (3 * PlanetData.MODIFIER_DECODE_BLOAT)


func _planet() -> PlanetData:
	var data := PlanetData.new()
	data._modifier_pack_tried = true
	data._modifier_pack = RefCounted.new()  # any pack: a cache hit never reads it
	return data


## Puts tile p[param ipix] of n8 in the cache as get_chunk_modifiers inserts a decoded tile.
func _insert(data: PlanetData, ipix: int) -> void:
	var key := "mp_n8_p%d" % ipix
	data._modifier_tiles[key] = {"_raw_bytes": RAW, "ipix": ipix}
	data._modifier_seq += 1
	data._modifier_tick[key] = data._modifier_seq
	data._modifier_bytes += RAW * PlanetData.MODIFIER_DECODE_BLOAT
	data._evict_modifier_lru()


func _cached(data: PlanetData) -> Array:
	var out: Array = []
	for key: String in data._modifier_tiles:
		out.append(int(key.get_slice("_p", 1)))
	out.sort()
	return out


func test_the_least_recently_read_tile_goes_first() -> void:
	var data := _planet()
	_insert(data, 1)
	_insert(data, 2)
	_insert(data, 3)
	assert_eq(_cached(data), [1, 2, 3], "three tiles fit the budget")
	assert_eq(int(data.get_chunk_modifiers(8, 1).get("ipix", -1)), 1, "a hit hands the cached tile")
	_insert(data, 4)
	assert_eq(_cached(data), [1, 3, 4], "tile 2, read longest ago, is evicted; tile 1 was just read")
	data.get_chunk_modifiers(8, 3)
	_insert(data, 5)
	assert_eq(_cached(data), [3, 4, 5], "then tile 1; tile 3 was read again")
	assert_eq(data._modifier_bytes, 3 * RAW * PlanetData.MODIFIER_DECODE_BLOAT, "the bytes follow the tiles")
	assert_eq(data._modifier_tick.size(), 3, "the order holds the cached tiles only")


func test_a_read_moves_the_tile_to_the_end_of_the_order() -> void:
	var data := _planet()
	_insert(data, 1)
	_insert(data, 2)
	data.get_chunk_modifiers(8, 1)
	assert_eq(data._modifier_tick.keys(), ["mp_n8_p2", "mp_n8_p1"], "least recently read first")


## The height tiles' cache (_chunk_images, _evict_lru): the same order, under _cache_mutex.
func _store_height(data: PlanetData, ipix: int) -> void:
	data.store_chunk_image("hp_n8_p%d" % ipix, Image.create(2, 2, false, Image.FORMAT_RF), [])


func _cached_heights(data: PlanetData) -> Array:
	var out: Array = []
	for ipix in 8:
		if data._chunk_images.has(PlanetData._tile_id(ipix, 8)):
			out.append(ipix)
	return out


func test_the_least_recently_read_height_tile_goes_first() -> void:
	var data := PlanetData.new()
	_store_height(data, 1)
	_store_height(data, 2)
	_store_height(data, 3)
	assert_not_null(data._load_chunk_heightmap_impl(1, 8), "a hit hands the cached tile")
	# One 2x2 RF tile (16 bytes) over the budget: exactly one goes.
	data._cache_bytes = PlanetData.MAX_CACHE_BYTES + 16
	data._evict_lru()
	assert_eq(_cached_heights(data), [1, 3], "tile 2, read longest ago, is evicted; tile 1 was just read")
	assert_eq(data._cache_tick.keys(), [PlanetData._tile_id(3, 8), PlanetData._tile_id(1, 8)],
			"least recently read first")


func test_the_server_keeps_every_tile() -> void:
	var data := _planet()
	data._server_no_evict = true
	for ipix in 6:
		_insert(data, ipix)
	assert_eq(data._modifier_tiles.size(), 6, "no eviction on the server")


## A tile of the coarsest levels (MODIFIER_PIN_NSIDE) stays, whatever is read after it: every populate merge of a
## new tile reads it, and decoding one took 210 ms on the main thread each time the order let it go (2026-12-09).
func test_a_coarse_tile_stays_out_of_the_order_and_of_the_budget() -> void:
	var data := _planet()
	var pinned := "mp_n%d_p0" % PlanetData.MODIFIER_PIN_NSIDE
	# As get_chunk_modifiers inserts a pinned tile: in the cache only.
	data._modifier_tiles[pinned] = {"_raw_bytes": RAW * 10, "ipix": 0}
	for ipix in range(1, 6):
		_insert(data, ipix)
	assert_true(data._modifier_tiles.has(pinned), "the coarse tile outlives five finer ones in a budget of three")
	assert_eq(int(data.get_chunk_modifiers(PlanetData.MODIFIER_PIN_NSIDE, 0).get("ipix", -1)), 0, "a hit hands it")
	assert_false(data._modifier_tick.has(pinned), "a read does not put it in the eviction order")
	assert_eq(data._modifier_tick.size(), 3, "the finer tiles keep their budget of three")
	assert_eq(data._modifier_bytes, 3 * RAW * PlanetData.MODIFIER_DECODE_BLOAT, "its weight is not in the budget")
