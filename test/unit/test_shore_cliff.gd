extends GutTest
## The shore cliffs (Dying Cliffs): ShoreCliffNative / ShoreCliffShape (C#) and their GDScript reference ShoreCliffRelief
## (ADR 0016). The terrain layer — the offset the 25 m terrain takes, the cells it refines along the lip, where the
## scatter lays nothing — must be the same bit for bit in both: it is the ground and its collision, and the GDScript is
## the fallback without the assembly. The wall's own mesh is the server's collision too (BuildWallCollision).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_shore_cliff.gd -gexit

const RADIUS := 6356000.0
const PROTO := "res://test/data/shore_cliffs/tarsis_3_witness_site.json"
## SHA-256 of the canonical SHORE_CLIFF block: test/unit/test_modifier_pack_py.py (SHORE_BLOCK_SHA256) has the
## exporter (export/planet/shore_cliffs.py) write the same two lines and asserts the same value.
const SHORE_BLOCK_SHA256 := "15bdb0e1f9b04728bafc24c72b558d2f12d910ddac61b47ea53eb0b1dfb22ed3"
const _PACK_DEFAULTS := {"lip_m": 3345.0, "drop_m": 200.0, "land_flat_m": 160.0, "land_blend_m": 360.0,
		"sea_flat_m": 140.0, "sea_blend_m": 420.0, "end_taper_m": 300.0}

var _script: Script = null


## Two short lines of their own: one with both ends free (their taper), one going on in other lines at both ends.
func _synthetic() -> String:
	var a: Array = []
	var b: Array = []
	for i in 160:
		var t := float(i) / 159.0
		a.append([10.0 + 0.03 * t, 20.0 + 0.004 * t + 0.0004 * sin(t * 23.0)])
		b.append([10.0 + 0.03 * t, 20.06 - 0.01 * t + 0.001 * sin(t * 17.0)])
	return JSON.stringify({"version": 5, "lines": [
		{"id": 1, "points": a, "lip_m": 3400.0, "drop_m": 200.0, "land_flat_m": 300.0, "land_blend_m": 900.0,
				"sea_flat_m": 500.0, "sea_blend_m": 400.0, "end_taper_m": 700.0, "seed": 529753},
		{"id": 2, "points": b, "lip_m": 3380.0, "drop_m": 180.0, "land_flat_m": 200.0, "land_blend_m": 600.0,
				"sea_flat_m": 300.0, "sea_blend_m": 300.0, "end_taper_m": 900.0, "seed": -77, "open_start": true,
				"open_end": true}]})


func _pair(text: String) -> Array:
	var n: RefCounted = _script.new()
	n.Configure(RADIUS)
	n.AddLinesJson(text)
	n.Finish()
	var g := ShoreCliffRelief.new()
	g.Configure(RADIUS)
	g.AddLinesJson(text)
	g.Finish()
	return [n, g]


## Deterministic points within [param reach_m] of the lines' vertices (the bands, both sides, the free ends).
func _points(text: String, reach_m: float, count: int) -> Array[Vector3]:
	var doc: Dictionary = JSON.parse_string(text)
	var verts: Array = []
	for line: Dictionary in doc["lines"]:
		for p: Array in line["points"]:
			verts.append(p)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1717
	var out: Array[Vector3] = []
	for k in count:
		var p: Array = verts[rng.randi() % verts.size()]
		var lat := float(p[1]) + rng.randf_range(-reach_m, reach_m) / 111000.0
		var lon := float(p[0]) + rng.randf_range(-reach_m, reach_m) / (111000.0 * cos(deg_to_rad(lat)))
		var u := ShoreCliffRelief.unit(lon, lat)
		out.append(Vector3(u[0], u[1], u[2]))
	return out


## dsmp.e7 / shore_cliffs._mm: × scale, rounded half away from zero.
static func _round_away(v: float) -> int:
	return int(v + 0.5) if v >= 0.0 else -int(-v + 0.5)


## The SHORE_CLIFF records of [param lines] (the lines file's dictionaries), as export/planet/shore_cliffs.py writes
## them with a fresh string table ("shore_cliff" = 0, then PlanetData.SHORE_PACK_KEYS = 1..10).
static func _shore_block(lines: Array) -> PackedByteArray:
	var out := PackedByteArray()
	for line: Dictionary in lines:
		var pts: Array = line["points"]
		var rec := PackedByteArray()
		rec.resize(12 + 10 * 8 + pts.size() * 8)
		rec.encode_u16(0, 0)
		rec.encode_u8(2, 1)
		rec.encode_u8(3, 10)
		rec.encode_s32(4, int(line["id"]))
		rec.encode_u16(8, pts.size())
		rec.encode_u16(10, 0)
		var vals: Array[int] = []
		for k: String in ["lip_m", "drop_m", "land_flat_m", "land_blend_m", "sea_flat_m", "sea_blend_m", "end_taper_m"]:
			vals.append(_round_away(float(line.get(k, _PACK_DEFAULTS[k])) * 1000.0))
		vals.append(int(line.get("seed", 0)))
		vals.append(1 if line.get("open_start", false) in [true, 1] else 0)
		vals.append(1 if line.get("open_end", false) in [true, 1] else 0)
		for i in 10:
			var q := 12 + i * 8
			rec.encode_u16(q, i + 1)
			rec.encode_u8(q + 2, 2)
			rec.encode_u8(q + 3, 0)
			rec.encode_s32(q + 4, vals[i])
		for i in pts.size():
			var q := 12 + 80 + i * 8
			rec.encode_s32(q, _round_away(float(pts[i][0]) * 1.0e7))
			rec.encode_s32(q + 4, _round_away(float(pts[i][1]) * 1.0e7))
		out.append_array(rec)
	return out


## A modifier pack tile holding only [param block] as kind 15 ([param count] records).
static func _shore_tile(block: PackedByteArray, count: int) -> PackedByteArray:
	var t := PackedByteArray()
	t.resize(12)
	t.encode_u16(0, 1)
	t.encode_u16(2, 1)
	t.encode_u8(4, ModifierPack.KIND_SHORE_CLIFF)
	t.encode_u8(5, 0)
	t.encode_u16(6, count)
	t.encode_u32(8, block.size())
	t.append_array(block)
	return t


## The keys' string ids in a pack written by _shore_block.
static func _key_sids() -> PackedInt32Array:
	return PackedInt32Array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])


## The lines of every test file: the synthetic pair and the witness site.
func _all_lines() -> Array:
	var out: Array = []
	for text: String in [_synthetic(), FileAccess.get_file_as_string(PROTO)]:
		out.append_array((JSON.parse_string(text) as Dictionary)["lines"])
	return out


## A streamed pack's face for PlanetData.prepare_shores: one n1 tile, the string table, the manifest.
class FakePack:
	extends RefCounted
	var tile := PackedByteArray()
	var manifest := {}
	var strings := PackedStringArray(["shore_cliff"] + PlanetData.SHORE_PACK_KEYS)

	func get_manifest() -> Dictionary:
		return manifest

	func string_id(s: String) -> int:
		return strings.find(s)

	func get_tile_ipix(nside: int) -> PackedInt64Array:
		return PackedInt64Array([4]) if nside == 1 and not tile.is_empty() else PackedInt64Array()

	func read_tile(nside: int, ipix: int) -> PackedByteArray:
		return tile if nside == 1 and ipix == 4 else PackedByteArray()


func before_all() -> void:
	_script = NativeScript.load_usable("res://scenes/planet/native/ShoreCliffNative.cs",
			["Configure", "AddLinesJson", "Finish", "OffsetD", "NearEdge", "KeepOut", "Fine"])


func test_the_reference_draws_a_cliff_alone() -> void:
	var g := ShoreCliffRelief.new()
	g.Configure(RADIUS)
	assert_eq(g.AddLinesJson(_synthetic()), 2)
	g.Finish()
	assert_true(g.HasLines())
	# Line 1's middle (vertex 80), its land on the left of the way it runs (east, so the north), its sea to the south.
	var t := 80.0 / 159.0
	var mid := Vector2(10.0 + 0.03 * t, 20.0 + 0.004 * t + 0.0004 * sin(t * 23.0))
	var land := ShoreCliffRelief.unit(mid.x, mid.y + 150.0 / 111000.0)
	var sea := ShoreCliffRelief.unit(mid.x, mid.y - 300.0 / 111000.0)
	var lo := g.OffsetD(land[0], land[1], land[2], 3300.0)
	var so := g.OffsetD(sea[0], sea[1], sea[2], 3300.0)
	assert_almost_eq(3300.0 + lo, 3400.0, 1e-6, "the plateau lifted to the lip")
	assert_almost_eq(3300.0 + so, 3400.0 - 200.0, 1e-6, "the sea side lowered to the foot")
	var trench := ShoreCliffRelief.unit(mid.x, mid.y - 15.0 / 111000.0)
	assert_lt(3300.0 + g.OffsetD(trench[0], trench[1], trench[2], 3300.0), 3400.0 - 200.0 - 100.0,
			"under the wall, the trench under the foot")
	var far := ShoreCliffRelief.unit(10.015, 20.2)
	assert_eq(g.OffsetD(far[0], far[1], far[2], 3300.0), 0.0, "nothing out of the band")
	assert_null(g.Fine(0), "no fine relief without the assembly")


func test_terrain_layer_is_bit_identical_to_the_native() -> void:
	if _script == null:
		pending("no C# assembly")
		return
	for text: String in [_synthetic(), FileAccess.get_file_as_string(PROTO)]:
		var pr := _pair(text)
		var n: RefCounted = pr[0]
		var g: ShoreCliffRelief = pr[1]
		assert_eq(int(n.LineCount()), g.LineCount())
		var differ := 0
		var inside := 0
		var first := ""
		for d in _points(text, 2500.0, 1500):
			for h in [3180.0, 3301.25, 3412.5]:
				var a: float = n.OffsetD(d.x, d.y, d.z, h)
				var b := g.OffsetD(d.x, d.y, d.z, h)
				if a != 0.0:
					inside += 1
				if a != b:
					differ += 1
					if first == "":
						first = "%s h %s: C# %s, GDScript %s (diff %s)" % [str(d), str(h), str(a), str(b), str(a - b)]
		assert_eq(differ, 0, "offsets differ: " + first)
		assert_gt(inside, 1000, "the sample reaches the bands")


func test_refined_cells_and_scatter_agree_with_the_native() -> void:
	if _script == null:
		pending("no C# assembly")
		return
	for text: String in [_synthetic(), FileAccess.get_file_as_string(PROTO)]:
		var pr := _pair(text)
		var n: RefCounted = pr[0]
		var g: ShoreCliffRelief = pr[1]
		var differ := 0
		var hits := 0
		for d in _points(text, 120.0, 1500):
			for reach in [4.0, 25.0]:
				var a := bool(n.NearEdge(d, reach))
				if a != g.NearEdge(d, reach):
					differ += 1
				hits += int(a)
			var k := bool(n.KeepOut(d, 3.0))
			if k != g.KeepOut(d, 3.0):
				differ += 1
		assert_eq(differ, 0, "NearEdge / KeepOut differ")
		assert_gt(hits, 100, "the sample reaches the lip")


func test_wall_collision_is_the_drawn_ribbon() -> void:
	if _script == null:
		pending("no C# assembly")
		return
	var pr := _pair(_synthetic())
	var fine: RefCounted = (pr[0] as RefCounted).Fine(1)  # the line with open ends: wall all along
	var length := float(fine.WallLength())
	var a := 0.5 * length
	var p: Vector3 = fine.WallPoint(RADIUS, a)
	var c: Vector3 = fine.Centre()
	var e: Vector3 = fine.East()
	var nn: Vector3 = fine.North()
	var u := p.normalized() - c
	var x0 := floorf(u.dot(e) * RADIUS / 256.0) * 256.0
	var y0 := floorf(u.dot(nn) * RADIUS / 256.0) * 256.0
	var faces: PackedVector3Array = fine.BuildWallCollision(RADIUS, x0, y0, 256.0, 1.0, p)
	assert_gt(faces.size(), 3000, "the tile holds a stretch of the wall")
	assert_eq(faces.size() % 3, 0)
	# Its vertices: on the ribbon the client draws (BuildWallPiece at the same pitch), relative to p.
	var piece: Array = fine.BuildWallPiece(RADIUS, floorf(a) - 4.0, floorf(a) + 4.0, 1.0, 0.0, 0.0)
	var drawn: PackedVector3Array = piece[0]
	var at: Vector3 = piece[4]
	var known := {}
	for v in drawn:
		known[((v + at - p) * 1000.0).round()] = true
	var met := 0
	for v in faces:
		if known.has((v * 1000.0).round()):
			met += 1
	assert_gt(met, 100, "the collision's vertices are the drawn ribbon's")
	# Under the lip and seaward of the line, the whole stretch.
	var lip := float(fine.Lip())
	for v in faces:
		assert_lt((v + p).length() - RADIUS, lip + 1.0)
		if (v + p).length() - RADIUS > lip + 1.0:
			break
	# Twice the same: the server's tiles are a function of their coordinates.
	var again: PackedVector3Array = fine.BuildWallCollision(RADIUS, x0, y0, 256.0, 1.0, p)
	assert_eq(again, faces)


## No body ships a shore lines file (the lines travel in the map): without a modifier pack, no shore cliff anywhere, the
## terrain and its cache key exactly as without this code.
func test_without_lines_nothing_changes() -> void:
	var dir := DirAccess.open("res://assets/qgis/export")
	assert_not_null(dir)
	for f in dir.get_files():
		assert_false(f.ends_with("_shores.json"), "a shore lines file ships: " + f)
	var data := PlanetData.new()
	data.planet_name = "tarsis_3"
	data.prepare_shores()
	assert_false(data.has_shores())
	assert_eq(data.shore_signature(), "", "the cache key keeps its value")
	assert_true(data.shores_near(Vector3.UP, 1.0e6).is_empty())


## With lines the cache key changes, with their algorithm's version and the file's own hash.
func test_lines_key_the_cache() -> void:
	var data := PlanetData.new()
	data.planet_name = "tarsis_3"
	data.prepare_shores_from(FileAccess.get_file_as_string(PROTO), PROTO.get_file())
	assert_true(data.has_shores())
	var sig := data.shore_signature()
	assert_true(sig.begins_with("_sh%d_" % PlanetData.SHORE_ALGO_VERSION), sig)
	data.prepare_shores_from(_synthetic(), "synthetic")
	assert_ne(data.shore_signature(), sig, "another file, another key")


## The exporter's bytes (export/planet/shore_cliffs.py) and this reader's agree: the same two lines give the same
## block, byte for byte, in Python and here.
func test_pack_block_is_the_exporters() -> void:
	var lines := [
		{"id": 12, "points": [[-22.6361551, 29.92442765], [-22.6362, 29.9245]], "lip_m": 3450.0, "seed": 1216},
		{"id": 7, "points": [[10.0, 20.0], [10.001, 20.0005], [10.002, 20.0]], "lip_m": 3393.7, "drop_m": 193.7,
				"land_flat_m": 600.0, "land_blend_m": 3191.0, "sea_flat_m": 1150.0, "sea_blend_m": 600.0,
				"end_taper_m": 900.0, "seed": 529753, "open_end": true}]
	var block := _shore_block(lines)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(block)
	assert_eq(ctx.finish().hex_encode(), SHORE_BLOCK_SHA256)
	var g := ShoreCliffRelief.new()
	g.Configure(RADIUS)
	assert_eq(g.AddLinesPack(block, 2, _key_sids()), 2)
	g.Finish()
	assert_eq(g.LineCount(), 2)


## The lines read from the map (AddLinesPack) give the same terrain layer in C# and in GDScript, bit for bit, and the
## same as the lines added one by one from the same coordinates (i32 1e-7 degree) and fields (mm / 1000).
func test_pack_lines_are_bit_identical() -> void:
	if _script == null:
		pending("no C# assembly")
		return
	var lines := _all_lines()
	var block := _shore_block(lines)
	var n: RefCounted = _script.new()
	n.Configure(RADIUS)
	assert_eq(int(n.AddLinesPack(block, lines.size(), _key_sids())), lines.size())
	n.Finish()
	var g := ShoreCliffRelief.new()
	g.Configure(RADIUS)
	assert_eq(g.AddLinesPack(block, lines.size(), _key_sids()), lines.size())
	g.Finish()
	# The same lines added one by one from the quantised values.
	var d: RefCounted = _script.new()
	d.Configure(RADIUS)
	for line: Dictionary in lines:
		var lon := PackedFloat64Array()
		var lat := PackedFloat64Array()
		for p: Array in line["points"]:
			lon.append(_round_away(float(p[0]) * 1.0e7) * 1.0e-7)
			lat.append(_round_away(float(p[1]) * 1.0e7) * 1.0e-7)
		var f := []
		for k: String in ["lip_m", "drop_m", "land_flat_m", "land_blend_m", "sea_flat_m", "sea_blend_m", "end_taper_m"]:
			f.append(_round_away(float(line.get(k, _PACK_DEFAULTS[k])) * 1000.0) / 1000.0)
		d.AddLine(int(line["id"]), lon, lat, f[0], f[1], f[2], f[3], f[4], f[5], f[6], int(line.get("seed", 0)))
		d.SetOpenEnds(line.get("open_start", false) == true, line.get("open_end", false) == true)
	d.Finish()
	var differ := 0
	var inside := 0
	var first := ""
	for text: String in [_synthetic(), FileAccess.get_file_as_string(PROTO)]:
		for p in _points(text, 2500.0, 1000):
			for h in [3180.0, 3301.25, 3412.5]:
				var a: float = n.OffsetD(p.x, p.y, p.z, h)
				var b := g.OffsetD(p.x, p.y, p.z, h)
				var c: float = d.OffsetD(p.x, p.y, p.z, h)
				if a != 0.0:
					inside += 1
				if a != b or a != c:
					differ += 1
					if first == "":
						first = "%s h %s: pack C# %s, pack GDScript %s, one by one %s" % [str(p), str(h), str(a), str(b),
								str(c)]
	assert_eq(differ, 0, "offsets differ: " + first)
	assert_gt(inside, 1000, "the sample reaches the bands")


## The shores come from the map: a pack without the SHORE_CLIFF part changes nothing (no shore, the key unchanged);
## with it, the shores are there and the key carries the part's fingerprint.
func test_the_map_part_keys_the_cache() -> void:
	var pack := FakePack.new()
	var data := PlanetData.new()
	data.planet_name = "tarsis_3"
	data._modifier_pack = pack
	data._modifier_pack_tried = true
	pack.manifest = {"parts": {"cliff": {"fingerprint": "abc"}}}
	data.prepare_shores()
	assert_false(data.has_shores())
	assert_eq(data.shore_signature(), "", "no shore part: the cache key keeps its value")
	var lines := _all_lines()
	pack.tile = _shore_tile(_shore_block(lines), lines.size())
	pack.manifest = {"parts": {"shore_cliff": {"fingerprint": "0123456789abcdef0123"}}}
	data.prepare_shores()
	assert_true(data.has_shores())
	assert_eq(data.shore_signature(), "_sh%d_m0123456789ab" % PlanetData.SHORE_ALGO_VERSION)
	var made: RefCounted = data._shore_native
	data.prepare_shores()
	assert_true(is_same(data._shore_native, made), "asked again for the same map (PlanetTerrain.initialize): not read again")
	var u := ShoreCliffRelief.unit(10.015, 20.002)
	assert_false(data.shores_near(Vector3(u[0], u[1], u[2]), 500.0).is_empty(), "a line of the map near its middle")
	assert_eq(data.shores_near(Vector3(u[0], u[1], u[2]), 2.0e6).size(), lines.size(), "every line within a coarse chunk's reach")
	assert_true(data.shores_near(-Vector3(u[0], u[1], u[2]), 2.0e6).is_empty(), "none on the other side")
	pack.manifest = {"parts": {"shore_cliff": {"fingerprint": "fedcba9876543210"}}}
	data.prepare_shores()
	assert_eq(data.shore_signature(), "_sh%d_mfedcba987654" % PlanetData.SHORE_ALGO_VERSION, "another map, another key")


## The scatter's keep-out (NovaScatter.lay_chunk): nothing on the wall's sea side nor on the fine edge, objects inland.
func test_scatter_keeps_off_the_wall() -> void:
	var g := ShoreCliffRelief.new()
	g.Configure(RADIUS)
	g.AddLinesJson(_synthetic())
	g.Finish()
	var t := 80.0 / 159.0
	var mid := Vector2(10.0 + 0.03 * t, 20.0 + 0.004 * t + 0.0004 * sin(t * 23.0))
	for off_m in [-400.0, -60.0, -5.0, 10.0, 30.0]:
		var u := ShoreCliffRelief.unit(mid.x, mid.y + off_m / 111000.0)
		assert_true(g.KeepOut(Vector3(u[0], u[1], u[2]), 2.0), "kept out at %s m" % off_m)
	var inland := ShoreCliffRelief.unit(mid.x, mid.y + 400.0 / 111000.0)
	assert_false(g.KeepOut(Vector3(inland[0], inland[1], inland[2]), 2.0), "laid 400 m inland")
