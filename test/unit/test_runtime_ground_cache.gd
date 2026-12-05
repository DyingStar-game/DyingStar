extends GutTest
## The ground laid at run time in the chunk disk cache (2026-12-04). A mesh lists the pads, village grounds and
## roads, POI spheres and networked caves it was built with (PlanetData.runtime_ground_of_chunk), and a file
## stands while every element known now is in it as it is (PlanetTerrain._runtime_ground_fits): a building not
## received yet is no reason to rebuild, a new or moved one is. The chunks coarser than
## RUNTIME_GROUND_MIN_NSIDE take none of it, and draw the lines on the bake header's knots alone.

const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0
const FINEST := 1 << 14


class StreamedPack:
	extends ModifierPack

	func is_streamed() -> bool:
		return true


func _data() -> PlanetData:
	var data := PlanetData.new()
	data.radius = RADIUS
	data.max_quadtree_depth = 14
	data.relief_signature = "relief-test"
	return data


func _pad(uuid: String, north_m: float, z: float = 100.0) -> Dictionary:
	var rec := PadBed.record(uuid, 0.0, north_m / MPD, 0.0, 10.0, 10.0, 8.0, 0.0)
	rec["settled"] = {"z": z, "span": 0.0, "talus_m": 6.0}
	return rec


func _pixel() -> int:
	return HEALPix.vec2pix_nest(FINEST, HEALPix.lonlat2vec(0.0, 0.0))


# --- What a chunk lists ---------------------------------------------------------

func test_a_chunk_lists_its_pads_and_the_signature_is_stable() -> void:
	var a := _data()
	a.register_pad(_pad("prop:depot", 0.0))
	var listed := a.runtime_ground_of_chunk(FINEST, _pixel())
	assert_eq(listed.keys(), ["pad:prop:depot"])
	var b := _data()
	b.register_pad(_pad("prop:depot", 0.0))
	assert_eq(b.runtime_ground_of_chunk(FINEST, _pixel()), listed, "the same pad, another session: the same list")
	var moved := _data()
	moved.register_pad(_pad("prop:depot", 3.0))
	assert_ne(moved.runtime_ground_of_chunk(FINEST, _pixel())["pad:prop:depot"], listed["pad:prop:depot"],
			"moved: another signature")


func test_the_coarse_chunks_take_no_ground_laid_at_run_time() -> void:
	var data := _data()
	data.register_pad(_pad("prop:depot", 0.0))
	var p8 := HEALPix.vec2pix_nest(8, HEALPix.lonlat2vec(0.0, 0.0))
	assert_true(data.pads_for_chunk(8, p8).is_empty())
	assert_eq(data.runtime_ground_of_chunk(8, p8), {})
	var p16 := HEALPix.vec2pix_nest(16, HEALPix.lonlat2vec(0.0, 0.0))
	assert_false(data.runtime_ground_of_chunk(16, p16).is_empty(), "from n16 on, they do")


func test_the_signature_follows_the_content() -> void:
	var a := {"lon": 1.0, "lat": 2.0, "centerline": PackedVector2Array([Vector2(1, 2)])}
	assert_eq(PlanetData.ground_sig(a), PlanetData.ground_sig(a.duplicate(true)), "an equal record, another instance")
	assert_ne(PlanetData.ground_sig(a), PlanetData.ground_sig({"lon": 1.0, "lat": 2.5,
			"centerline": PackedVector2Array([Vector2(1, 2)])}))
	# Godot's hash has no seed: a constant here is a constant in every session.
	assert_eq(PlanetData.ground_sig({"uuid": "prop:a", "z": 100.0}), "%08x" % (hash({"uuid": "prop:a", "z": 100.0})
			& 0xFFFFFFFF))


func test_networked_pois_and_caves_are_listed_by_owner() -> void:
	var data := _data()
	var dir := HEALPix.lonlat2vec(0.0, 0.0)
	data.set_dynamic_crack_exclusions([{"dir": dir, "radius": 300.0, "id": "village-1"}])
	data.set_stargrot_runtime_pixels({_pixel(): {"mine:m1": "sig-m1"}})
	var listed := data.runtime_ground_of_chunk(FINEST, _pixel())
	assert_true(listed.has("poi:village-1"), str(listed))
	assert_eq(listed.get("cave:mine:m1"), "sig-m1")
	var coarse := data.runtime_ground_of_chunk(FINEST >> 3, _pixel() >> 6)
	assert_eq(coarse.get("cave:mine:m1"), "sig-m1", "a coarser chunk over the hole lists it too")
	assert_false(data.chunk_cache_ineligible(FINEST, _pixel(), true), "the client cache keys on them")
	assert_true(data.chunk_cache_ineligible(FINEST, _pixel()), "the server's collision cache does not")


# --- Whether a file stands ------------------------------------------------------

func test_a_file_stands_unless_the_ground_known_now_differs() -> void:
	var t := PlanetTerrain.new()
	t.planet_data = _data()
	t.planet_data.register_pad(_pad("prop:a", 0.0))
	var now := t.planet_data.runtime_ground_of_chunk(FINEST, _pixel())
	var with_b := now.duplicate()
	with_b["pad:prop:b"] = "sig-b"
	assert_true(t._runtime_ground_fits(with_b, now), "a building the file has and this session never heard of")
	assert_false(t._runtime_ground_fits({}, now), "a pad known now the file was built without")
	assert_false(t._runtime_ground_fits({"pad:prop:a": "other"}, now), "the pad moved or changed level")
	t._runtime_ground_went("pad:prop:b")
	assert_false(t._runtime_ground_fits(with_b, now), "one that went away this session")
	t.free()


func test_a_pad_moved_away_from_the_chunk_rebuilds_it() -> void:
	var t := PlanetTerrain.new()
	t.planet_data = _data()
	var have := {"pad:prop:a": "old"}
	t.planet_data.register_pad(_pad("prop:a", 30000.0))  # now 30 km north, another chunk's
	var now := t.planet_data.runtime_ground_of_chunk(FINEST, _pixel())
	assert_false(now.has("pad:prop:a"))
	assert_false(t._runtime_ground_fits(have, now), "known elsewhere: its old ground must go")
	t.free()


# --- The lines of a coarse chunk ------------------------------------------------

func test_a_coarse_chunk_draws_the_lines_on_the_header_knots() -> void:
	var data := _data()
	data._has_profiled_lines = 1
	data._line_pack = StreamedPack.new()
	var head := {"knots_along": PackedFloat64Array([0.0, 5000.0])}
	data._line_head_profiles = {7: head}
	data._line_from_bake = {7: true}
	data._grade_built = true
	data._grade_profiles = {7: {"knots_along": PackedFloat64Array([0.0, 10.0, 5000.0])}}
	assert_true(is_same(data.get_grade_profile(7, 8), head), "n8: the header's, whatever was merged")
	assert_false(is_same(data.get_grade_profile(7, 16), head), "n16 waits for its regions: the merged one")
	assert_false(is_same(data.get_grade_profile(7), head), "not a chunk builder")
	data._line_from_bake = {}
	assert_false(is_same(data.get_grade_profile(7, 8), head), "a line profiled at run time keeps its own")


func test_a_pad_level_stands_while_the_file_knows_more_pads() -> void:
	var t := PlanetTerrain.new()
	t.planet_data = _data()
	t.planet_data.register_pad(_pad("prop:a", 0.0, 90.0))
	var now := t.planet_data.runtime_ground_of_chunk(FINEST, _pixel())
	var shape := str(now["pad:prop:a"]).get_slice("/", 0)
	var have := {"pad:prop:a": shape + "/level-with-b", "pad:prop:b": "b/1"}
	assert_true(t._runtime_ground_fits(have, now), "prop:b not received yet: a's level in the file is the better one")
	have.erase("pad:prop:b")
	assert_false(t._runtime_ground_fits(have, now), "every pad here: the level must match")
	assert_false(t._runtime_ground_fits({"pad:prop:a": "moved/level", "pad:prop:b": "b/1"}, now),
			"moved: never")
	t.free()


func test_a_poi_sphere_signs_the_same_with_another_last_bit() -> void:
	var dir := HEALPix.lonlat2vec(12.3456789, -4.56789)
	var nudged := (dir + Vector3(1e-13, -1e-13, 1e-13)).normalized()
	assert_ne(dir, nudged)
	assert_eq(PlanetData.poi_ground_sig({"dir": dir, "radius": 300.0, "id": "v"}),
			PlanetData.poi_ground_sig({"dir": nudged, "radius": 300.0000001, "id": "v"}))
	assert_ne(PlanetData.poi_ground_sig({"dir": dir, "radius": 300.0, "id": "v"}),
			PlanetData.poi_ground_sig({"dir": HEALPix.lonlat2vec(12.3457, -4.56789), "radius": 300.0, "id": "v"}),
			"moved 1 m: another signature")
