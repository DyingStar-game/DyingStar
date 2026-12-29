extends GutTest
## An Earth-like massif's tiles take one another's place without a jump (dm_fine_swap.gd, DmMassifNative.Coarser).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_dm_fine_swap.gd

const RADIUS := 5875000.0
const SWAP := preload("res://scenes/planet/volcano/dm_fine_swap.gd")
const EARTH := preload("res://scenes/planet/volcano/dm_earth.gd")
const CELLS := 64


func _massif(kind: String) -> RefCounted:
	var m: RefCounted = load("res://scenes/planet/native/DmMassifNative.cs").new()
	m.Configure(HEALPix.lonlat2vec(53.0, 33.0), RADIUS, 3800.0, 8000.0, 4107)
	assert_true(EARTH.shape(m, kind))
	return m


## A tile of the field: [BuildDrawnTile's arrays, its ground, its mask, its origin].
func _tile(m: RefCounted, x0: float, y0: float, pitch: float) -> Array:
	var gp := CELLS * pitch / 4.0
	var ground := PackedFloat64Array()
	var mask := PackedFloat64Array()
	for j in 7:
		for i in 7:
			var x := x0 + (i - 1) * gp
			var y := y0 + (j - 1) * gp
			ground.append(300.0 + 0.01 * x - 0.004 * y)  # an even slope: both grids read the same ground
			mask.append(clampf(0.5 + x / 40000.0, 0.0, 1.0))
	var origin: Vector3 = (m.Centre() + (m.East() * x0 + m.North() * y0) / RADIUS).normalized() * RADIUS
	return [m.BuildDrawnTile(RADIUS, x0, y0, CELLS, pitch, ground, 7, x0 - gp, y0 - gp, gp, mask, PackedFloat64Array(), origin,
			8.0 + 2.0 * pitch, 6.0), ground, mask, origin]


func test_a_tile_knows_the_shape_of_the_coarser_one() -> void:
	if not MountainRelief.dm_massif_available():
		pending("no C# assembly")
		return
	for kind: String in ["alpine", "karst"]:
		var m := _massif(kind)
		for pitch: float in [4.0, 32.0]:
			var side := CELLS * pitch
			var big := _tile(m, 0.0, 0.0, 2.0 * pitch)
			var at := Vector2(side, 0.0)  # its south-east quarter
			var small := _tile(m, at.x, at.y, pitch)
			var out: Array = m.Coarser(RADIUS, at.x, at.y, CELLS, pitch, small[1], 7, side / 4.0, small[2], small[0][0], small[3],
					8.0 + 4.0 * pitch)
			var verts: PackedVector3Array = small[0][0]
			var shape: PackedColorArray = out[0]
			var look: PackedColorArray = out[1]
			assert_eq(shape.size(), verts.size(), "every vertex, the skirt's too")
			assert_eq(look.size(), verts.size())
			var off := 0.0
			var turned := 0.0
			var unlike := 0.0
			var moved := 0.0
			var n := CELLS + 1
			for j in range(0, n, 2):
				for i in range(0, n, 2):
					var k := j * n + i
					@warning_ignore("integer_division")
					var b := (j / 2) * n + CELLS / 2 + i / 2
					var up: Vector3 = (small[3] + verts[k]).normalized()
					var there: Vector3 = verts[k] + up * shape[k].r
					var real: Vector3 = big[0][0][b] + (big[3] - small[3])
					off = maxf(off, absf((there - real).dot(up)))
					moved = maxf(moved, absf(shape[k].r))
					# Its own edges read the ground's slope from the points beyond, carried on straight: here the same.
					turned = maxf(turned, Vector3(shape[k].g, shape[k].b, shape[k].a).angle_to(big[0][1][b]))
					var bl: Color = big[0][4][b]
					unlike = maxf(unlike, maxf(absf(look[k].g - bl.g), maxf(absf(look[k].b - bl.b), absf(look[k].a - bl.a))))
			gut.p("%s, %d m: moves by up to %.2f m, off the coarser tile by %.3f m, %.4f rad, look %.4f" % [kind, int(pitch), moved, off,
					turned, unlike])
			assert_lt(off, 0.05, "on the coarser tile's vertices")
			assert_lt(turned, 0.02, "lit as it is")
			assert_lt(unlike, 0.02, "and drawn as it is")
			# Farther between the coarser tile's vertices, where it cuts straight across the rock, than on them.
			var most := 0.0
			for c: Color in shape:
				most = maxf(most, absf(c.r))
			assert_almost_eq(float(out[2]), most, 0.001, "how far a vertex goes, for the culling")
			assert_gte(most, moved)
			# Between two of its vertices, on its triangles: the middle of the edge.
			var mid := shape[1].r - 0.5 * (shape[0].r + shape[2].r)
			var up1: Vector3 = (small[3] + verts[1]).normalized()
			assert_almost_eq(mid, (0.5 * (verts[0] + verts[2]) - verts[1]).dot(up1), 0.05)
			assert_eq(shape[n * n], shape[0], "the skirt follows its edge")


var _field: Node3D


func _built(tiles: Dictionary, keys: Array, swap: RefCounted, wanted: Dictionary) -> void:
	for key: String in keys:
		var mi := MeshInstance3D.new()
		mi.name = "t" + key
		mi.visible = swap.shows(key, wanted)
		_field.add_child(mi)
		tiles[key] = {"node": mi, "task": false, "dead": false}


func _drawn(tiles: Dictionary) -> Array:
	var out := tiles.keys().filter(func(key: String) -> bool: return tiles[key].node != null and tiles[key].node.visible)
	out.sort()
	return out


func _shape(tiles: Dictionary, key: String) -> float:
	return float(tiles[key].node.get_instance_shader_parameter(SWAP.SHAPE))


func test_four_tiles_replace_one_together_and_come_back() -> void:
	_field = add_child_autofree(Node3D.new())
	var swap: RefCounted = SWAP.new()
	var tiles := {}
	var far := {"2_-1_4": [], "2_0_4": []}
	swap.plan(tiles, far)
	_built(tiles, far.keys(), swap, far)
	assert_true(swap.step(tiles, 0.1))
	assert_eq(_drawn(tiles), ["2_-1_4", "2_0_4"], "nothing stood there: drawn as they come")
	var join := MeshInstance3D.new()
	tiles["2_-1_4"].node.add_child(join)
	tiles["2_-1_4"].join = join

	var four := ["3_-1_8", "3_-1_9", "3_-2_8", "3_-2_9"]
	var near := {"2_0_4": []}
	for key: String in four:
		near[key] = []
	swap.plan(tiles, near)
	_built(tiles, four.slice(0, 3), swap, near)
	assert_false(swap.step(tiles, 0.1))
	assert_eq(_drawn(tiles), ["2_-1_4", "2_0_4"], "one is still being built")
	_built(tiles, four.slice(3), swap, near)
	assert_true(swap.step(tiles, 0.0), "all in place")
	assert_eq(_drawn(tiles), ["2_0_4"] + four)
	for key: String in four:
		assert_eq(_shape(tiles, key), 1.0, "with the shape of the one they replace")
	assert_eq(join.get_parent(), _field, "its strips stay until the next")
	swap.joined()
	assert_true(join.is_queued_for_deletion())
	swap.step(tiles, 0.5 * SWAP.MORPH_S)
	assert_almost_eq(_shape(tiles, four[0]), 0.5, 0.01)

	swap.plan(tiles, far)  # back already
	_built(tiles, ["2_-1_4"], swap, far)
	assert_false(swap.step(tiles, 0.25 * SWAP.MORPH_S))
	assert_eq(_drawn(tiles), ["2_0_4"] + four)
	assert_almost_eq(float(swap._shapes[four[0]]), 0.75, 0.01, "from the shape they had")
	swap.step(tiles, SWAP.MORPH_S)
	assert_true(swap.step(tiles, 0.0))
	assert_eq(_drawn(tiles), ["2_-1_4", "2_0_4"], "the coarser one takes their place once they have its shape")
	assert_eq(tiles.size(), 2)


func test_a_tile_wanted_again_takes_its_own_shape_back() -> void:
	_field = add_child_autofree(Node3D.new())
	var swap: RefCounted = SWAP.new()
	var tiles := {}
	var near := {"3_2_2": [], "3_3_2": []}
	swap.plan(tiles, near)
	_built(tiles, near.keys(), swap, near)
	swap.plan(tiles, {"2_1_1": []})
	_built(tiles, ["2_1_1"], swap, {"2_1_1": []})
	swap.step(tiles, 0.5 * SWAP.MORPH_S)
	assert_eq(_drawn(tiles), ["3_2_2", "3_3_2"])
	swap.plan(tiles, near)
	assert_true(swap.step(tiles, SWAP.MORPH_S))
	assert_eq(_drawn(tiles), ["3_2_2", "3_3_2"], "the coarser one, built for nothing, is not drawn")
	assert_eq(_shape(tiles, "3_2_2"), 0.0)
	assert_true(swap._shapes.is_empty())
	swap.plan(tiles, {"2_1_1": []})
	swap.step(tiles, SWAP.MORPH_S)
	assert_true(swap.step(tiles, 0.0), "and serves the next time")
	assert_eq(_drawn(tiles), ["2_1_1"])
