extends GutTest
## A server collision shape that went stale while it was built (a village pad changed its ground) is
## installed all the same over a HOLE, then built again; where a collision stands, it is dropped and the
## old one stays. Dropped every time, the ground under a player's home came up after the spawn hold had
## given up (20 s) while the village's pads kept coming (2026-11-29 playtest).


class ServerTerrain extends PlanetTerrain:
	var calls: Array[String] = []

	func _server_submit_jolt_build(key: String, _ipix: int, _col_res: int, _shape: ConcavePolygonShape3D) -> void:
		calls.append("jolt " + key)
		_server_chunk_tasks[key] = {"phase": 3, "task_id": -1, "result_ref": [_shape], "evicted": false}

	func _server_assemble_chunk(key: String, _nside: int, _ipix: int, _shape: ConcavePolygonShape3D) -> void:
		calls.append("assemble " + key)
		_server_collision_chunks[key] = Node.new()

	func _keep_chunk_until_rebuilt(key: String) -> void:
		calls.append("keep " + key)
		_server_stale_chunks[key] = {"body": _server_collision_chunks[key], "features": []}
		_server_collision_chunks.erase(key)

	func _load_chunk(key: String) -> void:
		calls.append("load " + key)


func _terrain() -> ServerTerrain:
	var terrain := ServerTerrain.new()
	terrain.planet_data = PlanetData.new()
	return terrain


func _evicted(phase: int) -> Dictionary:
	return {"phase": phase, "ipix": 5, "col_res": 32, "evicted": true, "reload": true,
			"result_ref": [ConcavePolygonShape3D.new(), 0]}


func _free(terrain: ServerTerrain) -> void:
	for body: Node in terrain._server_collision_chunks.values():
		body.free()
	for stale: Dictionary in terrain._server_stale_chunks.values():
		(stale["body"] as Node).free()
	terrain.free()


func test_a_stale_shape_over_a_hole_is_built_into_a_body_then_built_again() -> void:
	var terrain := _terrain()
	assert_true(terrain._server_stale_over_hole("hp_n16_p5", _evicted(1)))
	assert_eq(terrain.calls, ["jolt hp_n16_p5"], "ground, even a pad late, rather than none")
	assert_true(terrain._server_chunk_tasks["hp_n16_p5"].get("then_reload", false), "and built again after")
	_free(terrain)


func test_a_stale_jolt_build_over_a_hole_stands_then_reloads() -> void:
	var terrain := _terrain()
	assert_true(terrain._server_stale_over_hole("hp_n16_p5", _evicted(3)))
	assert_eq(terrain.calls, ["assemble hp_n16_p5", "keep hp_n16_p5", "load hp_n16_p5"])
	assert_true(terrain._server_stale_chunks.has("hp_n16_p5"), "standing until its rebuild replaces it")
	_free(terrain)


func test_a_stale_shape_where_ground_stands_is_dropped() -> void:
	var terrain := _terrain()
	terrain._server_stale_chunks["hp_n16_p5"] = {"body": Node.new(), "features": []}
	assert_false(terrain._server_stale_over_hole("hp_n16_p5", _evicted(1)), "the old one stays meanwhile")
	assert_eq(terrain.calls, [])
	_free(terrain)


func test_a_recipe_task_is_not_ground() -> void:
	var terrain := _terrain()
	var entry := _evicted(0)
	entry["result_ref"] = [[], 0]
	assert_false(terrain._server_stale_over_hole("hp_n16_p5", entry))
	_free(terrain)
