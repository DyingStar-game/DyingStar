extends GutTest

## HEALPix.get_neighbors_nest against the GEOMETRY of the sphere, not against another copy of a neighbour table.
##
## The truth: a pixel's corners are points of the sphere. After Gorski et al. 2005, corner (x, y) of base face f
## (x, y integers in 0..nside) lies on ring jr = JRLL[f]·nside − x − y at azimuth kp·π/(4·nr), kp = JPLL[f]·nr + x − y,
## nr = min(jr, nside, 4·nside − jr): (jr, kp mod 8·nr) names that point exactly, whichever face it is computed from.
## Two pixels are neighbours when they share an edge (two corners) or a corner. "E" (x + 1) is the other pixel holding
## corners (x+1, y) and (x+1, y+1); "NE" the one touching corner (x+1, y+1) without sharing an edge — none at the 8
## vertices where only 3 base faces meet: those 24 corner pixels have 7 neighbours and expect -1.
##
## Before 2026-11-26 _get_cross_face_neighbor was wrong for 447 of the 528 cross-face links at nside 4.
##
## Run:
##   godot --resolution 320x180 --path . -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_healpix_neighbors.gd -gexit

const JRLL: Array[int] = [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4]
const JPLL: Array[int] = [1, 3, 5, 7, 0, 2, 4, 6, 1, 3, 5, 7]
## Game names, face-local axes: [name, dx, dy].
const DIRS: Array = [["N", 0, 1], ["NE", 1, 1], ["E", 1, 0], ["SE", 1, -1], ["S", 0, -1], ["SW", -1, -1],
		["W", -1, 0], ["NW", -1, 1]]
## Edge name -> its two corners (offsets from the pixel's (x, y)); corner name -> its offset and the two edges at it.
const EDGES: Dictionary = {"N": [Vector2i(0, 1), Vector2i(1, 1)], "E": [Vector2i(1, 0), Vector2i(1, 1)],
		"S": [Vector2i(0, 0), Vector2i(1, 0)], "W": [Vector2i(0, 0), Vector2i(0, 1)]}
const CORNERS: Dictionary = {"NE": [Vector2i(1, 1), "N", "E"], "SE": [Vector2i(1, 0), "S", "E"],
		"SW": [Vector2i(0, 0), "S", "W"], "NW": [Vector2i(0, 1), "N", "W"]}


# --------------------------------------------------------------------------- the geometric truth

static func _hp_corner_key(ns: int, f: int, x: int, y: int) -> int:
	var jr: int = JRLL[f] * ns - x - y
	var nr: int = mini(jr, mini(ns, 4 * ns - jr))
	if nr == 0:
		return jr << 24
	return (jr << 24) | posmod(JPLL[f] * nr + x - y, 8 * nr)


static func _hp_xyf(ns: int, p: int) -> Vector3i:
	var npface := ns * ns
	@warning_ignore("integer_division")
	var f: int = p / npface
	var xy := HEALPix.nest2xy(p % npface)
	return Vector3i(xy.x, xy.y, f)


static func _hp_pix(ns: int, x: int, y: int, f: int) -> int:
	return f * ns * ns + HEALPix.xy2nest(x, y)


## Every pixel touching the corner of [param key], found face by face (the key solved back for x + y and x − y).
static func _hp_pixels_at(ns: int, key: int) -> Array:
	var jr: int = key >> 24
	var kp: int = key & 0xFFFFFF
	var nr: int = mini(jr, mini(ns, 4 * ns - jr))
	var out: Array = []
	for f in 12:
		var s: int = JRLL[f] * ns - jr
		if s < 0 or s > 2 * ns:
			continue
		var cands: Array = [0]
		if nr > 0:
			cands = []
			for m in range(-3, 4):
				cands.append(kp - JPLL[f] * nr + m * 8 * nr)
		for d: int in cands:
			if posmod(s + d, 2) != 0:
				continue
			@warning_ignore("integer_division")
			var x: int = (s + d) / 2
			@warning_ignore("integer_division")
			var y: int = (s - d) / 2
			if x < 0 or x > ns or y < 0 or y > ns or _hp_corner_key(ns, f, x, y) != key:
				continue
			for px in [x - 1, x]:
				for py in [y - 1, y]:
					if px >= 0 and px < ns and py >= 0 and py < ns:
						var q := _hp_pix(ns, px, py, f)
						if not out.has(q):
							out.append(q)
	return out


static func _hp_common(a: Array, b: Array, skip: Array) -> Array:
	var out: Array = []
	for q in a:
		if b.has(q) and not skip.has(q):
			out.append(q)
	return out


## The 8 neighbours of [param p] by geometry. [param at] maps a corner key to the pixels touching it (a table built
## once for the whole level, or _pixels_at for one pixel at a time).
static func _hp_truth(ns: int, p: int, at: Callable) -> Dictionary:
	var c := _hp_xyf(ns, p)
	var out := {}
	for name: String in EDGES:
		var k0 := _hp_corner_key(ns, c.z, c.x + EDGES[name][0].x, c.y + EDGES[name][0].y)
		var k1 := _hp_corner_key(ns, c.z, c.x + EDGES[name][1].x, c.y + EDGES[name][1].y)
		var s := _hp_common(at.call(k0), at.call(k1), [p])
		out[name] = s[0] if s.size() == 1 else -2  # -2: the geometry itself broke (never expected)
	for name: String in CORNERS:
		var o: Vector2i = CORNERS[name][0]
		var rest: Array = []
		for q in at.call(_hp_corner_key(ns, c.z, c.x + o.x, c.y + o.y)):
			if q != p and q != out[CORNERS[name][1]] and q != out[CORNERS[name][2]]:
				rest.append(q)
		out[name] = rest[0] if rest.size() == 1 else (-1 if rest.is_empty() else -2)
	return out


static func _hp_level_table(ns: int) -> Dictionary:
	var by_key := {}
	for p in 12 * ns * ns:
		var c := _hp_xyf(ns, p)
		for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
			var k := _hp_corner_key(ns, c.z, c.x + o.x, c.y + o.y)
			if not by_key.has(k):
				by_key[k] = []
			by_key[k].append(p)
	return by_key


## [wrong neighbours, pixels with 7 neighbours, missing neighbours, first wrong] over [param pixels] at [param ns].
func _hp_check(ns: int, pixels: Array, at: Callable) -> Array:
	var wrong := 0
	var seven := 0
	var missing := 0
	var first := ""
	for p: int in pixels:
		var want := _hp_truth(ns, p, at)
		var got := HEALPix.get_neighbors_nest(ns, p)
		var holes := 0
		for d: Array in DIRS:
			var name: String = d[0]
			if int(want[name]) == -1:
				holes += 1
			if int(got.get(name, -3)) != int(want[name]):
				wrong += 1
				if first == "":
					var c := _hp_xyf(ns, p)
					first = "n%d pixel %d (face %d, x %d, y %d) %s: got %d, geometry %d" % [ns, p, c.z, c.x, c.y,
							name, int(got.get(name, -3)), int(want[name])]
		missing += holes
		seven += 1 if holes > 0 else 0
	return [wrong, seven, missing, first]


# --------------------------------------------------------------------------- tests

func test_every_neighbour_of_every_pixel_matches_the_geometry() -> void:
	for ns: int in [1, 2, 4, 8, 64]:
		var table := _hp_level_table(ns)
		var at := func(k: int) -> Array: return table.get(k, [])
		var all: Array = range(12 * ns * ns)
		var got := _hp_check(ns, all, at)
		assert_eq(int(got[0]), 0, "n%d: every one of the 8 x %d neighbours right (%s)" % [ns, all.size(), got[3]])
		# nside 1: every base pixel has two corners on a 3-face vertex (6 neighbours); above, 24 pixels have 7.
		assert_eq(int(got[2]), 24, "n%d: 24 neighbours that do not exist (8 vertices of 3 faces x 3)" % ns)
		assert_eq(int(got[1]), 12 if ns == 1 else 24, "n%d: pixels short of a neighbour" % ns)
		gut.p("n%d: %d pixels, 8 neighbours each, %d wrong; %d pixels with a missing diagonal" % [ns, all.size(),
				int(got[0]), int(got[1])])


## The per-pixel truth (used for the big levels) agrees with the level-wide one.
func test_the_local_truth_matches_the_level_table() -> void:
	for ns: int in [1, 2, 4, 8]:
		var table := _hp_level_table(ns)
		var at := func(k: int) -> Array: return table.get(k, [])
		var local := func(k: int) -> Array: return _hp_pixels_at(ns, k)
		for p in 12 * ns * ns:
			var a := _hp_truth(ns, p, at)
			var b := _hp_truth(ns, p, local)
			for d: Array in DIRS:
				if int(a[d[0]]) != int(b[d[0]]):
					fail_test("n%d pixel %d %s: table %d, local %d" % [ns, p, d[0], int(a[d[0]]), int(b[d[0]])])
					return
	pass_test("the per-pixel corner search gives the level table's answer at n1..n8")


## n8192 and n16384 (indices past 2^31 at n16384): every corner pixel of every face, the pixels next to the corners,
## the middle of every edge, random edge and interior pixels.
func test_spot_checks_at_n8192_and_n16384() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261126
	for ns: int in [8192, 16384]:
		var pixels: Array = []
		for f in 12:
			for t: int in [0, 1, ns / 2 - 1, ns / 2, ns - 2, ns - 1]:
				for xy: Vector2i in [Vector2i(t, 0), Vector2i(t, ns - 1), Vector2i(0, t), Vector2i(ns - 1, t)]:
					pixels.append(_hp_pix(ns, xy.x, xy.y, f))
			for i in 12:
				var t := rng.randi_range(0, ns - 1)
				pixels.append(_hp_pix(ns, [t, t, 0, ns - 1][i % 4], [0, ns - 1, t, t][i % 4], f))
			for i in 4:
				pixels.append(_hp_pix(ns, rng.randi_range(1, ns - 2), rng.randi_range(1, ns - 2), f))
		var unique := {}
		for p: int in pixels:
			unique[p] = true
		pixels = unique.keys()
		var at := func(k: int) -> Array: return _hp_pixels_at(ns, k)
		var got := _hp_check(ns, pixels, at)
		assert_eq(int(got[0]), 0, "n%d: %d pixels checked, 8 neighbours each (%s)" % [ns, pixels.size(), got[3]])
		assert_eq(int(got[1]), 24, "n%d: the 24 pixels at a 3-face vertex have 7 neighbours" % ns)
		gut.p("n%d: %d pixels checked (corners, edges, interior), %d neighbours wrong, %d with 7 neighbours" % [ns,
				pixels.size(), int(got[0]), int(got[1])])


## The 7-neighbour pixels are exactly those touching a vertex where 3 base faces meet (z = ±2/3, φ = k·90°).
func test_seven_neighbour_pixels_sit_at_the_three_face_vertices() -> void:
	var ns := 16
	for p in 12 * ns * ns:
		var nb := HEALPix.get_neighbors_nest(ns, p)
		for d: Array in DIRS:
			if int(nb[d[0]]) != -1:
				continue
			var c := _hp_xyf(ns, p)
			var o: Vector2i = CORNERS[d[0]][0]
			var v := HEALPix._face_xy_to_vec(c.z, float(c.x + o.x), float(c.y + o.y), ns)
			var ll := HEALPix.vec2lonlat(v)
			assert_almost_eq(absf(v.y), 2.0 / 3.0, 1e-9, "n16 pixel %d %s: missing corner at |z| = 2/3" % [p, d[0]])
			var m := fposmod(ll.x, 90.0)
			assert_almost_eq(minf(m, 90.0 - m), 0.0, 1e-6, "n16 pixel %d %s: at a multiple of 90 deg" % [p, d[0]])


## Named cases at the junctions: equatorial -> polar, polar -> polar (axes swap), the poles, the equatorial 4-face
## vertices — the ones the old table got wrong (diag_voisins_tuiles.py: n4 79 NW was 13 on face 0).
func test_face_junctions_by_name() -> void:
	var nb := HEALPix.get_neighbors_nest(4, 79)            # face 4, (3, 3): its N corner is a 3-face vertex
	assert_eq(int(nb["NW"]), 52, "n4 79 NW is on face 3 (was 13, face 0)")
	assert_eq(int(nb["N"]), 53, "n4 79 N is on face 3")
	assert_eq(int(nb["E"]), 10, "n4 79 E is on face 0")
	assert_eq(int(nb["NE"]), -1, "n4 79 NE: 3-face vertex, no pixel")
	nb = HEALPix.get_neighbors_nest(4, 15)                 # face 0, (3, 3): at the north pole
	assert_eq(int(nb["NE"]), 47, "across the pole: face 2's pole pixel")
	assert_eq(int(nb["E"]), 31, "face 1's pole pixel, axes swapped")
	assert_eq(int(nb["N"]), 63, "face 3's pole pixel, axes swapped")
	assert_eq(int(nb["SE"]), 30, "along face 1's edge")
	nb = HEALPix.get_neighbors_nest(4, 160)                # face 10, (0, 0): at the south pole
	assert_eq(int(nb["SW"]), 128, "across the south pole: face 8's pole pixel")
	assert_eq(int(nb["S"]), 176, "face 11's pole pixel")
	nb = HEALPix.get_neighbors_nest(4, 143)                # face 8, (3, 3): equatorial vertex of 4 faces
	assert_eq(int(nb["NE"]), 0, "across the 4-face vertex at (45 E, 0): face 0's corner pixel")
	assert_eq(int(nb["N"]), 69, "face 4")
	assert_eq(int(nb["E"]), 90, "face 5")
	nb = HEALPix.get_neighbors_nest(4, 64)                 # face 4, (0, 0): its S corner is a 3-face vertex
	assert_eq(int(nb["SW"]), -1, "n4 64 SW: 3-face vertex, no pixel")
	assert_eq(int(nb["W"]), 181, "face 11")
	assert_eq(int(nb["S"]), 138, "face 8")


## A is B's neighbour exactly when B is A's.
func test_neighbourhood_is_symmetric() -> void:
	for ns: int in [1, 2, 4, 32]:
		for p in 12 * ns * ns:
			for q in HEALPix.get_neighbors_nest(ns, p).values():
				if int(q) >= 0 and not HEALPix.get_neighbors_nest(ns, int(q)).values().has(p):
					fail_test("n%d: %d is a neighbour of %d but not the reverse" % [ns, int(q), p])
					return
	pass_test("symmetric at n1, n2, n4, n32")


## A tile's texel one step outside it, mapped into the neighbour tile with neighbor_axis_bits, is the fine-level
## neighbour pixel: the texel grid of tiles at nside n with w x w texels is the pixel grid of nside n·w.
func test_neighbour_texel_is_the_fine_level_neighbour() -> void:
	var ns := 4
	var w := 8
	var fine := ns * w
	for p in 12 * ns * ns:
		var c := _hp_xyf(ns, p)
		if c.x > 0 and c.x < ns - 1 and c.y > 0 and c.y < ns - 1:
			continue
		var nb := HEALPix.get_neighbors_nest(ns, p)
		for d: Array in DIRS:
			var tile_nb := int(nb[d[0]])
			if tile_nb < 0:
				continue
			var dx: int = d[1]
			var dy: int = d[2]
			# every texel of the tile's rim whose step (dx, dy) leaves the tile into that neighbour
			for t in w:
				var px: int = (w - 1 if dx > 0 else (0 if dx < 0 else t))
				var py: int = (w - 1 if dy > 0 else (0 if dy < 0 else t))
				var ox := px + dx
				var oy := py + dy
				var nbx := ox - w if ox >= w else (ox + w if ox < 0 else ox)
				var nby := oy - w if oy >= w else (oy + w if oy < 0 else oy)
				var bits := HEALPix.neighbor_axis_bits(ns, p, dx, dy)
				var tex := HEALPix.turn_texel(bits, nbx, nby, w)
				var nc := _hp_xyf(ns, tile_nb)
				var got := _hp_pix(fine, nc.x * w + tex.x, nc.y * w + tex.y, nc.z)
				var fine_p := _hp_pix(fine, c.x * w + px, c.y * w + py, c.z)
				var want := int(HEALPix.get_neighbors_nest(fine, fine_p)[d[0]])
				if got != want:
					fail_test("n%d tile %d %s texel (%d, %d): mapped to fine %d, fine neighbour %d" % [ns, p, d[0],
							px, py, got, want])
					return
	pass_test("every rim texel of every face-border tile maps onto the fine-level neighbour")
