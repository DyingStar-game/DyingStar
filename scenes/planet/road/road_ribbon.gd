@tool
class_name RoadRibbon
## The terrain-hugging road SLAB: one strip of one road piece, extruded from
## the centerline as a top face RoadTerrain.SURFACE_THICKNESS_M above the
## ground with two flanks buried RoadTerrain.RIBBON_BURY_M below it. A road's
## flanks are bevelled (RoadTerrain.EDGE_BEVEL_M): each slopes out from the
## top's edge to a foot laid that far beyond it, so a wheel climbs back on
## instead of hitting an 8 cm wall.
##
## Shared by the chunk's visual mesh (generate_mesh_healpix) and its collision shape
## (generate_collision_shape): both call [method emit_strip] with the same
## stations, the same height sampler and the same lateral interval, so the
## slab the player sees is the slab the server collides with — the contract
## GradeBed.build_piece already honours for a profiled bed.
##
## A road is a LIST of strips (RoadTerrain.lane_layout): a highway's two
## carriageways leave the median gap between them; any other road is one
## strip spanning its whole width.

## How the top face is textured.
enum UvMode {
	## (along / tile_m, offset / tile_m) — the asphalt and path convention.
	FLOW = 0,
	## (offset within the strip / GAUFRAGE_ACROSS_M, along / GAUFRAGE_ALONG_M).
	## The engraved corundum tile's 350 mm axis is its WIDTH, so uv.x runs
	## ACROSS the road; a strip is a whole number of lanes, so u spans
	## 0..n_lanes and the tile's dashed edge lines land on every lane edge.
	LANE = 1,
}


## Where a chunk's road slabs and beds go, the same for all its pieces (emit_strip, GradeBed.build_piece).
class Target extends RefCounted:
	## Metres per degree of lon/lat on the body.
	var m_per_deg: float
	## The body's radius, the heights being above it.
	var radius: float
	## Every position is emitted local to it, snapped to float32 (the chunk centre for the mesh, the
	## collision origin for the shape).
	var origin: Vector3
	## False builds only the collision faces.
	var want_visual: bool
	## Collision winding, see GradeBed.build_piece.
	var outward: bool

	func _init(p_m_per_deg: float, p_radius: float, p_origin: Vector3, p_want_visual: bool,
			p_outward: bool) -> void:
		m_per_deg = p_m_per_deg
		radius = p_radius
		origin = p_origin
		want_visual = p_want_visual
		outward = p_outward


## How a strip ends: sideways (the flanks' bevel) and lengthwise (the whole road its piece ends are cut on).
class Edges extends RefCounted:
	## (lo, hi) how far, in metres, each flank's foot lies beyond its edge of the top, at the ground sampled
	## THERE minus RIBBON_BURY_M — a ramp onto the road (RoadTerrain.edge_bevels). Zero: a vertical flank.
	var bevel: Vector2
	## [centerline, cum] of the WHOLE road (PlanetData.get_whole_road), or empty. The piece's first and last
	## stations take its perpendicular at their along (RoadTerrain.perp_on_line), so the piece of the next
	## tile, decimated on its own, ends on the same section: no wedge at the seam.
	var whole_line: Array

	func _init(p_bevel: Vector2 = Vector2.ZERO, p_whole_line: Array = []) -> void:
		bevel = p_bevel
		whole_line = p_whole_line


## Top-face UV at [param along_m] metres from the road's start and
## [param off_m] metres from the centerline, for a strip [param strip] (lo, hi).
##
## LANE: the tile is a road marking, read by the driver — the image's
## bottom (uv.y = 1) toward them, its x toward their right. The frame
## (along, perp, up) is right-handed (see RoadTerrain.RIGHT_HAND_TRAFFIC):
## facing +along, +perp is on the LEFT.
##   · traffic heading +along: u grows toward -perp, v = -along (the far
##     side, at larger along, is the image's top);
##   · traffic heading -along: u grows toward +perp, v = +along.
## Which carriageway heads which way follows RIGHT_HAND_TRAFFIC; a strip on
## the centerline reads for the +along direction.
static func surface_uv(mode: int, along_m: float, off_m: float, strip: Vector2,
		tile_m: float) -> Vector2:
	if mode == UvMode.LANE:
		if travels_along(strip):
			return Vector2((strip.y - off_m) / RoadTerrain.GAUFRAGE_ACROSS_M,
					-along_m / RoadTerrain.GAUFRAGE_ALONG_M)
		return Vector2((off_m - strip.x) / RoadTerrain.GAUFRAGE_ACROSS_M,
				along_m / RoadTerrain.GAUFRAGE_ALONG_M)
	return Vector2(along_m / tile_m, off_m / tile_m)


## Does traffic on [param strip] head +along (toward the road's end)?
static func travels_along(strip: Vector2) -> bool:
	var centre := strip.x + strip.y
	if absf(centre) < 1e-6:
		return true
	return (centre < 0.0) == RoadTerrain.RIGHT_HAND_TRAFFIC


## Flank UV, [param drop_m] metres below the top edge.
static func flank_uv(mode: int, along_m: float, drop_m: float, tile_m: float) -> Vector2:
	if mode == UvMode.LANE:
		return Vector2(drop_m / RoadTerrain.GAUFRAGE_ACROSS_M,
				along_m / RoadTerrain.GAUFRAGE_ALONG_M)
	return Vector2(along_m / tile_m, drop_m / tile_m)


## Extrude one strip of one road piece as a slab.
##
## [param cl] / [param cum]: the piece's centerline (lon/lat degrees) and the
## along-road distance of each point from the road's TRUE start (the pack
## carries it so the texture runs continuously across chunk boundaries); a
## legacy zone without `cum` accumulates from the piece's start instead.
## [param strip]: (lo, hi) lateral offsets in metres, RoadTerrain.lane_layout
## convention — positive is the `+perp` side.
## [param target]: the body's scale, the origin the positions are local to, and
## what to build (Target).
## [param max_seg_deg]: station pitch, in degrees along the centerline.
## [param height_at]: func(dir: Vector3) -> float, terrain altitude above
## the radius — the SAME sampler on the visual and the collision side.
## [param tint]: func(dir: Vector3, surface_height: float) -> Color baked into the vertex colour, or
## an invalid Callable for WHITE.
## [param edges]: the flanks' bevel and the whole road the piece's ends are cut on ([Edges]); null: vertical
## flanks, each end on its own segment. Inner vertices are mitred (RoadTerrain.mitre_perp_deg) either way.
##
## Returns {verts, norms, uvs, colors, indices, side_indices, faces}: per
## station 6 visual vertices — top hi/lo, hi flank top/bottom, lo flank
## top/bottom, each face with its own normal — `indices` the top's triangles,
## `side_indices` the flanks' (same vertex arrays; the engraved surface is
## for the top only, so a caller can give the flanks another material), and
## 3 collision quads per station pair (top, hi flank, lo flank).
static func emit_strip(cl: PackedVector2Array, cum: PackedFloat64Array, strip: Vector2, target: Target,
		max_seg_deg: float, height_at: Callable, uv_mode: int = UvMode.FLOW, tile_m: float = 8.0,
		tint: Callable = Callable(), edges: Edges = null) -> Dictionary:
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
	var out := {"verts": verts, "norms": norms, "uvs": uvs, "colors": colors,
			"indices": indices, "side_indices": side_indices, "faces": faces}
	if cl.size() < 2 or m_per_deg <= 0.0 or max_seg_deg <= 0.0:
		return out
	var have_cum := cum.size() == cl.size()
	var bevel := edges.bevel if edges != null else Vector2.ZERO
	var whole_line: Array = edges.whole_line if edges != null else []
	var whole_cl: PackedVector2Array = whole_line[0] if whole_line.size() == 2 else PackedVector2Array()
	var whole_cum: PackedFloat64Array = whole_line[1] if whole_line.size() == 2 else PackedFloat64Array()
	# Only a piece whose along is the road's own can be matched on the whole road.
	var have_whole := have_cum and whole_cl.size() >= 2
	var hi_deg := strip.y / m_per_deg
	var lo_deg := strip.x / m_per_deg
	var top_off := RoadTerrain.SURFACE_THICKNESS_M
	var bot_off := -RoadTerrain.RIBBON_BURY_M
	# Where the flanks' feet lie, laterally: beyond the edges by the bevel.
	var foot_hi_deg := hi_deg + maxf(bevel.y, 0.0) / m_per_deg
	var foot_lo_deg := lo_deg - maxf(bevel.x, 0.0) / m_per_deg

	# Stations: top hi/lo and bottom hi/lo, plus the along distance and the
	# radial direction of each.
	var st_th := PackedVector3Array()
	var st_tl := PackedVector3Array()
	var st_bh := PackedVector3Array()
	var st_bl := PackedVector3Array()
	var st_along := PackedFloat64Array()
	var st_dir_h := PackedVector3Array()
	var st_dir_l := PackedVector3Array()
	# Surface heights of the stations, handed to the tint (its strata need them).
	var st_h_h := PackedFloat64Array()
	var st_h_l := PackedFloat64Array()
	var along_m := 0.0
	# The start of the last segment laid, for the mitre of the next one's first station.
	var prev_p := Vector2.ZERO
	var has_prev := false
	for seg_i in cl.size() - 1:
		var p0 := cl[seg_i]
		var p1 := cl[seg_i + 1]
		var seg_dir := p1 - p0
		var seg_len_deg := seg_dir.length()
		if seg_len_deg < 1e-12:
			continue
		# Metric perpendicular: rotating the raw lon/lat delta is NOT a
		# rotation (see RoadTerrain.perp_deg).
		var perp := RoadTerrain.perp_deg(p0, p1)
		if perp == Vector2.ZERO:
			continue
		var n_sub := maxi(1, ceili(seg_len_deg / max_seg_deg))
		var a0: float = cum[seg_i] if have_cum else along_m
		var a1: float = cum[seg_i + 1] if have_cum else along_m + seg_len_deg * m_per_deg
		for sub_j in n_sub + 1:
			# The end station belongs to the next segment, except on the last one.
			if sub_j == n_sub and seg_i < cl.size() - 2:
				continue
			var frac := float(sub_j) / float(n_sub)
			# The end point itself, not p0 + (p1 - p0) · 1: the next tile starts its piece on it.
			var pt := p1 if sub_j == n_sub else p0 + seg_dir * frac
			var st_a := a0 + (a1 - a0) * frac
			var sp := perp
			if sub_j == 0 and has_prev:
				sp = RoadTerrain.mitre_perp_deg(prev_p, p0, p1)
			if have_whole and (st_th.is_empty() or sub_j == n_sub):
				var wp := RoadTerrain.perp_on_line(whole_cl, whole_cum, st_a)
				if wp != Vector2.ZERO:
					sp = wp
			var pt_h := pt + sp * hi_deg
			var pt_l := pt + sp * lo_deg
			var dh := RoadBridge.lonlat_to_dir(pt_h.x, pt_h.y)
			var dl := RoadBridge.lonlat_to_dir(pt_l.x, pt_l.y)
			var hh: float = float(height_at.call(dh))
			var hl: float = float(height_at.call(dl))
			st_th.append(PlanetChunk.snap_to_f32(dh * (radius + hh + top_off) - origin))
			st_tl.append(PlanetChunk.snap_to_f32(dl * (radius + hl + top_off) - origin))
			# A bevelled foot reads the ground where it lands: under the edge it
			# would leave the step a slope beside the road adds to the slab's.
			var fh := dh
			var hfh := hh
			if foot_hi_deg != hi_deg:
				var pf := pt + sp * foot_hi_deg
				fh = RoadBridge.lonlat_to_dir(pf.x, pf.y)
				hfh = float(height_at.call(fh))
			var fl := dl
			var hfl := hl
			if foot_lo_deg != lo_deg:
				var pf := pt + sp * foot_lo_deg
				fl = RoadBridge.lonlat_to_dir(pf.x, pf.y)
				hfl = float(height_at.call(fl))
			st_bh.append(PlanetChunk.snap_to_f32(fh * (radius + hfh + bot_off) - origin))
			st_bl.append(PlanetChunk.snap_to_f32(fl * (radius + hfl + bot_off) - origin))
			st_along.append(st_a)
			st_dir_h.append(dh)
			st_dir_l.append(dl)
			st_h_h.append(hh)
			st_h_l.append(hl)
		prev_p = p0
		has_prev = true
		along_m += seg_len_deg * m_per_deg
	var n := st_th.size()
	if n < 2:
		return out

	# Collision: top, hi flank, lo flank — the GradeBed quad convention.
	for k in n - 1:
		quad_faces(faces, st_th[k], st_th[k + 1], st_tl[k], st_tl[k + 1], outward)
		quad_faces(faces, st_bh[k], st_bh[k + 1], st_th[k], st_th[k + 1], outward)
		quad_faces(faces, st_tl[k], st_tl[k + 1], st_bl[k], st_bl[k + 1], outward)
	if not want_visual:
		return out

	var tinted := tint.is_valid()
	for k in n:
		var dh: Vector3 = st_dir_h[k]
		var dl: Vector3 = st_dir_l[k]
		var side: Vector3 = (st_th[k] - st_tl[k]).normalized()
		var along: float = st_along[k]
		var drop_h: float = st_th[k].distance_to(st_bh[k])
		var drop_l: float = st_tl[k].distance_to(st_bl[k])
		var col_h: Color = tint.call(dh, st_h_h[k]) if tinted else Color.WHITE
		var col_l: Color = tint.call(dl, st_h_l[k]) if tinted else Color.WHITE
		var n_h := flank_normal(st_bh[k] - st_th[k], side, dh)
		var n_l := flank_normal(st_bl[k] - st_tl[k], -side, dl)
		# Top hi / lo.
		verts.append(st_th[k]); norms.append(dh)
		uvs.append(surface_uv(uv_mode, along, strip.y, strip, tile_m)); colors.append(col_h)
		verts.append(st_tl[k]); norms.append(dl)
		uvs.append(surface_uv(uv_mode, along, strip.x, strip, tile_m)); colors.append(col_l)
		# Hi flank top / bottom.
		verts.append(st_th[k]); norms.append(n_h)
		uvs.append(flank_uv(uv_mode, along, 0.0, tile_m)); colors.append(col_h)
		verts.append(st_bh[k]); norms.append(n_h)
		uvs.append(flank_uv(uv_mode, along, drop_h, tile_m)); colors.append(col_h)
		# Lo flank top / bottom.
		verts.append(st_tl[k]); norms.append(n_l)
		uvs.append(flank_uv(uv_mode, along, 0.0, tile_m)); colors.append(col_l)
		verts.append(st_bl[k]); norms.append(n_l)
		uvs.append(flank_uv(uv_mode, along, drop_l, tile_m)); colors.append(col_l)
	for k in n - 1:
		var a := k * 6
		var b := a + 6
		quad_indices(indices, a, b, a + 1, b + 1)               # top
		quad_indices(side_indices, a + 3, b + 3, a + 2, b + 2)  # hi flank (bottom → top)
		quad_indices(side_indices, a + 4, b + 4, a + 5, b + 5)  # lo flank (top → bottom)
	return out


## The normal of a flank going [param down] from its top edge to its foot,
## [param out] the unit direction away from the road, [param up] the radial one:
## [param out] for a vertical flank, tilting toward [param up] as the bevel
## flattens it.
static func flank_normal(down: Vector3, out: Vector3, up: Vector3) -> Vector3:
	var n := out * maxf(-down.dot(up), 0.0) + up * maxf(down.dot(out), 0.0)
	return n.normalized() if n.length_squared() > 1e-12 else out


## Two collision triangles for the quad (a0, a1) × (b0, b1), wound so the
## front faces [param outward] (or not) — the chunk grid's own convention.
## The callers' a side is the +perp one, the LEFT of along (a1 - a0) in the
## planet's right-handed frame, so (b0 - a0) × (a1 - a0) is the outward normal.
static func quad_faces(faces: PackedVector3Array, a0: Vector3, a1: Vector3,
		b0: Vector3, b1: Vector3, outward: bool) -> void:
	if outward:
		faces.append(a0); faces.append(b0); faces.append(a1)
		faces.append(b0); faces.append(b1); faces.append(a1)
	else:
		faces.append(a0); faces.append(a1); faces.append(b0)
		faces.append(b0); faces.append(a1); faces.append(b1)


## Two visual triangles for the quad (a0, a1) × (b0, b1), as vertex indices,
## FRONT-facing for the (a → b, along) order [method quad_faces] calls
## outward: Godot's front face is clockwise, i.e. the geometric normal
## (v1-v0)×(v2-v0) points AWAY from the viewer — INTO the slab for its top
## (the convention BridgeDeck documents and renders with). The road
## materials disable culling, and Godot then lights a back face with its
## normal FLIPPED (DO_SIDE_CHECK): a wrong order lights every road top from
## below — black under any tint. The callers' b side is the -perp one, on the
## right of +along in the planet's right-handed (east, north, up) frame, which
## makes (a0, a1, b0) the clockwise order seen from above.
static func quad_indices(indices: PackedInt32Array, a0: int, a1: int,
		b0: int, b1: int) -> void:
	indices.append(a0); indices.append(a1); indices.append(b0)
	indices.append(b0); indices.append(a1); indices.append(b1)
