extends GutTest
## The rivers (RiverCore, RiverNetNative) on tarsis_4's own file: the ground they carve is the same on every path that asks
## for it (mesh, collision, a gameplay query), the water stands between its banks and only ever runs down.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_rivers.gd

const FILE := "res://assets/planets/tarsis_4/rivers/tarsis_4_rivers.bin"
const RADIUS := 5875000.0
## A river some 38 m wide in the prairie, and a great one near the savanna (lon, lat).
const PLACES: Array[Vector2] = [Vector2(15.6187, -17.81), Vector2(-25.5545, 8.6241), Vector2(15.0681, -18.2304)]
## Where a river 80 m wide comes to the sea.
const MOUTH := Vector2(-31.61021, 21.01033)
## The 64 m fall of the jungle; the threshold of the cave behind it, which way it goes in (CavePlacement.heading_deg) and its floor (m over
## the sphere).
const HIGH_FALL := Vector2(77.224235, -1.570912)
const HIGH_CAVE := Vector2(77.22440702728068, -1.5709410837060103)
const HIGH_HEADING := -119.18
const HIGH_FLOOR := 162.10

var _net: RefCounted = null


func before_all() -> void:
	var script := NativeScript.load_usable("res://scenes/planet/native/RiverNetNative.cs", ["Load", "Ground", "At"])
	assert_not_null(script, "the C# assembly has RiverNetNative")
	if script != null:
		_net = script.new()
		assert_true(_net.Load(FILE), "the file opens")


func _axes(dir: Vector3) -> Array[Vector3]:
	var e1 := Vector3.UP.cross(dir).normalized()
	return [e1, dir.cross(e1)]


## Directions round a place, every [param step] metres over [param side].
func _grid(place: Vector2, side: float, step: float) -> PackedVector3Array:
	var dir := HEALPix.lonlat2vec(place.x, place.y)
	var ax := _axes(dir)
	var out := PackedVector3Array()
	var n := int(side / step)
	for j in n:
		for i in n:
			out.append((dir + (ax[0] * ((i - n * 0.5) * step) + ax[1] * ((j - n * 0.5) * step)) / RADIUS).normalized())
	return out


func test_there_is_water_and_it_stands_over_its_bed() -> void:
	for place in PLACES:
		var wet := 0
		for d in _grid(place, 600.0, 20.0):
			var at: PackedFloat64Array = _net.At(d)
			if at.is_empty() or at[0] > -0.35 * at[1] or at[5] < 0.95:
				continue
			wet += 1
			var h: float = _net.Ground(d, at[2] + 30.0, 0.0)
			assert_lt(h, at[2] - 0.02, "the bed is under the water at %s" % place)
			assert_gt(h, at[2] - at[3] - 0.5, "and no deeper than the river at %s" % place)
		assert_gt(wet, 10, "water at %s" % place)


func test_the_bank_stands_over_the_water() -> void:
	for place in PLACES:
		for d in _grid(place, 900.0, 30.0):
			var at: PackedFloat64Array = _net.At(d)
			if at.is_empty() or at[5] < 0.99 or at[0] < 16.0 or at[0] > 40.0:
				continue
			assert_gt(float(_net.Ground(d, at[2] + 0.6, 0.0)), at[2], "a flat land by the river stays dry at %s" % place)


func test_far_from_every_river_the_ground_is_left_alone() -> void:
	var untouched := 0
	for d in _grid(Vector2(15.6187, -17.81), 40000.0, 2500.0):
		var at: PackedFloat64Array = _net.At(d)
		if not at.is_empty() and at[0] < 3300.0:
			continue
		untouched += 1
		assert_eq(float(_net.Ground(d, 1234.5, 0.0)), 1234.5)
	assert_gt(untouched, 0)


func test_the_ground_has_no_step_at_the_rim() -> void:
	for place in PLACES:
		var dir := HEALPix.lonlat2vec(place.x, place.y)
		var ax := _axes(dir)
		var before := NAN
		for i in 6000:
			var h: float = _net.Ground((dir + ax[0] * ((i - 3000) * 0.5) / RADIUS).normalized(), 900.0, 0.0)
			if not is_nan(before):
				assert_lt(absf(h - before), 2.5, "half a metre on, at %s (%d)" % [place, i])
			before = h


func test_the_grass_keeps_out_of_the_water() -> void:
	var dir := HEALPix.lonlat2vec(PLACES[0].x, PLACES[0].y)
	var grid := PackedVector3Array()
	var centre := dir * RADIUS
	for d in _grid(PLACES[0], 200.0, 5.0):
		grid.append(d * RADIUS - centre)
	var steps: PackedByteArray = _net.BankSteps(grid, centre)
	assert_eq(steps.size(), grid.size())
	assert_true(steps.has(0), "some in the water")
	assert_true(steps.has(63), "some far from it")
	for i in steps.size():
		var m: float = _net.Bank((centre + grid[i]).normalized()).x
		assert_almost_eq(float(steps[i]), clampf(2.0 * (m + 16.0), 0.0, 63.0), 0.51)
	var away := (dir + dir.cross(Vector3.UP).normalized() * 0.02).normalized() * RADIUS
	if not bool(_net.Wet(away.normalized(), 2000.0)):
		assert_eq((_net.BankSteps(grid, away) as PackedByteArray).size(), 0, "no water, no answer")


func test_a_stretch_of_water_is_a_mesh_facing_the_sky() -> void:
	var dir := HEALPix.lonlat2vec(PLACES[0].x, PLACES[0].y)
	var near: Array = _net.Near(dir, 2000.0, 0.0)
	var ids: PackedInt32Array = near[0]
	assert_gt(ids.size(), 0)
	var centre := Vector3(near[1][2], near[1][3], near[1][4])
	var arrays: Array = _net.Water(ids[0], centre, 4.0, 1)
	var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ix: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_gt(ix.size(), 100)
	var up := centre.normalized()
	for k in range(0, ix.size(), 3 * 97):
		# Godot's front faces turn clockwise.
		assert_gt((at[ix[k + 2]] - at[ix[k]]).cross(at[ix[k + 1]] - at[ix[k]]).dot(up), 0.0, "triangle %d faces up" % (k / 3))


func test_two_stretches_meet_without_a_gap() -> void:
	var met := 0
	for place in PLACES:
		var near: Array = _net.Near(HEALPix.lonlat2vec(place.x, place.y), 6000.0, 0.0)
		var ids: PackedInt32Array = near[0]
		var centre := HEALPix.lonlat2vec(place.x, place.y) * RADIUS
		for id in ids:
			if not ids.has(id + 1):
				continue
			var a: PackedVector3Array = _net.Water(id, centre, 8.0, 1)[Mesh.ARRAY_VERTEX]
			var b: PackedVector3Array = _net.Water(id + 1, centre, 0.0, 1)[Mesh.ARRAY_VERTEX]
			var uv: PackedVector2Array = _net.Water(id, centre, 8.0, 1)[Mesh.ARRAY_TEX_UV]
			var end := a[a.size() - 1]
			var cols := 0
			while uv[cols + 1].x > uv[cols].x:
				cols += 1
			# The ids follow one another from one river to the next too.
			if a[a.size() - 1 - cols / 2].distance_to(b[4]) > 5.0:
				continue
			met += 1
			assert_lt(end.distance_to(b[8]), 0.05, "the left banks of %d and the next" % id)
			assert_lt(a[a.size() - 1 - cols].distance_to(b[0]), 0.05, "the right ones")
	assert_gt(met, 10)


func test_the_far_forest_opens_over_the_rivers_without_a_sea() -> void:
	var dir := HEALPix.lonlat2vec(PLACES[0].x, PLACES[0].y)
	var e1 := Vector3.UP.cross(dir).normalized()
	var e2 := dir.cross(e1)
	var bank: PackedByteArray = _net.BankMap(dir, e1, e2, 24.0, 64, 200.0, 0.0, 1)
	var open: PackedFloat32Array = (_net.OpenMap(bank, null, dir, e1, e2, 24.0, 64, 1) as PackedByteArray).to_float32_array()
	var whole := bank.to_float32_array()
	assert_eq(open.size(), 64 * 64)
	for i in open.size():
		assert_eq(open[i], whole[4 * i])


## Where rivers fall (lon, lat): a great staircase, a wide fall, a small one.
const FALLS: Array[Vector2] = [Vector2(74.30889, 1.05918), Vector2(-39.84181, 8.34121), Vector2(-42.05667, 8.84385)]


func test_a_falling_river_keeps_its_water_on_its_bed() -> void:
	for place in FALLS:
		var wet := 0
		var levels := {}
		for d in _grid(place, 400.0, 5.0):
			var at: PackedFloat64Array = _net.At(d)
			if at.is_empty() or at[0] > -0.35 * at[1] or at[5] < 0.95:
				continue
			wet += 1
			levels[roundi(at[2])] = true
			assert_lt(_net.Ground(d, at[2] + 30.0, 0.0), at[2] - 0.02, "the bed is under the water at %s" % place)
		assert_gt(wet, 30, "water at %s" % place)
		assert_gt(int(levels.keys().max()) - int(levels.keys().min()), 5, "and it falls at %s" % place)


func test_the_sheets_hang_from_the_lip_to_the_pool() -> void:
	for place in FALLS:
		var dir := HEALPix.lonlat2vec(place.x, place.y)
		var centre := dir * RADIUS
		var sheets := 0
		for id: int in _net.Near(dir, 300.0, 0.0)[0]:
			var got: Array = _net.Falls(id, centre, 0)
			if (got[0] as Array).is_empty():
				continue
			sheets += 1
			var at: PackedVector3Array = got[0][Mesh.ARRAY_VERTEX]
			var fall: PackedVector2Array = got[0][Mesh.ARRAY_TEX_UV2]
			for i in at.size():
				assert_true(at[i].is_finite(), "a sheet's point is somewhere")
				assert_between(fall[i].x, 0.0, fall[i].y * 1.05 + 0.5, "and between the lip and a little under the pool")
		assert_gt(sheets, 0, "a sheet at %s" % place)


## The rock of every cliff round [param dir], cut in a step of the ground [param to_rock] of [param mouth], with [param way] a cave's mouth
## in it.
func _rock(dir: Vector3, mouth: Vector3, to_rock: Vector3, way: PackedFloat64Array) -> Array:
	_net.Uncut()
	for id: int in _net.Near(dir, 60.0, 0.0)[0]:
		var asked: PackedFloat64Array = _net.CliffsToAsk(id)
		for q in range(0, asked.size(), 6):
			var middle := Vector3(asked[q + 1], asked[q + 2], asked[q + 3])
			var ax := _axes(middle)
			var bare := PackedFloat32Array()
			var side := 2.0 * asked[q + 4]
			for j in 41:
				for i in 41:
					var d := (middle + (ax[0] * (i / 40.0 - 0.5) + ax[1] * (j / 40.0 - 0.5)) * side / RADIUS).normalized()
					bare.append(HIGH_FLOOR + lerpf(1.5, 68.0, smoothstep(0.0, 12.0, (d - mouth).dot(to_rock) * RADIUS)))
			var here := way if middle.distance_to(mouth) * RADIUS < asked[q + 4] else PackedFloat64Array()
			_net.Cliff(id, int(asked[q]), middle, ax[0], ax[1], side, bare, 41, here)
		var arrays: Array = _net.Crags(id, dir * RADIUS, 1.0)
		if not arrays.is_empty():
			return arrays
	return []


func test_the_rock_of_a_fall_opens_before_a_cave() -> void:
	var dir := HEALPix.lonlat2vec(HIGH_FALL.x, HIGH_FALL.y)
	var mouth := HEALPix.lonlat2vec(HIGH_CAVE.x, HIGH_CAVE.y)
	var site := CavePlacement.new()
	site.format_version = 2
	site.planet_radius_m = RADIUS
	site.surface_height_m = HIGH_FLOOR
	site.longitude_deg = HIGH_CAVE.x
	site.latitude_deg = HIGH_CAVE.y
	site.heading_deg = HIGH_HEADING
	var to_rock := site.surface_transform().basis.z
	var whole := _rock(dir, mouth, to_rock, PackedFloat64Array())
	assert_false(whole.is_empty(), "there is rock at the high fall")
	if whole.is_empty():
		return
	for v: Vector3 in whole[Mesh.ARRAY_VERTEX]:
		assert_true(v.is_finite(), "a point of the rock is somewhere")
	var cut := _rock(dir, mouth, to_rock, PackedFloat64Array([mouth.x, mouth.y, mouth.z, 13.3, 11.0, HIGH_FLOOR]))
	assert_false(cut.is_empty(), "and still with a cave behind it")
	if cut.is_empty():
		return
	# Through the middle of the mouth, a man's height over its floor, there is a way in; three heights up there is none.
	assert_false(_hits(cut, dir, mouth * (RADIUS + HIGH_FLOOR + 1.8), to_rock), "the way in is open")
	assert_true(_hits(cut, dir, mouth * (RADIUS + HIGH_FLOOR + 25.0), to_rock), "the rock over it is whole")
	assert_true(_hits(whole, dir, mouth * (RADIUS + HIGH_FLOOR + 1.8), to_rock), "without a cave it is whole there too")
	_net.Uncut()


## Whether the rock [param arrays] (relative to [param dir]) stands along [param way], from 6 m before [param from] to 12 m after it.
func _hits(arrays: Array, dir: Vector3, from: Vector3, way: Vector3) -> bool:
	var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var a := from - dir * RADIUS - way * 6.0
	for k in range(0, index.size(), 3):
		if Geometry3D.segment_intersects_triangle(a, a + way * 18.0, at[index[k]], at[index[k + 1]], at[index[k + 2]]) != null:
			return true
	return false


func test_a_river_comes_down_to_the_sea_and_hands_over() -> void:
	var dir := HEALPix.lonlat2vec(MOUTH.x, MOUTH.y)
	var mouths: PackedFloat64Array = _net.Mouths(dir, 40000.0, 6)
	assert_gt(mouths.size(), 6, "the mouth is known")
	var at := Vector3(mouths[0], mouths[1], mouths[2])
	var way := Vector3(mouths[3], mouths[4], mouths[5])
	assert_lt(at.distance_to(dir * RADIUS), 20.0, "the one that shows most comes first")
	assert_almost_eq(way.length(), 1.0, 0.001)
	assert_true(_net.Covers((at - way * 60.0).normalized()), "the river's own water before the shore")
	assert_false(_net.Covers((at + way * 60.0).normalized()), "the sea's after it")
	var found := false
	for id in (_net.Near(dir, 3000.0, 0.0)[0] as PackedInt32Array):
		var arrays: Array = _net.Water(id, at, 0.0, 6)
		var kind: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
		if kind[2] > -0.5:
			continue
		found = true
		var share: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		assert_almost_eq(share[3], 1.0, 0.001, "whole at the shore")
		assert_almost_eq(share[share.size() - 1], 0.0, 0.001, "gone out at sea")
		assert_almost_eq((verts[verts.size() - 1] + at).length() - RADIUS, 0.0, 0.05, "down at the sea's level")
	assert_true(found, "its last stretch goes out to sea")


func test_the_caves_behind_the_falls_are_whole() -> void:
	var data := PlanetData.new()
	data.planet_name = "tarsis_4"
	var caves := data.river_caves()
	assert_not_null(caves, "the body has caves behind its falls")
	for site: CavePlacement in caves.sites:
		assert_eq(site.definition_error(), "", site.placement_id)
		assert_true(site.profile.asset_library.dressed_by_cliff, "%s: the cliff dresses its mouth" % site.placement_id)
	data.planet_name = "tarsis_3"
	assert_null(data.river_caves(), "no caves file, no cave")
