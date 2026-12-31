extends GutTest
## NovaSharesNative (C#) against its GDScript twin, the loop over PlanetChunk._nova_shares in nova_soft_weights: the
## same vertices, the same variants in the same order (the colours are summed in it), the same shares bit for bit.
## A differing bit would draw a seam between a chunk built by one and its neighbour read from a cache the other filled.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_shares_native.gd

const RADIUS := 6356000.0
const ROCKS := ["corundum_red", "basalt", "granite", "corundum_green"]


## A planet whose every tile holds the same zones, without a pack.
class ZonedPlanet:
	extends PlanetData
	var zones: Array = []

	func populate_zones_at(_nside: int, _ipix: int) -> Array:
		return zones


func after_each() -> void:
	PlanetChunk.use_native_nova_shares = true


func _zone(rock: String, outline: Array) -> Dictionary:
	var z := {"biome_type": "outcrop-plateau", "rock_type": rock, "coverage": "full" if outline.is_empty() else "polygon"}
	if not outline.is_empty():
		z["vertices"] = outline
		PlanetChunk.index_populate_zone(z)
	return z


## A body of one variant per rock, each with its transition width (m).
func _body() -> NovaBody:
	var b := NovaBody.new()
	var vs: Array[Dictionary] = [NovaBody._variant(1, NovaBody.DEFAULT_KEY, {})]
	for rock: String in ROCKS:
		var z := _zone(rock, [])
		vs.append(NovaBody._variant(vs.size() + 1, NovaBody.zone_key(z), z))
	b.variants = vs
	for v: Dictionary in vs:
		b._id_by_key[v.key] = v.id
	b._transition.clear()
	for v: Dictionary in vs:
		b._transition[v.id] = 40000.0 * int(v.id)
	b._transition_max = 40000.0 * vs.size()
	return b


## Winding zones over each other, some cut by a tile's box (an edge along a meridian or a parallel).
func _outlines(seed_value: int, center: Vector2) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out := []
	for shape in 9:
		var at := center + Vector2(rng.randf_range(-4.0, 4.0), rng.randf_range(-4.0, 4.0))
		var outline := []
		var count := 8 + shape * 30
		for k in count:
			var a := TAU * k / count
			var r := 2.0 + 0.9 * sin(a * (3 + shape % 4)) + rng.randf_range(-0.2, 0.2)
			outline.append([clampf(at.x + cos(a) * r, center.x - 3.5, center.x + 3.5),
					clampf(at.y + sin(a) * r, center.y - 3.0, center.y + 3.0)])
		out.append(outline)
	return out


func _both(data: PlanetData, nside: int, ipix: int, res: int) -> Array:
	var dirs: Array[PackedVector3Array] = []
	for row: Variant in HEALPix.get_pixel_grid(nside, ipix, res):
		dirs.append(PackedVector3Array(row))
	var entries := PlanetChunk.nova_entries(data.nova, data.populate_zones_at(nside, ipix))
	var vid := PackedInt32Array()
	for row in dirs:
		for d in row:
			vid.append(PlanetChunk.nova_variant_in(entries, d))
	var pitch := HEALPix.pixel_side_length(nside, RADIUS) / res
	var out := []
	for native: bool in [false, true]:
		PlanetChunk.use_native_nova_shares = native
		out.append(PlanetChunk.nova_soft_weights(data, vid, dirs, res, pitch, nside, ipix))
	return out


func _check_same(gd: Dictionary, cs: Dictionary, what: String) -> void:
	assert_eq(cs.keys(), gd.keys(), "%s: the same vertices" % what)
	var off := 0
	for i: int in gd:
		var a: Dictionary = gd[i]
		var b: Dictionary = cs.get(i, {})
		if a.keys() != b.keys() or a.values() != b.values():
			off += 1
	assert_eq(off, 0, "%s: the same variants and shares, in the same order" % what)


func test_the_assembly_has_the_twin() -> void:
	assert_true(PlanetChunk._new_nova_shares() != null,
			"NovaSharesNative.cs must load, or every frontier runs the GDScript")


func test_the_shares_are_the_gdscript_ones_bit_for_bit() -> void:
	var mixed := 0
	for k in 6:
		var nside: int = [4, 8, 16][k % 3]
		var ipix: int = [100, 301, 1777][k % 3]
		var ll := HEALPix.vec2lonlat(HEALPix.pix2vec_nest(nside, ipix))
		var data := ZonedPlanet.new()
		data.radius = RADIUS
		data.export_nside = 1024
		data.nova = _body()
		for outline: Array in _outlines(k + 1, ll):
			data.zones.append(_zone(ROCKS[data.zones.size() % ROCKS.size()], outline))
		if k >= 3:
			data.zones.append(_zone(ROCKS[k % ROCKS.size()], []))  # and one that covers the rest
		var got := _both(data, nside, ipix, 24)
		mixed += (got[0] as Dictionary).size()
		_check_same(got[0], got[1], "chunk hp_n%d_p%d" % [nside, ipix])
	assert_gt(mixed, 500, "and many vertices stand on a frontier")


func test_a_chunk_of_one_variant_does_its_edge_rows_alone() -> void:
	var nside := 16
	var ipix := 1777
	var ll := HEALPix.vec2lonlat(HEALPix.pix2vec_nest(nside, ipix))
	var data := ZonedPlanet.new()
	data.radius = RADIUS
	data.export_nside = 1024
	data.nova = _body()
	data.nova._transition[1] = 80000.0  # the bare ground's reach: a dozen rows of this grid
	# A zone past the chunk's corner only: no vertex in it, the rows near the edge reach it.
	var corner := HEALPix.vec2lonlat(HEALPix.get_pixel_corners(nside, ipix)[1])
	var out := corner + (corner - ll) * 0.55
	data.zones = [_zone(ROCKS[0], [[out.x - 1.0, out.y - 1.0], [out.x + 1.0, out.y - 1.0], [out.x + 1.0, out.y + 1.0],
			[out.x - 1.0, out.y + 1.0]])]
	var got := _both(data, nside, ipix, 48)
	assert_gt((got[0] as Dictionary).size(), 0, "the zone outside is in reach of the edge")
	_check_same(got[0], got[1], "one variant")


## The ground of a chunk cut in two by a straight frontier: the relief is gone on the line, whole past RELIEF_FADE_M, the
## same in both languages, on the players' body and on the server's (PlanetData.nova_relief).
func test_the_relief_fades_out_on_a_frontier() -> void:
	var nside := 1024
	var ipix := 7345678
	var res := 32
	var ll := HEALPix.vec2lonlat(HEALPix.pix2vec_nest(nside, ipix))
	var data := ZonedPlanet.new()
	data.radius = RADIUS
	data.export_nside = 1024
	data.nova = _body()
	data.zones = [_zone(ROCKS[0], [[ll.x - 3.0, ll.y - 3.0], [ll.x, ll.y - 3.0], [ll.x, ll.y + 3.0], [ll.x - 3.0, ll.y + 3.0]]),
			_zone(ROCKS[1], [])]
	var bd := BiomeDefinition.new()
	bd.relief_min_m = -2.0
	bd.relief_max_m = 6.0
	bd.relief_wavelength_m = 1000.0
	var dirs: Array[PackedVector3Array] = []
	for row: Variant in HEALPix.get_pixel_grid(nside, ipix, res):
		dirs.append(PackedVector3Array(row))
	var pitch := HEALPix.pixel_side_length(nside, RADIUS) / res
	var one_biome := PlanetChunk.relief_fades(data, [bd], dirs, res, pitch, nside, ipix)
	assert_eq(Array(one_biome).filter(func(f: float) -> bool: return f < 0.999).size(), 0, "two rocks of one biome: the same waves")
	data.nova.variants[2]["biome_type"] = "aride_desert-dusty_plain"
	var fades := []
	for native: bool in [false, true]:
		PlanetChunk.use_native_nova_shares = native
		fades.append(PlanetChunk.relief_fades(data, [bd], dirs, res, pitch, nside, ipix))
	data.nova_relief = data.nova
	data.nova = null
	fades.append(PlanetChunk.relief_fades(data, [bd], dirs, res, pitch, nside, ipix))
	assert_eq(PlanetChunk.relief_fades_at(data, dirs, res), fades[0], "the same read without a chunk, as the sea's depths are")
	assert_eq(fades[1], fades[0], "the C# twin's")
	assert_eq(fades[2], fades[0], "the server's")
	var m_per_deg := RADIUS * PI / 180.0 * cos(deg_to_rad(ll.y))
	var near := 0
	var far := 0
	var wrong := 0
	var flat := PlanetChunk.flat_dirs(dirs)
	for i in flat.size():
		var away := absf(HEALPix.vec2lonlat(flat[i]).x - ll.x) * m_per_deg
		var fade: float = fades[0][i]
		if away < 0.02 * PlanetChunk.RELIEF_FADE_M:
			near += 1
			wrong += int(fade > 0.05)
		elif away > 1.05 * PlanetChunk.RELIEF_FADE_M:
			far += 1
			wrong += int(fade < 1.0)
	assert_gt(near, 0, "vertices on the line")
	assert_gt(far, 100, "and far from it")
	assert_eq(wrong, 0, "no relief on the line, all of it away from it")
	assert_true(PlanetChunk.relief_fades(data, [], dirs, res, pitch, nside, ipix).is_empty(), "nothing to fade, nothing asked")


## At a frontier a rock keeps its own colour next to a ground that takes nothing of the vertices' (NovaBody.rock_share), and
## two rocks meet half and half from both sides.
func test_a_ground_with_its_own_colour_does_not_stain_the_rock_beside_it() -> void:
	var data := ZonedPlanet.new()
	data.radius = RADIUS
	data.nova = _body()
	var dirs: Array[PackedVector3Array] = [PackedVector3Array([Vector3(0.6, 0.0, 0.8), Vector3(0.6, 0.0, 0.8)])]
	var red := RockCatalogue.tint(dirs[0][0], RADIUS, ROCKS[0], Color.WHITE)
	var ochre := Color(0.8, 0.5, 0.2)
	data.nova.rock_share = {2: 1.0, 3: 0.0}
	var colors := PackedColorArray([ochre, ochre])
	PlanetChunk.nova_blend_colors(data, colors, {0: {3: 0.8, 2: 0.2}}, PackedInt32Array([3, 3]), dirs, 1)
	assert_true(colors[0].is_equal_approx(red), "the rock's own colour, however little of it")
	assert_eq(colors[1], PackedColorArray([ochre])[0], "a vertex off the frontier is left alone")
	data.nova.rock_share = {}
	var sides := PackedColorArray([ochre, Color.BLACK])
	PlanetChunk.nova_blend_colors(data, sides, {0: {5: 0.5, 2: 0.5}, 1: {2: 0.5, 5: 0.5}}, PackedInt32Array([5, 2]), dirs, 1)
	assert_true(sides[0].is_equal_approx(sides[1]), "no step on the line between two rocks")


## Every tile a sample can fall in is asked for, wherever the chunk lies in its own (the poles and the edges of the base
## faces included).
func test_no_sample_falls_out_of_the_tiles_within_reach() -> void:
	var data := ZonedPlanet.new()
	data.radius = RADIUS
	data.export_nside = 1024
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var missed := 0
	var alone := 0
	for k in 3000:
		var nside: int = [2048, 4096, 8192][k % 3]
		var ipix := rng.randi_range(0, 12 * nside * nside - 1) if k % 4 else HEALPix.vec2pix_nest(nside,
				Vector3(rng.randf_range(-0.02, 0.02), 1.0 if k % 8 else -1.0, rng.randf_range(-0.02, 0.02)).normalized())
		if k % 4 == 1:
			@warning_ignore("integer_division")
			ipix = rng.randi_range(0, 11) * nside * nside + HEALPix.xy2nest(rng.randi_range(0, nside - 1), [0, nside - 1][k % 8 / 4])
		var reach: float = [300.0, 1200.0, 4000.0][k % 7 % 3]
		var tiles := PlanetChunk.nova_tiles_within(data, nside, ipix, reach)
		alone += int(tiles.size() == 1)
		var level := PlanetChunk.nova_zone_level(data, nside)
		for corner: Vector3 in HEALPix.get_pixel_corners(nside, ipix):
			var side := corner.cross(Vector3.RIGHT).normalized()
			for a in 8:
				var s := (corner + side.rotated(corner, a * TAU / 8.0) * (0.99 * reach / RADIUS)).normalized()
				missed += int(not tiles.has(HEALPix.vec2pix_nest(level, s)))
	assert_eq(missed, 0, "samples out of the tiles handed over")
	assert_gt(alone, 200, "and a chunk well inside its tile asks for it alone")
