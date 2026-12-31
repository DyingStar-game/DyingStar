extends GutTest
## PlanetTerrain.nova_job_order: the waiting Nova layings by urgency, the most urgent last, so that taking them
## off the end gives, one after the other, what scanning them all for the least urgency gave each time.


func test_popping_the_order_is_scanning_for_the_least_urgent_each_time() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var waiting := {}
	for id in 300:
		waiting[id + 1] = [rng.randf_range(-500.0, 2000.0) if id % 9 != 0 else 100.0]  # some ties
	var urgency := func(entry: Array) -> float: return float(entry[0])
	var order := PlanetTerrain.nova_job_order(waiting, urgency)
	assert_eq(order.size(), waiting.size())
	var left := waiting.duplicate()
	while not order.is_empty():
		var popped: int = order.pop_back()
		var best := -1
		var best_u := INF
		for id: int in left.keys():  # the old scan: the first of the least urgency, in the order they came
			var u := float(urgency.call(left[id]))
			if u < best_u:
				best_u = u
				best = id
		assert_eq(popped, best)
		left.erase(best)


func test_nothing_waiting_orders_nothing() -> void:
	assert_eq(PlanetTerrain.nova_job_order({}, func(_e: Array) -> float: return 0.0), [] as Array[int])


func test_keeping_a_few_keeps_the_most_urgent_in_the_same_order() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var waiting := {}
	for id in 500:
		waiting[id + 1] = [float(rng.randi_range(0, 60))]  # many ties
	var urgency := func(entry: Array) -> float: return float(entry[0])
	var all := PlanetTerrain.nova_job_order(waiting, urgency)
	var few := PlanetTerrain.nova_job_order(waiting, urgency, 32)
	assert_eq(few.size(), 32)
	assert_eq(few, all.slice(all.size() - 32), "the last 32 of the whole order, in order")


func test_ties_go_to_the_oldest_whatever_order_they_come_in() -> void:
	var waiting := {}
	for id: int in [9, 3, 7, 1, 5]:
		waiting[id] = [1.0]
	var urgency := func(entry: Array) -> float: return float(entry[0])
	assert_eq(PlanetTerrain.nova_job_order(waiting, urgency), [9, 7, 5, 3, 1] as Array[int], "the oldest last")
	assert_eq(PlanetTerrain.nova_job_order(waiting, urgency, 2), [3, 1] as Array[int])


func test_what_shows_the_biggest_comes_first() -> void:
	# A model is seen from as far as its size allows: the share of its view distance is how big it is on screen.
	var boulder := PlanetTerrain.nova_urgency(60.0, 1350.0)
	assert_lt(boulder, PlanetTerrain.nova_urgency(5000.0, 8637.0), "the boulder in front before the one kilometres away")
	assert_lt(boulder, PlanetTerrain.nova_urgency(60.0, 90.0), "and before the pebbles beside it")
	assert_lt(PlanetTerrain.nova_urgency(0.0, 1350.0), PlanetTerrain.nova_urgency(0.0, 90.0), "the big rocks first at one's feet")


func test_a_chunk_is_not_asked_for_the_layers_of_the_variants_it_lacks() -> void:
	var terrain: PlanetTerrain = autofree(PlanetTerrain.new())
	var mi: MeshInstance3D = autofree(MeshInstance3D.new())
	terrain._nova_descs = [{"variant": 4}, {"variant": 9}, {"variant": 1, "body_wide": true}]
	assert_true(terrain._nova_can_stand(mi, 1), "not known yet: asked")
	mi.set_meta("nova_present", {4: true})
	assert_true(terrain._nova_can_stand(mi, 0))
	assert_false(terrain._nova_can_stand(mi, 1), "no such ground round the chunk")
	assert_true(terrain._nova_can_stand(mi, 2), "a landform's layer crosses every ground")


func test_layers_of_few_cells_are_laid_together() -> void:
	var many := PlanetTerrain.NOVA_JOB_CELLS
	var cells := PackedInt64Array([64, many, 256, 0, many + 1, 16])
	var views := PackedFloat32Array([1500.0, 75.0, 230.0, 16000.0, 70.0, 230.0])
	var jobs := PlanetTerrain.nova_job_layers(PackedInt32Array([0, 1, 2, 3, 4, 5]), cells, views)
	assert_eq(jobs, [PackedInt32Array([3, 0, 2, 5]), PackedInt32Array([1]), PackedInt32Array([4])] as Array[PackedInt32Array],
			"the few together, the farthest seen first; what looks at many cells by itself")
	assert_eq(PlanetTerrain.nova_job_layers(PackedInt32Array([2]), cells, views), [PackedInt32Array([2])] as Array[PackedInt32Array])
	assert_eq(PlanetTerrain.nova_job_layers(PackedInt32Array(), cells, views).size(), 0, "nothing owed, nothing laid")
