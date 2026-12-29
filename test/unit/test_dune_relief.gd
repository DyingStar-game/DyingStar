extends GutTest
## DuneRelief: the dune fields computed in the relief, from the pure field up to the sampler contract — the
## mesh, the collision and a gameplay query stand on the same sand — and its C# twin (DuneFieldNative),
## bit-identical to the GDScript reference.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd \
##       -gtest=res://test/unit/test_dune_relief.gd

const RADIUS := 6340000.0
const SAND := "aride_desert-corundum_sand_desert"

const TILE_RES := 16
const EXPORT_NSIDE := 1024
const P_RADIUS := 6340000.0

var _native: RefCounted = null


func before_all() -> void:
	_native = DuneRelief.make_native(EXPORT_NSIDE, RADIUS, 24.0)


func after_all() -> void:
	DuneRelief.use_native = true
	PlanetData.TileFrame.use_native = true


## Unit directions spread over the sphere, poles and antimeridian included.
func _dirs(count: int) -> PackedVector3Array:
	var out := PackedVector3Array([Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD,
			Vector3.BACK, Vector3(-1.0, 1e-9, 1e-9).normalized()])
	var rng := RandomNumberGenerator.new()
	rng.seed = 92
	while out.size() < count:
		var v := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
		if v.length() > 0.2:
			out.append(v.normalized())
	return out


# ===================================================================
# The field
# ===================================================================

func test_field_is_sand_above_the_ground_and_bounded() -> void:
	var lo := INF
	var hi := -INF
	for d in _dirs(3000):
		var h := DuneRelief.field_at(d, RADIUS, 25.0)
		lo = minf(lo, h)
		hi = maxf(hi, h)
	assert_gte(lo, 0.0, "dunes only add sand")
	assert_lt(hi, 260.0, "the tallest mega dune")
	assert_gt(hi, 60.0, "mega dunes exist somewhere")


func test_field_is_deterministic_and_dropped_on_a_coarse_grid() -> void:
	for d in _dirs(200):
		assert_eq(DuneRelief.field_at(d, RADIUS, 25.0), DuneRelief.field_at(d, RADIUS, 25.0))
		assert_eq(DuneRelief.field_at(d, RADIUS, DuneRelief.GATE_ALL_M), 0.0, "dropped, not faded")


func test_every_recipe_grows_somewhere() -> void:
	var best := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
	for d in _dirs(4000):
		var w := DuneRelief.recipe_weights(d.x, d.y, d.z, RADIUS)
		for k in 5:
			best[k] = maxf(best[k], w[k])
	for k in 5:
		assert_gt(best[k], 0.9, "recipe %d is whole somewhere" % k)


## Slopes over 5 m steps at full detail, across and along the wind: sand does not stand past its angle of repose.
func test_slopes_stay_under_the_angle_of_repose() -> void:
	var steep := 0
	var total := 0
	var worst := 0.0
	var step := 5.0 / RADIUS
	for d in _dirs(1500):
		var t1 := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
		var t2 := d.cross(t1)
		var h := DuneRelief.field_at(d, RADIUS, 25.0)
		for t: Vector3 in [t1, t2]:
			var slope := absf(DuneRelief.field_at((d + t * step).normalized(), RADIUS, 25.0) - h) / 5.0
			worst = maxf(worst, slope)
			total += 1
			if slope > tan(deg_to_rad(35.0)):
				steep += 1
	gut.p("worst slope %.1f deg, %d of %d over 35 deg" % [rad_to_deg(atan(worst)), steep, total])
	assert_lt(float(steep) / float(total), 0.005, "under half a percent of the steps is steeper than 35 degrees")
	assert_lt(worst, tan(deg_to_rad(50.0)), "and none is a wall")


## V4 frozen on 2026-12-23 (Windows 11): no libm call in the field, so every machine must give these (to the last digits a
## literal can carry).
## A change here is a change of the relief: bump DuneRelief.ALGO_VERSION and freeze again.
const GOLDEN: Array = [
	1.2798199193363757, 1.2355605166625963, 86.54388188490599, 1.3020615200225738,
	0.9924322753513538, 5.842416744078653, 86.54955225755269, 99.50063779004434,
	18.5570775666368, 1.9316966750649893, 30.446731111647473, 80.1758091116407,
]


func test_field_gives_the_frozen_heights() -> void:
	var dirs := _dirs(12)
	var got := PackedFloat64Array()
	for d in dirs:
		got.append(DuneRelief.field_at(d, RADIUS, 25.0))
	if GOLDEN.is_empty():
		gut.p("GOLDEN = %s" % [var_to_str(Array(got))])
		pending("golden heights not frozen yet")
		return
	for i in got.size():
		# Not assert_eq: the engine does not round a decimal literal to the nearest double.
		assert_almost_eq(got[i], float(GOLDEN[i]), 1.0e-12, "direction %d" % i)


# ===================================================================
# C# twin == GDScript reference, bit for bit
# ===================================================================

func test_native_field_is_bit_identical_to_the_gdscript_reference() -> void:
	assert_true(DuneRelief.native_available(), "the C# assembly must be built")
	if _native == null:
		return
	var mismatches := 0
	var nonzero := 0
	for d in _dirs(2500):
		for pitch: float in [12.0, 25.0, 50.0, 100.0, 200.0, 320.0, 500.0]:
			var gd := DuneRelief.field_at(d, RADIUS, pitch)
			var cs: float = _native.Field(d, RADIUS, pitch)
			if gd != cs:
				mismatches += 1
			if gd != 0.0:
				nonzero += 1
	assert_gt(nonzero, 10000)
	assert_eq(mismatches, 0, "C# and GDScript must agree bit for bit")


func test_native_mask_is_bit_identical() -> void:
	if _native == null:
		pending("no C# assembly")
		return
	var n := DuneRelief.MASK_N + 1
	var mask := PackedFloat32Array()
	mask.resize(n * n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in mask.size():
		mask[i] = rng.randf()
	var mismatches := 0
	for i in 2000:
		var u := rng.randf()
		var v := rng.randf()
		if DuneRelief.mask_at(mask, u, v) != float(_native.Mask(mask, u, v)):
			mismatches += 1
	assert_eq(mismatches, 0)
	assert_eq(DuneRelief.mask_at(mask, 0.0, 0.0), mask[0], "a lattice point reads its own weight")
	assert_almost_eq(DuneRelief.mask_at(mask, 1.0, 1.0), mask[n * n - 1], 1e-12)
	assert_eq(DuneRelief.mask_at(PackedFloat32Array([0.25]), 0.3, 0.9), 0.25, "one value: the whole tile")


## Not a limit, a number to read: what the dunes add to a chunk of 65 x 65 vertices (the C# figure includes the
## call from GDScript, which a chunk's own C# sampler does not pay).
func test_prints_the_cost_of_a_chunk() -> void:
	var dirs := _dirs(4225)
	var t0 := Time.get_ticks_usec()
	for d in dirs:
		DuneRelief.field_at(d, RADIUS, 25.0)
	var gd_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var cs_ms := -1.0
	if _native != null:
		t0 = Time.get_ticks_usec()
		for d in dirs:
			_native.Field(d, RADIUS, 25.0)
		cs_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	gut.p("dunes on 4225 vertices: GDScript %.1f ms, C# %.1f ms" % [gd_ms, cs_ms])
	pass_test("measured")


# ===================================================================
# Planet contract
# ===================================================================

func _planet() -> PlanetData:
	var pd := PlanetData.new()
	pd.planet_name = "dunes"
	pd.radius = P_RADIUS
	pd.max_height = 500.0
	pd.height_offset = 0.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_resolution = 32
	pd.max_quadtree_depth = 13
	pd.export_nside = EXPORT_NSIDE
	pd.export_nside_min = 1
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = ""
	return pd


func _flat_tile() -> Image:
	var img := Image.create_empty(TILE_RES, TILE_RES, false, Image.FORMAT_RF)
	img.fill(Color(0.2, 0.0, 0.0))
	return img


## A planet with flat ground on export tile [param ipix] and the eight around it, [param zones] on the tile.
func _planet_with(ipix: int, zones_by_tile: Dictionary) -> PlanetData:
	var pd := _planet()
	var tiles: Array = [ipix]
	tiles.append_array(HEALPix.get_neighbors_nest(EXPORT_NSIDE, ipix).values())
	for t: Variant in tiles:
		if int(t) >= 0:
			pd.store_chunk_image("hp_n%d_p%d" % [EXPORT_NSIDE, int(t)], _flat_tile(), [])
	pd.set_dune_overrides(zones_by_tile)
	return pd


func _tile() -> int:
	return 4 * EXPORT_NSIDE * EXPORT_NSIDE + HEALPix.xy2nest(300, 517)


func _full_sand() -> Dictionary:
	return {"biome_type": SAND, "coverage": "full"}


func _all_sand(ipix: int) -> Dictionary:
	var zones := {ipix: [_full_sand()]}
	for t: Variant in HEALPix.get_neighbors_nest(EXPORT_NSIDE, ipix).values():
		if int(t) >= 0:
			zones[int(t)] = [_full_sand()]
	return zones


func test_mask_is_whole_inside_the_biome_and_nothing_outside() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, _all_sand(ipix))
	assert_eq(Array(pd.dune_mask(ipix)), [1.0], "sand all round: one value, whole")
	var east := int(HEALPix.get_neighbors_nest(EXPORT_NSIDE, ipix)["E"])
	var far := int(HEALPix.get_neighbors_nest(EXPORT_NSIDE, int(HEALPix.get_neighbors_nest(EXPORT_NSIDE, east)["E"]))["E"])
	assert_eq(Array(pd.dune_mask(far)), [0.0], "no dune zone within reach: one value, nothing")


## Sand on the tile alone: the dunes fade to nothing at its edge, and a lattice point shared with the
## neighbour tile gets the same weight from both.
func test_mask_fades_at_the_biome_edge_and_tiles_agree_on_their_border() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, {ipix: [_full_sand()]})
	var mask := pd.dune_mask(ipix)
	var n := DuneRelief.MASK_N + 1
	assert_eq(mask.size(), n * n)
	@warning_ignore("integer_division")
	var mid := (n / 2) * n + n / 2
	assert_eq(mask[mid], 1.0, "whole in the middle")
	var edge_max := 0.0
	for i in n:
		edge_max = maxf(edge_max, maxf(maxf(mask[i], mask[(n - 1) * n + i]), maxf(mask[i * n], mask[i * n + n - 1])))
	assert_lt(edge_max, 0.05, "next to nothing on the biome's edge")
	var grid := HEALPix.get_pixel_grid(EXPORT_NSIDE, ipix, DuneRelief.MASK_N)
	var disagree := 0
	for t: Variant in HEALPix.get_neighbors_nest(EXPORT_NSIDE, ipix).values():
		var other := pd.dune_mask(int(t))
		if other.size() == 1:
			continue
		var ogrid := HEALPix.get_pixel_grid(EXPORT_NSIDE, int(t), DuneRelief.MASK_N)
		for yi in n:
			for xi in n:
				if not (xi == 0 or yi == 0 or xi == n - 1 or yi == n - 1):
					continue
				for yj in n:
					for xj in n:
						if not (xj == 0 or yj == 0 or xj == n - 1 or yj == n - 1):
							continue
						if (grid[yi][xi] as Vector3).distance_to(ogrid[yj][xj]) * P_RADIUS < 0.5 \
								and mask[yi * n + xi] != other[yj * n + xj]:
							disagree += 1
	assert_eq(disagree, 0, "a shared lattice point has one weight")


func test_sampler_adds_the_dunes_and_native_and_gdscript_agree() -> void:
	var ipix := _tile()
	var grid := HEALPix.get_pixel_grid(EXPORT_NSIDE, ipix, 24)
	var zones := {ipix: [_full_sand()]}
	var east := int(HEALPix.get_neighbors_nest(EXPORT_NSIDE, ipix)["E"])
	zones[east] = [_full_sand()]
	# 1. C# everywhere: the frame's sampler and the frameless query.
	var pd := _planet_with(ipix, zones)
	assert_true(pd.has_dunes())
	var frame := pd.make_tile_frame()
	pd.prepare_mountain_frame(frame, EXPORT_NSIDE, ipix)
	var framed := PackedFloat64Array()
	var free := PackedFloat64Array()
	var raised := 0
	for yi in 25:
		for xi in 25:
			var d: Vector3 = grid[yi][xi]
			framed.append(pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, EXPORT_NSIDE, frame, 25.0,
					CrackCarve.NONE))
			free.append(pd.sample_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, -1, null, 25.0, CrackCarve.NONE))
			if framed[framed.size() - 1] > 100.0 + 0.5:
				raised += 1
	assert_gt(raised, 200, "the dunes stand on the flat ground (100 m)")
	# 2. GDScript everywhere.
	DuneRelief.use_native = false
	PlanetData.TileFrame.use_native = false
	var pd2 := _planet_with(ipix, zones)
	assert_true(pd2._dune_native == null, "GDScript path forced")
	var k := 0
	var worst_frame := 0.0
	var worst_script := 0.0
	for yi in 25:
		for xi in 25:
			var h := pd2.sample_height_for_direction(grid[yi][xi], -1, -1, Vector2i(-1, -1), null, -1, null, 25.0,
					CrackCarve.NONE)
			worst_frame = maxf(worst_frame, absf(framed[k] - free[k]))
			worst_script = maxf(worst_script, absf(h - free[k]))
			k += 1
	DuneRelief.use_native = true
	PlanetData.TileFrame.use_native = true
	# The flat ground itself is read through two interpolations (the frame's tile, the frameless lookup): rounding apart.
	assert_lt(worst_frame, 1.0e-9, "a chunk's frame and a gameplay query read the same C# value")
	# Bit for bit where the engine and .NET share the libm (Linux): the mask's tile coordinates go through atan2,
	# an ulp apart on Windows (test_tile_frame_native.gd holds its heights to the same micrometre).
	if OS.get_name() == "Linux":
		assert_eq(worst_script, 0.0)
	else:
		assert_lt(worst_script, 1.0e-6)


## The LOD reads the camera's altitude four times a second: a mask not built yet must not hold the main thread
## (43-138 s of a cold intro at 4 CPUs, 2026-12-16). The pool is held here, so the mask's task cannot start.
func test_the_cameras_altitude_never_waits_for_a_mask() -> void:
	var ipix := _tile()
	var d := HEALPix.pix2vec_nest(EXPORT_NSIDE, ipix)
	for yi in 25:  # somewhere the dunes stand
		var whole := _planet_with(ipix, _all_sand(ipix))
		if whole.crack_aware_surface_dist(d) > P_RADIUS + 101.0:
			break
		d = HEALPix.get_pixel_grid(EXPORT_NSIDE, ipix, 24)[yi][12]
	var pd := _planet_with(ipix, _all_sand(ipix))
	var terrain := PlanetTerrain.new()
	autofree(terrain)
	terrain.planet_data = pd
	var gate := Semaphore.new()
	var held: Array[int] = []
	for i in 64:
		held.append(PerfTasks.add_task("test:hold", gate.wait))
	OS.delay_msec(50)
	var camera := d * (P_RADIUS + 150.0)
	assert_almost_eq(terrain._ground_under_camera(camera), P_RADIUS + 100.0, 0.01, "the relief without its dunes")
	assert_true(pd._dune_building.has(ipix), "the mask is asked of a worker")
	terrain._cam_ground_m = P_RADIUS + 130.0
	terrain._cam_ground_at = camera + Vector3.ONE
	assert_eq(terrain._ground_under_camera(camera), P_RADIUS + 130.0, "near the last whole reading: that one")
	for i in held.size():
		gate.post()
	for id in held:
		PerfTasks.wait(id, "test")
	pd._join_dune_builds()
	var ground: float = terrain._ground_under_camera(camera)
	assert_gt(ground, P_RADIUS + 101.0, "the mask built: the dunes stand")
	assert_eq(ground, pd.crack_aware_surface_dist(d), "and the reading is the whole one")
	assert_eq(terrain._cam_ground_at, camera, "kept")


## A reading that places something waits for the mask: queued behind a pool held up, it is built here.
func test_a_mask_still_queued_is_built_by_the_reader() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, _all_sand(ipix))
	var gate := Semaphore.new()
	var held: Array[int] = []
	for i in 64:
		held.append(PerfTasks.add_task("test:hold", gate.wait))
	OS.delay_msec(50)
	pd._dune_build_later(ipix)
	assert_eq(Array(pd.dune_mask(ipix)), [1.0], "built, the pool still held")
	for i in held.size():
		gate.post()
	for id in held:
		PerfTasks.wait(id, "test")
	pd._join_dune_builds()


## A planet with one straight road over every tile.
class WithRoad:
	extends PlanetData
	var road := {}

	func get_chunk_roads(_nside: int, _ipix: int) -> Array:
		return [road]


## The published line profiles (PlanetData.grade_bake_key) do not carry the dunes' shapes, only LINE_VERSION: nothing of a dune
## anywhere on a line's bed.
func test_no_dune_reaches_a_road() -> void:
	# The second tile is where HEALPix draws its cells out the most, twice as long as they are wide.
	for ipix: int in [_tile(), HEALPix.xy2nest(EXPORT_NSIDE - 2, 2)]:
		var grid := HEALPix.get_pixel_grid(EXPORT_NSIDE, ipix, 2)
		_road_through_the_dunes(ipix, grid[0][0], grid[2][2])
		_road_through_the_dunes(ipix, grid[0][2], grid[2][0])


func _road_through_the_dunes(ipix: int, start: Vector3, end: Vector3) -> void:
	var from := HEALPix.vec2lonlat(start)
	var to := HEALPix.vec2lonlat(end)
	var pd := WithRoad.new()
	pd.planet_name = "dunes"
	pd.radius = P_RADIUS
	pd.chunk_heightmap_res = TILE_RES
	pd.export_nside = EXPORT_NSIDE
	pd.road = {"feature_id": 1, "road_type": "highway", "centerline": PackedVector2Array([from, to]),
			"_cum_lengths": PackedFloat64Array([0.0, start.angle_to(end) * P_RADIUS])}
	pd.set_dune_overrides(_all_sand(ipix))
	var side := end.cross(start).normalized()
	var edge := RoadTerrain.get_half_width_m(pd.road)
	var bed := 0.0
	var away := 0.0
	for k in range(1, 800):
		var on := HEALPix.lonlat2vec(lerpf(from.x, to.x, k / 800.0), lerpf(from.y, to.y, k / 800.0))
		for off: float in [-edge, 0.0, edge]:
			bed = maxf(bed, pd._dune_offset((on + side * off / P_RADIUS).normalized(), 25.0))
		away = maxf(away, pd._dune_offset((on + side * 1500.0 / P_RADIUS).normalized(), 25.0))
	assert_eq(bed, 0.0, "the ground of the road is the terrain's alone")
	assert_gt(away, 5.0, "and the dunes stand further off")


func test_a_body_without_dunes_is_untouched() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, {})
	assert_false(pd.has_dunes())
	assert_eq(pd.dune_signature(), "")
	var d := HEALPix.pix2vec_nest(EXPORT_NSIDE, ipix)
	assert_almost_eq(pd.sample_height_for_direction(d), 100.0, 1e-4, "the float32 tile alone")


func test_dunes_re_key_the_cache() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, _all_sand(ipix))
	assert_eq(pd.dune_signature(), "_dn%d" % DuneRelief.ALGO_VERSION)
	var bd: BiomeDefinition = pd.get_biome_by_type(SAND)
	assert_true(bd.dune_fields, "the corundum sand desert asks for dune fields")


# ===================================================================
# Fine mesh source (DuneFineHeightNative)
# ===================================================================

## A fine mesh laid over the terrain reads the dunes through DuneFineHeightNative, in a tangent plane. Its C# height
## is the GDScript reference bit for bit, at every pitch, and at a terrain vertex it is the terrain's own dune
## relief: the fine mesh passes through the 25 m grid.
func test_fine_patch_is_the_reference_and_meets_the_terrain() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, _all_sand(ipix))
	var centre := HEALPix.pix2vec_nest(EXPORT_NSIDE, ipix)
	var patch: RefCounted = pd.make_dune_fine_height(centre, 600.0)
	assert_true(patch != null, "the C# assembly must be built")
	if patch == null:
		return
	assert_eq(float(patch.Reach), 600.0)
	var differ := 0
	var off_terrain := 0
	var raised := 0
	for iy in range(-12, 13):
		for ix in range(-12, 13):
			var x := ix * 47.0
			var y := iy * 41.0
			var d := pd.dune_plane_dir(centre, x, y)
			assert_eq(Vector3(patch.Dir(x, y)), d)
			for pitch: float in [1.0, 4.0, 12.0, 24.0]:
				var cs: float = patch.Height(x, y, pitch)
				if cs != pd.dune_fine_offset(d, pitch):
					differ += 1
				if cs != pd._dune_offset(d, 0.0):
					off_terrain += 1
				if cs > 0.5:
					raised += 1
	assert_gt(raised, 500, "dunes stand in the patch")
	assert_eq(differ, 0, "C# patch == GDScript reference")
	assert_eq(off_terrain, 0, "the fine surface is the terrain's own, read finer")


func test_fine_patch_fades_with_the_mask_and_is_null_without_dunes() -> void:
	var ipix := _tile()
	var pd := _planet_with(ipix, {ipix: [_full_sand()]})
	var grid := HEALPix.get_pixel_grid(EXPORT_NSIDE, ipix, 2)
	var corner: Vector3 = grid[0][0]
	var middle: Vector3 = grid[1][1]
	assert_lt(pd.dune_fine_offset(corner, 4.0), 0.05 * 260.0, "next to nothing on the biome's edge")
	var patch: RefCounted = pd.make_dune_fine_height(middle, 100.0)
	if patch != null:
		assert_eq(float(patch.Height(0.0, 0.0, 4.0)), pd.dune_fine_offset(middle, 4.0))
	assert_true(_planet_with(ipix, {}).make_dune_fine_height(middle, 100.0) == null)
	assert_eq(_planet_with(ipix, {}).dune_fine_offset(middle, 4.0), 0.0)
