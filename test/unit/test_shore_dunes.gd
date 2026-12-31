extends GutTest
## The coastal dunes laid behind the computed beach (ShoreProfile.dunes, PlanetData.shore_dune_m) and the scatter's
## belts along the sea (scatter/sN/shore_min_m, shore_max_m):
##   1. none without shore_dune_m, on a flat marsh, on a steep coast, on the beach face and past their band;
##   2. their height and slopes stay a dune's; continuous along dense lines;
##   3. the C# twin equal to the GDScript bit for bit, and answering; the distance to the sea too;
##   4. the finest chunks of the whole belt get the shore's extra level, those behind it do not;
##   5. a scatter layer kept to a belt lays nothing outside it;
##   6. the near water's map of the bed keeps the axes it was laid along when the wind turns the patch.
## Synthetic body as test_shore_profile.gd: radius 1000 km, tiles at nside 8, a 0.7 % ramp.

const TILE_RES := 16
const EXPORT_NSIDE := 8
const DEPTH := 12
const RADIUS := 1000000.0
const SLOPE := 0.007
const DUNE_M := 12.0

var _pd: PlanetData = null
var _c := Vector3.ZERO
var _n := Vector3.ZERO
var _t := Vector3.ZERO


func before_all() -> void:
	RockCatalogue.reload()
	RockImpurity.reset()
	RockImpurity.warm()
	var chunk := 4 * EXPORT_NSIDE * EXPORT_NSIDE + HEALPix.xy2nest(4, 5)
	var ns := EXPORT_NSIDE
	while ns < (1 << DEPTH):
		chunk = (chunk << 2) | 3
		ns *= 2
	_c = HEALPix.pix2vec_nest(1 << DEPTH, chunk)
	_n = Vector3.UP.cross(_c).normalized()
	_t = _c.cross(_n)
	_pd = _planet(DUNE_M)


func after_each() -> void:
	PlanetData.TileFrame.use_native = true


func _planet(dune_m: float) -> PlanetData:
	var pd := PlanetData.new()
	pd.planet_name = "shore_dunes_test"
	pd.radius = RADIUS
	pd.max_height = 1.0
	pd.height_offset = 0.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_resolution = 32
	pd.max_quadtree_depth = DEPTH
	pd.export_nside = EXPORT_NSIDE
	pd.export_nside_min = EXPORT_NSIDE
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = ""
	pd.sea_surface = true
	pd.shore_profile = true
	pd.shore_probe_m = 734.0
	pd.shore_dune_m = dune_m
	var ground := BiomeDefinition.new()
	ground.biome_type = "test-ground"
	pd.biome_definitions = [ground]
	var tiles := {}
	var ring: Array = [HEALPix.vec2pix_nest(EXPORT_NSIDE, _c)]
	for _r in 3:
		var next: Array = []
		for t: int in ring:
			if tiles.has(t):
				continue
			tiles[t] = true
			for nb: Variant in HEALPix.get_neighbors_nest(EXPORT_NSIDE, t).values():
				if int(nb) >= 0:
					next.append(int(nb))
		ring = next
	for t: int in tiles:
		var grid := HEALPix.get_pixel_grid(EXPORT_NSIDE, t, 2 * TILE_RES)
		var texels := PackedFloat32Array()
		for y in TILE_RES:
			for x in TILE_RES:
				texels.append(SLOPE * RADIUS * (grid[2 * y + 1][2 * x + 1] as Vector3).dot(_n))
		pd.store_chunk_image("hp_n%d_p%d" % [EXPORT_NSIDE, t],
				Image.create_from_data(TILE_RES, TILE_RES, false, Image.FORMAT_RF, texels.to_byte_array()), [])
	pd.prepare_shore()
	return pd


## The unit direction [param x] m inland of the waterline and [param s] m along it.
func _at(x: float, s: float) -> Vector3:
	return (_c + (_n * x + _t * s) / RADIUS).normalized()


func test_dunes_only_where_they_belong() -> void:
	var k := ShoreProfile.make(0.05, 1.8, 0.005, 0.11, 3.0, 400.0, 3000.0, 0.015, 734.0, DUNE_M)
	var none := ShoreProfile.make(0.05, 1.8, 0.005, 0.11, 3.0, 400.0, 3000.0, 0.015, 734.0)
	var tallest := 0.0
	for i in 4000:
		var p := Vector3(i * 37.7, i * -11.3, i * 5.9)
		var x := 5.0 + fposmod(i * 7.31, 900.0)
		assert_eq(ShoreProfile.dunes(p.x, p.y, p.z, x * SLOPE, SLOPE, none), 0.0)
		assert_eq(ShoreProfile.dunes(p.x, p.y, p.z, x * 0.0008, 0.0008, k), 0.0, "a flat marsh")
		assert_eq(ShoreProfile.dunes(p.x, p.y, p.z, x * 0.03, 0.03, k), 0.0, "a steep coast")
		var h := ShoreProfile.dunes(p.x, p.y, p.z, x * SLOPE, SLOPE, k)
		assert_true(h >= 0.0 and h <= DUNE_M, "0 .. the setting: %f" % h)
		if x <= 50.0 or x >= 700.0:
			assert_eq(h, 0.0, "the beach face and the plain behind keep their shape")
		tallest = maxf(tallest, h)
	assert_gt(tallest, 0.4 * DUNE_M, "there are dunes")


func test_continuous_and_gentle() -> void:
	var steepest := 0.0
	for s: float in [0.0, 1370.0, 4210.0, 7777.0]:
		var before := NAN
		for i in 1600:
			var h := _pd.sample_height_for_direction(_at(i * 0.5, s))
			if not is_nan(before):
				steepest = maxf(steepest, absf(h - before) / 0.5)
			before = h
	assert_lt(steepest, 0.62, "under the angle of repose (31 deg)")


func test_the_csharp_twin_samples_identically() -> void:
	if not PlanetData.TileFrame.native_available():
		pending("no C# assembly")
		return
	var fast := _pd.make_tile_frame()
	PlanetData.TileFrame.use_native = false
	var slow := _pd.make_tile_frame()
	PlanetData.TileFrame.use_native = true
	var far := _pd.shore_distance_sampler()
	var answered := 0
	for i in 3000:
		var d := _at(-200.0 + fposmod(i * 3.77, 1100.0), i * 2.9)
		var ipix := HEALPix.vec2pix_nest(EXPORT_NSIDE, d)
		var want := _pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, EXPORT_NSIDE, slow, 0.0, CrackCarve.NONE)
		_pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, EXPORT_NSIDE, fast, 0.0, CrackCarve.NONE)
		var got: float = fast.native.Sample(d, ipix, EXPORT_NSIDE, 0.0, CrackCarve.NONE)
		if not is_nan(got):
			answered += 1
			assert_eq(got, want)
		assert_eq(far.call(d), _pd.shore_at(d).y, "the distance to the sea")
	assert_gt(answered, 2900)


func test_the_belt_gets_the_fine_level() -> void:
	var ns := 1 << DEPTH
	assert_eq(_pd.shore_holds_waterline(ns, HEALPix.vec2pix_nest(ns, _at(0.0, 0.0))), 1)
	assert_eq(_pd.shore_holds_waterline(ns, HEALPix.vec2pix_nest(ns, _at(450.0, 0.0))), 1)
	assert_eq(_pd.shore_holds_waterline(ns, HEALPix.vec2pix_nest(ns, _at(1500.0, 0.0))), 0)
	var bare := _planet(0.0)
	assert_eq(bare.shore_holds_waterline(ns, HEALPix.vec2pix_nest(ns, _at(700.0, 0.0))), 0)


func test_a_scatter_belt_along_the_sea() -> void:
	var ns := 1 << (DEPTH - 1)
	var ipix := HEALPix.vec2pix_nest(ns, _at(200.0, 0.0))
	var res := 16
	var grid := PackedVector3Array()
	var vid := PackedInt32Array()
	var centre := HEALPix.pix2vec_nest(ns, ipix) * RADIUS
	for row: PackedVector3Array in HEALPix.get_pixel_grid(ns, ipix, res):
		for d: Vector3 in row:
			grid.append(d * (RADIUS + _pd.sample_height_for_direction(d)) - centre)
			vid.append(1)
	var ground := NovaScatter.Ground.new(res, grid, vid, centre)
	var box := BoxMesh.new()
	var layer := {"variant": 1, "slot": 1, "seed": 5, "nside": NovaScatter.scatter_nside(RADIUS, 8.0), "clump_cells": 1, "cell_side_m": 8.0,
		"clump_share": 1.0, "density": 1.0, "scale_min": 1.0, "scale_max": 1.0, "sink": 0.0, "align": 0.0, "cos_slope": 0.0,
		"meshes": [box], "heights": PackedFloat32Array([1.0]), "reaches": PackedFloat32Array([0.5]), "view_limit": 0.0,
		"view_m": 100.0, "spill": 0.0, "shore_min": 100.0, "shore_max": 200.0}
	var laid := NovaScatter.lay_chunk([layer], ns, ipix, ground, {"shore_x": _pd.shore_distance_sampler()})
	var n := 0
	for rows: PackedFloat32Array in laid.values():
		for i in range(0, rows.size(), 16):
			var p := centre + Vector3(rows[i + 12], rows[i + 13], rows[i + 14])
			var x := _pd.shore_at(p.normalized()).y
			assert_between(x, 79.0, 261.0)
			n += 1
	assert_gt(n, 50, "the belt is not empty")


func test_near_sea_bed_does_not_turn_with_the_wind() -> void:
	var patch := SeaNearPatch.new()
	add_child_autofree(patch)
	patch.setup(_pd, 0)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://assets/_universe/environment/terrain/sea_surface.gdshader")
	var cam := _c * (RADIUS + 20.0)
	patch.follow(cam, _c, _n, _t, mat, 1)
	WorkerThreadPool.wait_for_task_completion(patch._bathy_task)
	# wait_for_task_completion gives the task back: _poll_bathy would ask for it again.
	patch._bathy_task = WorkerThreadPool.add_task(func() -> void: pass)
	while not WorkerThreadPool.is_task_completed(patch._bathy_task):
		await wait_physics_frames(1)
	patch.follow(cam, _c, _n, _t, mat, 1)
	assert_true(patch.visible, patch.hidden_reason)
	var laid: Vector3 = mat.get_shader_parameter(&"sea_bathy_e1")
	assert_almost_eq(laid.dot(_n), 1.0, 1e-4, "laid along the patch's axes of the moment")
	var turned := (_n + _t).normalized()
	patch.follow(cam, _c, turned, _c.cross(turned), mat, 1)
	assert_almost_eq((patch.get_instance_shader_parameter(&"sea_patch_e1") as Vector3).dot(turned), 1.0, 1e-4, "the patch turns with the wind")
	assert_almost_eq((mat.get_shader_parameter(&"sea_bathy_e1") as Vector3).dot(laid), 1.0, 1e-6, "its bed does not")
