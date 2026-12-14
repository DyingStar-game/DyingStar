extends GutTest
## The pack canyons' ABSOLUTE floor profile (stage 5, CanyonLines.profile_of / build_set, CanyonPackSetNative
## AddLineProfile; export/planet/canyons.py "floor_profile"): the records' floor_* props decoded into arrays, the floor
## laid at the profile's altitude whatever the ground under it (continuous and monotone along the line, no sawtooth),
## a tributary graded to its trunk across their junction and nothing carved past the junction, the canyon gone where
## the ground drops below its floor (its mouth) and no wall colour there, two tiles' records of one line carving the
## same ground, and a record whose profile is unusable carving exactly as a record without one.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_pack_canyons_floor.gd -gexit

const ModifierPackScript := preload("res://scenes/planet/modifier_pack.gd")
const Lines := preload("res://scenes/planet/canyon/canyon_lines.gd")
const R := 6356000.0
const MPD := R * PI / 180.0
const LON := 97.30832
const LAT := -9.68155
const STRINGS := ["canyon", "depth", "width_top", "width_bottom", "profile", "staircase", "u", "along_start_m",
		"along_end_m", "line_length_m", "name", "R045", "floor_n", "floor_i0", "floor_ds", "floor_z", "floor_d",
		"floor_w"]
## The test line: 16 km east-west through the spot, its head at x = -8 km; its profile every 250 m.
const X0 := -8000.0
const X1 := 8000.0
const DS := 250.0
const WT := 1600.0
const WB := 200.0
const DEPTH := 300.0


func _ll(x: float, y: float) -> Vector2:
	return Vector2(LON + x / (MPD * cos(deg_to_rad(LAT))), LAT + y / MPD)


func _dir(x: float, y: float) -> Vector3:
	var p := _ll(x, y)
	return HEALPix.lonlat2vec(p.x, p.y)


func _f32(v: float) -> float:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_float(0, v)
	return b.decode_float(0)


# ── The writer: kind-13 records as canyons.py writes them ─────────────────────────────────────────────────────────

func _put(b: PackedByteArray, size: int, v: Variant, kind: String) -> void:
	var o := b.size()
	b.resize(o + size)
	match kind:
		"u16": b.encode_u16(o, int(v))
		"u32": b.encode_u32(o, int(v))
		"s32": b.encode_s32(o, int(v))
		"f32": b.encode_float(o, float(v))


func _prop(b: PackedByteArray, key: int, vtype: int, v: Variant) -> void:
	_put(b, 2, key, "u16")
	b.append(vtype)
	b.append(0)
	_put(b, 4, v, "f32" if vtype == 0 else ("u32" if vtype == 1 else "s32"))


## A record of line [param index]: vertices [param pts], abscissa a0..a1 of a line of [param length]; [param prof]
## {n, i0, ds, z, d, wt, wb} (the points it holds) or {} for a record of constant fields.
func _record(index: int, pts: PackedVector2Array, a0: float, a1: float, length: float, prof: Dictionary,
		depth := DEPTH) -> PackedByteArray:
	var props := PackedByteArray()
	var count := 0
	for kv: Array in [[7, 0, a0], [8, 0, a1], [1, 0, depth], [9, 0, length], [10, 1, 11], [4, 1, 5], [3, 0, WB],
			[2, 0, WT]]:
		_prop(props, kv[0], kv[1], kv[2])
		count += 1
	if not prof.is_empty():
		_prop(props, 12, 2, prof["n"])
		_prop(props, 13, 2, prof["i0"])
		_prop(props, 14, 0, prof["ds"])
		count += 3
		for v: float in (prof["z"] as PackedFloat64Array):
			_prop(props, 15, 0, v)
		for k in (prof["z"] as PackedFloat64Array).size():
			_prop(props, 17, 2, _pack_w((prof["wt"] as PackedFloat64Array)[k], (prof["wb"] as PackedFloat64Array)[k],
					(prof["d"] as PackedFloat64Array)[k]))
		count += 2 * (prof["z"] as PackedFloat64Array).size()
	var b := PackedByteArray()
	_put(b, 2, 0, "u16")
	b.append(ModifierPackScript.COVERAGE_PARTIAL)
	b.append(count)
	_put(b, 4, index, "s32")
	_put(b, 2, pts.size(), "u16")
	_put(b, 2, 0, "u16")
	b.append_array(props)
	for p: Vector2 in pts:
		_put(b, 4, int(round(p.x * 1.0e7)), "s32")
		_put(b, 4, int(round(p.y * 1.0e7)), "s32")
	return b


## canyons.pack_floor_w: width_top, width_bottom, depth in 4 m units, bits 0-11, 12-21, 22-30.
func _pack_w(wt: float, wb: float, d: float) -> int:
	return clampi(int(round(wt / 4.0)), 1, 4095) | (clampi(int(round(wb / 4.0)), 0, 1023) << 12) \
			| (clampi(int(round(d / 4.0)), 0, 511) << 22)


func _decoded(records: Array) -> Array:
	var body := PackedByteArray()
	for r: PackedByteArray in records:
		body.append_array(r)
	var tile := PackedByteArray()
	_put(tile, 2, 1, "u16")
	_put(tile, 2, 1, "u16")
	tile.append(ModifierPackScript.KIND_CANYON)
	tile.append(0)
	_put(tile, 2, records.size(), "u16")
	_put(tile, 4, body.size(), "u32")
	tile.append_array(body)
	var pack = ModifierPackScript.new()
	pack._apply_manifest({"strings": STRINGS})
	return pack.decode_tile(tile, MPD, ModifierPackScript.MASK_ALL | ModifierPackScript.MASK_CANYON)["canyon_lines"]


func _build(records: Array, relief: Dictionary = Lines.RELIEF) -> RefCounted:
	return Lines.build_set(Lines.lines_from_records(_decoded(records), MPD), MPD, [], relief)


## Vertices from x0 to x1 (m) along a polyline of corners [param corners] (local metres), every [param step] m.
func _poly(corners: Array, step: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for c in range(corners.size() - 1):
		var a: Vector2 = corners[c]
		var b: Vector2 = corners[c + 1]
		var n := maxi(int(round(a.distance_to(b) / step)), 1)
		for i in n:
			var p := a.lerp(b, float(i) / n)
			out.append(_ll(p.x, p.y))
	var e: Vector2 = corners[corners.size() - 1]
	out.append(_ll(e.x, e.y))
	return out


## A profile of n points ds apart: floor falling from [param z_head] by [param slope] per m, the test widths.
func _profile(n: int, ds: float, z_head: float, slope: float, d := DEPTH, wt := WT, wb := WB) -> Dictionary:
	var z := PackedFloat64Array()
	var dd := PackedFloat64Array()
	var w := PackedFloat64Array()
	var bw := PackedFloat64Array()
	for i in n:
		z.append(_f32(z_head - slope * i * ds))
		dd.append(_f32(d))
		w.append(wt)
		bw.append(wb)
	return {"n": n, "i0": 0, "ds": _f32(ds), "z": z, "d": dd, "wt": w, "wb": bw}


## Points i0..i1 of [param p].
func _sub(p: Dictionary, i0: int, i1: int) -> Dictionary:
	var out := {"n": p["n"], "i0": i0, "ds": p["ds"]}
	for k: String in ["z", "d", "wt", "wb"]:
		out[k] = (p[k] as PackedFloat64Array).slice(i0, i1 + 1)
	return out


## The game's reading of evenly spaced values at fractional index u (CanyonPackSetNative.ProfAt, canyons.pchip_at).
func _pchip(v: PackedFloat64Array, u: float) -> float:
	var m := v.size()
	var j := 0
	var t := 0.0
	if not (u > 0.0):
		j = 0
		t = 0.0
	elif u >= m - 1:
		j = m - 2
		t = 1.0
	else:
		j = mini(int(floor(u)), m - 2)
		t = u - j
	var t2 := t * t
	var t3 := t2 * t
	return (2.0 * t3 - 3.0 * t2 + 1.0) * v[j] + (t3 - 2.0 * t2 + t) * _slope(v, j) + (3.0 * t2 - 2.0 * t3) * v[j + 1] \
			+ (t3 - t2) * _slope(v, j + 1)


func _slope(v: PackedFloat64Array, j: int) -> float:
	var m := v.size()
	if m == 2:
		return v[1] - v[0]
	if j == 0 or j == m - 1:
		var d0 := v[1] - v[0] if j == 0 else v[m - 1] - v[m - 2]
		var d1 := v[2] - v[1] if j == 0 else v[m - 2] - v[m - 3]
		var s := 0.5 * (3.0 * d0 - d1)
		if s * d0 <= 0.0:
			return 0.0
		if d0 * d1 <= 0.0 and absf(s) > absf(3.0 * d0):
			return 3.0 * d0
		return s
	var da := v[j] - v[j - 1]
	var db := v[j + 1] - v[j]
	if da * db <= 0.0:
		return 0.0
	return 2.0 * da * db / (da + db)


func _line_record(prof: Dictionary, step := 1000.0) -> PackedByteArray:
	return _record(1, _poly([Vector2(X0, 0), Vector2(X1, 0)], step), 0.0, X1 - X0, X1 - X0, prof)


## A rolling ground: 3600 m +- 60 m along the line, +- 25 m across it.
func _ground(x: float, y: float) -> float:
	return 3600.0 + 60.0 * sin(x / 1700.0) + 25.0 * sin(y / 900.0 + 0.3)


## The lowest surface of the set across the line at x (m): the floor or the wash's bottom.
func _lowest(s: RefCounted, x: float, ground: Callable) -> float:
	var best := INF
	for j in 281:
		var y := -700.0 + j * 5.0
		var h: float = ground.call(x, y)
		best = minf(best, h + float(s.Offset(_dir(x, y), h, 0.0)))
	return best


# ── Decoding ────────────────────────────────────────────────────────────────────────────────────────────────────────

func test_floor_props_decode_into_arrays_and_old_records_do_not_change() -> void:
	var prof := _profile(65, DS, 3500.0, 0.01)
	var recs := _decoded([_line_record(prof), _record(2, _poly([Vector2(X0, 3000), Vector2(X1, 3000)], 1000.0),
			0.0, 16000.0, 16000.0, {})])
	assert_eq(recs.size(), 2)
	var r: Dictionary = recs[0]
	assert_true(r["floor_z"] is PackedFloat64Array and (r["floor_z"] as PackedFloat64Array).size() == 65, "floor_z array")
	assert_eq((r["floor_z"] as PackedFloat64Array)[10], (prof["z"] as PackedFloat64Array)[10], "f32 values exactly")
	assert_eq(int((r["floor_w"] as PackedFloat64Array)[3]), 400 | (50 << 12) | (75 << 22), "packed widths exactly")
	assert_eq(int(r["floor_n"]), 65)
	var p := Lines.profile_of(r)
	assert_false(p.is_empty(), "a usable profile")
	assert_eq(float((p["wt"] as PackedFloat64Array)[0]), 1600.0)
	assert_eq(float((p["wb"] as PackedFloat64Array)[0]), 200.0)
	assert_eq(float((p["d"] as PackedFloat64Array)[0]), 300.0)
	# The old record: the keys it always had, nothing more.
	var keys: Array = (recs[1] as Dictionary).keys()
	keys.sort()
	assert_eq(keys, ["_rank", "along_end_m", "along_start_m", "biome_index", "biome_type", "coverage", "depth",
			"line_length_m", "name", "polygon", "profile", "vertices", "width_bottom", "width_top"],
			"a record without floor props decodes as before")
	assert_true(Lines.profile_of(recs[1]).is_empty())


func test_an_unusable_profile_carves_as_the_constant_fields() -> void:
	var prof := _profile(65, DS, 3500.0, 0.01)
	var bad := prof.duplicate(true)
	bad["n"] = 10                    # i0 + points > n: inconsistent, ignored
	var a := _build([_line_record(bad)])
	var b := _build([_line_record({})])
	if a == null or b == null:
		fail_test("no C# assembly")
		return
	var differ := 0
	for j in 31:
		for i in 33:
			var d := _dir(-8000.0 + i * 500.0, -1500.0 + j * 100.0)
			if float(a.Offset(d, 3600.0, 0.0)) != float(b.Offset(d, 3600.0, 0.0)):
				differ += 1
	assert_eq(differ, 0, "bit for bit the line of constant fields")


# ── The floor ───────────────────────────────────────────────────────────────────────────────────────────────────────

func test_plain_floor_is_the_profile_whatever_the_ground() -> void:
	var prof := _profile(65, DS, 3500.0, 0.01)
	var s := _build([_line_record(prof)], {})
	if s == null:
		fail_test("no C# assembly")
		return
	var worst := 0.0
	var rise := 0.0
	var last := INF
	for i in 241:
		var x := X0 + 2000.0 + i * 50.0
		var h := _ground(x, 0.0)
		var z := h + float(s.Offset(_dir(x, 0.0), h, 0.0))
		var want := _pchip(prof["z"], (x - X0) / float(prof["ds"]))
		worst = maxf(worst, absf(z - want))
		if last < INF:
			rise = maxf(rise, z - last)
		last = z
	assert_lt(worst, 0.02, "the axis is the profile's floor (worst %.4f m) on a rolling ground" % worst)
	assert_lt(rise, 1e-6, "and falls monotonically toward the mouth (largest rise %.6f m)" % rise)


func test_relief_floor_is_continuous_monotone_and_ground_independent() -> void:
	var prof := _profile(65, DS, 3450.0, 0.012)
	var s := _build([_line_record(prof)])
	if s == null:
		fail_test("no C# assembly")
		return
	var flat := func(_x: float, _y: float) -> float: return 3700.0
	var rolling := func(x: float, y: float) -> float: return _ground(x, y)
	var worst_g := 0.0
	var worst_step := 0.0
	var worst_rise := 0.0
	var worst_drop := 0.0
	var prev := INF
	for i in 121:
		var x := X0 + 2000.0 + i * 100.0
		var a := _lowest(s, x, rolling)
		var b := _lowest(s, x, flat)
		worst_g = maxf(worst_g, absf(a - b))
		var want := _pchip(prof["z"], (x - X0) / float(prof["ds"]))
		worst_drop = maxf(worst_drop, want - a)
		if prev < INF:
			worst_step = maxf(worst_step, absf(a - prev))
			worst_rise = maxf(worst_rise, a - prev)
		prev = a
	# (A relative depth would move it by the grounds' difference, 100-185 m here; what is left is a talus cone, sized
	# by its wall's height, covering a different point of the wash.)
	assert_lt(worst_g, 0.5, "the floor does not follow the ground (worst %.3f m)" % worst_g)
	assert_lt(worst_drop, 12.0, "it stays on the profile but for the wash and the bumps (%.2f m below)" % worst_drop)
	assert_lt(worst_step, 4.0, "no step along it: %.2f m between samples 100 m apart" % worst_step)
	assert_lt(worst_rise, 3.0, "no sawtooth: it never rises toward the mouth by more than the wash's own wander (%.2f m)"
			% worst_rise)


func test_tributary_is_graded_to_its_trunk_and_nothing_is_carved_past_the_junction() -> void:
	var stem := _profile(65, DS, 3450.0, 0.01)
	# The stem's vertices every 1 km; the junction at its vertex x = 0 (abscissa 8 km from the head).
	var stem_rec := _line_record(stem)
	var sj := 8000.0
	var zj := _pchip(stem["z"], sj / float(stem["ds"]))
	# The branch: from its head 5 km north-east down to the junction, its floor rising from the stem's at the junction.
	var lb := 5000.0
	var nb := 21
	var dsb := lb / (nb - 1)
	var bz := PackedFloat64Array()
	var bd := PackedFloat64Array()
	var bw := PackedFloat64Array()
	var bb := PackedFloat64Array()
	for i in nb:
		var from_j := lb - i * dsb
		bz.append(_f32(zj + 0.04 * from_j))
		bd.append(_f32(220.0))
		bw.append(1200.0)
		bb.append(150.0)
	bz[nb - 1] = _f32(zj)
	var bprof := {"n": nb, "i0": 0, "ds": _f32(dsb), "z": bz, "d": bd, "wt": bw, "wb": bb}
	var head := Vector2(lb * cos(deg_to_rad(45.0)), lb * sin(deg_to_rad(45.0)))
	var bpts := _poly([head, Vector2(0, 0)], 1000.0)
	bpts[bpts.size() - 1] = _ll(0.0, 0.0)
	var branch_rec := _record(2, bpts, 0.0, lb, lb, bprof, 220.0)
	var both := _build([stem_rec, branch_rec])
	var alone := _build([stem_rec])
	if both == null or alone == null:
		fail_test("no C# assembly")
		return
	var lines := Lines.lines_from_records(_decoded([stem_rec, branch_rec]), MPD)
	assert_eq(Lines.ends_mode(lines[1], lines), [1, 2], "the branch: a free head, a junction mouth")
	assert_eq(Lines.ends_mode(lines[0], lines), [1, 1], "the stem: both ends free")
	# Down the branch's axis to the junction: no step, and it lands on the stem's floor.
	var flat := func(_x: float, _y: float) -> float: return 3700.0
	var prev := INF
	var worst_step := 0.0
	var at_j := 0.0
	for i in 55:
		var t := 3000.0 - i * 50.0
		var z := INF
		for k in 81:
			# Across the branch (its normal), the lowest surface: its inner floor or its wash (the section stays off the
			# stem's floor down to t = 300 m).
			var v := -200.0 + k * 5.0
			var p := Vector2(t * cos(deg_to_rad(45.0)) - v * sin(deg_to_rad(45.0)),
					t * sin(deg_to_rad(45.0)) + v * cos(deg_to_rad(45.0)))
			z = minf(z, 3700.0 + float(both.Offset(_dir(p.x, p.y), 3700.0, 0.0)))
		if prev < INF:
			worst_step = maxf(worst_step, absf(z - prev))
		prev = z
		var want := zj + 0.04 * t
		at_j = maxf(at_j, absf(z - want))
	# 6 m (stage 6 lot 2): the trunk's wall foot meets the branch's last samples, a short break of slope.
	assert_lt(worst_step, 6.0, "the branch's floor runs down toward the junction without a step (%.2f m)" % worst_step)
	assert_lt(at_j, 12.0, "on its own profile, graded to the stem's floor (%.2f m off at most: the wash)" % at_j)
	# At the junction: the lowest surface within 150 m of it is the stem's floor there.
	var low := INF
	for k in 31:
		for m in 31:
			var d := _dir(-150.0 + k * 10.0, -150.0 + m * 10.0)
			low = minf(low, 3700.0 + float(both.Offset(d, 3700.0, 0.0)))
	assert_lt(absf(low - zj), 12.0, "the floors meet at the junction (%.2f m from the stem's profile)" % (low - zj))
	# Across the stem from the junction (its south wall): the branch's end carves nothing there.
	var differ := 0.0
	for j in 20:
		for i in 9:
			var d := _dir(-400.0 + i * 100.0, -200.0 - j * 100.0)
			differ = maxf(differ, absf(float(both.Offset(d, 3700.0, 0.0)) - float(alone.Offset(d, 3700.0, 0.0))))
	assert_lt(differ, 1e-9, "no notch in the far wall past the junction (%.6f m)" % differ)


func test_the_canyon_opens_where_the_ground_drops_below_its_floor() -> void:
	# A scarp across the line's lower part: the plateau at 3600 m, down to 3300 m over 1.5 km from x = 2 km.
	var scarp := func(x: float, _y: float) -> float:
		return 3600.0 - 300.0 * clampf((x - 2000.0) / 1500.0, 0.0, 1.0)
	var prof := _profile(65, DS, 3400.0, 0.004)          # its floor 3400 m at the head, 3336 m at the mouth
	var s := _build([_line_record(prof)])
	if s == null:
		fail_test("no C# assembly")
		return
	var open_carved := 0
	var below_carved := 0
	var below_colour := 0
	var below_n := 0
	for i in 81:
		var x := -6000.0 + i * 175.0
		var fz := _pchip(prof["z"], (x - X0) / float(prof["ds"]))
		for j in 31:
			var y := -1500.0 + j * 100.0
			var h: float = scarp.call(x, y)
			var d := _dir(x, y)
			var off := float(s.Offset(d, h, 0.0))
			if h <= fz:
				below_n += 1
				if off < 0.0:
					below_carved += 1
				if h < fz - 40.0 and float((s.ShadeAt(d, h + off) as Vector4).x) > 0.0:
					below_colour += 1
			elif h > fz + 60.0 and absf(y) < 100.0 and off < -50.0:
				open_carved += 1
	assert_gt(below_n, 200, "the plain beyond the scarp is below the floor (%d samples)" % below_n)
	assert_eq(below_carved, 0, "nothing carved where the ground is at or below the floor")
	assert_eq(below_colour, 0, "and no strata nor floor colour on the plain far below it")
	assert_gt(open_carved, 20, "upstream the canyon is carved (%d axis samples)" % open_carved)


func test_two_tiles_records_of_one_line_carve_the_same_ground() -> void:
	var prof := _profile(65, DS, 3450.0, 0.01)
	var a := _build([_line_record(prof, 1000.0)])
	# Another tile's piece: x -3..3 km (abscissa 5..11 km), other vertices, the points it needs (canyons.py's rule).
	var margin := 2.0 * WT + 500.0
	var i0 := int(floor((5000.0 - margin) / DS)) - 1
	var i1 := int(ceil((11000.0 + margin) / DS)) + 1
	# The whole line's vertices with the points that piece holds: the profile alone differs, bit for bit the same.
	var b := _build([_record(1, _poly([Vector2(X0, 0), Vector2(X1, 0)], 1000.0), 0.0, 16000.0, 16000.0,
			_sub(prof, i0, i1))])
	# The piece itself (other vertices, its own abscissa): the game's abscissa of a piece's vertices (chords scaled to
	# its ends, CanyonLines.vertex_along) moves by the vertices' 1e-7 degree rounding (7 mm here), as before.
	var c := _build([_record(1, _poly([Vector2(-3000, 0), Vector2(3000, 0)], 500.0), 5000.0, 11000.0, 16000.0,
			_sub(prof, i0, i1))])
	if a == null or b == null or c == null:
		fail_test("no C# assembly")
		return
	var worst := 0.0
	var worst_c := 0.0
	var carved := 0
	for j in 41:
		for i in 21:
			var x := -1000.0 + i * 100.0
			var y := -2000.0 + j * 100.0
			var h := _ground(x, y)
			var d := _dir(x, y)
			var za := float(a.Offset(d, h, 0.0))
			worst = maxf(worst, absf(za - float(b.Offset(d, h, 0.0))))
			worst_c = maxf(worst_c, absf(za - float(c.Offset(d, h, 0.0))))
			if za < -1.0:
				carved += 1
	assert_lt(worst, 1e-6, "the same ground from both tiles' records (worst %.9f m)" % worst)
	assert_lt(worst_c, 0.05, "and within the abscissa's rounding from the piece itself (worst %.4f m)" % worst_c)
	# 250: a 1 km canyon has half the side canyons of a 3 km one (stage 6 lot 2), so fewer samples carved.
	assert_gt(carved, 250, "and they carve (%d samples)" % carved)

