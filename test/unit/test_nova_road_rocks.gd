extends GutTest
## The scattered rocks beside a mountain road: they stand on the ground its cutting leaves, and none reaches onto it.
##
## Reported on tarsis_3 (24.868 N, 39.649 W and 39.626 W): boulders in the air over the slope of a cutting, laid on the
## chunk's 13 m grid while the cutting is drawn eight times finer (GradeRefine), and a rock 40 m wide across the road
## from M01 to M03, which ran between the five points NovaClearance looked at under it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_road_rocks.gd

const NSIDE := 8192
const RES := 64
const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0
const FID := 3
## The hillside the road runs along: it rises to the north up to a terrace, whose edge the cutting's wall reaches 21 m out.
const HILLSIDE := 0.7
const TERRACE_M := 16.0

var _ipix := HEALPix.vec2pix_nest(NSIDE, HEALPix.lonlat2vec(-39.6, 24.8))
var _middle := HEALPix.vec2lonlat(HEALPix.pix2vec_nest(NSIDE, _ipix))
var _center := PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(NSIDE, _ipix) * RADIUS)
var _made := {}


func _hill(dir: Vector3) -> float:
	return 100.0 + HILLSIDE * minf((HEALPix.vec2lonlat(dir).y - _middle.y) * MPD, TERRACE_M)


## A road along the hillside through the middle of the chunk, 2 km long.
func _road() -> Dictionary:
	var clat := cos(deg_to_rad(_middle.y))
	var cl := PackedVector2Array()
	var cum := PackedFloat64Array()
	for i in 101:
		cl.append(_middle + Vector2((i * 20.0 - 1000.0) / (MPD * clat), 0.0))
		cum.append(i * 20.0)
	return {"feature_id": FID, "centerline": cl, "_cum_lengths": cum, "road_type": "road", "width": 8.0,
			"max_slope_degrees": 4}


## The chunk as the game builds it: {ctx, grid (chunk-local), fine (GradeRefine), solid (the triangles drawn)}.
func _chunk() -> Dictionary:
	if not _made.is_empty():
		return _made
	var road := _road()
	var prof := GradeProfile.compute(road, _hill, false)
	assert_true(prof["ok"])
	var profiles := {FID: prof}
	var ctx := {"pieces": [road], "profiles": profiles, "pads": [], "villages": [], "village_roads": [],
			"m_per_deg": MPD, "native": GradeBed.make_native([road], profiles),
			"floor_margin": GradeBed.floor_margin_m(HEALPix.pixel_side_length(NSIDE, RADIUS) / RES)}
	var dirs: Array = HEALPix.get_pixel_grid(NSIDE, _ipix, RES)
	var n := (RES + 1) * (RES + 1)
	var heights := PackedFloat64Array()
	var band := PackedByteArray()
	var grid := PackedVector3Array()
	for yi in RES + 1:
		for xi in RES + 1:
			var dir: Vector3 = dirs[yi][xi]
			var raw := _hill(dir)
			var h := GradeBed.apply(raw, HEALPix.vec2lonlat(dir), ctx)
			heights.append(h)
			band.append(int(h != raw))
			grid.append(dir * (RADIUS + h) - _center)
	var pd := PlanetData.new()
	pd.radius = RADIUS
	var ref := GradeRefine.build(pd, NSIDE, _ipix, GradeRefine.Grid.new(RES, dirs, heights, band), ctx, _hill, true)
	assert_false(ref.is_empty(), "the road refines the cells it crosses")
	var faces := PackedVector3Array()
	for yi in RES:
		for xi in RES:
			if ref.quads[yi * RES + xi] == 0:
				var i := yi * (RES + 1) + xi
				for v: int in [i, i + RES + 1, i + 1, i + 1, i + RES + 1, i + RES + 2]:
					faces.append(grid[v])
	for v: int in ref.tris:
		faces.append(grid[v] if v < n else (ref.pos[v - n] as Vector3) - _center)
	var solid := TriangleMesh.new()
	solid.create_from_faces(faces)
	_made = {"ctx": ctx, "grid": grid, "fine": ref.fine, "solid": solid, "dirs": dirs, "heights": heights, "band": band}
	return _made


func _layer(size: Vector3) -> Dictionary:
	var mesh := BoxMesh.new()
	mesh.size = size
	return {
		"variant": 0, "slot": 1, "seed": 99, "nside": NSIDE << 6, "clump_cells": 1, "clump_share": 1.0,
		"cell_side_m": HEALPix.pixel_side_length(NSIDE << 6, RADIUS), "view_m": 300.0, "view_limit": 0.0,
		"spill": 0.0, "density": 1.0, "scale_min": 1.0, "scale_max": 1.0, "sink": 0.05, "align": 1.0,
		"cos_slope": 0.0, "meshes": [mesh], "heights": PackedFloat32Array([size.y]),
		"reaches": PackedFloat32Array([maxf(size.x, size.z) * 0.5]),
	}


## The rocks of [param layer] laid on the chunk, on its refined cells when [param fine], with [param zones].
func _laid(layer: Dictionary, fine: bool, zones := {}) -> Array[Transform3D]:
	var chunk := _chunk()
	var vid := PackedInt32Array()
	vid.resize((RES + 1) * (RES + 1))
	var ground := NovaScatter.Ground.new(RES, chunk.grid, vid, _center, chunk.fine if fine else [])
	var out: Array[Transform3D] = []
	for rows: PackedFloat32Array in NovaScatter.lay_chunk([layer], NSIDE, _ipix, ground, zones).values():
		for at in range(0, rows.size(), NovaScatter.ROW):
			out.append(NovaScatter.row_transform(rows, at))
	return out


## How far (m) chunk-local [param p] stands over the ground drawn under it; NAN off the chunk.
func _air(p: Vector3) -> float:
	var up := (_center + p).normalized()
	var hit := (_chunk().solid as TriangleMesh).intersect_ray(p + up * 200.0, -up)
	return NAN if hit.is_empty() else (p - (hit.position as Vector3)).dot(up)


func _from_road(p: Vector3) -> float:
	return (HEALPix.vec2lonlat((_center + p).normalized()).y - _middle.y) * MPD


func test_a_rock_stands_on_the_cutting_the_chunk_draws() -> void:
	var layer := _layer(Vector3(1.0, 1.0, 1.0))
	var worst := {}
	for fine: bool in [false, true]:
		worst[fine] = 0.0
		var beside := 0
		for rock in _laid(layer, fine):
			var air := _air(rock.origin + rock.basis.y * 0.05)
			if not is_nan(air):
				worst[fine] = maxf(worst[fine], absf(air))
				beside += int(absf(_from_road(rock.origin)) < 20.0)
		assert_gt(beside, 100, "rocks beside the road")
	assert_gt(worst[false], 1.0, "on the grid alone they stood off the cutting")
	assert_lt(worst[true], 0.02, "every rock touches the ground drawn under it")


## The vertices round a crack slide onto its rim, up to 35 m off the grid: a rock laid by its place on the grid took the
## height of the plateau over the floor of the canyon, 180 m up (tarsis_3, 39.6487 W 24.8685 N).
func test_a_cell_slid_onto_the_rim_of_a_crack_is_left_out() -> void:
	var chunk := _chunk()
	var refined := (chunk.fine[0] as PackedByteArray)
	var cell := -1
	for i in refined.size():
		if refined[i] > 0 and i % RES > 2 and i % RES < RES - 2:
			cell = i
			break
	assert_gt(cell, -1)
	var corner := floori(cell / float(RES)) * (RES + 1) + cell % RES
	var world: Array[Vector3] = []
	for v: Vector3 in chunk.grid:
		world.append(_center + v)
	world[corner] = (world[corner].normalized() + world[corner].cross(Vector3.UP).normalized() * 5.0 / RADIUS).normalized() \
			* world[corner].length()
	var pd := PlanetData.new()
	pd.radius = RADIUS
	var ref := GradeRefine.build(pd, NSIDE, _ipix,
			GradeRefine.Grid.new(RES, chunk.dirs, chunk.heights, chunk.band, PackedByteArray(), world), chunk.ctx, _hill, true)
	assert_eq(int(ref.quads[cell]), 1, "still drawn finer")
	var out: int = GradeRefine.FINE_LEFT_OUT
	var levels: PackedByteArray = ref.fine[0]
	assert_eq(refined.count(out), 0)
	assert_eq(levels[cell], out, "its nodes are not where the grid says")
	assert_between(levels.count(out), 1, 4, "and the cells sharing that corner, but no other")
	assert_eq(levels.count(0), refined.count(0))


func test_no_half_of_a_boulder_hangs_over_a_cutting() -> void:
	var size := Vector3(12.0, 4.0, 12.0)
	var reach := size.x * 0.5
	var layer := _layer(size)
	var cut := GradeBed.CutGround.new(PlanetData.new(), NSIDE, _ipix, _hill)
	cut._read = true
	cut._ctx = _chunk().ctx
	var worst := {}
	for looked: bool in [false, true]:
		worst[looked] = 0.0
		var beside := 0
		var zones := {"ground_at": cut.height, "ground_radius": RADIUS, "cut": cut} if looked else {}
		for rock in _laid(layer, true, zones):
			# Those on the road itself are NovaClearance's to refuse.
			if _from_road(rock.origin) < reach:
				continue
			beside += int(_from_road(rock.origin) < 60.0)
			for k in 8:
				var rim := Vector3(cos(TAU * k / 8.0), 0.0, sin(TAU * k / 8.0)) * reach * 0.9
				var air := _air(rock * rim)
				if not is_nan(air):
					worst[looked] = maxf(worst[looked], air)
		assert_gt(beside, 20, "boulders up the slope from the road")
	assert_gt(worst[false], 2.0, "half of some hung over the wall")
	assert_lt(worst[true], 1.2, "none does: tilted onto the wall, or left out")


func test_a_cutting_is_looked_for_only_where_the_ground_stands_over_a_line() -> void:
	var cut := GradeBed.CutGround.new(PlanetData.new(), NSIDE, _ipix, _hill)
	cut._read = true
	cut._ctx = _chunk().ctx
	var at := func(north_m: float) -> Vector3:
		return HEALPix.lonlat2vec(_middle.x, _middle.y + north_m / MPD)
	assert_true(cut.near(at.call(20.0), 5.0), "up the slope")
	assert_false(cut.near(at.call(-20.0), 5.0), "not down the slope: the road is over that ground")
	assert_false(cut.near(at.call(80.0), 5.0), "nor far from the road")
	assert_almost_eq(cut.height(at.call(80.0)), _hill(at.call(80.0)), 1e-6, "the relief as it is there")
	assert_lt(cut.height(at.call(10.0)), _hill(at.call(10.0)) - 1.0, "and cut beside the road")
	var bare := GradeBed.CutGround.new(PlanetData.new(), NSIDE, _ipix, _hill)
	assert_false(bare.near(at.call(20.0), 5.0), "a body without lines has no cutting")
	assert_eq(bare.height(at.call(10.0)), _hill(at.call(10.0)))


## A road crossing under a wide rock from corner to corner, between its middle and its rim's four cardinal points.
func test_a_wide_rock_does_not_lie_across_a_road() -> void:
	var clat := cos(deg_to_rad(_middle.y))
	var at := func(east_m: float, north_m: float) -> Vector2:
		return _middle + Vector2(east_m / (MPD * clat), north_m / MPD)
	var off := 15.0 / sqrt(2.0)
	var road := {"feature_id": FID, "road_type": "road", "width": 8.0, "_cum_lengths": PackedFloat64Array([0.0, 565.7]),
			"centerline": PackedVector2Array([at.call(off - 200.0, off + 200.0), at.call(off + 200.0, off - 200.0)])}
	var clear := NovaClearance.new()
	clear._radius = RADIUS
	clear._road_prep = BiomeRelief.prepare_roads([road])
	var here := HEALPix.lonlat2vec(_middle.x, _middle.y)
	assert_gt(clear.share_for(here, 0.0), 0.9, "15 m from the road's middle a pebble may lie")
	assert_eq(clear.share_for(here, 40.0), 0.0, "a rock reaching 40 m would cover the road")
	# A disc's share is its nearest point's.
	var mpd := MPD
	for reach: float in [0.5, 3.0, 12.0, 40.0]:
		for d: float in [16.0, 30.0, 50.0]:
			var from: Vector2 = at.call(off - (d / sqrt(2.0)), off - (d / sqrt(2.0)))
			var edge: Vector2 = at.call(off - ((d - reach) / sqrt(2.0)), off - ((d - reach) / sqrt(2.0)))
			var want := BiomeRelief.prepared_road_weight(edge, clear._road_prep, mpd) if reach < d else 0.0
			assert_almost_eq(BiomeRelief.prepared_road_weight(from, clear._road_prep, mpd, reach), want, 1e-3,
					"%.0f m from the road, reaching %.1f m" % [d, reach])


## A rock turned any way keeps its farthest corner off the road, not only half its longest side.
func test_a_rock_reaches_as_far_as_its_corners() -> void:
	assert_almost_eq(NovaScatter.span_of(AABB(Vector3(-20.0, 0.0, -20.0), Vector3(40.0, 9.0, 40.0))), 20.0 * sqrt(2.0), 1e-3)
	assert_almost_eq(NovaScatter.span_of(AABB(Vector3(-1.0, 0.0, -8.0), Vector3(4.0, 2.0, 10.0))), sqrt(73.0), 1e-3, "off its origin")
	assert_almost_eq(NovaScatter.span_of(AABB(Vector3(-3.0, 0.0, 0.0), Vector3(6.0, 50.0, 0.0))), 3.0, 1e-3, "not up")
