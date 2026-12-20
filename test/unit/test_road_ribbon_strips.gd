extends GutTest
## Suite for [RoadRibbon] — the terrain-hugging road slab shared by the
## chunk mesh and the chunk collision: an 8 cm top over the ground, flanks
## buried below it, one slab per carriageway, lane UVs and a vertex tint
## for the corundum surface.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd \
##       -gtest=res://test/unit/test_road_ribbon_strips.gd

const RADIUS := 6356000.0
const LAT := 0.0
const LON0 := 10.0
const MPD := RADIUS * PI / 180.0
const GROUND := 100.0
## Station pitch, degrees: 20 m along the equator.
const PITCH_DEG := 20.0 / MPD

var _origin := PlanetChunk.snap_to_f32(
		RoadBridge.lonlat_to_dir(LON0 + 250.0 / MPD, LAT) * (RADIUS + GROUND))


func _piece(length_m: float, with_cum := true) -> Array:
	var cl := PackedVector2Array()
	var cum := PackedFloat64Array()
	var n := int(length_m / 100.0) + 1
	for i in n:
		var d := float(i) * 100.0
		cl.append(Vector2(LON0 + d / MPD, LAT))
		cum.append(500.0 + d)   # absolute along-road distances, not from 0
	return [cl, cum if with_cum else PackedFloat64Array()]


func _flat(_dir: Vector3) -> float:
	return GROUND


func _r(v: Vector3) -> float:
	return (v + _origin).length()


func _strip(strip: Vector2, want_visual := true, uv_mode := RoadRibbon.UvMode.FLOW,
		tint := Callable(), height := Callable(), bevel := Vector2.ZERO) -> Dictionary:
	var p := _piece(500.0)
	return RoadRibbon.emit_strip(p[0], p[1], strip, RoadRibbon.Target.new(MPD, RADIUS, _origin, want_visual, true),
			PITCH_DEG, height if height.is_valid() else _flat, uv_mode, 8.0, tint, RoadRibbon.Edges.new(bevel))


## Signed lateral offset (m) of [param v] from the centerline: +perp is north on this east-going road.
func _offset(v: Vector3) -> float:
	var d := (v + _origin).normalized()
	return rad_to_deg(asin(d.y)) * MPD


func test_slab_top_and_flank_bottom_altitudes() -> void:
	var slab := _strip(Vector2(-3.0, 3.0))
	var verts: PackedVector3Array = slab["verts"]
	assert_gt(verts.size(), 0)
	assert_eq(verts.size() % 6, 0, "six vertices per station")
	var top := RADIUS + GROUND + RoadTerrain.SURFACE_THICKNESS_M
	var bottom := RADIUS + GROUND - RoadTerrain.RIBBON_BURY_M
	for k in verts.size() / 6:
		assert_almost_eq(_r(verts[k * 6]), top, 0.002, "top hi")
		assert_almost_eq(_r(verts[k * 6 + 1]), top, 0.002, "top lo")
		assert_almost_eq(_r(verts[k * 6 + 2]), top, 0.002, "hi flank top")
		assert_almost_eq(_r(verts[k * 6 + 3]), bottom, 0.002, "hi flank bottom")
		assert_almost_eq(_r(verts[k * 6 + 4]), top, 0.002, "lo flank top")
		assert_almost_eq(_r(verts[k * 6 + 5]), bottom, 0.002, "lo flank bottom")
		assert_almost_eq(verts[k * 6].distance_to(verts[k * 6 + 1]), 6.0, 0.01,
				"the top spans the strip")


func test_arrays_are_paired_and_collision_matches_visual() -> void:
	var slab := _strip(Vector2(-3.0, 3.0))
	var verts: PackedVector3Array = slab["verts"]
	assert_eq((slab["norms"] as PackedVector3Array).size(), verts.size())
	assert_eq((slab["uvs"] as PackedVector2Array).size(), verts.size())
	assert_eq((slab["colors"] as PackedColorArray).size(), verts.size())
	var faces: PackedVector3Array = slab["faces"]
	var indices: PackedInt32Array = slab["indices"]
	var side_indices: PackedInt32Array = slab["side_indices"]
	assert_eq(faces.size(), indices.size() + side_indices.size(),
			"one collision triangle per visual triangle, top and flanks together")
	assert_eq(side_indices.size(), indices.size() * 2, "two flanks for one top")
	for i in indices:
		assert_true(i % 6 < 2, "the top's indices only touch the top vertices")
	for i in side_indices:
		assert_true(i % 6 >= 2, "the flanks' only the flank vertices")
	var stations := verts.size() / 6
	assert_eq(faces.size(), (stations - 1) * 3 * 6, "three quads per station pair")
	var no_vis := _strip(Vector2(-3.0, 3.0), false)
	assert_eq((no_vis["verts"] as PackedVector3Array).size(), 0, "collision only")
	assert_eq(no_vis["faces"], faces, "the same faces either way")


func test_highway_carriageways_leave_the_median_open() -> void:
	var layout := RoadTerrain.lane_layout("highway", 4, 7.25)
	var left := _strip(layout["strips"][0])
	var right := _strip(layout["strips"][1])
	var lv: PackedVector3Array = left["verts"]
	var rv: PackedVector3Array = right["verts"]
	assert_eq(lv.size(), rv.size(), "same stations")
	for k in lv.size() / 6:
		# Strip 0 is (-7.25, -0.25): its hi edge (index 0) is at -0.25; strip 1
		# is (0.25, 7.25): its lo edge (index 1) is at +0.25 — 0.5 m apart.
		assert_almost_eq(lv[k * 6].distance_to(rv[k * 6 + 1]), 0.5, 0.01, "the median gap")
		assert_almost_eq(lv[k * 6].distance_to(lv[k * 6 + 1]), 7.0, 0.01, "two lanes")


func test_lane_uvs_span_whole_lanes_across_and_metres_along() -> void:
	# The +perp carriageway travels -along (right-hand traffic, right-handed
	# frame: +perp is the +along driver's left): u grows toward +perp, the
	# image's top is at smaller along.
	var strip := Vector2(0.25, 7.25)
	var slab := _strip(strip, true, RoadRibbon.UvMode.LANE)
	var uvs: PackedVector2Array = slab["uvs"]
	var verts: PackedVector3Array = slab["verts"]
	for k in verts.size() / 6:
		assert_almost_eq(uvs[k * 6].x, 2.0, 1e-6, "hi edge: two lanes across")
		assert_almost_eq(uvs[k * 6 + 1].x, 0.0, 1e-6, "lo edge: the strip's own edge")
		assert_almost_eq(uvs[k * 6].y, uvs[k * 6 + 1].y, 1e-6, "same along")
	# Along: 500 m from the road's start at the first station, /3 m per tile.
	assert_almost_eq(uvs[0].y, 500.0 / RoadTerrain.GAUFRAGE_ALONG_M, 1e-4)
	assert_almost_eq(uvs[uvs.size() - 6].y - uvs[0].y, 500.0 / RoadTerrain.GAUFRAGE_ALONG_M,
			1e-3, "v grows over 500 m of road")
	# The -perp carriageway travels +along: u grows toward -perp, v against along.
	var back := _strip(Vector2(-7.25, -0.25), true, RoadRibbon.UvMode.LANE)
	var buv: PackedVector2Array = back["uvs"]
	var bverts: PackedVector3Array = back["verts"]
	for k in bverts.size() / 6:
		assert_almost_eq(buv[k * 6].x, 0.0, 1e-6, "hi edge (-0.25) is the tile's u = 0")
		assert_almost_eq(buv[k * 6 + 1].x, 2.0, 1e-6, "lo edge (-7.25) is two lanes")
	assert_almost_eq(buv[0].y, -500.0 / RoadTerrain.GAUFRAGE_ALONG_M, 1e-4)
	assert_lt(buv[buv.size() - 6].y, buv[0].y, "v decreases along the road")
	var flow := _strip(strip, true, RoadRibbon.UvMode.FLOW)
	var fuv: PackedVector2Array = flow["uvs"]
	assert_almost_eq(fuv[0].x, 500.0 / 8.0, 1e-4, "FLOW: along over the tile")
	assert_almost_eq(fuv[0].y, 7.25 / 8.0, 1e-6, "FLOW: offset over the tile")


func test_tint_is_baked_on_every_vertex() -> void:
	var tint := func(d: Vector3, _surface_height: float) -> Color:
		return Color(0.5, d.x, 0.25)
	var slab := _strip(Vector2(-3.0, 3.0), true, RoadRibbon.UvMode.LANE, tint)
	var colors: PackedColorArray = slab["colors"]
	var verts: PackedVector3Array = slab["verts"]
	assert_eq(colors.size(), verts.size())
	for k in verts.size() / 6:
		var d := (verts[k * 6] + _origin).normalized()
		assert_almost_eq(colors[k * 6].g, d.x, 1e-3, "top hi carries tint(dir)")
		assert_eq(colors[k * 6 + 3], colors[k * 6], "the hi flank shares the hi tint")
	var plain := _strip(Vector2(-3.0, 3.0))
	assert_eq((plain["colors"] as PackedColorArray)[0], Color.WHITE, "no tint: white")


func test_slab_follows_the_ground() -> void:
	var bumpy := func(dir: Vector3) -> float:
		var lon := rad_to_deg(atan2(-dir.z, dir.x))
		return GROUND + 2.0 * sin((lon - LON0) * MPD / 40.0)
	var slab := _strip(Vector2(-3.0, 3.0), true, RoadRibbon.UvMode.FLOW, Callable(), bumpy)
	var verts: PackedVector3Array = slab["verts"]
	var seen_low := false
	var seen_high := false
	for k in verts.size() / 6:
		var alt := _r(verts[k * 6]) - RADIUS - RoadTerrain.SURFACE_THICKNESS_M
		var want: float = bumpy.call((verts[k * 6] + _origin).normalized())
		assert_almost_eq(alt, want, 0.01, "the top rides the sampled ground")
		seen_low = seen_low or alt < GROUND - 1.0
		seen_high = seen_high or alt > GROUND + 1.0
	assert_true(seen_low and seen_high, "the stations resolved the bumps")


func test_legacy_piece_without_cum_starts_at_zero() -> void:
	var p := _piece(500.0, false)
	var slab := RoadRibbon.emit_strip(p[0], p[1], Vector2(-3.0, 3.0),
			RoadRibbon.Target.new(MPD, RADIUS, _origin, true, true), PITCH_DEG, _flat)
	assert_almost_eq((slab["uvs"] as PackedVector2Array)[0].x, 0.0, 1e-6)
	assert_gt((slab["verts"] as PackedVector3Array).size(), 0)


func test_degenerate_input_is_empty() -> void:
	var slab := RoadRibbon.emit_strip(PackedVector2Array([Vector2(1, 1)]),
			PackedFloat64Array(), Vector2(-1, 1), RoadRibbon.Target.new(MPD, RADIUS, Vector3.ZERO, true, true),
			PITCH_DEG, _flat)
	assert_eq((slab["faces"] as PackedVector3Array).size(), 0)


func test_bevelled_flanks_reach_the_ground_beyond_the_edges() -> void:
	var bevel := Vector2(RoadTerrain.EDGE_BEVEL_M, RoadTerrain.EDGE_BEVEL_M)
	var slab := _strip(Vector2(-3.0, 3.0), true, RoadRibbon.UvMode.FLOW, Callable(), Callable(), bevel)
	var verts: PackedVector3Array = slab["verts"]
	var norms: PackedVector3Array = slab["norms"]
	var top := RADIUS + GROUND + RoadTerrain.SURFACE_THICKNESS_M
	var bottom := RADIUS + GROUND - RoadTerrain.RIBBON_BURY_M
	var plain: PackedVector3Array = _strip(Vector2(-3.0, 3.0))["verts"]
	assert_eq(verts.size(), plain.size(), "the same vertices, only the feet move")
	for k in verts.size() / 6:
		var edge_hi := absf(_offset(verts[k * 6 + 2]))
		var foot_hi := absf(_offset(verts[k * 6 + 3]))
		var foot_lo := absf(_offset(verts[k * 6 + 5]))
		assert_almost_eq(_r(verts[k * 6 + 2]), top, 0.002, "the flank starts at the top's edge")
		assert_almost_eq(_r(verts[k * 6 + 3]), bottom, 0.002, "hi foot on the ground, buried")
		assert_almost_eq(_r(verts[k * 6 + 5]), bottom, 0.002, "lo foot on the ground, buried")
		assert_almost_eq(edge_hi, 3.0, 0.01, "the top keeps its width")
		assert_almost_eq(foot_hi, 3.0 + RoadTerrain.EDGE_BEVEL_M, 0.01, "hi foot beyond the edge")
		assert_almost_eq(foot_lo, 3.0 + RoadTerrain.EDGE_BEVEL_M, 0.01, "lo foot beyond the edge")
		# A ramp a wheel climbs: the rise over the run stays gentle.
		var rise := RoadTerrain.SURFACE_THICKNESS_M + RoadTerrain.RIBBON_BURY_M
		assert_lt(rad_to_deg(atan2(rise, foot_hi - edge_hi)), 15.0, "a gentle slope")
		# Its normal leans out of the road and up, not sideways.
		var up := (verts[k * 6 + 2] + _origin).normalized()
		assert_gt(norms[k * 6 + 2].dot(up), 0.95, "the hi flank faces mostly up")
		assert_gt(norms[k * 6 + 2].y, 0.0, "and out of the road (+perp, north)")
		assert_lt(norms[k * 6 + 4].y, 0.0, "the lo flank out of the other side")


func test_a_bevel_foot_reads_the_ground_where_it_lands() -> void:
	# The ground falls 30 cm a metre past the +perp edge: a foot under the edge would leave that step.
	var falls := func(dir: Vector3) -> float:
		return GROUND - (0.3 if rad_to_deg(asin(dir.y)) * MPD > 3.2 else 0.0)
	var bevel := Vector2(RoadTerrain.EDGE_BEVEL_M, RoadTerrain.EDGE_BEVEL_M)
	var slab := _strip(Vector2(-3.0, 3.0), true, RoadRibbon.UvMode.FLOW, Callable(), falls, bevel)
	var verts: PackedVector3Array = slab["verts"]
	for k in verts.size() / 6:
		assert_almost_eq(_r(verts[k * 6 + 3]), RADIUS + GROUND - 0.3 - RoadTerrain.RIBBON_BURY_M, 0.002,
				"the hi foot sits on the lower ground beside the road")
		assert_almost_eq(_r(verts[k * 6 + 2]), RADIUS + GROUND + RoadTerrain.SURFACE_THICKNESS_M, 0.002,
				"the top still rides the ground under its edge")


func test_highway_bevels_meet_in_the_median_without_crossing() -> void:
	var layout := RoadTerrain.lane_layout("highway", 4, 7.25)
	var strips: Array = layout["strips"]
	var b0 := RoadTerrain.edge_bevels(strips[0], layout)
	var b1 := RoadTerrain.edge_bevels(strips[1], layout)
	assert_almost_eq(b0.x, RoadTerrain.EDGE_BEVEL_M, 1e-9, "outer edge: the full bevel")
	assert_almost_eq(b1.y, RoadTerrain.EDGE_BEVEL_M, 1e-9, "outer edge: the full bevel")
	assert_almost_eq(b0.y, RoadTerrain.MEDIAN_GAP_M * 0.5, 1e-9, "median edge: half the gap")
	assert_almost_eq(b1.x, RoadTerrain.MEDIAN_GAP_M * 0.5, 1e-9, "median edge: half the gap")
	var left: PackedVector3Array = _strip(strips[0], true, RoadRibbon.UvMode.FLOW, Callable(), Callable(),
			b0)["verts"]
	var right: PackedVector3Array = _strip(strips[1], true, RoadRibbon.UvMode.FLOW, Callable(), Callable(),
			b1)["verts"]
	for k in left.size() / 6:
		assert_lt(_offset(left[k * 6 + 3]), _offset(right[k * 6 + 5]) + 0.01,
				"the left carriageway's foot stays on its side of the right one's")
	var single := RoadTerrain.lane_layout("road", 2, 3.0)
	assert_eq(RoadTerrain.edge_bevels(single["strips"][0], single),
			Vector2(RoadTerrain.EDGE_BEVEL_M, RoadTerrain.EDGE_BEVEL_M), "one strip: both edges outer")


func test_collision_follows_the_bevel() -> void:
	var bevel := Vector2(RoadTerrain.EDGE_BEVEL_M, RoadTerrain.EDGE_BEVEL_M)
	var vis := _strip(Vector2(-3.0, 3.0), true, RoadRibbon.UvMode.FLOW, Callable(), Callable(), bevel)
	var col := _strip(Vector2(-3.0, 3.0), false, RoadRibbon.UvMode.FLOW, Callable(), Callable(), bevel)
	assert_eq(col["faces"], vis["faces"], "the server collides with the ramp the client draws")
	var widest := 0.0
	for f in (col["faces"] as PackedVector3Array):
		widest = maxf(widest, absf(_offset(f)))
	assert_almost_eq(widest, 3.0 + RoadTerrain.EDGE_BEVEL_M, 0.01, "the collision reaches the feet")


## A polyline at the equator from (x, y) metre offsets east / north of LON0, with its along-metres.
func _metric_line(pts: Array) -> Array:
	var cl := PackedVector2Array()
	var cum := PackedFloat64Array()
	var along := 0.0
	for i in pts.size():
		var p: Vector2 = pts[i]
		if i > 0:
			along += p.distance_to(pts[i - 1])
		cl.append(Vector2(LON0 + p.x / MPD, LAT + p.y / MPD))
		cum.append(along)
	return [cl, cum]


## The point at [param t] (0..1) on the segment a-b, metres.
func _lerp_m(a: Vector2, b: Vector2, t: float) -> Vector2:
	return a + (b - a) * t


## How many of [param a]'s collision vertices [param b] also has (within 1 mm).
func _shared_vertices(a: PackedVector3Array, b: PackedVector3Array) -> int:
	var seen := {}
	var shared := 0
	for va in a:
		var key := "%.3f,%.3f,%.3f" % [va.x, va.y, va.z]
		if seen.has(key):
			continue
		seen[key] = true
		for vb in b:
			if va.distance_to(vb) < 0.001:
				shared += 1
				break
	return shared


func test_a_bend_is_mitred() -> void:
	# 200 m east, then 200 m turned 10 deg to the north.
	var turn := deg_to_rad(10.0)
	var b := Vector2(200.0, 0.0)
	var c := b + Vector2(cos(turn), sin(turn)) * 200.0
	var line := _metric_line([Vector2.ZERO, b, c])
	var slab := RoadRibbon.emit_strip(line[0], line[1], Vector2(-3.0, 3.0),
			RoadRibbon.Target.new(MPD, RADIUS, _origin, true, true), PITCH_DEG, _flat)
	var verts: PackedVector3Array = slab["verts"]
	var centre := RoadBridge.lonlat_to_dir((line[0] as PackedVector2Array)[1].x,
			(line[0] as PackedVector2Array)[1].y) * (RADIUS + GROUND + RoadTerrain.SURFACE_THICKNESS_M) - _origin
	# The station on the vertex: the one whose top's middle is the vertex.
	var k := -1
	for s in verts.size() / 6:
		if ((verts[s * 6] + verts[s * 6 + 1]) * 0.5).distance_to(centre) < 0.01:
			k = s
	assert_gt(k, 0, "a station on the vertex")
	if k < 0:
		return
	var hi := verts[k * 6]
	var lo := verts[k * 6 + 1]
	assert_almost_eq(hi.distance_to(lo), 6.0 / cos(turn * 0.5), 0.01, "the mitre is 1/cos(half the turn) wide")
	assert_almost_eq(hi.distance_to(centre), lo.distance_to(centre), 0.01, "centred on the vertex")
	# On the bisector: as far from the incoming edge line as from the outgoing one (both 3 m).
	var p := RoadTerrain.mitre_perp_deg((line[0] as PackedVector2Array)[0], (line[0] as PackedVector2Array)[1],
			(line[0] as PackedVector2Array)[2])
	assert_almost_eq(rad_to_deg(Vector2(p.x, p.y).angle_to(Vector2(0.0, 1.0))), -5.0, 0.05,
			"the bisector of north and the 10 deg turned perpendicular")


func test_two_tiles_pieces_meet_on_one_section() -> void:
	# The whole road bends 4 deg at B and again at C; the tile seam P is halfway along B-C. The pack
	# decimated the first tile's piece to A-P (B dropped) and kept the second's P-C-D.
	var b := Vector2(200.0, 0.0)
	var c := b + Vector2(cos(deg_to_rad(4.0)), sin(deg_to_rad(4.0))) * 200.0
	var d := c + Vector2(cos(deg_to_rad(8.0)), sin(deg_to_rad(8.0))) * 200.0
	var p := _lerp_m(b, c, 0.5)
	var whole := _metric_line([Vector2.ZERO, b, c, d])
	var wcl: PackedVector2Array = whole[0]
	var wcum: PackedFloat64Array = whole[1]
	var a_cl := PackedVector2Array([wcl[0], Vector2(LON0 + p.x / MPD, LAT + p.y / MPD)])
	var a_cum := PackedFloat64Array([0.0, 300.0])
	var b_cl := PackedVector2Array([a_cl[1], wcl[2], wcl[3]])
	var b_cum := PackedFloat64Array([300.0, wcum[2], wcum[3]])
	var target := RoadRibbon.Target.new(MPD, RADIUS, _origin, false, true)
	var bevel := Vector2(RoadTerrain.EDGE_BEVEL_M, RoadTerrain.EDGE_BEVEL_M)
	var loose_a: PackedVector3Array = RoadRibbon.emit_strip(a_cl, a_cum, Vector2(-3.0, 3.0), target, PITCH_DEG,
			_flat, RoadRibbon.UvMode.FLOW, 8.0, Callable(), RoadRibbon.Edges.new(bevel))["faces"]
	var loose_b: PackedVector3Array = RoadRibbon.emit_strip(b_cl, b_cum, Vector2(-3.0, 3.0), target, PITCH_DEG,
			_flat, RoadRibbon.UvMode.FLOW, 8.0, Callable(), RoadRibbon.Edges.new(bevel))["faces"]
	assert_eq(_shared_vertices(loose_a, loose_b), 0, "each piece on its own: a wedge at the seam")
	var joined_a: PackedVector3Array = RoadRibbon.emit_strip(a_cl, a_cum, Vector2(-3.0, 3.0), target, PITCH_DEG,
			_flat, RoadRibbon.UvMode.FLOW, 8.0, Callable(), RoadRibbon.Edges.new(bevel, whole))["faces"]
	var joined_b: PackedVector3Array = RoadRibbon.emit_strip(b_cl, b_cum, Vector2(-3.0, 3.0), target, PITCH_DEG,
			_flat, RoadRibbon.UvMode.FLOW, 8.0, Callable(), RoadRibbon.Edges.new(bevel, whole))["faces"]
	assert_eq(_shared_vertices(joined_a, joined_b), 4, "both edges and both feet shared at the seam")


func test_perp_on_line() -> void:
	var b := Vector2(200.0, 0.0)
	var c := b + Vector2(cos(deg_to_rad(10.0)), sin(deg_to_rad(10.0))) * 200.0
	var line := _metric_line([Vector2.ZERO, b, c])
	var cl: PackedVector2Array = line[0]
	var cum: PackedFloat64Array = line[1]
	assert_eq(RoadTerrain.perp_on_line(cl, cum, -5.0), Vector2.ZERO, "before the line")
	assert_eq(RoadTerrain.perp_on_line(cl, cum, 500.0), Vector2.ZERO, "past the line")
	assert_eq(RoadTerrain.perp_on_line(PackedVector2Array(), PackedFloat64Array(), 0.0), Vector2.ZERO)
	assert_eq(RoadTerrain.perp_on_line(cl, cum, 100.0), RoadTerrain.perp_deg(cl[0], cl[1]), "first segment")
	assert_eq(RoadTerrain.perp_on_line(cl, cum, 300.0), RoadTerrain.perp_deg(cl[1], cl[2]), "second segment")
	assert_eq(RoadTerrain.perp_on_line(cl, cum, 200.0), RoadTerrain.mitre_perp_deg(cl[0], cl[1], cl[2]),
			"on the vertex: the mitre")
	assert_eq(RoadTerrain.perp_on_line(cl, cum, 0.0), RoadTerrain.perp_deg(cl[0], cl[1]), "the first point")
	assert_eq(RoadTerrain.perp_on_line(cl, cum, 400.0), RoadTerrain.perp_deg(cl[1], cl[2]), "the last point")
