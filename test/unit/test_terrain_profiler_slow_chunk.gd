extends GutTest
## A chunk over TerrainProfiler.SLOW_CHUNK_USEC gets a line of its own, its phases dearest first: a
## village's chunks took 15-20 s each among hundreds of a few tens of ms, lost in the mean (2026-11-29).


func test_a_slow_chunk_line_names_it_and_ranks_its_phases() -> void:
	var line := TerrainProfiler.slow_chunk_line({"total": 15000000, "verts": 14000000, "v_grade_pad": 9000000,
			"normals": 600000, "verts_served": 0}, "hp_n8192_p214958663")
	assert_true(line.begins_with("chunk lent hp_n8192_p214958663 : 15.0 s"), line)
	assert_lt(line.find("verts=14000"), line.find("v_grade_pad=9000"), "dearest first")
	assert_lt(line.find("v_grade_pad=9000"), line.find("normals=600"))
	assert_eq(line.find("verts_served"), -1, "a count, not a time")


func test_the_gdscript_line_says_why_and_how_long() -> void:
	var line := TerrainProfiler.gdscript_line({"linear": [3, 45000000, 19600000], "river": [1, 2000000, 2000000]})
	assert_true(line.begins_with("4 chunk(s) en GDScript au lieu du C# : linear 3 (moy 15.0 s, max 19.6 s)"), line)
	assert_true(line.contains("river 1 (moy 2.0 s, max 2.0 s)"))


func test_a_chunk_says_why_it_left_the_csharp_loop() -> void:
	assert_eq(PlanetChunk.native_verts_refusal(false, true, null, false, false, false, false), "frame")
	assert_eq(PlanetChunk.native_verts_refusal(true, true, null, false, false, true, false), "profiling",
			"the rig first: it alone decides")
	assert_eq(PlanetChunk.native_verts_refusal(false, false, null, false, false, false, false), "legacy")
	var line := TerrainProfiler.slow_chunk_line({"total": 3000000, "verts": 2900000, "gd_reason": "linear"}, "k")
	assert_true(line.ends_with("| GDScript : linear"), line)


func test_the_refinement_counts_ride_the_line_not_its_phases() -> void:
	var line := TerrainProfiler.slow_chunk_line({"total": 3000000, "overlay": 2900000, "r_n_cells": 412.0,
			"r_n_samples": 20000.0, "r_n_pads": 37.0, "r_n_pad_corners": 300.0}, "k")
	assert_true(line.contains("affinage : 412 cellules, 20000 sous-sommets échantillonnés, 37 pads (300 coins)"), line)
	assert_eq(line.find("r_n_cells="), -1, "a count, not a time")
