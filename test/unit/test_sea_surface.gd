extends GutTest
## The level sea (PlanetData.sea_surface, PlanetChunk.add_sea_surface): a surface of the chunk's own grid at
## the body's radius + sea level, on the chunks whose ground goes below it, with the water depth on every
## vertex. What this file checks:
##   1. off by default, and a body that leaves it off builds the very mesh it built before;
##   2. every sea vertex is at the sea level, and its depth is the sea level minus the drawn ground there;
##   3. the quads kept are exactly those with water over one corner at least (the shore is the depth test's);
##   4. a dry chunk has no sea, a drowned one has every quad;
##   5. an edge stitched to a coarser neighbour lies on that neighbour's sea (the coarse chord), and the
##      sea carries the LOD morph when the ground does;
##   6. the sea level is PlanetData.water_level unless Nova's body/sea_level_m sets it (sea_level_override);
##   7. the sea also rides on a mesh of its own (PlanetChunk.SEA_MESH_META, for PlanetTerrain's shadowless sea node),
##      and a surface read back keeps its custom channels;
##   8. the far sea is the opaque baseline unless one is named (never the near technique);
##   9. a chunk's sea turns far past PlanetTerrain's far distance, with a margin either way.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_sea_surface.gd -gexit

const TILE_RES := 16
const EXPORT_NSIDE := 8
const RES := 8
const RADIUS := 6356000.0
const MAX_HEIGHT := 2000.0
## A chunk of these synthetic levels spans hundreds of km: float32 chunk-local vertices are a few cm coarse.
const TOL_M := 0.25

var _pd: PlanetData = null


func before_all() -> void:
	_pd = PlanetData.new()
	_pd.planet_name = "sea_surface"
	_pd.radius = RADIUS
	_pd.max_height = MAX_HEIGHT
	_pd.height_offset = 0.0
	_pd.terrain_exaggeration = 1.0
	_pd.chunk_heightmap_res = TILE_RES
	_pd.export_nside = EXPORT_NSIDE
	_pd.export_nside_min = 1
	_pd.chunk_is_pyramid = true
	_pd.chunk_heightmaps_dir = ""
	var ns := 1
	while ns <= EXPORT_NSIDE:
		for ipix in 12 * ns * ns:
			_pd.store_chunk_image("hp_n%d_p%d" % [ns, ipix], _tile_image(ns, ipix), [])
		ns *= 2
	_pd.get_detail_texture_array()  # its one print, outside a test


func after_each() -> void:
	_pd.sea_surface = false
	_pd.water_level = 0.0
	_pd.sea_level_override = NAN
	_pd.lod_morph = false


## One smooth function of the texel's direction: ~800 to 1200 m, a coast wherever the sea is set between.
func _tile_image(nside: int, ipix: int) -> Image:
	var img := Image.create_empty(TILE_RES, TILE_RES, false, Image.FORMAT_RF)
	@warning_ignore("integer_division")
	var face: int = ipix / (nside * nside)
	var xy := HEALPix.nest2xy(ipix % (nside * nside))
	for y in TILE_RES:
		for x in TILE_RES:
			var d := HEALPix._face_xy_to_vec(face, float(xy.x) + (x + 0.5) / float(TILE_RES),
					float(xy.y) + (y + 0.5) / float(TILE_RES), nside)
			img.set_pixel(x, y, Color(0.5 + 0.05 * sin(d.x * 45.0) * cos(d.y * 35.0) + 0.05 * sin(d.z * 55.0), 0.0, 0.0))
	return img


## An interior pixel of face 4 at [param nside] whose W neighbour is on the same face.
func _ipix(nside: int) -> int:
	@warning_ignore("integer_division")
	return 4 * nside * nside + HEALPix.xy2nest(nside / 2, nside / 2 + 1)


func _center(nside: int, ipix: int) -> Vector3:
	return PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(nside, ipix) * RADIUS)


func _mesh(nside: int, ipix: int, stitch := 0) -> ArrayMesh:
	var mesh := PlanetChunk.generate_mesh_healpix(_pd, nside, ipix, RES, _center(nside, ipix), {}, stitch)
	assert_not_null(mesh)
	return mesh


static func _sea_of(mesh: ArrayMesh) -> int:
	for s in mesh.get_surface_count():
		if mesh.surface_get_name(s) == PlanetChunk.SEA_SURFACE:
			return s
	return -1


## Ground altitudes (m over the radius) of the chunk's grid, from its first surface.
func _ground_alt(mesh: ArrayMesh, c: Vector3) -> PackedFloat64Array:
	var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var out := PackedFloat64Array()
	for i in (RES + 1) * (RES + 1):
		out.append((c + Vector3(verts[i])).length() - RADIUS)
	return out


func _sea_level_between(mesh_alt: PackedFloat64Array) -> float:
	var lo := INF
	var hi := -INF
	for a in mesh_alt:
		lo = minf(lo, a)
		hi = maxf(hi, a)
	return (lo + hi) * 0.5


# ===================================================================

func test_off_by_default_and_the_same_mesh_without_it() -> void:
	assert_false(PlanetData.new().sea_surface, "no body draws a level sea unless it says so")
	assert_false(PlanetData.new().has_ocean, "and the old ocean stays off too")
	var nside := 2 * EXPORT_NSIDE
	var ipix := _ipix(nside)
	var bare := _mesh(nside, ipix)
	assert_eq(_sea_of(bare), -1, "sea_surface off: no sea surface")
	_pd.sea_surface = true
	_pd.water_level = _sea_level_between(_ground_alt(bare, _center(nside, ipix)))
	var with_sea := _mesh(nside, ipix)
	assert_eq(with_sea.get_surface_count(), bare.get_surface_count() + 1, "one surface more, the sea, last")
	assert_eq(_sea_of(with_sea), with_sea.get_surface_count() - 1)
	assert_eq(with_sea.surface_get_arrays(0)[Mesh.ARRAY_VERTEX], bare.surface_get_arrays(0)[Mesh.ARRAY_VERTEX],
			"the ground is not touched: no carve, no drape")


func test_the_sea_is_level_and_carries_the_depth() -> void:
	var nside := 2 * EXPORT_NSIDE
	var ipix := _ipix(nside)
	var c := _center(nside, ipix)
	_pd.sea_surface = true
	var alt := _ground_alt(_mesh(nside, ipix), c)
	_pd.water_level = _sea_level_between(alt)
	var mesh := _mesh(nside, ipix)
	var s := _sea_of(mesh)
	assert_gt(s, 0, "a chunk across the shore has its sea")
	if s <= 0:
		return
	var arrays := mesh.surface_get_arrays(s)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var depth: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	assert_eq(verts.size(), (RES + 1) * (RES + 1), "the chunk's whole grid")
	var worst_level := 0.0
	var worst_depth := 0.0
	for i in verts.size():
		var sea_alt := (c + Vector3(verts[i])).length() - RADIUS
		worst_level = maxf(worst_level, absf(sea_alt - _pd.water_level))
		worst_depth = maxf(worst_depth, absf(depth[i].x - (_pd.water_level - alt[i])))
		assert_eq(depth[i].y, depth[i].x, "no LOD morph: the parent's depth is the vertex's own")
	assert_lt(worst_level, TOL_M, "every vertex at the sea level (worst %.3f m)" % worst_level)
	assert_lt(worst_depth, TOL_M, "depth = sea level - drawn ground (worst %.3f m)" % worst_depth)


func test_the_quads_kept_are_the_wet_ones() -> void:
	var nside := 2 * EXPORT_NSIDE
	var ipix := _ipix(nside)
	_pd.sea_surface = true
	_pd.water_level = _sea_level_between(_ground_alt(_mesh(nside, ipix), _center(nside, ipix)))
	var mesh := _mesh(nside, ipix)
	var s := _sea_of(mesh)
	if s <= 0:
		fail_test("no sea")
		return
	var arrays := mesh.surface_get_arrays(s)
	var depth: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var tris: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var wet := 0
	var stride := RES + 1
	for y in RES:
		for x in RES:
			var i := y * stride + x
			for k in [i, i + 1, i + stride, i + stride + 1]:
				if depth[k].x > 0.0:
					wet += 1
					break
	assert_gt(wet, 0)
	assert_lt(wet, RES * RES, "a shore: some quads are dry")
	assert_eq(tris.size(), wet * 6, "two triangles per quad with water over a corner, none elsewhere")
	var ground_tris: PackedInt32Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	var g := _first_wet_quad_of(ground_tris, depth)
	assert_eq(tris.slice(0, 6), PackedInt32Array([g[0], g[2], g[1], g[3], g[5], g[4]]),
			"the sea splits a quad on the ground's own diagonal, turned the other way round")
	# One-sided: Godot's front faces are clockwise, so seen from above the normal of (b - a) x (c - a) points down.
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var c := _center(nside, ipix)
	for t in range(0, tris.size(), 3):
		var n := (verts[tris[t + 1]] - verts[tris[t]]).cross(verts[tris[t + 2]] - verts[tris[t]])
		if n.dot((c + verts[tris[t]]).normalized()) >= 0.0:
			fail_test("triangle %d faces down: culled from above" % (t / 3))
			return


## The ground's two triangles of the first quad with water over a corner.
func _first_wet_quad_of(ground_tris: PackedInt32Array, depth: PackedVector2Array) -> PackedInt32Array:
	var stride := RES + 1
	for q in RES * RES:
		@warning_ignore("integer_division")
		var i := (q / RES) * stride + q % RES
		for k in [i, i + 1, i + stride, i + stride + 1]:
			if depth[k].x > 0.0:
				return ground_tris.slice(q * 6, q * 6 + 6)
	return PackedInt32Array()


func test_a_dry_chunk_has_no_sea_and_a_drowned_one_every_quad() -> void:
	var nside := 2 * EXPORT_NSIDE
	var ipix := _ipix(nside)
	_pd.sea_surface = true
	_pd.water_level = -5000.0
	assert_eq(_sea_of(_mesh(nside, ipix)), -1, "all ground above the sea: no sea surface")
	_pd.water_level = 5000.0
	var mesh := _mesh(nside, ipix)
	var s := _sea_of(mesh)
	assert_gt(s, 0)
	if s > 0:
		assert_eq(mesh.surface_get_array_index_len(s), RES * RES * 6, "drowned: the whole grid")


func test_a_stitched_edge_lies_on_the_coarse_sea_and_the_sea_morphs() -> void:
	var nside := EXPORT_NSIDE
	var ipix := _ipix(nside)
	var c := _center(nside, ipix)
	_pd.sea_surface = true
	_pd.water_level = 5000.0
	var stitched: PackedVector3Array = _sea_verts(_mesh(nside, ipix, PlanetChunk.STITCH_LEFT), c)
	var bare: PackedVector3Array = _sea_verts(_mesh(nside, ipix), c)
	var west: int = HEALPix.get_neighbors_nest(nside, ipix)["W"]
	var p_ipix := HEALPix.parent_pixel(west)
	@warning_ignore("integer_division")
	var coarse: PackedVector3Array = _sea_verts(_mesh(nside / 2, p_ipix), _center(nside / 2, p_ipix))
	var stride := RES + 1
	var bare_miss := 0.0
	for yi in range(1, stride, 2):
		var a := stitched[(yi - 1) * stride]
		var b := stitched[(yi + 1) * stride]
		assert_lt(stitched[yi * stride].distance_to((a + b) * 0.5), TOL_M, "odd vertex %d on the chord" % yi)
		bare_miss = maxf(bare_miss, bare[yi * stride].distance_to((bare[(yi - 1) * stride] + bare[(yi + 1) * stride]) * 0.5))
	for yi in range(0, stride, 2):
		var best := INF
		for v in coarse:
			best = minf(best, v.distance_to(stitched[yi * stride]))
		assert_lt(best, TOL_M, "even vertex %d is a vertex of the coarse chunk's sea" % yi)
	assert_gt(bare_miss, 5.0, "control: unstitched, the odd vertices sit on the sphere, metres over the chord")
	# The LOD morph: the sea gets its own steps, like the ground.
	_pd.lod_morph = true
	var mesh := _mesh(nside, ipix)
	var s := _sea_of(mesh)
	assert_true(mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_CUSTOM2 != 0, "the sea carries the morph steps")
	assert_true(mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM2 != 0, "like the ground")


func _sea_verts(mesh: ArrayMesh, c: Vector3) -> PackedVector3Array:
	var s := _sea_of(mesh)
	assert_gt(s, 0)
	var out := PackedVector3Array()
	if s <= 0:
		return out
	for v: Vector3 in (mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		out.append(v + c)
	return out


func test_the_sea_rides_along_on_a_mesh_of_its_own() -> void:
	var nside := 2 * EXPORT_NSIDE
	var ipix := _ipix(nside)
	_pd.sea_surface = true
	_pd.water_level = _sea_level_between(_ground_alt(_mesh(nside, ipix), _center(nside, ipix)))
	var mesh := _mesh(nside, ipix)
	var s := _sea_of(mesh)
	assert_true(mesh.has_meta(PlanetChunk.SEA_MESH_META), "the worker's copy, for PlanetTerrain's own sea node")
	var own: ArrayMesh = mesh.get_meta(PlanetChunk.SEA_MESH_META)
	assert_eq(own.get_surface_count(), 1)
	assert_eq(own.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV], mesh.surface_get_arrays(s)[Mesh.ARRAY_TEX_UV], "same depths")
	assert_eq(own.surface_get_arrays(0)[Mesh.ARRAY_INDEX], mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX], "same quads")
	assert_eq(PlanetChunk.sea_surface_flags(mesh.surface_get_format(s)) & ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK
			<< Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT), 0, "without the morph: only CUSTOM1's format")
	var rebuilt := ArrayMesh.new()
	rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(s), [], {},
			PlanetChunk.sea_surface_flags(mesh.surface_get_format(s)))
	assert_eq(rebuilt.surface_get_arrays(0)[Mesh.ARRAY_CUSTOM1], mesh.surface_get_arrays(s)[Mesh.ARRAY_CUSTOM1],
			"read back (an older cache file), the depth gradient survives as floats")


func test_far_seas_are_the_opaque_baseline_unless_named() -> void:
	var pd := PlanetData.new()
	pd.sea_material_path_override = "res://assets/_universe/environment/terrain/sea_refraction.tres"
	assert_eq(pd.sea_surface_material().resource_path, pd.sea_material_path_override, "near: Nova's")
	assert_eq(pd.sea_surface_material(true).resource_path, PlanetData.SEA_MATERIAL,
			"from afar never the near technique (it may be transparent): the baseline")
	pd.sea_material_far_path_override = "res://assets/_universe/environment/terrain/sea_coverage.tres"
	assert_eq(pd.sea_surface_material(true).resource_path, pd.sea_material_far_path_override, "unless named")


func test_a_chunk_s_sea_goes_far_past_the_line_with_hysteresis() -> void:
	assert_false(PlanetSea.far_band(1e9, 100.0, 0.0, false), "0 = never far (only the celestial layer)")
	assert_false(PlanetSea.far_band(20500.0, 400.0, 20000.0, false), "its nearest point is inside")
	assert_true(PlanetSea.far_band(21600.0, 400.0, 20000.0, false), "past the line and its margin")
	assert_true(PlanetSea.far_band(19800.0, 400.0, 20000.0, true), "far stays far just inside the line")
	assert_false(PlanetSea.far_band(19300.0, 400.0, 20000.0, true), "and comes back well inside")


func test_the_sea_level_is_water_level_unless_nova_sets_it() -> void:
	var pd := PlanetData.new()
	pd.water_level = 12.5
	assert_eq(pd.sea_level(), 12.5, "the planet's own datum")
	pd.sea_level_override = -3.0
	assert_eq(pd.sea_level(), -3.0, "Nova's body/sea_level_m, for the session")
	var body := NovaBody.new()
	body.planet_name = "test_body_sea"
	body.variants = [NovaBody._variant(1, NovaBody.DEFAULT_KEY, {})]
	body.planet_sea_level_m = 7.0
	assert_eq(body.sea_level_m(), 7.0, "a Nova body that does not set it wets the ground at the planet's sea")
	assert_false(body.sets_sea_level())
	body.profile_for_edit(NovaBody.enable_path("test_body_sea")).set_own("body/sea_level_m", 2.0)
	assert_true(body.sets_sea_level())
	assert_eq(body.sea_level_m(), 2.0)
