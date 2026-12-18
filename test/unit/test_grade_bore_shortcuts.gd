extends GutTest
## The shortcuts of the bore test (GradeRefine on a village chunk with a tunnel mouth, 2026-11-29) answer
## as the full computations do: GradeGeom.pieces_near keeps every segment that can be the nearest, and
## GradeTunnel.tri_hits_bore_local's early rejection drops no triangle the box test would keep.

const RADIUS := 6356000.0
const LAT := 24.8
const LON0 := -39.6
const MPD := RADIUS * PI / 180.0


## A wandering line of [param n] 10 m segments from [param start] (lon/lat), heading [param heading] (rad).
func _piece(start: Vector2, heading: float, n: int, fid: int, rng: RandomNumberGenerator) -> Dictionary:
	var clat := cos(deg_to_rad(LAT))
	var cl := PackedVector2Array([start])
	var cum := PackedFloat64Array([0.0])
	var h := heading
	for i in n:
		h += rng.randf_range(-0.4, 0.4)
		var p := cl[i] + Vector2(cos(h) * 10.0 / (MPD * clat), sin(h) * 10.0 / MPD)
		cl.append(p)
		cum.append(cum[i] + 10.0)
	return {"feature_id": fid, "centerline": cl, "_cum_lengths": cum}


func test_pieces_near_answers_as_all_pieces() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1129
	var clat := cos(deg_to_rad(LAT))
	var pieces: Array = []
	for f in 4:
		var start := Vector2(LON0 + rng.randf_range(-200.0, 200.0) / (MPD * clat), LAT + rng.randf_range(-200.0, 200.0) / MPD)
		pieces.append(_piece(start, rng.randf_range(0.0, TAU), 60, f + 1, rng))
	var checked := 0
	for c in 40:
		var centre := Vector2(LON0 + rng.randf_range(-250.0, 250.0) / (MPD * clat), LAT + rng.randf_range(-250.0, 250.0) / MPD)
		var reach := rng.randf_range(5.0, 30.0)
		var near := GradeGeom.pieces_near(pieces, centre, reach, MPD)
		assert_true(not near.is_empty(), "lines exist, so some segment is kept")
		for k in 25:
			var ang := rng.randf_range(0.0, TAU)
			var r := reach * sqrt(rng.randf())
			var p := centre + Vector2(cos(ang) * r / (MPD * clat), sin(ang) * r / MPD)
			var full := GradeGeom.nearest_on_pieces(pieces, p, MPD)
			var cut := GradeGeom.nearest_on_pieces(near, p, MPD)
			assert_eq(cut["along"], full["along"])
			assert_eq(cut["lat_m"], full["lat_m"])
			assert_eq(cut["fid"], full["fid"])
			checked += 1
	assert_eq(checked, 1000)


func test_bore_early_rejection_matches_box_test() -> void:
	var prof := {"hw_m": 3.0, "segments": [{"kind": GradeSettings.Kind.TUNNEL, "lo": 100.0, "hi": 300.0}],
			"seg_lo": PackedFloat64Array([100.0])}
	var bw := GradeTunnel.bore_half_width(3.0)
	var z_hi := GradeSettings.BORE_H_M + GradeSettings.TUNNEL_WALL_M
	var hood := GradeSettings.PORTAL_HOOD_M
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var hits := 0
	for i in 4000:
		var o := Vector3(rng.randf_range(80.0, 320.0), rng.randf_range(-15.0, 15.0), rng.randf_range(-3.0, 10.0))
		var l0 := o + Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-2.0, 2.0))
		var l1 := o + Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-2.0, 2.0))
		var l2 := o + Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-2.0, 2.0))
		# The box test alone, as tri_hits_bore_local ran it before its early rejection.
		var a_lo := 100.0 - hood
		var a_hi := 300.0 + hood
		var centre := Vector3(0.5 * (a_lo + a_hi), 0.0, 0.5 * (0.3 + z_hi))
		var half := Vector3(0.5 * (a_hi - a_lo), bw, 0.5 * (z_hi - 0.3))
		var want := GradeTunnel._tri_box(l0 - centre, l1 - centre, l2 - centre, half)
		assert_eq(GradeTunnel.tri_hits_bore_local(prof, l0, l1, l2), want)
		hits += int(want)
	assert_gt(hits, 100, "the sample holds triangles in the bore too")
