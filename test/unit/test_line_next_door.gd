extends GutTest
## The bed of a road or a railway that runs just past a chunk's edge reaches into it: the chunk waits for the lines of the
## chunks around it too. Built before they were here, its edge was 0.8 m off on a railway of tarsis_3, on the machines
## that had downloaded nothing yet (2026-12-23).
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_line_next_door.gd -gexit

const FakeTileCache := preload("res://test/unit/fake_tile_cache.gd")
const CACHE := "user://test_line_next_door/"
## The level the zones stop at, the one the roads go down to, the lava's, and the finest chunks'.
const EXPORT := 8
const ROADS := 32
const LAVA := 16
const FINEST := 64


## Roads and lava deeper than the zones; what is in [member coming] is still on its way.
class StreamedPack:
	extends ModifierPack
	var coming := {}

	func is_streamed() -> bool:
		return true

	func max_nside_for_kind(kind: int) -> int:
		return ROADS if kind == KIND_ROAD else (LAVA if kind == KIND_LAVA else EXPORT)

	func tile_state(nside: int, ipix: int) -> int:
		return TILE_PENDING if coming.has(Vector2i(ipix, nside)) else TILE_READY


## Notes every tile its lines are looked for in.
class Asked:
	extends PlanetData
	var pack := StreamedPack.new()
	var asked := {}

	func _ensure_modifier_pack() -> Variant:
		return pack

	func has_lava() -> bool:
		return true

	func get_chunk_roads(nside: int, ipix: int) -> Array:
		asked[Vector2i(ipix, nside)] = true
		return []

	func get_chunk_lava(nside: int, ipix: int) -> Array:
		asked[Vector2i(ipix, nside)] = true
		return []


func after_all() -> void:
	RemoteTileSource._remove_tree(CACHE)


func _planet() -> Asked:
	var pd := Asked.new()
	pd.export_nside = EXPORT
	pd.export_nside_min = 1
	pd.remote_modifiers = RemoteModifierPack.new()
	return pd


func test_a_chunk_waits_for_every_line_its_ground_is_shaped_with() -> void:
	# The middle of a base face, its corners, and coarser chunks.
	for chunk: Vector2i in [Vector2i(20000, FINEST), Vector2i(0, FINEST), Vector2i(FINEST * FINEST - 1, FINEST),
			Vector2i(5000, ROADS), Vector2i(1300, LAVA), Vector2i(300, EXPORT)]:
		var pd := _planet()
		assert_true(GradeBed.gather_pieces(pd, chunk.y, chunk.x).is_empty())
		assert_gt(pd.asked.size(), 1, "it looks around")
		var waited := TileResidency.modifier_tile_set(pd, chunk.y, chunk.x)
		for tile: Vector2i in pd.asked:
			assert_true(waited.has(tile), "chunk %d of level %d reads tile %d of level %d" % [chunk.x, chunk.y, tile.x, tile.y])
			assert_true(TileResidency.request_chunk_tiles(pd, chunk.y, chunk.x))
			pd.pack.coming = {tile: true}
			assert_false(TileResidency.request_chunk_tiles(pd, chunk.y, chunk.x), "and is not built without it")
			pd.pack.coming = {}


## A zone is written once, on the coarsest tile it covers whole: the one of the tile next door may be on another branch.
func test_a_chunk_waits_for_the_coarse_zones_of_the_tiles_around_it() -> void:
	var pd := _planet()
	for chunk: Vector2i in [Vector2i(20000, FINEST), Vector2i(0, FINEST), Vector2i(300, EXPORT)]:
		var waited := TileResidency.modifier_tile_set(pd, chunk.y, chunk.x)
		var export_tile := chunk.x
		var ns := chunk.y
		while ns > EXPORT:
			export_tile >>= 2
			ns >>= 1
		var around := HEALPix.get_neighbors_nest(EXPORT, export_tile).values().filter(func(nb: int) -> bool: return nb >= 0)
		for tile: int in around + [export_tile]:
			var level := EXPORT
			while level >= 1:
				assert_true(waited.has(Vector2i(tile, level)), "tile %d of level %d" % [tile, level])
				tile >>= 2
				level >>= 1
		var once := {}
		for tile: Vector2i in waited:
			once[tile] = true
		assert_eq(once.size(), waited.size(), "each asked for once")


func test_a_zone_tile_read_before_it_came_leaves_its_mark() -> void:
	var here := Vector2i(100, EXPORT)
	var pd := PlanetData.new()
	pd.planet_name = "next_door"
	pd.export_nside = EXPORT
	var pack := RemoteModifierPack.new()
	pack.source = FakeTileCache.make(CACHE, "next_door", 8, 1, EXPORT, {here: PackedByteArray([1, 2, 3])})
	pack._served = {EXPORT: true}
	pd._modifier_pack = pack
	pd._modifier_pack_tried = true
	DirAccess.remove_absolute(pack.source.tile_cache_path(here.y, here.x))
	pd.climb_reset()
	assert_true(pd.get_chunk_modifiers(EXPORT, here.x + 1).is_empty())
	assert_eq(pd.climb_count(), 0, "nothing is published there: that is final")
	assert_true(pd.get_chunk_modifiers(EXPORT, here.x).is_empty())
	assert_gt(pd.climb_count(), 0, "a chunk built from it is not kept")
	assert_eq(pack.tile_state(EXPORT, here.x), ModifierPack.TILE_PENDING)
	# Announced, but the service answers it does not exist: nobody waits for it for ever.
	pack.source._misses[pack.source.tile_url(EXPORT, here.x)] = true
	pd.climb_reset()
	assert_true(pd.get_chunk_modifiers(EXPORT, here.x).is_empty())
	assert_eq(pd.climb_count(), 0)
	assert_eq(pack.tile_state(EXPORT, here.x), ModifierPack.TILE_ABSENT)


## The files seen are remembered; one the cache throws away is asked for again.
func test_a_tile_thrown_away_is_waited_for_again() -> void:
	var here := Vector2i(100, EXPORT)
	var pack := RemoteModifierPack.new()
	pack.source = FakeTileCache.make(CACHE, "next_door", 8, 1, EXPORT, {here: PackedByteArray([1, 2, 3])})
	pack._served = {EXPORT: true}
	var path := pack.source.tile_cache_path(here.y, here.x)
	var lru := TileCacheLru.new()
	lru._dir = path.get_base_dir() + "/"
	lru.budget_tiles = 1
	pack.source.lru = lru
	assert_eq(pack.tile_state(EXPORT, here.x), ModifierPack.TILE_READY)
	lru._use = {path.get_file(): 1, "newer": 2, "newest": 3}
	lru._evict()
	assert_false(FileAccess.file_exists(path), "thrown away")
	assert_eq(pack.tile_state(EXPORT, here.x), ModifierPack.TILE_PENDING)
