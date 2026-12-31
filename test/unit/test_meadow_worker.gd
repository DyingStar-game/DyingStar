extends GutTest
## The stalks of the steppe meadow (PlanetTerrain._scatter_meadow): made on a worker, one chunk at a time, they are those of the
## main thread; a chunk that has gone stops its own. On the main thread each such chunk stopped the picture 4 to 9 s (2026-12-28).

const NSIDE := 1048576  # chunks of a few metres: the grid of candidates follows the chunk's side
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
	return [{"biome_type": "other", "coverage": "full"},
			{"biome_type": MeadowSteppeMeadowTerrain.BIOME_TYPE, "coverage": "full", "density": 0.001}]


func _chunk(terrain: PlanetTerrain, ipix: int) -> Dictionary:
	var mi := MeshInstance3D.new()
	mi.position = HEALPix.pix2vec_nest(NSIDE, ipix) * terrain.planet_data.radius
	terrain._chunks_node.add_child(mi)
	return {"key": "hp_n%d_p%d" % [NSIDE, ipix], "nside": NSIDE, "ipix": ipix, "lod": 1, "center": mi.position, "mesh_instance": mi}


func _finish(terrain: PlanetTerrain) -> void:
	for i in 2000:
		terrain._pump_meadow()
		if terrain._meadow_job == null and terrain._meadow_waiting.is_empty():
			break
		await wait_physics_frames(1)
	assert_null(terrain._meadow_job)
	await wait_physics_frames(2)


func test_the_stalks_are_those_of_the_main_thread() -> void:
	var terrain := _terrain()
	var info := _chunk(terrain, IPIX)
	var here := MeadowSteppeMeadowSpawner.scatter_grass_hp(terrain.planet_data, null, NSIDE, IPIX, info.center, 1, _zones())
	assert_not_null(here, "this chunk has stalks")
	terrain._scatter_meadow(info, info.mesh_instance, _zones())
	assert_false(info.has("meadow"), "still a worker's")
	await _finish(terrain)
	var node: MultiMeshInstance3D = info.get("meadow")
	assert_not_null(node)
	if node != null and here != null:
		assert_gt(here.instance_count, 0)
		assert_true(node.multimesh.buffer == here.buffer, "the same stalks, bit for bit")
		assert_eq(node.position, info.mesh_instance.position)
		assert_eq(node.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "shadows for the nearest tier alone")
	terrain.free()


## The rows of each instance as the engine stores them: basis.x, basis.y, basis.z, origin by component, then the colour. Read
## from the buffer: without a screen the renderer gives no transform back.
func test_the_stalks_stand_on_their_chunk() -> void:
	var data := PlanetData.new()
	data.radius = 5875000.0
	var center := HEALPix.pix2vec_nest(NSIDE, IPIX) * data.radius
	var grass := MeadowSteppeMeadowSpawner.scatter_grass_hp(data, null, NSIDE, IPIX, center, 1, _zones())
	var b := grass.buffer
	assert_eq(b.size(), grass.instance_count * MeadowSteppeMeadowSpawner.INSTANCE_FLOATS)
	var up := center.normalized()
	var side := HEALPix.pixel_side_length(NSIDE, data.radius)
	var upright := 0
	var near := 0
	for i in grass.instance_count:
		var o := i * MeadowSteppeMeadowSpawner.INSTANCE_FLOATS
		upright += int(Vector3(b[o + 1], b[o + 5], b[o + 9]).normalized().dot(up) > 0.9999)
		near += int(Vector3(b[o + 3], b[o + 7], b[o + 11]).length() < 2.0 * side)
	assert_eq(upright, grass.instance_count, "upright")
	assert_eq(near, grass.instance_count, "on the chunk")


func test_a_chunk_that_has_gone_stops_its_stalks() -> void:
	var terrain := _terrain()
	var gone := _chunk(terrain, IPIX)
	var waiting := _chunk(terrain, IPIX + 1)
	terrain._scatter_meadow(gone, gone.mesh_instance, _zones())
	terrain._pump_meadow()
	terrain._scatter_meadow(waiting, waiting.mesh_instance, _zones())
	var stop: Array = terrain._meadow_job[3]
	gone.mesh_instance.queue_free()
	waiting.mesh_instance.queue_free()
	terrain._pump_meadow()
	assert_true(stop[0], "the one at work is told")
	await _finish(terrain)
	assert_false(gone.has("meadow"))
	assert_false(waiting.has("meadow"), "the one waiting was never started")
	terrain.free()


func test_the_terrain_goes_with_its_meadow_joined() -> void:
	var terrain := _terrain()
	var info := _chunk(terrain, IPIX)
	terrain._scatter_meadow(info, info.mesh_instance, _zones())
	terrain._pump_meadow()
	terrain._join_worker_tasks()
	assert_null(terrain._meadow_job)
	terrain.free()
	await wait_physics_frames(2)
	pass_test("the hand-over of a freed terrain is dropped")
