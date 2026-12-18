extends GutTest
## NovaSharesNative (C#) against its GDScript twin, the loop over PlanetChunk._nova_shares in nova_soft_weights: the
## same vertices, the same variants in the same order (the colours are summed in it), the same shares bit for bit.
## A differing bit would draw a seam between a chunk built by one and its neighbour read from a cache the other filled.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_shares_native.gd

const RADIUS := 6356000.0
const ROCKS := ["corundum_red", "basalt", "granite", "limestone"]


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
