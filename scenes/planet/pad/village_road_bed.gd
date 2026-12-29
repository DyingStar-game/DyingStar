class_name VillageRoadBed
extends RefCounted
## The ground under a road drawn inside a village (VillageRoad): the village's own plane (VillageBed)
## and the areas its layout levels on purpose (LayoutPads: the mine's yard), across the road's width
## plus EDGE_M, then an S curve over BAND_M back to the ground the pads left. Applied AFTER the pads
## (GradeBed.apply): on a sloping village a building's flat platform and its talus reached into the
## avenue and pierced its ribbon, which only knows the road's two edges. The road wins its own width,
## the buildings keep their floors. (Taking the buildings' pads on the road's centreline instead was
## tried on 2026-11-04 and looked worse: to join a building, lay a layout area over both.)
##
## Pure geometry on the road zones PlanetData keeps (register_village_roads: centerline in lon/lat
## degrees, width, and `_bbox`, the lon/lat box its band reaches).

## Ground kept level past each edge of the road (m): its kerb.
const EDGE_M := 1.0
## Width of the S curve from the road's ground back to the ground beside it (m).
const BAND_M := 6.0


## The ground at [param lonlat] once the village roads of [param roads] have their way, [param h]
## being what every earlier rule left: the plane of [param beds], levelled by the layout areas among
## [param pads] (areas_of). Off every road's band, or off every village's footprint: [param h] untouched.
##
## [param near_segments] (cells_of's list for [param lonlat]'s cell) and [param areas] (areas_of
## [param pads], worked out once) are what GradeBed's per-cell index hands: the same answer, without
## walking every segment of every road nor filtering the pads at each of a chunk's 24 000 sub-vertices
## (~170 µs each in a 114-pad village, 2026-11-29).
static func apply(h: float, lonlat: Vector2, roads: Array, beds: Array, m_per_deg: float,
		pads: Array = [], near_segments: Variant = null, areas: Variant = null) -> float:
	if roads.is_empty() or beds.is_empty():
		return h
	var d := distance_out_m(lonlat, roads, m_per_deg) if near_segments == null \
			else distance_out_listed_m(lonlat, near_segments, m_per_deg)
	if d >= BAND_M:
		return h
	var floor_h := VillageBed.floor_at(lonlat, beds, m_per_deg)
	if is_nan(floor_h):
		return h
	if areas == null:
		areas = areas_of(pads)
	if not areas.is_empty():
		floor_h = PadBed.apply(floor_h, lonlat, areas, m_per_deg)
	if d <= 0.0:
		return floor_h
	return lerpf(floor_h, h, smoothstep(0.0, 1.0, d / BAND_M))


## The layout areas (LayoutPads) among [param pads]: their uuid says so.
static func areas_of(pads: Array) -> Array:
	return pads.filter(func(p: Dictionary) -> bool: return str(p.get("uuid", "")).contains(LayoutPads.UUID_TAG))


## How far past the kerb of the nearest road of [param roads] [param lonlat] lies (m): <= 0 on the
## road's ground, INF out of every road's band, [param more_m] wider.
static func distance_out_m(lonlat: Vector2, roads: Array, m_per_deg: float, more_m := 0.0) -> float:
	var lat_scale := PortableMath.cosine(deg_to_rad(lonlat.y))
	var best := INF
	var more := more_m / (m_per_deg * maxf(lat_scale, 1e-6))
	for z: Dictionary in roads:
		if not (z["_bbox"] as Rect2).grow(more).has_point(lonlat):
			continue
		var hw := float(z["width"]) * 0.5 + EDGE_M
		var cl: PackedVector2Array = z["centerline"]
		for i in cl.size() - 1:
			var c := _closest_on_segment(lonlat, cl[i], cl[i + 1], lat_scale)
			var dx := (lonlat.x - c.x) * lat_scale
			var dy := lonlat.y - c.y
			best = minf(best, sqrt(dx * dx + dy * dy) * m_per_deg - hw)
	return best


## [method distance_out_m] over the segments [param near_segments] lists ([zone, segment indices] pairs,
## cells_of): the same arithmetic on the same segments wherever the answer is under BAND_M, and BAND_M or
## more wherever the full walk's is.
static func distance_out_listed_m(lonlat: Vector2, near_segments: Array, m_per_deg: float) -> float:
	var lat_scale := PortableMath.cosine(deg_to_rad(lonlat.y))
	var best := INF
	for entry: Array in near_segments:
		var z: Dictionary = entry[0]
		if not (z["_bbox"] as Rect2).has_point(lonlat):
			continue
		var hw := float(z["width"]) * 0.5 + EDGE_M
		var cl: PackedVector2Array = z["centerline"]
		for i: int in entry[1]:
			var c := _closest_on_segment(lonlat, cl[i], cl[i + 1], lat_scale)
			var dx := (lonlat.x - c.x) * lat_scale
			var dy := lonlat.y - c.y
			best = minf(best, sqrt(dx * dx + dy * dy) * m_per_deg - hw)
	return best


## [param roads] indexed on PadBed's cells (PadBed.cell_of): cell -> [zone, segment indices] for every
## segment whose kerb-and-band can reach a point of the cell (BAND_M past the kerb, with a percent and a
## metre of slack for the longitude scale). A point farther than that from a segment is BAND_M or more
## past its kerb, so [method distance_out_listed_m] on its cell's list answers as [method distance_out_m].
static func cells_of(roads: Array, m_per_deg: float) -> Dictionary:
	var cells := {}
	for z: Dictionary in roads:
		var reach_m := (float(z["width"]) * 0.5 + EDGE_M + BAND_M) * 1.01 + 1.0
		var cl: PackedVector2Array = z["centerline"]
		var by_cell := {}
		for i in cl.size() - 1:
			var lo := Vector2(minf(cl[i].x, cl[i + 1].x), minf(cl[i].y, cl[i + 1].y))
			var hi := Vector2(maxf(cl[i].x, cl[i + 1].x), maxf(cl[i].y, cl[i + 1].y))
			var lat_far := maxf(absf(lo.y), absf(hi.y)) + reach_m / m_per_deg
			var dlon := reach_m / (maxf(PortableMath.cosine(deg_to_rad(clampf(lat_far, -89.5, 89.5))), 1e-6) * m_per_deg)
			var dlat := reach_m / m_per_deg
			var c0 := PadBed.cell_of(Vector2(lo.x - dlon, lo.y - dlat), m_per_deg)
			var c1 := PadBed.cell_of(Vector2(hi.x + dlon, hi.y + dlat), m_per_deg)
			for y in range(c0.y, c1.y + 1):
				for x in range(c0.x, c1.x + 1):
					# A packed array is a value: append to the one the dictionary holds, then store it back.
					var segs: PackedInt32Array = by_cell.get(Vector2i(x, y), PackedInt32Array())
					segs.append(i)
					by_cell[Vector2i(x, y)] = segs
		for cell: Vector2i in by_cell:
			(cells.get_or_add(cell, []) as Array).append([z, by_cell[cell]])
	return cells


## The point of the segment [param a]–[param b] (lon/lat degrees) nearest [param p], measured with
## the longitude scaled by [param lat_scale] (RoadTerrain._dist_sq_to_segment's metric).
static func _closest_on_segment(p: Vector2, a: Vector2, b: Vector2, lat_scale: float) -> Vector2:
	var dx := (b.x - a.x) * lat_scale
	var dy := b.y - a.y
	var seg_sq := dx * dx + dy * dy
	var t := 0.0
	if seg_sq > 1e-24:
		t = clampf(((p.x - a.x) * lat_scale * dx + (p.y - a.y) * dy) / seg_sq, 0.0, 1.0)
	return a.lerp(b, t)


## The lon/lat box (degrees) the band of the road zone [param zone] reaches.
static func bbox_of(zone: Dictionary, m_per_deg: float) -> Rect2:
	var cl: PackedVector2Array = zone["centerline"]
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p: Vector2 in cl:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var reach_m := float(zone["width"]) * 0.5 + EDGE_M + BAND_M + 1.0
	var lat := maxf(absf(lo.y), absf(hi.y))
	var grow := Vector2(reach_m / (m_per_deg * maxf(PortableMath.cosine(deg_to_rad(clampf(lat, 0.0, 89.5))), 1e-6)),
			reach_m / m_per_deg)
	return Rect2(lo - grow, hi - lo + grow * 2.0)
