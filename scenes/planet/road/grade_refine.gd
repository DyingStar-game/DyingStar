@tool
class_name GradeRefine
## Local refinement of the terrain grid around a profiled line (railway or
## graded road), a TERRAIN PAD or a CAVE OPENING: the cells a cutting, a tunnel
## mouth, a building's platform or a cave's entrance runs through are re-meshed
## k × k finer, so a 5 m trench, a 6 m bore and a 30 m pad exist in a grid
## whose vertices are 13 m apart, and the ground meets a cave built on the
## exact relief (CaveRefine).
##
## A pad is why this matters as much for buildings as for railways: on tarsis_3
## the finest grid is ~12 m, so a 30 × 20 m platform spans two cells and would
## otherwise be three vertices wide — a facetted lozenge, not a floor.
##
## How it stays seamless:
##   · a refined cell's CORNERS are the coarse vertices themselves (already
##     carved by the coarse pass);
##   · a sub-vertex on an edge shared with an UNREFINED cell is interpolated
##     along the coarse edge, so it lies exactly on the coarse triangle's
##     edge: no T-junction crack. On the CHUNK BORDER the same holds unless
##     both cells — ours and the neighbour chunk's — are refined for holding
##     the bed (`near_track`, a pure function of the corner directions, which
##     the neighbour evaluates identically): then the edge is re-sampled
##     and carved on both sides, so the bed no longer sinks under a coarse
##     border edge wherever the line crosses from one chunk into the next;
##   · a sub-vertex on an edge shared by two refined cells, and every interior
##     one, is re-sampled from the heightfield and carved by the railway rule.
##
## Sub-triangles crossing a tunnel's bore are dropped (a real triangle/box
## test, GradeTunnel.tri_hits_bore — not a vertex test, which let tall thin
## triangles of the steep face slice through the entrance): that is the hole
## in the mountain face the tube runs through, hidden by the headwall's collar.
##
## The same function builds the mesh and the collision patch from the same
## inputs (same grid, same sampler, same carve rule), so the two agree; the
## caller only turns the world positions into its own local frame. The
## re-sampled sub-vertices get the sampler's height — the chunk builders' carve
## the crack network there (CrackCarve.AUTO), else a line crossing a canyon laid
## its cutting floor inside it — then the railway rule; the other terrain
## modifiers (rivers, craters) are not applied: where one of those crosses a
## cutting the patch border may show a step.


## The coarse grid a patch refines (see build).
class Grid extends RefCounted:
	var res: int
	var dirs: Array
	var h: PackedFloat64Array
	var band: PackedByteArray
	var skip_quads: PackedByteArray
	var world: Array[Vector3]

	func _init(p_res: int, p_dirs: Array, p_h: PackedFloat64Array, p_band: PackedByteArray,
			p_skip_quads := PackedByteArray(), p_world: Array[Vector3] = []) -> void:
		res = p_res
		dirs = p_dirs
		h = p_h
		band = p_band
		skip_quads = p_skip_quads
		world = p_world


## What the cells of one build share. One per call: build runs on worker threads.
class Job extends RefCounted:
	# Is a corner near a line, a pad or a cave (the neighbour chunks' outer corners included).
	var near_track: PackedByteArray
	var res: int
	var grid_dirs: Array
	var outer_nt := {}
	var pieces: Array
	var profiles: Dictionary
	var pads: Array
	var caves: Array
	var mpd: float
	var floor_margin: float
	var pitch: float
	# Where a sub-vertex stands, and how it is carved.
	var face: int
	var base_ix: float
	var base_iy: float
	var nside: int
	var inv_res: float
	var inv_k: float
	var radius: float
	var sampler: Callable
	var rw_ctx: Dictionary
	var laps: Dictionary
	# The sub-triangles, and the bore test's track coordinates per vertex index.
	var tris := PackedInt32Array()
	var outward: bool
	var local_cache := {}


## In [method build]'s "fine", a refined cell whose points are not where the grid says: no object stands on them.
const FINE_LEFT_OUT := 255
## The sub-grid of a chunk refined for the pack canyons' walls alone (GradeSettings.REFINE_K elsewhere).
static var pack_refine_k := 4
## Such a chunk's patch is built by the frame's C# half (TileFrameNative.RefinePackPrepare / Finish) when its
## caller names the sampler (build's [param native]); false = the GDScript below, the reference
## (test_pack_refine_native).
static var use_native_pack := true
## How many patches the C# half has built (the parity test checks that it served).
static var native_pack_patches := 0
## The pack canyons' saw-teeth: a cell of a chunk a pack canyon's
## band reaches is refined when the surface at its centre stands more than this off the mean of its corners (a floor
## edge, a bench, a ravine, a butte its corners do not see), on top of the steep-cell rule; 0 = off.
static var pack_centre_tol_m := 3.0
## ... and every such cell left on the grid takes the diagonal whose midpoint lies nearer its centre (the one along the
## break of slope), at every level, in the mesh and the collision alike (pack_flips); false = the grid's own diagonal.
static var pack_break_diagonal := true


## Build the patch for chunk (hp_nside, hp_ipix) on the coarse [param grid] (Grid.new):
##
## [code]res[/code] — the grid resolution; [code]dirs[/code] — the coarse grid directions;
## [code]h[/code] — the coarse vertices' FINAL heights (after every modifier), (res+1)² entries;
## [code]band[/code] — 1 for every coarse vertex the railway rule moved; [code]skip_quads[/code] —
## cells that must stay coarse (overlay-covered), may be empty; [code]world[/code] — where the coarse
## vertices really stand (world, double, (res+1)² entries): the crack rim snap slides them up to 1.6
## pitches off the grid directions, and a refined cell's edge interpolated between the GRID corners left
## a strip open against the unrefined neighbour drawn between the snapped ones (cells a road refines
## beside a crack rim, on tarsis_3). Empty = dirs × (radius + h), for a grid nothing moved.
##
## [param rw_ctx] — GradeBed.make_ctx() of this chunk (non-empty). [param sampler] — `func(dir) ->
## height`, crack carved, before the railway rule. [param outward] — wind the sub-triangles with the
## geometric normal pointing out of the planet.
##
## Returns {} when nothing is refined, else
##   { quads: PackedByteArray (res*res, 1 = refined),
##     pos: Array[Vector3] (sub-vertex WORLD positions, double),
##     dirs: PackedVector3Array, normals: PackedVector3Array,
##     quad_of: PackedInt32Array (cell of each sub-vertex),
##     frac: PackedVector2Array (a/k, b/k of each sub-vertex in its cell),
##     tris: PackedInt32Array — indices < (res+1)² are coarse vertices,
##           (res+1)² + i is sub-vertex i,
##     fine: what an object standing on the refined cells needs of them (NovaScatter.Ground.fine, whose form it has), []
##           for none. A cell refined for a pack canyon alone is not in it (CanyonBlocks.ground_of adds it, its quads
##           having their own diagonals); one slid onto a crack's rim is marked FINE_LEFT_OUT }.
static func build(data: PlanetData, hp_nside: int, hp_ipix: int, grid: Grid, rw_ctx: Dictionary,
		sampler: Callable, outward: bool, laps: Dictionary = {}, native: Dictionary = {},
		pk_samples: PackedFloat64Array = PackedFloat64Array()) -> Dictionary:
	var res := grid.res
	var grid_dirs := grid.dirs
	var grid_h := grid.h
	var band := grid.band
	var skip_quads := grid.skip_quads
	var coarse_world := grid.world
	if rw_ctx.is_empty() or res < 1 or band.size() != (res + 1) * (res + 1):
		return {}
	var n_coarse := (res + 1) * (res + 1)
	var k := GradeSettings.REFINE_K
	var radius: float = data.radius
	# One coarse pitch of lateral slack around a portal: a coarse vertex up
	# to a cell away from the collar still owns a quad the collar cuts.
	# Measured on the grid itself, so a synthetic grid (tests) and the
	# HEALPix one agree with what the cells really span.
	var pitch: float = (grid_dirs[0][0] as Vector3).angle_to(grid_dirs[0][1]) * radius
	var mpd: float = float(rw_ctx["m_per_deg"])
	var pieces: Array = rw_ctx.get("pieces", [])
	var profiles: Dictionary = rw_ctx.get("profiles", {})
	# A pad standing on its village's plane adds nothing a plane needs a sub-grid for
	# (VillageBed.FLAT_TOLERANCE_M). A pure function of records both chunks of a border hold.
	var pads: Array = rw_ctx.get("refine_pads", rw_ctx.get("pads", []))
	# Read once for the PadBed.near of every corner, our own and the neighbours' outer ones.
	var pad_frames: Array = PadBed.frames(pads)
	var villages: Array = rw_ctx.get("villages", [])
	# CaveRefine.zones of this chunk: a cave opening refines like a pad.
	var caves: Array = rw_ctx.get("caves", [])

	# Which coarse vertices stand near a tunnel mouth, and does any tunnel
	# reach this chunk at all (the bore test is only paid then).
	var near_portal := PackedByteArray()
	near_portal.resize(n_coarse)
	# Which coarse vertices stand within a cell of the bed on a ground /
	# cutting run. A cell the track crosses must be refined even when the
	# carve moved NONE of its corners: a corner 12 m off the line is left
	# alone as long as it sits under the 45° wall envelope (up to ~6 m above
	# the track), and the coarse triangles spanning the cell then ran ABOVE
	# the bed — rails vanishing under a gentle slope. The refined patch's
	# interior sub-vertices are carved by the rule, so they lay the floor.
	var near_track := PackedByteArray()
	near_track.resize(n_coarse)
	# Corners the rules moved, but which the coarse grid draws well enough.
	# A LAVA channel's wall, away from its crust: a channel cut through a rise
	# has walls hundreds of metres wide (a 200 m breach reached 170 m out on
	# each side) and refining every cell of them cost 1.8 s a chunk. A wall that
	# far from the crust is plain rock; only the crust's meeting line with its
	# banks needs the sub-grid (near_track). Roads and railways are unchanged.
	# A VILLAGE's plane: the whole footprint of a city is moved, by centimetres
	# on a plane the coarse triangles follow exactly (VillageBed.on_plane).
	var plain_move := PackedByteArray()
	plain_move.resize(n_coarse)
	var floor_margin: float = float(rw_ctx.get("floor_margin", GradeSettings.GORGE_FLOOR_MARGIN_M))
	var has_portal := false
	var reach := GradeSettings.PORTAL_REFINE_M + GradeSettings.PORTAL_HOOD_M
	# Laps (µs) into [param laps] when it is given (TerrainProfiler): r_corners, r_cells, r_sample,
	# r_bed, r_tris, r_bore; r_n_cells / r_n_samples / r_n_pads / r_n_pad_corners counted as floats
	# (not times).
	var timed := not laps.is_empty()
	var t_lap := Time.get_ticks_usec() if timed else 0
	var pad_corners := 0
	# The pack's canyon lines (CanyonLines): their walls are refined only where the grid cannot draw them — a cell
	# near a wall whose corners stand more than CaveRefine.pack_steep_tan x pitch apart (a cliff band, not a talus).
	var pk_tan := CaveRefine.pack_steep_tan(caves) if not caves.is_empty() else -1.0
	# A chunk refined for the pack canyons' walls alone: the frame's C# half (TileFrameNative.RefinePackPrepare /
	# Finish) builds the same patch, bit for bit, when [param native] names [param sampler]'s frame, tile, level and
	# pitch.
	if use_native_pack and not native.is_empty():
		var fast := _build_pack_native(data, hp_nside, hp_ipix, grid, rw_ctx, outward, native, pitch, caves,
				pk_samples)
		if int(fast.get("status", 2)) == 0:
			return {}
		if int(fast.get("status", 2)) == 1:
			native_pack_patches += 1
			var fast_pos: Array[Vector3] = []
			fast_pos.assign(fast["pos"] as PackedVector3Array)
			return {"quads": fast["quads"], "pos": fast_pos, "dirs": fast["dirs"], "normals": fast["normals"],
					"quad_of": fast["quad_of"], "frac": fast["frac"], "tris": fast["tris"]}
	var near_pk := PackedByteArray()
	if pk_tan > 0.0:
		near_pk.resize(n_coarse)
	var pk_cell := PackedByteArray()
	pk_cell.resize(res * res)
	for yi in res + 1:
		for xi in res + 1:
			var idx := yi * (res + 1) + xi
			var ll := HEALPix.vec2lonlat(grid_dirs[yi][xi])
			if band[idx] == 1 and VillageBed.on_plane(grid_h[idx], ll, villages, mpd):
				plain_move[idx] = 1
			# A pad reaches this corner: its cell must be refined, whether or not a
			# line does too. Decided from the pad records alone, which both chunks
			# sharing a border hold identically.
			if not pads.is_empty() and PadBed.near(pads, ll, mpd, pitch, pad_frames):
				near_track[idx] = 1
				pad_corners += 1
			if pk_tan > 0.0 and CaveRefine.near_pack(caves, grid_dirs[yi][xi], pitch):
				near_pk[idx] = 1
			if not caves.is_empty() and CaveRefine.near(caves, grid_dirs[yi][xi], pitch):
				near_track[idx] = 1
			if pieces.is_empty():
				continue
			var q := GradeGeom.nearest_on_pieces(pieces, ll, mpd)
			if not q["hit"]:
				continue
			var prof: Dictionary = profiles.get(int(q["fid"]), {})
			if prof.is_empty():
				continue
			var along: float = float(q["along"])
			var lat_abs := absf(float(q["lat_m"]))
			if _near_track(q, prof, floor_margin, pitch):
				near_track[idx] = 1
			elif prof.has("bed_sink_m") and near_track[idx] == 0:
				plain_move[idx] = 1
			var lat_reach: float = GradeTunnel.bore_half_width(float(prof["hw_m"])) \
					+ GradeSettings.TUNNEL_WALL_M + GradeSettings.PORTAL_COLLAR_M \
					+ pitch
			if lat_abs > lat_reach:
				continue
			var segs: Array = prof["segments"]
			var sr := GradeProfile.segment_range(prof, along - reach, along + reach)
			for si in range(sr.x, sr.y):
				var seg: Dictionary = segs[si]
				if int(seg["kind"]) != GradeSettings.Kind.TUNNEL:
					continue
				if absf(along - float(seg["lo"])) <= reach or absf(along - float(seg["hi"])) <= reach:
					near_portal[idx] = 1
					has_portal = true
					break

	if timed:
		t_lap = _lap(laps, "r_corners", t_lap)
	# Cells to refine: a carved corner, a corner within a cell of the bed, of
	# a pad or of a cave opening, or a corner near a mouth.
	var quads := PackedByteArray()
	quads.resize(res * res)
	var any := false
	for yi in res:
		for xi in res:
			var qi := yi * res + xi
			if not skip_quads.is_empty() and skip_quads[qi] == 1:
				continue
			var c00 := yi * (res + 1) + xi
			var c10 := c00 + 1
			var c01 := c00 + res + 1
			var c11 := c01 + 1
			if (band[c00] == 1 and plain_move[c00] == 0) or (band[c10] == 1 and plain_move[c10] == 0) \
					or (band[c01] == 1 and plain_move[c01] == 0) or (band[c11] == 1 and plain_move[c11] == 0) \
					or near_track[c00] == 1 or near_track[c10] == 1 \
					or near_track[c01] == 1 or near_track[c11] == 1 \
					or near_portal[c00] == 1 or near_portal[c10] == 1 \
					or near_portal[c01] == 1 or near_portal[c11] == 1:
				quads[qi] = 1
				any = true
			elif pk_tan > 0.0 and (near_pk[c00] == 1 or near_pk[c10] == 1 or near_pk[c01] == 1 or near_pk[c11] == 1):
				var lo := minf(minf(grid_h[c00], grid_h[c10]), minf(grid_h[c01], grid_h[c11]))
				var hi := maxf(maxf(grid_h[c00], grid_h[c10]), maxf(grid_h[c01], grid_h[c11]))
				if hi - lo > pk_tan * pitch or pack_centre_off(pk_samples, res, qi, grid_h, c00, c10, c01, c11):
					quads[qi] = 1
					pk_cell[qi] = 1
					any = true
	if not any:
		return {}
	if timed:
		t_lap = _lap(laps, "r_cells", t_lap)
		laps["r_n_cells"] = float(quads.count(1))
		laps["r_n_pads"] = float(pads.size())
		laps["r_n_pad_corners"] = float(pad_corners)
	var spent0 := int(laps.get("r_sample", 0)) + int(laps.get("r_bed", 0)) if timed else 0
	# A chunk refined for the pack canyons' walls alone takes a sub-grid of pack_refine_k (6 m at Tarsis 3's finest
	# grid): their bands are tens of metres, not a road's centimetres, and a cell costs (k + 1)^2 sampled sub-vertices.
	# Every refined cell of the chunk then has that k: the shared cell edges stay crack-free (the border edges of pack
	# cells are interpolated, never re-sampled, on both chunks).
	if pk_tan > 0.0:
		var only_pack := true
		for qi in res * res:
			if quads[qi] == 1 and pk_cell[qi] == 0:
				only_pack = false
				break
		if only_pack:
			k = pack_refine_k

	# The lines that have a tunnel, and the widest bore of them (_cell_bore_pieces).
	var tunnel_pieces: Array = []
	var bore_hw := -INF
	if has_portal:
		for piece: Dictionary in pieces:
			var tp: Dictionary = profiles.get(int(piece.get("feature_id", -1)), {})
			if not tp.is_empty() and not GradeTunnel.profile_tunnels(tp).is_empty():
				tunnel_pieces.append(piece)
				bore_hw = maxf(bore_hw, GradeTunnel.bore_half_width(float(tp["hw_m"])))
	var fxy := HEALPix.pix2face_xy(hp_nside, hp_ipix)
	var face: int = fxy["face"]
	var base_ix: float = float(fxy["ix"])
	var base_iy: float = float(fxy["iy"])
	var inv_res := 1.0 / float(res)
	var inv_k := 1.0 / float(k)

	var pos: Array[Vector3] = []
	var dirs := PackedVector3Array()
	var normals := PackedVector3Array()
	var quad_of := PackedInt32Array()
	var frac := PackedVector2Array()
	var fine_h := PackedFloat32Array()
	var fine_from := PackedInt32Array()
	fine_from.resize(res * res)
	var fine_levels := PackedByteArray()
	fine_levels.resize(res * res)
	var fine_level := 0  # k is 2 to this
	while 1 << fine_level < k:
		fine_level += 1
	# Shared edge sub-vertices: key → global index.
	var edge_cache := {}
	var job := Job.new()
	job.near_track = near_track
	job.res = res
	job.grid_dirs = grid_dirs
	job.pieces = pieces
	job.profiles = profiles
	job.pads = pads
	job.caves = caves
	job.mpd = mpd
	job.floor_margin = floor_margin
	job.pitch = pitch
	job.face = face
	job.base_ix = base_ix
	job.base_iy = base_iy
	job.nside = hp_nside
	job.inv_res = inv_res
	job.inv_k = inv_k
	job.radius = radius
	job.sampler = sampler
	job.rw_ctx = rw_ctx
	job.laps = laps
	job.outward = outward

	# Coarse world positions (double), for interpolation and normals: the
	# vertices the unrefined neighbours are drawn with, rim snap included.
	var coarse_pos: Array[Vector3] = coarse_world
	if coarse_pos.size() != n_coarse:
		coarse_pos = []
		coarse_pos.resize(n_coarse)
		for yi in res + 1:
			for xi in res + 1:
				var idx := yi * (res + 1) + xi
				coarse_pos[idx] = (grid_dirs[yi][xi] as Vector3) * (radius + grid_h[idx])
	# How far the rim snap slid each corner off its grid direction (unit-sphere
	# offset, zero for a corner left in place). The re-sampled sub-vertices of a
	# cell follow its corners by the bilinear blend of these: on the grid, a
	# corner slid 35 m onto the rim stretched its sub-triangles over the
	# neighbouring cells, two floors a few cm apart that flickered in turn —
	# the road's corundum over the bare ground, a triangle coming and going with
	# the sun and the viewpoint (tarsis_3, 39.521 W 24.747 N). On a cell edge only
	# its two ends weigh, so the cells (and chunks) sharing it agree; a cell no
	# corner of which moved is sampled exactly as before.
	var slide: Array[Vector3] = []
	slide.resize(n_coarse)
	slide.fill(Vector3.ZERO)
	if coarse_world.size() == n_coarse:
		for yi in res + 1:
			for xi in res + 1:
				var idx := yi * (res + 1) + xi
				var off: Vector3 = coarse_pos[idx].normalized() - (grid_dirs[yi][xi] as Vector3)
				# Below 1 mm on the ground: rounding, not a snap.
				if off.length_squared() * radius * radius > 1e-6:
					slide[idx] = off

	for yi in res:
		for xi in res:
			var qi := yi * res + xi
			if quads[qi] == 0:
				continue
			var s00: Vector3 = slide[yi * (res + 1) + xi]
			var s10: Vector3 = slide[yi * (res + 1) + xi + 1]
			var s01: Vector3 = slide[(yi + 1) * (res + 1) + xi]
			var s11: Vector3 = slide[(yi + 1) * (res + 1) + xi + 1]
			var slid := s00 != Vector3.ZERO or s10 != Vector3.ZERO \
					or s01 != Vector3.ZERO or s11 != Vector3.ZERO
			# Global index of every sub-grid node (a, b) of this cell.
			var node := PackedInt32Array()
			node.resize((k + 1) * (k + 1))
			var cell_pos: Array[Vector3] = []
			cell_pos.resize((k + 1) * (k + 1))
			for b in k + 1:
				for a in k + 1:
					var ni := b * (k + 1) + a
					var gidx := -1
					var p: Vector3
					var a_end := 1 if a == k else 0
					var b_end := 1 if b == k else 0
					if (a == 0 or a == k) and (b == 0 or b == k):
						# A coarse corner.
						gidx = (yi + b_end) * (res + 1) + (xi + a_end)
						p = coarse_pos[gidx]
					elif a == 0 or a == k or b == 0 or b == k:
						# On a cell edge: shared with the neighbouring cell.
						var c_from: int
						var c_to: int
						var j: int
						var other_refined: bool
						if b == 0 or b == k:
							c_from = (yi + b_end) * (res + 1) + xi
							c_to = c_from + 1
							j = a
							var oy := yi - 1 if b == 0 else yi + 1
							if oy >= 0 and oy < res:
								other_refined = quads[oy * res + xi] == 1
							else:
								# The neighbour cell's OUTER corners: row -1 or res + 1 of the
								# extended grid — not its cell row (res), which read the
								# top-right corner's column instead (p214960188, M0001).
								var gy := -1 if oy < 0 else res + 1
								other_refined = _border_cell_shared(job, xi, yi, xi, gy, xi + 1, gy)
						else:
							c_from = yi * (res + 1) + (xi + a_end)
							c_to = c_from + res + 1
							j = b
							var ox := xi - 1 if a == 0 else xi + 1
							if ox >= 0 and ox < res:
								other_refined = quads[yi * res + ox] == 1
							else:
								var gx := -1 if ox < 0 else res + 1
								other_refined = _border_cell_shared(job, xi, yi, gx, yi, gx, yi + 1)
						var key := (c_from * n_coarse + c_to) * (k + 1) + j
						if edge_cache.has(key):
							gidx = int(edge_cache[key])
							p = pos[gidx - n_coarse]
						else:
							if other_refined:
								p = _resample(job, xi, yi, a, b, _slide_at(slid, s00, s10, s01, s11, a, b, inv_k))
							else:
								p = coarse_pos[c_from].lerp(coarse_pos[c_to], float(j) * inv_k)
							gidx = n_coarse + pos.size()
							pos.append(p)
							dirs.append(p.normalized())
							normals.append(Vector3.ZERO)
							quad_of.append(qi)
							frac.append(Vector2(float(a) * inv_k, float(b) * inv_k))
							edge_cache[key] = gidx
					else:
						p = _resample(job, xi, yi, a, b, _slide_at(slid, s00, s10, s01, s11, a, b, inv_k))
						gidx = n_coarse + pos.size()
						pos.append(p)
						dirs.append(p.normalized())
						normals.append(Vector3.ZERO)
						quad_of.append(qi)
						frac.append(Vector2(float(a) * inv_k, float(b) * inv_k))
					node[ni] = gidx
					cell_pos[ni] = p
			# Normals of this cell's sub-vertices from the sub-grid (first
			# writer wins on a shared edge).
			for b in k + 1:
				for a in k + 1:
					var gidx := node[b * (k + 1) + a]
					if gidx < n_coarse:
						continue
					var si := gidx - n_coarse
					if normals[si] != Vector3.ZERO:
						continue
					var pl: Vector3 = cell_pos[b * (k + 1) + maxi(a - 1, 0)]
					var pr: Vector3 = cell_pos[b * (k + 1) + mini(a + 1, k)]
					var pb: Vector3 = cell_pos[maxi(b - 1, 0) * (k + 1) + a]
					var pt: Vector3 = cell_pos[mini(b + 1, k) * (k + 1) + a]
					var nn := (pr - pl).cross(pt - pb)
					var d := dirs[si]
					if nn.dot(d) < 0.0:
						nn = -nn
					normals[si] = nn.normalized() if nn.length_squared() > 0.0 else d
			# A canyon's cell: each sub-quad is cut along its shorter diagonal in 3D. A cliff 30 m high stands on a
			# few sub-cells; cut always the same way, its foot and its top zigzagged across the grid — dark saw-teeth
			# at the foot of every steep wall. The shorter diagonal follows the crease (the two corners on the floor
			# are joined, not a floor corner to one high on the cliff). Inside the sub-quad only: the edges, shared
			# with the neighbours, do not change.
			var shortest := pk_cell[yi * res + xi] == 1
			# Not a cell a crack's rim slid: its nodes stand up to 35 m beside their place on the grid, where an object is
			# laid, and it would stand on the plateau's height over the crack's floor.
			if slid:
				fine_levels[qi] = FINE_LEFT_OUT
			elif not shortest and 1 << fine_level == k:
				fine_levels[qi] = fine_level
				fine_from[qi] = fine_h.size()
				for p: Vector3 in cell_pos:
					fine_h.append(p.length() - radius)
			# The bore test's lines for this cell: none when no tunnel can reach it, else the segments
			# that can be the nearest to one of its vertices.
			var cell_pieces: Array = []
			if has_portal and not tunnel_pieces.is_empty():
				cell_pieces = _cell_bore_pieces(cell_pos, pieces, tunnel_pieces, bore_hw, radius, mpd)
			var bore := not cell_pieces.is_empty()
			# Sub-triangles, the coarse pattern, wound as asked, dropped in a bore.
			for b in k:
				for a in k:
					var v00 := node[b * (k + 1) + a]
					var v10 := node[b * (k + 1) + a + 1]
					var v01 := node[(b + 1) * (k + 1) + a]
					var v11 := node[(b + 1) * (k + 1) + a + 1]
					var p00: Vector3 = cell_pos[b * (k + 1) + a]
					var p10: Vector3 = cell_pos[b * (k + 1) + a + 1]
					var p01: Vector3 = cell_pos[(b + 1) * (k + 1) + a]
					var p11: Vector3 = cell_pos[(b + 1) * (k + 1) + a + 1]
					var t_tri := Time.get_ticks_usec() if timed else 0
					if shortest and p00.distance_squared_to(p11) < p10.distance_squared_to(p01) - 1e-6:
						_tri(job, v00, v01, v11, p00, p01, p11, bore, cell_pieces)
						_tri(job, v00, v11, v10, p00, p11, p10, bore, cell_pieces)
					else:
						_tri(job, v00, v01, v10, p00, p01, p10, bore, cell_pieces)
						_tri(job, v10, v01, v11, p10, p01, p11, bore, cell_pieces)
					if timed:
						_lap(laps, "r_bore", t_tri)
	if timed:
		# The rest of the cell loop: edges, normals, triangles (the samples counted apart).
		var spent := int(laps.get("r_sample", 0)) + int(laps.get("r_bed", 0)) - spent0
		_lap(laps, "r_tris", t_lap + spent)
	var fine: Array = []
	if fine_levels.count(0) < fine_levels.size():
		var across := PackedByteArray()  # its quads are all cut as the grid's
		across.resize(fine_h.size())
		fine = [fine_levels, fine_from, fine_h, across, radius]
	return {"quads": quads, "pos": pos, "dirs": dirs, "normals": normals,
			"quad_of": quad_of, "frac": frac, "tris": job.tris, "fine": fine}


## Does the corner described by [param q] (GradeGeom.nearest_on_pieces) sit
## within half a cell of the bed's floor on a ground / cutting run of
## [param prof]? A cell the floor reaches into has a corner that close: a
## straight line through a square passes within half a side of one of its
## corners. Half a pitch and not a whole one — the band is two to three
## cells wide instead of four to five, and each refined cell costs 64
## sampled-and-carved sub-vertices.
static func _near_track(q: Dictionary, prof: Dictionary, floor_margin: float,
		pitch: float) -> bool:
	# A lava crust reaches crust_overlap_m past its carved floor (0 on a road).
	if absf(float(q["lat_m"])) > float(prof["hw_m"]) + float(prof.get("crust_overlap_m", 0.0)) \
			+ floor_margin + 0.5 * pitch + 0.5:
		return false
	var seg := GradeProfile.segment_at(prof, float(q["along"]))
	if seg.is_empty():
		return false
	var kind := int(seg["kind"])
	return kind == GradeSettings.Kind.GROUND or kind == GradeSettings.Kind.GORGE


## The keys of a context that refines for the pack canyons' walls alone (CaveRefine.zones' "pack" records): no
## profiled line, pad, village or cave opening, so GradeBed.apply leaves every height as sampled.
const PACK_ONLY_KEYS := ["m_per_deg", "floor_margin", "caves"]


## [method build] through TileFrameNative.RefinePackPrepare / Finish: {"status": 2} when this chunk is not
## refined for the pack canyons' walls alone, or the C# could not finish it (GDScript then builds the patch), 0 when
## no cell is refined, 1 with the patch. [param native]: {frame, ipix, nside, spacing} of the sampler, which reads with CrackCarve.AUTO.
static func _build_pack_native(data: PlanetData, hp_nside: int, hp_ipix: int, grid: Grid, rw_ctx: Dictionary,
		outward: bool, native: Dictionary, pitch: float, caves: Array,
		pk_samples: PackedFloat64Array = PackedFloat64Array()) -> Dictionary:
	var frame: PlanetData.TileFrame = native.get("frame", null)
	if frame == null or not frame.native_ok or PropNet.prof_on or caves.is_empty() \
			or int(native.get("nside", -1)) <= 0:
		return {"status": 2}
	for key: Variant in rw_ctx:
		if not PACK_ONLY_KEYS.has(key):
			return {"status": 2}
	var sets: Array[RefCounted] = []
	for zone: Dictionary in caves:
		if not zone.has("pack"):
			return {"status": 2}
		sets.append(zone.canyon)
	var flat := PackedVector3Array()
	for row: PackedVector3Array in grid.dirs:
		flat.append_array(row)
	var fxy := HEALPix.pix2face_xy(hp_nside, hp_ipix)
	var nv = frame.native
	var phis: PackedFloat64Array = nv.RefinePackPrepare(flat, grid.res, grid.h, grid.band, grid.skip_quads,
			PackedVector3Array(grid.world), sets, CaveRefine.pack_steep_tan(caves), pack_refine_k, int(fxy["face"]),
			float(fxy["ix"]), float(fxy["iy"]), hp_nside, pitch, data.radius, outward, int(native["ipix"]),
			int(native["nside"]), float(native["spacing"]), pk_samples, pack_centre_tol_m)
	var status: int = nv.RefinePackStatus()
	if status != 1:
		return {"status": status}
	# HEALPix._face_xy_to_vec's sine and cosine.
	var sines := PackedFloat64Array()
	var cosines := PackedFloat64Array()
	sines.resize(phis.size())
	cosines.resize(phis.size())
	for i in phis.size():
		sines[i] = PortableMath.sine(phis[i])
		cosines[i] = PortableMath.cosine(phis[i])
	return nv.RefinePackFinish(sines, cosines)


## does the surface at cell [param qi]'s centre ([param samples], pack_samples) stand more than
## pack_centre_tol_m off the mean of its corners [param grid_h]? TileFrameNative.CentreOff, the same arithmetic.
static func pack_centre_off(samples: PackedFloat64Array, res: int, qi: int, grid_h: PackedFloat64Array, c00: int,
		c10: int, c01: int, c11: int) -> bool:
	if pack_centre_tol_m <= 0.0 or samples.size() < res * res:
		return false
	var hc := samples[qi]
	if is_nan(hc):
		return false
	var mean := (((grid_h[c00] + grid_h[c10]) + grid_h[c01]) + grid_h[c11]) * 0.25
	return absf(hc - mean) > pack_centre_tol_m


## the sampler's heights a chunk's pack-canyon cells are judged by (TileFrameNative.PackCellSamples: the
## centre of every cell with a corner in a pack canyon's band, then those cells' corners), or an empty array when no
## pack canyon reaches the chunk or the frame cannot answer (the chunk is then meshed as before). [param native]:
## {frame, ipix, nside, spacing}, the sampler the refinement reads with. The mesh and the collision builders ask it
## with the same grid and sampler, so they cut every cell alike.
static func pack_samples(data: PlanetData, hp_nside: int, hp_ipix: int, res: int, grid_dirs: Array,
		native: Dictionary) -> PackedFloat64Array:
	if not (pack_break_diagonal or pack_centre_tol_m > 0.0) or res < 1 or not data.has_pack_canyons():
		return PackedFloat64Array()
	var frame: PlanetData.TileFrame = native.get("frame", null)
	if frame == null or not frame.native_ok or int(native.get("nside", -1)) <= 0:
		return PackedFloat64Array()
	var pitch: float = (grid_dirs[0][0] as Vector3).angle_to(grid_dirs[0][1]) * data.radius
	var reach := 1.5 * HEALPix.pixel_side_length(hp_nside, data.radius) + 2.0 * pitch
	var cset: RefCounted = data.pack_canyon_chunk_set(hp_nside, hp_ipix, reach)
	if cset == null:
		return PackedFloat64Array()
	var flat := PackedVector3Array()
	for row: PackedVector3Array in grid_dirs:
		flat.append_array(row)
	var sets: Array[RefCounted] = [cset]
	return frame.native.PackCellSamples(flat, res, sets, pitch, int(native["ipix"]), int(native["nside"]),
			float(native["spacing"]))


## which grid cells take the other diagonal (corners 00-11 instead of the grid's 10-01): those of
## [param samples] (pack_samples) whose centre lies nearer the midpoint of 00-11 than of 10-01 by more than a
## centimetre — the diagonal along the break of slope (the floor's edge, a bench, the rim). Empty: none.
static func pack_flips(res: int, samples: PackedFloat64Array) -> PackedByteArray:
	var flips := PackedByteArray()
	if not pack_break_diagonal or samples.size() != res * res + (res + 1) * (res + 1):
		return flips
	flips.resize(res * res)
	var n := res * res
	for yi in res:
		for xi in res:
			var qi := yi * res + xi
			var hc := samples[qi]
			if is_nan(hc):
				continue
			var c00 := n + yi * (res + 1) + xi
			var h00 := samples[c00]
			var h10 := samples[c00 + 1]
			var h01 := samples[c00 + res + 1]
			var h11 := samples[c00 + res + 2]
			if absf(hc - 0.5 * (h00 + h11)) < absf(hc - 0.5 * (h10 + h01)) - 0.01:
				flips[qi] = 1
	return flips


## Is the border edge of cell (xi, yi) re-sampled rather than interpolated?
## Yes when our cell AND the neighbour chunk's cell across the border both
## hold the bed (near_track), the neighbour's cell being judged from the two
## corners it shares with us plus its two outer corners (gx0, gy0) /
## (gx1, gy1) on the extended grid. Both chunks run this same test on the
## same four directions, so both re-sample or neither does. The outer corners'
## answers are kept in the job's outer_nt, keyed "gx_gy".
static func _border_cell_shared(job: Job, xi: int, yi: int, gx0: int, gy0: int, gx1: int, gy1: int) -> bool:
	var near_track := job.near_track
	var res := job.res
	var outer_nt := job.outer_nt
	# Our cell — by near_track alone, never by a carved corner: the neighbour
	# judges our cell from these same four directions.
	var c00 := yi * (res + 1) + xi
	if near_track[c00] == 0 and near_track[c00 + 1] == 0 \
			and near_track[c00 + res + 1] == 0 and near_track[c00 + res + 2] == 0:
		return false
	# The neighbour's cell: the two corners it shares with us…
	var s0: int
	var s1: int
	if gy0 == gy1:
		var row := 0 if gy0 < 0 else res
		s0 = row * (res + 1) + xi
		s1 = s0 + 1
	else:
		var col := 0 if gx0 < 0 else res
		s0 = yi * (res + 1) + col
		s1 = s0 + res + 1
	if near_track[s0] == 1 or near_track[s1] == 1:
		return true
	# …and its two outer corners, one row or column past our border.
	for g in [Vector2i(gx0, gy0), Vector2i(gx1, gy1)]:
		var key := "%d_%d" % [g.x, g.y]
		if not outer_nt.has(key):
			outer_nt[key] = _outer_near_track(job, g.x, g.y)
		if bool(outer_nt[key]):
			return true
	return false


## near_track of a corner of the neighbour chunk at extended-grid
## coordinates (gx, gy) — one row or column past our border — extrapolated
## from our two nearest grid directions. On a body the size of a planet the
## extrapolation misses the neighbour's true corner by microns (second
## order in the cell's angle), and it holds across a HEALPix face border,
## where the neighbour's grid is rotated and its face coordinates are not
## ours. The neighbour extrapolates OUR inner corners the same way, so both
## sides run the threshold test on the same points.
static func _outer_near_track(job: Job, gx: int, gy: int) -> bool:
	var res := job.res
	var grid_dirs := job.grid_dirs
	var pieces := job.pieces
	var pads := job.pads
	var caves := job.caves
	var mpd := job.mpd
	var pitch := job.pitch
	var near: Vector3
	var next: Vector3
	if gy < 0:
		near = grid_dirs[0][gx]
		next = grid_dirs[1][gx]
	elif gy > res:
		near = grid_dirs[res][gx]
		next = grid_dirs[res - 1][gx]
	elif gx < 0:
		near = grid_dirs[gy][0]
		next = grid_dirs[gy][1]
	else:
		near = grid_dirs[gy][res]
		next = grid_dirs[gy][res - 1]
	var dir := (near * 2.0 - next).normalized()
	var ll := HEALPix.vec2lonlat(dir)
	if not pads.is_empty() and PadBed.near(pads, ll, mpd, pitch):
		return true
	if not caves.is_empty() and CaveRefine.near(caves, dir, pitch):
		return true
	if pieces.is_empty():
		return false
	var q := GradeGeom.nearest_on_pieces(pieces, ll, mpd)
	if not q["hit"]:
		return false
	var prof: Dictionary = job.profiles.get(int(q["fid"]), {})
	if prof.is_empty():
		return false
	return _near_track(q, prof, job.floor_margin, pitch)


## Sub-node (a, b) of cell (xi, yi), sampled and carved, moved by [param slide] (_slide_at).
static func _resample(job: Job, xi: int, yi: int, a: int, b: int, slide: Vector3) -> Vector3:
	var inv_k := job.inv_k
	var radius := job.radius
	var sampler := job.sampler
	var rw_ctx := job.rw_ctx
	var laps := job.laps
	var fx := job.base_ix + (float(xi) + float(a) * inv_k) * job.inv_res
	var fy := job.base_iy + (float(yi) + float(b) * inv_k) * job.inv_res
	var dir := HEALPix._face_xy_to_vec(job.face, fx, fy, job.nside)
	if slide != Vector3.ZERO:
		dir = (dir + slide).normalized()
	if laps.is_empty():
		var h0: float = float(sampler.call(dir))
		return dir * (radius + GradeBed.apply(h0, HEALPix.vec2lonlat(dir), rw_ctx))
	var t0 := Time.get_ticks_usec()
	var h: float = float(sampler.call(dir))
	var t1 := _lap(laps, "r_sample", t0)
	h = GradeBed.apply(h, HEALPix.vec2lonlat(dir), rw_ctx, laps)
	_lap(laps, "r_bed", t1)
	laps["r_n_samples"] = float(laps.get("r_n_samples", 0.0)) + 1.0
	return dir * (radius + h)


static func _lap(laps: Dictionary, key: String, since: int) -> int:
	var now := Time.get_ticks_usec()
	laps[key] = int(laps.get(key, 0)) + now - since
	return now


## The slide of sub-node (a, b) of a cell: the bilinear blend of its corners'
## (see build). On an edge the far corners' weights are exactly 0, so both
## cells sharing it compute the same sum.
static func _slide_at(slid: bool, s00: Vector3, s10: Vector3, s01: Vector3, s11: Vector3,
		a: int, b: int, inv_k: float) -> Vector3:
	if not slid:
		return Vector3.ZERO
	var u := float(a) * inv_k
	var v := float(b) * inv_k
	return s00 * ((1.0 - u) * (1.0 - v)) + s10 * (u * (1.0 - v)) \
			+ s01 * ((1.0 - u) * v) + s11 * (u * v)


## The lines the bore test of a cell reads, [] when none of its triangles can lie in a bore. A triangle
## is dropped only inside the bore of the line nearest to its vertices, and every vertex of the cell
## ([param cell_pos]) stands within reach of their centre: so no tunnel can be reached when the centre
## stands farther than [param bore_hw] + reach from every line that has a tunnel
## ([param tunnel_pieces]) -- a distance to a line changes no faster than the point moves. Else the
## segments of [param pieces] that can be the nearest to a vertex (GradeGeom.pieces_near): the answer of
## the full lines, at one pass over them for the cell instead of one per vertex. The bore test cost
## ~75 µs a sub-vertex on every refined cell of a chunk with a tunnel mouth anywhere (a village's pads
## and roads beside a railway, 2026-11-29).
static func _cell_bore_pieces(cell_pos: Array[Vector3], pieces: Array, tunnel_pieces: Array,
		bore_hw: float, radius: float, mpd: float) -> Array:
	var centre := Vector3.ZERO
	for p in cell_pos:
		centre += p.normalized()
	centre = centre.normalized()
	var reach := 0.0
	for p in cell_pos:
		reach = maxf(reach, p.normalized().distance_to(centre))
	# A percent and a metre of slack: the lines' lon/lat metric is not the sphere's to the last digit.
	var reach_m := reach * radius * 1.01 + 1.0
	var ll := HEALPix.vec2lonlat(centre)
	var tq := GradeGeom.nearest_on_pieces(tunnel_pieces, ll, mpd)
	if not tq["hit"] or float(tq["dist_m"]) - reach_m > bore_hw:
		return []
	return GradeGeom.pieces_near(pieces, ll, reach_m, mpd)


## Append one sub-triangle to the job's, unless it crosses a bore of [param pieces] (when
## [param has_portal]).
static func _tri(job: Job, i0: int, i1: int, i2: int, p0: Vector3, p1: Vector3, p2: Vector3,
		has_portal: bool, pieces: Array) -> void:
	if has_portal:
		var local_cache := job.local_cache
		var profiles := job.profiles
		var mpd := job.mpd
		var radius := job.radius
		var l0 := _local(local_cache, i0, p0, pieces, profiles, mpd, radius)
		var l1 := _local(local_cache, i1, p1, pieces, profiles, mpd, radius)
		var l2 := _local(local_cache, i2, p2, pieces, profiles, mpd, radius)
		if not l0.is_empty() and not l1.is_empty() and not l2.is_empty() \
				and GradeTunnel.tri_hits_bore_local(l0["prof"], l0["v"], l1["v"], l2["v"]):
			return
	var n := (p1 - p0).cross(p2 - p0)
	var is_out := n.dot(p0) > 0.0
	var tris := job.tris
	tris.append(i0)
	if is_out == job.outward:
		tris.append(i1)
		tris.append(i2)
	else:
		tris.append(i2)
		tris.append(i1)


static func _local(cache: Dictionary, idx: int, p: Vector3, pieces: Array,
		profiles: Dictionary, mpd: float, radius: float) -> Dictionary:
	if cache.has(idx):
		return cache[idx]
	var l := GradeTunnel.track_local(pieces, profiles, mpd, radius, p)
	cache[idx] = l
	return l
