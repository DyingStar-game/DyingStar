extends GutTest
## TileResidency.prefetch looks at the ring of tiles round the camera again for its age alone one level at a time: the whole
## pyramid at once held a frame every five seconds (2026-12-26).

var _cache := "user://test_tile_prefetch_spread"


func after_each() -> void:
	TileResidency._prefetch_memo.clear()


func _data() -> PlanetData:
	var rts := RemoteTileSource.new()
	rts.cache_root = _cache
	rts.planet = "p"
	rts.version = "v"
	rts.base_url = "http://h"
	rts.tile_res = 8
	rts.nside_min = 1
	rts.nside_max = 64
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	rts.fetcher = func(url: String) -> Array:
		return [200, bits] if url.ends_with("present.bin") else [404, PackedByteArray()]
	for ns: int in [1, 2, 4]:
		rts.has_tile(ns, 0)
	var pd := PlanetData.new()
	pd.export_nside = 4
	pd.export_nside_min = 1
	pd.remote_source = rts
	return pd


func test_an_old_ring_is_looked_at_again_level_by_level() -> void:
	var pd := _data()
	var at := HEALPix.pix2vec_nest(4, 77) * 1000.0
	var all := TileResidency.prefetch(pd, at, PackedVector3Array())
	assert_gt(all, 0)
	assert_eq(TileResidency.prefetch(pd, at, PackedVector3Array()), 0, "nothing moved, nothing is old")
	var memo: Dictionary = TileResidency._prefetch_memo[pd.get_instance_id()]
	assert_eq(memo.size(), 3)
	for ns: int in memo:
		memo[ns].msec -= TileResidency.PREFETCH_REFRESH_MS + 1
	var again := 0
	for i in 3:
		var n := TileResidency.prefetch(pd, at, PackedVector3Array())
		assert_between(n, 1, 9, "one level a pass")
		again += n
	assert_eq(again, all, "and all of them in the end")
	assert_eq(TileResidency.prefetch(pd, at, PackedVector3Array()), 0)


func test_only_the_levels_whose_tile_changes_are_asked_again() -> void:
	var pd := _data()
	TileResidency.prefetch(pd, HEALPix.pix2vec_nest(4, 76) * 1000.0, PackedVector3Array())
	assert_between(TileResidency.prefetch(pd, HEALPix.pix2vec_nest(4, 77) * 1000.0, PackedVector3Array()), 1, 9,
			"the next tile of the finest level, in the same coarser ones")
