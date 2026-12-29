extends GutTest
## HumanMorphNative.cs (the C# loops of a body bake) against human_morph.gd, the GDScript it stands in
## for: morphing the basemesh, fitting a worn asset, the render surface, the triangles left visible.
##
## Sums run in doubles on both sides, rounded to float32 at the end: equal to a few ulps.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_human_morph_native.gd -gexit

const EPS := 2e-6

var _native: HumanMorph
var _gd: HumanMorph


func before_all() -> void:
	var bank := load(HumanBank.PATH) as HumanBank
	_native = HumanMorph.new(bank, HumanMorph.native_instance())
	_gd = HumanMorph.new(bank, null)


func _order(seed_value: int) -> HumanBuilder.Order:
	HumanBuilder.prepare()
	return HumanBuilder.order_for(CharacterAppearance.random(seed_value))


func _same_points(a: PackedVector3Array, b: PackedVector3Array, what: String) -> void:
	assert_eq(a.size(), b.size(), what + ": same size")
	var worst: float = 0.0
	for i in mini(a.size(), b.size()):
		worst = maxf(worst, a[i].distance_to(b[i]))
	assert_lt(worst, EPS, "%s: C# and GDScript agree (worst %s m)" % [what, String.num_scientific(worst)])


func test_native_is_available() -> void:
	assert_true(_native.is_native(), "HumanMorphNative.cs must load, or this file tests nothing (rebuild the C#)")


func test_morph_matches() -> void:
	var order: HumanBuilder.Order = _order(7)
	assert_gt(order.targets.size(), 10, "a random look moves many targets")
	_same_points(_native.morph(order.targets, order.weights), _gd.morph_gd(order.targets, order.weights), "morph")


func test_fit_matches() -> void:
	var order: HumanBuilder.Order = _order(11)
	var body: PackedVector3Array = _native.morph(order.targets, order.weights)
	for asset in order.assets:
		_same_points(_native.fit(body, asset), _gd.fit_gd(body, asset.refs, asset.weights, asset.offsets,
				asset.scale_pairs, asset.scale_ref), "fit %s" % asset.id)


func test_the_lashes_turn_alike_and_with_the_lids() -> void:
	var asset: HumanAssetData = null
	for each: HumanAssetData in _gd.bank.assets:
		if each.kind == &"eyelashes":
			asset = each
	var body: PackedVector3Array = _gd.bank.base
	var shut: PackedVector3Array = _gd.with_target_gd(body, _gd.bank.target_names.find("FACS_Eyes_Closed_Left"), 1.0)
	var eyes := PackedVector3Array([Vector3(0.0335, 1.6346, 0.0474), Vector3(-0.0335, 1.6346, 0.0474)])
	var native: Array = _native.fit_turned(body, shut, asset, eyes)
	var here: Array = _gd.fit_turned_gd(body, shut, asset.refs, asset.weights, asset.offsets, asset.tangent, eyes)
	_same_points(native[0], here[0], "turned lashes")
	for k in range(0, asset.tangent.size(), 37):
		assert_almost_eq((native[1] as PackedFloat32Array)[k], (here[1] as PackedFloat32Array)[k], 1e-4)
	# An upper lash stands up over an open eye, by its root's height; shut, it no longer does. (10 vertices a lash; the first
	# 48 strips are the shade along the lids.)
	var open: PackedVector3Array = _gd.fit_gd(body, asset.refs, asset.weights, asset.offsets, asset.scale_pairs, asset.scale_ref)
	var up_open := 0.0
	var up_shut := 0.0
	var lashes: int = 0
	for root in range(480, open.size() - 9, 10):
		var carried: Vector3 = here[0][root] - open[root]
		if carried.y < -0.004 and open[root + 8].y > open[root].y + 0.001:
			lashes += 1
			up_open += open[root + 8].y - open[root].y
			up_shut += (here[0][root + 8] as Vector3).y - (here[0][root] as Vector3).y
			assert_almost_eq((here[0][root + 8] as Vector3).distance_to(here[0][root]), open[root + 8].distance_to(open[root]), 1e-4,
					"a lash keeps its length")
	assert_gt(lashes, 60, "one eye's upper lashes")
	assert_gt(up_open / lashes, 0.0015, "open, their tips are over their roots")
	assert_lt(up_shut / lashes, -0.0005, "shut, under them")


func test_surface_and_visible_triangles_match() -> void:
	var order: HumanBuilder.Order = _order(3)
	var bank: HumanBank = _native.bank
	var body: PackedVector3Array = _native.morph(order.targets, order.weights)
	var shift := Vector3(0.0, 0.9, 0.0)
	var index: PackedInt32Array = HumanBuilder._body_index
	var a: Array = _native.surface(body, bank.body_vertex, index, bank.body_tangent, shift)
	var b: Array = _gd.surface_gd(body, bank.body_vertex, index, bank.body_tangent, shift)
	_same_points(a[0], b[0], "positions")
	_same_points(a[1], b[1], "normals")
	var ta: PackedFloat32Array = a[2]
	var tb: PackedFloat32Array = b[2]
	var worst: float = 0.0
	for i in ta.size():
		worst = maxf(worst, absf(ta[i] - tb[i]))
	assert_lt(worst, 1e-5, "tangents agree (worst %s)" % String.num_scientific(worst))
	var hidden := PackedByteArray()
	hidden.resize(body.size())
	for asset in order.assets:
		for v in asset.delete:
			hidden[v] = 1
	assert_eq(_native.visible_triangles(index, bank.body_vertex, hidden),
			_gd.visible_triangles_gd(index, bank.body_vertex, hidden), "same visible triangles")


# Was (2026-11-16 to 2026-12-28): Godot's binormal goes up a map, the skin's went down it: its wrinkles and lids were lit upside down.
func test_a_relief_is_lit_the_right_way_up() -> void:
	var bank: HumanBank = _native.bank
	var seen: Dictionary = {}
	for who in 12:
		var order: HumanBuilder.Order = _order(who)
		var body: PackedVector3Array = _native.morph(order.targets, order.weights)
		if who == 0:
			var skin: Array = _native.surface(body, bank.body_vertex, HumanBuilder._body_index, bank.body_tangent, Vector3.ZERO)
			assert_gt(_share_up(skin, bank.body_uv, HumanBuilder._body_index), 0.98, "the skin's")
		for asset: HumanAssetData in order.assets:
			if asset.normal == null or seen.has(asset.id):
				continue
			seen[asset.id] = true
			var cloth: Array = _native.surface(_native.fit(body, asset), asset.vertex, asset.index, asset.tangent, Vector3.ZERO)
			assert_gt(_share_up(cloth, asset.uv, asset.index), 0.95, "%s %s" % [asset.kind, asset.id])
	assert_gt(seen.size(), 3, "what they wear is looked at too")


## How much of a surface has its binormal going up its map, against v, 0..1.
func _share_up(surface: Array, uv: PackedVector2Array, index: PackedInt32Array) -> float:
	var up: float = 0.0
	var all: float = 0.0
	for k in range(0, index.size() - 2, 3):
		var i: int = index[k]
		var d1: Vector2 = uv[index[k + 1]] - uv[i]
		var d2: Vector2 = uv[index[k + 2]] - uv[i]
		var turned: float = d1.cross(d2)
		if absf(turned) < 1e-10:
			continue
		var e1: Vector3 = surface[0][index[k + 1]] - surface[0][i]
		var e2: Vector3 = surface[0][index[k + 2]] - surface[0][i]
		var along: Vector3 = (surface[1][i] as Vector3).cross(Vector3(surface[2][i * 4], surface[2][i * 4 + 1], surface[2][i * 4 + 2]))
		var size: float = e1.cross(e2).length()
		all += size
		if (e2 * d1.x - e1 * d2.x).dot(along * surface[2][i * 4 + 3]) * turned < 0.0:
			up += size
	return up / maxf(all, 1e-9)


func test_face_unit_and_picked_surface_match() -> void:
	var order: HumanBuilder.Order = _order(9)
	var bank: HumanBank = _native.bank
	var body: PackedVector3Array = _native.morph(order.targets, order.weights)
	var unit: int = bank.target_index(bank.face_units[0])
	assert_ne(unit, -1, "the bank has its face units")
	var moved: PackedVector3Array = _native.with_target(body, unit, 0.8)
	_same_points(moved, _gd.with_target_gd(body, unit, 0.8), "with_target")
	var picks := PackedInt32Array([0, 5, 77, 1000, bank.body_vertex.size() - 1])
	var a: Array = _native.surface_picked(moved, bank.body_vertex, HumanBuilder._body_index, bank.body_tangent, Vector3.ZERO, picks)
	var b: Array = _gd.surface_picked_gd(moved, bank.body_vertex, HumanBuilder._body_index, bank.body_tangent, Vector3.ZERO, picks)
	_same_points(a[0], b[0], "picked positions")
	_same_points(a[1], b[1], "picked normals")
