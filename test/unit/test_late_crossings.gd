extends GutTest
## The crossings of a road wait for the zones under it. The crack network runs everywhere a zone does not hold it off: read
## before they were here, a machine with nothing downloaded yet found 14 470 crossings on tarsis_3 where there are 2 484, and
## kept them. The client catches the late ones up as the server does (2026-12-23).
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_late_crossings.gd -gexit

const FakeTileCache := preload("res://test/unit/fake_tile_cache.gd")
const CACHE := "user://test_late_crossings/"
const RADIUS := 6356000.0
const RES := 8
const NSIDE := 8
const HERE := 1
const AWAY := 2


## Its zones come one by one: what is in [member coming] is still on its way.
class StreamedPack:
	extends ModifierPack
	var coming := {}

	func is_streamed() -> bool:
		return true

	func get_levels() -> PackedInt64Array:
		return PackedInt64Array([1, 4, NSIDE])

	func tile_state(nside: int, ipix: int) -> int:
		return TILE_PENDING if coming.has(Vector2i(ipix, nside)) else TILE_READY


## Two roads over the crack network, which a zone holds off the west half of road AWAY.
class Roads:
	extends PlanetData
	var pack := StreamedPack.new()
	var roads: Array = []
	var held_west_of := 0.0

	func _ensure_modifier_pack() -> Variant:
		return pack

	func get_whole_roads() -> Array:
		return roads

	func cracks_apply_at(dir: Vector3) -> bool:
		var ip := HEALPix.vec2pix_nest(NSIDE, dir)
		if pack.coming.has(Vector2i(ip, NSIDE)) or pack.coming.has(Vector2i(ip >> 2, NSIDE >> 1)):
			return true
		return ip != tile_of(roads[1]) or rad_to_deg(atan2(-dir.z, dir.x)) > held_west_of

	static func tile_of(road: Dictionary) -> int:
		var mid: Vector2 = road["centerline"][road["centerline"].size() >> 1]
		return HEALPix.vec2pix_nest(NSIDE, HEALPix.lonlat2vec(mid.x, mid.y))


func after_all() -> void:
	RemoteTileSource._remove_tree(CACHE)


func _road(fid: int, lon0: float) -> Dictionary:
	var cl := PackedVector2Array()
	var cum := PackedFloat64Array()
	for i in 2001:
		cl.append(Vector2(lon0 + i * 20.0 / (RADIUS * PI / 180.0 * cos(deg_to_rad(20.0))), 20.0))
		cum.append(i * 20.0)
	return {"feature_id": fid, "centerline": cl, "_cum_lengths": cum, "road_type": "road", "width_m": 6.0, "half_width_m": 3.0}


func _planet() -> Roads:
	var bytes := {}
	for ns: int in [4, NSIDE]:
		for ip in 12 * ns * ns:
			bytes[Vector2i(ip, ns)] = FakeTileCache.flat_u16(RES, 0.2 + 0.6 * float((ip * 37) % 101) / 101.0)
	var pd := Roads.new()
	pd.planet_name = "crossings"
	pd.export_nside = NSIDE
	pd.export_nside_min = 4
	pd.chunk_heightmap_res = RES
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = CACHE
	pd.radius = RADIUS
	pd.max_height = 100.0
	pd.corundum_default_biome = true
	pd.crack_spacing_m = 4000.0
	pd.crack_width_m = 250.0
	pd.crack_depth_m = 180.0
	pd.remote_source = FakeTileCache.make(CACHE, "crossings", RES, 4, NSIDE, bytes)
	pd.remote_modifiers = RemoteModifierPack.new()
	pd.roads = [_road(HERE, -39.6), _road(AWAY, 40.0)]
	pd.held_west_of = pd.roads[1]["centerline"][1000].x
	return pd


func _tables(pd: PlanetData) -> String:
	var plans := pd._bridge_plans
	var keys := plans.keys()
	keys.sort()
	return var_to_str([keys.map(func(k: String) -> Array: return [k, plans[k]]), pd._bridge_excl.get(HERE), pd._bridge_excl.get(AWAY)])


## Calls [param step] until every crossing is planned.
func _catch_up(pd: PlanetData, step: Callable) -> void:
	var until := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < until:
		if not pd.bridge_plans_incomplete():
			return
		step.call()
		await get_tree().process_frame
	fail_test("still to come: %d road(s), %d crossing(s) %s" % [pd._span_roads.size(), pd._bridge_spans_starved.size(),
			pd._span_roads.map(func(e: Dictionary) -> Array: return [e["tiles"], e["task_id"]])])


func test_a_road_whose_zones_are_on_their_way_is_searched_once_they_are_here() -> void:
	var whole := _planet()
	whole.warm_bridge_plans()
	assert_false(whole.bridge_plans_incomplete())
	var here := whole.get_bridge_spans().filter(func(s: Dictionary) -> bool: return s["feature_id"] == HERE).size()
	assert_gt(here, 3)
	assert_gt(whole.get_bridge_spans().size(), here + 1, "both roads cross chasms")
	var tile := Roads.tile_of(whole.roads[1])
	# The road's own tile, then an ancestor of it: a zone is written once, at the coarsest level it covers whole.
	for late: Vector2i in [Vector2i(tile, NSIDE), Vector2i(tile >> 2, NSIDE >> 1)]:
		var pd := _planet()
		pd.pack.coming[late] = true
		pd.warm_bridge_plans()
		assert_eq(pd.get_bridge_spans().size(), here, "only the road whose zones are here")
		assert_true(pd.bridge_plans_incomplete())
		assert_true(pd.retry_starved_bridge_plans().is_empty(), "nothing came")
		assert_true(pd.grade_chunk_provisional(NSIDE, tile), "a chunk built there now is not kept")
		assert_false(pd.grade_chunk_provisional(NSIDE, Roads.tile_of(pd.roads[0])))
		pd.pack.coming.clear()
		await _catch_up(pd, pd.retry_starved_bridge_plans)
		assert_eq(pd.get_bridge_spans().size(), whole.get_bridge_spans().size())
		assert_eq(_tables(pd), _tables(whole), "the same decks and the same cuts as a machine that had it all")
		assert_false(pd.grade_chunk_provisional(NSIDE, tile))


func test_the_client_catches_up_a_few_at_a_time() -> void:
	var whole := _planet()
	whole.warm_bridge_plans()
	var t := PlanetTerrain.new()
	var pd := _planet()
	t.planet_data = pd
	var tile := Roads.tile_of(pd.roads[1])
	pd.pack.coming[Vector2i(tile, NSIDE)] = true
	pd.warm_bridge_plans()
	t._poll_starved_bridge_plans()
	assert_eq(t._grade_generation, 0, "nothing born, nothing rebuilt")
	pd.pack.coming.clear()
	await _catch_up(pd, func() -> void:
		t._next_bridge_retry_ms = 0
		t._poll_starved_bridge_plans())
	assert_eq(_tables(pd), _tables(whole))
	assert_gt(t._grade_generation, 0, "the ground built there meanwhile is stale")
	assert_eq(t._grade_reborn_tiles.keys(), [tile])
	t.free()
	pd = _planet()
	pd.pack.coming[Vector2i(tile, NSIDE)] = true
	pd.warm_bridge_plans()
	pd.pack.coming.clear()
	await _catch_up(pd, pd.retry_starved_bridge_plans.bind(1))
	assert_eq(_tables(pd), _tables(whole), "one crossing at a time")


func test_a_planet_leaving_searches_the_road_again() -> void:
	var whole := _planet()
	whole.warm_bridge_plans()
	var pd := _planet()
	pd.pack.coming[Vector2i(Roads.tile_of(pd.roads[1]), NSIDE)] = true
	pd.warm_bridge_plans()
	pd.pack.coming.clear()
	pd.retry_starved_bridge_plans()  # the search starts
	pd.join_grade_jobs()
	assert_true(pd.bridge_plans_incomplete(), "cut short, not taken for a road without a crossing")
	await _catch_up(pd, pd.retry_starved_bridge_plans)
	assert_eq(_tables(pd), _tables(whole))
	pd.clear_bridge_spans()
	assert_false(pd.bridge_plans_incomplete())
