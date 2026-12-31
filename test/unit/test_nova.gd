extends GutTest
## Nova: live inheritance, variant discovery from the QGIS export, the vertex palette and the
## scatter's determinism (docs/NOVA.md).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova.gd

const BODY := "test_body_nova"


func _body_with(variants: Array) -> NovaBody:
	var b := NovaBody.new()
	b.planet_name = BODY
	var vs: Array[Dictionary] = [NovaBody._variant(1, NovaBody.DEFAULT_KEY, {})]
	for z: Dictionary in variants:
		vs.append(NovaBody._variant(vs.size() + 1, NovaBody.zone_key(z), z))
	b.variants = vs
	for v in vs:
		b._id_by_key[v.key] = v.id
	return b


# ---------------------------------------------------------------------------
# Variants
# ---------------------------------------------------------------------------

func test_zone_key_keeps_text_attributes_only_sorted() -> void:
	var zone := {"biome_type": "outcrop-plateau", "rock_type": "corundum_red", "clarity": "milky",
			"density": 0.4, "name": "plateau_a", "color_hex": "#8a7080", "coverage": "full"}
	assert_eq(NovaBody.zone_key(zone), "outcrop-plateau|clarity=milky|rock_type=corundum_red")
	assert_eq(NovaBody.slug_of(NovaBody.attrs_of(zone)), "clarity-milky__rock_type-corundum_red")
	assert_eq(NovaBody.zone_key({}), NovaBody.DEFAULT_KEY, "no zone = the body's ground")


func test_a_numeric_attribute_never_splits_a_variant() -> void:
	var a := {"biome_type": "forest-boreal_forest", "density": 0.2}
	var b := {"biome_type": "forest-boreal_forest", "density": 0.9}
	assert_eq(NovaBody.zone_key(a), NovaBody.zone_key(b))


func test_tarsis_3_variants_are_its_corundum_rocks() -> void:
	if NovaBody.pack_for("tarsis_3") == null:
		pending("no tile service serves tarsis_3's modifiers")
		return
	var body := NovaBody.open_body("tarsis_3")
	assert_gt(body.variants.size(), 5, "the plateau zones carry several rocks")
	assert_eq(body.variants[0].key, NovaBody.DEFAULT_KEY)
	var rocks := {}
	for v in body.variants.slice(1):
		if v.attrs.has("rock_type"):
			assert_eq(v.biome_type, "outcrop-plateau", "Tarsis 3's rocks are its plateaus: %s" % v.key)
		rocks[v.attrs.get("rock_type", "")] = true
	assert_true(rocks.has("corundum_red"), "corundum_red is a variant")
	assert_true(rocks.has("corundum_blue"), "corundum_blue is a variant")
	assert_true(rocks.has("emery"), "emery is a variant: its two zones are missing from the coarsest pack level")
	var again := NovaBody.open_body("tarsis_3")
	assert_eq(again.fingerprint(), body.fingerprint(), "ids are stable for one export")


func test_an_unknown_zone_falls_back_to_the_body_ground() -> void:
	var body := _body_with([{"biome_type": "outcrop-plateau", "rock_type": "emery"}])
	assert_eq(body.variant_id_for_zone({"biome_type": "outcrop-plateau", "rock_type": "emery"}), 2)
	assert_eq(body.variant_id_for_zone({"biome_type": "icy-glacier"}), 1)
	assert_eq(body.variant_id_for_zone({}), 1)


# ---------------------------------------------------------------------------
# Live inheritance
# ---------------------------------------------------------------------------

func test_the_most_specific_level_wins_and_reverting_falls_back() -> void:
	var body := _body_with([{"biome_type": "test-nova_biome", "rock_type": "corundum_red"}])
	var v := body.variant(2)
	var arch := body.profile_for_edit(NovaBody.archetype_path("test-nova_biome"))
	var biome := body.profile_for_edit(NovaBody.body_biome_path(BODY, "test-nova_biome"))
	var own := body.profile_for_edit(NovaBody.variant_path(BODY, v))
	assert_eq(body.resolve(2, "ground/tile_m"), NovaSchema.default_of("ground/tile_m"), "default first")
	arch.set_own("ground/tile_m", 12.0)
	assert_eq(body.resolve(2, "ground/tile_m"), 12.0, "archetype")
	biome.set_own("ground/tile_m", 20.0)
	assert_eq(body.resolve(2, "ground/tile_m"), 20.0, "body biome over archetype")
	own.set_own("ground/tile_m", 30.0)
	assert_eq(body.resolve(2, "ground/tile_m"), 30.0, "variant over body biome")
	assert_eq(body.origin_of(2, "ground/tile_m"), NovaBody.variant_path(BODY, v))
	own.revert("ground/tile_m")
	assert_eq(body.resolve(2, "ground/tile_m"), 20.0, "revert: the body biome again")
	arch.set_own("ground/roughness", 0.5)
	assert_eq(body.resolve(2, "ground/roughness"), 0.5, "a key nobody below sets comes from the archetype, live")


func test_values_are_coerced_to_their_schema_kind_and_bounds() -> void:
	assert_eq(NovaSchema.coerce("ground/tile_m", 1.0e9), 200.0)
	assert_eq(NovaSchema.coerce("scatter/s1/seed", 12.7), 12)
	assert_eq(NovaSchema.coerce("scatter/s3/meshes", PackedStringArray(["a", "", "b"])), ["a", "b"])
	assert_ne(NovaSchema.default_of("scatter/s1/seed"), NovaSchema.default_of("scatter/s2/seed"),
			"each layer lays its own pattern by default")


# ---------------------------------------------------------------------------
# Vertex palette
# ---------------------------------------------------------------------------

func test_palette_is_one_hot_on_the_four_most_frequent_variants() -> void:
	var vid := PackedInt32Array([3, 3, 3, 7, 7, 2, 9, 11])
	var out := PlanetChunk.nova_palette(vid)
	var w: PackedByteArray = out[0]
	var pal: PackedByteArray = out[1]
	assert_eq(w.size(), vid.size() * 4)
	assert_eq(pal, PackedByteArray([3, 7, 2, 9]), "one palette for the chunk: by frequency, then id")
	for v in vid.size():
		var s := 0
		for c in 4:
			s += w[v * 4 + c]
		assert_eq(s, 255 if vid[v] != 11 else 0, "one-hot at vertex %d, nothing for a fifth variant" % v)
	assert_eq(w[0], 255, "variant 3 → slot 0")
	assert_eq(w[3 * 4 + 1], 255, "variant 7 → slot 1")
	out = PlanetChunk.nova_palette(vid, {0: {3: 0.5, 11: 0.5}})
	assert_eq((out[0] as PackedByteArray).slice(0, 4), PackedByteArray([128, 0, 0, 0]),
			"on a frontier with it, only the share of the variants the chunk carries")


func test_an_indexed_outline_answers_as_the_whole_outline() -> void:
	# nova_variant_in reads a zone's outline through its latitude bands and its tile-clip edges
	# (PlanetChunk._outline_holds on the entry's index): the same answer as _point_in_polygon_lonlat or _on_clip_edge on the whole
	# outline, bit for bit, on winding outlines clipped by a tile's box and on the clip edges themselves.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var mismatches := 0
	var inside := 0
	for shape in 12:
		var outline := []
		var count := 8 + shape * 40
		for k in count:
			var a := TAU * k / count
			var r := 0.6 + 0.35 * sin(a * (3 + shape % 5)) + rng.randf_range(-0.05, 0.05)
			outline.append([clampf(cos(a) * r, -0.7, 0.7), clampf(sin(a) * r * 0.4, -0.25, 0.25)])
		var e: Array = PlanetChunk.nova_entries(NovaBody.new(), [{"coverage": "polygon", "vertices": outline}])[0]
		for k in 3000:
			var lon := rng.randf_range(-0.8, 0.8)
			var lat := rng.randf_range(-0.3, 0.3)
			if k % 5 == 0:  # on a box edge, within the clip tolerance
				lon = [-0.7, 0.7][k % 2] + rng.randf_range(-1e-7, 1e-7)
			var whole := PlanetChunk._point_in_polygon_lonlat(lon, lat, outline) or PlanetChunk._on_clip_edge(lon, lat, outline)
			inside += int(whole)
			if PlanetChunk._outline_holds(e[6], lon, lat) != whole:
				mismatches += 1
	assert_eq(mismatches, 0, "the indexed outline answers as the whole one")
	assert_gt(inside, 3000, "and many places are inside")


func test_an_entry_reuses_the_index_its_zone_was_given() -> void:
	# A zone indexed where it was made (PlanetChunk.index_populate_zone) is not indexed again by Nova.
	var zone := {"coverage": "polygon", "vertices": [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0], [0.0, 1.0]]}
	PlanetChunk.index_populate_zone(zone)
	var e: Array = PlanetChunk.nova_entries(NovaBody.new(), [zone])[0]
	assert_true(is_same(e[6], zone[PlanetChunk.ZONE_INDEX_KEY]), "the zone's own index")
	var la := deg_to_rad(0.5)
	var lo := deg_to_rad(0.5)
	var dir := Vector3(cos(la) * cos(lo), sin(la), -cos(la) * sin(lo))  # lon = atan2(-z, x)
	assert_eq(PlanetChunk.nova_variant_in([e], dir), e[0], "inside")


# ---------------------------------------------------------------------------
# Scatter determinism
# ---------------------------------------------------------------------------

func test_hash_is_a_fixed_function() -> void:
	# Golden values: changing them moves every rock of every body for every player.
	assert_eq(NovaScatter.mix32(12345), 3431532870)
	assert_eq(NovaScatter.cell_hash(7, 3, 123456, 654321), 2595026070)


func test_a_cell_lays_the_same_object_every_time() -> void:
	var a := NovaScatter.cell_object(42, 0.9, 5, 1000, 2000)
	var b := NovaScatter.cell_object(42, 0.9, 5, 1000, 2000)
	assert_eq(a, b)
	assert_ne(NovaScatter.cell_object(43, 1.0, 5, 1000, 2000), NovaScatter.cell_object(42, 1.0, 5, 1000, 2000),
			"another seed, another pattern")


func test_a_parent_chunk_and_its_children_cover_the_same_cells() -> void:
	var sn := 1 << 14
	var parent := NovaScatter.chunk_cells(256, 1234, sn)
	assert_false(parent.is_empty())
	var cells := {}
	for c in 4:
		var child := NovaScatter.chunk_cells(512, 1234 * 4 + c, sn)
		assert_eq(child.face, parent.face)
		for y in child.r:
			for x in child.r:
				cells[Vector2i(child.x0 + x, child.y0 + y)] = true
	assert_eq(cells.size(), parent.r * parent.r, "the four children hold exactly the parent's cells")
	for y in parent.r:
		for x in parent.r:
			if not cells.has(Vector2i(parent.x0 + x, parent.y0 + y)):
				fail_test("cell %d,%d of the parent is in no child" % [x, y])
				return


func test_a_layer_is_laid_only_on_chunks_fine_enough() -> void:
	assert_true(NovaScatter.chunk_cells(1024, 0, 512).is_empty(), "coarser than the chunk")
	assert_true(NovaScatter.chunk_cells(16, 0, 16 << (NovaScatter.MAX_DEPTH + 1)).is_empty(), "too many cells")
	assert_false(NovaScatter.chunk_cells(16, 0, 16 << NovaScatter.MAX_DEPTH).is_empty())


func test_scatter_level_follows_the_spacing() -> void:
	var r := 6356000.0
	var n := NovaScatter.scatter_nside(r, 10.0)
	var side := HEALPix.pixel_side_length(n, r)
	assert_between(side, 10.0 / 1.5, 10.0 * 1.5, "cells of ~10 m (got %.1f m)" % side)


func test_the_scatter_keeps_a_small_radius_round_a_poi_clear_not_its_sphere() -> void:
	var data := PlanetData.new()
	data.radius = 6356000.0
	var poi := HEALPix.lonlat2vec(10.0, 20.0)
	data.set_crack_exclusions([{"dir": poi, "radius": 25000.0}])  # a city's sphere: 25 km
	var north: Vector3 = Planet.local_axes(poi)[1]
	var at := func(metres: float) -> Vector3: return (poi + north * (metres / data.radius)).normalized()
	var near := NovaClearance.for_chunk(data, 8192, HEALPix.vec2pix_nest(8192, poi))
	assert_not_null(near, "the chunk at the POI meets it")
	if near == null:
		return
	assert_eq(near.share_at(poi), 0.0, "nothing at the centre")
	assert_eq(near.share_at(at.call(NovaClearance.POI_CLEAR_M * 0.9)), 0.0, "nor within the small radius")
	assert_between(near.share_at(at.call(NovaClearance.POI_CLEAR_M + NovaClearance.POI_FADE_M * 0.5)), 0.2, 0.8,
			"fewer and fewer toward it")
	assert_eq(near.share_at(at.call(NovaClearance.POI_CLEAR_M + NovaClearance.POI_FADE_M + 5.0)), 1.0, "everything past it")
	# A large object must not reach into the clear ground though its middle is outside.
	var edge: Vector3 = at.call(NovaClearance.POI_CLEAR_M + NovaClearance.POI_FADE_M + 5.0)
	assert_lt(near.share_for(edge, 40.0), 1.0, "an object 40 m wide standing 5 m out reaches in")
	# 5 km from the centre, well inside the 25 km sphere: the scatter is laid as anywhere.
	var far: Vector3 = at.call(5000.0)
	assert_null(NovaClearance.for_chunk(data, 8192, HEALPix.vec2pix_nest(8192, far)), "nothing to keep clear of 5 km out")


func test_the_pads_read_once_give_nearest_to_the_bit() -> void:
	var mpd := 6356000.0 * PI / 180.0
	var pads := []
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in 9:
		pads.append({"uuid": "pad-%d" % i, "lon": 10.0 + rng.randf_range(-0.002, 0.002),
				"lat": 20.0 + rng.randf_range(-0.002, 0.002), "yaw": rng.randf_range(-PI, PI),
				"hx": rng.randf_range(1.0, 12.0), "hy": rng.randf_range(1.0, 12.0)})
	pads.append(pads[3].duplicate())  # two pads on the same footprint: nearest's tie rule
	var frames := PadBed.frames(pads)
	for k in 3000:
		var at := Vector2(10.0 + rng.randf_range(-0.003, 0.003), 20.0 + rng.randf_range(-0.003, 0.003))
		var want: float = PadBed.nearest(pads, at, mpd)["d"]
		var got := PadBed.nearest_d(frames, at, mpd)
		if got != want:
			fail_test("at %s: %.17f, nearest %.17f" % [at, got, want])
			return
	assert_eq(PadBed.nearest_d([], Vector2(10.0, 20.0), mpd), INF, "no pad")


func test_a_draw_stops_the_clearance_without_changing_the_decision() -> void:
	var data := PlanetData.new()
	data.radius = 6356000.0
	var poi := HEALPix.lonlat2vec(10.0, 20.0)
	data.set_crack_exclusions([{"dir": poi, "radius": 25000.0}])
	var c := NovaClearance.for_chunk(data, 8192, HEALPix.vec2pix_nest(8192, poi))
	assert_not_null(c)
	if c == null:
		return
	var north: Vector3 = Planet.local_axes(poi)[1]
	var east: Vector3 = Planet.local_axes(poi)[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for k in 2000:
		var at := (poi + (north * rng.randf_range(-300.0, 300.0) + east * rng.randf_range(-300.0, 300.0))
				/ data.radius).normalized()
		var reach := rng.randf_range(0.0, 30.0)
		var draw := rng.randf()
		var whole := c.share_for(at, reach)
		assert_eq(draw >= c.share_for(at, reach, draw), draw >= whole, "same decision at draw %.3f" % draw)
		if c.share_for(at, reach, draw) > draw:
			assert_eq(c.share_for(at, reach, draw), whole, "and the share itself when the object is kept")


func test_a_cancelled_chunk_lays_nothing() -> void:
	var grid := PackedVector3Array()
	grid.resize(4)
	var vid := PackedInt32Array([0, 0, 0, 0])
	var desc := {"variant": 0, "nside": 8192 << 2, "cell_side_m": 5.0, "view_m": 100.0}
	assert_false(NovaScatter.chunk_cells(8192, 0, desc.nside).is_empty(), "the layer has cells on the chunk")
	assert_eq(NovaScatter.lay_chunk([desc], 8192, 0, NovaScatter.Ground.new(1, grid, vid, Vector3.ZERO), {}, [true]), {})


func test_the_atlas_places_are_inside_their_variant() -> void:
	if NovaBody.pack_for("tarsis_3") == null:
		pending("no tile service serves tarsis_3's modifiers")
		return
	var body := NovaBody.open_body("tarsis_3")
	var atlas := NovaAtlas.load_or_build(body, NovaBody.pack_for("tarsis_3"), 1024)
	for v in body.variants:
		# A variant only the coarse levels of the pack hold has no place: nothing of it at ground level.
		var spots: Array = atlas.spots.get(v.id, [])
		if v.attrs.has("rock_type"):
			assert_false(spots.is_empty(), "%s has a place to go to" % v.label)
		for s: Dictionary in spots.slice(0, 5):
			assert_eq(atlas.variant_at(body, s.dir), int(v.id), "a spot of %s lies in it" % v.label)
		var edges: Array = atlas.edges.get(v.id, [])
		if not edges.is_empty():
			var e: Dictionary = edges[0]
			assert_ne(int(e.other), int(v.id), "a frontier is with another variant")
	assert_eq(atlas.map.get_size(), NovaAtlas.MAP_SIZE)
	var red: Dictionary = atlas.spots[body.variant_id_for_zone({"biome_type": "outcrop-plateau",
			"clarity": "milky", "rock_type": "corundum_red"})][0]
	assert_eq(atlas.map.get_pixelv(NovaAtlas.map_pixel(red.dir)).r8, atlas.variant_at(body, red.dir),
			"the globe's map shows the variant that is there")
	var zoned := 0
	var data := atlas.map.get_data()
	for k in range(0, data.size(), 97):
		zoned += 1 if data[k] > 1 else 0
	assert_gt(float(zoned) / (data.size() / 97.0), 0.6,
			"the map shows the zones whole, as far chunks do, not only the outlines the export level keeps")


func test_the_zones_read_back_are_the_zones_written() -> void:
	# A streamed pack's variants are read from disk once found (NovaBody.zones_cache_path): the same zones must
	# come back, to the bit, or the ids baked into the chunks would move.
	var path := "user://test_nova_zones.var"
	var zones := {
		"outcrop-plateau|clarity=milky|rock_type=corundum_red": {"biome_type": "outcrop-plateau", "clarity": "milky",
				"rock_type": "corundum_red", "density": 0.1 + 0.2, "coverage": PackedFloat64Array([1e-17, 3.5])},
		"dunes": {"biome_type": "dunes", "depth": 12},
	}
	NovaBody.write_zones(path, zones)
	var back: Variant = NovaBody.read_zones(path)
	assert_eq(var_to_str(back), var_to_str(zones), "the zones come back whole")
	assert_eq(float((back as Dictionary).values()[0]["density"]), 0.1 + 0.2, "a double stays a double")
	AtomicFile.write_buffer(path, var_to_bytes({"format": NovaBody.ZONES_FORMAT + 1, "zones": zones}))
	assert_null(NovaBody.read_zones(path), "another format is read again from the pack")
	AtomicFile.write_buffer(path, var_to_bytes("not the zones"))
	assert_null(NovaBody.read_zones(path), "nor is a file that holds something else")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	assert_null(NovaBody.read_zones(path), "no file, nothing")
	assert_eq(NovaBody.zones_cache_path(null), "", "no pack, no cache")


func test_a_model_is_read_once_for_every_variant() -> void:
	# The scene a model comes from is freed once its mesh is taken: without a memory, each of the 12 variants read
	# the same models again (~200 loads as the player's planet arrived, 27 s of the scatter's setup).
	var path := "res://scenes/planet/nova/assets/rock_sculpted/sculpted_boulder_01.glb"
	var first := NovaScatter.load_mesh(path)
	assert_not_null(first, "the model gives a mesh")
	assert_same(NovaScatter.load_mesh(path), first, "read once: the same mesh the second time")


func test_the_sand_settings_change_nothing_by_default() -> void:
	var white := Color(1.0, 1.0, 1.0)
	for key: String in ["ground/tint", "ground/layer2_tint", "ground/layer3_tint"]:
		assert_eq(NovaSchema.default_of(key), white, "%s: white, no tint" % key)
	for key: String in ["ground/own_color", "ground/roughness_offset", "ground/layer2_roughness", "ground/layer3_roughness",
			"ground/grain_strength", "ground/sparkle_strength"]:
		assert_eq(NovaSchema.default_of(key), 0.0, "%s: off" % key)


func test_colours_are_coerced_from_a_color_text_or_list() -> void:
	assert_eq(NovaSchema.coerce("ground/tint", Color(0.9, 0.8, 0.7, 0.2)), Color(0.9, 0.8, 0.7, 1.0), "opaque")
	assert_eq(NovaSchema.coerce("ground/tint", "#ff8000"), Color(1.0, 128.0 / 255.0, 0.0, 1.0))
	assert_eq(NovaSchema.coerce("ground/layer2_tint", [0.5, 2.0, -1.0]), Color(0.5, 1.0, 0.0, 1.0), "clamped")
	assert_eq(NovaSchema.coerce("ground/layer3_tint", 3), Color(1.0, 1.0, 1.0), "anything else is white")


func test_the_sand_settings_are_packed_where_the_shader_reads_them() -> void:
	var body := _body_with([{"biome_type": "test-nova_biome"}])
	var own := body.profile_for_edit(NovaBody.body_biome_path(BODY, "test-nova_biome"))
	var values := {"ground/parallax_cm": 1.5, "ground/grain_strength": 0.8, "ground/grain_tile_cm": 25.0,
			"ground/own_color": 0.75, "ground/tint": Color(0.9, 0.85, 0.7), "ground/sparkle_strength": 0.4,
			"ground/layer2_tint": Color(0.7, 0.6, 0.5), "ground/layer2_roughness": -0.3,
			"ground/layer3_tint": Color(0.5, 0.5, 0.5), "ground/layer3_roughness": 0.2,
			"ground/sparkle_density": 0.35, "ground/roughness_offset": 0.3, "ground/night_share": 0.5,
			"ground/night_tint": Color(0.6, 0.35, 0.65), "ground/layer2_night_tint": Color(0.65, 0.1, 0.2),
			"ground/layer2_soft": 0.3, "ground/ripples": 0.9, "ground/overcast_shade": 0.7, "ground/night_glow": 0.2,
			"ground/layer3_night_tint": Color(0.9, 0.4, 0.6)}
	for k: String in values:
		own.set_own(k, values[k])
	var mat := body.build_material(null)
	var img: Image = body._params_img
	assert_eq(img.get_width(), NovaBody.PARAM_COLUMNS)
	var near := func(a: Color, b: Color, what: String) -> void:
		for c in 4:
			assert_almost_eq(a[c], b[c], 1e-5, "%s (channel %d)" % [what, c])
	near.call(img.get_pixel(7, 2), Color(0.015, 1.0, 0.25, 0.75), "7: parallax (m), texture contrast, grain tile (m), own colour")
	near.call(img.get_pixel(8, 2), Color(0.9, 0.85, 0.7, 0.4), "8: tint, sparkle")
	near.call(img.get_pixel(9, 2), Color(0.7, 0.6, 0.5, -0.3), "9: second material's tint, roughness offset")
	near.call(img.get_pixel(10, 2), Color(0.5, 0.5, 0.5, 0.2), "10: third material's")
	assert_almost_eq(img.get_pixel(12, 2).r, 0.35, 1e-5, "12: sparkle density")
	assert_almost_eq(img.get_pixel(12, 2).g, 0.3, 1e-5, "12: the first material's roughness offset")
	assert_almost_eq(img.get_pixel(12, 2).b, 0.8, 1e-5, "12: the micro-grain's strength (7.y is the texture contrast)")
	near.call(img.get_pixel(23, 2), Color(0.6, 0.35, 0.65, 0.5), "23: the tint when the star is low, how much of it")
	near.call(img.get_pixel(24, 2), Color(0.65, 0.1, 0.2, 0.3), "24: the second material's, the softness of its edge")
	near.call(img.get_pixel(25, 2), Color(0.9, 0.7, 0.2, 0.0), "25: the wind ripples, the overcast's modelling, the glow at night")
	near.call(img.get_pixel(26, 2), Color(0.9, 0.4, 0.6, 0.0), "26: the third material's tint when the star is low")
	near.call(img.get_pixel(8, 1), Color(1.0, 1.0, 1.0, 0.0), "a variant left alone: white, no sparkle")
	assert_eq(img.get_pixel(23, 1).a, 0.0, "a variant left alone: the same colour from morning to night")
	assert_almost_eq(img.get_pixel(24, 1).a, 0.07, 1e-5, "and the second material's edge as it always was")
	near.call(img.get_pixel(25, 1), Color(0.0, 0.0, 0.0, 0.0), "no ripples, no modelling, no glow")
	# In the game the micro-grain comes with the texture arrays, from a thread (NovaBody._refresh_textures_later).
	body.join_textures()
	assert_true(body.means_ready, "the ground's mean colours were read with them: the massifs' tiles may ask for them")
	await get_tree().process_frame
	assert_not_null(mat.get_shader_parameter("nova_grain"), "the micro-grain texture")


func test_the_crystals_wear_the_patches_and_the_tints_of_their_ground() -> void:
	# crystal_field.gdshader draws the ground's patches again at the crystals' feet and on the mounds: its materials
	# hold the ground profile's numbers, copied by hand.
	const KEYS := {"patch_share": "layer2_share", "patch_m": "layer2_patch_m", "patch_soft": "layer2_soft"}
	const BED_KEYS := {"bed_contrast": "texture_contrast", "bed_roughness": "roughness", "bed_tile_m": "detail_tile_m",
			"bed_far_tile_m": "tile_m",
			"bed_tint": "tint", "bed_patch_tint": "layer2_tint", "bed_night_tint": "night_tint",
			"bed_night_patch_tint": "layer2_night_tint"}
	var ground: Dictionary = load("res://nova/archetypes/crystalline-crystalline_fields.tres").values
	var folder := "res://assets/planets/tarsis_3/environment/crystal_field/"
	for piece: String in ["shard", "block", "bed"]:
		var mat: ShaderMaterial = load(folder + "crystal_field_%s.tres" % piece)
		var keys := KEYS.merged(BED_KEYS) if piece == "bed" else KEYS
		for k: String in keys:
			var own: Variant = mat.get_shader_parameter(k)
			assert_not_null(own, "%s: %s is written in the material" % [piece, k])
			if own == null:
				continue
			var want: Variant = ground["ground/" + keys[k]]
			if want is Color:
				want = Vector3(want.r, want.g, want.b)
				assert_almost_eq((own as Vector3).distance_to(want), 0.0, 1e-4, "%s: %s" % [piece, k])
			else:
				assert_almost_eq(float(own), float(want), 1e-4, "%s: %s" % [piece, k])
	var bed: ShaderMaterial = load(folder + "crystal_field_bed.tres")
	assert_almost_eq(float(bed.get_shader_parameter("bed_gain")), float(ground["ground/texture_gain"]) * 0.4, 1e-3,
			"the ground's gain, times the terrain's albedo_multiplier")


func test_the_crystals_collide_one_by_one() -> void:
	# One hull round a whole cluster would stop a player in the air between its crystals.
	var folder := "res://assets/planets/tarsis_3/environment/crystal_field/"
	for model: Array in [["cluster_01", 3], ["cluster_02", 3], ["cluster_03", 3], ["giant_01", 5], ["giant_02", 5], ["mound_01", 1],
			["mound_02", 1], ["mound_03", 1], ["blade_01", 1], ["blade_02", 1], ["blade_03", 1]]:
		var shapes := NovaScatter.scene_shapes(folder + "crystal_%s.glb" % model[0])
		assert_gte(shapes.size(), int(model[1]), "%s: its pieces" % model[0])
		for part: Array in shapes:
			assert_true(part[0] is ConvexPolygonShape3D, "%s: convex pieces" % model[0])


func test_a_model_with_levels_of_detail_is_one_mesh_with_its_levels() -> void:
	# The art guide's _LOD0 … _LOD3 meshes: one mesh (LOD0) carrying the others as its own levels, not the four
	# merged and drawn on top of each other.
	var root := Node3D.new()
	var tris := {}
	for n in 3:
		var sphere := SphereMesh.new()
		sphere.radial_segments = 32 >> n
		sphere.rings = 16 >> n
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
		var mi := MeshInstance3D.new()
		mi.name = "rock_LOD%d" % n
		mi.mesh = mesh
		if n == 2:
			mi.set_meta(&"extras", {"lod_error_m": 0.25})
		root.add_child(mi)
		tris[n] = (sphere.get_mesh_arrays()[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var levels := NovaScatter.lod_levels(root.get_children())
	assert_eq(levels.size(), 3, "three levels found by name")
	var whole := NovaScatter.with_lods(levels)
	assert_eq(whole.get_surface_count(), 1, "one surface, like LOD0")
	var arrays := whole.surface_get_arrays(0)
	assert_eq((arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3, tris[0], "drawn close as LOD0")
	var surface := RenderingServer.mesh_get_surface(whole.get_rid(), 0)
	assert_eq((surface["lods"] as Array).size(), 2, "LOD1 and LOD2 as its levels")
	assert_true(NovaScatter.lod_error(root.get_child(2)) == 0.25, "the exporter's error is used when given")
	assert_eq(NovaScatter.lod_levels([root.get_child(1)]), {}, "no LOD0, no levels")
	root.free()


func test_a_layer_kept_to_a_landform_lies_in_its_zones() -> void:
	# A layer's "site" (NovaSites): everywhere, a landform, or one of its zones.
	var sites := preload("res://scenes/planet/nova/nova_sites.gd")
	var canyon: int = sites.SITES.map(func(e: Array) -> String: return e[0]).find("canyon")
	var foot: int = sites.SITES.map(func(e: Array) -> String: return e[0]).find("canyon/wall_foot")
	var bed: int = sites.SITES.map(func(e: Array) -> String: return e[0]).find("canyon/bed")
	assert_true(sites.keeps(0, ""), "an ordinary layer lies anywhere")
	assert_true(sites.keeps(0, "canyon/bed"), "the canyons included")
	assert_false(sites.keeps(canyon, ""), "a canyon layer: not off the canyons")
	assert_true(sites.keeps(canyon, "canyon/wall_foot"), "but on any zone of theirs")
	assert_true(sites.keeps(foot, "canyon/wall_foot"), "a zone's layer on its zone")
	assert_false(sites.keeps(foot, "canyon/bed"), "not on another")
	assert_false(sites.keeps(bed, "canyonx/bed"), "a landform is its whole name")
	var off: int = sites.SITES.map(func(e: Array) -> String: return e[0]).find("!canyon")
	assert_true(sites.keeps(off, ""), "a layer kept off the canyons lies off them")
	assert_false(sites.keeps(off, "canyon/bed"), "not in their bed")
	assert_false(sites.keeps(off, "canyon/wall_foot"), "nor at their walls' foot")
	assert_true(sites.keeps(off, "canyonx"), "a landform is its whole name")
	assert_true(sites.is_exclusion(off) and not sites.is_exclusion(canyon), "it is the only exclusion")
	assert_eq(sites.PackCanyonSite.canyon_zone(0.85), "canyon/wall_foot", "a talus is a wall's foot")
	assert_eq(sites.PackCanyonSite.canyon_zone(0.3), "canyon/bed", "the floor far from the walls is the bed")
	assert_eq(sites.PackCanyonSite.canyon_zone(0.0), "", "a cliff is nowhere")
	# The editor's list is the registry's, in its order (a layer stores the index).
	var row := NovaSchema.field(NovaSchema.scatter_key(1, "site"))
	assert_eq(Array(row[7]), sites.labels(), "the Nova editor lists the declared sites")
	assert_eq(int(row[4]), sites.SITES.size() - 1, "and all of them")
	# A pack canyon's point (CanyonPackSetNative.ShadeAt: canyon weight, floor weight, band).
	var pack: GDScript = sites.PackCanyonSite
	assert_eq(pack.canyon_zone(pack.debris_weight(Vector4(1.0, 0.95, 0.0, 0.0))), "canyon/bed", "its bed")
	assert_eq(pack.canyon_zone(pack.debris_weight(Vector4(1.0, 0.1, 0.0, 0.0))), "canyon/wall_foot",
			"its floor against the walls")
	assert_eq(pack.canyon_zone(pack.debris_weight(Vector4(1.0, 0.0, 4.0, 0.0))), "canyon/wall_foot", "a cone")
	assert_eq(pack.canyon_zone(pack.debris_weight(Vector4(1.0, 0.0, 1.0, 0.0))), "", "not a cliff")
	assert_eq(pack.canyon_zone(pack.debris_weight(Vector4(0.0, 0.0, 5.0, 0.0))), "", "nor the plateau")


func test_rocks_laid_in_plain_view_come_up_slowly() -> void:
	assert_eq(NovaScatter.grown_at(0.0), 0.0, "nothing yet")
	assert_between(NovaScatter.grown_at(NovaScatter.GROW_MS * 0.5), 0.3, 0.7)
	assert_eq(NovaScatter.grown_at(NovaScatter.GROW_MS * 3.0), 1.0, "whole, and it stays")
	for path: String in ["res://scenes/planet/nova/nova_rock.gdshader", "res://scenes/planet/nova/corundum_crystal.gdshader"]:
		assert_true((load(path) as Shader).code.contains("VERTEX *= grown"), path)


## The game view is a tool's scene that no other test opens: a name it uses and the game no longer has stops it from opening.
func test_the_game_view_compiles() -> void:
	assert_true((load("res://addons/nova/nova_world.gd") as GDScript).can_instantiate(), "nova_world.gd")


func test_a_body_setting_is_the_body_s_own_for_every_variant() -> void:
	var body := _body_with([{"biome_type": "test-nova_biome"}, {"biome_type": "test-nova_other"}])
	body.profile_for_edit(NovaBody.body_biome_path(BODY, "test-nova_biome")).set_own("body/sea_level_m", 99.0)
	assert_eq(body.resolve(2, "body/sea_level_m"), 0.0, "a biome file does not set the body's sea")
	body.profile_for_edit(NovaBody.enable_path(BODY)).set_own("body/sea_level_m", -150.0)
	for id in [1, 2, 3]:
		assert_eq(body.resolve(id, "body/sea_level_m"), -150.0, "variant %d" % id)
		assert_eq(body.origin_of(id, "body/sea_level_m"), NovaBody.enable_path(BODY))


func test_the_sea_material_is_a_body_setting_empty_by_default() -> void:
	var body := _body_with([{"biome_type": "test-nova_biome"}])
	assert_eq(body.sea_material_path(), "", "empty: the planet's own material (PlanetData.sea_surface_material)")
	assert_eq(body.sea_material_path(true), "")
	body.profile_for_edit(NovaBody.body_biome_path(BODY, "test-nova_biome")).set_own("body/sea_material", "res://a.tres")
	assert_eq(body.sea_material_path(), "", "a biome file does not set the body's sea")
	body.profile_for_edit(NovaBody.enable_path(BODY)).set_own("body/sea_material", "res://bench/sea_b.gdshader")
	assert_eq(body.sea_material_path(), "res://bench/sea_b.gdshader", "the bench's swap point")
	assert_eq(body.sea_material_path(true), "", "from afar: empty unless set (PlanetData's own, else the baseline)")
	assert_eq(NovaSchema.coerce("body/sea_material", null), "")


func test_the_sea_optics_and_wind_are_body_settings_with_clear_water_defaults() -> void:
	var body := _body_with([{"biome_type": "test-nova_biome"}, {"biome_type": "test-nova_other"}])
	assert_eq(body.resolve(1, "body/sea_wind_mps"), -1.0, "the weather's wind by default")
	assert_eq(body.resolve(1, "body/sea_far_distance_m"), 20000.0, "near technique under the aerial table's 50 km")
	var a := Vector3(body.resolve(1, "body/sea_absorption_r"), body.resolve(1, "body/sea_absorption_g"),
			body.resolve(1, "body/sea_absorption_b"))
	assert_eq(a, PlanetSea.DEFAULT_ABSORPTION, "clear ocean water, as the shader's own defaults")
	assert_eq(body.resolve(1, "body/sea_backscatter_m"), PlanetSea.DEFAULT_BACKSCATTER)
	assert_true(a.x > a.y and a.y > a.z, "red goes first, blue last")
	body.profile_for_edit(NovaBody.body_biome_path(BODY, "test-nova_biome")).set_own("body/sea_wind_mps", 12.0)
	assert_eq(body.resolve(2, "body/sea_wind_mps"), -1.0, "a biome file does not set the body's sea")
