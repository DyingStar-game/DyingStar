extends GutTest
## The trees of the temperate forest (PlanetTerrain._scatter_forest): looked for on a worker, they are the ones found on the main
## thread, and they only stand by a chunk that is still there. On the main thread they held a frame 14-16 ms each time such a
## chunk came (Tarsis 4, 2026-12-24).

const NSIDE := 8192
const IPIX := 123456


func _terrain() -> PlanetTerrain:
	var terrain := PlanetTerrain.new()
	terrain.planet_data = PlanetData.new()
	terrain.planet_data.radius = 5875000.0
	terrain.set_physics_process(false)
	terrain.set_process(false)
	add_child(terrain)
	if terrain._chunks_node == null:
		terrain._chunks_node = Node3D.new()
		terrain.add_child(terrain._chunks_node)
	return terrain


func _zones() -> Array:
	return [{"biome_type": ForestTemperateForestTerrain.BIOME_TYPE, "coverage": "full", "density": 1.0}]


## A chunk as _create_chunk leaves it: its info and its mesh's node.
func _chunk(terrain: PlanetTerrain) -> Dictionary:
	var mi := MeshInstance3D.new()
	mi.position = HEALPix.pix2vec_nest(NSIDE, IPIX) * terrain.planet_data.radius
	terrain._chunks_node.add_child(mi)
	return {"key": "hp_n%d_p%d" % [NSIDE, IPIX], "nside": NSIDE, "ipix": IPIX, "lod": 0, "mesh_instance": mi}


## Every task ended and joined, and what they handed over done.
func _finish(terrain: PlanetTerrain) -> void:
	for id in terrain._forest_tasks:
		while not WorkerThreadPool.is_task_completed(id):
			OS.delay_msec(1)
	terrain._collect_modifier_warm_tasks()
	assert_true(terrain._forest_tasks.is_empty(), "the ended tasks are released")
	await wait_physics_frames(2)


func test_the_trees_are_those_of_the_main_thread() -> void:
	ForestTemperateForestSpawner.get_max_lod()  # the assembly asks it first: the models are read here, not by the worker
	var terrain := _terrain()
	var info := _chunk(terrain)
	var mi: MeshInstance3D = info.mesh_instance
	var here := ForestTemperateForestSpawner.scatter_trees_hp(terrain.planet_data, null, NSIDE, IPIX, mi.position, 0, _zones(), [])
	assert_not_null(here, "this chunk has trees")
	terrain._scatter_forest(info, mi, _zones(), [])
	assert_false(info.has("forest"), "still a worker's")
	await _finish(terrain)
	var node: MultiMeshInstance3D = info.get("forest")
	assert_not_null(node)
	if node != null:
		assert_eq(node.multimesh.instance_count, here.instance_count)
		assert_true(node.multimesh.buffer == here.buffer, "the same trees, bit for bit")
		assert_eq(node.position, mi.position)
	terrain.free()


func test_no_tree_stands_by_a_chunk_that_has_gone() -> void:
	ForestTemperateForestSpawner.get_max_lod()
	var terrain := _terrain()
	var info := _chunk(terrain)
	var mi: MeshInstance3D = info.mesh_instance
	terrain._scatter_forest(info, mi, _zones(), [])
	mi.queue_free()
	await _finish(terrain)
	assert_false(info.has("forest"))
	assert_eq(terrain._chunks_node.find_children("*", "MultiMeshInstance3D", true, false).size(), 0)
	terrain.free()


func test_the_terrain_goes_with_its_tasks_joined() -> void:
	ForestTemperateForestSpawner.get_max_lod()
	var terrain := _terrain()
	var info := _chunk(terrain)
	terrain._scatter_forest(info, info.mesh_instance, _zones(), [])
	terrain._join_worker_tasks()
	assert_true(terrain._forest_tasks.is_empty())
	terrain.free()
	await wait_physics_frames(2)
	pass_test("the hand-over of a freed terrain is dropped")
