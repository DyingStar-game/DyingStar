"""
Shore cliffs → the SHORE_CLIFF part of the terrain-modifier pack (Dying Cliffs).
=================================================================================

The `shore_cliff` layer (layers/biomes/rocky_landform.py, table <planet>.shore_cliff) holds the lines along which
the corundum plateau ends in a wall over the dust sea, land on the LEFT of the drawing direction. The game builds
the WHOLE planet's shore cliffs once, before the chunk cache key (PlanetData.prepare_shores → ShoreCliffNative):
a line's coast, end fades and open ends are computed along the whole line, and the cube index over all lines is
built once. So, unlike the canyon / cliff lines (clipped_v2, a piece per tile at every level), a shore line is
stored WHOLE, once, at ONE level:

    level n1 only (min = max = 1), each line in the n1 tile holding its FIRST vertex.

n1 is inside the modifier pack's FLOOR (publish_tiles.MODIFIER_FLOOR_NSIDE_MAX = 16): the client receives it with
the floor, in one piece, when it opens the streamed pack (RemoteModifierPack.shared_for), before the cache key —
the same way the whole roads of the coarsest level reach PlanetData._whole_lines. No tile is ever pending.

Record layout "whole_line_v1": POPULATE, coverage PARTIAL (an open polyline, 2+ vertices, ≤ 65 535)
    biome_type  "shore_cliff"
    biome_index the line's id (the table's id: the game's line id)
    props, all VTYPE_I32:
        lip_mm, drop_mm, land_flat_mm, land_blend_mm, sea_flat_mm, sea_blend_mm, end_taper_mm
                    the metre fields × 1000, rounded: a field with up to 3 decimals comes back exactly
                    (n / 1000.0 is the double nearest the decimal), which an f32 would not (3393.7 m)
        seed        the noise seed of the wall and coast details
        open_start, open_end
                    1 when the line goes on in another line at that end (no fade there), else 0
    vertices    i32 lon / lat in 1e-7 degree, the line's own vertices, NOT simplified

Without the layer, or with an empty one, no part is written: the pack, its version and every chunk cache key stay
what they were.
"""

import hashlib

from . import dsmp
from . import modifier_geom as mg

KIND_NAME = "shore_cliff"
LEVEL = 1
LINE_RECORDS = "whole_line_v1"

#: The metre fields, in the game's order (ShoreCliffNative.AddLine), and the value the game takes for one left NULL.
METRE_FIELDS = (
    ("lip_m", 3345.0),
    ("drop_m", 200.0),
    ("land_flat_m", 160.0),
    ("land_blend_m", 360.0),
    ("sea_flat_m", 140.0),
    ("sea_blend_m", 420.0),
    ("end_taper_m", 300.0),
)
#: The record's prop keys, in this order (the game looks each one up by name).
PROP_KEYS = tuple(k[:-2] + "_mm" for k, _ in METRE_FIELDS) + ("seed", "open_start", "open_end")


def _mm(value):
    v = float(value) * 1000.0
    iv = int(v + 0.5) if v >= 0.0 else -int(-v + 0.5)
    if not -2147483648 <= iv <= 2147483647:
        raise dsmp.DsmpError("shore cliff length %r m out of range" % (value,))
    return iv


def _flag(value):
    if value is None:
        return 0
    if isinstance(value, str):
        return 1 if value.strip().lower() in ("1", "true", "t", "yes") else 0
    return 1 if value else 0


def build_part(lines, radius_m, table, verbose=True):
    """Build the SHORE_CLIFF part's levels and manifest.

    lines: [{"id": int, "points": [(lon, lat), …], "props": {field: value, …}}, …] — props are the table's
    columns (lip_m … end_taper_m, seed, open_start, open_end); a NULL / missing one takes the game's default.
    Returns (levels, manifest) for dsmp.write_part(path, dsmp.KIND_SHORE_CLIFF, …).
    Raises DsmpError on a duplicated or missing id, or a line of fewer than 2 vertices.
    """
    type_sid = table.intern(KIND_NAME)
    sids = [table.intern(k) for k in PROP_KEYS]
    per_tile = {}
    seen = set()
    nverts = 0
    for ln in sorted(lines, key=lambda l: int(l["id"])):
        lid = int(ln["id"])
        if lid in seen:
            raise dsmp.DsmpError("shore cliff id %d twice" % lid)
        seen.add(lid)
        pts = [(float(p[0]), float(p[1])) for p in ln.get("points", [])]
        if len(pts) < 2:
            raise dsmp.DsmpError("shore cliff %d has %d vertex(es)" % (lid, len(pts)))
        f = ln.get("props", {})
        vals = [_mm(default if f.get(name) is None else f.get(name)) for name, default in METRE_FIELDS]
        vals += [int(f.get("seed") or 0), _flag(f.get("open_start")), _flag(f.get("open_end"))]
        props = [(sid, dsmp.VTYPE_I32, v) for sid, v in zip(sids, vals)]
        rec = dsmp.pack_populate(type_sid, lid, dsmp.COVERAGE_PARTIAL, props, vertices=pts, min_vertices=2)
        per_tile.setdefault(mg.pix_of(LEVEL, pts[0][0], pts[0][1]), []).append(rec)
        nverts += len(pts)

    digest = hashlib.sha1()
    tiles = []
    for ipix in sorted(per_tile):
        blocks = per_tile[ipix]
        payload = dsmp.part_tile(len(blocks), b"".join(blocks))
        digest.update(payload)
        tiles.append((ipix, payload))
    counts = {"features": len(seen), "records_per_level": {str(LEVEL): len(seen)},
              "vertices_per_level": {str(LEVEL): nverts}}
    if verbose:
        print("    n%-5d %6d tiles %7d records %8d vertices" % (LEVEL, len(tiles), len(seen), nverts))
    manifest = {
        "kind": KIND_NAME,
        "max_nside": LEVEL,
        "min_nside": LEVEL,
        "levels": [LEVEL],
        "radius": radius_m,
        "counts": counts,
        "priority_rule": "additive",
        "line_records": LINE_RECORDS,
        "fingerprint": digest.hexdigest(),
    }
    return [(LEVEL, tiles)] if tiles else [], manifest


def decode_part_lines(container, table_strings):
    """The lines of a SHORE_CLIFF part read back (tests, tools): [{"id", "points", "props"}], props in metres."""
    out = []
    for nside, tiles in container["levels"]:
        for _ipix, payload in tiles:
            count, block = dsmp.split_part_tile(payload)
            out.extend(_decode_block(block, count, table_strings))
    return out


def _decode_block(block, count, strings):
    import struct
    p = 0
    out = []
    for _ in range(count):
        _t, cov, nprops, lid, nv, _rank = struct.unpack_from("<HBBiHH", block, p)
        p += 12
        props = {}
        for _k in range(nprops):
            key, vtype, _pad, raw = struct.unpack_from("<HBBi", block, p)
            p += 8
            props[strings[key]] = raw
        pts = []
        for _v in range(nv):
            x, y = struct.unpack_from("<ii", block, p)
            p += 8
            pts.append((x * dsmp.COORD_SCALE, y * dsmp.COORD_SCALE))
        fields = {name: props.get(name[:-2] + "_mm", _mm(d)) / 1000.0 for name, d in METRE_FIELDS}
        fields.update(seed=props.get("seed", 0), open_start=bool(props.get("open_start", 0)),
                      open_end=bool(props.get("open_end", 0)))
        out.append({"id": lid, "points": pts, "props": fields})
    return out
