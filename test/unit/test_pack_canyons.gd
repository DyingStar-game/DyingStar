extends GutTest
## The canyon lines of the terrain-modifier pack (kind 13, CanyonLines): record
## decoding, the abscissa of a piece's vertices, stitching, the class filter, the free ends and their taper, the
## profile across a line, the registry's tile choice, "no canyon part, nothing changes", and the sampler's C# and
## GDScript halves bit for bit with a registered tile. The stage 1 / 2 tests check the plain staircase (relief off,
## _set_for); the stage 3 tests at the end check the relief the game draws (CanyonLines.RELIEF, _relief_for).
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_pack_canyons.gd -gexit

const ModifierPackScript := preload("res://scenes/planet/modifier_pack.gd")
const Lines := preload("res://scenes/planet/canyon/canyon_lines.gd")
const PlanetDataScript := preload("res://scenes/planet/planet_data.gd")
const R := 6356000.0
const MPD := R * PI / 180.0
## A spot of Tarsis 3's regional canyon R045 (97.308 E, 9.682 S): any latitude would do.
const LON := 97.30832
const LAT := -9.68155

## The string table of the synthetic tiles (the pack manifest's "strings").
const STRINGS := ["canyon", "depth", "width_top", "width_bottom", "profile", "staircase", "u", "along_start_m",
		"along_end_m", "line_length_m", "name", "R045", "height", "shape", "straight", "cliff"]


func _ll(x: float, y: float) -> Vector2:
	return Vector2(LON + x / (MPD * cos(deg_to_rad(LAT))), LAT + y / MPD)


func _dir(x: float, y: float) -> Vector3:
	var p := _ll(x, y)
	return HEALPix.lonlat2vec(p.x, p.y)


# ── The reference writer: kind-13 records as export/planet/canyons.py writes them (dsmp.pack_populate) ──────────────

func _put_u16(b: PackedByteArray, v: int) -> void:
	var o := b.size()
	b.resize(o + 2)
	b.encode_u16(o, v)


func _put_u32(b: PackedByteArray, v: int) -> void:
	var o := b.size()
	b.resize(o + 4)
	b.encode_u32(o, v)


func _put_s32(b: PackedByteArray, v: int) -> void:
	var o := b.size()
	b.resize(o + 4)
	b.encode_s32(o, v)


func _put_f32(b: PackedByteArray, v: float) -> void:
	var o := b.size()
	b.resize(o + 4)
	b.encode_float(o, v)


func _prop_f32(b: PackedByteArray, key: int, v: float) -> void:
	_put_u16(b, key)
	b.append(0)
	b.append(0)
	_put_f32(b, v)


func _prop_sid(b: PackedByteArray, key: int, sid: int) -> void:
	_put_u16(b, key)
	b.append(1)
	b.append(0)
	_put_u32(b, sid)


## One record: line [param index], vertices [param pts] (lon / lat), abscissa a0..a1 of a line of [param length].
func _record(index: int, pts: PackedVector2Array, profile_sid: int, depth: float, wt: float, wb: float,
		a0: float, a1: float, length: float) -> PackedByteArray:
	var b := PackedByteArray()
	_put_u16(b, 0)                  # biome_type "canyon"
	b.append(ModifierPackScript.COVERAGE_PARTIAL)
	b.append(8)                     # prop_count
	_put_s32(b, index)
	_put_u16(b, pts.size())
	_put_u16(b, 0)                  # rank
	_prop_f32(b, 7, a0)
	_prop_f32(b, 8, a1)
	_prop_f32(b, 1, depth)
	_prop_f32(b, 9, length)
	_prop_sid(b, 10, 11)
	_prop_sid(b, 4, profile_sid)
	_prop_f32(b, 3, wb)
	_prop_f32(b, 2, wt)
	for p: Vector2 in pts:
		_put_s32(b, int(round(p.x * 1.0e7)))
		_put_s32(b, int(round(p.y * 1.0e7)))
	return b


func _tile(records: Array) -> PackedByteArray:
	var body := PackedByteArray()
	for r: PackedByteArray in records:
		body.append_array(r)
	var out := PackedByteArray()
	_put_u16(out, 1)                # tile_version
	_put_u16(out, 1)                # one kind
	out.append(ModifierPackScript.KIND_CANYON)
	out.append(0)
	_put_u16(out, records.size())
	_put_u32(out, body.size())
	out.append_array(body)
	return out


func _decoded(records: Array) -> Array:
	var pack = ModifierPackScript.new()
	pack._apply_manifest({"strings": STRINGS})
	return pack.decode_tile(_tile(records), MPD, ModifierPackScript.MASK_ALL | ModifierPackScript.MASK_CANYON)["canyon_lines"]


## A straight east-west line from x0 to x1 (m) through the spot, vertices every [param step] m.
func _line(x0: float, x1: float, step: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := int(round((x1 - x0) / step))
	for i in n + 1:
		out.append(_ll(x0 + i * step, 0.0))
	return out


# ── Decoding ────────────────────────────────────────────────────────────────────────────────────────────────────────

func test_kind_13_is_decoded_only_when_asked() -> void:
	var pack = ModifierPackScript.new()
	pack._apply_manifest({"strings": STRINGS})
	var raw := _tile([_record(3, _line(-2000, 2000, 1000), 5, 914, 4574, 1026, 1000, 5000, 20000)])
	assert_eq((pack.decode_tile(raw, MPD)["canyon_lines"] as Array).size(), 0, "MASK_ALL leaves kind 13 out")
	var recs: Array = pack.decode_tile(raw, MPD, ModifierPackScript.MASK_CANYON)["canyon_lines"]
	assert_eq(recs.size(), 1, "MASK_CANYON reads it")
	var r: Dictionary = recs[0]
	assert_eq(int(r["biome_index"]), 3, "the line's index, the stitching key")
	assert_eq(str(r["profile"]), "staircase")
	assert_almost_eq(float(r["depth"]), 914.0, 1e-3)
	assert_almost_eq(float(r["width_top"]), 4574.0, 1e-3)
	assert_almost_eq(float(r["along_start_m"]), 1000.0, 1e-3)
	assert_almost_eq(float(r["line_length_m"]), 20000.0, 1e-3)
	assert_eq((r["polygon"] as PackedVector2Array).size(), 5, "the open polyline's vertices")
	assert_eq(ModifierPackScript.kind_name(ModifierPackScript.KIND_CANYON), "canyon", "the manifest's name")


func test_vertex_along_runs_from_start_to_end() -> void:
	var pts := _line(-3000, 3000, 1000)
	var al := Lines.vertex_along(pts, 1200.0, 7300.0, MPD)
	assert_eq(al.size(), pts.size())
	assert_eq(al[0], 1200.0, "the piece's first vertex at along_start_m")
	assert_eq(al[al.size() - 1], 7300.0, "its last at along_end_m")
	for i in range(1, al.size()):
		assert_almost_eq(al[i] - al[i - 1], (7300.0 - 1200.0) / 6.0, 1e-3, "evenly spaced vertices, even steps")


func test_stitch_joins_touching_pieces_only() -> void:
	var a := _record(5, _line(-4000, 0, 1000), 5, 600, 3000, 300, 0, 4000, 12000)
	var b := _record(5, _line(0, 4000, 1000), 5, 600, 3000, 300, 4000, 8000, 12000)
	var lines := Lines.lines_from_records(_decoded([b, a]), MPD)
	assert_eq(lines.size(), 1, "two pieces meeting at a vertex and an abscissa are one line")
	assert_eq((lines[0]["points"] as PackedVector2Array).size(), 9, "their vertices, the shared one once")
	assert_eq((lines[0]["along"] as PackedFloat64Array)[8], 8000.0)
	var c := _record(5, _line(6000, 9000, 1000), 5, 600, 3000, 300, 9000, 12000, 12000)
	assert_eq(Lines.lines_from_records(_decoded([a, c]), MPD).size(), 2, "a gap between them: two lines")


func test_only_the_regional_staircase_class_is_carved() -> void:
	var pts := _line(-2000, 2000, 1000)
	var recs := _decoded([_record(1, pts, 5, 600, 3000, 300, 0, 4000, 4000),
			_record(2, pts, 6, 600, 3000, 300, 0, 4000, 4000),           # u
			_record(3, pts, 5, 300, 900, 60, 0, 4000, 4000),             # narrower than 1 km
			_record(4, pts, 5, 3000, 120000, 60000, 0, 4000, 4000)])     # a giant trough
	var lines := Lines.lines_from_records(recs, MPD)
	assert_eq(lines.size(), 1, "staircase 1-8 km only")
	assert_eq(int(lines[0]["id"]), 1)
	var deep := Lines.lines_from_records(_decoded([_record(7, pts, 5, 2500, 7000, 600, 0, 4000, 4000)]), MPD)
	assert_eq(float(deep[0]["depth"]), 2500.0, "no depth cap: the stack repeats")
	assert_eq(str(deep[0]["stack"]), Lines.DEFAULT_STACK, "the default stack")


func test_skip_box_keeps_hand_made_ground() -> void:
	var recs := _decoded([_record(1, _line(-2000, 2000, 1000), 5, 600, 3000, 300, 0, 4000, 4000)])
	var lo := _ll(-500, -500)
	var hi := _ll(500, 500)
	var box := PackedFloat64Array([lo.x, lo.y, hi.x, hi.y])
	assert_eq(Lines.lines_from_records(recs, MPD, box).size(), 0, "a line through the skip box is left out")
	var far := PackedFloat64Array([lo.x + 1.0, lo.y, hi.x + 1.0, hi.y])
	assert_eq(Lines.lines_from_records(recs, MPD, far).size(), 1, "one elsewhere is kept")


func test_free_ends_and_their_taper() -> void:
	# A trunk reach ending where the next one starts (shared vertex), and a tributary ending on the trunk.
	var reach1 := _record(1, _line(-8000, 0, 1000), 5, 800, 4000, 800, 0, 8000, 8000)
	var reach2 := _record(2, _line(0, 8000, 1000), 5, 900, 4600, 900, 0, 8000, 8000)
	var lines := Lines.lines_from_records(_decoded([reach1, reach2]), MPD)
	assert_eq(lines.size(), 2)
	var e1 := Lines.free_ends(lines[0], lines)
	var e2 := Lines.free_ends(lines[1], lines)
	assert_eq(e1, [true, false], "reach 1: a free head, its mouth continues as reach 2")
	assert_eq(e2, [false, true], "reach 2: its head is reach 1's mouth, a free mouth")
	assert_eq(Lines.depth_share(5000.0, 8000.0, 2000.0, true, true), 1.0, "full depth away from the ends")
	assert_almost_eq(Lines.depth_share(0.0, 8000.0, 2000.0, true, false), Lines.HEAD_SHARE, 1e-12, "an amphitheatre head")
	assert_eq(Lines.depth_share(8000.0, 8000.0, 2000.0, false, true), 0.0, "the mouth opens onto the ground")
	assert_eq(Lines.depth_share(0.0, 8000.0, 2000.0, false, false), 1.0, "a joined end keeps its depth")
	# A piece that does not hold the line's end (abscissa > 0) has no free head.
	var mid := Lines.lines_from_records(_decoded([_record(9, _line(0, 4000, 1000), 5, 600, 3000, 300, 2000, 6000, 9000)]),
			MPD)
	assert_eq(Lines.free_ends(mid[0], mid), [false, false])


## The plain staircase of stages 1 and 2 (no relief): its exact invariants.
func _set_for(records: Array) -> RefCounted:
	var s: RefCounted = Lines.build_set(Lines.lines_from_records(_decoded(records), MPD), MPD, [], {})
	assert_true(s != null, "the set builds (C# assembly usable)")
	return s


## The set as the game builds it (CanyonLines.RELIEF).
func _relief_for(records: Array) -> RefCounted:
	var s: RefCounted = Lines.build_set(Lines.lines_from_records(_decoded(records), MPD), MPD)
	assert_true(s != null and bool(s.ReliefOn()), "the set builds with its relief")
	return s


func test_profile_across_a_line() -> void:
	# R045's fields: 914 m deep, 4 574 m rim to rim, 1 026 m of floor; a line 40 km long, the spot in its middle.
	var s := _set_for([_record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)])
	if s == null:
		return
	assert_almost_eq(float(s.Offset(_dir(0, 0), 0.0, 0.0)), -914.0, 1e-6, "the floor on the axis, depth below the ground")
	# The walls wander by up to PLAN_NOISE_MAX_M: the flat floor and the untouched plateau are tested clear of it.
	var wander := Lines.PLAN_NOISE_MAX_M
	assert_almost_eq(float(s.Offset(_dir(0, 513 - wander - 5), 0.0, 0.0)), -914.0, 1e-6, "flat to the floor's half-width")
	assert_eq(float(s.Offset(_dir(0, 2287 + wander + 5), 0.0, 0.0)), 0.0, "past the rim: the ground untouched")
	assert_eq(float(s.Offset(_dir(0, -2287 - wander - 5), 0.0, 0.0)), 0.0, "on both sides")
	var prev := -914.0
	var steep := 0.0
	for i in 2200:
		var y := 513.0 - wander + i * 1.0
		var z := float(s.Offset(_dir(0, y), 0.0, 0.0))
		assert_true(z <= 0.0, "never raises the ground")
		assert_true(z >= prev - 1e-6, "never goes down outward (y %.0f)" % y)
		steep = maxf(steep, z - prev)
		prev = z
	assert_true(steep > tan(deg_to_rad(70.0)), "cliffs in the wall (%.1f deg)" % rad_to_deg(atan(steep)))
	assert_almost_eq(prev, 0.0, 0.5, "the wall reaches the ground at the rim")
	for i in 60:
		var d := _dir(0, i * 40.0)
		assert_true(float(s.Offset(d, 0.0, 200.0)) <= float(s.Offset(d, 0.0, 0.0)) + 1e-9,
				"a coarse grid sees the canyon at least as deep")


func test_free_mouth_shallows_to_nothing() -> void:
	var s := _set_for([_record(1, _line(-20000, 0, 2500), 5, 914, 4574, 1026, 0, 20000, 20000)])
	if s == null:
		return
	assert_almost_eq(float(s.Offset(_dir(-10000, 0), 0.0, 0.0)), -914.0, 1e-6, "full depth along the line")
	var taper := Lines.TAPER_WIDTH_SHARE * 4574.0
	assert_almost_eq(float(s.Offset(_dir(-0.5 * taper, 0), 0.0, 0.0)), -457.0, 2.0, "half way down the taper")
	assert_true(float(s.Offset(_dir(-20000 + 1.0, 0), 0.0, 0.0)) > -914.0 * Lines.HEAD_SHARE - 2.0, "a shallow head")


func test_registry_answers_by_the_sampled_tile() -> void:
	var reg: RefCounted = Lines.make_registry(1024)
	assert_true(reg != null, "the registry builds (C# assembly usable)")
	if reg == null:
		return
	for t: Array in [[12345, 1024], [12345 * 4 + 3, 2048], [777, 64], [5, 8192 * 8]]:
		assert_eq(int(reg.Key(t[0], t[1])), Lines.tile_key(t[0], t[1], 1024), "the C# and GDScript keys agree %s" % str(t))
	assert_eq(int(reg.Key(12345 * 4 + 3, 2048)), (1024 << 32) | 12345, "finer than export: the export-level ancestor")
	var d := _dir(0, 0)
	assert_true(is_nan(float(reg.Offset(d, 3400.0, 12345, 1024, 0.0))), "a tile not registered yet: NaN (the GDScript answers)")
	reg.Put((1024 << 32) | 12345, null)
	assert_eq(float(reg.Offset(d, 3400.0, 12345, 1024, 0.0)), 0.0, "a tile without lines: nothing")
	var s := _set_for([_record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)])
	reg.Put((1024 << 32) | 99, s)
	assert_eq(float(reg.Offset(d, 3400.0, 99, 1024, 0.0)), float(s.Offset(d, 3400.0, 0.0)), "a registered tile: its set")


func test_no_canyon_part_no_change() -> void:
	var pd := PlanetData.new()
	pd.planet_name = "no_such_body_xyz"
	pd.prepare_pack_canyons()
	assert_false(pd.has_pack_canyons(), "no pack, no canyon lines")
	assert_eq(pd.pack_canyon_signature(), "", "the cache key is unchanged")
	assert_eq(pd.pack_canyon_offset(_dir(0, 0), 3400.0, 0, 1024, 0.0), 0.0)
	assert_eq(pd.pack_canyon_crack_mask(_dir(0, 0)), 0.0, "no crack mask either")
	pd.pack_canyons = false
	pd.prepare_pack_canyons()
	assert_false(pd.has_pack_canyons(), "switched off")


# ── The sampler's two halves with a registered tile ─────────────────────────────────────────────────────────────────

const NSIDE := 1024
const TILE_RES := 32


func _random_tile(seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(TILE_RES, TILE_RES, false, Image.FORMAT_RF)
	for y in TILE_RES:
		for x in TILE_RES:
			img.set_pixel(x, y, Color(0.5 + rng.randf_range(-0.01, 0.01), 0, 0))
	return img


func test_sampler_halves_agree_bit_for_bit() -> void:
	_sampler_halves(false)
	_sampler_halves(true)


func _sampler_halves(relief: bool) -> void:
	var pd = PlanetDataScript.new()
	pd.planet_name = "pack_canyon_test"
	pd.radius = R
	pd.max_height = 10700.0
	pd.height_offset = -1700.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_heightmaps_dir = ""
	pd.export_nside = NSIDE
	pd.export_nside_min = 1
	pd.chunk_is_pyramid = true
	var ipix: int = HEALPix.vec2pix_nest(NSIDE, _dir(0, 0))
	var around: Array = [ipix]
	around.append_array(HEALPix.get_neighbors_nest(NSIDE, ipix).values())
	var seed_value := 40
	for t: Variant in around:
		seed_value += 1
		pd.store_chunk_image("hp_n%d_p%d" % [NSIDE, int(t)], _random_tile(seed_value), [])
	pd._cy_tiles = Lines.make_registry(NSIDE)
	if pd._cy_tiles == null:
		fail_test("no C# assembly")
		return
	var rec := [_record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)]
	var s := _relief_for(rec) if relief else _set_for(rec)
	for t: Variant in around:
		pd._cy_tiles.Put((NSIDE << 32) | int(t), s if int(t) == ipix else null)
	PlanetData.TileFrame.use_native = true
	var fast: PlanetData.TileFrame = pd.make_tile_frame()
	PlanetData.TileFrame.use_native = false
	var slow: PlanetData.TileFrame = pd.make_tile_frame()
	PlanetData.TileFrame.use_native = true
	pd.prepare_mountain_frame(fast, NSIDE, ipix)
	pd.prepare_mountain_frame(slow, NSIDE, ipix)
	var differ := 0
	var served := 0
	var carved := 0
	for row: PackedVector3Array in HEALPix.get_pixel_grid(NSIDE, ipix, 48):
		for d: Vector3 in row:
			var a: float = pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, NSIDE, fast, 25.0)
			var b: float = pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, NSIDE, slow, 25.0)
			var c: float = pd.sample_height_boundary(d, ipix, -1, Vector2i(-1, -1), null, NSIDE, fast, 25.0)
			var e: float = pd.sample_height_boundary(d, ipix, -1, Vector2i(-1, -1), null, NSIDE, slow, 25.0)
			if a != b or c != e:
				differ += 1
			if fast.native != null and not is_nan(float(fast.native.Sample(d, ipix, NSIDE, 25.0, CrackCarve.AUTO))):
				served += 1
			if float(s.Offset(d, 0.0, 25.0)) < -1.0:
				carved += 1
	assert_eq(differ, 0, "C# and GDScript give the same ground, interior and border (relief %s)" % relief)
	assert_eq(served, 49 * 49, "the C# half answered every sample")
	assert_gt(carved, 100, "and the line carves this tile (%d samples)" % carved)
	PlanetData.TileFrame.use_native = true


# ── Stage 2 A: the absolute strata stack ────────────────────────────────────────────────────────────────────────────

## The altitudes of the benches (flat runs strictly between floor and rim) of a wall walked from y0 to y1 (m) at x.
func _benches(s: RefCounted, x: float, y0: float, y1: float, h: float, floor_z: float) -> Array:
	var out: Array = []
	var step := 0.5 * signf(y1 - y0)
	var n := int(absf(y1 - y0) / 0.5)
	var prev := float(s.Offset(_dir(x, y0), h, 0.0)) + h
	var run := 0
	for i in range(1, n):
		var z := float(s.Offset(_dir(x, y0 + i * step), h, 0.0)) + h
		if absf(z - prev) < 1e-9 and z > floor_z + 1.0 and z < h - 1.0:
			run += 1
			if run == 6:
				out.append(snappedf(z, 0.001))
		else:
			run = 0
		prev = z
	return out


func test_beds_line_up_across_both_walls() -> void:
	var s := _set_for([_record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)])
	if s == null:
		return
	var h := 3380.0
	var north := _benches(s, 0.0, 300.0, 2600.0, h, h - 914.0)
	var south := _benches(s, 0.0, -300.0, -2600.0, h, h - 914.0)
	assert_gt(north.size(), 1, "benches on the north wall (%s)" % str(north))
	assert_eq(north, south, "the same bench altitudes on the far wall")
	for z: float in north:
		var below: PackedFloat64Array = s.BedBounds(z - 0.01)
		assert_almost_eq(below[0], z, 1e-3, "a bench is a bed's top (%.2f)" % z)


func test_beds_are_absolute_across_a_junction_and_a_lower_plateau() -> void:
	# A trunk and a narrower, shallower tributary of the same tile, the tributary's plateau 120 m lower: their benches are
	# the same beds wherever both cut them.
	var trunk := _record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)
	var trib := _record(2, PackedVector2Array([_ll(0, 0), _ll(0, 10500), _ll(0, 21000)]), 5, 600, 3000, 300, 0, 21000, 21000)
	var s := _set_for([trunk, trib])
	if s == null:
		return
	var a := _benches(s, 0.0, -300.0, -2600.0, 3380.0, 3380.0 - 914.0)
	# Across the tributary (east-west at y = 12 km, far from the trunk), its own ground 3 260 m.
	var b: Array = []
	var step := 0.5
	var prev := float(s.Offset(_dir(300.0, 12000.0), 3260.0, 0.0)) + 3260.0
	var run := 0
	for i in range(1, 4000):
		var z := float(s.Offset(_dir(300.0 + i * step, 12000.0), 3260.0, 0.0)) + 3260.0
		if absf(z - prev) < 1e-9 and z > 3260.0 - 599.0 and z < 3259.0:
			run += 1
			if run == 6:
				b.append(snappedf(z, 0.001))
		else:
			run = 0
		prev = z
	assert_gt(b.size(), 0, "benches in the tributary (%s)" % str(b))
	var common := 0
	for z: float in b:
		assert_almost_eq((s.BedBounds(z - 0.01) as PackedFloat64Array)[0], z, 1e-3, "a tributary bench is a bed's top")
		if a.has(z):
			common += 1
	assert_gt(common, 0, "at least one bench at the same altitude in the trunk and the tributary (%s / %s)" % [a, b])


func test_no_depth_cap() -> void:
	var s := _set_for([_record(1, _line(-20000, 20000, 2500), 5, 3400, 8000, 1200, 0, 40000, 40000)])
	if s == null:
		return
	assert_almost_eq(float(s.Offset(_dir(0, 0), 3400.0, 0.0)), -3400.0, 1e-6, "a 3.4 km floor (the giant troughs' depth)")
	var prev := -3400.0
	for i in 3820:
		var z := float(s.Offset(_dir(0, 480.0 + i), 3400.0, 0.0))
		assert_true(z >= prev - 1e-6, "the wall climbs all the way (y %d)" % (480 + i))
		prev = z
	assert_eq(prev, 0.0, "up to the plateau")


func test_stack_cycles_vary_but_stay_aligned() -> void:
	var s: RefCounted = Lines.stack_set(Lines.DEFAULT_STACK)
	assert_true(s != null)
	if s == null:
		return
	var st: Dictionary = Lines.stack(Lines.DEFAULT_STACK)
	var period := 0.0
	for layer: Dictionary in (st["layers"] as Array):
		period += float(layer["thickness_m"]) * float(st["scale"])
	var datum := float(st["datum_m"])
	var thick: Array = []
	for c: int in [-1, 0, 1, 2, 3]:
		var top: float = datum - c * period
		var first: PackedFloat64Array = s.BedBounds(top - 0.01)
		assert_almost_eq(first[0], top, 1e-6, "cycle %d starts at datum - %d periods" % [c, c])
		thick.append(first[0] - first[1])
	assert_true(thick.max() - thick.min() > 1.0, "the cap rock's thickness varies from cycle to cycle (%s)" % str(thick))
	var b: Vector4 = s.BedAt(datum - 0.01)
	assert_eq(int(b.w), 0, "the cap rock is a cliff-forming bed")


func test_crack_mask_and_refined_walls() -> void:
	var s := _set_for([_record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)])
	if s == null:
		return
	var w := Lines.PLAN_NOISE_MAX_M
	var cl := Lines.CRACK_CLEARANCE_M
	var fd := Lines.CRACK_FADE_M
	assert_eq(float(s.CrackMask(_dir(0, 0), cl, fd)), 1.0, "no crack on the floor")
	assert_eq(float(s.CrackMask(_dir(0, 2287 + cl - 1), cl, fd)), 1.0, "nor within the clearance past the rim")
	assert_eq(float(s.CrackMask(_dir(0, 2287 + w + cl + fd + 1), cl, fd)), 0.0, "the network is back beyond it")
	assert_true(bool(s.Near(_dir(0, 1500), 10.0)), "a wall's cells are refined")
	assert_false(bool(s.Near(_dir(0, 0), 10.0)), "the middle of the floor is not")
	assert_false(bool(s.Near(_dir(0, 4000), 10.0)), "nor the plateau")


func test_lut_follows_the_beds() -> void:
	var s: RefCounted = Lines.stack_set(Lines.DEFAULT_STACK)
	if s == null:
		return
	var lut: Array = Lines.build_lut(Lines.stack(Lines.DEFAULT_STACK), s, 1000.0, 5000.0)
	var img: Image = (lut[0] as ImageTexture).get_image()
	var lo := float(lut[1])
	var hi := float(lut[2])
	assert_almost_eq(lo, 1000.0, 1e-9)
	assert_true(hi >= 5000.0)
	var step := (hi - lo) / float(img.get_width() - 1)
	var px := func(alt: float) -> Color: return img.get_pixel(int(round((alt - lo) / step)), 0)
	var top := float((Lines.stack(Lines.DEFAULT_STACK) as Dictionary)["datum_m"]) - 1.0
	var cap: Vector4 = s.BedAt(top)
	assert_eq((px.call(top) as Color).a, 1.0 if int(cap.w) == 0 else 0.0, "the cap rock is drawn as a cliff bed")
	var below := float((s.BedBounds(top) as PackedFloat64Array)[1]) - 5.0
	var talus: Vector4 = s.BedAt(below)
	assert_eq(int(talus.w), 1, "below it a talus")
	assert_eq((px.call(below) as Color).a, 0.0, "drawn as a slope bed")


# ── Stage 2 B: the cliffs (kind 14) ─────────────────────────────────────────────────────────────────────────────────

func _cliff_record(index: int, pts: PackedVector2Array, height: float, a0: float, a1: float, length: float) -> PackedByteArray:
	var b := PackedByteArray()
	_put_u16(b, 15)                 # biome_type "cliff"
	b.append(ModifierPackScript.COVERAGE_PARTIAL)
	b.append(5)
	_put_s32(b, index)
	_put_u16(b, pts.size())
	_put_u16(b, 0)
	_prop_f32(b, 7, a0)
	_prop_f32(b, 8, a1)
	_prop_f32(b, 9, length)
	_prop_f32(b, 12, height)
	_prop_sid(b, 13, 14)            # shape "straight"
	for q: Vector2 in pts:
		_put_s32(b, int(round(q.x * 1.0e7)))
		_put_s32(b, int(round(q.y * 1.0e7)))
	return b


func _cliff_tile(records: Array) -> PackedByteArray:
	var body := PackedByteArray()
	for r: PackedByteArray in records:
		body.append_array(r)
	var out := PackedByteArray()
	_put_u16(out, 1)
	_put_u16(out, 1)
	out.append(ModifierPackScript.KIND_CLIFF)
	out.append(0)
	_put_u16(out, records.size())
	_put_u32(out, body.size())
	out.append_array(body)
	return out


func _cliffs(records: Array) -> Array:
	var pack = ModifierPackScript.new()
	pack._apply_manifest({"strings": STRINGS})
	var mask := ModifierPackScript.MASK_ALL | ModifierPackScript.MASK_CLIFF
	return pack.decode_tile(_cliff_tile(records), MPD, mask)["cliff_lines"]


## A set with one straight east-west cliff 10 km long through the spot, 200 m high, its high side to the north.
func _cliff_set(extra_lines: Array = []) -> RefCounted:
	var recs := _cliffs([_cliff_record(1, _line(-5000, 5000, 1000), 200, 0, 10000, 10000)])
	var s: RefCounted = Lines.build_set(Lines.lines_from_records(_decoded(extra_lines), MPD) if not extra_lines.is_empty()
			else [], MPD, Lines.cliffs_from_records(recs, MPD))
	assert_true(s != null, "the set builds")
	return s


func test_cliff_records_decode_only_when_asked() -> void:
	var pack = ModifierPackScript.new()
	pack._apply_manifest({"strings": STRINGS})
	var raw := _cliff_tile([_cliff_record(1, _line(-5000, 5000, 1000), 200, 0, 10000, 10000)])
	assert_eq((pack.decode_tile(raw, MPD)["cliff_lines"] as Array).size(), 0, "MASK_ALL leaves kind 14 out")
	var recs := _cliffs([_cliff_record(1, _line(-5000, 5000, 1000), 200, 0, 10000, 10000)])
	assert_eq(recs.size(), 1)
	assert_almost_eq(float(recs[0]["height"]), 200.0, 1e-3)
	assert_eq(str(recs[0]["shape"]), "straight")
	assert_eq(ModifierPackScript.kind_name(ModifierPackScript.KIND_CLIFF), "cliff")


## The ground of a DEM ramp rising G over the band from 3 000 m (y in m north of the crest).
func _ramp(y: float, g: float) -> float:
	return 3000.0 + g * clampf((y + 600.0) / 1200.0, 0.0, 1.0)


func test_cliff_sharpens_a_ramp_and_keeps_the_far_field() -> void:
	var s := _cliff_set()
	if s == null:
		return
	var feet: PackedVector3Array = s.CliffFeet(_dir(0, 10))
	assert_eq(feet.size(), 2, "two feet, low side then high side")
	assert_almost_eq(rad_to_deg((feet[0] as Vector3).angle_to(_dir(0, -600))) * MPD, 0.0, 1.0, "the low foot 600 m south")
	assert_almost_eq(rad_to_deg((feet[1] as Vector3).angle_to(_dir(0, 600))) * MPD, 0.0, 1.0, "the high foot 600 m north")
	var hf := PackedFloat64Array([_ramp(-600, 200), _ramp(600, 200)])
	var top := _ramp(250, 200) + float(s.CliffOffset(_dir(0, 250), hf, 0.0))
	assert_almost_eq(top, 3200.0, 1e-6, "above the face: the flat top")
	var foot := _ramp(-500, 200) + float(s.CliffOffset(_dir(0, -500), hf, 0.0))
	assert_almost_eq(foot, 3000.0, 1e-6, "below the talus: the flat foot")
	assert_eq(float(s.CliffOffset(_dir(0, 600.5), hf, 0.0)), 0.0, "nothing past the high foot")
	assert_eq(float(s.CliffOffset(_dir(0, -600.5), hf, 0.0)), 0.0, "nor past the low one")
	assert_eq((s.CliffFeet(_dir(0, 700)) as PackedVector3Array).size(), 0, "no feet outside the band")
	var steep := 0.0
	var prev := foot
	for i in 1100:
		var y := -500.0 + i
		var z := _ramp(y, 200) + float(s.CliffOffset(_dir(0, y), hf, 0.0))
		assert_true(z >= prev - 1e-6, "the scarp never dips (y %d)" % int(y))
		steep = maxf(steep, z - prev)
		prev = z
	assert_true(steep > tan(deg_to_rad(75.0)), "a face steeper than 75 deg (%.1f)" % rad_to_deg(atan(steep)))
	var flat := PackedFloat64Array([3000.0, 2990.0])
	assert_eq(float(s.CliffOffset(_dir(0, 0), flat, 0.0)), 0.0, "a ground falling toward the high side: no cliff")


func test_cliff_tapers_at_its_free_ends() -> void:
	var s := _cliff_set()
	if s == null:
		return
	var hf := PackedFloat64Array([3000.0, 3200.0])
	var mid := absf(float(s.CliffOffset(_dir(0, 100), hf, 0.0)))
	var end := absf(float(s.CliffOffset(_dir(4950, 100), hf, 0.0)))
	assert_gt(mid, 10.0, "a full cliff in the middle")
	assert_lt(end, mid * 0.2, "almost nothing 50 m from the line's end (%.1f / %.1f)" % [end, mid])


func test_cliff_fades_at_a_canyon_rim() -> void:
	# A canyon running north-south across the cliff: no cliff within its rim and band.
	var canyon := _record(9, PackedVector2Array([_ll(0, -20000), _ll(0, 20000)]), 5, 600, 3000, 300, 0, 40000, 40000)
	var s := _cliff_set([canyon])
	if s == null:
		return
	var hf := PackedFloat64Array([3000.0, 3200.0])
	assert_eq(float(s.CliffOffset(_dir(800, 100), hf, 0.0)), 0.0, "inside the canyon's rim: no cliff")
	assert_gt(absf(float(s.CliffOffset(_dir(3500, 100), hf, 0.0))), 10.0, "a band's width past the rim: the cliff again")


func test_sampler_halves_agree_with_a_cliff() -> void:
	var pd = PlanetDataScript.new()
	pd.planet_name = "pack_cliff_test"
	pd.radius = R
	pd.max_height = 10700.0
	pd.height_offset = -1700.0
	pd.terrain_exaggeration = 1.0
	pd.chunk_heightmap_res = TILE_RES
	pd.chunk_heightmaps_dir = ""
	pd.export_nside = NSIDE
	pd.export_nside_min = 1
	pd.chunk_is_pyramid = true
	var ipix: int = HEALPix.vec2pix_nest(NSIDE, _dir(0, 0))
	var around: Array = [ipix]
	around.append_array(HEALPix.get_neighbors_nest(NSIDE, ipix).values())
	var seed_value := 90
	for tt: Variant in around:
		seed_value += 1
		pd.store_chunk_image("hp_n%d_p%d" % [NSIDE, int(tt)], _random_tile(seed_value), [])
	pd._cy_tiles = Lines.make_registry(NSIDE)
	if pd._cy_tiles == null:
		fail_test("no C# assembly")
		return
	var s := _cliff_set()
	for tt: Variant in around:
		pd._cy_tiles.Put((NSIDE << 32) | int(tt), s if int(tt) == ipix else null)
	PlanetData.TileFrame.use_native = true
	var fast: PlanetData.TileFrame = pd.make_tile_frame()
	PlanetData.TileFrame.use_native = false
	var slow: PlanetData.TileFrame = pd.make_tile_frame()
	PlanetData.TileFrame.use_native = true
	pd.prepare_mountain_frame(fast, NSIDE, ipix)
	pd.prepare_mountain_frame(slow, NSIDE, ipix)
	var differ := 0
	var banded := 0
	for row: PackedVector3Array in HEALPix.get_pixel_grid(NSIDE, ipix, 48):
		for d: Vector3 in row:
			var a: float = pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, NSIDE, fast, 25.0)
			var b: float = pd.sample_height_for_direction(d, ipix, -1, Vector2i(-1, -1), null, NSIDE, slow, 25.0)
			if a != b:
				differ += 1
			if not (s.CliffFeet(d) as PackedVector3Array).is_empty():
				banded += 1
	assert_eq(differ, 0, "C# and GDScript give the same ground with the cliff's feet read")
	assert_gt(banded, 100, "and the cliff's band crosses the tile (%d samples)" % banded)
	PlanetData.TileFrame.use_native = true


# ── Stage 3: the relief (CanyonLines.RELIEF) ────────────────────────────────────────────────────────────────────────

## R045's fields on a straight line 40 km long (vertices 2.5 km apart, as the pack's are 3 km apart).
func _r045() -> Array:
	return [_record(1, _line(-20000, 20000, 2500), 5, 914, 4574, 1026, 0, 40000, 40000)]


func test_relief_never_raises_and_two_tiles_agree() -> void:
	var a := _relief_for(_r045())
	# Another tile's piece of the same line (the middle 20 km, the same vertices and abscissa): the same ground.
	var b := _relief_for([_record(1, _line(-10000, 10000, 2500), 5, 914, 4574, 1026, 10000, 30000, 40000)])
	if a == null or b == null:
		return
	var worst := 0.0
	var carved := 0
	for j in 61:
		for i in 41:
			var d := _dir(-5000.0 + i * 250.0, -4500.0 + j * 150.0)
			var za := float(a.Offset(d, 3380.0, 0.0))
			assert_true(za <= 0.0, "never raises the ground")
			worst = maxf(worst, absf(za - float(b.Offset(d, 3380.0, 0.0))))
			if za < -1.0:
				carved += 1
	assert_lt(worst, 1e-6, "two tiles' pieces of one line carve the same ground (worst %.9f m)" % worst)
	assert_gt(carved, 500, "and they carve (%d samples)" % carved)


func test_relief_meanders_varies_and_is_asymmetric() -> void:
	var s := _relief_for(_r045())
	if s == null:
		return
	var h := 3380.0
	var axis := PackedFloat64Array()
	var north := PackedFloat64Array()
	var south := PackedFloat64Array()
	for i in 61:
		var x := -15000.0 + i * 500.0
		var lo := INF
		var at := 0.0
		var rn := 0.0
		var rs := 0.0
		for j in 501:
			var y := -5000.0 + j * 20.0
			var z := float(s.Offset(_dir(x, y), h, 0.0))
			if z < lo - 1e-9:
				lo = z
				at = y
			if z < -5.0:
				rn = maxf(rn, y)
				rs = maxf(rs, -y)
		axis.append(at)
		north.append(rn)
		south.append(rs)
	var spread := func(v: PackedFloat64Array) -> float:
		var mn := INF
		var mx := -INF
		for e: float in v:
			mn = minf(mn, e)
			mx = maxf(mx, e)
		return mx - mn
	assert_gt(spread.call(axis), 0.08 * 4574.0, "the deepest line wanders across the canyon (%.0f m)" % spread.call(axis))
	assert_gt(spread.call(north), 0.1 * 4574.0, "the north rim is not a straight line (%.0f m)" % spread.call(north))
	var asym := 0.0
	for i in north.size():
		asym = maxf(asym, absf(north[i] - south[i]))
	assert_gt(asym, 200.0, "the two walls are not mirror images (%.0f m)" % asym)
	# Everything stays inside the exporter's reach: half a width_top past the rim.
	for i in 61:
		assert_lt(maxf(north[i], south[i]), 4574.0, "carving inside the record's reach")


func test_relief_side_canyons_cut_past_the_rim_and_keep_cracks_off() -> void:
	var s := _relief_for(_r045())
	if s == null:
		return
	var past := 0
	var cl := Lines.CRACK_CLEARANCE_M
	var fd := Lines.CRACK_FADE_M
	for i in 301:
		for j in 41:
			var y := 2287.0 + 250.0 + j * 40.0
			for sg: float in [1.0, -1.0]:
				var d := _dir(-15000.0 + i * 100.0, sg * y)
				if float(s.Offset(d, 3380.0, 0.0)) < -50.0:
					past += 1
					assert_eq(float(s.CrackMask(d, cl, fd)), 1.0, "no crack in a side canyon")
					assert_true(bool(s.Near(d, 10.0)), "a side canyon's cells may be refined")
	assert_gt(past, 50, "side canyons and alcoves cut more than 250 m past the nominal rim (%d samples)" % past)
	assert_eq(float(s.CrackMask(_dir(0, 2287.0 + 0.4 * 4574.0 + cl + fd + 10.0), cl, fd)), 0.0,
			"the crack network is back past the reach")


## The tops of the cliff bands met walking out from the axis at x on one side (m of altitude).
func _cliff_tops(s: RefCounted, x: float, sg: float, h: float) -> Array:
	var out: Array = []
	var prev := float(s.Offset(_dir(x, sg * 300.0), h, 0.0)) + h
	var steep := false
	for i in range(1, 4400):
		var z := float(s.Offset(_dir(x, sg * (300.0 + i * 0.5)), h, 0.0)) + h
		var g := (z - prev) / 0.5
		if g > tan(deg_to_rad(68.0)):
			steep = true
		elif steep and g >= 0.0 and g < tan(deg_to_rad(20.0)) and prev < h - 5.0:
			steep = false
			out.append(prev)
		prev = z
	return out


## How far altitude z stands from the nearest bed top (0.5 m steps on a 70-85 deg face: < 3 m).
func _off_bed(s: RefCounted, z: float) -> float:
	var t0: float = (s.BedBounds(z - 0.01) as PackedFloat64Array)[0]
	var t1: float = (s.BedBounds(z - 3.0) as PackedFloat64Array)[0]
	return minf(absf(z - t0), absf(z - t1))


func test_relief_cliff_tops_are_bed_tops_on_both_walls() -> void:
	# The relief moves the walls in plan, never the beds in altitude: most cliff bands end on a bed's top (some steep
	# runs are slopes squeezed in a narrow station or a side canyon's wall met obliquely), and both walls cut the same
	# beds.
	var s := _relief_for(_r045())
	if s == null:
		return
	var h := 3380.0
	var on_bed := 0
	var all := 0
	var common := 0
	for x: float in [-6000.0, 0.0, 7000.0]:
		var north := _cliff_tops(s, x, 1.0, h)
		var south := _cliff_tops(s, x, -1.0, h)
		for z: float in north + south:
			all += 1
			if _off_bed(s, z) < 3.0:
				on_bed += 1
		for zn: float in north:
			for zs: float in south:
				if absf(zn - zs) < 3.0 and _off_bed(s, zn) < 3.0:
					common += 1
	assert_gt(all, 4, "cliff bands on the walls (%d)" % all)
	assert_gt(float(on_bed), 0.5 * all, "most cliffs end on a bed's top (%d of %d)" % [on_bed, all])
	assert_gt(common, 0, "the same bed tops on both walls (%d)" % common)


func test_relief_coarse_grid_sees_it_at_least_as_deep() -> void:
	var s := _relief_for(_r045())
	if s == null:
		return
	for j in 120:
		for i in 9:
			var d := _dir(-8000.0 + i * 2000.0, -4800.0 + j * 80.0)
			assert_true(float(s.Offset(d, 3380.0, 200.0)) <= float(s.Offset(d, 3380.0, 0.0)) + 1e-9,
					"a coarse grid sees the canyon at least as deep")


func test_relief_floor_has_a_wash_in_its_channel() -> void:
	var s := _relief_for(_r045())
	if s == null:
		return
	var wash := 0
	var z_wash := 0.0
	var floor_n := 0
	var z_floor := 0.0
	for i in 81:
		for j in 161:
			var d := _dir(-10000.0 + i * 250.0, -800.0 + j * 10.0)
			var sh: Vector4 = s.Shade(d)
			if int(sh.z) != 0:
				continue
			var z := float(s.Offset(d, 3380.0, 0.0))
			# 0.5 (stage 6): a wash narrower than the floor's 25 m cells keeps part of its colour only (Gorge's keepC).
			if sh.y > 0.5:
				wash += 1
				z_wash += z
			else:
				floor_n += 1
				z_floor += z
	assert_gt(wash, 5, "a dry wash on the floor (%d samples)" % wash)
	assert_gt(floor_n, 5, "and floor beside it (%d samples)" % floor_n)
	if wash > 0 and floor_n > 0:
		assert_lt(z_wash / wash, z_floor / floor_n - 1.0, "the wash runs in a channel (%.1f vs %.1f m)" % [
				z_wash / wash, z_floor / floor_n])
	var wall: Vector4 = s.Shade(_dir(0, 1600))
	assert_eq(float(wall.x), 1.0, "the walls show their beds")


func test_relief_inner_canyon_in_a_wide_line_and_the_band_pinches() -> void:
	# R045's fields are 5 x as wide as deep: an outer terraced canyon round a narrow, deep inner one. The band carved
	# deep (past 70 % of the depth) stays narrow everywhere; the band carved at all is wide somewhere and pinches along.
	var s := _relief_for(_r045())
	if s == null:
		return
	var h := 3380.0
	var deeps: Array = []
	var band: Array = []
	for i in 41:
		var x := -10000.0 + i * 500.0
		var cut := 0
		var zs := PackedFloat64Array()
		var lo := 0
		for j in 461:
			var z := float(s.Offset(_dir(x, -4600.0 + j * 20.0), h, 0.0))
			zs.append(z)
			if z < zs[lo]:
				lo = j
			if z < -30.0:
				cut += 1
		# The deep band round the deepest point (side canyons reach that depth too, away from it).
		var j0 := lo
		var j1 := lo
		while j0 > 0 and zs[j0 - 1] < -0.7 * 914.0:
			j0 -= 1
		while j1 < 460 and zs[j1 + 1] < -0.7 * 914.0:
			j1 += 1
		deeps.append((j1 - j0 + 1) * 20.0)
		band.append(cut * 20.0)
	deeps.sort()
	var deep_mid: float = deeps[deeps.size() / 2]
	# (Where a side canyon joins it, as deep as it at its mouth, the deep band runs out along the side canyon.)
	assert_lt(deep_mid, 0.35 * 4574.0, "the deep inner canyon is narrow (median %.0f m)" % deep_mid)
	assert_gt(float(band.max()), 0.6 * 4574.0, "the canyon is wide at the rim somewhere (%.0f m)" % float(band.max()))
	assert_gt(float(band.max()) - float(band.min()), 0.25 * float(band.max()),
			"its width varies along the line (%.0f..%.0f m)" % [float(band.min()), float(band.max())])
	# A line already narrow (2.2 x its depth) is its inner canyon alone: as deep and no platform at mid-depth.
	var n := _relief_for([_record(1, _line(-20000, 20000, 2500), 5, 600, 1320, 150, 0, 40000, 40000)])
	if n == null:
		return
	var lo := 0.0
	for j in 201:
		lo = minf(lo, float(n.Offset(_dir(0.0, -1000.0 + j * 10.0), h, 0.0)))
	assert_lt(lo, -0.8 * 600.0, "a narrow line keeps its depth (%.0f m)" % lo)
