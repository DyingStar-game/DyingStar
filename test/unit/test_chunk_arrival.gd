extends GutTest
## ChunkArrival: the timing of a chunk from wanted to on screen, and the report lines.


func _locate(_key: String) -> String:
	return "file:slots"


func test_cache_chunk_phases() -> void:
	var info := {"_ca_admit": 1200, "_ca_read0": 1250, "_ca_read1": 1400}
	var ph := ChunkArrival.phases_of(info, 1000, 1500)
	assert_eq(ph["admission"], 200)
	assert_eq(ph["lecture"], 150)
	assert_eq(ph["assemblage"], 100)
	assert_false(ph.has("construction"))


func test_rejected_read_then_build_waits_from_the_read() -> void:
	var info := {"_ca_admit": 1000, "_ca_read0": 1000, "_ca_read1": 1100, "_ca_task0": 4100, "_ca_task1": 9100}
	var ph := ChunkArrival.phases_of(info, 1000, 9200)
	assert_eq(ph["file"], 3000)
	assert_eq(ph["construction"], 5000)
	assert_eq(ph["assemblage"], 100)


func test_assembled_reports_route_and_slow_chunk() -> void:
	var probe := ChunkArrival.new("tarsis_3")
	probe.wanted(["hp_n4_p48"], {"hp_n4_p48": {}}, 0)
	var info := {"key": "hp_n4_p48", "lod": 3, "_ca_admit": 100, "_ca_task0": 19400, "_ca_task1": 39000,
			"_ca_route": "exclu:plus_grossier_que_regions_lignes", "_ca_wait": "slots"}
	probe.assembled(info, 39050)
	var lines := probe.report_lines(40000, _locate)
	assert_eq(lines.size(), 3, str(lines))
	assert_string_contains(lines[1], "exclu:plus_grossier_que_regions_lignes ×1")
	assert_string_contains(lines[2], "lent hp_n4_p48 lod3 : 39.0 s")
	assert_string_contains(lines[2], "file 19.3 (slots)")
	assert_false(info.has("_ca_admit"), "the active chunk's info must not keep this trip's stamps")


func test_waiting_and_abandoned() -> void:
	var probe := ChunkArrival.new("p")
	probe.wanted(["a", "b"], {"a": {}, "b": {}}, 0)
	probe.wanted([], {"a": {}}, 500)
	var lines := probe.report_lines(3000, _locate)
	assert_string_contains(lines[0], "1 voulus en attente, 1 abandonnés")
	assert_string_contains(lines[1], "en attente : file:slots 1")
	assert_string_contains(lines[2], "a 3.0 s (file:slots)")


func test_nothing_to_say() -> void:
	assert_eq(ChunkArrival.new("p").report_lines(10000, _locate).size(), 0)


func test_percentile() -> void:
	var s := PackedInt32Array([10, 20, 30, 40, 50, 60, 70, 80, 90, 100])
	assert_eq(ChunkArrival.percentile(s, 0.5), 50.0)
	assert_eq(ChunkArrival.percentile(s, 0.9), 90.0)
	assert_eq(ChunkArrival.percentile(PackedInt32Array(), 0.5), 0.0)


func test_admission_cost_line() -> void:
	var probe := ChunkArrival.new("p")
	var info := {"key": "hp_n16_p826", "nside": 16, "lod": 3}
	ChunkArrival.step_cost(info, "cache", Time.get_ticks_usec() - 4000)
	probe.admit_cost(5000, info)
	probe.admit_cost(1000, {"key": "b", "nside": 2048, "lod": 1})
	var lines := probe.report_lines(10000, _locate)
	assert_string_contains(lines[1], "admission : 2 chunks, 3.00 ms/chunk")
	assert_string_contains(lines[1], "pire 5.0 ms : hp_n16_p826 n16 lod3 (cache 4.0)")
	assert_false(info.has("_ca_steps"))


func test_a_wanted_chunk_found_on_screen_is_no_longer_waiting() -> void:
	var probe := ChunkArrival.new("p")
	probe.wanted(["a", "b"], {"a": {}, "b": {}}, 0)
	var lines := probe.report_lines(3000, func(key: String) -> String:
		return ChunkArrival.DRAWN if key == "a" else "file:slots")
	assert_string_contains(lines[0], "1 voulus en attente")
