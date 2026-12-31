extends GutTest
## The great blocks of a corundum plateau (PlateauBlocksNative): on the plateau, off its canals, one against the next.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_plateau_blocks.gd

const PlateauBlocks := preload("res://scenes/planet/plateau_blocks.gd")
const ChunkWork := preload("res://scenes/planet/chunk_work.gd")
const NSIDE := 8192
const RES := 32

var _data: PlanetData
var _ground: Array = []


func before_each() -> void:
	_data = PlanetData.new()
	_data.corundum_default_biome = true
	_data.radius = 6356000.0
	_data.crack_spacing_m = 4000.0
	_data.crack_width_m = 250.0
	_data.crack_depth_m = 180.0
	_data.crack_noise_seed = 3
	_data.crack_meander_amp_m = 80.0
	_data.crack_meander_wavelength_m = 500.0
	_data.crack_rim_amp_m = 20.0


## [native, found, centre] of a flat chunk 4 000 m up at [param dir], its blocks at [param stand] of their height.
func _lay(dir: Vector3, free_value := 1, stand := 1.0) -> Array:
	var ipix := HEALPix.vec2pix_nest(NSIDE, dir)
	var fxy := HEALPix.pix2face_xy(NSIDE, ipix)
	var centre := PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(NSIDE, ipix) * _data.radius)
	var grid := PackedVector3Array()
	var free := PackedByteArray()
	var colours := PackedColorArray()
	for y in RES + 1:
		for x in RES + 1:
			var d := HEALPix._face_xy_to_vec(fxy.face, fxy.ix + float(x) / RES, fxy.iy + float(y) / RES, NSIDE)
			var e := _edge(d)
			grid.append(d * (_data.radius + (4000.0 if e >= 125.0 else 3820.0)) - centre)
			free.append(free_value)
			colours.append(Color(0.8, 0.5, 0.3))
	_ground = [centre, grid, free, colours]
	var n: RefCounted = PlateauBlocks.native_script().new()
	if stand < 1.0:
		var heights := PackedFloat32Array()
		heights.resize(grid.size())
		heights.fill(stand)
		n.StandsBy(heights)
	var t0 := Time.get_ticks_usec()
	var found: PackedFloat32Array = n.Layout(centre, grid, free, colours, RES, fxy.face, fxy.ix, fxy.iy, NSIDE, _data.radius,
			_data.crack_noise().native, _data.crack_spacing_m, _data.crack_width_m, 24.8, 128)
	gut.p("%d blocks, %.1f ms" % [found.size() / 4, (Time.get_ticks_usec() - t0) / 1000.0])
	return [n, found, centre]


func _edge(d: Vector3) -> float:
	return ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(d, _data.radius, 4000.0, 250.0, 24.8, _data.crack_noise())


func test_the_blocks_stand_on_the_plateau_and_off_the_canals() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	var total := 0
	for lonlat: Vector2 in [Vector2(-43.0304, 21.2578), Vector2(-172.748, 5.5328), Vector2(12.59, -18.22), Vector2(-32.94, -50.62)]:
		var a := _lay(HEALPix.lonlat2vec(lonlat.x, lonlat.y))
		var found: PackedFloat32Array = a[1]
		@warning_ignore("integer_division")
		var count := found.size() / 4
		total += count
		var of := PackedInt32Array()
		for i in count:
			of.append(i)
		if count == 0:
			continue
		var t0 := Time.get_ticks_usec()
		var mesh: Array = a[0].Mesh(of, 2, true)
		var verts: PackedVector3Array = mesh[0]
		gut.p("  mesh %d vertices, %.1f ms" % [verts.size(), (Time.get_ticks_usec() - t0) / 1000.0])
		var worst := INF
		var low := INF
		var high := -INF
		for v in verts:
			var p := (a[2] as Vector3) + v
			worst = minf(worst, _edge(p.normalized()))
			low = minf(low, p.length() - _data.radius)
			high = maxf(high, p.length() - _data.radius)
		assert_gt(worst, 125.0 - 9.0, "over a canal, no further than the relief of its own wall")
		assert_gt(low, 3990.0, "their foot is in the plateau's ground")
		assert_between(high, 4015.0, 4075.0, "a few tens of metres high")
	assert_gt(total, 25, "the plateau is covered with them")


func test_one_block_stands_against_the_next_and_nobody_falls_between() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	var tried := 0
	var holes := 0
	var fissures := 0
	for lonlat: Vector2 in [Vector2(-43.0304, 21.2578), Vector2(-172.748, 5.5328), Vector2(12.59, -18.22), Vector2(-32.94, -50.62)]:
		var a := _lay(HEALPix.lonlat2vec(lonlat.x, lonlat.y))
		var centre: Vector3 = a[2]
		@warning_ignore("integer_division")
		var of := PackedInt32Array(range((a[1] as PackedFloat32Array).size() / 4))
		if of.is_empty():
			continue
		var mesh: Array = a[0].Mesh(of, PlateauBlocks.COLLISION_LEVEL, false)
		var faces := PackedVector3Array()
		for i: int in mesh[2]:
			faces.append(mesh[0][i])
		var solid := TriangleMesh.new()
		solid.create_from_faces(faces)
		var up := centre.normalized()
		var side := up.cross(Vector3.UP).normalized()
		var ahead := up.cross(side)
		# The middle of the chunk only: further out the ground is a neighbour's blocks.
		for x in range(-200, 201, 2):
			for y in range(-200, 201, 10):
				var from := centre + side * float(x) + ahead * float(y)
				if _edge(from.normalized()) < 135.0:
					continue
				tried += 1
				fissures += int(a[0].PassageAt(from.normalized() * _data.radius) > 0.0)
				var hit := solid.intersect_ray(from - centre + up * 4200.0, -up)
				holes += int(hit.is_empty() or (hit.position as Vector3).dot(up) < 4008.0)
	gut.p("%d points, %d holes, %d on a fissure" % [tried, holes, fissures])
	assert_gt(tried, 5000)
	assert_lt(float(fissures) / tried, 0.03, "a fissure between two blocks, not a passage")
	assert_eq(holes, 0, "no hole to fall in")


func test_the_strip_a_canal_leaves_of_a_cell_has_its_block() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	# Beside a canal, a piece some 90 m by 14 m of a cell whose middle is on the other side.
	var here := HEALPix.lonlat2vec(-172.7455, 5.5332)
	var north := (Vector3.UP - here * here.y).normalized()
	var ahead := north * cos(deg_to_rad(264.0)) + north.cross(here) * sin(deg_to_rad(264.0))
	var strip := (here + (ahead * 700.0 - ahead.cross(here).normalized() * 320.0) / _data.radius).normalized()
	assert_gt(_edge(strip), 128.0, "on the plateau")
	var a := _lay(strip)
	@warning_ignore("integer_division")
	var all := PackedInt32Array(range((a[1] as PackedFloat32Array).size() / 4))
	var mesh: Array = a[0].Mesh(all, PlateauBlocks.COLLISION_LEVEL, false)
	var faces := PackedVector3Array()
	for i: int in mesh[2]:
		faces.append(mesh[0][i])
	var solid := TriangleMesh.new()
	solid.create_from_faces(faces)
	var hit := solid.intersect_ray(strip * (_data.radius + 4200.0) - a[2], -strip)
	assert_false(hit.is_empty(), "a block stands there")


func test_the_blocks_kept_with_the_chunk_are_the_ones_found() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	var a := _lay(HEALPix.lonlat2vec(-43.0304, 21.2578))
	var again: RefCounted = PlateauBlocks.native_script().new()
	var g: Array = _ground
	var t0 := Time.get_ticks_usec()
	var found: PackedFloat32Array = again.Unpack(a[0].Pack(), g[0], g[1], g[2], g[3], RES, _data.radius, _data.crack_noise().native,
			_data.crack_spacing_m, _data.crack_width_m, 24.8)
	gut.p("  read back in %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	assert_eq(found.size(), (a[1] as PackedFloat32Array).size())
	@warning_ignore("integer_division")
	var of := PackedInt32Array(range(found.size() / 4))
	var was: PackedVector3Array = a[0].Mesh(of, 2, true)[0]
	var now: PackedVector3Array = again.Mesh(of, 2, true)[0]
	assert_eq(now.size(), was.size())
	var worst := 0.0
	for i in mini(now.size(), was.size()):
		worst = maxf(worst, now[i].distance_to(was[i]))
	assert_lt(worst, 0.05, "the same block to a few centimetres")


func test_a_block_rises_from_the_ground_it_lies_on() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	var a := _lay(HEALPix.lonlat2vec(-43.0304, 21.2578))
	var mesh: Array = a[0].Mesh(PackedInt32Array([0]), 2, true)
	var down: PackedByteArray = mesh[6]
	var top := -INF
	var stands := -INF
	for i in (mesh[0] as PackedVector3Array).size():
		var v: Vector3 = mesh[0][i]
		var way := Vector3(down.decode_half(8 * i), down.decode_half(8 * i + 2), down.decode_half(8 * i + 4))
		stands = maxf(stands, ((a[2] as Vector3) + v).length() - _data.radius)
		top = maxf(top, ((a[2] as Vector3) + v + way).length() - _data.radius)
	assert_gt(stands, 4015.0)
	assert_lt(top, 4002.0, "flat on the ground")


func test_the_blocks_of_a_chunk_that_goes_sink_before_they_are_freed() -> void:
	var home := Node3D.new()
	add_child_autofree(home)
	var chunk := MeshInstance3D.new()
	chunk.position = Vector3(100.0, 20.0, -30.0)
	home.add_child(chunk)
	var blocks := PlateauBlocks.new()
	blocks.name = "PlateauBlocks"
	chunk.add_child(blocks)
	var mesh := MeshInstance3D.new()
	blocks.add_child(mesh)
	PlateauBlocks.let_go(chunk)
	chunk.queue_free()
	await wait_seconds(PlateauBlocks.RISE_S / 2.0)
	assert_true(is_instance_valid(blocks), "still going down")
	if is_instance_valid(blocks):
		assert_eq(blocks.global_position, Vector3(100.0, 20.0, -30.0), "where they stood")
		assert_between(float(mesh.get_instance_shader_parameter(&"lod_morph")), 0.05, 0.98)
	await wait_seconds(PlateauBlocks.RISE_S)
	assert_false(is_instance_valid(blocks), "gone once in the ground")


func test_the_blocks_come_up_as_the_viewer_nears_them() -> void:
	assert_eq(PlateauBlocks.down_at(6500.0, 6700.0), 1.0, "in the ground where their chunk comes")
	assert_eq(PlateauBlocks.down_at(3300.0, 6700.0), 0.0, "standing at half that distance")
	var before := 0.0
	for d in range(3300, 6600, 100):
		var down := PlateauBlocks.eased(PlateauBlocks.down_at(d, 6700.0))
		assert_between(down - before, 0.0, 0.06, "little by little")
		before = down


func test_the_work_of_a_chunk_that_left_is_not_waited_for() -> void:
	var gate := Semaphore.new()
	var work: RefCounted = ChunkWork.new("test", func() -> int:
		gate.wait()
		return 7)
	assert_false(work.done())
	var t0 := Time.get_ticks_msec()
	work = null
	assert_lt(Time.get_ticks_msec() - t0, 50)
	gate.post()
	ChunkWork.join_all()
	var other: RefCounted = ChunkWork.new("test", func() -> int: return 7)
	while not other.done():
		OS.delay_msec(1)
	assert_eq(other.result(), 7)


func test_no_block_where_the_ground_refuses_them() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	assert_eq((_lay(HEALPix.lonlat2vec(-43.0304, 21.2578), 0)[1] as PackedFloat32Array).size(), 0)


func test_the_blocks_come_down_towards_the_plateau_edge() -> void:
	if PlateauBlocks.native_script() == null or _data.crack_noise().native == null:
		pending("no C# assembly")
		return
	var dir := HEALPix.lonlat2vec(-43.0304, 21.2578)
	var tops := []
	var counts := []
	for stand: float in [1.0, 0.3, 0.05]:
		var a := _lay(dir, 1, stand)
		@warning_ignore("integer_division")
		var of := PackedInt32Array(range((a[1] as PackedFloat32Array).size() / 4))
		counts.append(of.size())
		var high := 0.0
		if not of.is_empty():
			for v: Vector3 in a[0].Mesh(of, 2, true)[0]:
				high = maxf(high, ((a[2] as Vector3) + v).length() - _data.radius - 4000.0)
		tops.append(high)
	assert_eq(counts[1], counts[0], "the same blocks near the edge")
	assert_between(tops[1], 0.2 * tops[0], 0.4 * tops[0], "at three tenths of their height")
	assert_eq(counts[2], 0, "and none on the edge itself")


func test_the_level_follows_the_distance_and_holds() -> void:
	assert_eq(PlateauBlocks.level_at(20.0, -1), 0)
	assert_eq(PlateauBlocks.level_at(300.0, -1), 1)
	assert_eq(PlateauBlocks.level_at(138.0, 0), 0, "held a little past its limit")
	assert_eq(PlateauBlocks.level_at(9000.0, 2), -1)


## A road's refined ground takes the place of some of the grid's quads: the walls and the blocks behind them stay solid.
func test_a_road_leaves_the_blocks_solid() -> void:
	var faces := PackedVector3Array()
	for k in 4 * 6 + 9:
		faces.append(Vector3(k, 0, 0))
	var kept := PlanetChunk._without_quads(faces, PackedByteArray([0, 1, 1, 0]), 2)
	assert_eq(kept, faces.slice(0, 6) + faces.slice(18), "the first and the last quad, then all that follows the grid")
