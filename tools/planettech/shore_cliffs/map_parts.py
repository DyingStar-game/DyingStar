"""
map_parts.py — read-only decoder for the published map's parts (.dsmpart, DSMQ format)
======================================================================================

The layout is the one tools/planettech/qgis/export/planet/dsmp.py writes (see its docstring). This module only reads
what the shore cliffs need, without importing the QGIS-side exporters:

    decode(path, strings, level=None)  every record of one level (the finest by default): POPULATE kinds (cliffs,
                                       canyons, mountains, ridges, volcanoes, biomes…) and ROAD.
    Biomes(path, strings).at(lon, lat) the ground (biome record properties) at one point, as the game picks it.
"""

import json
import struct

KIND_ROAD = 5


def load_strings(path):
    """The parts' global string table (strings.json)."""
    with open(path, encoding="utf-8") as f:
        s = json.load(f)
    return s if isinstance(s, list) else list(s)


def _sid(strings, i):
    return strings[i] if 0 <= i < len(strings) else None


def header(data):
    """(kind, manifest, [(nside, count, absolute index offset)], blob_start) of a DSMQ part."""
    assert data[:4] == b"DSMQ"
    kind, level_count = struct.unpack_from("<II", data, 8)
    flags, index_start, blob_start, json_len = struct.unpack_from("<IIII", data, 16)
    manifest = json.loads(data[32:32 + json_len].decode())
    dir_start = (32 + json_len + 15) // 16 * 16
    levels = []
    for i in range(level_count):
        nside, count, off = struct.unpack_from("<IIQ", data, dir_start + i * 16)
        levels.append((nside, count, index_start + off))
    return kind, manifest, levels, blob_start


def _populate(data, p, rc, strings, out, ipix):
    for _ in range(rc):
        tsid, cov, npr, bidx, nv, rank = struct.unpack_from("<HBBiHH", data, p)
        p += 12
        props = {"_type": _sid(strings, tsid), "_rank": rank}
        for _k in range(npr):
            ks, vt, _pad = struct.unpack_from("<HBB", data, p)
            if vt == 0:
                v = struct.unpack_from("<f", data, p + 4)[0]
            elif vt == 1:
                v = _sid(strings, struct.unpack_from("<I", data, p + 4)[0])
            else:
                v = struct.unpack_from("<i", data, p + 4)[0]
            props[_sid(strings, ks)] = v
            p += 8
        if cov == 2:
            lon, lat = struct.unpack_from("<ii", data, p)
            pts = [(lon * 1e-7, lat * 1e-7)]
            p += 8
        elif cov == 1:
            raw = struct.unpack_from("<%di" % (2 * nv), data, p)
            pts = [(raw[2 * k] * 1e-7, raw[2 * k + 1] * 1e-7) for k in range(nv)]
            p += 8 * nv
        else:
            pts = []
        out.append({"idx": bidx, "props": props, "cov": cov, "points": pts, "ipix": ipix})
    return p


def _roads(data, p, rc, strings, out, ipix, layout):
    for _ in range(rc):
        rt, surf, name, lanes, width, total, fid, npt = struct.unpack_from("<HHHHffII", data, p)
        p += 24
        if layout >= 2:
            p += 4
        raw = struct.unpack_from("<" + "iif" * npt, data, p)
        p += 12 * npt
        pts = [(raw[3 * k] * 1e-7, raw[3 * k + 1] * 1e-7) for k in range(npt)]
        out.append({"idx": fid, "props": {"road_type": _sid(strings, rt), "width_m": width}, "cov": 1,
                    "points": pts, "ipix": ipix})
    return p


def decode(path, strings, level=None, ipix_filter=None):
    """Every record of one level of a part (the finest when level is None), optionally of some tiles only."""
    with open(path, "rb") as f:
        data = f.read()
    kind, manifest, levels, blob_start = header(data)
    if level is None:
        nside, count, base = levels[-1]
    else:
        nside, count, base = [lv for lv in levels if lv[0] == level][0]
    layout = int(manifest.get("record_layout", 1))
    out = []
    for j in range(count):
        ipix, off, size = struct.unpack_from("<IQI", data, base + j * 16)
        if ipix_filter is not None and ipix not in ipix_filter:
            continue
        p = blob_start + off
        rc = struct.unpack_from("<H", data, p)[0]
        p += 2
        if kind == KIND_ROAD:
            _roads(data, p, rc, strings, out, ipix, layout)
        else:
            _populate(data, p, rc, strings, out, ipix)
    return {"kind": kind, "nside": nside, "manifest": manifest, "records": out,
            "levels": [(n, c) for n, c, _ in levels]}


# ---------------------------------------------------------------- the ground (biome) at one point
class Biomes:
    """The ground at one point as ModifierPack.populate_zones_at picks it: the records of the finest tile holding the
    point plus the FULL records of its ancestor tiles, sorted by rank; the first that contains the point wins."""

    def __init__(self, path, strings):
        import numpy as np
        self.np = np
        with open(path, "rb") as f:
            self.data = f.read()
        self.kind, self.manifest, self.levels, self.blob = header(self.data)
        self.strings = strings
        dt = np.dtype([("ipix", "<u4"), ("off", "<u8"), ("size", "<u4")])
        self.idx = {}
        for nside, count, base in self.levels:
            self.idx[nside] = np.frombuffer(self.data, dtype=dt, count=count, offset=base)

    def _records(self, nside, ipix):
        a = self.idx[nside]
        k = self.np.searchsorted(a["ipix"], ipix)
        if k >= len(a) or a["ipix"][k] != ipix:
            return []
        p = self.blob + int(a["off"][k])
        rc = struct.unpack_from("<H", self.data, p)[0]
        out = []
        _populate(self.data, p + 2, rc, self.strings, out, ipix)
        return out

    def at(self, lon, lat):
        """The winning record's properties at (lon, lat), or None."""
        from elevation_tiles import lonlat_to_face_xy, spread_bits
        cands = []
        for nside, _c, _b in self.levels:
            f, fx, fy = lonlat_to_face_xy(lon, lat, nside)
            ix, iy = min(int(fx), nside - 1), min(int(fy), nside - 1)
            ip = f * nside * nside + int(spread_bits(ix)) + (int(spread_bits(iy)) << 1)
            for r in self._records(nside, ip):
                if r["cov"] == 0 or (r["cov"] == 1 and _inside(lon, lat, r["points"])):
                    cands.append(r)
        if not cands:
            return None
        cands.sort(key=lambda r: r["props"]["_rank"])
        return cands[0]["props"]


def _inside(x, y, poly):
    """Even-odd point-in-polygon test in plain lon / lat."""
    c = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi + 1e-300) + xi:
            c = not c
        j = i
    return c
