@tool
class_name GradeBed
## The bed of a grade-limited line — a railway's ballast, a graded road's
## asphalt — and the ground's answer to it.
##
## Two jobs, one file, because they must agree to the bit:
##
##   · [method build_piece] extrudes the bed along a chunk's stretch of track
##     at the PROFILE's altitude (GradeProfile.z_track_at), not the terrain's:
##     a level top the width of the bed plus two skirts falling to the
##     ground (or SKIRT_BURY_M under it) so a shallow dip shows no daylight
##     under the line. The same function yields the visual arrays and the
##     collision triangles, so what is drawn is what is walked on.
##
##   · [method apply] is the per-vertex terrain rule: where a cutting runs, a
##     grid vertex inside its band is lowered to the cutting's floor or wall.
##     The same context also carries the TERRAIN PADS under the buildings
##     (PadBed), applied after the cutting on what it left: they share the
##     finest-grid gate, the chunk-plus-neighbours reach and the refinement
##     patch, so a chunk holding both carves both or neither and the two
##     never disagree on a shared vertex.
##     It runs in BOTH PlanetChunk vertex loops (mesh and collision) on the
##     pieces of the chunk AND its eight neighbours — road records are an exact
##     partition per HEALPix pixel, so a vertex near a pixel edge would
##     otherwise not see the track just across it, and the two chunks sharing
##     that edge would carve it differently.



## The C# twin of the line part of [method apply] (GradeCarveNative.cs):
## the nearest-piece search and the cutting rule, bit-identical, ~5× faster —
## a refined cell re-carves 64 sub-vertices. Loaded lazily; without the
## assembly (or with use_native off, tests) the GDScript below runs.
static var use_native := true
static var _native_tried := false
static var _native_script: Script = null
## A cell of PadBed.cells_of no pad reaches.
const NO_PADS: Array = []
## No laps wanted (apply).
const NO_LAPS: Dictionary = {}


static func native_available() -> bool:
	if not _native_tried:
		_native_tried = true
		_native_script = NativeScript.load_usable("res://scenes/planet/native/GradeCarveNative.cs",
				["AddPiece", "AddProfile", "Apply"])
	return _native_script != null


## A GradeCarveNative holding [param pieces] and their [param profiles]
## (fid → profile), or null without the assembly.
static func make_native(pieces: Array, profiles: Dictionary) -> RefCounted:
	if not use_native or not native_available() or pieces.is_empty():
		return null
	var n: RefCounted = _native_script.new()
	for r in pieces:
		n.AddPiece(r.get("centerline", PackedVector2Array()),
				r.get("_cum_lengths", PackedFloat64Array()), int(r.get("feature_id", -1)))
	for fid: int in profiles:
		var prof: Dictionary = profiles[fid]
		if prof.is_empty():
			continue
		var kinds := PackedInt32Array()
		var depths := PackedFloat64Array()
		for seg in prof["segments"]:
			kinds.append(int(seg["kind"]))
			depths.append(float(seg["max_depth"]))
		n.AddProfile(fid, prof["knots_along"], prof["knots_z"], prof["seg_lo"], kinds, depths,
				float(prof["hw_m"]), prof.has("hw0_m"), float(prof.get("hw0_m", 0.0)),
				float(prof.get("hw1_m", 0.0)), float(prof["along0"]), float(prof["along1"]),
				float(prof.get("wall_slope", GradeSettings.GORGE_WALL_SLOPE)),
				float(prof.get("floor_margin_k", 1.0)), float(prof.get("bed_sink_m", 0.0)),
				float(prof.get("crust_overlap_m", 0.0)))
	return n


## The grade-limited records among [param roads] (railways, graded roads).
static func profiled_pieces(roads: Array) -> Array:
	var out: Array = []
	for r in roads:
		if GradeSettings.is_profiled(r):
			out.append(r)
	return out


## Profiled pieces of the chunk (hp_nside, hp_ipix) plus its eight neighbours,
## deduplicated — the candidate set of every vertex the chunk owns. Lava
## flows (their own pack kind) are profiled lines too and come along.
static func gather_pieces(data: PlanetData, hp_nside: int, hp_ipix: int) -> Array:
	var out: Array = []
	var seen := {}
	var pix: Array = [hp_ipix]
	for nb in HEALPix.get_neighbors_nest(hp_nside, hp_ipix).values():
		if int(nb) >= 0:
			pix.append(int(nb))
	var has_lava := data.has_lava()
	for ip in pix:
		var lines: Array = data.get_roads_for_chunk(hp_nside, int(ip))
		if has_lava:
			lines = lines + data.get_lava_for_chunk(hp_nside, int(ip))
		for r in lines:
			if not GradeSettings.is_profiled(r):
				continue
			var cum: PackedFloat64Array = r.get("_cum_lengths", PackedFloat64Array())
			if cum.is_empty():
				continue
			var key := "%d_%.3f" % [int(r.get("feature_id", -1)), cum[0]]
			if seen.has(key):
				continue
			seen[key] = true
			out.append(r)
	return out


## Cuttings are carved only into the FINEST grid, and only when that grid is
## fine enough to show one — on/off, never faded, so the LOD0 mesh and the
## fine collision (same grid) carve identically. Coarser LODs stay untouched:
## their skirt hides the step against a carved neighbour.
static func carve_enabled(data: PlanetData, hp_nside: int, vtx_spacing_m: float) -> bool:
	if hp_nside <= 0 or hp_nside != (1 << maxi(data.max_quadtree_depth, 0)):
		return false
	return vtx_spacing_m > 0.0 and vtx_spacing_m <= GradeSettings.CARVE_MAX_VTX_SPACING_M


## The per-chunk context of [method apply]: {} when this chunk has nothing to
## carve (no profiled line nearby, or the grid is too coarse).
static func make_ctx(data: PlanetData, hp_nside: int, hp_ipix: int,
		vtx_spacing_m: float) -> Dictionary:
	if not has_work(data) or not carve_enabled(data, hp_nside, vtx_spacing_m):
		return {}
	var ctx := _gather_ctx(data, hp_nside, hp_ipix)
	if not ctx.is_empty():
		ctx["floor_margin"] = floor_margin_m(vtx_spacing_m)
		var mpd := float(ctx["m_per_deg"])
		# What the many sub-vertices of a city ask of its many pads: see [method apply], GradeRefine.
		var indexed := PadBed.cells_and_frames_of(ctx["pads"], mpd)
		ctx["pad_cells"] = indexed[0]
		ctx["pad_cell_frames"] = indexed[1]
		var pad_native := PadBed.make_native(ctx["pads"], indexed, mpd)
		if pad_native != null:
			ctx["pad_native"] = pad_native
		var areas := {}
		for cell: Vector2i in indexed[0]:
			areas[cell] = VillageRoadBed.areas_of(indexed[0][cell])
		ctx["pad_cell_areas"] = areas
		ctx["village_road_cells"] = VillageRoadBed.cells_of(ctx["village_roads"], mpd)
		ctx["refine_pads"] = (ctx["pads"] as Array).filter(func(rec: Dictionary) -> bool:
				return not VillageBed.pad_on_plane(rec, ctx["villages"], mpd))
	return ctx


## The context of the COARSE-LOD shave: on a grid too coarse for the cutting
## (every visual LOD but the finest), the terrain within half-width + 1.5
## vertex pitches of a line is clamped to the bed top on ground / cutting
## runs, so the bed is not pierced by an uncarved surface interpolated from
## vertices metres above it. Visual only — the collision is always built on
## the fine grid with make_ctx() — and never wider than the true cutting
## would be at that pitch. {} when nothing is nearby, the fine carve applies or the grid is coarser than
## GradeSettings.COARSE_SHAVE_MAX_VTX_SPACING_M.
static func make_coarse_ctx(data: PlanetData, hp_nside: int, hp_ipix: int,
		vtx_spacing_m: float) -> Dictionary:
	if not has_work(data) or vtx_spacing_m <= 0.0 or carve_enabled(data, hp_nside, vtx_spacing_m) \
			or vtx_spacing_m > GradeSettings.COARSE_SHAVE_MAX_VTX_SPACING_M:
		return {}
	var ctx := _gather_ctx(data, hp_nside, hp_ipix)
	if not ctx.is_empty():
		ctx["coarse_band_m"] = 1.5 * vtx_spacing_m
	return ctx


## Does [param data] carry anything this file shapes the ground with: a profiled line, a building
## pad, a village's common ground?
static func has_work(data: PlanetData) -> bool:
	return data.has_profiled_lines() or data.has_pads() or data.has_village_beds()


## The profiled lines round a chunk: {pieces, profiles, m_per_deg, native}.
static func _gather_lines(data: PlanetData, hp_nside: int, hp_ipix: int) -> Dictionary:
	var pieces: Array = []
	var profiles := {}
	if data.has_profiled_lines():
		for r in gather_pieces(data, hp_nside, hp_ipix):
			var fid := int(r.get("feature_id", -1))
			if not profiles.has(fid):
				profiles[fid] = data.get_grade_profile(fid, hp_nside)
			if (profiles[fid] as Dictionary).is_empty():
				continue
			pieces.append(r)
	profiles = slice_profiles(pieces, profiles)
	return {"pieces": pieces, "profiles": profiles, "m_per_deg": data.radius * PI / 180.0,
			"native": make_native(pieces, profiles)}


static func _gather_ctx(data: PlanetData, hp_nside: int, hp_ipix: int) -> Dictionary:
	var ctx := _gather_lines(data, hp_nside, hp_ipix)
	var pads: Array = data.pads_for_chunk(hp_nside, hp_ipix) if data.has_pads() else []
	var villages: Array = data.village_beds_for_chunk(hp_nside, hp_ipix) if data.has_village_beds() else []
	var village_roads: Array = data.village_roads_for_chunk(hp_nside, hp_ipix) if not villages.is_empty() else []
	if (ctx["pieces"] as Array).is_empty() and pads.is_empty() and villages.is_empty():
		return {}
	ctx.merge({"pads": pads, "villages": villages, "village_roads": village_roads})
	return ctx


## The ground under the scattered objects of a chunk of any level (NovaScatter): a raw relief, cut by the profiled
## lines as the FINEST grid is ([method apply]) — the same answer at every level of detail and on the server. The pads
## and the villages are left out: nothing is laid there (NovaClearance). The lines are read at the first question, for
## most layers never ask. One chunk, one thread.
class CutGround extends RefCounted:
	## Farther than this from a line's bed (m), its cutting's wall has met the ground: a run deeper than
	## GradeSettings.TUNNEL_MIN_COVER_M is a tunnel.
	const WALL_REACH_M := GradeSettings.TUNNEL_MIN_COVER_M / GradeSettings.GORGE_WALL_SLOPE + GradeSettings.GORGE_BAND_MARGIN_M
	## Above any ground (m): [method near] asks the coarse rule where it lowers this.
	const SKY_M := 1.0e6
	## A line this little under the ground (m) leaves no wall to speak of.
	const SHALLOW_M := 0.5

	var _data: PlanetData
	var _nside: int
	var _ipix: int
	var _raw: Callable
	var _ctx := {}
	var _read := false

	func _init(data: PlanetData, hp_nside: int, hp_ipix: int, raw: Callable) -> void:
		_data = data
		_nside = hp_nside
		_ipix = hp_ipix
		_raw = raw

	## The height (m) of the ground at unit [param dir], NAN where the raw relief has none.
	func height(dir: Vector3) -> float:
		var h := float(_raw.call(dir))
		if is_nan(h) or _lines().is_empty():
			return h
		return GradeBed.apply(h, HEALPix.vec2lonlat(dir), _ctx)

	## Can a cutting come within [param reach_m] of unit [param dir]? Where a line runs that close, lower than the ground.
	func near(dir: Vector3, reach_m: float) -> bool:
		if _lines().is_empty():
			return false
		var look := _ctx.duplicate()
		look["coarse_band_m"] = WALL_REACH_M + float(_ctx["floor_margin"]) + reach_m
		var bed := GradeBed.apply(SKY_M, HEALPix.vec2lonlat(dir), look)
		return bed < SKY_M and float(_raw.call(dir)) > bed + SHALLOW_M

	func _lines() -> Dictionary:
		if not _read:
			_read = true
			var finest := 1 << maxi(_data.max_quadtree_depth, 0)
			var pitch := HEALPix.pixel_side_length(finest, _data.radius) / float(maxi(_data.chunk_resolution, 1))
			if _data.has_profiled_lines() and GradeBed.carve_enabled(_data, finest, pitch):
				var ctx := GradeBed._gather_lines(_data, _nside, _ipix)
				if not (ctx["pieces"] as Array).is_empty():
					ctx["floor_margin"] = GradeBed.floor_margin_m(pitch)
					_ctx = ctx
		return _ctx


## [param profiles] (fid → profile) cut down to the along-range [param pieces]
## cover, plus GradeProfile.SLICE_MARGIN_M: every reader of a chunk context
## (the carve rule, its C# twin, the refinement, the bore tests) asks about an
## along found ON those pieces, so the answers are unchanged — but a context
## no longer drags a whole line round the planet (200 k knots, copied into
## the C# twin once per chunk). A profile none of the pieces carries is dropped.
static func slice_profiles(pieces: Array, profiles: Dictionary) -> Dictionary:
	var ranges := {}
	for r in pieces:
		var cum: PackedFloat64Array = r.get("_cum_lengths", PackedFloat64Array())
		if cum.is_empty():
			continue
		var fid := int(r.get("feature_id", -1))
		var cur: Vector2 = ranges.get(fid, Vector2(INF, -INF))
		ranges[fid] = Vector2(minf(cur.x, cum[0]), maxf(cur.y, cum[cum.size() - 1]))
	var out := {}
	for fid: int in ranges:
		var prof: Dictionary = profiles.get(fid, {})
		if prof.is_empty():
			continue
		var rg: Vector2 = ranges[fid]
		out[fid] = GradeProfile.slice(prof, rg.x - GradeProfile.SLICE_MARGIN_M,
				rg.y + GradeProfile.SLICE_MARGIN_M)
	return out


## How far the cutting's flat floor reaches past the bed, for a grid whose
## refined sub-cells are [param vtx_spacing_m] / REFINE_K apart: the wall's
## triangulation starts one sub-cell before its analytic foot, so the foot
## must stand at least that far from the bed.
static func floor_margin_m(vtx_spacing_m: float) -> float:
	return maxf(GradeSettings.GORGE_FLOOR_MARGIN_M,
			vtx_spacing_m / float(GradeSettings.REFINE_K) + 0.3)


## The carved height of a terrain vertex at [param lonlat] whose raw height is
## [param h] (metres above the radius), given [param ctx] from [method make_ctx].
##
## On a GROUND or GORGE run the ground is clamped to the cutting's cross
## section: a level floor GORGE_FLOOR_MARGIN_M past the bed, then a wall
## rising GORGE_WALL_SLOPE per metre. `min` — never raised: where the terrain
## is already below the track nothing happens (that is the skirts' or the
## viaduct's business). Tunnel and viaduct runs leave the terrain alone.
##
## Then the pads of [param ctx], if any, level the result (PadBed.apply) —
## those DO raise the ground as well as cut it.
##
## [param laps], when given (GradeRefine under TerrainProfiler), gets each rule's time (µs): b_line,
## b_village, b_pads, b_vroads.
static func apply(h: float, lonlat: Vector2, ctx: Dictionary, laps: Dictionary = NO_LAPS) -> float:
	if ctx.is_empty():
		return h
	var timed := not laps.is_empty()
	var t := Time.get_ticks_usec() if timed else 0
	var mpd := float(ctx["m_per_deg"])
	# The cell of the per-cell indices (make_ctx: pads, their frames and areas, village road segments).
	var cell := PadBed.cell_of(lonlat, mpd)
	var coarse: bool = ctx.has("coarse_band_m")
	var out := h
	var pieces: Array = ctx.get("pieces", [])
	var native: RefCounted = ctx.get("native", null)
	if native != null:
		if coarse:
			out = native.Apply(out, lonlat, mpd, 1, float(ctx["coarse_band_m"]))
		else:
			out = native.Apply(out, lonlat, mpd, 0,
					float(ctx.get("floor_margin", GradeSettings.GORGE_FLOOR_MARGIN_M)))
	elif not pieces.is_empty():
		var q := GradeGeom.nearest_on_pieces(pieces, lonlat, mpd)
		if q["hit"]:
			var prof: Dictionary = (ctx["profiles"] as Dictionary).get(int(q["fid"]), {})
			if not prof.is_empty():
				if coarse:
					out = shaved_height(out, prof, float(q["along"]), float(q["lat_m"]),
							float(ctx["coarse_band_m"]))
				else:
					out = carved_height(out, prof, float(q["along"]), float(q["lat_m"]),
							float(ctx.get("floor_margin", GradeSettings.GORGE_FLOOR_MARGIN_M)))
	if timed:
		t = _lap(laps, "b_line", t)
	# A village's common ground, then the pads levelling what it and the cutting
	# left, never the other way round: a building's apron beside a graded road
	# meets the road bed, and a village's buildings stand on its gentle plane.
	var villages: Array = ctx.get("villages", [])
	if not villages.is_empty():
		out = VillageBed.apply(out, lonlat, villages, mpd)
	if timed:
		t = _lap(laps, "b_village", t)
	var pads: Array = ctx.get("pads", [])
	if not pads.is_empty():
		if coarse:
			out = PadBed.shaved(out, lonlat, pads, mpd, float(ctx["coarse_band_m"]))
		else:
			var pad_frames: Array = NO_PADS
			if ctx.has("pad_cells"):
				pads = (ctx["pad_cells"] as Dictionary).get(cell, NO_PADS)
				pad_frames = (ctx.get("pad_cell_frames", {}) as Dictionary).get(cell, NO_PADS)
			if ctx.has("pad_native"):
				# PadBed.apply on the same cell's pads, in C# (PadBedNative), to the bit.
				out = (ctx["pad_native"] as RefCounted).call("Apply", out, lonlat)
			else:
				out = PadBed.apply(out, lonlat, pads, mpd, pad_frames)
	if timed:
		t = _lap(laps, "b_pads", t)
	# The roads drawn in a village take their own width back from the pads (VillageRoadBed).
	var village_roads: Array = ctx.get("village_roads", [])
	if not village_roads.is_empty():
		if ctx.has("village_road_cells"):
			# The cell's own lists (make_ctx): the segments that can reach it, its pads' layout areas.
			out = VillageRoadBed.apply(out, lonlat, village_roads, villages, mpd, pads,
					(ctx["village_road_cells"] as Dictionary).get(cell, NO_PADS),
					(ctx["pad_cell_areas"] as Dictionary).get(cell, NO_PADS) if ctx.has("pad_cells") else null)
		else:
			out = VillageRoadBed.apply(out, lonlat, village_roads, villages, mpd, pads)
	if timed:
		_lap(laps, "b_vroads", t)
	return out


static func _lap(laps: Dictionary, key: String, since: int) -> int:
	var now := Time.get_ticks_usec()
	laps[key] = int(laps.get(key, 0)) + now - since
	return now


## What TileFrameNative.Normals needs to apply [param ctx] to a probe as [method apply] does:
## [native, mode, param, served]. served = false when only GDScript can (pads, a village's ground, or
## the pieces without their C# twin): the vertices the context moved then stay on the GDScript path.
static func native_args(ctx: Dictionary) -> Array:
	var native: RefCounted = ctx.get("native", null)
	var pieces: Array = ctx.get("pieces", [])
	var pads: Array = ctx.get("pads", [])
	var served: bool = pads.is_empty() and (ctx.get("villages", []) as Array).is_empty() \
			and (native != null or pieces.is_empty())
	if ctx.has("coarse_band_m"):
		return [native, 1, float(ctx["coarse_band_m"]), served]
	return [native, 0, float(ctx.get("floor_margin", GradeSettings.GORGE_FLOOR_MARGIN_M)), served]


## The coarse-LOD rule (see make_coarse_ctx): within hw + [param band_m] of
## the line, on ground / cutting runs, the terrain is clamped to the bed top.
static func shaved_height(h: float, prof: Dictionary, along: float, lat_m: float,
		band_m: float) -> float:
	var seg := GradeProfile.segment_at(prof, along)
	if seg.is_empty():
		return h
	var kind := int(seg["kind"])
	if kind != GradeSettings.Kind.GROUND and kind != GradeSettings.Kind.GORGE:
		return h
	if absf(lat_m) > GradeProfile.hw_at(prof, along) + float(prof.get("crust_overlap_m", 0.0)) \
			+ band_m:
		return h
	return minf(h, GradeProfile.z_track_at(prof, along))


## The cross-section rule of [method apply], on the track-relative
## coordinates (along, lat_m) of a vertex; the flat floor reaches
## [param floor_margin] past the bed.
static func carved_height(h: float, prof: Dictionary, along: float, lat_m: float,
		floor_margin: float = GradeSettings.GORGE_FLOOR_MARGIN_M) -> float:
	var seg := GradeProfile.segment_at(prof, along)
	if seg.is_empty():
		return h
	var kind := int(seg["kind"])
	if kind != GradeSettings.Kind.GROUND and kind != GradeSettings.Kind.GORGE:
		return h
	# A road / railway profile carries no wall_slope / floor_margin_k (the
	# defaults below, bit-identical to the constants); a lava flow does.
	var wall_slope: float = prof.get("wall_slope", GradeSettings.GORGE_WALL_SLOPE)
	var hw_floor: float = GradeProfile.hw_at(prof, along) \
			+ floor_margin * float(prof.get("floor_margin_k", 1.0))
	# A lava channel's floor sits bed_sink_m under its surface (0 on a road).
	var sink: float = prof.get("bed_sink_m", 0.0)
	var depth: float = maxf(GradeSettings.TUNNEL_MIN_COVER_M, float(seg["max_depth"])) + sink
	var band: float = hw_floor + depth / wall_slope + GradeSettings.GORGE_BAND_MARGIN_M
	var d := absf(lat_m)
	if d > band:
		return h
	var zt := GradeProfile.z_track_at(prof, along) - sink
	var wall := zt + maxf(0.0, d - hw_floor) * wall_slope
	return minf(h, wall)


## Extrude the bed along one chunk's piece of track.
##
## [param cl]/[param cum] — the piece (absolute along-metres).
## [param profile] — the railway's profile; [param exclusions] — the viaduct
## intervals of that railway (the bed stops at a deck).
## [param target] — RoadRibbon.Target: the body's scale; the float32-snapped
## local origin the vertices are stated in; whether to also build
## vertices/normals/uvs/indices (want_visual); and whether to wind the collision
## faces so their geometric normal points OUT of the bed (outward true) or into
## it (false): the caller matches the chunk grid's own winding, which
## PlanetTerrain flips once for the navmesh.
## [param sampler] — `func(dir) -> altitude`, for the skirt bottoms.
## [param max_step_m] — longest run between two stations.
## [param uv_mode] / [param tint] — the top's texturing, see RoadRibbon
## (a highway on the corundum plateau: lane UVs, vertex-tinted). `func(dir, height_m) -> Color`: the height is the
## [param sampler]'s, at the chunk's own level. Left out, the tint sampled it at the finest level, whose tiles a
## coarse chunk never asks for: the mesh passed for provisional and was built again at every launch.
## [param whole_line] — [centerline, cum] of the WHOLE line (PlanetData.get_whole_road), or empty: each
## piece's first and last stations take its perpendicular (RoadTerrain.perp_on_line), so the pieces of two
## tiles, decimated apart, end on the same section — no wedge at the seam. Inner vertices are mitred.
##
## Returns {verts, norms, uvs, colors, indices, side_indices, faces, median}:
## the first five for a road group (indices are 0-based on `verts`; `indices`
## the top's triangles, `side_indices` the skirts' — so the engraved corundum
## can stay on the top), `faces` the collision triangles, both local to
## the origin. `median` is the
## {verts, norms, uvs, indices} of a highway's central strip, for the
## STRUCTURE material's group (empty arrays when the road has no median).
## The collision is always the whole bed: one slab across the median.
static func build_piece(cl: PackedVector2Array, cum: PackedFloat64Array, profile: Dictionary,
		exclusions: Array, target: RoadRibbon.Target, sampler: Callable, max_step_m: float,
		uv_mode: int = RoadRibbon.UvMode.FLOW, tint: Callable = Callable(),
		whole_line: Array = []) -> Dictionary:
	var m_per_deg := target.m_per_deg
	var radius := target.radius
	var origin := target.origin
	var want_visual := target.want_visual
	var outward := target.outward
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var side_indices := PackedInt32Array()
	var faces := PackedVector3Array()
	var md_verts := PackedVector3Array()
	var md_norms := PackedVector3Array()
	var md_uvs := PackedVector2Array()
	var md_indices := PackedInt32Array()
	var median := {"verts": md_verts, "norms": md_norms, "uvs": md_uvs,
			"indices": md_indices}
	var out := {"verts": verts, "norms": norms, "uvs": uvs, "colors": colors,
			"indices": indices, "side_indices": side_indices, "faces": faces,
			"median": median}
	if cl.size() < 2 or cum.size() != cl.size() or profile.is_empty():
		return out
	var hw_m: float = float(profile["hw_m"])
	var road_type := str(profile.get("road_type", "railway"))
	var tile_m := GradeSettings.tile_size_of(road_type)
	var layout := RoadTerrain.lane_layout(road_type, int(profile.get("lanes", 0)), hw_m)
	var strips: Array = layout["strips"]
	var md_strip: Vector2 = layout["median"]
	var has_median := md_strip != Vector2.ZERO
	var tinted := tint.is_valid()
	var step := maxf(max_step_m, 0.5)
	var knots: PackedFloat64Array = profile["knots_along"]
	var seg_lo: PackedFloat64Array = profile["seg_lo"]

	var whole_cl: PackedVector2Array = whole_line[0] if whole_line.size() == 2 else PackedVector2Array()
	var whole_cum: PackedFloat64Array = whole_line[1] if whole_line.size() == 2 else PackedFloat64Array()
	var have_whole := whole_cl.size() >= 2

	var pieces: Array = [[cl, cum]]
	if not exclusions.is_empty():
		pieces = RoadCut.split(cl, cum, exclusions)

	for piece in pieces:
		var pcl: PackedVector2Array = piece[0]
		var pcum: PackedFloat64Array = piece[1]
		if pcl.size() < 2:
			continue
		# Station positions of this piece: top L/R, skirt bottom L/R, and the
		# frame (centre point, perpendicular, top radius) to place the extra
		# top vertices of a lane layout at any lateral offset.
		var st_tl := PackedVector3Array()
		var st_tr := PackedVector3Array()
		var st_bl := PackedVector3Array()
		var st_br := PackedVector3Array()
		var st_along := PackedFloat64Array()
		var st_up := PackedVector3Array()
		var st_pt := PackedVector2Array()
		var st_perp := PackedVector2Array()
		var st_top := PackedFloat64Array()
		# Half-width per station (constant hw_m on a road; a lava flow widens).
		var st_hw := PackedFloat64Array()
		# The ground's height under the two edges, for the tint.
		var st_hl := PackedFloat64Array()
		var st_hr := PackedFloat64Array()
		# The start of the last segment laid, for the mitre of the next one's first station.
		var prev_p := Vector2.ZERO
		var has_prev := false
		for i in pcl.size() - 1:
			var p0 := pcl[i]
			var p1 := pcl[i + 1]
			var a0: float = pcum[i]
			var a1: float = pcum[i + 1]
			var seg_perp := RoadTerrain.perp_deg(p0, p1)
			if seg_perp == Vector2.ZERO or a1 - a0 <= 1e-9:
				continue
			var last_seg := i == pcl.size() - 2
			var alongs := _stations(a0, a1, step, knots, seg_lo, last_seg)
			for along in alongs:
				var frac: float = (along - a0) / (a1 - a0)
				# The end point itself on the last station: the next tile starts its piece on it.
				var pt := p1 if absf(along - a1) < 1e-6 else p0 + (p1 - p0) * frac
				var perp := seg_perp
				if has_prev and absf(along - a0) < 1e-6:
					perp = RoadTerrain.mitre_perp_deg(prev_p, p0, p1)
				if have_whole and (st_tl.is_empty() or (last_seg and absf(along - a1) < 1e-6)):
					var wp := RoadTerrain.perp_on_line(whole_cl, whole_cum, along)
					if wp != Vector2.ZERO:
						perp = wp
				var zt := GradeProfile.z_track_at(profile, along)
				# A lava crust is wider than its floor (buried in the banks).
				var hw_st := GradeProfile.hw_at(profile, along) \
						+ float(profile.get("crust_overlap_m", 0.0))
				var hw_deg := hw_st / m_per_deg
				var pl := pt + perp * hw_deg
				var pr := pt - perp * hw_deg
				var dl := RoadBridge.lonlat_to_dir(pl.x, pl.y)
				var dr := RoadBridge.lonlat_to_dir(pr.x, pr.y)
				var top := radius + zt + RoadTerrain.SURFACE_THICKNESS_M
				var hl: float = float(sampler.call(dl))
				var hr: float = float(sampler.call(dr))
				var bot_l := radius + minf(zt, hl) - GradeSettings.SKIRT_BURY_M
				var bot_r := radius + minf(zt, hr) - GradeSettings.SKIRT_BURY_M
				st_tl.append(PlanetChunk.snap_to_f32(dl * top - origin))
				st_tr.append(PlanetChunk.snap_to_f32(dr * top - origin))
				st_bl.append(PlanetChunk.snap_to_f32(dl * bot_l - origin))
				st_br.append(PlanetChunk.snap_to_f32(dr * bot_r - origin))
				st_along.append(along)
				st_up.append((dl + dr).normalized())
				st_pt.append(pt)
				st_perp.append(perp)
				st_top.append(top)
				st_hw.append(hw_st)
				st_hl.append(hl)
				st_hr.append(hr)
			prev_p = p0
			has_prev = true
		var n := st_tl.size()
		if n < 2:
			continue
		# Collision: three quads per station pair — the WHOLE bed, median
		# included (a wheel rolls flat across it).
		for k in n - 1:
			_quad(faces, st_tl[k], st_tl[k + 1], st_tr[k], st_tr[k + 1], outward)
			_quad(faces, st_bl[k], st_bl[k + 1], st_tl[k], st_tl[k + 1], outward)
			_quad(faces, st_tr[k], st_tr[k + 1], st_br[k], st_br[k + 1], outward)
		if not want_visual:
			continue
		# Visual: per station, two top vertices per strip (hi / lo — the +perp
		# side first, like st_tl / st_tr), then left skirt top/bottom and
		# right skirt top/bottom, so each face keeps its own normal.
		var n_strips := strips.size()
		var stride := 2 * n_strips + 4
		var base := verts.size()
		var md_base := md_verts.size()
		for k in n:
			var up: Vector3 = st_up[k]
			var left: Vector3 = (st_tl[k] - st_tr[k]).normalized()
			var along: float = st_along[k]
			var u: float = along / tile_m
			var skirt_l: float = st_tl[k].distance_to(st_bl[k]) / tile_m
			var skirt_r: float = st_tr[k].distance_to(st_br[k]) / tile_m
			var hw_st: float = st_hw[k]
			var hw_deg := hw_st / m_per_deg
			# A lava flow's strip scales with its width; a road's ratio is 1.0.
			var w_scale := hw_st / hw_m
			var col_l: Color = Color.WHITE
			var col_r: Color = Color.WHITE
			if tinted:
				col_l = tint.call(RoadBridge.lonlat_to_dir(
						st_pt[k].x + st_perp[k].x * hw_deg, st_pt[k].y + st_perp[k].y * hw_deg), st_hl[k])
				col_r = tint.call(RoadBridge.lonlat_to_dir(
						st_pt[k].x - st_perp[k].x * hw_deg, st_pt[k].y - st_perp[k].y * hw_deg), st_hr[k])
			for strip in strips:
				var s: Vector2 = strip
				for off in [s.y, s.x]:
					var o: float = off
					var t := (o + hw_m) / (2.0 * hw_m)   # 0 at the -hw edge, 1 at +hw
					verts.append(_top_at(st_pt[k], st_perp[k], o * w_scale, m_per_deg, st_top[k],
							origin, st_tl[k], st_tr[k], hw_st))
					norms.append(up)
					uvs.append(RoadRibbon.surface_uv(uv_mode, along, o, s, tile_m))
					colors.append(col_r.lerp(col_l, t))
			verts.append(st_tl[k]); norms.append(left); colors.append(col_l)
			uvs.append(RoadRibbon.flank_uv(uv_mode, along, 0.0, tile_m))
			verts.append(st_bl[k]); norms.append(left); colors.append(col_l)
			uvs.append(RoadRibbon.flank_uv(uv_mode, along, skirt_l * tile_m, tile_m))
			verts.append(st_tr[k]); norms.append(-left); colors.append(col_r)
			uvs.append(RoadRibbon.flank_uv(uv_mode, along, 0.0, tile_m))
			verts.append(st_br[k]); norms.append(-left); colors.append(col_r)
			uvs.append(RoadRibbon.flank_uv(uv_mode, along, skirt_r * tile_m, tile_m))
			if has_median:
				for off in [md_strip.y, md_strip.x]:
					var o: float = off
					md_verts.append(_top_at(st_pt[k], st_perp[k], o * w_scale, m_per_deg, st_top[k],
							origin, st_tl[k], st_tr[k], hw_st))
					md_norms.append(up)
					md_uvs.append(Vector2(u, o / tile_m))
		for k in n - 1:
			var a := base + k * stride
			var b := a + stride
			for si in n_strips:
				_quad_idx(indices, a + 2 * si, b + 2 * si, a + 2 * si + 1, b + 2 * si + 1)
			var sk := 2 * n_strips
			_quad_idx(side_indices, a + sk + 1, b + sk + 1, a + sk, b + sk)          # left skirt (bottom → top)
			_quad_idx(side_indices, a + sk + 2, b + sk + 2, a + sk + 3, b + sk + 3)  # right skirt (top → bottom)
			if has_median:
				var ma := md_base + k * 2
				_quad_idx(md_indices, ma, ma + 2, ma + 1, ma + 3)
	out["verts"] = verts
	out["norms"] = norms
	out["uvs"] = uvs
	out["colors"] = colors
	out["indices"] = indices
	out["side_indices"] = side_indices
	out["faces"] = faces
	median["verts"] = md_verts
	median["norms"] = md_norms
	median["uvs"] = md_uvs
	median["indices"] = md_indices
	return out


## A top vertex at lateral offset [param off_m] of a station. The bed's two
## edges are the stored (float32-snapped) stations themselves, so a strip
## that ends on an edge meets the skirt exactly; an inner offset is placed on
## the same sphere as the edges.
static func _top_at(pt: Vector2, perp: Vector2, off_m: float, m_per_deg: float,
		top_r: float, origin: Vector3, edge_l: Vector3, edge_r: Vector3,
		hw_m: float) -> Vector3:
	if is_equal_approx(off_m, hw_m):
		return edge_l
	if is_equal_approx(off_m, -hw_m):
		return edge_r
	var p := pt + perp * (off_m / m_per_deg)
	return PlanetChunk.snap_to_f32(RoadBridge.lonlat_to_dir(p.x, p.y) * top_r - origin)


## Along-values of the stations on one centerline segment [a0, a1]: an even
## subdivision no longer than [param step], plus every profile knot and every
## segment boundary inside, so the bed is exactly piecewise linear where the
## profile is. The end station is only emitted on the last segment (the next
## segment starts with it).
static func _stations(a0: float, a1: float, step: float, knots: PackedFloat64Array,
		seg_lo: PackedFloat64Array, last: bool) -> PackedFloat64Array:
	var n_sub := maxi(1, ceili((a1 - a0) / step))
	var out := PackedFloat64Array()
	for j in n_sub:
		out.append(a0 + (a1 - a0) * float(j) / float(n_sub))
	# Binary searches, not a walk: a line round a planet has 200 k knots and
	# this runs for every centreline segment of every chunk.
	var kr := GradeProfile.open_range(knots, a0 + 1e-6, a1 - 1e-6)
	out.append_array(knots.slice(kr.x, kr.y))
	var sr := GradeProfile.open_range(seg_lo, a0 + 1e-6, a1 - 1e-6)
	out.append_array(seg_lo.slice(sr.x, sr.y))
	if last:
		out.append(a1)
	out.sort()
	# Drop near-duplicates (a knot on a subdivision point).
	var dedup := PackedFloat64Array()
	for v in out:
		if dedup.is_empty() or v - dedup[dedup.size() - 1] > 1e-3:
			dedup.append(v)
	return dedup


## Two triangles for the quad (a0→a1 along, b0→b1 the other edge), with the
## geometric normal (b0-a0)×(a1-a0) when [param outward], reversed otherwise.
static func _quad(faces: PackedVector3Array, a0: Vector3, a1: Vector3,
		b0: Vector3, b1: Vector3, outward: bool) -> void:
	RoadRibbon.quad_faces(faces, a0, a1, b0, b1, outward)


static func _quad_idx(indices: PackedInt32Array, a0: int, a1: int, b0: int, b1: int) -> void:
	RoadRibbon.quad_indices(indices, a0, a1, b0, b1)
