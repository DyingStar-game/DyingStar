extends GutTest
## PadBed.apply reads each pad's distance once, from the frames of GradeBed's per-cell index (2026-11-29: twice
## over every pad within reach was ~400 µs a sub-vertex in a 114-pad village). The ground must keep its bits:
## the same as the former two-pass rule (copied below), with frames, without, and through GradeBed.apply's
## index.

const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0
const LON := -39.53
const LAT := 24.69


func _pad(uuid: String, east_m: float, north_m: float, hx: float, hy: float, apron: float, z: float,
		talus: float, yaw: float) -> Dictionary:
	var rec := PadBed.record(uuid, LON + east_m / (MPD * cos(deg_to_rad(LAT))), LAT + north_m / MPD,
			yaw, hx, hy, apron, 0.0)
	rec["z"] = z
	rec["talus_m"] = talus
	return rec


## A crowded village: pads close enough that aprons and taluses overlap, some sharing an edge.
func _village() -> Array:
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 1129
	for i in 60:
		out.append(_pad("prop:%02d" % i, rng.randf_range(-120.0, 120.0), rng.randf_range(-120.0, 120.0),
				rng.randf_range(0.6, 30.0), rng.randf_range(0.6, 30.0), rng.randf_range(0.0, 8.0),
				100.0 + rng.randf_range(-4.0, 4.0), rng.randf_range(0.0, 60.0), rng.randf_range(-PI, PI)))
	# Two pads sharing an edge, in reverse uuid order: the tie rule decides.
	out.append(_pad("prop:zz", 0.0, 0.0, 5.0, 5.0, 2.0, 101.0, 10.0, 0.0))
	out.append(_pad("prop:aa", 10.0, 0.0, 5.0, 5.0, 2.0, 99.0, 10.0, 0.0))
	return out


## PadBed._apply_pads as it was: PadBed.nearest, then sdf_m again for every pad.
static func _two_pass(h: float, lonlat: Vector2, pads: Array, m_per_deg: float) -> float:
	if pads.is_empty():
		return h
	var q := PadBed.nearest(pads, lonlat, m_per_deg)
	if not q["hit"]:
		return h
	var d_min := float(q["d"])
	var near_h := PadBed.height_at(h, q["rec"], d_min)
	if pads.size() < 2 or d_min <= 0.0:
		return near_h
	var blend: Array = []
	var aprons: Array = []
	for rec: Dictionary in pads:
		var d := PadBed.sdf_m(rec, lonlat, m_per_deg)
		var apron := float(rec["apron_m"])
		if d <= apron:
			aprons.append([str(rec["uuid"]), d, rec, apron])
			continue
		var fade := (apron + PadBed.talus_cap(rec) - d) / PadSettings.NEIGHBOUR_FADE_M
		if fade > 0.0:
			blend.append([str(rec["uuid"]), d, rec, minf(fade, 1.0)])
	if not aprons.is_empty():
		if aprons.size() == 1:
			return float(aprons[0][2]["z"])
		aprons.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
		var aw := 0.0
		var awz := 0.0
		for e: Array in aprons:
			var d: float = e[1]
			var w: float = (float(e[3]) - d) / (d * d)
			aw += w
			awz += w * float(e[2]["z"])
		return awz / aw if aw > 0.0 else float(aprons[0][2]["z"])
	if blend.is_empty():
		return near_h
	if blend.size() == 1:
		return PadBed.height_at(h, blend[0][2], float(blend[0][1]))
	blend.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var sw := 0.0
	var swh := 0.0
	for e: Array in blend:
		var d: float = e[1]
		var s: float = d - float(e[2]["apron_m"])
		var w: float = float(e[3]) / (s * s)
		sw += w
		swh += w * PadBed.height_at(h, e[2], d)
	return swh / sw


func test_one_pass_keeps_the_bits() -> void:
	var pads := _village()
	var frames := PadBed.frames(pads)
	var rng := RandomNumberGenerator.new()
	rng.seed = 29
	var moved := 0
	for i in 5000:
		var ll := Vector2(LON + rng.randf_range(-200.0, 200.0) / (MPD * cos(deg_to_rad(LAT))),
				LAT + rng.randf_range(-200.0, 200.0) / MPD)
		var h := 100.0 + rng.randf_range(-15.0, 15.0)
		var want := _two_pass(h, ll, pads, MPD)
		assert_eq(PadBed.apply(h, ll, pads, MPD), want)
		assert_eq(PadBed.apply(h, ll, pads, MPD, frames), want)
		moved += int(want != h)
	assert_gt(moved, 1000, "the sample stands on pads, aprons and taluses")


func test_the_shared_edge_goes_to_the_lower_uuid() -> void:
	var pads := _village()
	var frames := PadBed.frames(pads)
	var ll := Vector2(LON + 5.0 / (MPD * cos(deg_to_rad(LAT))), LAT)  # on the edge the two pads share
	assert_eq(PadBed.apply(100.0, ll, pads, MPD, frames), _two_pass(100.0, ll, pads, MPD))


func test_grade_bed_index_with_frames_keeps_the_bits() -> void:
	var pads := _village()
	var indexed := {"pads": pads, "m_per_deg": MPD}
	var both := PadBed.cells_and_frames_of(pads, MPD)
	indexed["pad_cells"] = both[0]
	indexed["pad_cell_frames"] = both[1]
	assert_eq((both[0] as Dictionary).keys(), PadBed.cells_of(pads, MPD).keys(), "the same cells")
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in 3000:
		var ll := Vector2(LON + rng.randf_range(-200.0, 200.0) / (MPD * cos(deg_to_rad(LAT))),
				LAT + rng.randf_range(-200.0, 200.0) / MPD)
		var h := 100.0 + rng.randf_range(-15.0, 15.0)
		assert_eq(GradeBed.apply(h, ll, indexed), _two_pass(h, ll, pads, MPD))
