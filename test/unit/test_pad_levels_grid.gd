extends GutTest
## PadLevels' neighbourhood grid (_Grid, settle's `grids`) and the seeds answered from the pads indexed under
## their uuid: the same pads touch, only the far ones are not looked at (2026-12-05: a village bed's remeasure
## spent 257 ms in settle).

const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0
const FINEST := 1 << 14


func _village(n: int, side_m: float, seed: int) -> PlanetData:
	var data := PlanetData.new()
	data.radius = RADIUS
	data.max_quadtree_depth = 14
	data.relief_signature = "grid-test"
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var recs: Array = []
	for k in n:
		var rec := PadBed.record("prop:p%d" % k, rng.randf_range(0.0, side_m) / MPD,
				rng.randf_range(0.0, side_m) / MPD, rng.randf_range(0.0, 180.0),
				rng.randf_range(0.6, 60.0), rng.randf_range(0.6, 60.0), rng.randf_range(0.0, 12.0), 0.0)
		rec["settled"] = {"z": rng.randf_range(95.0, 105.0), "span": 0.0, "talus_m": 6.0}
		recs.append(rec)
	data.register_pads(recs)
	return data


func test_the_grid_finds_the_same_neighbours() -> void:
	for seed in [1, 2, 3]:
		var data := _village(150, 600.0, seed)
		var idx: PadIndex = data._pads
		var grids := {}
		for rec: Dictionary in idx.all():
			var plain := PadLevels.touching(idx, rec, FINEST, MPD)
			var gridded := PadLevels.touching(idx, rec, FINEST, MPD, grids)
			plain.sort()
			gridded.sort()
			assert_eq(gridded, plain, "seed %d, %s" % [seed, rec["uuid"]])


func test_a_query_reaching_farther_than_the_grid_sees_every_pad() -> void:
	var data := _village(60, 300.0, 4)
	var idx: PadIndex = data._pads
	var huge := PadBed.record("prop:huge", 150.0 / MPD, 150.0 / MPD, 0.0, 400.0, 400.0, 8.0, 0.0)
	var grids := {}
	PadLevels.touching(idx, idx.all()[0], FINEST, MPD, grids)  # the grid sized on the village
	var plain := PadLevels.touching(idx, huge, FINEST, MPD)
	var gridded := PadLevels.touching(idx, huge, FINEST, MPD, grids)
	plain.sort()
	gridded.sort()
	assert_eq(gridded, plain)
	assert_gt(plain.size(), 10, "it touches most of the village")


func test_measured_again_in_one_batch_gives_the_levels_of_a_fresh_registration() -> void:
	var data := _village(120, 400.0, 5)
	var again: Array = []
	for rec: Dictionary in (data._pads as PadIndex).all():
		var r := PadBed.record(str(rec["uuid"]), float(rec["lon"]), float(rec["lat"]), float(rec["yaw"]),
				float(rec["hx"]), float(rec["hy"]), float(rec["apron_m"]), float(rec["z_off"]))
		r["settled"] = {"z": float(data._pad_alt[str(rec["uuid"])]["z"]) - 7.0, "span": 0.0, "talus_m": 6.0}
		again.append(r)
	data._pad_alt.clear()
	data.register_pads(again)
	var fresh := PlanetData.new()
	fresh.radius = RADIUS
	fresh.max_quadtree_depth = 14
	fresh.relief_signature = "grid-test"
	fresh.register_pads(again)
	for rec: Dictionary in (fresh._pads as PadIndex).all():
		var mine: Dictionary = (data._pads as PadIndex).get_rec(str(rec["uuid"]))
		assert_eq(float(mine["z"]), float(rec["z"]), str(rec["uuid"]))
		assert_eq(float(mine["talus_m"]), float(rec["talus_m"]), str(rec["uuid"]))
