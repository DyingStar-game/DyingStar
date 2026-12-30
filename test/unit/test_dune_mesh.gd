extends GutTest
## DuneMesh (native/DuneMeshNative.cs): the dunes of a chunk cut finer than its grid — the ground drawn follows the dune
## field, the server's collision is the same triangles, two chunks meet, and the scattered objects stand on it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_dune_mesh.gd

const DuneMesh := preload("res://scenes/planet/dune_mesh.gd")
const RADIUS := 6340000.0
const SAND := "aride_desert-corundum_sand_desert"
const TILE_RES := 16
const EXPORT_NSIDE := 1024
const NSIDE := 8192
const RES := 32
const FLAT_M := 100.0
## What every machine must find (test_the_same_cut_on_every_machine): copied from its message when the dunes change.
const SAME_FACES := "de05ab56bfc403864b2e4d25fdca91d8"
const SAME_GROUND := "106a0d082529661616459013bd6ac01f"

var _ipix := -1


func before_all() -> void:
	_ipix = 4 * EXPORT_NSIDE * EXPORT_NSIDE + HEALPix.xy2nest(300, 517)


func after_all() -> void:
	DuneMesh.enabled = true


func _planet() -> PlanetData:
	var pd := PlanetData.new()
	pd.planet_name = "dunes"
	pd.radius = RADIUS
	pd.max_height = 500.0
	pd.height_offset = 0.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_resolution = RES
	pd.max_quadtree_depth = 13
	pd.export_nside = EXPORT_NSIDE
	pd.export_nside_min = 1
	pd.chunk_is_pyramid = true
	pd.chunk_heightmaps_dir = ""
	var img := Image.create_empty(TILE_RES, TILE_RES, false, Image.FORMAT_RF)
	img.fill(Color(FLAT_M / 500.0, 0.0, 0.0))
	var zones := {}
	var tiles: Array = [_ipix]
	tiles.append_array(HEALPix.get_neighbors_nest(EXPORT_NSIDE, _ipix).values())
	for t: Variant in tiles:
		if int(t) >= 0:
			pd.store_chunk_image("hp_n%d_p%d" % [EXPORT_NSIDE, int(t)], img, [])
			zones[int(t)] = [{"biome_type": SAND, "coverage": "full"}]
	pd.set_dune_overrides(zones)
	pd.nova_relief = NovaBody.new()  # the collision keeps its grid for the scattered rocks
	return pd


func _field(d: Vector3) -> float:
	return DuneRelief.field_at(d, RADIUS, 24.0)


## The finest chunk of the export tile where the dunes rise and fall most.
func _chunk_of_dunes() -> int:
	var best := -1
	var span := 0.0
	for k in 64:
		var lo := INF
		var hi := -INF
		for row: PackedVector3Array in HEALPix.get_pixel_grid(NSIDE, _ipix * 64 + k, 8):
			for d in row:
				var h := _field(d)
				lo = minf(lo, h)
				hi = maxf(hi, h)
		if hi - lo > span:
			span = hi - lo
			best = _ipix * 64 + k
	return best


## The drawn ground of a chunk without its skirts (the vertices CUSTOM0 lowers): its triangles, planet frame.
func _drawn(mesh: ArrayMesh, centre: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	for s in mesh.get_surface_count():
		var a := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var c0: PackedFloat32Array = a[Mesh.ARRAY_CUSTOM0]
		@warning_ignore("integer_division")
		var w := c0.size() / v.size()
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		for t in range(0, idx.size(), 3):
			var skirt := false
			for k in 3:
				var i := idx[t + k]
				skirt = skirt or Vector3(c0[i * w], c0[i * w + 1], c0[i * w + 2]).length_squared() > 1e-6
			if not skirt:
				for k in 3:
					out.append(v[idx[t + k]] + centre)
	return out


## Both builders place their vertices around the chunk's centre to the float32.
func _centre(ipix: int) -> Vector3:
	return PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(NSIDE, ipix) * RADIUS)


## A triangle's key: its corners to the centimetre, whatever their order.
func _key(a: Vector3, b: Vector3, c: Vector3, origin: Vector3) -> String:
	var k: Array[String] = []
	for p: Vector3 in [a, b, c]:
		k.append(str(Vector3i(((p - origin) * 50.0).round())))
	k.sort()
	return "|".join(k)


func test_the_drawn_ground_follows_the_dunes() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	var centre := _centre(ipix)
	DuneMesh.enabled = false
	var plain := _drawn(PlanetChunk.generate_mesh_healpix(pd, NSIDE, ipix, RES, centre), centre)
	DuneMesh.enabled = true
	var fine := _drawn(PlanetChunk.generate_mesh_healpix(pd, NSIDE, ipix, RES, centre), centre)
	assert_eq(plain.size(), RES * RES * 6, "the grid alone")
	assert_gt(fine.size(), plain.size() * 2, "cut finer")
	assert_lt(fine.size(), RES * RES * 6 * 64, "not everywhere")
	var worst := [0.0, 0.0]
	var mean := [0.0, 0.0]
	for k in 2:
		var tris: PackedVector3Array = [plain, fine][k]
		for t in range(0, tris.size(), 3):
			var p := (tris[t] + tris[t + 1] + tris[t + 2]) / 3.0
			var off := absf(p.length() - RADIUS - FLAT_M - _field(p.normalized()))
			worst[k] = maxf(worst[k], off)
			mean[k] += off * 3.0 / tris.size()
	gut.p("off the dunes: grid %.2f m at most (mean %.3f), cut %.2f m (mean %.3f), %d -> %d triangles" % [
			worst[0], mean[0], worst[1], mean[1], plain.size() / 3.0, fine.size() / 3.0])
	assert_lt(worst[1], 0.7, "within a step of the tolerance")
	assert_lt(worst[1], worst[0] * 0.5)


func test_the_collision_is_the_drawn_ground() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	var centre := _centre(ipix)
	var drawn := _drawn(PlanetChunk.generate_mesh_healpix(pd, NSIDE, ipix, RES, centre), centre)
	var shape := PlanetChunk.generate_collision_shape_healpix(pd, NSIDE, ipix, RES)
	var walked := shape.get_faces()
	assert_eq(walked.size(), drawn.size(), "as many triangles")
	var here := {}
	for t in range(0, drawn.size(), 3):
		here[_key(drawn[t] - centre, drawn[t + 1] - centre, drawn[t + 2] - centre, Vector3.ZERO)] = true
	var alone := 0
	for t in range(0, walked.size(), 3):
		if not here.has(_key(walked[t], walked[t + 1], walked[t + 2], Vector3.ZERO)):
			alone += 1
	# A corner on the edge of a centimetre may round the other way.
	assert_lt(alone, walked.size() / 3.0 * 0.03, "the same triangles")


## The server runs on Linux, the players on Windows: bit for bit the same triangles, and the same ground for the rocks.
func test_the_same_cut_on_every_machine() -> void:
	var shape := PlanetChunk.generate_collision_shape_healpix(_planet(), NSIDE, _chunk_of_dunes(), RES)
	assert_eq(shape.get_faces().to_byte_array().hex_encode().md5_text(), SAME_FACES, "the solid ground")
	var fine: Array = shape.get_meta("nova_fine")
	assert_eq((fine[2] as PackedFloat32Array).to_byte_array().hex_encode().md5_text(), SAME_GROUND, "what the rocks stand on")


## An edge drawn once lies on the chunk's border, or along a longer edge of the cell beside it: no hole in between.
func test_no_hole_inside_a_chunk() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	var centre := _centre(ipix)
	var tris := _drawn(PlanetChunk.generate_mesh_healpix(pd, NSIDE, ipix, RES, centre), centre)
	var count := {}
	for t in range(0, tris.size(), 3):
		for k in 3:
			var a := tris[t + k] - centre
			var b := tris[t + (k + 1) % 3] - centre
			var ka := str(Vector3i((a * 100.0).round()))
			var kb := str(Vector3i((b * 100.0).round()))
			var key := ka + "|" + kb if ka < kb else kb + "|" + ka
			if count.has(key):
				count[key][0] += 1
			else:
				count[key] = [1, a, b]
	var once: Array = count.values().filter(func(e: Array) -> bool: return e[0] == 1)
	var rows := HEALPix.get_pixel_grid(NSIDE, ipix, RES)
	var border := PackedVector3Array()
	for i in RES + 1:
		border.append_array([rows[0][i], rows[RES][i], rows[i][0], rows[i][RES]])
	var open := 0
	for e: Array in once:
		var mid: Vector3 = (e[1] + e[2]) * 0.5
		var up := (mid + centre).normalized()
		var near := INF
		for i in range(0, border.size() - 4):
			var p := border[i]
			var q := border[i + 4]
			near = minf(near, Geometry3D.get_closest_point_to_segment(up * RADIUS, p * RADIUS, q * RADIUS).distance_to(up * RADIUS))
		if near < 0.1:
			continue
		var beside := false
		for o: Array in once:
			if o != e and Geometry3D.get_closest_point_to_segment(mid, o[1], o[2]).distance_to(mid) < 0.02:
				beside = true
				break
		if not beside:
			open += 1
	gut.p("%d edges drawn once" % once.size())
	assert_eq(open, 0)


## Every point of one side is on the other's line: a point past the edge's own cut (its cell is cut finer) lies on it.
func test_two_chunks_meet_on_the_same_line() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	var other := int(HEALPix.get_neighbors_nest(NSIDE, ipix)["E"])
	var centre := _centre(ipix)
	var sides: Array[Dictionary] = [{}, {}]
	var edge := PackedVector3Array()
	var rows := HEALPix.get_pixel_grid(NSIDE, ipix, RES)
	for yi in RES + 1:
		edge.append(rows[yi][RES])
	for k in 2:
		var c: int = [ipix, other][k]
		for p in _drawn(PlanetChunk.generate_mesh_healpix(pd, NSIDE, c, RES, _centre(c)), _centre(c)):
			var up := p.normalized() * RADIUS
			for i in RES:
				if Geometry3D.get_closest_point_to_segment(up, edge[i] * RADIUS, edge[i + 1] * RADIUS).distance_to(up) < 0.05:
					sides[k][Vector3i(((p - centre) * 20.0).round())] = p
					break
	assert_gt(sides[0].size(), RES + 1, "the edge is cut")
	var line: Array = sides[1].values()
	var start := edge[0] * RADIUS
	line.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.distance_to(start) < b.distance_to(start))
	var alone := 0
	for p: Vector3 in sides[0].values():
		var near := INF
		for i in range(1, line.size()):
			near = minf(near, Geometry3D.get_closest_point_to_segment(p, line[i - 1], line[i]).distance_to(p))
		alone += int(near > 0.02)
	assert_eq(alone, 0, "each point of one side is on the other")


func test_the_scatter_stands_on_the_cut_ground() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	var centre := _centre(ipix)
	var shape := PlanetChunk.generate_collision_shape_healpix(pd, NSIDE, ipix, RES)
	assert_true(shape.has_meta("nova_fine"))
	var grid: PackedVector3Array = shape.get_meta("nova_grid")
	var vid := PackedInt32Array()
	vid.resize(grid.size())
	var ground := NovaScatter.Ground.new(RES, grid, vid, centre, shape.get_meta("nova_fine"))
	var rows := HEALPix.get_pixel_grid(NSIDE, ipix, RES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var worst := 0.0
	var tried := 0
	for i in 3000:
		var xi := rng.randi_range(0, RES - 1)
		var yi := rng.randi_range(0, RES - 1)
		var tx := rng.randf()
		var ty := rng.randf()
		var at := ground.fine_at(xi, yi, tx, ty)
		if at.is_empty():
			continue
		var d := (rows[yi][xi].lerp(rows[yi][xi + 1], tx) as Vector3).lerp(rows[yi + 1][xi].lerp(rows[yi + 1][xi + 1], tx), ty)
		worst = maxf(worst, absf(at[0] - RADIUS - FLAT_M - _field(d.normalized())))
		tried += 1
	gut.p("%d objects, %.2f m off the dunes at most" % [tried, worst])
	assert_gt(tried, 300)
	assert_lt(worst, 0.8)


## A road's cutting through the dunes (GradeRefine.build's "fine"): its cells stay as it gave them, or left to the grid.
func test_the_cells_a_road_cut_first_stay_its_own() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	var alone: Array = PlanetChunk.generate_collision_shape_healpix(pd, NSIDE, ipix, RES).get_meta("nova_fine")
	var cut: PackedByteArray = alone[0]
	var on_dune := cut.find(1)
	var left := cut.rfind(1)
	var on_flat := cut.find(0)
	assert_true(on_dune >= 0 and left > on_dune and on_flat >= 0, "cells of each kind")
	var levels := PackedByteArray()
	levels.resize(RES * RES)
	var starts := PackedInt32Array()
	starts.resize(RES * RES)
	var heights := PackedFloat32Array()
	var turned := PackedByteArray()
	for q: int in [on_dune, on_flat]:
		levels[q] = 1
		starts[q] = heights.size()
		for i in 9:
			heights.append(7.0 + q)
			turned.append(0)
	levels[left] = GradeRefine.FINE_LEFT_OUT
	var fake := DuneMeshStub.new(alone)
	var ground := _over(DuneMesh.ground_of(fake, RADIUS, [levels, starts, heights, turned, RADIUS]))
	var dunes := _over(alone)
	for q in RES * RES:
		var at := ground.fine_at(q % RES, q / RES, 0.3, 0.6)
		if q == left:
			assert_true(at.is_empty(), "the grid answers for it")
		elif q == on_dune or q == on_flat:
			assert_almost_eq(at[0] as float, RADIUS + 7.0 + q, 1e-3, "the road's")
		elif at != dunes.fine_at(q % RES, q / RES, 0.3, 0.6):
			fail_test("cell %d is no longer the dunes'" % q)
			return


## What DuneMesh.ground_of asks DuneMeshNative, from a chunk's own cells.
class DuneMeshStub extends RefCounted:
	var _fine: Array

	func _init(fine: Array) -> void:
		_fine = fine

	func Quads() -> PackedByteArray:  # gdlint:ignore = function-name
		var out := PackedByteArray()
		for level: int in _fine[0]:
			out.append(int(level > 0))
		return out

	func Ground() -> Array:  # gdlint:ignore = function-name
		return _fine.slice(0, 4)


func _over(fine: Array) -> NovaScatter.Ground:
	return NovaScatter.Ground.new(RES, PackedVector3Array(), PackedInt32Array(), Vector3.ZERO, fine)


## Not a limit, a number to read.
func test_prints_the_cost_of_a_chunk() -> void:
	var pd := _planet()
	var ipix := _chunk_of_dunes()
	for on: bool in [false, true, false, true]:
		DuneMesh.enabled = on
		var t0 := Time.get_ticks_usec()
		PlanetChunk.generate_mesh_healpix(pd, NSIDE, ipix, RES, _centre(ipix))
		var t1 := Time.get_ticks_usec()
		PlanetChunk.generate_collision_shape_healpix(pd, NSIDE, ipix, RES)
		gut.p("dunes %s: mesh %.0f ms, collision %.0f ms" % ["cut" if on else "grid", (t1 - t0) / 1000.0,
				(Time.get_ticks_usec() - t1) / 1000.0])
	pass_test("measured")
