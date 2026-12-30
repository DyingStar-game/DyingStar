extends GutTest
## The shore profile computed in the game (ShoreProfile, PlanetData.shore_profile; docs/SEA.md, Computed beach).
##
##   1. the profile function: 0 at the waterline, the face's slope on both sides of it (C1), Dean's depths seaward,
##      the berm's crest landward, never below the exported bed / ground, back to the exported surface past its bands
##      and on a steep coast, continuous in the height and in the slope;
##   2. off by default: a PlanetData that does not opt in samples exactly its tiles (and keys nothing);
##   3. the C# twin (TileFrameNative.Shore.cs) equal to the GDScript bit for bit, and answering;
##   4. continuous across chunk and export-tile borders: the boundary sampler from both sides, dense lines across
##      texel and tile lines, the meshes of neighbouring chunks on their shared edges;
##   5. the visual ground (four chunks of the shore's extra quadtree level) and the collision (the finest chunk on
##      twice its grid) are the same surface; with the collision at the plain grid they are not;
##   6. every body of the Tarsis system but tarsis_4 leaves it off (their cache keys cannot change);
##   7. the irregular surf's CPU twin (SeaShore): the bores' phase over the beach (Dean's table, continuous, growing,
##      the shallow-water integral near the waterline), the surf looping in 256 s and under 0.78 d, crests broken in
##      places, a pattern per bore that loops with the bores;
##   8. the Nova settings (French, baked, the same defaults as PlanetData).
##
## Synthetic body: radius 1000 km, tiles at nside 8 (16 texels, 8 km), a 0.28 % ramp through the test chunk.
## Run with a window (headless GUT hangs on this PC):
##   godot --resolution 320x180 -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_shore_profile.gd -gexit

const TILE_RES := 16
const EXPORT_NSIDE := 8
const DEPTH := 12
const FINEST := 4096
const RES := 32
const RADIUS := 1000000.0
const SLOPE := 0.0028

var _pd: PlanetData = null
var _chunk := -1
var _c := Vector3.ZERO
var _n := Vector3.ZERO
var _k := PackedFloat64Array()


func before_all() -> void:
	RockCatalogue.reload()
	RockImpurity.reset()
	RockImpurity.warm()
	_k = ShoreProfile.make(0.05, 1.8, 0.005, 0.11, 3.0, 400.0, 3000.0, 0.015, 734.0)
	# The test chunk: a corner descendant of an equatorial export tile, near the tile's corner (its neighbours, the
	# probes and the kernel reach the next tiles).
	var export_ipix := 4 * EXPORT_NSIDE * EXPORT_NSIDE + HEALPix.xy2nest(4, 5)
	_chunk = export_ipix
	var ns := EXPORT_NSIDE
	while ns < FINEST:
		_chunk = (_chunk << 2) | 3
		ns *= 2
	_c = HEALPix.pix2vec_nest(FINEST, _chunk)
	_n = Vector3.UP.cross(_c).normalized()  # the ground rises eastward: the sea is west
	_pd = _planet(true)


func after_each() -> void:
	PlanetData.TileFrame.use_native = true
	PlanetChunk.use_native_verts = true


## The exported ground: SLOPE x the distance along _n from the plane through the centre (0 m at the chunk's centre).
func _ramp(d: Vector3) -> float:
	return SLOPE * RADIUS * d.dot(_n)


func _planet(shore: bool) -> PlanetData:
	var pd := PlanetData.new()
	pd.planet_name = "shore_test"
	pd.radius = RADIUS
	pd.max_height = 1.0
	pd.height_offset = 0.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_resolution = RES
	pd.max_quadtree_depth = DEPTH
	pd.export_nside = EXPORT_NSIDE
	pd.export_nside_min = EXPORT_NSIDE
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = ""
	pd.sea_surface = true
	pd.shore_profile = shore
	pd.shore_probe_m = 734.0
	var ground := BiomeDefinition.new()
	ground.biome_type = "test-ground"
	ground.color = Color(0.6, 0.5, 0.4)
	pd.biome_definitions = [ground]
	# The tile of the chunk and two rings round it: enough for every probe and kernel of the tests.
	var tiles := {}
	var ring: Array = [HEALPix.vec2pix_nest(EXPORT_NSIDE, _c)]
	for _r in 2:
		var next: Array = []
		for t: int in ring:
			tiles[t] = true
			for nb: Variant in HEALPix.get_neighbors_nest(EXPORT_NSIDE, t).values():
				if int(nb) >= 0 and not tiles.has(int(nb)):
					next.append(int(nb))
		ring = next
	for t: int in ring:
		tiles[t] = true
	for t: int in tiles:
		pd.store_chunk_image("hp_n%d_p%d" % [EXPORT_NSIDE, t], _tile(t), [])
	pd.prepare_shore()
	return pd


## Texel (x, y) is the ramp at its centre: grid point (2x + 1, 2y + 1) of the tile's grid at twice its resolution.
func _tile(ipix: int) -> Image:
	var grid := HEALPix.get_pixel_grid(EXPORT_NSIDE, ipix, 2 * TILE_RES)
	var texels := PackedFloat32Array()
	texels.resize(TILE_RES * TILE_RES)
	for y in TILE_RES:
		for x in TILE_RES:
			texels[y * TILE_RES + x] = _ramp(grid[2 * y + 1][2 * x + 1])
	return Image.create_from_data(TILE_RES, TILE_RES, false, Image.FORMAT_RF, texels.to_byte_array())


## The corrected ground (m) [param s] m inland of the waterline on a plane of exported slope [param g].
func _ground(s: float, g: float) -> float:
	return g * s + ShoreProfile.offset(g * s, g, _k)


## Unit direction [param s] m inland of the chunk's centre along the ramp.
func _at(s: float) -> Vector3:
	return (_c + _n * (s / RADIUS)).normalized()


# --- 1. the profile ---------------------------------------------------------------------------------------------

func test_the_waterline_does_not_move_and_the_face_slope_holds_on_both_sides() -> void:
	for g: float in [0.0005, 0.0019, 0.0028, 0.006]:
		assert_eq(ShoreProfile.offset(0.0, g, _k), 0.0, "no change at the waterline (g %.4f)" % g)
		var up := (_ground(0.05, g) - _ground(0.0, g)) / 0.05
		var down := (_ground(0.0, g) - _ground(-0.05, g)) / 0.05
		assert_almost_eq(up, 0.05, 0.003, "the beach face's slope just inland (g %.4f)" % g)
		assert_almost_eq(down, 0.05, 0.003, "the same slope just under the water (g %.4f)" % g)


func test_deans_depths_seaward() -> void:
	var g := 0.0028
	assert_almost_eq(-_ground(-30.0, g), 0.90, 0.05, "about 1 m deep 30 m out")
	assert_almost_eq(-_ground(-100.0, g), 2.18, 0.08, "about 2.2 m deep 100 m out")
	var dean30 := 0.11 * (pow(30.0 + _k[ShoreProfile.K_X0], 2.0 / 3.0) - _k[ShoreProfile.K_C0])
	assert_almost_eq(-_ground(-30.0, g), dean30, 1e-9, "exactly Dean's (shifted) curve there")
	# Never deeper than the closure depth, never shallower than the exported bed, rejoining it.
	for s: float in [-200.0, -500.0, -900.0, -1200.0, -1600.0, -3000.0]:
		var bed := _ground(s, g)
		assert_true(-bed <= 3.0 + 1e-9 or is_equal_approx(bed, g * s), "held under the closure depth at %.0f m" % s)
		assert_true(bed <= g * s + 1e-9, "never above the exported bed at %.0f m" % s)
	assert_eq(_ground(-1100.0, g), g * -1100.0, "the exported bed where it is deeper than the closure depth")
	assert_eq(_ground(-3100.0, 0.0008), 0.0008 * -3100.0, "and past the sea band on a flatter shelf")
	for v: float in [0.011, 1.0, 3.155, 33.155, 1003.0, 6003.0]:
		assert_almost_eq(ShoreProfile.pow23(v), pow(v, 2.0 / 3.0), 1e-12 * pow(v, 2.0 / 3.0),
				"Newton's cube root is pow's to the last bits (%.3f)" % v)


func test_the_berm_and_the_back_beach() -> void:
	var g := 0.0028
	var crest := -INF
	var crest_at := 0.0
	var s := 0.0
	while s <= 600.0:
		var h := _ground(s, g)
		assert_true(h >= g * s - 1e-9, "never below the exported ground at %.1f m" % s)
		if h > crest:
			crest = h
			crest_at = s
		s += 0.5
	assert_between(crest, 1.5, 2.0, "the berm's crest is 1.5 to 2 m over the still water")
	assert_between(crest_at, 25.0, 45.0, "30 to 40 m from the waterline on a 5 % face")
	assert_eq(_ground(400.0, g), g * 400.0, "the exported ground again past the land band")


func test_the_bed_rises_steadily_to_the_crest() -> void:
	# On the map's shore slopes: from the sea band's edge to the berm's crest the bed never goes down shoreward (no
	# bar, no trough) — within a millimetre: the sea band's fade may lift a shelf flatter than closure / band a little.
	for g: float in [0.0019, 0.0028, 0.006]:
		var drop := 0.0
		var prev := _ground(-3200.0, g)
		var s := -3200.0
		while s <= 30.0:
			var h := _ground(s, g)
			drop = maxf(drop, prev - h)
			prev = h
			s += 0.5
		assert_lt(drop, 0.001, "slope %.2f %%: the bed goes down shoreward by %.5f m at most" % [100.0 * g, drop])


func test_a_steep_coast_is_left_as_exported() -> void:
	for z: float in [-2.0, -0.5, 0.3, 1.0]:
		assert_eq(ShoreProfile.offset(z, 0.03, _k), 0.0, "a 3 %% coast keeps its ground (z %.1f)" % z)
		assert_eq(ShoreProfile.offset(z, 0.2, _k), 0.0, "a cliff keeps its ground (z %.1f)" % z)
	assert_eq(ShoreProfile.offset(1.99, 0.003, _k), 0.0, "nothing over the berm's height")
	assert_eq(ShoreProfile.offset(-3.0, 0.003, _k), 0.0, "nothing under the closure depth")


func test_the_correction_is_continuous_in_height_and_slope() -> void:
	# Along the ground (z = g s), 5 cm steps over 8 km: the corrected ground never steps more than its own steepest
	# slope (the 5 % face) allows; then the same through the exported slope at a fixed height.
	var worst := 0.0
	for g: float in [0.0004, 0.001, 0.0028, 0.008, 0.0105, 0.012, 0.0195]:
		var s := -5000.0
		var prev := _ground(s, g)
		while s < 3000.0:
			s += 0.05
			var h := _ground(s, g)
			worst = maxf(worst, absf(h - prev) / 0.05)
			prev = h
	assert_lt(worst, 0.06, "no step along the ground: the steepest 5 cm is a %.4f slope" % worst)
	var worst_g := 0.0
	for z: float in [-2.5, -1.0, -0.2, 0.05, 0.5, 1.5]:
		var g := 0.0001
		var prev := ShoreProfile.offset(z, g, _k)
		while g < 0.03:
			g *= 1.001
			var o := ShoreProfile.offset(z, g, _k)
			worst_g = maxf(worst_g, absf(o - prev))
			prev = o
	assert_lt(worst_g, 0.01, "no step in the slope: at most %.4f m per 0.1 %% of slope" % worst_g)


# --- 2. off by default ------------------------------------------------------------------------------------------

func test_off_by_default_the_sampler_reads_the_tiles_alone() -> void:
	var pd := _planet(false)
	assert_false(pd.shore_on(), "a body that does not opt in has no shore profile")
	assert_eq(pd.beach_signature(), "", "and adds nothing to its cache key")
	assert_false(pd.shore_fine_mesh_on(), "nor the extra quadtree level")
	var same := 0
	var n := 0
	for s: float in range(-3000, 3000, 37):
		var d := _at(float(s))
		n += 1
		if pd.sample_height_for_direction(d) == pd._base_height_for_direction(d):
			same += 1
	assert_eq(same, n, "every height is the tiles' own, bit for bit")
	var no_sea := PlanetData.new()
	no_sea.shore_profile = true
	no_sea.sea_surface = false
	no_sea.prepare_shore()
	assert_false(no_sea.shore_on(), "no level sea: no shore profile")
	var fresh := PlanetData.new()
	fresh.shore_profile = true
	fresh.sea_surface = true
	assert_false(fresh.shore_on(), "never prepared (no PlanetTerrain): off")


func test_on_it_changes_only_the_shore_band() -> void:
	var changed := 0
	for s: float in range(-3000, 3000, 25):
		var d := _at(float(s))
		var h := _pd.sample_height_for_direction(d)
		var base := _pd._base_height_for_direction(d)
		if h != base:
			changed += 1
			assert_between(float(s), -1500.0, 700.0, "changed inside the band only (%d m)" % s)
	assert_gt(changed, 20, "the band is there (%d samples changed)" % changed)
	assert_ne(_pd.beach_signature(), "", "and is in the cache key")


# --- 3. the C# twin ---------------------------------------------------------------------------------------------

func test_the_csharp_twin_samples_identically() -> void:
	assert_true(PlanetData.TileFrame.native_available(), "TileFrameNative.cs must load (SetShore included)")
	var differ := 0
	var served := 0
	var moved := 0
	var total := 0
	var worst := 0.0
	var first := ""
	for level_ipix: Array in [[FINEST, _chunk], [FINEST * 2, _chunk * 4 + 1], [256, _chunk >> 8], [64, _chunk >> 12]]:
		var ns: int = level_ipix[0]
		var ip: int = level_ipix[1]
		PlanetData.TileFrame.use_native = true
		var fast: PlanetData.TileFrame = _pd.make_tile_frame()
		PlanetData.TileFrame.use_native = false
		var slow: PlanetData.TileFrame = _pd.make_tile_frame()
		PlanetData.TileFrame.use_native = true
		_pd.prepare_mountain_frame(fast, ns, ip)
		_pd.prepare_mountain_frame(slow, ns, ip)
		var dirs := PackedVector3Array()
		for row: PackedVector3Array in HEALPix.get_pixel_grid(ns, ip, 24):
			dirs.append_array(row)
		for d: Vector3 in dirs:  # the GDScript registers every tile the C# will need (probes included)
			_pd.sample_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, EXPORT_NSIDE, fast, 0.0)
		for d: Vector3 in dirs:
			total += 1
			var b := _pd.sample_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, EXPORT_NSIDE, slow, 0.0)
			if b != _pd._base_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, EXPORT_NSIDE, slow):
				moved += 1
			var c: float = fast.native.Sample(d, -1, EXPORT_NSIDE, 0.0, CrackCarve.AUTO)
			if is_nan(c):
				continue
			served += 1
			if c != b:
				differ += 1
				worst = maxf(worst, absf(c - b))
				if first == "":
					first = "%s: C# %s, GDScript %s" % [str(d), String.num(c, 17), String.num(b, 17)]
	gut.p("C# against GDScript: %d of %d samples differ, by %s m at most" % [differ, served, String.num_scientific(worst)])
	# Bit for bit where the engine and .NET share the libm (Linux); elsewhere Math.Atan2 may sit an ulp off the engine's
	# in the base sampler (test_tile_frame_native.gd), which the probes carry into the slope: within a micrometre.
	if OS.get_name() == "Linux":
		assert_eq(differ, 0, "every sample equal, bit for bit: %s" % first)
	else:
		assert_lte(worst, 1.0e-6, "every sample within a micrometre (%d off by an ulp's worth): %s" % [differ, first])
	assert_eq(served, total, "and the C# answered every one")
	assert_gt(moved, 200, "on ground the profile moves (%d of %d)" % [moved, total])


# --- 4. continuity ----------------------------------------------------------------------------------------------

func test_continuous_along_dense_lines_across_texel_and_tile_lines() -> void:
	# Lines through the chunk, the next tile and the band: 2 m steps over 20 km (texel lines every 8 km, a tile edge).
	var worst := 0.0
	for angle: float in [0.0, 0.35, 1.2, 2.6]:
		var axis := (_n * cos(angle) + _c.cross(_n) * sin(angle)).normalized()
		var prev := NAN
		var s := -10000.0
		while s <= 10000.0:
			var d := (_c + axis * (s / RADIUS)).normalized()
			var h := _pd.sample_height_for_direction(d)
			if not is_nan(prev):
				worst = maxf(worst, absf(h - prev) / 2.0)
			prev = h
			s += 2.0
	assert_lt(worst, 0.075, "the steepest 2 m step is %.4f (the 5 %% face plus the exported slope): no seam" % worst)


func test_the_boundary_sampler_agrees_from_both_sides() -> void:
	# The chunk's four edges, read with each side's own chain tile (the export tile across, at the tile corner).
	var nbs := HEALPix.get_neighbors_nest(FINEST, _chunk)
	var grid := HEALPix.get_pixel_grid(FINEST, _chunk, RES)
	var edges := {"E": [], "W": [], "N": [], "S": []}
	for i in RES + 1:
		edges["W"].append(grid[i][0])
		edges["E"].append(grid[i][RES])
		edges["S"].append(grid[0][i])
		edges["N"].append(grid[RES][i])
	var own_tile := _chunk >> 18
	var differ := 0
	var crossed := 0
	for side: String in edges:
		var other: int = int(nbs.get(side, -1))
		if other < 0:
			continue
		var other_tile := other >> 18
		if other_tile != own_tile:
			crossed += 1
		for d: Vector3 in edges[side]:
			var a := _pd.sample_height_boundary(d, own_tile, -1, Vector2i(-1, -1), null, EXPORT_NSIDE)
			var b := _pd.sample_height_boundary(d, other_tile, -1, Vector2i(-1, -1), null, EXPORT_NSIDE)
			if a != b:
				differ += 1
	assert_eq(differ, 0, "the shared edges read the same heights from both chunks")
	assert_gt(crossed, 0, "and at least one edge is an export-tile border")


func test_neighbouring_meshes_share_their_edges() -> void:
	var a := _mesh(FINEST, _chunk)
	var nbs := HEALPix.get_neighbors_nest(FINEST, _chunk)
	var worst := 0.0
	var checked := 0
	for side: String in ["E", "W", "N", "S"]:
		var other: int = int(nbs.get(side, -1))
		if other < 0:
			continue
		var b := _mesh(FINEST, other)
		var pa: PackedVector3Array = a[0]
		var pb: PackedVector3Array = b[0]
		# Match the vertices both meshes hold (same world point within 1 mm horizontally), compare their heights.
		var index := {}
		for v: Vector3 in pb:
			index[_key(v)] = v
		for v: Vector3 in pa:
			var w: Variant = index.get(_key(v))
			if w != null:
				worst = maxf(worst, absf(v.length() - (w as Vector3).length()))
				checked += 1
	assert_gt(checked, 4 * RES, "the shared edges were found (%d vertices)" % checked)
	assert_lt(worst, 0.002, "and they meet within 2 mm (float32 local coordinates): %.5f m" % worst)


# --- 5. the visual ground and the collision ---------------------------------------------------------------------

func test_the_extra_level_and_the_doubled_collision() -> void:
	assert_true(_pd.shore_fine_mesh_on(), "the extra quadtree level is on with the profile")
	assert_eq(_pd.shore_holds_waterline(FINEST, _chunk), 1, "the test chunk holds the waterline")
	var far_inland := HEALPix.vec2pix_nest(FINEST, _at(4000.0))
	assert_eq(_pd.shore_holds_waterline(FINEST, far_inland), 0, "a chunk 4 km inland does not")
	var tris := PackedVector3Array()
	for k in 4:
		tris.append_array(_mesh(FINEST * 2, _chunk * 4 + k)[1])
	var shape := PlanetChunk.generate_collision_shape_healpix(_pd, FINEST, _chunk, RES)
	var origin := PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(FINEST, _chunk) * RADIUS)
	var col := PackedVector3Array()
	for v: Vector3 in shape.get_faces():
		col.append(v + origin)
	assert_eq(col.size(), (2 * RES) * (2 * RES) * 6, "the collision of the shore chunk is on twice the grid")
	var plain := PlanetChunk.generate_collision_shape(_pd, 0, 0.0, 0.0, 0.0, 0.0, RES, FINEST, _chunk)
	var col32 := PackedVector3Array()
	for v: Vector3 in plain.get_faces():
		col32.append(v + origin)
	var gaps := _gaps(tris, col, 300)
	var gaps32 := _gaps(tris, col32, 300)
	gut.p("visual / collision gap, collision on twice the grid: max %.4f m, mean %.5f m (%d rays)" % [gaps.x, gaps.y,
			int(gaps.z)])
	gut.p("visual / collision gap, collision on the plain grid: max %.4f m, mean %.5f m" % [gaps32.x, gaps32.y])
	assert_gt(int(gaps.z), 280, "the rays hit both surfaces")
	assert_lt(gaps.x, 0.003, "the visual ground and the collision are one surface (%.4f m)" % gaps.x)
	assert_gt(gaps32.x, gaps.x, "the plain grid would leave a gap on the profile (%.4f m)" % gaps32.x)


# --- 6. the other bodies ----------------------------------------------------------------------------------------

func test_no_other_body_of_the_system_opts_in() -> void:
	var on := []
	var seen := 0
	for key: String in SystemScenes.body_keys("tarsis"):
		var props := SystemScenes.body_properties("tarsis", key)
		var pd := props.get("planet_data") as PlanetData
		if pd == null:
			continue
		seen += 1
		if pd.shore_profile:
			on.append(pd.planet_name)
	assert_gt(seen, 10, "the system's bodies were read (%d)" % seen)
	assert_eq(on, ["tarsis_4"], "only tarsis_4 opts in")


# --- helpers ----------------------------------------------------------------------------------------------------

## [world vertices, world triangles (flat list)] of the chunk's ground surface (surface 0).
func _mesh(nside: int, ipix: int) -> Array:
	var centre := HEALPix.pix2vec_nest(nside, ipix) * RADIUS
	var mesh := PlanetChunk.generate_mesh_healpix(_pd, nside, ipix, RES, centre, {}, 0)
	var cc := PlanetChunk.snap_to_f32(centre)
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var world := PackedVector3Array()
	for v: Vector3 in verts:
		world.append(v + cc)
	var tris := PackedVector3Array()
	for i: int in idx:
		tris.append(world[i])
	return [world, tris]


func _key(v: Vector3) -> String:
	var d := v.normalized() * RADIUS
	return "%d,%d,%d" % [roundi(d.x * 1000.0), roundi(d.y * 1000.0), roundi(d.z * 1000.0)]


## Rays from the planet's centre through [param n] points of the chunk: where each surface is hit. Vector3(max gap,
## mean gap, rays hitting both).
func _gaps(a: PackedVector3Array, b: PackedVector3Array, n: int) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = 6
	var grid := HEALPix.get_pixel_grid(FINEST, _chunk, 1)
	var worst := 0.0
	var sum := 0.0
	var hits := 0
	for _i in n:
		var u := rng.randf_range(0.02, 0.98)
		var v := rng.randf_range(0.02, 0.98)
		var d := (grid[0][0].lerp(grid[0][1], u)).lerp(grid[1][0].lerp(grid[1][1], u), v).normalized()
		var ha := _hit(a, d)
		var hb := _hit(b, d)
		if is_nan(ha) or is_nan(hb):
			continue
		hits += 1
		worst = maxf(worst, absf(ha - hb))
		sum += absf(ha - hb)
	return Vector3(worst, sum / maxf(hits, 1), hits)


func _hit(tris: PackedVector3Array, d: Vector3) -> float:
	var from := d * (RADIUS - 500.0)
	for i in range(0, tris.size(), 3):
		var p: Variant = Geometry3D.ray_intersects_triangle(from, d, tris[i], tris[i + 1], tris[i + 2])
		if p != null:
			return (p as Vector3).length() - RADIUS
	return NAN


# --- 7. the surf over the computed beach (SeaShore, the CPU twin of sea_shore.gdshaderinc's step 6) ---------------

func _shore_for(wind: float) -> SeaShore:
	var waves := SeaWaves.new()
	waves.configure(SeaWaves.GERSTNER, 1, wind, Vector3(1, 0, 0), Vector3.UP, 200000.0, 0.8, 1)
	var sh := SeaShore.new()
	sh.irregular = true
	sh.beach_k = _k
	sh.configure(waves, 1)
	return sh


func test_the_bores_phase_over_the_beach() -> void:
	var sh := _shore_for(7.0)
	assert_eq(sh.dean_phase.size(), SeaShore.DEAN_N, "the phase table is there")
	assert_almost_eq(sh.dean_xc, pow(3.0 / 0.11 + _k[ShoreProfile.K_C0], 1.5) - _k[ShoreProfile.K_X0], 0.01,
			"Dean's curve reaches the closure depth there")
	var omega := TAU * sh.f_bore
	var prev := -1.0
	for i in SeaShore.DEAN_N:
		assert_gt(sh.dean_phase[i], prev, "the phase grows seaward (%d)" % i)
		prev = sh.dean_phase[i]
	# Continuous where its pieces meet (Dean's end, the closure flat's end), growing everywhere.
	for g: float in [0.0019, 0.0028, 0.006]:
		var xr := 3.0 / g
		for x: float in [sh.dean_xc, xr]:
			var jump := absf(sh.phase_beach(omega, x + 0.01, g) - sh.phase_beach(omega, x - 0.01, g))
			assert_lt(jump, 0.05, "no jump at %.0f m (g %.4f): %.4f rad" % [x, g, jump])
		var last := -1.0
		var x := 0.0
		while x < 3000.0:
			var ph := sh.phase_beach(omega, x, g)
			assert_true(ph > last, "growing at %.0f m" % x)
			last = ph
			x += 7.0
	# Near the waterline the shallow-water phase over Dean's curve: the integral of omega / sqrt(g d).
	var a := 0.11
	var x0 := _k[ShoreProfile.K_X0]
	var shallow := 0.0
	var n := 4000
	for j in n:
		var s := sqrt(40.0) * (j + 0.5) / n
		var d := a * (ShoreProfile.pow23(s * s + x0) - _k[ShoreProfile.K_C0])
		shallow += omega / sqrt(9.81 * d) * 2.0 * s * sqrt(40.0) / n
	assert_almost_eq(sh.phase_beach(omega, 40.0, 0.0028), shallow, 0.08 * shallow,
			"within the first 40 m it is the shallow-water integral (%.2f rad)" % shallow)


func test_the_irregular_bores_loop_and_stay_under_breaking() -> void:
	for wind: float in [2.0, 7.0, 15.0]:
		var sh := _shore_for(wind)
		var rng := RandomNumberGenerator.new()
		rng.seed = 17
		var worst := 0.0
		for _i in 300:
			var p := Vector3(rng.randf() * 8192.0, rng.randf() * 8192.0, rng.randf() * 8192.0)
			var x := rng.randf_range(0.5, 150.0)
			var depth := 0.11 * (ShoreProfile.pow23(x + _k[ShoreProfile.K_X0]) - _k[ShoreProfile.K_C0])
			var t := rng.randf() * 256.0
			var a := sh.shore_wave_v6(p, depth, x, 0.0028, t)
			var b := sh.shore_wave_v6(p, depth, x, 0.0028, t + 256.0)
			assert_almost_eq(a.x, b.x, 1e-6, "the surf repeats every 256 s")
			worst = maxf(worst, absf(a.x) / (0.78 * depth))
		assert_lte(worst, 1.0, "%.0f m/s: no bore over 0.78 of the depth (worst %.2f)" % [wind, worst])


func test_the_crests_break_in_places_along_their_length() -> void:
	# Along a line of the wrap, the crest pattern of one bore: some of it breaks fully, some not at all.
	var full := 0
	var none := 0
	for i in 512:
		var p := Vector3(1000.0 + i * 2.0, 4000.0, 2500.0)
		var along := smoothstep(0.38, 0.62, SeaShore.crest(p, 7.0, 49))
		full += 1 if along > 0.9 else 0
		none += 1 if along < 0.1 else 0
	assert_between(full / 512.0, 0.15, 0.85, "a share of the crest breaks (%.2f)" % (full / 512.0))
	assert_between(none / 512.0, 0.08, 0.7, "and a share does not (%.2f)" % (none / 512.0))
	assert_ne(SeaShore.crest(Vector3(10, 20, 30), 3.0, 49), SeaShore.crest(Vector3(10, 20, 30), 4.0, 49),
			"each bore has a pattern of its own")
	assert_eq(SeaShore.crest(Vector3(10, 20, 30), 3.0, 49), SeaShore.crest(Vector3(10, 20, 30), 52.0, 49),
			"and the loop's bores repeat with it")


# --- 8. the Nova settings ---------------------------------------------------------------------------------------

func test_the_nova_settings_of_the_shore() -> void:
	for key: String in NovaSchema.SHORE_KEYS:
		var f: Array = NovaSchema.field(key)
		assert_false(f.is_empty(), "%s is a body setting" % key)
		assert_true(str(f[5]) != "" and str(f[6]).contains("relancé"), "%s: French label, says it is baked" % key)
		assert_true(NovaSchema.SHORE_KEYS[key] in PlanetData.new(), "%s replaces a PlanetData property" % key)
	assert_eq(NovaSchema.default_of("body/shore_profile"), true, "on where the planet opts in")
	assert_almost_eq(float(NovaSchema.default_of("body/shore_face_slope_pct")) / 100.0, PlanetData.new().shore_face_slope,
			1e-9, "the same defaults as PlanetData")
	assert_eq(float(NovaSchema.default_of("body/shore_sea_band_m")), PlanetData.new().shore_sea_band_m)
	assert_eq(NovaSchema.default_of("body/sea_surf_irregular"), true, "the irregular surf by default")


# --- 9. step 6b: no sea behind the berm's crest -------------------------------------------------------------------

func test_the_crest_stands_where_the_face_meets_the_back_beach() -> void:
	var c := ShoreProfile.crest_x(_k)
	assert_between(c, 1.8 / 0.05, 1.8 / 0.05 + 12.0, "the crest's end past berm / face slope (%.1f m)" % c)
	for g: float in [0.0019, 0.0028, 0.006]:
		var s := 0.0
		var top := -INF
		var at := 0.0
		while s <= c + 30.0:
			var h := _ground(s, g)
			if h > top:
				top = h
				at = s
			s += 0.1
		assert_between(at, 1.8 / 0.05 - 2.0, c, "slope %.4f: the ground's top (%.1f m) is seaward of crest_x" % [g, at])
		assert_lt(_ground(c + 20.0, g), top, "and it goes down behind it")


func test_the_level_sea_keeps_nothing_behind_the_crest() -> void:
	# A chunk on the land side of the test ramp, across the crest and the back-beach hollow (under the 1.8 m band).
	var crest := ShoreProfile.crest_x(_pd.shore_constants())
	var ipix := HEALPix.vec2pix_nest(FINEST * 2, _at(120.0))
	var centre := HEALPix.pix2vec_nest(FINEST * 2, ipix) * RADIUS
	_pd.sea_shore_band_m = 1.8
	var mesh := PlanetChunk.generate_mesh_healpix(_pd, FINEST * 2, ipix, RES, centre, {}, 0)
	_pd.sea_shore_band_m = 1.0
	var sea: ArrayMesh = mesh.get_meta(PlanetChunk.SEA_MESH_META) if mesh.has_meta(PlanetChunk.SEA_MESH_META) else null
	var cc := PlanetChunk.snap_to_f32(centre)
	var behind_tris := 0
	var front_tris := 0
	if sea != null:
		var arrays := sea.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for t in range(0, idx.size(), 3):
			var all_behind := true
			for e in 3:
				var i: int = idx[t + e]
				var x := _pd.shore_at((verts[i] + cc).normalized()).y
				if not (uv[i].x <= 0.0 and x > crest):
					all_behind = false
			if all_behind:
				behind_tris += 1
			else:
				front_tris += 1
	assert_eq(behind_tris, 0, "no sea triangle wholly behind the crest above the still water")
	# And the hollow is there to be flooded: its ground under the band, over the still water.
	var hollow := _pd.sample_height_for_direction(_at(150.0))
	assert_between(hollow, 0.0, 1.8, "the back-beach at 150 m is under the band (%.2f m): the test means something" % hollow)
