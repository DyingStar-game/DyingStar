class_name PadLevels
extends RefCounted
## Buildings whose aprons touch share ONE level: a pad stands at the level of the
## largest pad touching it, if that one's footprint is strictly larger (that one
## in turn at its own largest neighbour's…). Measured apart, a mining depot
## beside a cargo depot sat metres off it and the two aprons ramped into each
## other — neither was flat. Equal footprints keep their own levels: a row of
## identical habs down a slope would otherwise all be pulled onto one terrace.
##
## A pad's MEASURED altitude is not touched (PlanetData keeps it in _pad_alt, and
## that is what a building persists); the record in the index carries the level
## the ground is drawn at. The level depends on the set of pads only, never on
## the order they were registered in, which keeps the client and the server on
## the same ground.
##
## Not on a village's common ground (VillageBed): there the pads are measured on
## one plane that already follows the relief, and a pad keeps its own level. Borrowed
## from neighbour to neighbour across a village on an 8° slope, one level buried
## walls 21 m deep and raised bollards 15 m off the plane (M0002, 2026-11-03).
## Except in an area the layout levels on purpose (LayoutPads, its uuid tagged): a pad touching
## one takes its level, or the mine's yard buried its own buildings (2026-11-04).


## Re-level every pad whose level may follow [param seeds] (the old and new records of the pad that changed)
## in [param next], the unpublished index clone, from the measured altitudes [param own] (uuid → {z, talus_m}).
## Returns the uuids whose record now differs from [param published].
##
## A level only flows from a pad to a smaller one touching it (and, on a village's plane, only from an area
## the layout levels: leans_on, the rule level() follows), so only the pads downstream of the seeds can move:
## the others lean on pads that did not. The whole touching group was walked instead -- a village is one
## (~180 pads), so each pad that arrived re-levelled all those before it: 0.77 s of a village arrival,
## frames of 290 ms (2026-11-28). Registering them all at once (register_pads) still walks every pad.
static func settle(next: PadIndex, published: PadIndex, seeds: Array, own: Dictionary,
		finest: int, mpd: float, beds: Array = []) -> Array[String]:
	var comp := {}
	var queue: Array = []
	# The neighbours of each pad of [param next], found once: the walk and level() both need them,
	# and a pad's neighbours depend on geometry only, which re-levelling never touches. Not for the
	# seeds: the old record of the changed pad has its uuid but not its geometry.
	var near := {}
	var on_bed := {}
	# The candidates of each finest pixel's neighbourhood in a grid (_Grid), made once for the whole walk: a
	# village is one neighbourhood of ~180 pads, and each of the ~200 seeds of a village bed's remeasure tested
	# them all -- 257 ms in one frame of a world entry (2026-12-05).
	var grids := {}
	for s: Dictionary in seeds:
		if s.is_empty():
			continue
		var su := str(s["uuid"])
		var cur: Dictionary = next.get_rec(su)
		if not cur.is_empty() and not comp.has(su):
			comp[su] = true
			queue.append(su)
		# A seed with the geometry of the pad indexed under its uuid (a pad measured again: same footprint, both
		# its records seeds) touches what that pad touches: asked once, and remembered for the walk below.
		var around: Array[String] = _touching_of(next, su, finest, mpd, near, grids) \
				if not cur.is_empty() and PadBed.same_geometry(cur, s) else touching(next, s, finest, mpd, grids)
		for u: String in around:
			if not comp.has(u) and leans_on(next.get_rec(u), s, mpd, beds, on_bed):
				comp[u] = true
				queue.append(u)
	while not queue.is_empty():
		var u: String = queue.pop_back()
		var rec: Dictionary = next.get_rec(u)
		for t: String in _touching_of(next, u, finest, mpd, near, grids):
			if not comp.has(t) and leans_on(next.get_rec(t), rec, mpd, beds, on_bed):
				comp[t] = true
				queue.append(t)
	var memo := {}
	var changed: Array[String] = []
	for u: String in comp:
		var cur: Dictionary = next.get_rec(u)
		var lvl := level(next, u, own, memo, finest, mpd, near, beds, grids)
		if float(cur["z"]) != float(lvl[0]) or float(cur["talus_m"]) != float(lvl[1]):
			var r := cur.duplicate()  # records are replaced whole, never patched (PadIndex)
			r["z"] = float(lvl[0])
			r["talus_m"] = float(lvl[1])
			next.register(r)
			cur = r
		var pub: Dictionary = published.get_rec(u) if published != null else {}
		if pub.is_empty() or not PadBed.same_geometry(pub, cur) \
				or float(pub["z"]) != float(cur["z"]) or float(pub["talus_m"]) != float(cur["talus_m"]):
			changed.append(u)
	return changed


## Whether the level of pad [param rec] can follow the touching pad [param other]'s: [param other] is the
## larger, and [param rec] stands off a village's plane or [param other] is an area the layout levels -- what
## level() looks for. [param on_bed] remembers VillageBed.reaches by uuid.
static func leans_on(rec: Dictionary, other: Dictionary, mpd: float, beds: Array, on_bed: Dictionary) -> bool:
	if rec.is_empty() or float(other["hx"]) * float(other["hy"]) <= float(rec["hx"]) * float(rec["hy"]):
		return false
	if str(other["uuid"]).contains(LayoutPads.UUID_TAG):
		return true
	var u := str(rec["uuid"])
	if not on_bed.has(u):
		on_bed[u] = VillageBed.reaches(beds, rec, mpd)
	return not on_bed[u]


## The uuids of the pads in [param idx] whose apron touches [param rec]'s. A pad
## reaches less than a finest pixel, so its own pixel and the eight around it
## (PadIndex.gather) hold every candidate.
##
## The nine pixels hold the whole village (a finest pixel is ~800 m on tarsis_3), and only one
## candidate in ten is close enough to touch: the ones whose circumscribed circles are apart are
## dropped here, with aprons_touch's own bound, before paying its call (test/perf/server_ingest_bench,
## 2026-10-16: up to 65 candidates a call, 1 600 calls for one building).
##
## [param grids], given, keeps a [_Grid] of each neighbourhood asked (finest pixel → grid) for the next calls:
## the same pads come out, the far ones are only never looked at.
static func touching(idx: PadIndex, rec: Dictionary, finest: int, mpd: float,
		grids: Variant = null) -> Array[String]:
	var out: Array[String] = []
	if rec.is_empty():
		return out
	var lon0 := float(rec["lon"])
	var lat0 := float(rec["lat"])
	var east := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6) * mpd
	var reach: float = _reach_of(rec)
	var uuid := str(rec["uuid"])
	var ip := HEALPix.vec2pix_nest(finest, HEALPix.lonlat2vec(lon0, lat0))
	var candidates: Array
	if grids is Dictionary:
		var grid: _Grid = (grids as Dictionary).get(ip)
		if grid == null:
			grid = _Grid.new(idx.gather(finest, ip), mpd)
			(grids as Dictionary)[ip] = grid
		candidates = grid.near(lon0, lat0, reach)
	else:
		candidates = idx.gather(finest, ip)
	for c: Dictionary in candidates:
		var t := Vector2(wrapf(float(c["lon"]) - lon0, -180.0, 180.0) * east, (float(c["lat"]) - lat0) * mpd)
		if t.length() > reach + _reach_of(c) - PadBed.APRONS_REJECT_SLACK_M:
			continue
		if str(c["uuid"]) != uuid and PadBed.aprons_touch(rec, c, mpd):
			out.append(str(c["uuid"]))
	return out


## How far [param rec]'s apron reaches from its centre (m), plus PadBed.APRONS_REJECT_SLACK_M.
static func _reach_of(rec: Dictionary) -> float:
	return (Vector2(float(rec["hx"]), float(rec["hy"])) + Vector2.ONE * float(rec["apron_m"])).length() \
			+ PadBed.APRONS_REJECT_SLACK_M


## The pads of a neighbourhood (PadIndex.gather) in square cells of a local east/north frame, each cell as wide
## as two of the farthest reaches in it: two pads whose aprons can touch are never more than one cell apart.
class _Grid:
	var _cell_m := 1.0
	var _east := 1.0
	var _mpd := 1.0
	var _cells := {}
	var _reach := 0.0
	var _pads: Array = []

	func _init(pads: Array, mpd: float) -> void:
		_mpd = mpd
		_pads = pads
		var lat_sum := 0.0
		var reach := 0.0
		for c: Dictionary in pads:
			lat_sum += float(c["lat"])
			reach = maxf(reach, PadLevels._reach_of(c))
		_reach = reach
		var lat_ref := lat_sum / maxf(float(pads.size()), 1.0)
		_east = maxf(PortableMath.cosine(deg_to_rad(clampf(lat_ref, -89.5, 89.5))), 1e-6) * mpd
		# Two reaches, and a margin for the frame: its east scale is the neighbourhood's mean, a pad's own
		# differs by ~1e-4 over a finest pixel.
		_cell_m = maxf(2.0 * reach + 5.0, 1.0)
		for c: Dictionary in pads:
			(_cells.get_or_add(_key(float(c["lon"]), float(c["lat"])), []) as Array).append(c)

	func _key(lon: float, lat: float) -> Vector2i:
		return Vector2i(floori(lon * _east / _cell_m), floori(lat * _mpd / _cell_m))

	## The pads of the cells around (lon, lat): every one whose apron can touch a pad there reaching
	## [param reach] metres. A pad reaching farther than any of the grid's (a pad's old record, before it
	## grew) gets them all: the cells were not sized for it.
	func near(lon: float, lat: float, reach: float) -> Array:
		if reach > _reach:
			return _pads
		var k := _key(lon, lat)
		var out: Array = []
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				out.append_array(_cells.get(k + Vector2i(dx, dy), []))
		return out


## [method touching] of the pad [param u] of [param idx], remembered in [param near] (uuid -> result).
static func _touching_of(idx: PadIndex, u: String, finest: int, mpd: float, near: Dictionary,
		grids: Variant = null) -> Array[String]:
	if near.has(u):
		return near[u]
	var out := touching(idx, idx.get_rec(u), finest, mpd, grids)
	near[u] = out
	return out


## [level, talus_m] pad [param u] is drawn at. The talus measured for its own
## altitude is widened by what the shared level adds, so the ground still meets
## the relief at the promised slope. A pad whose centre the ground of one of the
## village [param beds] reaches (VillageBed.reaches) keeps its own level.
static func level(idx: PadIndex, u: String, own: Dictionary, memo: Dictionary,
		finest: int, mpd: float, near: Dictionary = {}, beds: Array = [], grids: Variant = null) -> Array:
	if memo.has(u):
		return memo[u]
	var rec: Dictionary = idx.get_rec(u)
	var mine: Dictionary = own.get(u, {"z": float(rec["z"]), "talus_m": float(rec["talus_m"])})
	var area := float(rec["hx"]) * float(rec["hy"])
	var best: Dictionary = {}
	# On a village's plane a pad keeps its own level, unless it stands in an area the layout levels
	# on purpose (LayoutPads: the mine's yard), whose level it takes: the buildings of the yard stand
	# on the yard, not buried under it.
	var bed_only := VillageBed.reaches(beds, rec, mpd)
	for t: String in _touching_of(idx, u, finest, mpd, near, grids):
		var c: Dictionary = idx.get_rec(t)
		if bed_only and not str(c["uuid"]).contains(LayoutPads.UUID_TAG):
			continue
		if float(c["hx"]) * float(c["hy"]) > area and (best.is_empty() or PadBed.outranks(c, best)):
			best = c
	var z := float(mine["z"])
	var talus := float(mine["talus_m"])
	if not best.is_empty():
		var up := level(idx, str(best["uuid"]), own, memo, finest, mpd, near, beds, grids)
		talus = minf(talus + PadBed.talus_width(absf(float(up[0]) - z)), PadSettings.TALUS_MAX_M)
		z = float(up[0])
	memo[u] = [z, talus]
	return memo[u]
