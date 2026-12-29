@tool
class_name PadBed
## The ground's answer to a building: a level platform under its footprint,
## and the talus that walks the terrain back to its natural relief.
##
## Pure geometry — no PlanetData, no nodes. The same functions run in the mesh
## workers, in the collision builder, in the editor snap tool, on the server's
## surface catch and in the unit tests, which is the only way the drawn ground,
## the walked ground and the snapped building can agree.
##
## Conventions shared with the road code (see GradeGeom):
##   · lon/lat in degrees, directions in the engine's Y-up convention;
##   · lateral distances in METRIC degrees (longitude scaled by cos(lat)) then
##     multiplied by `m_per_deg`, so a metre is a metre at any latitude.
##
## A PAD RECORD is a flat Dictionary, and it is the ONLY thing the geometry
## depends on:
##
##   { uuid: String, lon: float, lat: float, yaw: float,
##     hx: float, hy: float, apron_m: float, z_off: float,
##     z: float, talus_m: float }
##
## `yaw` is the pad's own +X axis measured from east toward north (radians),
## `hx`/`hy` its half extents in metres; `z` (the levelled altitude) and
## `talus_m` (how wide the talus may grow) are filled in by [method pad_stats].
## Everything but those two is quantised by [method quantise]
## before use: the server owns the building's transform and the client gets it
## back through Horizon as float32, so without that step the two machines would
## sample the relief at directions differing in the last bits and build a mesh
## and a collision shape that disagree.
##
## Unlike a railway cutting (GradeBed, which only ever lowers the ground), a
## pad both CUTS and FILLS: the platform sits at the median of the relief under
## it, so it digs into the high side and banks up the low side.
##
## A NOTCH (`kind: "notch"`, [method notch_record]) rides the same index and the
## same chunk paths but is another rule: a box cut straight down into the ground
## to an AUTHORED floor `z` — no median, no apron, no talus, never a fill. It is
## what lets a vehicle lift's platform run down a sloped cliff (TerrainNotch).
## Notches take no part in the pad rules (nearest pad, aprons, levels, roads):
## [method apply] and [method shaved] run the pads first, then cut the notches.


## A quantised pad record. [param yaw] is in radians, the rest in degrees /
## metres; [param z] is left at 0.0 until [method pad_height] fills it.
static func record(uuid: String, lon: float, lat: float, yaw: float,
		hx: float, hy: float, apron_m: float, z_off: float) -> Dictionary:
	return quantise({"uuid": uuid, "lon": lon, "lat": lat, "yaw": yaw,
			"hx": hx, "hy": hy, "apron_m": apron_m, "z_off": z_off, "z": 0.0})


## A quantised NOTCH record: a box [param hx] × [param hy] (half extents, m) cut
## down to the floor altitude [param z_floor] (m above the radius). Its `z` and
## `talus_m` (0) are final — a notch is never measured — and its apron is 0, so
## [method reach_m] and [method near] bound it by its box alone.
static func notch_record(uuid: String, lon: float, lat: float, yaw: float,
		hx: float, hy: float, z_floor: float) -> Dictionary:
	var rec := record(uuid, lon, lat, yaw, hx, hy, 0.0, 0.0)
	rec["kind"] = "notch"
	rec["z"] = snappedf(z_floor, PadSettings.Q_Z_M)
	rec["talus_m"] = 0.0
	return rec


## Is [param rec] a notch rather than a building pad?
static func is_notch(rec: Dictionary) -> bool:
	return str(rec.get("kind", "pad")) == "notch"


## [param pads] split into [building pads, notches], or null when there is no
## notch in it — the common case, answered without allocating anything.
static func _notches_split(pads: Array) -> Variant:
	var has := false
	for rec: Dictionary in pads:
		if is_notch(rec):
			has = true
			break
	if not has:
		return null
	var only_pads: Array = []
	var notches: Array = []
	for rec: Dictionary in pads:
		(notches if is_notch(rec) else only_pads).append(rec)
	return [only_pads, notches]


## [param h] cut down to the floor of every notch whose box holds [param lonlat]
## ([param band_m] wider, for the coarse-LOD clamp). Only ever lowers: ground
## already under the floor is left alone.
static func _cut_notches(h: float, lonlat: Vector2, notches: Array, m_per_deg: float,
		band_m: float = 0.0) -> float:
	var out := h
	for rec: Dictionary in notches:
		if sdf_m(rec, lonlat, m_per_deg) <= band_m:
			out = minf(out, float(rec["z"]))
	return out


## Snap every field of [param rec] to the steps in PadSettings. Idempotent —
## quantising twice gives the same record, which is what lets a caller compare
## a fresh record with a registered one to decide whether anything moved.
static func quantise(rec: Dictionary) -> Dictionary:
	var out := rec.duplicate()
	out["lon"] = snappedf(wrapf(float(rec.get("lon", 0.0)), -180.0, 180.0), PadSettings.Q_DEG)
	out["lat"] = snappedf(clampf(float(rec.get("lat", 0.0)), -90.0, 90.0), PadSettings.Q_DEG)
	out["yaw"] = snappedf(wrapf(float(rec.get("yaw", 0.0)), -PI, PI), PadSettings.Q_RAD)
	out["hx"] = snappedf(maxf(float(rec.get("hx", 0.0)), 0.0), PadSettings.Q_M)
	out["hy"] = snappedf(maxf(float(rec.get("hy", 0.0)), 0.0), PadSettings.Q_M)
	out["apron_m"] = snappedf(maxf(float(rec.get("apron_m", PadSettings.APRON_M)), 0.0),
			PadSettings.Q_M)
	out["z_off"] = snappedf(float(rec.get("z_off", 0.0)), PadSettings.Q_M)
	return out


## [param stats] ({z, span, talus_m}, as [method pad_stats] returns them) snapped
## to PadSettings.Q_Z_M — see there for why.
static func quantise_stats(stats: Dictionary) -> Dictionary:
	return {"z": snappedf(float(stats.get("z", 0.0)), PadSettings.Q_Z_M),
			"span": snappedf(float(stats.get("span", 0.0)), PadSettings.Q_Z_M),
			"talus_m": snappedf(float(stats.get("talus_m", 0.0)), PadSettings.Q_Z_M)}


## What a building persists about one of its pads once the server has measured
## it (the building's terrain_settled field): the geometry the measure was
## taken for, the rule it was taken under (PadSettings.talus_rule), and the measure.
static func settled_entry(rec: Dictionary, stats: Dictionary) -> Dictionary:
	var q := quantise(rec)
	var out := quantise_stats(stats)
	for k in ["lon", "lat", "yaw", "hx", "hy", "apron_m", "z_off"]:
		out[k] = float(q[k])
	out["rule"] = PadSettings.talus_rule()
	return out


## The persisted stats of [param entry] if it was measured for the geometry of
## [param rec], else {} — the building moved, or its footprint changed, since,
## or the talus rule did (PadSettings.talus_rule: the talus width is part of the
## measure, and a width measured for the straight ramp is too narrow for the S curve).
## Both sides are re-quantised: [param entry] came back through JSON.
##
## Within ONE quantum, not exactly: the building's pose itself is persisted
## rounded (PropNet: 5 mm, and its rotation), so the pose a restart replays is
## a few millimetres off the one the measure was taken on, and its quantised
## longitude can land on the next step. A step is a centimetre — far below
## anything that moves the median the platform sits at.
static func settled_stats(rec: Dictionary, entry: Dictionary) -> Dictionary:
	if entry.is_empty() or not (entry.has("z") and entry.has("talus_m") and entry.has("span")):
		return {}
	if str(entry.get("rule", "")) != PadSettings.talus_rule():
		return {}
	var a := quantise(rec)
	var b := quantise(entry)
	for k: String in SETTLED_TOLERANCE:
		var d := absf(float(a.get(k, INF)) - float(b.get(k, -INF)))
		if k == "lon" or k == "yaw":
			d = minf(d, absf(d - (360.0 if k == "lon" else TAU)))  # across the wrap
		if not (d <= SETTLED_TOLERANCE[k]):
			return {}
	return quantise_stats(entry)


## Rounding allowance (m) of the circle rejection in aprons_touch: the pairs it lets through still get the
## exact separating-axis test, so it only has to clear the rounding of the distance.
const APRONS_REJECT_SLACK_M := 1.0
## Rounding allowance (m) of the segment rejection in road_exclusion: the bound is computed in a
## different order than sdf_m, so it must clear the limit by more than any rounding of either.
const ROAD_REJECT_SLACK_M := 1.0
## A segment whose ends are farther apart in longitude than this (deg) is crossing the longitude wrap
## in the pad's frame (no road segment is that long): it is walked, never rejected.
const ROAD_REJECT_MAX_SEGMENT_DEG := 90.0


## Where [param lonlat] lies on the tangent plane at [param rec]'s centre, in metres (east, north):
## the frame sdf_m measures in, before its rotation by the pad's yaw.
static func _tangent_m(rec: Dictionary, lonlat: Vector2, m_per_deg: float) -> Vector2:
	var lat0: float = float(rec["lat"])
	var ls := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6)
	return Vector2(wrapf(lonlat.x - float(rec["lon"]), -180.0, 180.0) * ls * m_per_deg,
			(lonlat.y - lat0) * m_per_deg)


## How far each field may drift from the measured geometry before the measure is
## taken again: one quantum and a half, so one rounding step passes and two do not.
const SETTLED_TOLERANCE := {
	"lon": 1.5 * PadSettings.Q_DEG, "lat": 1.5 * PadSettings.Q_DEG,
	"yaw": 1.5 * PadSettings.Q_RAD,
	"hx": 1.5 * PadSettings.Q_M, "hy": 1.5 * PadSettings.Q_M,
	"apron_m": 1.5 * PadSettings.Q_M, "z_off": 1.5 * PadSettings.Q_M,
}


## Do the two records describe the same geometry? Compared on the quantised
## fields only — `z` is derived, not authored.
static func same_geometry(a: Dictionary, b: Dictionary) -> bool:
	for k in ["lon", "lat", "yaw", "hx", "hy", "apron_m", "z_off"]:
		if float(a.get(k, INF)) != float(b.get(k, -INF)):
			return false
	# A notch's floor is authored, not derived: moving it is a change of geometry.
	if is_notch(a) != is_notch(b):
		return false
	if is_notch(a) and float(a.get("z", INF)) != float(b.get("z", -INF)):
		return false
	return true


## How far from the pad CENTRE the rule can possibly move a vertex. Used by
## PadIndex to bucket the pad, by PlanetTerrain to pick the chunks to rebuild,
## and by GradeRefine to size the refinement band. It is an upper bound by
## construction (the talus is capped), never an estimate — see
## PadSettings.TALUS_MAX_M for why a bound and not a measurement.
##
## Measured from the half-diagonal, not the longer half side: a point d metres
## off the footprint lies up to |(hx, hy)| + d from its centre, past a corner.
## With the longer half side, the corner chunks of a 300 m village bed were
## never handed its ground.
static func reach_m(rec: Dictionary) -> float:
	return Vector2(float(rec.get("hx", 0.0)), float(rec.get("hy", 0.0))).length() \
			+ float(rec.get("apron_m", PadSettings.APRON_M)) \
			+ talus_cap(rec) + PadSettings.REACH_MARGIN_M


## How far from the pad CENTRE, on the tangent plane of [method sdf_m], [method apply] or [method shaved]
## with [param band_m] can move a vertex: past this they give the height back untouched, bit for bit. Not
## [method reach_m], whose largest half-side misses a footprint's corners: the half-diagonal here, for the
## native vertex loop, which leaves everything inside to GDScript.
static func apply_reach_m(rec: Dictionary, band_m: float = 0.0) -> float:
	var hx := float(rec.get("hx", 0.0))
	var hy := float(rec.get("hy", 0.0))
	return sqrt(hx * hx + hy * hy) + float(rec.get("apron_m", PadSettings.APRON_M)) \
			+ maxf(talus_cap(rec), band_m) + PadSettings.REACH_MARGIN_M + 1.0


## The pads of [param pads] that can move the ground at [param lonlat] ([method apply_reach_m]), in the
## same order: [method apply] gives the same bits with them as with all of [param pads], and a city's
## 170 pads cost a sample 1.6 ms (2026-11-05).
static func reaching(pads: Array, lonlat: Vector2, m_per_deg: float) -> Array:
	var out: Array = []
	for rec: Dictionary in pads:
		var reach := apply_reach_m(rec)
		if _tangent_m(rec, lonlat, m_per_deg).length_squared() <= reach * reach:
			out.append(rec)
	return out


## Side of a cell of [method cells_of] (m, north-south; narrower east-west by cos(latitude)). Roughly a
## refined sub-cell's reach: small enough that a cell holds the few pads standing there, large enough that
## a building is not listed in hundreds of cells.
const CELL_M := 32.0


## [param pads] indexed by [method cell_of]: cell -> the pads that can move the ground somewhere in it
## ([method apply_reach_m]), in the order of [param pads]. [method apply] gives the same bits with a cell's
## list as with all of [param pads]; a village chunk samples 70 000 sub-vertices over 169 pads, and this took
## one of them from 1 340 us to 140 (2026-11-06).
static func cells_of(pads: Array, m_per_deg: float) -> Dictionary:
	return _cells(pads, m_per_deg, false)[0]


## [method cells_of], with beside it cell -> [method frames] of that cell's pads in the same order (one
## frame per pad, shared by its cells): what [method apply] reads distances from.
static func cells_and_frames_of(pads: Array, m_per_deg: float) -> Array:
	return _cells(pads, m_per_deg, true)


static func _cells(pads: Array, m_per_deg: float, with_frames: bool) -> Array:
	var cells := {}
	var cell_frames := {}
	var cell_indices := {}
	var all_frames: Array = frames(pads) if with_frames else []
	for pi in pads.size():
		var rec: Dictionary = pads[pi]
		var reach := apply_reach_m(rec)
		var lon0 := float(rec["lon"])
		var lat0 := float(rec["lat"])
		var dlon := reach / (maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6) * m_per_deg)
		var dlat := reach / m_per_deg
		var lo := cell_of(Vector2(lon0 - dlon, lat0 - dlat), m_per_deg)
		var hi := cell_of(Vector2(lon0 + dlon, lat0 + dlat), m_per_deg)
		var frame: Variant = all_frames[pi] if with_frames else null
		_add_to_cells(cells, cell_frames, cell_indices, rec, frame, pi, lo, hi)
		# Across the longitude wrap: a point's longitude is never wrapped towards the pad.
		var wrap_x := roundi(360.0 * m_per_deg / CELL_M)
		if lon0 - dlon < -180.0:
			_add_to_cells(cells, cell_frames, cell_indices, rec, frame, pi,
					lo + Vector2i(wrap_x, 0), hi + Vector2i(wrap_x, 0))
		if lon0 + dlon > 180.0:
			_add_to_cells(cells, cell_frames, cell_indices, rec, frame, pi,
					lo - Vector2i(wrap_x, 0), hi - Vector2i(wrap_x, 0))
	return [cells, cell_frames, cell_indices]


static func _add_to_cells(cells: Dictionary, cell_frames: Dictionary, cell_indices: Dictionary, rec: Dictionary,
		frame: Variant, pi: int, lo: Vector2i, hi: Vector2i) -> void:
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			(cells.get_or_add(Vector2i(x, y), []) as Array).append(rec)
			if frame != null:
				(cell_frames.get_or_add(Vector2i(x, y), []) as Array).append(frame)
				(cell_indices.get_or_add(Vector2i(x, y), []) as Array).append(pi)


## The cell of [method cells_of] holding [param lonlat].
static func cell_of(lonlat: Vector2, m_per_deg: float) -> Vector2i:
	return Vector2i(floori(lonlat.x * m_per_deg / CELL_M), floori(lonlat.y * m_per_deg / CELL_M))


## The indices of [param points] (lon, lat) where [param rec] can move the ground ([method apply_reach_m]).
static func points_reached(rec: Dictionary, points: PackedVector2Array, m_per_deg: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var reach := apply_reach_m(rec)
	var reach2 := reach * reach
	var lon0 := float(rec["lon"])
	var lat0 := float(rec["lat"])
	var east := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6) * m_per_deg
	for k in points.size():
		var dy := (points[k].y - lat0) * m_per_deg
		if dy * dy > reach2:
			continue
		var dx := wrapf(points[k].x - lon0, -180.0, 180.0) * east
		if dx * dx + dy * dy <= reach2:
			out.append(k)
	return out


## How wide this pad's talus may grow. Measured at registration from the
## relief around the pad ([method pad_stats]) and stored in the record, not
## taken as the blanket PadSettings.TALUS_MAX_M — and that is a performance
## decision, not a cosmetic one: GradeRefine re-meshes every cell within the
## reach 8 × 8 finer, so a pad that only has 2 m of ground to make up must not
## claim the 120 m band a cliffside one needs. Measured on tarsis_3: the blanket
## bound refined 272 cells of a chunk and cost 772 ms; the measured one asks for
## a fortieth of that. Absent (a record not registered yet) falls back to the
## bound, which is the conservative answer.
static func talus_cap(rec: Dictionary) -> float:
	return minf(float(rec.get("talus_m", PadSettings.TALUS_MAX_M)), PadSettings.TALUS_MAX_M)


## Signed distance in metres from [param lonlat] to the pad's footprint
## rectangle: negative inside, 0 on its edge, positive outside. The standard
## 2-D box distance, evaluated in the pad's own frame on the tangent plane —
## over the ~170 m a pad can reach, the difference with the true spherical
## distance is nanometres on a body of planetary radius.
static func sdf_m(rec: Dictionary, lonlat: Vector2, m_per_deg: float) -> float:
	var p := local_m(rec, lonlat, m_per_deg)
	var qx := absf(p.x) - float(rec["hx"])
	var qy := absf(p.y) - float(rec["hy"])
	return Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length() + minf(maxf(qx, qy), 0.0)


## [param lonlat] in the record's own frame: metres along its +X and +Y on the
## tangent plane at its centre (+X at `yaw` from east toward north).
static func local_m(rec: Dictionary, lonlat: Vector2, m_per_deg: float) -> Vector2:
	var lat0: float = float(rec["lat"])
	var ls := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6)
	var e := wrapf(lonlat.x - float(rec["lon"]), -180.0, 180.0) * ls * m_per_deg
	var n := (lonlat.y - lat0) * m_per_deg
	var yaw: float = float(rec["yaw"])
	var c := PortableMath.cosine(yaw)
	var s := PortableMath.sine(yaw)
	return Vector2(e * c + n * s, -e * s + n * c)


## The direction of the point [param x], [param y] metres from the record's
## centre in its own frame: the inverse of [method local_m].
static func dir_at(rec: Dictionary, x: float, y: float, m_per_deg: float) -> Vector3:
	var lat0: float = float(rec["lat"])
	var ls := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6)
	var yaw: float = float(rec["yaw"])
	var c := PortableMath.cosine(yaw)
	var s := PortableMath.sine(yaw)
	var lon := float(rec["lon"]) + (x * c - y * s) / (ls * m_per_deg)
	var lat := clampf(lat0 + (x * s + y * c) / m_per_deg, -90.0, 90.0)
	return HEALPix.lonlat2vec(lon, lat)


## Do the footprints-plus-aprons of [param a] and [param b] touch? Then the two
## buildings share their flat ground, and PlanetData puts them on ONE level.
## The aprons are taken as rectangles (square corners, a little generous at the
## corners) and tested with separating axes on the tangent plane at [param a].
##
## Two rectangles whose circumscribed circles are apart do not touch, so the
## separating-axis test (trigonometry included) is only run inside that bound,
## plus a metre against rounding. PadLevels.settle asks this of every pad of a
## village for every pad it re-levels — up to 1 600 calls, 8 µs each, for one
## building, with 8-21 % of the pairs inside the bound
## (test/perf/server_ingest_bench, 2026-10-16). Same answer, pair for pair.
static func aprons_touch(a: Dictionary, b: Dictionary, m_per_deg: float) -> bool:
	if is_notch(a) or is_notch(b):
		return false  # a notch has no level to share
	var lat0: float = float(a["lat"])
	var ls := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6)
	var t := Vector2(wrapf(float(b["lon"]) - float(a["lon"]), -180.0, 180.0) * ls * m_per_deg,
			(float(b["lat"]) - lat0) * m_per_deg)
	var ea := Vector2(float(a["hx"]), float(a["hy"])) + Vector2.ONE * float(a["apron_m"])
	var eb := Vector2(float(b["hx"]), float(b["hy"])) + Vector2.ONE * float(b["apron_m"])
	if t.length() > ea.length() + eb.length() + APRONS_REJECT_SLACK_M:
		return false
	var ya: float = float(a["yaw"])
	var yb: float = float(b["yaw"])
	var axes := [Vector2(PortableMath.cosine(ya), PortableMath.sine(ya)), Vector2(-PortableMath.sine(ya), PortableMath.cosine(ya)),
			Vector2(PortableMath.cosine(yb), PortableMath.sine(yb)), Vector2(-PortableMath.sine(yb), PortableMath.cosine(yb))]
	for l: Vector2 in axes:
		var ra: float = ea.x * absf((axes[0] as Vector2).dot(l)) + ea.y * absf((axes[1] as Vector2).dot(l))
		var rb: float = eb.x * absf((axes[2] as Vector2).dot(l)) + eb.y * absf((axes[3] as Vector2).dot(l))
		if absf(t.dot(l)) > ra + rb:
			return false
	return true


## Does [param a] rank above [param b] for the shared level of touching pads?
## The larger footprint wins; equal footprints are ordered by uuid so the
## answer never depends on the order the pads were registered in.
static func outranks(a: Dictionary, b: Dictionary) -> bool:
	var sa := float(a["hx"]) * float(a["hy"])
	var sb := float(b["hx"]) * float(b["hy"])
	if sa != sb:
		return sa > sb
	return str(a["uuid"]) > str(b["uuid"])


## The SAMPLE_N × SAMPLE_N directions the pad's altitude is read at: an even
## grid over the BOUNDING BOX of the footprint and its apron, in the pad's own
## frame. That whole area is what ends up level and what a player walks and
## parks on, so it is the area the median should describe — the four corners of
## the box reach a few metres past the apron's rounded edge, which changes
## nothing a median notices. Deterministic and independent of any chunk, which
## is what makes the altitude the same on every machine.
static func sample_dirs(rec: Dictionary, m_per_deg: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := PadSettings.SAMPLE_N
	if n < 2 or m_per_deg <= 0.0:
		return out
	var apron: float = float(rec["apron_m"])
	return grid_dirs(rec, float(rec["hx"]) + apron, float(rec["hy"]) + apron, n, m_per_deg)


## An even [param n] × [param n] grid of directions over ±[param ex] × ±[param ey]
## metres of the record's own frame, row by row.
static func grid_dirs(rec: Dictionary, ex: float, ey: float, n: int, m_per_deg: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var inv := 1.0 / float(n - 1)
	out.resize(n * n)
	for j in n:
		var y := -ey + 2.0 * ey * float(j) * inv
		for i in n:
			out[j * n + i] = dir_at(rec, -ex + 2.0 * ex * float(i) * inv, y, m_per_deg)
	return out


## The levelled altitude of [param rec]: the MEDIAN of the raw relief over the
## footprint and its apron, plus the pad's own offset.
##
## The median and not the mid-point between the lowest and the highest sample:
## a single spike inside the footprint — a boulder, a corundum crack crossing a
## corner — drags a (min+max)/2 platform metres off the ground the building
## actually stands on, while the median ignores it and still splits cut and
## fill evenly on any regular slope.
##
## [param sampler] is `func(dir) -> raw height`; feeding it the same sampler on
## the client and on the server is what makes the two agree, exactly as
## GradeProfile.compute does for a railway's profile.
static func pad_height(rec: Dictionary, sampler: Callable, m_per_deg: float) -> float:
	return float(pad_stats(rec, sampler, m_per_deg)["z"])


## [method pad_height] plus the SPAN of the relief it levelled — how much
## height the talus has to absorb at worst. TerrainPad reports in the inspector
## when that span is more than PadSettings.TALUS_MAX_M can take without leaving
## a step, which is the one case a designer has to move the building for.
##
## Returns {z: float, span: float, talus_m: float}.
static func pad_stats(rec: Dictionary, sampler: Callable, m_per_deg: float) -> Dictionary:
	var dirs := sample_dirs(rec, m_per_deg)
	if dirs.is_empty():
		return {"z": float(rec.get("z_off", 0.0)), "span": 0.0, "talus_m": 0.0}
	var hs := PackedFloat64Array()
	hs.resize(dirs.size())
	for i in dirs.size():
		hs[i] = float(sampler.call(dirs[i]))
	hs.sort()
	var n := hs.size()
	@warning_ignore("integer_division")
	var mid := n / 2
	var med: float = hs[mid] if n % 2 == 1 else 0.5 * (hs[mid - 1] + hs[mid])
	var z := med + float(rec.get("z_off", 0.0))
	# How much height the talus has to make up, measured on the ground it will
	# actually run over — rings out to the bound, not the footprint. Under-
	# reading here only caps the talus a little early (a small step, which the
	# inspector warns about); over-reading costs refined cells, so the margin is
	# deliberately small.
	var worst := hs[n - 1] - z
	for d in reach_probe_dirs(rec, m_per_deg):
		worst = maxf(worst, absf(float(sampler.call(d)) - z))
	var talus := minf(talus_width(worst * 1.25) + 4.0, PadSettings.TALUS_MAX_M)
	return {"z": z, "span": hs[n - 1] - hs[0], "talus_m": talus}


## Rings of directions across the widest talus a pad could ever grow, for
## [method pad_stats] to size the real one from. Coarse on purpose — this
## answers "how much height is out there", not "what is the ground exactly".
static func reach_probe_dirs(rec: Dictionary, m_per_deg: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if m_per_deg <= 0.0:
		return out
	var lat0: float = float(rec["lat"])
	var lon0: float = float(rec["lon"])
	var ls := maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6)
	var base: float = maxf(float(rec["hx"]), float(rec["hy"])) + float(rec["apron_m"])
	for ring in 4:
		var r := base + PadSettings.TALUS_MAX_M * float(ring + 1) * 0.25
		for k in 16:
			var a := TAU * float(k) / 16.0
			var lon := lon0 + (r * PortableMath.cosine(a)) / (ls * m_per_deg)
			var lat := clampf(lat0 + (r * PortableMath.sine(a)) / m_per_deg, -90.0, 90.0)
			out.append(HEALPix.lonlat2vec(lon, lat))
	return out


## The pad of [param pads] whose footprint is nearest to [param lonlat], as
## {hit, rec, d}. Ties are broken on the uuid so two pads sharing an edge give
## the same answer whatever order the index handed them in — an ordering that
## changed with the caller would carve the shared vertex differently in the
## mesh and in the collision.
static func nearest(pads: Array, lonlat: Vector2, m_per_deg: float) -> Dictionary:
	var best_d := INF
	var best: Dictionary = {}
	for rec: Dictionary in pads:
		var d := sdf_m(rec, lonlat, m_per_deg)
		if d < best_d - 1e-9:
			best_d = d
			best = rec
		elif absf(d - best_d) <= 1e-9 and not best.is_empty() \
				and str(rec["uuid"]) < str(best["uuid"]):
			best = rec
	if best.is_empty():
		return {"hit": false, "rec": {}, "d": INF}
	return {"hit": true, "rec": best, "d": best_d}


## [param pads] read once for many [method nearest_d] calls: per pad its centre, its latitude's scale, its yaw's
## cosine and sine and its half extents — what sdf_m works out again at every call.
static func frames(pads: Array) -> Array:
	var out: Array = []
	for rec: Dictionary in pads:
		var lat0: float = float(rec["lat"])
		var yaw: float = float(rec["yaw"])
		out.append(PackedFloat64Array([float(rec["lon"]), lat0, maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6),
				PortableMath.cosine(yaw), PortableMath.sine(yaw), float(rec["hx"]), float(rec["hy"])]))
	return out


## [method nearest]'s distance over pads read by [method frames]: the same arithmetic, the same answer to the bit
## (test_nova pins it); INF when there is no pad.
static func nearest_d(pad_frames: Array, lonlat: Vector2, m_per_deg: float) -> float:
	var best_d := INF
	for f: PackedFloat64Array in pad_frames:
		var e := wrapf(lonlat.x - f[0], -180.0, 180.0) * f[2] * m_per_deg
		var n := (lonlat.y - f[1]) * m_per_deg
		var c := f[3]
		var s := f[4]
		var p := Vector2(e * c + n * s, -e * s + n * c)
		var qx := absf(p.x) - f[5]
		var qy := absf(p.y) - f[6]
		var d := Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length() + minf(maxf(qx, qy), 0.0)
		if d < best_d - 1e-9:
			best_d = d
	return best_d


## The pad height of a terrain vertex at signed distance [param d] from
## [param rec]'s footprint, whose height is [param h] after every other
## modifier (the railway carve included — a building beside a road meets the
## road bed, not the raw relief).
##
## Flat over the footprint and its apron — the ground that MUST be level —
## then a talus whose WIDTH is derived from the height it has to absorb
## ([method talus_width]), so the ramp is walkable and drivable whatever the
## height difference. The talus is an S curve (smoothstep): it leaves the apron and meets
## the relief level, with no crease at either edge, and its steepest point is
## PadSettings.TALUS_SLOPE because the width is spread to allow for it.
static func height_at(h: float, rec: Dictionary, d: float) -> float:
	var z: float = float(rec["z"])
	var apron: float = float(rec["apron_m"])
	if d <= apron:
		return z
	var talus := minf(talus_width(absf(h - z)), talus_cap(rec))
	if talus <= 1e-6 or d >= apron + talus:
		return h
	return lerpf(z, h, smoothstep(0.0, 1.0, (d - apron) / talus))


## The width of a talus that absorbs [param dh] metres of height with its
## steepest point at PadSettings.TALUS_SLOPE (an S curve is TALUS_SPREAD times
## wider than a straight ramp of that slope). Uncapped: the callers cap it.
static func talus_width(dh: float) -> float:
	return PadSettings.TALUS_SPREAD * dh / PadSettings.TALUS_SLOPE


## The per-vertex pad rule: [param h] moved by the nearest of [param pads],
## blended with every other pad that reaches the point.
##
## The nearest pad alone switches altitude on the line halfway between two
## pads: on a slope, two neighbours' platforms differ by metres and that line
## becomes a cliff the grid draws as saw teeth (tarsis_3 village 2). So:
##   · inside ONE apron the ground is that pad's platform, exactly;
##   · where aprons overlap, they are blended by their depth into their own
##     apron over d² — the ramp between two close buildings, joining each flat
##     apron without a step;
##   · past every apron, each pad's own rule ([method height_at]) is weighted
##     by 1/(distance to its apron)², faded to 0 over the last
##     PadSettings.NEIGHBOUR_FADE_M of its reach;
##   · both weights grow without bound where the flat ground they continue
##     ends (a footprint's edge, an apron's edge), so the ground meets every
##     building at its own floor and every talus starts from its apron;
##   · the fade makes a pad join and leave the blend at weight 0, so the
##     ground is continuous wherever the set of pads changes (the measured
##     talus cap keeps a margin, so its own rule has normally handed the
##     ground back to the relief by then);
##   · it never involves a pad beyond its reach_m, the only pads the index
##     guarantees to every chunk containing the point (a pad seen by one chunk
##     and not by its neighbour would tear their shared border).
## Inside a footprint nothing is blended. A point only one pad reaches gets
## exactly the single-pad rule — a lone building is untouched by this.
##
## [param pad_frames], when given, is [method frames] of [param pads] (GradeBed's per-cell index): the
## distances are then read without the records' trigonometry, to the same bits.
static func apply(h: float, lonlat: Vector2, pads: Array, m_per_deg: float, pad_frames: Array = []) -> float:
	if pads.is_empty():
		return h
	var split = _notches_split(pads)
	if split != null:
		# Pads first (a lift standing beside a building meets its ground), then the notches cut down.
		return _cut_notches(_apply_pads(h, lonlat, split[0], m_per_deg), lonlat, split[1], m_per_deg)
	return _apply_pads(h, lonlat, pads, m_per_deg, pad_frames)


## Whether the C# twin (PadBedNative) is used; tests turn it off to compare.
static var use_native := true
static var _native_tried := false
static var _native_script: Script = null
static var _native_mutex := Mutex.new()


static func native_available() -> bool:
	_native_mutex.lock()
	if not _native_tried:
		_native_tried = true
		_native_script = NativeScript.load_usable("res://scenes/planet/native/PadBedNative.cs",
				["Configure", "AddPad", "AddCell", "Apply"])
	_native_mutex.unlock()
	return _native_script != null


## A PadBedNative holding [param pads] and the index [param indexed] (cells_and_frames_of of them):
## [method apply] on a cell's pads, to the bit, for GradeBed.apply. Null without the assembly.
static func make_native(pads: Array, indexed: Array, m_per_deg: float) -> RefCounted:
	if not use_native or pads.is_empty() or not native_available():
		return null
	var n: RefCounted = _native_script.new()
	n.Configure(m_per_deg, CELL_M, PadSettings.TALUS_SPREAD, PadSettings.TALUS_SLOPE, PadSettings.NEIGHBOUR_FADE_M)
	# Ranks in String order (the order nearest's ties and the blends' sorts use); equal uuids, equal ranks.
	var uuids: Array = []
	for rec: Dictionary in pads:
		uuids.append(str(rec["uuid"]))
	var sorted := uuids.duplicate()
	sorted.sort_custom(func(a: String, b: String) -> bool: return a < b)
	var rank_of := {}
	for u: String in sorted:
		if not rank_of.has(u):
			rank_of[u] = rank_of.size()
	var frames_all := frames(pads)
	for i in pads.size():
		var rec: Dictionary = pads[i]
		n.AddPad(frames_all[i], float(rec["z"]), float(rec["apron_m"]), talus_cap(rec), int(rank_of[uuids[i]]),
				is_notch(rec))
	var cell_indices: Dictionary = indexed[2]
	for cell: Vector2i in cell_indices:
		n.AddCell(cell.x, cell.y, PackedInt32Array(cell_indices[cell]))
	return n


## Each pad's [method sdf_m] at [param lonlat], from [param pad_frames] ([method frames] of [param pads])
## when it matches them: the same arithmetic as [method nearest_d], the same bits.
static func _distances(pads: Array, lonlat: Vector2, m_per_deg: float, pad_frames: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(pads.size())
	if pad_frames.size() != pads.size():
		for i in pads.size():
			out[i] = sdf_m(pads[i], lonlat, m_per_deg)
		return out
	for i in pad_frames.size():
		var f: PackedFloat64Array = pad_frames[i]
		var e := wrapf(lonlat.x - f[0], -180.0, 180.0) * f[2] * m_per_deg
		var n := (lonlat.y - f[1]) * m_per_deg
		var c := f[3]
		var s := f[4]
		var p := Vector2(e * c + n * s, -e * s + n * c)
		var qx := absf(p.x) - f[5]
		var qy := absf(p.y) - f[6]
		out[i] = Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length() + minf(maxf(qx, qy), 0.0)
	return out


## [method apply] for building pads only (no notch in [param pads]). Each pad's distance is worked out
## once ([method _distances]): the nearest (as [method nearest] picks it, ties on the uuid) and the blend
## read the same values. Twice over every pad within reach, it was ~400 µs a sub-vertex in a village of 114
## pads, three quarters of a chunk's 16 s (2026-11-29).
static func _apply_pads(h: float, lonlat: Vector2, pads: Array, m_per_deg: float, pad_frames: Array = []) -> float:
	if pads.is_empty():
		return h
	var ds := _distances(pads, lonlat, m_per_deg, pad_frames)
	var best_d := INF
	var best_i := -1
	for i in pads.size():
		var d := ds[i]
		if d < best_d - 1e-9:
			best_d = d
			best_i = i
		elif absf(d - best_d) <= 1e-9 and best_i >= 0 \
				and str(pads[i]["uuid"]) < str(pads[best_i]["uuid"]):
			best_i = i
	if best_i < 0:
		return h
	var d_min := best_d
	var near_h := height_at(h, pads[best_i], d_min)
	if pads.size() < 2 or d_min <= 0.0:
		return near_h
	var blend: Array = []
	var aprons: Array = []
	for i in pads.size():
		var rec: Dictionary = pads[i]
		var d := ds[i]
		var apron := float(rec["apron_m"])
		if d <= apron:
			aprons.append([str(rec["uuid"]), d, rec, apron])
			continue
		var fade := (apron + talus_cap(rec) - d) / PadSettings.NEIGHBOUR_FADE_M
		if fade > 0.0:
			blend.append([str(rec["uuid"]), d, rec, minf(fade, 1.0)])
	# Summed in uuid order: the index hands pads in an order that depends on
	# the chunk, and the mesh, the collision and the neighbouring chunk must
	# add the same floats in the same order to get the same bits.
	if not aprons.is_empty():
		# The apron is FLAT: the ground a truck parks on is the platform, whatever
		# the neighbours. Blending every pad from the footprint's edge, as this did,
		# let a village's twenty neighbours pull the apron towards their own
		# altitudes and the raw relief until nothing of its 8 m was left (tarsis_3
		# village 2, the cargo depot). Only where two aprons overlap — buildings
		# closer than their aprons, which cannot both be flat — is there a ramp:
		# each weighs its depth into its own apron over d², so it is 0 at its
		# apron's edge (the ground joins the neighbour's flat apron there) and
		# infinite at its footprint's (every building meets its own floor).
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
		# Not necessarily the nearest: past its own reach the nearest pad has
		# faded out while a farther one with a wider talus still holds the ground.
		return height_at(h, blend[0][2], float(blend[0][1]))
	# Past every apron, each pad weighs 1/(distance to its APRON)²: infinite at
	# the apron's edge, so the talus starts from the flat apron without a step.
	blend.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var sw := 0.0
	var swh := 0.0
	for e: Array in blend:
		var d: float = e[1]
		var s: float = d - float(e[2]["apron_m"])
		var w: float = float(e[3]) / (s * s)
		sw += w
		swh += w * height_at(h, e[2], d)
	return swh / sw


## The coarse-LOD rule, the exact counterpart of GradeBed.shaved_height: within
## the footprint, its apron and [param band_m] more (one and a half vertex
## pitches), the ground is CLAMPED to the platform — never interpolated towards
## it.
##
## A clamp and not a blend, and that is the whole point. A 20 x 97 m footprint
## on a 25 m grid holds THREE vertices: pulling those three down to the
## platform and lerping their neighbours back towards the raw relief leaves
## every triangle between them sloping up through the building's floor, which
## is exactly what "le terrain rentre à l'intérieur" looks like (measured on
## tarsis_3, LOD n8192). `min` cannot do that: no coarse vertex anywhere near
## the pad ends up above the platform, so no coarse triangle can either. The
## price is a step at the band's edge, visible only from the distance the
## chunk is coarse at — the same bargain the roads struck for the same reason.
##
## Where the ground is already BELOW the platform, `min` leaves it alone: a
## building on fill does not grow a mesa around itself at LOD.
static func shaved(h: float, lonlat: Vector2, pads: Array, m_per_deg: float,
		band_m: float) -> float:
	if pads.is_empty() or band_m <= 0.0:
		return h
	var split = _notches_split(pads)
	if split != null:
		return _cut_notches(_shaved_pads(h, lonlat, split[0], m_per_deg, band_m), lonlat,
				split[1], m_per_deg, band_m)
	return _shaved_pads(h, lonlat, pads, m_per_deg, band_m)


## [method shaved] for building pads only (no notch in [param pads]).
static func _shaved_pads(h: float, lonlat: Vector2, pads: Array, m_per_deg: float,
		band_m: float) -> float:
	if pads.is_empty():
		return h
	var q := nearest(pads, lonlat, m_per_deg)
	if not q["hit"]:
		return h
	var rec: Dictionary = q["rec"]
	if float(q["d"]) > float(rec["apron_m"]) + band_m:
		return h
	return minf(h, float(rec["z"]))


## Does a grid corner at [param lonlat] stand close enough to a pad that its
## cell must be refined? Half a pitch of slack past the rule's reach, the same
## rule and the same reason as GradeRefine._near_track: a straight edge through
## a square passes within half a side of one of its corners, so a cell the pad
## reaches into always has a corner this close.
##
## Pads are bounded by PadSettings.TALUS_MAX_M, so this is decided from the
## record alone — every chunk sharing a border evaluates it on the same
## directions and reaches the same answer, which is what keeps the refined
## patches of two neighbours from tearing.
##
## [param pad_frames], when given, is [method frames] of [param pads]: the distances without the records'
## trigonometry, to the same bits (GradeRefine asks it of every corner of a chunk).
static func near(pads: Array, lonlat: Vector2, m_per_deg: float, pitch: float, pad_frames: Array = []) -> bool:
	var ds := _distances(pads, lonlat, m_per_deg, pad_frames)
	for i in pads.size():
		var rec: Dictionary = pads[i]
		if ds[i] <= float(rec["apron_m"]) + talus_cap(rec) \
				+ PadSettings.REACH_MARGIN_M + 0.5 * pitch:
			return true
	return false


## The stretches of a road centreline that fall inside [param rec]'s footprint,
## as [lo, hi] intervals of ABSOLUTE along-metres — the same shape the bridge
## decks hand RoadCut.split, so a pad cuts a ribbon exactly the way a viaduct
## already does.
##
## [param cl] / [param cum] are a road record's centreline and cumulative
## lengths. The walk is at a fixed step and each run is widened by half a step
## on both sides: cutting a few centimetres too much leaves a clean edge, while
## cutting too little leaves a sliver of asphalt inside the building.
## [param half_width_m] is the ribbon's own half width: the centreline is what
## is walked, but it is the ribbon's CORNER that pokes through the wall, and on
## a road crossing at an angle that corner reaches half a width further in
## (measured: 55 cm of asphalt left inside a depot when the width was ignored).
##
## A road piece is long (median 12.7 km, up to 40 km on tarsis_3) and a pad is
## tens of metres wide: walking every piece of the 9 pixels around it at 25 cm
## cost 23-31 ms a building, for nothing in nearly every case (0 of 40 pads cut a
## road; test/perf/server_ingest_bench, 2026-10-16). A segment that stays farther
## from the footprint's centre than its half-diagonal + the margin holds no
## inside sample (the box distance is at least the distance to the centre minus
## the half-diagonal), so its walk is skipped — while no run is open, which is
## the only state a skipped walk could have changed. Same intervals, bit for bit.
static func road_exclusion(rec: Dictionary, cl: PackedVector2Array,
		cum: PackedFloat64Array, m_per_deg: float,
		half_width_m: float = 0.0) -> Array:
	var out: Array = []
	var n := cl.size()
	if n < 2 or cum.size() != n or m_per_deg <= 0.0 or is_notch(rec):
		return out
	var limit: float = PadSettings.ROAD_CUT_MARGIN_M + maxf(half_width_m, 0.0)
	var step: float = PadSettings.ROAD_CUT_STEP_M
	var half := 0.5 * step
	var reach: float = Vector2(float(rec["hx"]), float(rec["hy"])).length() + limit + ROAD_REJECT_SLACK_M
	var lat0: float = float(rec["lat"])
	var east_m_per_deg: float = maxf(PortableMath.cosine(deg_to_rad(clampf(lat0, -89.5, 89.5))), 1e-6) * m_per_deg
	var wrap_guard_m: float = ROAD_REJECT_MAX_SEGMENT_DEG * east_m_per_deg
	var run_lo := INF
	var prev := INF
	var pa := _tangent_m(rec, cl[0], m_per_deg)
	for i in n - 1:
		var a: float = cum[i]
		var b: float = cum[i + 1]
		var pb := _tangent_m(rec, cl[i + 1], m_per_deg)
		var far: bool = run_lo == INF and absf(pb.x - pa.x) < wrap_guard_m \
				and Geometry2D.get_closest_point_to_segment(Vector2.ZERO, pa, pb).length() > reach
		pa = pb
		if b - a <= 1e-9 or far:
			continue
		var s := a
		while s <= b:
			var t := (s - a) / (b - a)
			var p := cl[i].lerp(cl[i + 1], t)
			var inside := sdf_m(rec, p, m_per_deg) <= limit
			if inside and run_lo == INF:
				run_lo = s - half
			elif not inside and run_lo != INF:
				out.append(Vector2(run_lo, prev + half))
				run_lo = INF
			prev = s
			s += step
	if run_lo != INF:
		out.append(Vector2(run_lo, prev + half))
	return out
