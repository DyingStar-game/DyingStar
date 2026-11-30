extends GutTest
## A chunk built before a pad changed its ground is stale. On screen, it is dropped and built again, the old
## mesh kept meanwhile. Over a HOLE (nothing drawn there yet) it is drawn all the same, then built again:
## dropped, the ground under a player's home was thrown away build after build while a village's pads kept
## coming, and came up ~20 s late (2026-11-29 playtest).


class AssemblyTerrain extends PlanetTerrain:
	var assembled_keys: Array[String] = []
	var requeued_keys: Array[String] = []

	func _assemble_visual_chunk(info: Dictionary, _mesh: ArrayMesh) -> void:
		assembled_keys.append(info.key)
		_active_chunks[info.key] = info

	func _requeue_as_swap(info: Dictionary) -> void:
		requeued_keys.append(info.key)


func _terrain() -> AssemblyTerrain:
	var terrain := AssemblyTerrain.new()
	var data := PlanetData.new()
	data.max_quadtree_depth = 4
	terrain.planet_data = data
	terrain._pad_generation = 2
	terrain._pad_dirty_pixels = {5: true}  # finest pixel 5 had its ground moved by a pad
	return terrain


func _stale_info(key: String) -> Dictionary:
	return {"key": key, "nside": 1 << 4, "ipix": 5, "center": Vector3(0, 0, 1), "pad_gen": 1}


func test_a_stale_chunk_over_a_hole_is_drawn_then_built_again() -> void:
	var terrain := _terrain()
	var info := _stale_info("hole")
	terrain._queue_insert(terrain._assemble_queue, {"info": info, "mesh": ArrayMesh.new()}, info.center)
	terrain._process_assemble_queue()
	assert_eq(terrain.assembled_keys, ["hole"], "ground, even a pad late, rather than none")
	assert_eq(terrain.requeued_keys, ["hole"], "and its ground as it is now on its way")
	terrain.free()


func test_a_stale_chunk_on_screen_is_dropped_and_built_again() -> void:
	var terrain := _terrain()
	terrain._active_chunks["shown"] = {"key": "shown"}
	var info := _stale_info("shown")
	terrain._queue_insert(terrain._assemble_queue, {"info": info, "mesh": ArrayMesh.new()}, info.center)
	terrain._process_assemble_queue()
	assert_eq(terrain.assembled_keys, [], "the old mesh stays until the right one")
	assert_eq(terrain.requeued_keys, ["shown"])
	terrain.free()
