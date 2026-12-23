extends GutTest
## The relief of a corundum plateau's canal walls (CanalWallNative): it stands in front of the flat wall the terrain
## carves, hangs from the same rim, and moves neither.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_canal_walls.gd

const CanalWalls := preload("res://scenes/planet/canal_walls.gd")

var _data: PlanetData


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


## Rim points in a row along one wall, unit directions.
func _rim(count: int) -> Array[Vector3]:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	while true:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		var out: Array[Vector3] = []
		for k in count:
			var s := ArideDesertCorundumPlateauTerrain.crack_rim_snap((d + Vector3(1, 0, 0.3) * (20.0 * k / _data.radius)).normalized(),
					_data.radius, 4000.0, 250.0, 24.8, 40.0, _data.crack_noise())
			if s.w == 125.0:
				out.append(Vector3(s.x, s.y, s.z))
		if out.size() == count:
			return out
	return []


func _build(pitch: float, rim: Array[Vector3], centre: Vector3, normals := true, from := -1.0) -> Array:
	var top := _data.radius + 4000.0
	var walls := PackedVector3Array()
	for k in rim.size() - 1:
		walls.append_array([rim[k] * top - centre, rim[k + 1] * top - centre, rim[k] * (top - 180.0) - centre])
	var n: RefCounted = CanalWalls.native_script().new()
	n.From = from
	return n.Build(walls, centre, pitch, _data.radius, _data.crack_noise().native,
			_data.crack_spacing_m, 24.8, normals)


func test_the_relief_stands_before_the_wall_and_hangs_from_its_rim() -> void:
	if CanalWalls.native_script() == null:
		pending("no C# assembly")
		return
	var rim := _rim(3)
	var centre := PlanetChunk.snap_to_f32(rim[0] * (_data.radius + 4000.0))
	var t0 := Time.get_ticks_usec()
	var a := _build(CanalWalls.COLLISION_PITCH_M, rim, centre, false)
	t0 = Time.get_ticks_usec()
	a = _build(CanalWalls.COLLISION_PITCH_M, rim, centre, false)
	gut.p("collision pitch: %d vertices, %.1f ms" % [(a[0] as PackedVector3Array).size(), (Time.get_ticks_usec() - t0) / 1000.0])
	t0 = Time.get_ticks_usec()
	a = _build(1.0, rim, centre)
	var verts: PackedVector3Array = a[0]
	gut.p("1 m pitch: %d vertices, %.1f ms" % [verts.size(), (Time.get_ticks_usec() - t0) / 1000.0])
	var back: PackedFloat32Array = a[3]
	var deepest := 0.0
	var shallowest := INF
	for i in verts.size():
		var off := Vector3(back[4 * i], back[4 * i + 1], back[4 * i + 2])
		var flat := centre + verts[i] + off
		var height := flat.length() - _data.radius
		if back[4 * i + 3] == -2.0:
			assert_almost_eq(off.length(), 0.0, 1e-4, "on the rim itself")
			assert_almost_eq(height, 4000.0, 0.05)
		elif back[4 * i + 3] < -2.05:
			var d := _edge((centre + verts[i]).normalized())
			shallowest = minf(shallowest, off.length())
			deepest = maxf(deepest, off.length())
			assert_lt(d, _edge(flat.normalized()) + 0.01, "out of the rock, into the canal")
	assert_gt(shallowest, 0.1, "never behind the flat wall")
	assert_lt(deepest, 9.0, "and no more than a few metres before it")


func test_two_stretches_share_their_edge() -> void:
	if CanalWalls.native_script() == null:
		pending("no C# assembly")
		return
	var rim := _rim(3)
	var centre := PlanetChunk.snap_to_f32(rim[0] * (_data.radius + 4000.0))
	var left: PackedVector3Array = _build(2.0, [rim[0], rim[1]], centre)[0]
	var right: PackedVector3Array = _build(2.0, [rim[1], rim[2]], centre)[0]
	var seen := {}
	for v in left:
		seen[v.snappedf(0.01)] = true
	var shared := 0
	for v in right:
		if seen.has(v.snappedf(0.01)):
			shared += 1
	assert_gt(shared, 60, "the points of the common edge are the same: no gap between them")


func test_a_finer_wall_starts_on_the_shape_it_replaces() -> void:
	if CanalWalls.native_script() == null:
		pending("no C# assembly")
		return
	var rim := _rim(3)
	var centre := PlanetChunk.snap_to_f32(rim[0] * (_data.radius + 4000.0))
	assert_eq((_build(3.5, rim, centre)[5] as PackedByteArray).size(), 0, "none asked")
	var a := _build(3.5, rim, centre, true, 0.0)
	var steps: PackedByteArray = a[5]
	var verts: PackedVector3Array = a[0]
	var back: PackedFloat32Array = a[3]
	assert_eq(steps.size(), 8 * verts.size())
	var worst := 0.0
	for i in verts.size():
		var way := Vector3(steps.decode_half(8 * i), steps.decode_half(8 * i + 2), steps.decode_half(8 * i + 4))
		worst = maxf(worst, (Vector3(back[4 * i], back[4 * i + 1], back[4 * i + 2]) - way).length())
	assert_lt(worst, 0.2, "from the flat wall")


func test_the_walls_are_grouped_whole_by_cells() -> void:
	var walls := PackedVector3Array()
	var tints := PackedColorArray()
	for k in 40:
		for at: Vector3 in [Vector3(10.0 * k, 0.0, 5.0), Vector3(10.0 * k + 10.0, 0.0, 5.0), Vector3(10.0 * k, -60.0, 5.0)]:
			walls.append(at)
			tints.append(Color(k / 40.0, 0.0, 0.0))
	var groups: Array[Dictionary] = CanalWalls._grouped(walls, tints)
	assert_eq(groups.size(), 5, "400 m of wall, by cells of 90 m")
	var seen := 0
	for g in groups:
		seen += (g.walls as PackedVector3Array).size()
		assert_eq((g.tints as PackedColorArray).size(), (g.walls as PackedVector3Array).size())
		for p: Vector3 in g.walls:
			assert_true((g.box as AABB).grow(0.01).has_point(p))
	assert_eq(seen, walls.size(), "none lost, none twice")


func test_the_pitch_follows_the_distance_and_holds() -> void:
	assert_eq(CanalWalls.pitch_at(10.0, 0.0), 1.0)
	assert_eq(CanalWalls.pitch_at(100.0, 0.0), 2.0)
	assert_eq(CanalWalls.pitch_at(75.0, 1.0), 1.0, "held a little past its limit")
	assert_eq(CanalWalls.pitch_at(5000.0, 8.0), 0.0)


func _edge(dir: Vector3) -> float:
	return ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(dir, _data.radius, 4000.0, 250.0, 24.8, _data.crack_noise())
