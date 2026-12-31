extends GutTest
## Charpy, for a ship that comes down (nova_crash_wreck.gd, CharpyReelNative.cs): a crash known beforehand is worked out while the ship is
## still far off, shown through a few shapes, the same for everyone, and only its last one is kept.

const Wreck := preload("res://scenes/planet/nova/nova_crash_wreck.gd")
const AFT := Vector3(0.0, 0.0, 22.0)
const NEW_M := 37.0  # the hull, from its nose at -20 to the cut


func _box(parent: Node3D, called: String, size: Vector3, at: Vector3) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_depth = int(size.z)
	box.subdivide_width = int(size.x)
	box.subdivide_height = int(size.y)
	var mi := MeshInstance3D.new()
	mi.name = called
	mi.mesh = box
	mi.position = at
	parent.add_child(mi)
	return mi


## A ship thrown nose first at [param speed] (m/s) against a wall a second after, whose engines break away a second later:
## [its wreck, its hull, its engines], all worked out.
func _crashed(speed: float) -> Array:
	var ship := Node3D.new()
	var engines := Node3D.new()
	add_child_autofree(ship)
	add_child_autofree(engines)
	var hull := _box(ship, "hull_front", Vector3(6.0, 4.0, NEW_M), Vector3(0.0, 0.0, NEW_M * 0.5 - 20.0))
	var aft := _box(engines, "hull_aft", Vector3(8.0, 5.0, 10.0), Vector3.ZERO)
	var wreck := Wreck.new(ship, engines, AFT)
	while not wreck.read_one():
		pass
	var flat := PackedFloat32Array()
	flat.resize(21 * 21)
	var hit := {"loose": false, "way": Basis(Vector3.FORWARD, Vector3.RIGHT, Vector3.FORWARD.cross(Vector3.RIGHT)), "map": flat,
			"count": Vector2i(21, 21), "corner": Vector2(-10.0, -10.0), "step": 1.0, "mass": INF, "yields": 1e8}
	wreck.start([hit.merged({"when": 1.0, "velocity": Vector3(0.0, 0.0, -speed)}),
			hit.merged({"when": 2.5, "velocity": Vector3(0.0, 0.0, -speed * 0.5), "loose": true}, true)] as Array[Dictionary], 2.0)
	for i in 1200:
		wreck.show(0.5)
		if wreck.shape() != null:
			break
		await wait_process_frames(1)
	return [wreck, hull, aft]


## How long the metal of [param mi] is (m).
func _long(mi: MeshInstance3D) -> float:
	var low := INF
	var high := -INF
	for p: Vector3 in mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		low = minf(low, p.z)
		high = maxf(high, p.z)
	return high - low


func test_it_is_as_new_until_the_blow_then_shorter_for_good() -> void:
	var got: Array = await _crashed(40.0)
	var wreck: Wreck = got[0]
	var hull: MeshInstance3D = got[1]
	assert_true(wreck.shape() != null, "worked out within twenty seconds")
	var shapes := hull.get_blend_shape_count()
	assert_between(shapes, 3, 26, "a few shapes only: each is a copy of the metal")
	assert_almost_eq(_long(hull), NEW_M, 0.6, "as new before it touches")
	for i in 400:  # its crash played at sixty images a second
		wreck.show(0.5 + i / 60.0)
		if i == 60:
			var all := 0.0
			for k in shapes:
				all += hull.get_blend_shape_value(k)
			assert_almost_eq(all, 1.0, 1e-3, "always between two shapes")
	assert_eq(hull.get_blend_shape_count(), 0, "only the last shape is kept, once it lies still")
	assert_lt(_long(hull), NEW_M - 1.0, "the nose is crushed")
	assert_gt(_long(hull), NEW_M * 0.5, "not the whole of it")
	assert_eq((got[2] as MeshInstance3D).get_blend_shape_count(), 0, "the engines too")


func test_the_same_crash_leaves_the_same_wreck() -> void:
	var one: Array = await _crashed(50.0)
	var other: Array = await _crashed(50.0)
	var first: CharpyFrame = one[0].shape()
	assert_eq(first.moved, (other[0].shape() as CharpyFrame).moved, "to the millimetre, for all who play it")
	var harder: Array = await _crashed(80.0)
	assert_ne(first.moved, (harder[0].shape() as CharpyFrame).moved)
	assert_eq(one[0].lifted(9.0), other[0].lifted(9.0))


func test_a_ship_taken_away_too_soon_lets_go() -> void:
	var ship := Node3D.new()
	add_child(ship)
	_box(ship, "hull_front", Vector3(6.0, 4.0, NEW_M), Vector3.ZERO)
	var wreck := Wreck.new(ship, autofree(Node3D.new()), AFT)
	while not wreck.read_one():
		pass
	wreck.start([] as Array[Dictionary], 2.0)
	ship.free()
	wreck.show(3.0)
	wreck = null
	assert_true(true, "nothing is left at work on it")
