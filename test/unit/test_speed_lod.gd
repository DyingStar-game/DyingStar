extends GutTest
## Fast flight coarsens the terrain (PlanetTerrain.speed_lod_scale): a step at its speed, left
## only below SPEED_LOD_EXIT of it.


func test_a_truck_keeps_full_detail() -> void:
	assert_eq(PlanetTerrain.speed_lod_scale(35.0, 1.0), 1.0)


func test_fast_flight_drops_one_level_then_two() -> void:
	assert_eq(PlanetTerrain.speed_lod_scale(999.0, 1.0), 1.0, "ordinary flight keeps full detail")
	assert_eq(PlanetTerrain.speed_lod_scale(1000.0, 1.0), 0.5)
	assert_eq(PlanetTerrain.speed_lod_scale(2999.0, 0.5), 0.5)
	assert_eq(PlanetTerrain.speed_lod_scale(3000.0, 0.5), 0.25)
	assert_eq(PlanetTerrain.speed_lod_scale(5000.0, 1.0), 0.25)


func test_a_step_held_is_left_only_well_below_its_speed() -> void:
	# 900 m/s: not enough to enter the first step, enough to stay in it.
	assert_eq(PlanetTerrain.speed_lod_scale(900.0, 1.0), 1.0)
	assert_eq(PlanetTerrain.speed_lod_scale(900.0, 0.5), 0.5)
	assert_eq(PlanetTerrain.speed_lod_scale(700.0, 0.5), 1.0)
	assert_eq(PlanetTerrain.speed_lod_scale(2500.0, 0.25), 0.25)
	assert_eq(PlanetTerrain.speed_lod_scale(2300.0, 0.25), 0.5)


func test_only_chunks_crossed_in_a_few_seconds_are_coarsened() -> void:
	assert_eq(PlanetTerrain.speed_lod_span(1000.0, 0.0), 8192.0)
	assert_eq(PlanetTerrain.speed_lod_span(4000.0, 8192.0), 32768.0)
	assert_eq(PlanetTerrain.speed_lod_span(1900.0, 32768.0), 32768.0, "held until well below it")
	assert_eq(PlanetTerrain.speed_lod_span(1000.0, 32768.0), 8192.0)
	var p := PlanetTerrain.LodPass.new()
	p.mult = 0.25
	p.full_mult = 1.0
	p.fast_span = PlanetTerrain.speed_lod_span(5000.0, 0.0)
	assert_eq(p.mult_of(10000.0), 0.25)
	assert_eq(p.mult_of(6000000.0), 1.0, "a base pixel is always cut")
	assert_eq(p.mult_of(10000.0, 20000.0), 0.25)
	assert_eq(p.mult_of(10000.0, 7000.0), 1.0, "nor is the ground flown over drawn any wider")


## Full detail back at once cut every ring of the landscape again in one update.
func test_a_frame_shares_its_time_between_the_ground_and_the_rocks() -> void:
	assert_eq(PlanetTerrain.budget_for(6.0, 30.0), 6.0, "a flight's slow frame is given no more than a quick one")
	assert_almost_eq(PlanetTerrain.budget_for(6.0, 60.0), 6.0 * 60.0 / 16.7, 0.001, "a loading's is")
	assert_eq(PlanetTerrain.budget_for(6.0, 500.0), 24.0)
	assert_eq(PlanetTerrain.nova_share(10.0, 5.0), 1.0, "at the ground the rocks ahead come first")
	assert_eq(PlanetTerrain.nova_share(0.0, 500.0), 1.0)
	assert_eq(PlanetTerrain.nova_share(10.0, 500.0), PlanetTerrain.NOVA_LEAST_SHARE)


func test_the_detail_comes_back_little_by_little() -> void:
	var scale := 0.5
	for i in 16:
		var next := PlanetTerrain.speed_lod_finer(scale, 1.0, 0.25)
		assert_between(next / scale, 1.0, 1.05)
		scale = next
	assert_lt(scale, 0.75, "half the way after 4 s")
	assert_eq(PlanetTerrain.speed_lod_finer(scale, 1.0, PlanetTerrain.SPEED_LOD_FINER_S), 1.0, "and no further")


## A slow frame delays the LOD update: the speed comes from the clock, not from the updates' nominal pace.
func test_a_slow_frame_does_not_inflate_the_speed() -> void:
	var t := PlanetTerrain.new()
	# 800 m/s, sampled every 320 ms: 256 m a sample, which read 1 024 m/s at a nominal 250 ms.
	for i in 5:
		t._cam_history.append(Vector3(256.0 * i, 0.0, 0.0))
		t._cam_history_ms.append(320 * i)
	t._update_speed_lod()
	assert_eq(t._speed_lod_scale, 1.0)
	t.free()
