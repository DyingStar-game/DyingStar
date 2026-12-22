extends GutTest
## Flying over known ground (2026-12-04): a chunk missing its stitch mask in the cache is drawn from another
## mask's file (PlanetTerrain._stand_in_stitch), and the far shells build in a lane of their own
## (_mesh_lane_for) instead of holding the slots the ground near the camera needs.

const BASE := "user://test_far_lane_stand_in/"

var _t: PlanetTerrain


func before_each() -> void:
	_t = PlanetTerrain.new()
	_t._mesh_slots = 4
	_t._near_slots = 4


func after_each() -> void:
	_t.free()


func after_all() -> void:
	ChunkDiskCache._clear_dir(BASE)


func _info(key: String, nside: int, stitch: int = 0) -> Dictionary:
	return {"key": key, "nside": nside, "ipix": 0, "lod": 1, "stitch": stitch, "center": Vector3.ZERO}


func _cache_with(key: String, lod: int, stitches: Array) -> ChunkDiskCache:
	var cache := ChunkDiskCache.new("p", "v1", BASE)
	for st: int in stitches:
		var f := FileAccess.open(cache.mesh_path(key, lod, st), FileAccess.WRITE)
		f.store_string("x")
		f.close()
		cache.trust(cache.mesh_path(key, lod, st))  # as commit_pending does: the cache knows its files by its own list
	return cache


func _busy(lanes: Array) -> void:
	var i := 0
	for lane: String in lanes:
		_t._mesh_tasks["busy%d" % i] = {"task_id": -1, "lane": lane, "info": {}}
		i += 1


# --- A: stand-in stitch -------------------------------------------------

func test_another_mask_stands_in_the_one_sharing_most_edges() -> void:
	_t._chunk_cache = _cache_with("hp_n2048_p1", 1, [0, 6])
	# Asked for 4 (bottom): 0 and 6 both differ by one edge; the first found (lowest mask) wins.
	assert_eq(_t._stand_in_stitch(_info("hp_n2048_p1", 2048, 4)), 0)
	_t._chunk_cache = _cache_with("hp_n2048_p2", 1, [1, 5])
	assert_eq(_t._stand_in_stitch(_info("hp_n2048_p2", 2048, 4)), 5, "5 differs from 4 by one edge, 1 by two")


func test_no_stand_in_without_a_file_or_over_a_chunk_on_screen() -> void:
	_t._chunk_cache = _cache_with("hp_n2048_p3", 1, [2])
	assert_eq(_t._stand_in_stitch(_info("hp_n2048_p4", 2048, 4)), -1, "no file for that chunk")
	var swap := _info("hp_n2048_p3", 2048, 4)
	swap["_swap"] = true
	assert_eq(_t._stand_in_stitch(swap), -1, "a swap keeps what is on screen until the right mask is ready")
	_t._active_chunks["hp_n2048_p3"] = _info("hp_n2048_p3", 2048, 2)
	assert_eq(_t._stand_in_stitch(_info("hp_n2048_p3", 2048, 4)), -1)


func test_a_stand_in_read_is_judged_on_the_stitch_asked() -> void:
	_t._desired_cache = {"k": _info("k", 2048, 4)}
	var read := _info("k", 2048, 6)
	read["_from_disk_cache"] = true
	read["_stitch_asked"] = 4
	assert_false(_t._read_went_stale(read), "read for the wanted stitch: assembled")
	_t._desired_cache = {"k": _info("k", 2048, 8)}
	assert_true(_t._read_went_stale(read), "the LOD update now wants another one")


# --- B: far lane ----------------------------------------------------------

func test_a_far_shell_takes_the_far_lane_then_borrows_spare_near_slots() -> void:
	assert_eq(_t._mesh_lane_for(_info("hp_n4_p49", 4)), "far")
	_busy(["far"])
	# 4 near slots, NEAR_SLOTS_KEPT (2) never lent: two more shells at once (the white planet of the intro).
	assert_eq(_t._mesh_lane_for(_info("hp_n8_p227", 8)), "borrowed", "a spare near slot while no near chunk waits")
	_t._mesh_tasks.clear()
	_busy(["far", "borrowed", "borrowed"])
	assert_eq(_t._mesh_lane_for(_info("hp_n8_p228", 8)), "", "the kept near slots are never lent")
	assert_eq(_t._mesh_lane_for(_info("hp_n16_p1", 16)), "near", "near ground never waits behind them")


func test_behind_a_loading_screen_the_far_shells_take_the_kept_slots_too() -> void:
	_busy(["far", "borrowed", "borrowed"])
	_t.unseen = true
	assert_eq(_t._mesh_lane_for(_info("hp_n1_p2", 1)), "borrowed", "nothing near to keep them for")
	_t._mesh_task_backlog.append(_info("hp_n2048_p1", 2048))
	assert_eq(_t._mesh_lane_for(_info("hp_n1_p2", 1)), "", "but a near chunk that waits still comes first")
	_t._mesh_task_backlog.clear()
	_t.unseen = false
	assert_eq(_t._mesh_lane_for(_info("hp_n1_p2", 1)), "", "kept again once the ground is shown")


func test_a_far_shell_borrows_nothing_while_a_near_chunk_waits() -> void:
	_busy(["far"])
	_t._mesh_task_backlog.append(_info("hp_n2048_p1", 2048))
	assert_eq(_t._mesh_lane_for(_info("hp_n8_p227", 8)), "")
	_t._mesh_task_backlog.clear()
	_busy(["far", "near", "near"])
	assert_eq(_t._mesh_lane_for(_info("hp_n8_p227", 8)), "", "the near slots left are the kept ones")


func test_a_near_chunk_borrows_the_free_far_lane() -> void:
	_busy(["near", "near", "near", "near"])
	assert_eq(_t._mesh_lane_for(_info("hp_n2048_p1", 2048)), "far")
	_busy(["near", "near", "near", "near", "far"])
	assert_eq(_t._mesh_lane_for(_info("hp_n2048_p1", 2048)), "")


func test_the_drain_skips_to_the_kind_a_free_lane_can_take() -> void:
	_busy(["far"])
	# Best last: a far shell the full far lane cannot take, then a near chunk a near slot can.
	_t._mesh_task_backlog.append(_info("near", 2048))
	_t._mesh_task_backlog.append(_info("far", 4))
	assert_eq(_t._backlog_next_servable(), 0)
	_t._mesh_tasks.clear()
	_busy(["near", "near", "near", "near", "far"])
	assert_eq(_t._backlog_next_servable(), -1, "every lane busy")
