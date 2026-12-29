extends GutTest
## A massif of a corundum plateau's own rock (DmCrystalNative, MassifCrystals): the same crystals whichever tile draws them
## or collides, standing on the plateau, and none where its blocks go on.

const MassifCrystals := preload("res://scenes/planet/volcano/massif_crystals.gd")
const RADIUS := 6356000.0
const FEATHER := 2500.0
const GROUND := 4000.0
## The massif's half width (m); its middle is the plane's.
const HALF := 9000.0
const TILE := 256.0


## The crystals over a square massif, [param corundum] telling where the ground is (x, y).
func _massif(corundum := func(_x: float, _y: float) -> bool: return true) -> RefCounted:
	var script := NativeScript.load_usable(MassifCrystals.NATIVE, ["Configure", "Missing", "Put", "BuildDrawnTile", "BuildCollision"])
	if script == null:
		return null
	var n: RefCounted = script.new()
	n.Configure(Vector3.UP, RADIUS, 3000.0, 4500.0, 50461, FEATHER, MassifCrystals.STEP_M)
	n.set_meta(&"corundum", corundum)
	return n


func _know(n: RefCounted, x0: float, y0: float, size: float) -> void:
	var m: float = n.Around(true)
	var sites: PackedInt32Array = n.Missing(x0 - m, y0 - m, x0 + size + m, y0 + size + m)
	var numbers := PackedFloat64Array()
	var ready := PackedByteArray()
	var corundum: Callable = n.get_meta(&"corundum")
	@warning_ignore("integer_division")
	for k in sites.size() / 2:
		var x := sites[2 * k] * MassifCrystals.STEP_M
		var y := sites[2 * k + 1] * MassifCrystals.STEP_M
		var inside := HALF - maxf(absf(x), absf(y))
		numbers.append_array([smoothstep(0.0, FEATHER, inside), 1.0 if corundum.call(x, y) else 0.0, 3.0, GROUND, 0.7, 0.75, 0.8, 0.2, 0.3,
				0.5])
		ready.append(1)
	n.Put(sites, numbers, ready)


func _grids(x0: float, y0: float, size: float) -> Array:
	var ground := PackedFloat64Array()
	var mask := PackedFloat64Array()
	for j in 7:
		for i in 7:
			ground.append(GROUND)
			mask.append(smoothstep(0.0, FEATHER, HALF - maxf(absf(x0 + (i - 1) * size / 4.0), absf(y0 + (j - 1) * size / 4.0))))
	return [ground, mask]


## Its faces, from the planet's centre less [param from].
func _collision(n: RefCounted, x0: float, y0: float, from: Vector3) -> PackedVector3Array:
	_know(n, x0, y0, TILE)
	var g := _grids(x0, y0, TILE)
	return n.BuildCollision(x0, y0, 64, 4.0, g[0], 7, x0 - 64.0, y0 - 64.0, 64.0, g[1], from, 16.0)


func test_a_crystal_is_the_same_in_every_tile_and_on_every_machine() -> void:
	var one := _massif()
	if one == null:
		pending("no C# assembly")
		return
	var other := _massif()
	var from := Vector3(0.0, RADIUS, 0.0)
	# Read in another order: the lattice alone tells the crystals.
	_collision(other, 5000.0 + TILE, 2048.0, from)
	var a := _collision(one, 5120.0, 2048.0, from)
	var b := _collision(other, 5120.0, 2048.0, from)
	assert_gt(a.size(), 64 * 64 * 6, "crystals stand on it")
	assert_eq(a, b)
	# The great ones over the edge between two tiles are in both.
	var right := _collision(one, 5120.0 + TILE, 2048.0, from)
	var seen := {}
	for v in a.slice(64 * 64 * 6):
		seen[v.snappedf(0.01)] = true
	var shared := 0
	for v in right.slice(64 * 64 * 6):
		shared += 1 if seen.has(v.snappedf(0.01)) else 0
	assert_gt(shared, 0, "the crystals over the edge")


func test_no_crystal_off_the_corundum_nor_where_the_blocks_climb() -> void:
	var none := _massif(func(_x: float, _y: float) -> bool: return false)
	if none == null:
		pending("no C# assembly")
		return
	_know(none, 0.0, 0.0, TILE)
	assert_false(none.Any(0.0, 0.0, TILE, TILE), "the usual rock's massif is left as it is")
	var n := _massif()
	_know(n, HALF - 2.0 * FEATHER, 0.0, 2.0 * FEATHER + 600.0)
	var climbs := 0
	var holds := 0
	for k in 60:
		var x := HALF - 50.0 * k + 200.0
		var d := (Vector3.UP + _east(n) * x / RADIUS).normalized()
		var mountain := smoothstep(0.0, 600.0, HALF - x)
		var on_foot: bool = n.Climbs(d, mountain)
		var on_crystals: bool = n.Holds(d)
		assert_false(on_foot and on_crystals, "%.0f m inside: blocks or crystals" % (HALF - x))
		if HALF - x > 0.0:
			assert_true(on_foot or on_crystals, "%.0f m inside: no bare ring between the plateau and its mountain" % (HALF - x))
		climbs += 1 if on_foot else 0
		holds += 1 if on_crystals else 0
		assert_false(n.Climbs(d, 1.0) and HALF - x < 200.0, "a plain or another mountain keeps its ground bare")
	assert_gt(climbs, 8)
	assert_gt(holds, 30)


func test_the_crystals_thin_out_in_the_usual_rock_around_the_corundum() -> void:
	var edge := func(x: float, _y: float) -> bool: return x < 1000.0
	var n := _massif(edge)
	if n == null:
		pending("no C# assembly")
		return
	var rock: RefCounted = load("res://scenes/planet/native/DmMassifNative.cs").new()
	rock.Configure(Vector3.UP, RADIUS, 3000.0, 4500.0, 50461)
	var tint := PackedFloat64Array()
	tint.resize(3 * 49)
	# How many corners its crystals have in 2 km of tiles, further and further from the edge.
	var counts: Array[int] = []
	for from: float in [-1024.0, 1536.0, 2304.0, 5120.0]:
		var count := 0
		for k in 8:
			var y := -1024.0 + TILE * k
			_know(n, from, y, TILE)
			var g := _grids(from, y, TILE)
			var arr: Array = n.BuildDrawnTile(rock, from, y, 64, 4.0, g[0], 7, from - 64.0, y - 64.0, 64.0, g[1], tint, Vector3(0.0, RADIUS, 0.0),
					16.0, 6.0)
			if not (arr[5] as Array).is_empty():
				var codes: PackedFloat32Array = arr[5][5]
				for c in range(3, codes.size(), 4):
					count += 1 if codes[c] >= 5000.0 and codes[c] < 13000.0 else 0
			if from < 1536.0:
				continue
			# Off the corundum the usual rock keeps its own relief, and only the crystals' colour comes into it.
			var plain: Array = rock.BuildDrawnTile(RADIUS, from, y, 64, 4.0, g[0], 7, from - 64.0, y - 64.0, 64.0, g[1], tint,
					Vector3(0.0, RADIUS, 0.0), 16.0, 6.0)
			assert_eq(arr[0], plain[0])
			var near := 0.0
			for c: Color in arr[3]:
				near = maxf(near, c.r)
			if from > 5000.0:
				assert_eq(near, 0.0, "nothing of it so far")
				assert_eq(arr[2], plain[2])
			else:
				assert_gt(near, 0.0)
		counts.append(count)
	assert_gt(counts[0], counts[1], str(counts))
	assert_gt(counts[1], counts[2], str(counts))
	assert_gt(counts[2], 0, str(counts))
	assert_eq(counts[3], 0, str(counts))


func test_a_crystal_in_the_usual_rock_is_the_same_whatever_was_read_before() -> void:
	var edge := func(x: float, _y: float) -> bool: return x < 1000.0
	var one := _massif(edge)
	if one == null:
		pending("no C# assembly")
		return
	var other := _massif(edge)
	var from := Vector3(0.0, RADIUS, 0.0)
	_collision(other, 1536.0 + 3.0 * TILE, -TILE, from)
	assert_eq(_collision(one, 1536.0, 0.0, from), _collision(other, 1536.0, 0.0, from))


func _east(n: RefCounted) -> Vector3:
	# The plane's east, found from Bounds: the way x grows.
	for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
		var b: PackedFloat64Array = n.Bounds(PackedVector3Array([(Vector3.UP + d * 1e-3).normalized()]))
		if b[0] > 1000.0:
			return d
	return Vector3.RIGHT


func test_a_drawn_tile_wears_the_plateau() -> void:
	var n := _massif()
	if n == null:
		pending("no C# assembly")
		return
	var rock: RefCounted = load("res://scenes/planet/native/DmMassifNative.cs").new()
	rock.Configure(Vector3.UP, RADIUS, 3000.0, 4500.0, 50461)
	for level: Array in DmFineField.LEVELS:
		var size: float = level[0]
		var pitch: float = level[1]
		var x0 := floorf(4000.0 / size) * size
		_know(n, x0, 0.0, size)
		var g := _grids(x0, 0.0, size)
		var tint := PackedFloat64Array()
		tint.resize(3 * 49)
		var origin := (Vector3.UP + _east(n) * x0 / RADIUS).normalized() * RADIUS
		var arr: Array = n.BuildDrawnTile(rock, x0, 0.0, 64, pitch, g[0], 7, x0 - size / 4.0, -size / 4.0, size / 4.0, g[1], tint, origin,
				8.0 + 2.0 * pitch, 6.0)
		assert_eq(arr.size(), 8)
		assert_eq((arr[2] as PackedInt32Array).size(), 0, "nothing of the usual rock")
		var mine: Array = arr[5]
		var verts: PackedVector3Array = mine[0]
		var norms: PackedVector3Array = mine[1]
		var idx: PackedInt32Array = mine[2]
		assert_eq(norms.size(), verts.size())
		assert_eq((mine[5] as PackedFloat32Array).size(), 4 * verts.size())
		assert_eq((mine[6] as PackedByteArray).size(), 4 * verts.size())
		assert_eq((arr[6] as PackedInt32Array)[0], 3, "the plateau's variant")
		# Every face looks the way its normals do: Godot's front is clockwise.
		var wrong := 0
		for t in range(0, idx.size(), 3):
			var code: float = (mine[5] as PackedFloat32Array)[4 * idx[t] + 3]
			if code < 5000.0 or code >= 13000.0:
				continue  # the ground between the crystals: its skirt hangs either way
			var f := (verts[idx[t + 2]] - verts[idx[t]]).cross(verts[idx[t + 1]] - verts[idx[t]])
			if f.length() > 0.01 and f.dot(norms[idx[t]]) < 0.0:
				wrong += 1
		assert_eq(wrong, 0, "%.0f m tile: %d of %d faces turned" % [size, wrong, idx.size() / 3])
