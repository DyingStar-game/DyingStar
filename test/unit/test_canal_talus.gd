extends GutTest
## The heap of broken rock at the foot of a corundum plateau's canal walls (CanalTalusNative): all along them, high against the
## wall, its toe on the floor, the middle of the canal free; one surface for what is drawn, met and laid on it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_canal_talus.gd

const CanalTalus := preload("res://scenes/planet/canal_talus.gd")
const CrackSite := preload("res://scenes/planet/nova/sites/crack_site.gd")

const FLOOR_M := 3820.0
const PITCH_M := 24.8
## Between two heaps that face each other, at least (m): room for a vehicle to turn.
const FREE_M := 140.0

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


func _into(up: Vector3) -> float:
	return 125.0 - ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(up, _data.radius, _data.crack_spacing_m,
			_data.crack_width_m, PITCH_M, _data.crack_noise())


## A place on the middle line of a canal, unit, and the way across it.
func _middle() -> Array[Vector3]:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	while true:
		var up := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		if _into(up) < 118.0:
			continue
		var side := up.cross(Vector3.UP).normalized()
		var best := side
		for k in 36:
			var way := side.rotated(up, PI * k / 36.0)
			if _into((up + way * 80.0 / _data.radius).normalized()) + _into((up - way * 80.0 / _data.radius).normalized()) \
					< _into((up + best * 80.0 / _data.radius).normalized()) + _into((up - best * 80.0 / _data.radius).normalized()):
				best = way
		return [up, best]
	return []


## A piece of a chunk's grid over the canal at [method _middle]: [centre, grid, res, carved].
func _chunk() -> Array:
	var at := _middle()
	var res := 16
	var along := at[0].cross(at[1]).normalized()
	var centre := PlanetChunk.snap_to_f32(at[0] * (_data.radius + FLOOR_M))
	var grid := PackedVector3Array()
	var carved := PackedByteArray()
	for yi in res + 1:
		for xi in res + 1:
			var d := (at[0] + (at[1] * (xi - 0.5 * res) + along * (yi - 0.5 * res)) * PITCH_M / _data.radius).normalized()
			var into := _into(d)
			grid.append(d * (_data.radius + FLOOR_M + (0.0 if into > 0.0 else 180.0)) - centre)
			carved.append(int(into > 0.0))
	return [centre, grid, res, carved]


func _whole(_d: Vector3) -> float:
	return 1.0


func test_every_wall_has_its_heap_and_the_middle_is_free() -> void:
	var heap := CanalTalus.native_for(_data, Vector3.ZERO, PITCH_M)
	if heap == null:
		pending("no C# assembly")
		return
	var at := _middle()
	var along := at[0].cross(at[1]).normalized()
	var highest := 0.0
	for k in 80:
		var here := (at[0] + along * (k * 11.0) / _data.radius).normalized()
		var free := 0.0
		for s in range(-125, 126):
			var up := (here + at[1] * float(s) / _data.radius).normalized()
			var into := _into(up)
			if into <= 0.0:
				continue
			var top: Vector4 = heap.Surface(up)
			highest = maxf(highest, top.x)
			if top.x <= 0.0:
				free += 1.0
				assert_gt(into, 8.0, "no bare foot against a wall")
			elif into < 2.0:
				assert_gt(top.x, 3.0, "it leans on the wall")
			if top.x > 0.0:
				assert_gt(Vector3(top.y, top.z, top.w).dot(up), 0.45, "a heap, not a wall")
				assert_lt(into, 52.0, "at the wall's foot only")
		assert_gt(free, FREE_M, "the middle is free")
	assert_between(highest, 15.0, 32.0, "its height")


func test_what_is_drawn_and_what_is_met_are_one_surface() -> void:
	var c := _chunk()
	var heap := CanalTalus.native_for(_data, c[0], PITCH_M)
	if heap == null:
		pending("no C# assembly")
		return
	var floor := CanalTalus.floor_of(heap, c[0], c[1], c[2], c[3], PackedByteArray(), PackedByteArray(), _whole)
	assert_gt(floor.tris.size(), 60)
	assert_eq(floor.points.size(), floor.tris.size())
	var grey := PackedColorArray()
	grey.resize(floor.tris.size())
	var t0 := Time.get_ticks_usec()
	var drawn: Array = heap.Build(floor.tris, floor.points, floor.shares, grey, floor.res, 1.0, true, [])
	gut.p("1 m pitch: %d triangles of floor, %d vertices, %d triangles, %.1f ms" % [floor.tris.size() / 3, drawn[0].size(),
			drawn[2].size() / 3, (Time.get_ticks_usec() - t0) / 1000.0])
	var verts: PackedVector3Array = drawn[0]
	var custom: PackedFloat32Array = drawn[3]
	assert_eq(custom.size(), 4 * verts.size())
	assert_eq((drawn[4] as PackedByteArray).size(), 8 * verts.size())
	var worst := 0.0
	for i in range(0, verts.size(), 7):
		var p: Vector3 = c[0] + verts[i]
		var top: Vector4 = heap.Surface(p.normalized())
		if top.x > 0.5 and p.length() - _data.radius - FLOOR_M > 0.0:
			worst = maxf(worst, absf(p.length() - _data.radius - FLOOR_M - top.x))
		assert_almost_eq(custom[4 * i + 3], -1000.0 - maxf(_into(p.normalized()), 0.0), 0.05, "the distance the shader reads")
	assert_lt(worst, 0.05, "the stones lie on the mesh")
	t0 = Time.get_ticks_usec()
	var met := CanalTalus.faces(heap, floor)
	gut.p("collision: %d triangles, %.1f ms" % [met.size() / 3, (Time.get_ticks_usec() - t0) / 1000.0])
	assert_eq(met, CanalTalus.faces(heap, floor), "the same twice")
	var off := 0.0
	for i in range(0, met.size() - 2, 21):
		var p: Vector3 = c[0] + (met[i] + met[i + 1] + met[i + 2]) / 3.0
		var top: Vector4 = heap.Surface(p.normalized())
		if top.x > 0.5:
			off = maxf(off, absf(p.length() - _data.radius - FLOOR_M - top.x))
	assert_lt(off, 0.7, "a player's feet are on what is drawn")


func test_no_hole_opens_inside_a_mesh_and_its_faces_look_up() -> void:
	var c := _chunk()
	var heap := CanalTalus.native_for(_data, c[0], PITCH_M)
	if heap == null:
		pending("no C# assembly")
		return
	var floor := CanalTalus.floor_of(heap, c[0], c[1], c[2], c[3], PackedByteArray(), PackedByteArray(), _whole)
	var grey := PackedColorArray()
	grey.resize(floor.tris.size())
	for pitch: float in [1.0, 3.5, 15.0]:
		var drawn: Array = heap.Build(floor.tris, floor.points, floor.shares, grey, floor.res, pitch, true, [])
		var verts: PackedVector3Array = drawn[0]
		var idx: PackedInt32Array = drawn[2]
		var down := 0
		for t in range(0, idx.size(), 3):
			var a := verts[idx[t]]
			var n := (verts[idx[t + 1]] - a).cross(verts[idx[t + 2]] - a)
			if n.dot((c[0] as Vector3).normalized()) > 0.02 * n.length():
				down += 1
		assert_eq(down, 0, "pitch %.1f: every face is seen from above" % pitch)


func test_no_heap_on_what_was_built() -> void:
	var c := _chunk()
	var heap := CanalTalus.native_for(_data, c[0], PITCH_M)
	if heap == null:
		pending("no C# assembly")
		return
	var worked := PackedByteArray()
	worked.resize((c[1] as PackedVector3Array).size())
	worked.fill(1)
	var floor := CanalTalus.floor_of(heap, c[0], c[1], c[2], c[3], worked, PackedByteArray(), _whole)
	for share: float in floor.shares:
		assert_eq(share, 0.0)
	assert_eq(CanalTalus.faces(heap, floor).size(), 0, "nothing to meet there")
	var gone := PackedByteArray()
	gone.resize(int(c[2]) * int(c[2]))
	gone.fill(1)
	assert_eq(CanalTalus.floor_of(heap, c[0], c[1], c[2], c[3], PackedByteArray(), gone, _whole), {})


## A stone of the heap stands on the floor's own slope, up to the wall, whose cells have corners left at the rim.
func test_the_floor_under_a_stone_is_its_triangle() -> void:
	var radius := 6356000.0
	var up := Vector3(0.36, 0.48, 0.8)
	var east := up.cross(Vector3.UP).normalized()
	var north := up.cross(east)
	var center := up * radius
	var floor_at := func(x: float, y: float) -> Vector3: return east * x + north * y + up * (0.08 * x - 0.05 * y)
	var cell := PackedVector3Array([floor_at.call(0.0, 0.0), floor_at.call(25.0, 0.0), floor_at.call(0.0, 25.0), floor_at.call(25.0, 25.0)])
	var at := func(x: float, y: float) -> Vector3: return (center + east * x + north * y).normalized()
	var wanted := func(x: float, y: float) -> float: return NovaScatter._radial(center, floor_at.call(x, y))
	var found := func(x: float, y: float) -> float:
		return NovaScatter.canal_floor_radial(center, at.call(x, y), cell, x + y <= 25.0, 180.0)
	assert_almost_eq(found.call(10.0, 6.0), wanted.call(10.0, 6.0), 0.6, "near half")
	assert_almost_eq(found.call(19.0, 14.0), wanted.call(19.0, 14.0), 0.6, "far half")
	# The wall runs from corner to corner: the first corner stayed at the rim, slid until the triangles with it are slivers.
	cell[0] = floor_at.call(12.4, 12.4) + up * 183.0
	assert_almost_eq(found.call(14.0, 13.0), wanted.call(14.0, 13.0), 0.6, "by the wall")
	cell[1] += up * 181.0
	var level: float = found.call(8.0, 21.0)
	assert_between(level, wanted.call(0.0, 25.0) - 0.1, wanted.call(25.0, 25.0) + 0.1, "two corners left on the floor")


## A block of big ledges reaches over the canal and the plateau: those in the canal come out in a block of their own, none lost.
func test_the_ledges_of_a_canal_have_their_own_block() -> void:
	var mesh := BoxMesh.new()
	mesh.set_meta(NovaScatter.BASE_TINT_META, Color.WHITE)
	var middle := _middle()
	var center: Vector3 = middle[0] * _data.radius
	var rows := PackedFloat32Array()
	for k in 21:
		var at: Vector3 = middle[1] * (100.0 * (k - 10))
		rows.append_array([1.0, 0.0, 0.0, at.x, 0.0, 1.0, 0.0, at.y, 0.0, 0.0, 1.0, at.z, at.x, at.y, at.z, float(k)])
	var key := [mesh, 0, 0.0, 0]
	var zones := {"sites": [[CrackSite, CrackSite.chunk(_data, 8192, HEALPix.vec2pix_nest(8192, middle[0]))]]}
	var parts := NovaScatter.split_canals({key: rows}, [{"view_m": 3000.0}], zones, _data, center)
	var within: PackedFloat32Array = parts.get(key + [NovaScatter.IN_CANAL], PackedFloat32Array())
	var beside: PackedFloat32Array = parts.get(key, PackedFloat32Array())
	assert_gt(within.size(), 0, "the ledge in the middle is the canal's")
	assert_eq(within.size() + beside.size(), rows.size(), "none is lost")
	for at in range(0, within.size(), NovaScatter.ROW):
		assert_gt(_into((center + Vector3(within[at + 3], within[at + 7], within[at + 11])).normalized()), -PITCH_M)
	assert_eq(NovaScatter.split_canals({key: rows}, [{"view_m": 60.0}], zones, _data, center), {key: rows}, "small blocks stay whole")
