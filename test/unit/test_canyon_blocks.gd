extends GutTest
## The broken rock of a canyon's walls (CanyonBlocksNative): it covers the wall, the same blocks whatever the order of the
## triangles, the same drawn and met, none without a canyon.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_canyon_blocks.gd

const CanyonBlocks := preload("res://scenes/planet/canyon_blocks.gd")
const Lines := preload("res://scenes/planet/canyon/canyon_lines.gd")
const NSIDE := 8192
const RADIUS := 6356000.0
const HEAD := CanyonBlocks.HEAD
const STRIDE := CanyonBlocks.STRIDE
const DEEP_M := 600.0
const HALF_FLOOR_M := 300.0
const HALF_RIM_M := 700.0
## What every machine must find (test_the_same_blocks_on_every_machine): copied from its message when the blocks change.
const SAME_BLOCKS := "9ce755b2c322fa334ee4b90151df3827"
const SAME_FACES := "2ad3c61e133c755331b74afada774087"
## Where the wall is steep across: between the two, on the line's side.
const GRID := 100

var _centre := Vector3.ZERO
var _ipix := 0


## A wall DEEP_M high across the chunk under (0, 0): [its vertices, its triangles], from _centre.
func _wall() -> Array:
	_ipix = HEALPix.vec2pix_nest(NSIDE, HEALPix.lonlat2vec(0.0, 0.0045))
	var fxy := HEALPix.pix2face_xy(NSIDE, _ipix)
	_centre = PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(NSIDE, _ipix) * RADIUS)
	var verts := PackedVector3Array()
	for y in GRID + 1:
		for x in GRID + 1:
			var d := HEALPix._face_xy_to_vec(fxy.face, fxy.ix + float(x) / GRID, fxy.iy + float(y) / GRID, NSIDE)
			var off := absf(HEALPix.vec2lonlat(d).y) * PI / 180.0 * RADIUS
			var z := 3000.0 - DEEP_M * (1.0 - clampf(inverse_lerp(HALF_FLOOR_M, HALF_RIM_M, off), 0.0, 1.0))
			verts.append(d * (RADIUS + z) - _centre)
	var tris := PackedInt32Array()
	for y in GRID:
		for x in GRID:
			var i := y * (GRID + 1) + x
			tris.append_array([i, i + GRID + 1, i + 1, i + 1, i + GRID + 1, i + GRID + 2])
	return [verts, tris]


## One straight canyon along the equator, rims HALF_RIM_M away.
func _canyon() -> RefCounted:
	var line := PackedVector2Array([Vector2(-0.2, 0.0), Vector2(0.0, 0.0), Vector2(0.2, 0.0)])
	var rec := {"biome_index": 1, "profile": Lines.PROFILE, "polygon": line, "width_top": 2.0 * HALF_RIM_M,
			"width_bottom": 2.0 * HALF_FLOOR_M, "depth": DEEP_M}
	return Lines.build_set(Lines.lines_from_records([rec], RADIUS * PI / 180.0), RADIUS * PI / 180.0)


func _layout(n: RefCounted, verts: PackedVector3Array, tris: PackedInt32Array, canyon: RefCounted) -> PackedFloat32Array:
	return n.Layout(verts, tris, PackedByteArray(), _centre, RADIUS, NSIDE, _ipix, canyon)


func _all(pack: PackedFloat32Array) -> PackedInt32Array:
	@warning_ignore("integer_division")
	return PackedInt32Array(range((pack.size() - HEAD) / STRIDE))


## The blocks without the vertex each takes its colour from (another order names another corner).
func _shapes(pack: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in _all(pack):
		out.append_array(pack.slice(HEAD + STRIDE * i, HEAD + STRIDE * i + 13))
		out.append_array(pack.slice(HEAD + STRIDE * i + 14, HEAD + STRIDE * (i + 1)))
	return out


func test_the_blocks_cover_the_wall_and_stay_the_same() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	var ground := _wall()
	var canyon := _canyon()
	if canyon == null:
		fail_test("no canyon set")
		return
	var n: RefCounted = CanyonBlocks.native_script().new()
	var t0 := Time.get_ticks_usec()
	var pack := _layout(n, ground[0], ground[1], canyon)
	var count := _all(pack).size()
	gut.p("%d blocks, %.1f ms" % [count, (Time.get_ticks_usec() - t0) / 1000.0])
	assert_gt(count, 60, "the wall breaks into blocks")

	# Its triangles the other way round and turned, then three corners each, as the collision has them.
	var tris: PackedInt32Array = ground[1]
	var other := PackedInt32Array()
	var faces := PackedVector3Array()
	for t in range(tris.size() - 3, -1, -3):
		other.append_array([tris[t + 1], tris[t + 2], tris[t]])
	for i in other:
		faces.append(ground[0][i])
	assert_eq(_shapes(_layout(n, ground[0], other, canyon)), _shapes(pack), "the order of the triangles changes nothing")
	assert_eq(_shapes(_layout(n, faces, PackedInt32Array(range(faces.size())), canyon)), _shapes(pack), "nor do corners of their own")

	# From the wall's middle outwards, a block stands within reach nearly everywhere.
	var up := _centre.normalized()
	var solid := PackedVector3Array(n.Faces(pack, _all(pack), true))
	assert_eq(solid.size() % 3, 0)
	var low := INF
	var high := -INF
	for v in solid:
		var z := (_centre + v).length() - RADIUS
		low = minf(low, z)
		high = maxf(high, z)
	assert_lt(low, 3000.0 - DEEP_M + 30.0, "down to the wall's foot")
	assert_between(high, 2990.0, 3010.0, "up to its rim, not over it")
	var area := 0.0
	for i in _all(pack):
		var k := HEAD + STRIDE * i
		area += 4.0 * pack[k + 4] * pack[k + 5]
	var wall_m2 := 0.0
	for t in range(0, faces.size(), 3):
		var c := (faces[t + 1] - faces[t]).cross(faces[t + 2] - faces[t])
		if absf(c.normalized().dot(up)) < 0.77:
			wall_m2 += 0.5 * c.length() * sqrt(1.0 - pow(c.normalized().dot(up), 2.0))
	assert_gt(area, 0.9 * wall_m2, "their faces make the whole wall")
	# Seen from outside, the faces of a pack asked clockwise turn clockwise: any two that share an edge run along it opposite
	# ways, and what they enclose is under them.
	var twice := 0
	for i in range(0, count, 7):
		var one := PackedVector3Array(n.Faces(pack, PackedInt32Array([i]), true))
		var k := HEAD + STRIDE * i
		var mid := Vector3(pack[k], pack[k + 1], pack[k + 2])
		var edges := {}
		var within := 0.0
		for t in range(0, one.size(), 3):
			within -= (one[t] - mid).dot((one[t + 1] - mid).cross(one[t + 2] - mid)) / 6.0
			for e in 3:
				var edge := [one[t + e], one[t + (e + 1) % 3]]
				twice += 1 if edges.has(edge) else 0
				edges[edge] = true
		assert_gt(within, 0.4 * 8.0 * pack[k + 3] * pack[k + 4] * pack[k + 5], "block %d encloses its rock" % i)
	assert_eq(twice, 0, "all the same way")


## The players' machines and the server's draw and meet the same blocks to the last bit, under Windows and under Linux. The wall
## is given on a grid of 1/64 m: the sines that place its vertices here are the system's own.
func test_the_same_blocks_on_every_machine() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	var ground := _wall()
	var verts: PackedVector3Array = ground[0]
	for i in verts.size():
		verts[i] = verts[i].snapped(Vector3.ONE / 64.0)
	var n: RefCounted = CanyonBlocks.native_script().new()
	var pack := _layout(n, verts, ground[1], _canyon())
	assert_eq(pack.to_byte_array().hex_encode().md5_text(), SAME_BLOCKS, "the blocks")
	var faces := PackedVector3Array(n.Faces(pack, _all(pack), true))
	assert_eq(faces.to_byte_array().hex_encode().md5_text(), SAME_FACES, "their faces in the collision")


func test_a_mesh_at_each_detail() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	var ground := _wall()
	var n: RefCounted = CanyonBlocks.native_script().new()
	var pack := _layout(n, ground[0], ground[1], _canyon())
	var colours := PackedColorArray()
	colours.resize((ground[0] as PackedVector3Array).size())
	colours.fill(Color(0.4, 0.6, 0.5))
	var look: PackedByteArray = n.Look(pack, colours, PackedByteArray())
	var before := INF
	for detail in 3:
		var mesh: ArrayMesh = CanyonBlocks._build([pack, look, _all(pack), detail])
		assert_not_null(mesh)
		var a := mesh.surface_get_arrays(0)
		var size := (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
		assert_lt(float(size), before, "lighter at detail %d" % detail)
		before = size
		assert_almost_eq((a[Mesh.ARRAY_COLOR] as PackedColorArray)[0].g, 0.6, 0.01, "the ground's colour")
		assert_almost_eq((a[Mesh.ARRAY_COLOR] as PackedColorArray)[0].a, 0.51, 0.01, "a canyon's rock")
		var custom: PackedFloat32Array = a[Mesh.ARRAY_CUSTOM0]
		assert_between(custom[3], 20000.0, 20001.0, "a block's number")


## What the scatter reads of the cells cut finer (NovaScatter.Ground.fine) is the triangles themselves.
func test_the_scatter_stands_on_the_cut_wall() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	const RES := 3
	const M := 4
	var centre := Vector3(0.0, 1000.0, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 24
	var skip := PackedByteArray([0, 1, 0, 0, 0, 1, 1, 0, 0])
	var verts := PackedVector3Array()
	var tris := PackedInt32Array()
	tris.resize(6 * skip.size())  # the grid's own, not read
	var turned := {}
	for q in skip.size():
		if skip[q] == 0:
			continue
		var first := verts.size()
		for i in (M + 1) * (M + 1):
			verts.append(Vector3(0.0, rng.randf_range(-50.0, 50.0), 0.0))
		for b in M:
			for a in M:
				var v := first + b * (M + 1) + a
				turned[[q, b, a]] = rng.randf() < 0.5
				if turned[[q, b, a]]:
					tris.append_array([v, v + M + 1, v + M + 2, v, v + M + 2, v + 1])
				else:
					tris.append_array([v, v + 1, v + M + 1, v + 1, v + M + 2, v + M + 1])
	var none := PackedVector3Array()
	var fine: Array = CanyonBlocks.native_script().new().Ground(verts, tris, skip, centre, 900.0, [], none)
	assert_eq(fine.size(), 5)
	var ground := NovaScatter.Ground.new(RES, PackedVector3Array(), PackedInt32Array(), centre, fine)
	assert_true(ground.fine_at(0, 0, 0.5, 0.5).is_empty(), "a cell left whole")
	var worst := 0.0
	var first := 0
	for q in skip.size():
		if skip[q] == 0:
			continue
		for b in M:
			for a in M:
				var v := first + b * (M + 1) + a
				var ends := [v, v + M + 2] if turned[[q, b, a]] else [v + 1, v + M + 1]
				@warning_ignore("integer_division")
				var at := ground.fine_at(q % RES, q / RES, (a + 0.5) / M, (b + 0.5) / M)
				worst = maxf(worst, absf(at[0] - 1000.0 - 0.5 * (verts[ends[0]].y + verts[ends[1]].y)))
				@warning_ignore("integer_division")
				at = ground.fine_at(q % RES, q / RES, (a + 0.001) / M, (b + 0.001) / M)
				worst = maxf(worst, absf(at[0] - 1000.0 - verts[v].y) - 0.21)
		first += (M + 1) * (M + 1)
	assert_lt(worst, 0.001)
	tris.resize(tris.size() - 3)
	assert_true((CanyonBlocks.native_script().new().Ground(verts, tris, skip, centre, 900.0, [], none) as Array).is_empty(),
			"a tunnel's mouth")


## The cells a road's cutting refined first (GradeRefine.build's "fine") stay as it gave them, or left out, on a canyon's chunk:
## the server asks for the canyon's on every chunk, the client on those of a canyon alone.
func test_a_roads_cells_stay_as_the_road_left_them() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	var centre := Vector3(0.0, 1000.0, 0.0)
	var skip := PackedByteArray([1, 1, 1, 0])
	var verts := PackedVector3Array()
	var tris := PackedInt32Array()
	tris.resize(6 * skip.size())
	for q in 3:
		for b in 2:
			for a in 2:
				var v := verts.size()
				for k in 4:
					verts.append(Vector3(0.0, 10.0 * q + k, 0.0))
				tris.append_array([v, v + 1, v + 2, v + 1, v + 3, v + 2])
	var road := PackedFloat32Array()
	road.resize(9)
	road.fill(42.0)
	var across := PackedByteArray()
	across.resize(9)
	var levels := PackedByteArray([1, GradeRefine.FINE_LEFT_OUT, 0, 0])
	var fine: Array = CanyonBlocks.native_script().new().Ground(verts, tris, skip, centre, 900.0,
			[levels, PackedInt32Array([0, 0, 0, 0]), road, across, 900.0], PackedVector3Array())
	var ground := NovaScatter.Ground.new(2, PackedVector3Array(), PackedInt32Array(), centre, fine)
	assert_eq(ground.fine_at(0, 0, 0.3, 0.3)[0], 942.0, "the road's own")
	assert_true(ground.fine_at(1, 0, 0.3, 0.3).is_empty(), "left to the grid")
	assert_almost_eq(ground.fine_at(0, 1, 0.0, 0.0)[0], 1020.0, 1e-3, "the canyon's, read at its own triangles")
	assert_true(ground.fine_at(1, 1, 0.3, 0.3).is_empty(), "not cut finer")


## On the cells left whole too, each on its two triangles, whichever way they part.
func test_the_scatter_stands_on_the_whole_cells() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	const RES := 3
	var centre := Vector3(0.0, 1000.0, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 25
	var grid := PackedVector3Array()
	for i in (RES + 1) * (RES + 1):
		@warning_ignore("integer_division")
		grid.append(Vector3(0.001 * (i % (RES + 1)), rng.randf_range(-50.0, 50.0), 0.001 * (i / (RES + 1))))
	var tris := PackedInt32Array()
	var turned: Array[bool] = []
	for q in RES * RES:
		@warning_ignore("integer_division")
		var i := q / RES * (RES + 1) + q % RES
		turned.append(rng.randf() < 0.5)
		if turned[q]:
			tris.append_array([i + 1, i, i + RES + 2, i + RES + 2, i, i + RES + 1])
		else:
			tris.append_array([i, i + RES + 1, i + 1, i + 1, i + RES + 1, i + RES + 2])
	var fine: Array = CanyonBlocks.native_script().new().Ground(grid, tris, PackedByteArray(), centre, 900.0, [], grid)
	var ground := NovaScatter.Ground.new(RES, grid, PackedInt32Array(), centre, fine)
	var worst := 0.0
	for q in RES * RES:
		@warning_ignore("integer_division")
		var yi := q / RES
		var i := yi * (RES + 1) + q % RES
		for k in 60:
			var u := rng.randf()
			var v := rng.randf()
			var a := grid[i].y
			var b := grid[i + 1].y
			var c := grid[i + RES + 1].y
			var d := grid[i + RES + 2].y
			var h := a + u * (b - a) + v * (c - a) if u + v < 1.0 else d + (1.0 - u) * (c - d) + (1.0 - v) * (b - d)
			if turned[q]:
				h = a + u * (b - a) + v * (d - b) if u > v else a + v * (c - a) + u * (d - c)
			worst = maxf(worst, absf(ground.fine_at(q % RES, yi, u, v)[0] - 1000.0 - h))
			worst = maxf(worst, absf(ground.fine_at(q % RES, yi, u, v)[3] - 1000.0 - minf(minf(a, b), minf(c, d))))
	assert_lt(worst, 0.001)


## A step 25 m high in the slope, [param long] cells of 8 m from end to end, in the middle of the chunk.
func _step(long: int) -> PackedVector3Array:
	var verts: PackedVector3Array = _wall()[0]
	@warning_ignore("integer_division")
	var mid := GRID / 2
	for i in verts.size():
		@warning_ignore("integer_division")
		var on: bool = absi(i % (GRID + 1) - mid) * 2 <= long and absi(i / (GRID + 1) - mid) <= 1
		verts[i] = (_centre + verts[i]).normalized() * (RADIUS + (2725.0 if on else 2700.0)) - _centre
	return verts


func test_a_wall_too_small_stays_whole() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	var tris: PackedInt32Array = _wall()[1]
	var n: RefCounted = CanyonBlocks.native_script().new()
	assert_true(_layout(n, _step(2), tris, _canyon()).is_empty(), "two blocks alone on a slope are crates")
	assert_gt(_all(_layout(n, _step(60), tris, _canyon())).size(), 10, "a long step breaks like a wall")


func test_no_canyon_no_block() -> void:
	if CanyonBlocks.native_script() == null:
		pending("no C# assembly")
		return
	var ground := _wall()
	var n: RefCounted = CanyonBlocks.native_script().new()
	assert_true(_layout(n, ground[0], ground[1], null).is_empty())
	assert_true(CanyonBlocks.collision_faces(PlanetData.new(), NSIDE, _ipix, ground[0], PackedByteArray(), _centre).is_empty())
