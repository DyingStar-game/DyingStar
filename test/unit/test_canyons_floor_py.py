"""
The canyon lines' absolute floor profile in the exporter (tools/planettech/qgis/export/planet/canyons.py, stage 5):
the field's parsing, the game's interpolation, the records' floor_* props (the points each piece needs, within the
255-prop budget at every level), two tiles' records reading the same profile, the junction vertex kept by the
simplification, and a line without a profile exported as before (no floor_* prop at all).

    python test/unit/test_canyons_floor_py.py
"""
import json
import math
import os
import struct
import sys
import unittest

_REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(_REPO, "tools", "planettech", "qgis"))

from export.planet import canyons                                  # noqa: E402
from export.planet import dsmp                                     # noqa: E402
from export.planet.dsmp_strings import StringTable                 # noqa: E402

R = 6356000.0
MPD = R * math.pi / 180.0


def _decode_records(payload, strings):
    """[(biome_index, {key: value or [values]}, [(lon_e7, lat_e7)])] of one part tile (canyons' POPULATE records)."""
    (count,) = struct.unpack_from("<H", payload, 0)
    p = 2
    out = []
    for _ in range(count):
        _t, _cov, nprop, index, nv, _rank = struct.unpack_from("<HBBiHH", payload, p)
        p += 12
        props = {}
        for _k in range(nprop):
            key, vtype, _pad = struct.unpack_from("<HBB", payload, p)
            if vtype == dsmp.VTYPE_F32:
                (v,) = struct.unpack_from("<f", payload, p + 4)
            else:
                (v,) = struct.unpack_from("<i" if vtype == dsmp.VTYPE_I32 else "<I", payload, p + 4)
            name = strings[key]
            if name in ("floor_z", "floor_w"):
                props.setdefault(name, []).append(v)
            else:
                props[name] = v
            p += 8
        verts = [struct.unpack_from("<ii", payload, p + 8 * i) for i in range(nv)]
        p += 8 * nv
        out.append((index, props, nprop, verts))
    return out


def _line(lon0, lat0, az_deg, length_m, step_m, bend_m=0.0):
    """A gently bending line from (lon0, lat0) along azimuth az: [(lon, lat)]."""
    pts = []
    n = int(round(length_m / step_m))
    a = math.radians(az_deg)
    for i in range(n + 1):
        t = i * step_m
        off = bend_m * math.sin(math.pi * t / length_m)
        e = math.sin(a) * t + math.cos(a) * off
        nn = math.cos(a) * t - math.sin(a) * off
        lat = lat0 + nn / MPD
        pts.append((lon0 + e / (MPD * math.cos(math.radians(lat))), lat))
    return pts


def _rows(n, z_head, slope_per_row, d=300.0, wt=1600.0, wb=190.0):
    return [[z_head - slope_per_row * i, d, wt, wb] for i in range(n)]


class FloorProfileParsing(unittest.TestCase):
    def test_list_and_dict_forms(self):
        rows = _rows(5, 3500.0, 2.0)
        self.assertEqual(len(canyons.parse_floor_profile(json.dumps(rows))), 5)
        got = canyons.parse_floor_profile(json.dumps({"v": 1, "rows": rows}))
        self.assertEqual(got[0], (3500.0, 300.0, 1600.0, 190.0))

    def test_empty_is_none_and_bad_raises(self):
        self.assertIsNone(canyons.parse_floor_profile(None))
        self.assertIsNone(canyons.parse_floor_profile("  "))
        for bad in ("[[1,2,3]]", "[[1,2,3,4]]", "[[1,2,-3,4],[1,2,3,4]]", "{\"rows\": 5}", "nope"):
            with self.assertRaises(ValueError):
                canyons.parse_floor_profile(bad)

    def test_width_bottom_is_capped_by_width_top(self):
        got = canyons.parse_floor_profile("[[1,2,100,300],[1,2,100,30]]")
        self.assertEqual(got[0][3], 100.0)


class GameInterpolation(unittest.TestCase):
    def test_linear_data_stays_linear(self):
        v = [10.0 - 0.5 * i for i in range(9)]
        for k in range(81):
            u = k / 10.0
            self.assertAlmostEqual(canyons.pchip_at(v, u), 10.0 - 0.5 * u, places=9)

    def test_monotone_data_never_overshoots(self):
        v = [0.0, 0.0, 1.0, 5.0, 5.2, 9.0, 9.0, 12.0]
        prev = -1.0
        for k in range(701):
            u = k / 100.0
            x = canyons.pchip_at(v, u)
            self.assertGreaterEqual(x, prev - 1e-12)
            self.assertGreaterEqual(x, 0.0)
            self.assertLessEqual(x, 12.0)
            prev = x

    def test_resampling_keeps_the_ends(self):
        rows = [tuple(r) for r in _rows(101, 3500.0, 1.5)]
        rs = canyons.resample_floor_profile(rows, 23)
        self.assertEqual(len(rs), 23)
        self.assertAlmostEqual(rs[0][0], rows[0][0], places=9)
        self.assertAlmostEqual(rs[-1][0], rows[-1][0], places=9)


class FloorRecords(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.table = StringTable()
        lon0, lat0 = 97.2, -9.7
        stem = _line(lon0, lat0, 80.0, 30000.0, 500.0, bend_m=1500.0)
        # A tributary ending on the stem's vertex 20 (10 km from its start), from 6 km away.
        j = stem[20]
        br = _line(j[0], j[1], 20.0, 6000.0, 500.0)[::-1]
        br[-1] = j
        rows = _rows(151, 3500.0, 0.48)                      # 200 m apart, the floor falling 2.4 m / km
        brows = _rows(25, rows[50][0] + 60.0, 2.5, d=200.0, wt=1200.0, wb=140.0)
        lines = [
            {"points": stem, "props": {"profile": "staircase", "depth": 300.0, "width_top": 1600.0,
                                       "width_bottom": 190.0, "name": "Stem",
                                       "floor_profile": json.dumps({"v": 1, "rows": rows})}},
            {"points": br, "props": {"profile": "staircase", "depth": 200.0, "width_top": 1200.0,
                                     "width_bottom": 140.0, "name": "Branch",
                                     "floor_profile": json.dumps(brows)}},
            {"points": _line(lon0 + 0.5, lat0 + 0.3, 10.0, 20000.0, 1000.0),
             "props": {"profile": "staircase", "depth": 250.0, "width_top": 1400.0, "width_bottom": 160.0,
                       "name": "Plain"}},
        ]
        cls.levels, cls.man = canyons.build_line_part("canyon", lines, R, 1024, 8192, cls.table, verbose=False)
        cls.strings = cls.table.as_list()
        cls.stem = stem
        cls.junction = (int(round(j[0] * 1e7)), int(round(j[1] * 1e7)))

    def _records(self):
        for nside, tiles in self.levels:
            for ipix, payload in tiles:
                for rec in _decode_records(payload, self.strings):
                    yield nside, ipix, rec

    def test_manifest_names_the_layout(self):
        self.assertEqual(self.man["floor_profile"], canyons.FLOOR_LAYOUT)
        self.assertEqual(self.man["counts"]["floor_profile_lines"], 2)

    def test_every_record_fits_and_holds_the_points_it_needs(self):
        n_prof = 0
        for nside, _ip, (index, props, nprop, _v) in self._records():
            self.assertLessEqual(nprop, 255)
            if index == 2:
                self.assertFalse(any(k.startswith("floor_") for k in props), "the plain line has no floor_* prop")
                continue
            n_prof += 1
            n, i0, ds = props["floor_n"], props["floor_i0"], props["floor_ds"]
            m = len(props["floor_z"])
            self.assertEqual(len(props["floor_w"]), m)
            wt, wb, d = canyons.unpack_floor_w(props["floor_w"][0])
            self.assertEqual((wt, wb), (1600.0, 192.0) if index == 0 else (1200.0, 140.0))
            self.assertEqual(d, 300.0 if index == 0 else 200.0)
            self.assertLessEqual(i0 + m, n)
            a0, a1 = props["along_start_m"], props["along_end_m"]
            margin = canyons.FLOOR_MARGIN_WIDTHS * (1600.0 if index == 0 else 1200.0) + canyons.FLOOR_MARGIN_M
            lo, hi = canyons.floor_points_needed(a0, a1, margin, ds, n)
            self.assertLessEqual(i0, lo)
            self.assertGreaterEqual(i0 + m - 1, hi)
            self.assertAlmostEqual(ds * (n - 1), props["line_length_m"], delta=0.05)
        self.assertGreater(n_prof, 10)

    def test_export_level_keeps_the_full_profile_coarse_ones_fewer_points(self):
        top = max(ns for ns, _ in self.levels)
        ns_of = {}
        for nside, _ip, (index, props, _n, _v) in self._records():
            if index == 0:
                ns_of.setdefault(nside, set()).add(props["floor_n"])
        self.assertEqual(ns_of[top], {151}, "the export level: the line's own 151 points")
        self.assertTrue(all(len(v) == 1 for v in ns_of.values()), "one profile per level: its tiles agree")
        self.assertLess(max(ns_of[min(ns_of)]), 151, "the coarsest level: resampled to fit its long pieces")

    def test_two_tiles_read_the_same_profile(self):
        by = {}
        for nside, ipix, (index, props, _n, _v) in self._records():
            if index != 0:
                continue
            by.setdefault(nside, []).append(props)
        checked = 0
        for nside, recs in by.items():
            for a in recs:
                for b in recs:
                    if a is b:
                        continue
                    lo = max(a["along_start_m"], b["along_start_m"])
                    hi = min(a["along_end_m"], b["along_end_m"])
                    if hi <= lo:
                        continue
                    for k in range(11):
                        s = lo + (hi - lo) * k / 10.0
                        za = canyons.pchip_at(a["floor_z"], s / a["floor_ds"] - a["floor_i0"])
                        zb = canyons.pchip_at(b["floor_z"], s / b["floor_ds"] - b["floor_i0"])
                        self.assertAlmostEqual(za, zb, places=6)
                        checked += 1
        self.assertGreater(checked, 50)

    def test_the_junction_vertex_survives_the_simplification(self):
        seen = 0
        for nside, _ip, (index, props, _n, verts) in self._records():
            if index != 1:
                continue
            if props["along_end_m"] >= props["line_length_m"] - 1.0:
                self.assertEqual(tuple(verts[-1]), self.junction, "the branch ends on the junction")
                seen += 1
        self.assertGreater(seen, 0)
        kept = 0
        for nside, _ip, (index, props, _n, verts) in self._records():
            if index == 0 and props["along_start_m"] < 10000.0 - 3000.0 and props["along_end_m"] > 10000.0 + 3000.0:
                self.assertIn(self.junction, [tuple(v) for v in verts], "n%d: the stem keeps the junction" % nside)
                kept += 1
        self.assertGreater(kept, 0)


if __name__ == "__main__":
    unittest.main()
