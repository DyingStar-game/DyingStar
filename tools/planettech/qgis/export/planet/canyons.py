"""
Canyons and cliffs → the CANYON_ZONE, CANYON and CLIFF parts of the terrain-modifier pack.
==========================================================================================

Same principle as the mountains (mountains.py): the relief is never baked,
only the INTENT is tiled — a polygon or a line and its parameters — with the
POPULATE record layout (dsmp.pack_populate) under three kinds of their own.

canyon_zone (KIND_CANYON_ZONE)
------------------------------
    The area of a procedural canyon network, tiled exactly like a
    mountain_range: the clip box is EXPANDED by the feather (+ the probe /
    stitch slack) so a runtime feathering the depth from the distance to the
    edge never measures against a synthetic clip edge, and the ring is never
    simplified.  A tile whose expanded box lies inside the ring gets a
    ``full`` record.

canyon (KIND_CANYON) / cliff (KIND_CLIFF) — record layout "clipped_v2"
---------------------------------------------------------------------
    Each tile within reach of the line gets only the PIECES of the line that
    lie inside the tile's box grown by the reach (+ the probe / stitch slack),
    Douglas-Peucker'd for the level with both piece ends pinned.  Reach: a
    canyon's rim half-width plus the wander of its walls (capped at
    ``CANYON_WANDER_MAX_M``: a 100 km trough does not wander 50 km), a
    cliff's face and talus band.

    A canyon's depth grows from its head and a cliff tapers at both ends, so
    the runtime needs the curvilinear abscissa: every record carries, on top
    of the feature's fields, ``along_start_m`` / ``along_end_m`` (abscissa of
    the piece's first and last vertex along the WHOLE line, metres from the
    head) and ``line_length_m``.  Pieces of neighbouring tiles overlap by
    twice the reach and share the original vertices, so a line is continuous
    across tile borders.  (Layout "whole_v1", the first version, repeated the
    whole polyline in every tile of every level: ~1 GB for 1500 canyons.)

All three are baked n1…export_nside (modifier_geom.level_policy); records
stack, no overlap rule.

Absolute floor profile (canyon lines, stage 5)
----------------------------------------------
    A canyon line may carry a ``floor_profile`` text field (JSON, see
    ``parse_floor_profile``): rows ``[floor_m, depth_m, width_top_m,
    width_bottom_m]`` spaced evenly along the line from its first vertex (the
    head) to its last (the mouth). The floor altitude is absolute (the
    sampler's datum: the ground the game carves into), depth_m the nominal
    depth below the ground the generator saw (the relief's proportions).
    The game then lays the floor at that altitude wherever the ground stands
    above it, and the canyon opens where the ground drops below its floor.

    The profile is a function of the abscissa, never of the record's vertices:
    every record carries ``floor_n`` (points in the line's profile at its
    level), ``floor_i0`` (the first point it holds), ``floor_ds`` (metres
    between points), then the points from ``floor_i0`` on, as repeated
    ``floor_z`` (f32, the floor altitude) and ``floor_w`` (i32: width_top,
    width_bottom and depth in 4 m units, ``pack_floor_w``) props — the
    points within ``FLOOR_MARGIN``
    of its piece plus one on each side (the game's cubic interpolation then
    reads the same neighbours in every tile). Two tiles holding the line
    therefore evaluate the same profile at the same abscissa, whatever their
    Douglas-Peucker kept. A level whose pieces would need more points than a
    record holds (``FLOOR_PROP_BUDGET``) gets the profile resampled evenly to
    fewer points, once for the whole line (so its tiles still agree).

    Backward compatible: the line's depth / width_top / width_bottom fields
    stay in every record (an older game carves by them, as before); a record
    without floor_* props decodes and carves exactly as before. The vertices
    shared by two canyon lines (a tributary's end on its trunk) are kept by
    the simplification, so the game sees the junction in every tile.

Presets
-------
    ``ZONE_PRESETS`` (by ``style``), ``CANYON_PRESETS`` (by ``profile``) and
    ``CLIFF_PRESETS`` (by ``shape``) fill every NULL field, so the pack always
    carries explicit values and the runtime needs no preset table — the
    mountains' rule.  The canyon line keeps its catalogue fields (``depth``,
    ``width_top``, ``width_bottom``, ``profile``: the names the game's
    canyon file ds_canyons_v1 already uses, see docs/CANYON.md).
"""

import hashlib
import json
import math

from . import dsmp
from . import modifier_geom as mg
from .biomes import props_of, MIN_RING_POINTS
from .mountains import FEATHER_MIN_M, _slack_m, _expanded_box

ZONE_PRESETS = {
    "dendritic": dict(spacing_m=8000.0, depth_m=300.0, width_m=1200.0, floor_share=0.15,
                      branching=3, taper=0.55, sinuosity=0.5, profile="staircase",
                      feather_m=3000.0, seed=0),
    "rift": dict(spacing_m=25000.0, depth_m=600.0, width_m=4000.0, floor_share=0.4,
                 branching=1, taper=0.4, sinuosity=0.1, profile="u",
                 feather_m=4000.0, seed=0),
    "slot": dict(spacing_m=3000.0, depth_m=120.0, width_m=60.0, floor_share=0.1,
                 branching=2, taper=0.6, sinuosity=0.7, profile="slot",
                 feather_m=1000.0, seed=0),
    "mesa": dict(spacing_m=5000.0, depth_m=400.0, width_m=2500.0, floor_share=0.5,
                 branching=3, taper=0.6, sinuosity=0.3, profile="staircase",
                 feather_m=3000.0, seed=0),
}
ZONE_PRESETS["custom"] = dict(ZONE_PRESETS["dendritic"])

CANYON_PRESETS = {
    "v": dict(depth=300.0, width_top=1500.0, width_bottom=30.0),
    "u": dict(depth=400.0, width_top=3000.0, width_bottom=800.0),
    "slot": dict(depth=100.0, width_top=40.0, width_bottom=5.0),
    "staircase": dict(depth=400.0, width_top=2000.0, width_bottom=60.0),
}

CLIFF_PRESETS = {
    "straight": dict(height=80.0),
    "eroded": dict(height=60.0),
    "fractured": dict(height=100.0),
    "spiky": dict(height=120.0),
}

#: i32 fields of the records — everything else in a preset is f32 or a string.
_INT_FIELDS = ("branching", "seed")

#: Wander of a canyon's walls around their profile, as a share of width_top
#: (the game's canyon file noise is 0.3–0.5 of the width), capped for wide
#: troughs, and a cliff's band (face + talus) in face heights — the reach of a
#: line record.
CANYON_WANDER_SHARE = 0.5
CANYON_WANDER_MAX_M = 5000.0
CLIFF_BAND_HEIGHTS = 3.0
LINE_REACH_MIN_M = 200.0

#: Value of the manifest's "line_records" key for the canyon / cliff parts.
LINE_RECORDS = "clipped_v2"

#: The canyon line's absolute floor profile field (QGIS text, JSON) and its records' layout name (manifest
#: "floor_profile"). A record carries at most 255 props; the points it holds reach this far past its piece's ends:
#: FLOOR_MARGIN_WIDTHS x the line's widest width_top + FLOOR_MARGIN_M (the game reads the profile at its side
#: canyons' own abscissa, up to two of their cells = 1.6 x width_top from the sample).
FLOOR_FIELD = "floor_profile"
FLOOR_LAYOUT = "uniform_v1"
FLOOR_PROP_BUDGET = 255
FLOOR_MARGIN_WIDTHS = 2.0
FLOOR_MARGIN_M = 500.0


def resolve_preset(fields, key, presets, default):
    """The feature's fields with every NULL / missing value filled from the
    preset named by its [key] field. Returns a new dict; [key] itself is kept."""
    name = str(fields.get(key) or default)
    if name not in presets:
        name = default
    preset = presets[name]
    out = dict(fields)
    out[key] = name
    for k, value in preset.items():
        cur = out.get(k)
        if cur is None or cur == "":
            out[k] = value
    for k, value in preset.items():
        if out.get(k) is None or isinstance(value, str):
            continue
        out[k] = int(out[k]) if k in _INT_FIELDS else float(out[k])
    return out


def build_zone_part(zones, radius_m, export_nside, max_quadtree_nside, table, verbose=True):
    """Build the CANYON_ZONE part's levels and manifest.

    zones: [{"ring": [(lon, lat), …], "props": {field: value, …}}, …]
    Returns (levels, manifest) for dsmp.write_part(path, dsmp.KIND_CANYON_ZONE, …).
    """
    policy = mg.level_policy(export_nside, max_quadtree_nside)["canyon_zone"]
    levels_ns = mg.levels_for(policy)
    slack = _slack_m(max_quadtree_nside, radius_m)

    prepared = []
    for zi, z in enumerate(zones):
        ring = [(float(p[0]), float(p[1])) for p in z.get("ring", [])]
        if len(ring) < MIN_RING_POINTS:
            continue
        fields = resolve_preset(z.get("props", {}), "style", ZONE_PRESETS, "dendritic")
        fields["feather_m"] = max(float(fields["feather_m"]), FEATHER_MIN_M)
        prepared.append({
            "ring": ring,
            "margin_m": fields["feather_m"] + slack,
            "type_sid": table.intern("canyon_zone"),
            "index": zi,
            "props": props_of(fields, table),
        })

    levels = []
    counts = {"features": len(prepared), "records_per_level": {}, "full_per_level": {}}
    digest = hashlib.sha1()
    for nside in levels_ns:
        per_tile = {}
        n_full = 0
        for zone in prepared:
            margin = zone["margin_m"]
            for ipix in mg.tiles_for_polygon(nside, zone["ring"], margin, radius_m):
                box = _expanded_box(nside, ipix, margin, radius_m)
                if mg.bbox_inside_ring(box, zone["ring"]):
                    rec = dsmp.pack_populate(zone["type_sid"], zone["index"],
                                             dsmp.COVERAGE_FULL, zone["props"])
                    n_full += 1
                else:
                    piece = mg.clip_polygon_to_bbox(zone["ring"], box)
                    if len(piece) < MIN_RING_POINTS:
                        continue
                    rec = dsmp.pack_populate(zone["type_sid"], zone["index"],
                                             dsmp.COVERAGE_PARTIAL, zone["props"],
                                             vertices=piece)
                per_tile.setdefault(ipix, []).append(rec)
        tiles = _tiles(per_tile, digest)
        levels.append((nside, tiles))
        counts["records_per_level"][str(nside)] = sum(len(b) for b in per_tile.values())
        counts["full_per_level"][str(nside)] = n_full
        if verbose:
            print("    n%-5d %6d tiles %7d records (%d full)"
                  % (nside, len(tiles), counts["records_per_level"][str(nside)], n_full))
    man = _manifest("canyon_zone", policy, levels_ns, export_nside,
                    max_quadtree_nside, radius_m, counts, digest)
    return levels, man


#: Up to this nside a tile's lon/lat box is taken from its densely sampled
#: boundary: the corner + centre box of healpix_utils.get_tile_lonlat_bbox
#: misses the bulge of the curved edges of big tiles (a line through that bulge
#: would get no piece). Finer tiles use corners + edge midpoints + a safety
#: share. Longitudes are folded into [-180, 180): a tile across the seam (or
#: holding a pole) gets every longitude — its corner box came out in 180..360.
DENSE_BOX_MAX_NSIDE = 64
DENSE_BOX_SAMPLES = 16
FINE_BOX_SAFETY = 0.05
_BOX_CACHE = {}


def _tile_box_conservative(nside, ipix):
    key = (nside, ipix)
    box = _BOX_CACHE.get(key)
    if box is not None:
        return box
    hpx = mg.hpx
    npface = nside * nside
    face = ipix // npface
    ix, iy = hpx.nest2xy(ipix % npface)
    lons, lats = [], []
    n = DENSE_BOX_SAMPLES if nside <= DENSE_BOX_MAX_NSIDE else 2
    for k in range(n + 1):
        t = k / float(n)
        for fx, fy in ((ix + t, iy), (ix + 1, iy + t), (ix + 1 - t, iy + 1), (ix, iy + 1 - t)):
            lon, lat = hpx.face_xy_to_lonlat(face, fx, fy, nside)
            lons.append((lon + 180.0) % 360.0 - 180.0)      # the lines live in [-180, 180)
            lats.append(lat)
    lat_min, lat_max = min(lats), max(lats)
    lon_min, lon_max = min(lons), max(lons)
    if lon_max - lon_min > 180.0 or lat_max > 89.0 or lat_min < -89.0:
        # straddles the +-180 seam (or holds a pole): every longitude
        lon_min, lon_max = -180.0, 180.0
    side = 0.0 if nside <= DENSE_BOX_MAX_NSIDE else mg.pixel_side_deg(nside) * FINE_BOX_SAFETY
    box = (lon_min - side, lon_max + side, lat_min - side, lat_max + side)
    if len(_BOX_CACHE) > 2000000:
        _BOX_CACHE.clear()
    _BOX_CACHE[key] = box
    return box


def _line_box(nside, ipix, margin_m, radius_m):
    """The tile's conservative lon/lat box grown by margin_m on every side (longitude by 1/cos of the
    box's most polar latitude, as mountains._expanded_box)."""
    lon_min, lon_max, lat_min, lat_max = _tile_box_conservative(nside, ipix)
    m_deg = margin_m / mg.m_per_deg(radius_m)
    lat_ext = max(abs(lat_min), abs(lat_max))
    clat = max(math.cos(math.radians(min(lat_ext + m_deg, 89.5))), 0.05)
    return (lon_min - m_deg / clat, lon_max + m_deg / clat, lat_min - m_deg, lat_max + m_deg)


def line_reach_m(kind, fields):
    """Half-band a line record must cover around the line (metres)."""
    if kind == "canyon":
        w = float(fields["width_top"])
        return max(0.5 * w + min(CANYON_WANDER_SHARE * w, CANYON_WANDER_MAX_M), LINE_REACH_MIN_M)
    return max(float(fields["height"]) * CLIFF_BAND_HEIGHTS, LINE_REACH_MIN_M)


def line_eps_m(nside, radius_m, band_m):
    """Douglas-Peucker tolerance of a line piece at [nside] (metres): a quarter
    of the level's mesh spacing (32 vertices per tile side), but at most a
    quarter of the line's half-band — unless that is below a twentieth of the
    spacing (a feature that narrow is not resolved at that level anyway)."""
    spacing = mg.pixel_side_m(nside, radius_m) / 32.0
    return min(0.25 * spacing, max(0.25 * band_m, 0.05 * spacing))


def parse_floor_profile(value):
    """A canyon line's ``floor_profile`` field → [(floor_m, depth_m, width_top_m, width_bottom_m), …] (at least two
    rows, evenly spaced from the line's first vertex to its last), or None when the field is empty.

    Accepted: a JSON list of rows, or ``{"v": 1, "rows": [...]}``; a row is four numbers. Raises ValueError on a
    malformed field (a bad profile must not export silently as a canyon of constant depth)."""
    if value is None or (isinstance(value, str) and not value.strip()):
        return None
    obj = json.loads(value) if isinstance(value, str) else value
    rows = obj.get("rows") if isinstance(obj, dict) else obj
    if not isinstance(rows, (list, tuple)) or len(rows) < 2:
        raise ValueError("floor_profile: at least two rows expected")
    out = []
    for r in rows:
        if not isinstance(r, (list, tuple)) or len(r) != 4:
            raise ValueError("floor_profile: a row is [floor_m, depth_m, width_top_m, width_bottom_m]")
        z, d, wt, wb = (float(x) for x in r)
        if not all(math.isfinite(x) for x in (z, d, wt, wb)) or wt <= 0.0 or d < 0.0 or wb < 0.0:
            raise ValueError("floor_profile: bad row %r" % (r,))
        wt = min(wt, 65535.0)
        out.append((z, d, wt, min(wb, wt)))
    return out


def _pchip_slope(v, j):
    """The monotone cubic Hermite slope at point j of evenly spaced values (CanyonPackSetNative.PchipSlope)."""
    m = len(v)
    if m == 2:
        return v[1] - v[0]
    if j == 0 or j == m - 1:
        d0, d1 = (v[1] - v[0], v[2] - v[1]) if j == 0 else (v[m - 1] - v[m - 2], v[m - 2] - v[m - 3])
        sl = 0.5 * (3.0 * d0 - d1)
        if sl * d0 <= 0.0:
            return 0.0
        if d0 * d1 <= 0.0 and abs(sl) > abs(3.0 * d0):
            return 3.0 * d0
        return sl
    da, db = v[j] - v[j - 1], v[j + 1] - v[j]
    if da * db <= 0.0:
        return 0.0
    return 2.0 * da * db / (da + db)


def pchip_at(v, u):
    """Evenly spaced values v read at the fractional index u (held past both ends), as the game reads them."""
    m = len(v)
    if not u > 0.0:
        j, t = 0, 0.0
    elif u >= m - 1:
        j, t = m - 2, 1.0
    else:
        j = min(int(math.floor(u)), m - 2)
        t = u - j
    a, b = v[j], v[j + 1]
    ma, mb = _pchip_slope(v, j), _pchip_slope(v, j + 1)
    t2 = t * t
    t3 = t2 * t
    return (2.0 * t3 - 3.0 * t2 + 1.0) * a + (t3 - 2.0 * t2 + t) * ma + (3.0 * t2 - 2.0 * t3) * b + (t3 - t2) * mb


def resample_floor_profile(rows, n):
    """rows (parse_floor_profile) resampled evenly to n points by the game's interpolation (rows itself at its size)."""
    if n >= len(rows):
        return list(rows)
    cols = list(zip(*rows))
    out = []
    for k in range(n):
        u = k * (len(rows) - 1) / float(n - 1)
        out.append(tuple(pchip_at(c, u) for c in cols))
    return out


def floor_points_needed(a0, a1, margin_m, ds_m, n):
    """(first, last) point of a profile of n points ds_m apart a record of abscissa a0..a1 must hold."""
    lo = max(0, int(math.floor((a0 - margin_m) / ds_m)) - 1)
    hi = min(n - 1, int(math.ceil((a1 + margin_m) / ds_m)) + 1)
    return lo, hi


def _floor_level_profile(rows, length_m, margin_m, ranges, budget):
    """The line's profile for one level: rows resampled to the most points (at most its own) with which every piece
    of [ranges] [(a0, a1), …] fits [budget] points. Returns (rows, ds_m)."""
    n = len(rows)

    def worst(nn):
        ds = length_m / float(nn - 1)
        return max(floor_points_needed(a0, a1, margin_m, ds, nn)[1] - floor_points_needed(a0, a1, margin_m, ds, nn)[0] + 1
                   for a0, a1 in ranges)

    if not ranges or worst(n) <= budget:
        return list(rows), length_m / float(n - 1)
    lo, hi = 2, n
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if worst(mid) <= budget:
            lo = mid
        else:
            hi = mid - 1
    return resample_floor_profile(rows, lo), length_m / float(lo - 1)


def _floor_props(prof_rows, ds_m, a0, a1, margin_m, sids):
    """The floor_* props of one record (floor_points_needed's points)."""
    n = len(prof_rows)
    lo, hi = floor_points_needed(a0, a1, margin_m, ds_m, n)
    sel = prof_rows[lo:hi + 1]
    props = [(sids["floor_n"], dsmp.VTYPE_I32, n), (sids["floor_i0"], dsmp.VTYPE_I32, lo),
             (sids["floor_ds"], dsmp.VTYPE_F32, float(ds_m))]
    props += [(sids["floor_z"], dsmp.VTYPE_F32, float(r[0])) for r in sel]
    props += [(sids["floor_w"], dsmp.VTYPE_I32, pack_floor_w(r[2], r[3], r[1])) for r in sel]
    return props


def pack_floor_w(width_top_m, width_bottom_m, depth_m):
    """One profile point's widths and nominal depth in one i32 (4 m units): width_top bits 0-11 (to 16 380 m),
    width_bottom bits 12-21 (to 4 092 m), depth bits 22-30 (to 2 044 m)."""
    wt = min(max(int(round(width_top_m / 4.0)), 1), 4095)
    wb = min(max(int(round(width_bottom_m / 4.0)), 0), 1023)
    d = min(max(int(round(depth_m / 4.0)), 0), 511)
    return wt | (wb << 12) | (d << 22)


def unpack_floor_w(w):
    """pack_floor_w's (width_top_m, width_bottom_m, depth_m)."""
    return 4.0 * (w & 4095), 4.0 * ((w >> 12) & 1023), 4.0 * ((w >> 22) & 511)


def _vertex_key(p):
    return (int(round(p[0] * 1e7)), int(round(p[1] * 1e7)))


def _shared_vertices(prepared):
    """The vertices two or more canyon lines share (a tributary's end on its trunk), one of them at least with a floor
    profile (the lines without one export exactly as before): {vertex key}."""
    seen = {}
    floor = set()
    for line in prepared:
        for p in line["points"]:
            k = _vertex_key(p)
            seen.setdefault(k, set()).add(line["index"])
            if "floor" in line:
                floor.add(k)
    return {k for k, owners in seen.items() if len(owners) > 1 and k in floor}


def _dp_pinned(piece, eps_deg, pinned):
    """Douglas-Peucker with the [pinned] vertices kept (the piece cut at them, each part simplified alone)."""
    if not pinned or len(piece) <= 2:
        return mg.douglas_peucker(piece, eps_deg)
    cuts = [0] + [i for i in range(1, len(piece) - 1) if _vertex_key(piece[i]) in pinned] + [len(piece) - 1]
    if len(cuts) == 2:
        return mg.douglas_peucker(piece, eps_deg)
    out = []
    for a, b in zip(cuts[:-1], cuts[1:]):
        part = mg.douglas_peucker(piece[a:b + 1], eps_deg)
        out.extend(part if not out else part[1:])
    return out


def build_line_part(kind, lines, radius_m, export_nside, max_quadtree_nside, table,
                    verbose=True):
    """Build the CANYON or CLIFF part's levels and manifest ("clipped_v2").

    kind: "canyon" or "cliff".
    lines: [{"points": [(lon, lat), …], "props": {field: value, …}}, …]
    Returns (levels, manifest) for dsmp.write_part(path, dsmp.KIND_CANYON / KIND_CLIFF, …).
    """
    policy = mg.level_policy(export_nside, max_quadtree_nside)[kind]
    levels_ns = mg.levels_for(policy)
    slack = _slack_m(max_quadtree_nside, radius_m)
    mpd = mg.m_per_deg(radius_m)
    s_start = table.intern("along_start_m")
    s_end = table.intern("along_end_m")
    s_len = table.intern("line_length_m")

    prepared = []
    n_floor = 0
    for li, ln in enumerate(lines):
        pts = [(float(p[0]), float(p[1])) for p in ln.get("points", [])]
        if len(pts) < 2:
            continue
        prof = None
        if kind == "canyon":
            raw = dict(ln.get("props", {}))
            prof = parse_floor_profile(raw.pop(FLOOR_FIELD, None))
            fields = resolve_preset(raw, "profile", CANYON_PRESETS, "v")
        else:
            fields = resolve_preset(ln.get("props", {}), "shape", CLIFF_PRESETS, "eroded")
        band = line_reach_m(kind, fields)
        along = mg.with_cumulative(pts, mpd)
        item = {
            "points": pts,
            "along": along,
            "length_m": along[-1][2],
            "band_m": band,
            "reach_m": band + slack,
            "type_sid": table.intern(kind),
            "index": li,
            "props": props_of(fields, table),
        }
        if prof is not None and item["length_m"] > 0.0:
            item["floor"] = prof
            item["floor_margin_m"] = FLOOR_MARGIN_WIDTHS * max(r[2] for r in prof) + FLOOR_MARGIN_M
            n_floor += 1
        prepared.append(item)
    floor_sids = {k: table.intern(k) for k in ("floor_n", "floor_i0", "floor_ds", "floor_z", "floor_w")} \
        if n_floor else {}
    pinned = _shared_vertices(prepared) if kind == "canyon" else set()

    levels = []
    counts = {"features": len(prepared), "records_per_level": {}, "vertices_per_level": {}}
    digest = hashlib.sha1()
    for nside in levels_ns:
        per_tile = {}
        nverts = 0
        for line in prepared:
            eps_deg = line_eps_m(nside, radius_m, line["band_m"]) / mpd
            pieces = []
            for ipix in mg.tiles_for_polyline(nside, line["points"], line["reach_m"], radius_m):
                box = _line_box(nside, ipix, line["reach_m"], radius_m)
                for piece in mg.clip_polyline_to_bbox(line["along"], box):
                    piece = _dp_pinned(piece, eps_deg, pinned)
                    if len(piece) >= 2:
                        pieces.append((ipix, piece))
            prof_rows, prof_ds = None, None
            if "floor" in line:
                base = len(line["props"]) + 3 + 3
                prof_rows, prof_ds = _floor_level_profile(
                    line["floor"], line["length_m"], line["floor_margin_m"],
                    [(float(pc[0][2]), float(pc[-1][2])) for _, pc in pieces], (FLOOR_PROP_BUDGET - base) // 2)
            for ipix, piece in pieces:
                props = list(line["props"]) + [
                    (s_start, dsmp.VTYPE_F32, float(piece[0][2])),
                    (s_end, dsmp.VTYPE_F32, float(piece[-1][2])),
                    (s_len, dsmp.VTYPE_F32, float(line["length_m"])),
                ]
                if prof_rows is not None:
                    props += _floor_props(prof_rows, prof_ds, float(piece[0][2]), float(piece[-1][2]),
                                          line["floor_margin_m"], floor_sids)
                rec = dsmp.pack_populate(line["type_sid"], line["index"], dsmp.COVERAGE_PARTIAL,
                                         props, vertices=[(p[0], p[1]) for p in piece],
                                         min_vertices=2)
                per_tile.setdefault(ipix, []).append(rec)
                nverts += len(piece)
        tiles = _tiles(per_tile, digest)
        levels.append((nside, tiles))
        counts["records_per_level"][str(nside)] = sum(len(b) for b in per_tile.values())
        counts["vertices_per_level"][str(nside)] = nverts
        if verbose:
            print("    n%-5d %6d tiles %7d records %8d vertices"
                  % (nside, len(tiles), counts["records_per_level"][str(nside)], nverts))
    man = _manifest(kind, policy, levels_ns, export_nside, max_quadtree_nside,
                    radius_m, counts, digest)
    man["line_records"] = LINE_RECORDS
    if n_floor:
        man["floor_profile"] = FLOOR_LAYOUT
        counts["floor_profile_lines"] = n_floor
    return levels, man


def _tiles(per_tile, digest):
    tiles = []
    for ipix in sorted(per_tile):
        blocks = per_tile[ipix]
        payload = dsmp.part_tile(len(blocks), b"".join(blocks))
        digest.update(payload)
        tiles.append((ipix, payload))
    return tiles


def _manifest(kind, policy, levels_ns, export_nside, max_quadtree_nside, radius_m, counts,
              digest):
    return {
        "kind": kind,
        "max_nside": policy["max"],
        "min_nside": policy["min"],
        "levels": levels_ns,
        "export_nside": export_nside,
        "max_quadtree_nside": max_quadtree_nside,
        "radius": radius_m,
        "counts": counts,
        "priority_rule": "additive",
        "fingerprint": digest.hexdigest(),
    }
