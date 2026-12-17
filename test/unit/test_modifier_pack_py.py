#!/usr/bin/env python3
"""
Unit tests for the DSMP/DSMQ encoder, the modifier geometry, and the linker.

Pure stdlib + numpy (via healpix_utils); no QGIS, so this runs anywhere:

    python3 test/unit/test_modifier_pack_py.py

The GDScript side is covered by test/unit/test_modifier_pack.gd. The two meet in
test_canonical_tile_matches_gdscript below: both build the same tile and assert
the same SHA-256, so neither encoder can drift without the other noticing.
"""
import hashlib
import math
import json
import os
import shutil
import struct
import sys
import tempfile
import unittest

_REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(_REPO, "tools", "planettech", "qgis"))

from export.planet import dsmp                                    # noqa: E402
from export.planet import modifier_geom as mg                     # noqa: E402
from export.planet import roads as roads_mod                      # noqa: E402
from export.planet import biomes as biomes_mod                    # noqa: E402
from export.planet import mountains as mountains_mod              # noqa: E402
from export.planet import volcanoes as volcanoes_mod              # noqa: E402
from export.planet import regions as regions_mod                  # noqa: E402
from export.planet.dsmp_strings import StringTable                # noqa: E402
from export.planet import shore_cliffs as shore_mod               # noqa: E402
import link_modifiers                                             # noqa: E402

RADIUS = 6356000.0
MPD = mg.m_per_deg(RADIUS)

#: SHA-256 of the canonical tile payload. test/unit/test_modifier_pack.gd
#: asserts this exact constant from its own independent encoder, so the Python
#: writer and the GDScript reference writer cannot drift apart silently.
#: Changing the record layout means changing it here AND there, deliberately.
CANONICAL_TILE_SHA256 = \
    "40cbdc6f494f4d00f2f21ed46feca2329315ef7d4d3dd125e344618565635de7"


# ── The canonical tile, byte-identical on both sides ────────────────────

def canonical_tile():
    """One record of each kind, with fixed values. No nside/ipix dependence."""
    crater = dsmp.pack_crater(-39.4109184, 24.7707499, 1234.5, 98.75)
    linear = dsmp.pack_linear(
        type_sid=0, profile_sid=1, width_start_m=40.0, width_end_m=90.0,
        half_width_max_deg=0.0004, total_length_m=1500.0, feature_id=42,
        points=[(-1.0, 2.0, 400.0), (-0.99, 2.01, 700.0), (-0.98, 2.02, 1000.0)],
        depth_override=7.5)
    radial = dsmp.pack_radial(10.5, -20.25, 50.0, 12.5, 2, 3)
    populate = dsmp.pack_populate(
        biome_type_sid=7, biome_index=3, coverage="partial",
        props=[(8, dsmp.VTYPE_F32, 0.75), (9, dsmp.VTYPE_SID, 10)],
        vertices=[(5.0, 6.0), (5.1, 6.0), (5.1, 6.1), (5.0, 6.1)])
    road = dsmp.pack_road(
        road_type_sid=4, surface_sid=5, name_sid=6, lanes=2, width_m=6.0,
        total_length_m=2400.0, feature_id=1042,
        points=[(3.0, 4.0, 800.0), (3.005, 4.0, 1100.0)])
    return dsmp.build_tile({
        dsmp.KIND_CRATER: (1, crater),
        dsmp.KIND_LINEAR: (1, linear),
        dsmp.KIND_RADIAL: (1, radial),
        dsmp.KIND_POPULATE: (1, populate),
        dsmp.KIND_ROAD: (1, road),
    })


def _canonical_sha():
    return hashlib.sha256(canonical_tile()).hexdigest()


# ── Record encoding ─────────────────────────────────────────────────────

class TestRecordEncoding(unittest.TestCase):

    def test_e7_precision_is_about_one_centimetre(self):
        lon = -179.9999999
        err_deg = abs(dsmp.e7(lon) * dsmp.COORD_SCALE - lon)
        self.assertLess(err_deg * MPD, 0.02, "round-trip under 2 cm")

    def test_e7_rounds_half_away_from_zero(self):
        # Python's round() is banker's rounding and would return 0 here, which
        # would disagree with GDScript's round() and break byte-identity.
        self.assertEqual(dsmp.e7(0.00000005), 1)
        self.assertEqual(dsmp.e7(-0.00000005), -1)

    def test_e7_rejects_out_of_range(self):
        with self.assertRaises(dsmp.DsmpError):
            dsmp.e7(400.0)

    def test_crater_and_radial_are_fixed_size(self):
        self.assertEqual(len(dsmp.pack_crater(1, 2, 3, 4)), dsmp.CRATER_SIZE)
        self.assertEqual(len(dsmp.pack_radial(1, 2, 3, 4, 0, 0)), dsmp.RADIAL_SIZE)

    def test_linear_depth_override_flag(self):
        without = dsmp.pack_linear(0, 0, 1, 1, 0.1, 10, 0,
                                   [(0, 0, 0), (1, 1, 10)])
        with_ = dsmp.pack_linear(0, 0, 1, 1, 0.1, 10, 0,
                                 [(0, 0, 0), (1, 1, 10)], depth_override=3.0)
        self.assertEqual(len(with_) - len(without), 4, "one extra f32")
        self.assertEqual(without[4], 0, "flags bit0 clear")
        self.assertEqual(with_[4], 1, "flags bit0 set")

    def test_road_max_slope_tail(self):
        # Layout 2: 4-byte tail after point_count — flags bit0 + degrees.
        pts = [(1.0, 2.0, 0.0), (1.01, 2.0, 50.0)]
        plain = dsmp.pack_road(0, 1, 2, 2, 6.0, 50.0, 7, pts)
        graded = dsmp.pack_road(0, 1, 2, 2, 6.0, 50.0, 7, pts, max_slope_deg=6)
        self.assertEqual(len(plain), dsmp.ROAD_HEADER_SIZE[2] + 2 * dsmp.POINT_SIZE)
        self.assertEqual(struct.unpack_from("<BBH", plain, 24), (0, 0, 0))
        self.assertEqual(struct.unpack_from("<BBH", graded, 24),
                         (dsmp.ROAD_FLAG_MAX_SLOPE, 6, 0))
        # The points start right after the tail on both.
        self.assertEqual(plain[28:], graded[28:])
        with self.assertRaises(dsmp.DsmpError):
            dsmp.pack_road(0, 1, 2, 2, 6.0, 50.0, 7, pts, max_slope_deg=91)

    def test_road_lanes_unset_sentinel(self):
        r = dsmp.pack_road(0, 0, 0, None, 6.0, 10.0, 0, [(0, 0, 0), (1, 1, 10)])
        self.assertEqual(struct.unpack_from("<H", r, 6)[0], dsmp.SID_NONE)

    def test_populate_rejects_degenerate_partial(self):
        with self.assertRaises(dsmp.DsmpError):
            dsmp.pack_populate(0, 0, "partial", vertices=[(0, 0), (1, 1)])

    def test_populate_point_needs_lonlat(self):
        with self.assertRaises(dsmp.DsmpError):
            dsmp.pack_populate(0, 0, "point")

    def test_build_tile_orders_kinds_ascending(self):
        payload = canonical_tile()
        kind_count = struct.unpack_from("<H", payload, 2)[0]
        kinds = [struct.unpack_from("<BBHI", payload, 4 + i * 8)[0]
                 for i in range(kind_count)]
        self.assertEqual(kinds, sorted(kinds), "canonical kind order")
        self.assertEqual(kinds, [1, 2, 3, 4, 5])

    def test_build_tile_drops_empty_kinds(self):
        payload = dsmp.build_tile({
            dsmp.KIND_ROAD: (0, b""),
            dsmp.KIND_CRATER: (1, dsmp.pack_crater(0, 0, 1, 1)),
        })
        self.assertEqual(struct.unpack_from("<H", payload, 2)[0], 1)

    def test_split_pack_tile_round_trip(self):
        blocks = dsmp.split_pack_tile(canonical_tile())
        self.assertEqual(sorted(blocks), [1, 2, 3, 4, 5])
        self.assertEqual(blocks[dsmp.KIND_CRATER][0], 1)
        self.assertEqual(len(blocks[dsmp.KIND_CRATER][1]), dsmp.CRATER_SIZE)

    def test_canonical_tile_matches_gdscript(self):
        # If this fails, dsmp.py and test_modifier_pack.gd's reference writer
        # have drifted and the game will misread packs.
        self.assertEqual(_canonical_sha(), CANONICAL_TILE_SHA256)


# ── Container layout ────────────────────────────────────────────────────

class TestContainer(unittest.TestCase):

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="dsmp_test_")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def _levels(self):
        tile = canonical_tile()
        return [(1, [(0, tile), (7, tile)]),
                (2, [(3, tile)]),
                (4, [(0, tile), (11, tile), (40, tile)])]

    def test_pack_round_trip(self):
        p = os.path.join(self.dir, "terrainmodifier.pack")
        dsmp.write_pack(p, self._levels(), {"strings": ["a", "b"], "x": 1})
        c = dsmp.read_container(p)
        self.assertEqual(c["magic"], dsmp.MAGIC_PACK)
        self.assertEqual(c["manifest"]["x"], 1)
        self.assertEqual([n for n, _t in c["levels"]], [1, 2, 4])
        self.assertEqual([ip for ip, _p in c["levels"][2][1]], [0, 11, 40])
        self.assertEqual(c["levels"][0][1][0][1], canonical_tile())

    def test_part_round_trip_carries_kind(self):
        p = os.path.join(self.dir, "roads.dsmpart")
        payload = dsmp.part_tile(1, dsmp.pack_crater(0, 0, 1, 1))
        dsmp.write_part(p, dsmp.KIND_ROAD, [(8, [(5, payload)])], {"kind": "road"})
        c = dsmp.read_container(p)
        self.assertEqual(c["magic"], dsmp.MAGIC_PART)
        self.assertEqual(c["kind"], dsmp.KIND_ROAD)
        count, records = dsmp.split_part_tile(c["levels"][0][1][0][1])
        self.assertEqual(count, 1)
        self.assertEqual(len(records), dsmp.CRATER_SIZE)

    def test_regions_are_16_byte_aligned(self):
        p = os.path.join(self.dir, "a.pack")
        dsmp.write_pack(p, self._levels(), {"strings": []})
        with open(p, "rb") as fh:
            head = fh.read(32)
        index_start, blob_start = struct.unpack_from("<II", head, 16)
        self.assertEqual(index_start % dsmp.ALIGN, 0)
        self.assertEqual(blob_start % dsmp.ALIGN, 0)

    def test_index_must_be_ascending(self):
        tile = canonical_tile()
        with self.assertRaises(dsmp.DsmpError):
            dsmp.write_pack(os.path.join(self.dir, "b.pack"),
                            [(1, [(7, tile), (3, tile)])], {})

    def test_write_is_atomic(self):
        p = os.path.join(self.dir, "c.pack")
        dsmp.write_pack(p, self._levels(), {})
        self.assertFalse(os.path.exists(p + ".tmp"), "no .tmp left behind")

    def test_rejects_bad_magic(self):
        p = os.path.join(self.dir, "bad.pack")
        dsmp.write_pack(p, self._levels(), {})
        with open(p, "r+b") as fh:
            fh.write(b"XXXX")
        with self.assertRaises(dsmp.DsmpError):
            dsmp.read_container(p)


# ── Geometry ────────────────────────────────────────────────────────────

class TestGeometry(unittest.TestCase):

    def test_douglas_peucker_pins_endpoints(self):
        pts = [(0.0, 0.0, 0.0), (0.5, 0.0001, 50.0), (1.0, 0.0, 100.0)]
        out = mg.douglas_peucker(pts, 1.0)
        self.assertEqual(len(out), 2)
        self.assertEqual(out[0], pts[0])
        self.assertEqual(out[-1], pts[-1])

    def test_douglas_peucker_keeps_real_corners(self):
        pts = [(0.0, 0.0, 0.0), (0.5, 0.5, 50.0), (1.0, 0.0, 100.0)]
        self.assertEqual(len(mg.douglas_peucker(pts, 0.01)), 3)

    def test_douglas_peucker_carries_along_values(self):
        pts = [(0.0, 0.0, 400.0), (0.5, 0.0, 450.0), (1.0, 0.0, 500.0)]
        out = mg.douglas_peucker(pts, 1.0)
        self.assertAlmostEqual(out[0][2], 400.0)
        self.assertAlmostEqual(out[-1][2], 500.0, msg="parent distance preserved")

    def test_partition_is_exact_no_duplication(self):
        # THE invariant: the union of the per-tile pieces is the original road,
        # exactly once. Any duplication here is the two-roads bug coming back.
        pts = mg.with_cumulative(
            [(-39.7 + 0.02 * i, 24.6 + 0.01 * i) for i in range(150)], MPD)
        total = pts[-1][2]
        for nside in (64, 1024):
            parts = mg.partition_polyline(nside, pts)
            span = sum(pc[-1][2] - pc[0][2] for v in parts.values() for pc in v)
            self.assertAlmostEqual(
                span, total, delta=total * 1e-9,
                msg="n%d: piece spans must sum to the original" % nside)

    def test_partition_pieces_live_in_their_own_pixel(self):
        pts = mg.with_cumulative(
            [(-39.7 + 0.02 * i, 24.6 + 0.01 * i) for i in range(150)], MPD)
        nside = 64
        for ipix, pieces in mg.partition_polyline(nside, pts).items():
            for pc in pieces:
                for k in range(len(pc) - 1):
                    mlon = 0.5 * (pc[k][0] + pc[k + 1][0])
                    mlat = 0.5 * (pc[k][1] + pc[k + 1][1])
                    self.assertEqual(mg.pix_of(nside, mlon, mlat), ipix)

    def test_partition_neighbours_share_the_boundary_vertex(self):
        # A gap here would show up in game as a hole between two chunks' ribbons.
        pts = mg.with_cumulative(
            [(-39.7 + 0.05 * i, 24.6 + 0.02 * i) for i in range(80)], MPD)
        pieces = [pc for v in mg.partition_polyline(64, pts).values() for pc in v]
        pieces.sort(key=lambda pc: pc[0][2])
        for a, b in zip(pieces, pieces[1:]):
            self.assertEqual(a[-1], b[0],
                             "consecutive pieces must share an identical vertex")

    def test_partition_levels_children_hold_their_parent_s_stretch(self):
        # Partitioned level by level, a line clipping a tile corner between two
        # coarse samples went to the neighbour at n64 and to the corner tile's
        # children at n128 (test_road_no_double_render on the real pack).
        pts = mg.with_cumulative(
            [(-39.7 + 0.37 * i, 24.6 + 0.23 * i + 0.4 * math.sin(i)) for i in range(60)], MPD)
        nsides = [16, 32, 64, 128, 256]
        levels = mg.partition_polyline_levels(nsides, pts)
        total = pts[-1][2]
        for nside in nsides:
            span = sum(pc[-1][2] - pc[0][2] for v in levels[nside].values() for pc in v)
            self.assertAlmostEqual(span, total, delta=total * 1e-9, msg="n%d" % nside)
        for parent_nside in nsides[:-1]:
            child = levels[parent_nside * 2]
            for ipix, pieces in levels[parent_nside].items():
                parent_span = sum(pc[-1][2] - pc[0][2] for pc in pieces)
                child_span = sum(pc[-1][2] - pc[0][2]
                                 for c in range(4) for pc in child.get(ipix * 4 + c, []))
                self.assertAlmostEqual(child_span, parent_span, delta=1e-6,
                                       msg="n%d p%d" % (parent_nside, ipix))
            self.assertEqual({p >> 2 for p in child}, set(levels[parent_nside]),
                             "no child tile without its parent")

    def test_partition_levels_finest_is_the_plain_partition(self):
        pts = mg.with_cumulative(
            [(-39.7 + 0.02 * i, 24.6 + 0.01 * i) for i in range(150)], MPD)
        self.assertEqual(mg.partition_polyline_levels([64, 128], pts)[128],
                         mg.partition_polyline(128, pts))

    def test_partition_levels_pieces_still_live_in_their_own_pixel(self):
        # Every vertex but the cut ones (on the boundary) is inside the tile.
        # (A segment's midpoint is not checked: a pixel's edge is curved in
        # lon/lat, so a chord near it can stray out at any level.)
        pts = mg.with_cumulative(
            [(-39.7 + 0.05 * i, 24.6 + 0.03 * i) for i in range(120)], MPD)
        for nside, tiles in mg.partition_polyline_levels([32, 64, 128], pts).items():
            for ipix, pieces in tiles.items():
                for pc in pieces:
                    for p in pc[1:-1]:
                        self.assertEqual(mg.pix_of(nside, p[0], p[1]), ipix, "n%d" % nside)

    def test_partition_single_pixel_is_untouched(self):
        pts = mg.with_cumulative([(10.0, 20.0), (10.001, 20.001)], MPD)
        parts = mg.partition_polyline(64, pts)
        self.assertEqual(len(parts), 1)

    def test_clip_polyline_interpolates_along(self):
        pts = [(0.0, 0.0, 0.0), (10.0, 0.0, 1000.0)]
        pieces = mg.clip_polyline_to_bbox(pts, (2.0, 8.0, -1.0, 1.0))
        self.assertEqual(len(pieces), 1)
        self.assertAlmostEqual(pieces[0][0][2], 200.0, places=6)
        self.assertAlmostEqual(pieces[0][-1][2], 800.0, places=6)

    def test_clip_polyline_drops_disjoint(self):
        pts = [(0.0, 0.0, 0.0), (1.0, 0.0, 100.0)]
        self.assertEqual(mg.clip_polyline_to_bbox(pts, (5.0, 6.0, 5.0, 6.0)), [])

    def test_clip_polygon_to_bbox(self):
        ring = [(0.0, 0.0), (10.0, 0.0), (10.0, 10.0), (0.0, 10.0)]
        out = mg.clip_polygon_to_bbox(ring, (2.0, 8.0, 2.0, 8.0))
        self.assertGreaterEqual(len(out), 4)
        for lon, lat in out:
            self.assertGreaterEqual(lon, 2.0 - 1e-9)
            self.assertLessEqual(lon, 8.0 + 1e-9)

    def test_level_policy_roads_reach_the_quadtree(self):
        pol = mg.level_policy(export_nside=64, max_quadtree_nside=8192)
        self.assertEqual(pol["road"]["max"], 8192)
        self.assertEqual(pol["linear"]["max"], 8192)
        self.assertEqual(pol["crater"]["max"], 64)
        self.assertEqual(pol["populate"]["max"], 64)

    def test_decim_eps_is_clamped_by_feature_width(self):
        # A 6 m road must not be decimated at a quarter of the 25 m vertex
        # spacing; the influence term has to win.
        eps = mg.decim_eps_m(8192, RADIUS, influence_r_m=3.0)
        self.assertAlmostEqual(eps, 1.5, places=6)

    def test_tiles_for_point_grows_with_influence(self):
        # Assignment only has to be a SUPERSET of the tiles a feature can
        # affect — an extra tile costs 16 bytes, a missing one loses the
        # displacement. Pruning is by tile bounding box, and the bboxes of
        # adjacent HEALPix pixels overlap, so a 1 m crater keeps its own tile
        # plus at most a neighbour or two rather than exactly one.
        home = mg.pix_of(64, 10.0, 20.0)
        small = mg.tiles_for_point(64, 10.0, 20.0, 1.0, RADIUS)
        big = mg.tiles_for_point(64, 10.0, 20.0, 300000.0, RADIUS)
        self.assertIn(home, small, "the containing tile is always assigned")
        self.assertIn(home, big)
        self.assertLessEqual(len(small), 3, "a 1 m influence stays local")
        self.assertGreater(len(big), len(small), "a 300 km influence spreads")

    def test_tiles_for_point_covers_the_influence_disc(self):
        # The property that actually matters: no tile within the influence
        # radius may be missing.
        lon, lat, influence = 10.0, 20.0, 250000.0
        got = mg.tiles_for_point(64, lon, lat, influence, RADIUS)
        mpd = mg.m_per_deg(RADIUS)
        step = influence / mpd / 8.0
        for i in range(-8, 9):
            for j in range(-8, 9):
                plon = lon + i * step / math.cos(math.radians(lat))
                plat = lat + j * step
                if math.hypot(i, j) * (influence / 8.0) > influence:
                    continue
                self.assertIn(mg.pix_of(64, plon, plat), got,
                              "tile at offset (%d, %d) must be covered" % (i, j))


# ── String table ────────────────────────────────────────────────────────

class TestStringTable(unittest.TestCase):

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="dsmp_str_")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_intern_is_stable(self):
        t = StringTable()
        a = t.intern("road")
        self.assertEqual(t.intern("road"), a)
        self.assertNotEqual(t.intern("path"), a)

    def test_empty_and_none_are_sid_none(self):
        t = StringTable()
        self.assertEqual(t.intern(None), dsmp.SID_NONE)
        self.assertEqual(t.intern(""), dsmp.SID_NONE)

    def test_save_load_round_trip(self):
        t = StringTable()
        t.intern("a")
        t.intern("b")
        t.save(self.dir)
        t2 = StringTable.load(self.dir)
        self.assertEqual(t2.as_list(), ["a", "b"])
        self.assertEqual(t2.intern("a"), 0)

    def test_append_only_across_exports(self):
        # Export A, then export B: A's ids must not move, or every record A
        # already wrote to disk would decode to the wrong string.
        t = StringTable()
        t.intern("road")
        t.intern("asphalt")
        t.save(self.dir)
        before = StringTable.load(self.dir)

        t2 = StringTable.load(self.dir)
        t2.intern("crater")
        t2.assert_extends(before)
        t2.save(self.dir)

        after = StringTable.load(self.dir)
        self.assertEqual(after.intern("road"), 0)
        self.assertEqual(after.intern("asphalt"), 1)
        self.assertEqual(after.intern("crater"), 2)

    def test_assert_extends_catches_reordering(self):
        older = StringTable(["a", "b"])
        with self.assertRaises(ValueError):
            StringTable(["b", "a"]).assert_extends(older)
        with self.assertRaises(ValueError):
            StringTable(["a"]).assert_extends(older)


# ── Road part builder ───────────────────────────────────────────────────

class TestRoadPart(unittest.TestCase):

    def _fingerprint(self, roads):
        _levels, manifest = roads_mod.build_road_part(roads, 6_356_000.0, 1024, 13, StringTable(),
                                                      verbose=False)
        return manifest["fingerprint"]

    def test_fingerprint_follows_the_roads(self):
        """It re-keys the chunk cache (PlanetData.road_fingerprint): a moved road, another
        surface, must change it; the same roads must not."""
        road = {"centerline": [(10.0, 20.0), (10.05, 20.02), (10.1, 20.05)], "road_type": "road",
                "surface": "asphalt", "max_slope_degrees": 8}
        fp = self._fingerprint([road])
        self.assertEqual(len(fp), 40)
        self.assertEqual(fp, self._fingerprint([dict(road)]))
        moved = dict(road, centerline=[(10.0, 20.0), (10.05, 20.03), (10.1, 20.05)])
        self.assertNotEqual(fp, self._fingerprint([moved]))
        self.assertNotEqual(fp, self._fingerprint([dict(road, surface="gravel")]))
        self.assertNotEqual(fp, self._fingerprint([road, dict(road, centerline=[
            (11.0, 21.0), (11.1, 21.1)])]))

    def test_half_width_matches_gdscript_rules(self):
        self.assertEqual(roads_mod.half_width_m({"width": 6.0}), 3.0)
        self.assertEqual(roads_mod.half_width_m({"road_type": "road", "width": 8.0}), 4.0)
        self.assertEqual(roads_mod.half_width_m({}), 0.5, "defaults to trail")
        self.assertEqual(roads_mod.half_width_m({"width": 0}), 0.5)

    def test_highway_half_width_follows_lanes(self):
        # A highway is lanes × 3.5 m + a 0.5 m median; its `width` is ignored.
        self.assertEqual(roads_mod.half_width_m({"road_type": "highway"}), 7.25)
        self.assertEqual(roads_mod.half_width_m({"road_type": "highway", "width": 12.0}), 7.25)
        self.assertEqual(roads_mod.half_width_m({"road_type": "highway", "lanes": 2}), 3.75)
        self.assertEqual(roads_mod.half_width_m({"road_type": "highway", "lanes": 3}), 5.5)
        self.assertEqual(roads_mod.half_width_m({"road_type": "highway", "lanes": 0}), 7.25)
        self.assertEqual(roads_mod.lanes_of({"road_type": "highway"}), 4)
        self.assertEqual(roads_mod.lanes_of({"road_type": "highway", "lanes": "6"}), 6)
        self.assertEqual(roads_mod.lanes_of({"road_type": "road"}), 0)
        self.assertEqual(roads_mod.HALF_WIDTH_M["highway"], 7.25)

    def test_build_part_always_writes_highway_lanes(self):
        # The pack states the lane count a highway's width came from, even
        # when the designer left `lanes` empty; a road keeps "only when set".
        table = StringTable()
        cl = [(-39.7 + 0.01 * i, 24.6) for i in range(20)]
        roads = [
            {"centerline": cl, "road_type": "highway", "width": 12.0},
            {"centerline": cl, "road_type": "road", "width": 6.0},
        ]
        levels, _manifest = roads_mod.build_road_part(
            roads, RADIUS, export_nside=8, max_quadtree_nside=8,
            table=table, verbose=False)
        _n, tiles = levels[0]
        _count, blob = dsmp.split_part_tile(tiles[0][1])
        off = 0
        seen = {}
        while off < len(blob):
            rt = table.as_list()[struct.unpack_from("<H", blob, off)[0]]
            seen[rt] = (struct.unpack_from("<H", blob, off + 6)[0],
                        struct.unpack_from("<f", blob, off + 8)[0])
            npts = struct.unpack_from("<I", blob, off + 20)[0]
            off += dsmp.ROAD_HEADER_SIZE[2] + npts * dsmp.POINT_SIZE
        self.assertEqual(seen["highway"][0], 4)
        self.assertAlmostEqual(seen["highway"][1], 14.5, places=5)
        self.assertEqual(seen["road"][0], dsmp.SID_NONE)

    def test_railway_half_width_follows_tracks(self):
        # One track = a 2.44 m sleeper + 0.5 m shoulders; two tracks add a 1 m gap.
        self.assertAlmostEqual(roads_mod.railway_half_width_m(1), 1.72)
        self.assertAlmostEqual(roads_mod.railway_half_width_m(2), 3.44)
        self.assertAlmostEqual(roads_mod.railway_half_width_m("2"), 3.44)
        self.assertEqual(roads_mod.railway_half_width_m(None), 2.5)
        self.assertEqual(roads_mod.railway_half_width_m(0), 2.5)
        # A railway has no `width`: `tracks` decides.  A stray `width` (legacy
        # single-table planet) is ignored, and `lanes` — where the track count
        # lived on that table — still counts when `tracks` is absent.
        self.assertAlmostEqual(
            roads_mod.half_width_m({"road_type": "railway", "tracks": 2}), 3.44)
        self.assertAlmostEqual(
            roads_mod.half_width_m({"road_type": "railway", "width": 5.0, "lanes": 2}),
            3.44)
        self.assertAlmostEqual(
            roads_mod.half_width_m({"road_type": "railway", "tracks": 1, "lanes": 2}),
            1.72)
        self.assertEqual(
            roads_mod.half_width_m({"road_type": "railway", "width": 5.0}), 2.5)

    def test_build_part_partitions_across_levels(self):
        table = StringTable()
        road = {
            "centerline": [(-39.7 + 0.01 * i, 24.6 + 0.005 * i) for i in range(200)],
            "road_type": "road", "width": 6.0, "lanes": 2,
            "surface": "asphalt", "name": "essai",
        }
        levels, manifest = roads_mod.build_road_part(
            [road], RADIUS, export_nside=64, max_quadtree_nside=1024,
            table=table, verbose=False)
        self.assertEqual(manifest["max_nside"], 1024)
        self.assertEqual([n for n, _t in levels], [1, 2, 4, 8, 16, 32, 64, 128,
                                                   256, 512, 1024])
        # Finer levels split the same road into strictly more tiles.
        counts = {n: len(t) for n, t in levels}
        self.assertGreater(counts[1024], counts[64])
        self.assertGreaterEqual(counts[64], 1)

    def test_build_part_stores_railway_tracks_in_lanes_slot(self):
        # The record layout has one u16 for lanes; a railway's `tracks` goes
        # there (no format change) and its surface is the unset sentinel.
        table = StringTable()
        railway = {
            "centerline": [(-39.7 + 0.01 * i, 24.6) for i in range(20)],
            "road_type": "railway", "tracks": 2, "name": "ligne 1",
        }
        levels, _manifest = roads_mod.build_road_part(
            [railway], RADIUS, export_nside=8, max_quadtree_nside=8,
            table=table, verbose=False)
        _n, tiles = levels[0]
        _count, rec = dsmp.split_part_tile(tiles[0][1])   # first record starts at 0
        self.assertEqual(table.as_list()[struct.unpack_from("<H", rec, 0)[0]], "railway")
        self.assertEqual(struct.unpack_from("<H", rec, 2)[0], dsmp.SID_NONE)   # surface
        self.assertEqual(struct.unpack_from("<H", rec, 6)[0], 2)               # tracks
        self.assertAlmostEqual(struct.unpack_from("<f", rec, 8)[0], 6.88, places=5)

    def test_build_part_marks_graded_roads(self):
        table = StringTable()
        cl = [(-39.7 + 0.01 * i, 24.6) for i in range(20)]
        roads = [
            {"centerline": cl, "road_type": "road", "width": 6.0, "max_slope_degrees": 6},
            {"centerline": cl, "road_type": "highway", "width": 12.0},
            # A trail's max_slope_degrees is ignored: only highway / road grade.
            {"centerline": cl, "road_type": "trail", "max_slope_degrees": 3},
        ]
        levels, manifest = roads_mod.build_road_part(
            roads, RADIUS, export_nside=8, max_quadtree_nside=8,
            table=table, verbose=False)
        self.assertEqual(manifest["record_layout"], 2)
        self.assertEqual(manifest["profiled_roads"], 1)
        _n, tiles = levels[0]
        _count, blob = dsmp.split_part_tile(tiles[0][1])
        flags = []
        p = 0
        while p < len(blob):
            npts = struct.unpack_from("<I", blob, p + 20)[0]
            flags.append(struct.unpack_from("<BB", blob, p + 24))
            p += dsmp.ROAD_HEADER_SIZE[2] + npts * dsmp.POINT_SIZE
        self.assertEqual(flags, [(1, 6), (0, 0), (0, 0)])

    def test_build_part_skips_degenerate_roads(self):
        table = StringTable()
        levels, manifest = roads_mod.build_road_part(
            [{"centerline": [(0.0, 0.0)]}], RADIUS, 64, 64, table, verbose=False)
        self.assertEqual(manifest["counts"]["features"], 0)
        self.assertTrue(all(len(t) == 0 for _n, t in levels))


# ── Populate part (biome regions) ───────────────────────────────────────

def _records_of(payload):
    """[(coverage, biome_index, props {key: value}, vertex_count), …] of a part tile."""
    _count, blob = dsmp.split_part_tile(payload)
    out = []
    p = 0
    while p < len(blob):
        _sid, cov, nprops, bidx, nverts, _rsv = struct.unpack_from("<HBBiHH", blob, p)
        p += 12
        props = {}
        for _ in range(nprops):
            key, vtype, _pad = struct.unpack_from("<HBB", blob, p)
            raw = blob[p + 4:p + 8]
            props[key] = (vtype, struct.unpack("<f", raw)[0] if vtype == dsmp.VTYPE_F32
                          else struct.unpack("<I", raw)[0] if vtype == dsmp.VTYPE_SID
                          else struct.unpack("<i", raw)[0])
            p += 8
        if cov == dsmp.COVERAGE_POINT:
            p += 8
        elif cov == dsmp.COVERAGE_PARTIAL:
            p += 8 * nverts
        out.append((cov, bidx, props, nverts))
    return out


class TestPopulatePart(unittest.TestCase):
    SQUARE = [(-45.0, 20.0), (-30.0, 20.0), (-30.0, 32.0), (-45.0, 32.0)]

    def test_bbox_inside_ring(self):
        ring = [(0, 0), (10, 0), (10, 10), (0, 10)]
        self.assertTrue(mg.bbox_inside_ring((1, 2, 1, 2), ring))
        self.assertFalse(mg.bbox_inside_ring((-1, 2, 1, 2), ring), "a corner outside")
        # A notch of the ring cutting through a box whose 4 corners are inside.
        notch = [(0, 0), (10, 0), (10, 10), (5, 10), (5, 3), (4, 3), (4, 10), (0, 10)]
        self.assertFalse(mg.bbox_inside_ring((3.5, 5.5, 2, 4), notch))
        self.assertTrue(mg.bbox_inside_ring((1, 3, 1, 2), notch))

    def test_full_and_partial_records_with_rock_props(self):
        table = StringTable()
        zone = {"ring": self.SQUARE, "biome_type": "outcrop-plateau", "biome_index": 105,
                "props": {"rock_type": "corundum_blue", "clarity": "milky",
                          "name": "Grand plateau", "density": 0.5, "fid": 7}}
        levels, manifest = biomes_mod.build_populate_part(
            [zone], 3467000.0, export_nside=64, max_quadtree_nside=64,
            table=table, verbose=False)
        self.assertEqual(manifest["kind"], "populate")
        self.assertEqual(manifest["max_nside"], 64)
        self.assertEqual(manifest["priority_rule"], "first-match")
        self.assertEqual(len(manifest["fingerprint"]), 40)
        nside, tiles = levels[-1]
        self.assertEqual(nside, 64)
        covs = {dsmp.COVERAGE_FULL: 0, dsmp.COVERAGE_PARTIAL: 0}
        strings = table.as_list()
        for _ipix, payload in tiles:
            for cov, bidx, props, nverts in _records_of(payload):
                covs[cov] += 1
                self.assertEqual(bidx, 105)
                named = {strings[k]: v for k, v in props.items()}
                self.assertEqual(strings[named["rock_type"][1]], "corundum_blue")
                self.assertEqual(strings[named["clarity"][1]], "milky")
                self.assertAlmostEqual(named["density"][1], 0.5, places=6)
                self.assertNotIn("fid", named, "housekeeping fields are not props")
                if cov == dsmp.COVERAGE_PARTIAL:
                    self.assertGreaterEqual(nverts, 3)
                else:
                    self.assertEqual(nverts, 0)
        self.assertGreater(covs[dsmp.COVERAGE_FULL], 0, "interior tiles are full")
        self.assertGreater(covs[dsmp.COVERAGE_PARTIAL], 0, "edge tiles are clipped")

    def test_overlapping_zones_are_ordered_by_priority_then_area(self):
        table = StringTable()
        big = self.SQUARE
        small = [(-38.0, 25.0), (-36.0, 25.0), (-36.0, 27.0), (-38.0, 27.0)]
        # Drawn big first with the HIGHER priority… the small one must still
        # come second; then swap priorities and the small one comes first.
        def order(p_big, p_small):
            levels, _m = biomes_mod.build_populate_part(
                [{"ring": big, "biome_type": "outcrop-plateau", "biome_index": 105,
                  "priority": p_big, "props": {}},
                 {"ring": small, "biome_type": "regolith-sand", "biome_index": 101,
                  "priority": p_small, "props": {}}],
                3467000.0, 64, 64, table, verbose=False)
            nside, tiles = levels[-1]
            for ipix, _payload in tiles:
                recs = biomes_mod.flatten_tile(levels, nside, ipix)
                if len(recs) == 2:
                    return [struct.unpack_from("<i", r, 4)[0] for _rank, r in recs]
            self.fail("no tile holds both zones")
        self.assertEqual(order(200, 100), [105, 101], "higher priority first")
        self.assertEqual(order(100, 200), [101, 105])
        self.assertEqual(order(0, 0), [101, 105], "equal priority: smaller area first")

    def _first_match(self, levels, nside, lon, lat):
        """biome_index of the zone the runtime picks at (lon, lat), or None."""
        ipix = mg.pix_of(nside, lon, lat)
        for _rank, rec in biomes_mod.flatten_tile(levels, nside, ipix):
            _sid, cov, nprops, bidx, nverts, _r = struct.unpack_from("<HBBiHH", rec, 0)
            if cov == dsmp.COVERAGE_FULL:
                return bidx
            if cov == dsmp.COVERAGE_PARTIAL:
                base = 12 + 8 * nprops
                ring = [(struct.unpack_from("<i", rec, base + 8 * k)[0] * 1e-7,
                         struct.unpack_from("<i", rec, base + 8 * k + 4)[0] * 1e-7)
                        for k in range(nverts)]
                if mg.point_in_ring(lon, lat, ring):
                    return bidx
        return None

    def test_full_zones_are_inherited_not_repeated(self):
        """A FULL tile's descendants carry nothing for that zone."""
        levels, manifest = biomes_mod.build_populate_part(
            [{"ring": self.SQUARE, "biome_type": "x", "biome_index": 1, "props": {}}],
            3467000.0, 64, 64, StringTable(), verbose=False)
        self.assertTrue(manifest["full_inherit"])
        counts = manifest["counts"]
        self.assertGreater(sum(counts["inherited_per_level"].values()), 0)
        by_level = {ns: dict(tiles) for ns, tiles in levels}
        for ns, tiles in levels:
            for ipix, payload in tiles:
                for rec in biomes_mod.split_records(payload):
                    if rec[2] != dsmp.COVERAGE_FULL:
                        continue
                    child = ns * 2
                    while child in by_level:
                        sh = 2 * ((child // ns).bit_length() - 1)
                        for c in range(ipix << sh, (ipix + 1) << sh):
                            self.assertNotIn(c, by_level[child],
                                             "n%d/%d is under a FULL tile" % (child, c))
                        child *= 2

    def test_inheritance_answers_like_the_flat_export(self):
        """First match through ancestors == the pre-inheritance export's own tile."""
        zones = [
            {"ring": [(-60.0, 0.0), (0.0, 0.0), (0.0, 50.0), (-60.0, 50.0)],
             "biome_type": "plain", "biome_index": 1, "priority": 0, "props": {}},
            {"ring": [(-40.0, 10.0), (-20.0, 10.0), (-20.0, 30.0), (-40.0, 30.0)],
             "biome_type": "sand", "biome_index": 2, "priority": 200, "props": {}},
            {"ring": [(-35.0, 15.0), (-25.0, 15.0), (-25.0, 22.0), (-35.0, 22.0)],
             "biome_type": "plateau", "biome_index": 3, "priority": 100, "props": {}},
            {"ring": [(-10.0, 40.0), (20.0, 40.0), (5.0, 62.0), (-12.0, 55.0)],
             "biome_type": "ice", "biome_index": 4, "priority": 0, "props": {}},
        ]
        new, _m = biomes_mod.build_populate_part(
            zones, 3467000.0, 32, 32, StringTable(), verbose=False)
        flat, m_flat = biomes_mod.build_populate_part(
            zones, 3467000.0, 32, 32, StringTable(), verbose=False, full_inherit=False)
        self.assertFalse(m_flat["full_inherit"])
        flat_only = [(ns, tiles) for ns, tiles in flat]
        import random
        rnd = random.Random(7)
        for nside in (4, 8, 16, 32):
            only_this = [(ns, t) for ns, t in flat_only if ns == nside]
            for _ in range(1500):
                lon, lat = rnd.uniform(-70.0, 30.0), rnd.uniform(-5.0, 65.0)
                self.assertEqual(self._first_match(new, nside, lon, lat),
                                 self._first_match(only_this, nside, lon, lat),
                                 "(%.3f, %.3f) at n%d" % (lon, lat, nside))
        new_n32 = sum(len(t) for ns, t in new if ns == 32)
        flat_n32 = sum(len(t) for ns, t in flat if ns == 32)
        self.assertLess(new_n32, flat_n32, "the interior tiles are gone at the finest level")

    def test_rank_follows_the_overlap_order(self):
        zones = [{"ring": self.SQUARE, "biome_type": "a", "biome_index": 1, "priority": 0,
                  "props": {}},
                 {"ring": [(-38.0, 25.0), (-36.0, 25.0), (-36.0, 27.0), (-38.0, 27.0)],
                  "biome_type": "b", "biome_index": 2, "priority": 50, "props": {}}]
        levels, _m = biomes_mod.build_populate_part(zones, 3467000.0, 16, 16,
                                                    StringTable(), verbose=False)
        ranks = {}
        for _ns, tiles in levels:
            for _ipix, payload in tiles:
                for rec in biomes_mod.split_records(payload):
                    ranks.setdefault(struct.unpack_from("<i", rec, 4)[0], set()).add(
                        int.from_bytes(rec[10:12], "little"))
        self.assertEqual(ranks, {2: {0}, 1: {1}}, "higher priority ranks first")

    def test_deterministic_fingerprint(self):
        zone = {"ring": self.SQUARE, "biome_type": "x", "biome_index": 1, "props": {"a": 1}}
        _l1, m1 = biomes_mod.build_populate_part([zone], 3467000.0, 16, 16, StringTable(), verbose=False)
        _l2, m2 = biomes_mod.build_populate_part([zone], 3467000.0, 16, 16, StringTable(), verbose=False)
        self.assertEqual(m1["fingerprint"], m2["fingerprint"])
        zone2 = dict(zone, props={"a": 2})
        _l3, m3 = biomes_mod.build_populate_part([zone2], 3467000.0, 16, 16, StringTable(), verbose=False)
        self.assertNotEqual(m1["fingerprint"], m3["fingerprint"])


# ── Named regions (export_poi.py) ───────────────────────────────────────

class TestRegions(unittest.TestCase):
    """The `region` layer goes to <planet>_poi.json, not into the pack."""

    def test_outer_rings_drop_holes_and_the_closing_vertex(self):
        poly = {"type": "Polygon", "coordinates": [
            [[0, 0], [10, 0], [10, 10], [0, 10], [0, 0]],
            [[2, 2], [3, 2], [3, 3], [2, 2]]]}
        self.assertEqual(regions_mod.outer_rings(poly),
                         [[(0.0, 0.0), (10.0, 0.0), (10.0, 10.0), (0.0, 10.0)]])
        multi = {"type": "MultiPolygon", "coordinates": [
            [[[0, 0], [1, 0], [1, 1], [0, 0]]], [[[5, 5], [6, 5], [6, 6], [5, 5]]]]}
        self.assertEqual(len(regions_mod.outer_rings(multi)), 2)
        self.assertEqual(regions_mod.outer_rings({"type": "Point", "coordinates": [0, 0]}), [])

    def test_build_regions_sorts_smallest_first_and_drops_the_nameless(self):
        big = [(0.0, 0.0), (20.0, 0.0), (20.0, 20.0), (0.0, 20.0)]
        small = [(5.0, 5.0), (6.0, 5.0), (6.0, 6.0), (5.0, 6.0)]
        out = regions_mod.build_regions([
            {"name": "Big Planitia", "rings": [big]},
            {"name": "  ", "rings": [small]},
            {"name": "Small Planum", "rings": [small]},
            {"name": "Degenerate", "rings": [[(0.0, 0.0), (1.0, 1.0)]]},
        ])
        self.assertEqual([r["name"] for r in out], ["Small Planum", "Big Planitia"])
        self.assertEqual(out[1]["bbox"], [0.0, 0.0, 20.0, 20.0])
        self.assertNotIn("_area", out[0])

    def test_outlines_are_simplified(self):
        # A wiggly edge well under the tolerance collapses to the square's corners.
        ring = [(0.0, 0.0)] + [(x * 0.1, 0.001 * (x % 2)) for x in range(1, 100)] \
            + [(10.0, 0.0), (10.0, 10.0), (0.0, 10.0)]
        out = regions_mod.build_regions([{"name": "R", "rings": [ring]}])
        self.assertLessEqual(len(out[0]["rings"][0]), 5)


# ── Mountains ───────────────────────────────────────────────────────────

class TestMountainParts(unittest.TestCase):
    """mountain_range polygons and ridge lines → KIND_MOUNTAIN / KIND_RIDGE."""
    SQUARE = [(-45.0, 20.0), (-30.0, 20.0), (-30.0, 32.0), (-45.0, 32.0)]

    def _named(self, table, props):
        strings = table.as_list()
        return {strings[k]: v for k, v in props.items()}

    def test_presets_fill_null_fields_and_keep_overrides(self):
        f = mountains_mod.resolve_style({"style": "mesa", "amplitude_m": 777.0, "octaves": None},
                                        mountains_mod.PRESETS, "alpine")
        self.assertEqual(f["style"], "mesa")
        self.assertEqual(f["amplitude_m"], 777.0, "an explicit value wins")
        self.assertEqual(f["terrace_step_m"], mountains_mod.PRESETS["mesa"]["terrace_step_m"],
                         "NULL takes the preset")
        self.assertIsInstance(f["octaves"], int)
        self.assertEqual(f["octaves"], mountains_mod.PRESETS["mesa"]["octaves"])
        g = mountains_mod.resolve_style({}, mountains_mod.PRESETS, "alpine")
        self.assertEqual(g["style"], "alpine")
        for preset in mountains_mod.PRESETS.values():
            self.assertIn(preset["exponent"], (0.5, 1.0, 1.5, 2.0, 3.0),
                          "presets stay in MountainNoise.pow_fast's exact set")

    def test_mountain_part_expands_the_clip_box_by_the_feather(self):
        table = StringTable()
        zone = {"ring": self.SQUARE, "props": {"style": "rolling", "feather_m": 20000.0,
                                               "name": "Massif", "fid": 3}}
        levels, manifest = mountains_mod.build_mountain_part(
            [zone], 3467000.0, export_nside=64, max_quadtree_nside=64,
            table=table, verbose=False)
        self.assertEqual(manifest["kind"], "mountain")
        self.assertEqual(manifest["priority_rule"], "additive")
        self.assertEqual(manifest["counts"]["features"], 1)
        nside, tiles = levels[-1]
        self.assertEqual(nside, 64)
        covs = {dsmp.COVERAGE_FULL: 0, dsmp.COVERAGE_PARTIAL: 0}
        mpd = mg.m_per_deg(3467000.0)
        for ipix, payload in tiles:
            box = mg.tile_bbox(nside, ipix, 0.0)
            for cov, _bidx, props, nverts in _records_of(payload):
                covs[cov] += 1
                named = self._named(table, props)
                self.assertAlmostEqual(named["feather_m"][1], 20000.0, places=1)
                self.assertAlmostEqual(named["amplitude_m"][1],
                                       mountains_mod.PRESETS["rolling"]["amplitude_m"], places=1)
                self.assertNotIn("fid", named)
                if cov == dsmp.COVERAGE_FULL:
                    # Every point of the tile is ≥ feather inside the ring: the
                    # box grown by the feather still fits in it.
                    grown = mountains_mod._expanded_box(nside, ipix, 20000.0, 3467000.0)
                    self.assertTrue(mg.bbox_inside_ring(grown, self.SQUARE))
                else:
                    self.assertGreaterEqual(nverts, 3)
                    # A tile within the feather of the edge but fully inside the
                    # ring is PARTIAL, not full — the runtime needs the edge.
                    # (Sanity: such tiles exist with a 20 km feather on 60 km tiles.)
        self.assertGreater(covs[dsmp.COVERAGE_FULL], 0)
        self.assertGreater(covs[dsmp.COVERAGE_PARTIAL], 0)
        # A tile strictly inside the ring but closer than the feather to the
        # edge must be partial.
        inner_partial = 0
        for ipix, payload in tiles:
            box = mg.tile_bbox(nside, ipix, 0.0)
            if not mg.bbox_inside_ring(box, self.SQUARE):
                continue
            for cov, _b, _p, _n in _records_of(payload):
                if cov == dsmp.COVERAGE_PARTIAL:
                    inner_partial += 1
        self.assertGreater(inner_partial, 0, "inside-but-within-feather tiles carry the ring")

    def test_mountain_part_never_simplifies_the_ring(self):
        # A ring with a tiny notch that Douglas-Peucker would drop.
        ring = [(-45.0, 20.0), (-37.5, 20.0), (-37.5, 20.0005), (-37.49, 20.0005),
                (-37.49, 20.0), (-30.0, 20.0), (-30.0, 32.0), (-45.0, 32.0)]
        table = StringTable()
        levels, _m = mountains_mod.build_mountain_part(
            [{"ring": ring, "props": {"style": "rolling", "feather_m": 250.0}}],
            3467000.0, 64, 64, table, verbose=False)
        _n, tiles = levels[-1]
        notch_pix = mg.pix_of(64, -37.495, 20.0002)
        for ipix, payload in tiles:
            if ipix != notch_pix:
                continue
            recs = _records_of(payload)
            self.assertTrue(any(r[3] >= 7 for r in recs), "the notch vertices survive")
            return
        self.fail("notch tile not emitted")

    def test_a_dying_mountain_massif_names_its_centre_in_every_piece(self):
        table = StringTable()
        zone = {"ring": self.SQUARE, "props": {"style": "alpine", "feather_m": 250.0, "relief": "dying_mountain",
                                               "name": "Massif"}}
        levels, _m = mountains_mod.build_mountain_part(
            [zone], 3467000.0, export_nside=64, max_quadtree_nside=64, table=table, verbose=False)
        lon, lat = mountains_mod._ring_centre(self.SQUARE)
        _n, tiles = levels[-1]
        seen = 0
        for _ipix, payload in tiles:
            for _cov, _bidx, props, _nverts in _records_of(payload):
                named = self._named(table, props)
                self.assertAlmostEqual(named["dm_lon"][1], lon, places=4)
                self.assertAlmostEqual(named["dm_lat"][1], lat, places=4)
                self.assertGreaterEqual(named["feather_m"][1], mountains_mod.DM_FEATHER_MIN_M)
                seen += 1
        self.assertGreater(seen, 1, "the massif is cut into several pieces")

    def test_ring_centre_unwraps_the_antimeridian(self):
        lon, lat = mountains_mod._ring_centre([(179.0, 0.0), (-179.0, 0.0), (-179.0, 2.0), (179.0, 2.0)])
        self.assertAlmostEqual(abs(lon), 180.0, places=6)
        self.assertAlmostEqual(lat, 1.0, places=6)

    def test_ridge_part_carries_the_whole_line_in_every_tile(self):
        table = StringTable()
        pts = [(-40.0 + 0.05 * i, 25.0 + 0.01 * i) for i in range(30)]
        line = {"points": pts, "props": {"style": "escarpment", "width_m": 3000.0, "name": "Crête"}}
        levels, manifest = mountains_mod.build_ridge_part(
            [line], 3467000.0, 64, 64, table, verbose=False)
        self.assertEqual(manifest["kind"], "ridge")
        self.assertEqual(manifest["counts"]["features"], 1)
        nside, tiles = levels[-1]
        self.assertGreater(len(tiles), 1)
        for _ipix, payload in tiles:
            for cov, _bidx, props, nverts in _records_of(payload):
                self.assertEqual(cov, dsmp.COVERAGE_PARTIAL)
                self.assertEqual(nverts, 30, "never clipped")
                named = self._named(table, props)
                self.assertAlmostEqual(named["width_m"][1], 3000.0, places=1)
                self.assertAlmostEqual(named["asymmetry"][1],
                                       mountains_mod.RIDGE_PRESETS["escarpment"]["asymmetry"], places=5)
        # The reach: a tile two pixels away along the perpendicular is still in.
        reach_m = 3000.0 * (1.0 + 0.7) + mountains_mod.RIDGE_PRESETS["escarpment"]["warp_m"]
        mpd = mg.m_per_deg(3467000.0)
        lon, lat = pts[15]
        far = mg.pix_of(64, lon, lat + 0.9 * reach_m / mpd)
        self.assertIn(far, [ip for ip, _p in tiles])

    def test_two_point_ridge_is_accepted(self):
        table = StringTable()
        levels, _m = mountains_mod.build_ridge_part(
            [{"points": [(-40.0, 25.0), (-39.9, 25.05)], "props": {}}],
            3467000.0, 16, 16, table, verbose=False)
        _n, tiles = levels[-1]
        self.assertGreater(len(tiles), 0)

    def test_fingerprints_follow_the_features(self):
        z = {"ring": self.SQUARE, "props": {"style": "alpine"}}
        _l, m1 = mountains_mod.build_mountain_part([z], 3467000.0, 16, 16, StringTable(), verbose=False)
        _l, m2 = mountains_mod.build_mountain_part([z], 3467000.0, 16, 16, StringTable(), verbose=False)
        self.assertEqual(m1["fingerprint"], m2["fingerprint"])
        z2 = {"ring": self.SQUARE, "props": {"style": "alpine", "seed": 9}}
        _l, m3 = mountains_mod.build_mountain_part([z2], 3467000.0, 16, 16, StringTable(), verbose=False)
        self.assertNotEqual(m1["fingerprint"], m3["fingerprint"])

    def test_impurity_intensity_is_resolved_at_export_and_stable(self):
        # NULL → derived from the centroid + planet name, inside the auto range;
        # a re-export with an unmoved massif gives the same number, a typed
        # value is kept (clamped), and the record carries it as a float.
        auto = mountains_mod.auto_impurity(self.SQUARE, "tarsis_8")
        self.assertGreaterEqual(auto, mountains_mod.IMPURITY_AUTO_MIN)
        self.assertLessEqual(auto, mountains_mod.IMPURITY_AUTO_MAX)
        jittered = [(x + 0.001, y - 0.001) for x, y in self.SQUARE]
        self.assertEqual(mountains_mod.auto_impurity(jittered, "tarsis_8"), auto,
                         "a vertex nudged by 100 m does not reshuffle the massif")
        self.assertNotEqual(mountains_mod.auto_impurity(self.SQUARE, "tarsis_3"), auto)
        self.assertEqual(mountains_mod.resolve_impurity(None, self.SQUARE, "tarsis_8"), auto)
        self.assertEqual(mountains_mod.resolve_impurity("", self.SQUARE, "tarsis_8"), auto)
        self.assertEqual(mountains_mod.resolve_impurity(0, self.SQUARE, "tarsis_8"), 0.0)
        self.assertEqual(mountains_mod.resolve_impurity(9.0, self.SQUARE, "tarsis_8"),
                         mountains_mod.IMPURITY_MAX)
        table = StringTable()
        zone = {"ring": self.SQUARE, "props": {"style": "rolling"}}
        levels, _m = mountains_mod.build_mountain_part(
            [zone], 3467000.0, export_nside=16, max_quadtree_nside=16,
            table=table, verbose=False, planet_name="tarsis_8")
        seen = 0
        for _ipix, payload in levels[-1][1]:
            for _cov, _bidx, props, _nv in _records_of(payload):
                named = self._named(table, props)
                self.assertEqual(named["impurity_intensity"][0], dsmp.VTYPE_F32)
                self.assertAlmostEqual(named["impurity_intensity"][1], auto, places=5)
                seen += 1
        self.assertGreater(seen, 0)
        line = {"points": self.SQUARE[:2], "props": {"style": "sharp", "impurity_intensity": 1.7}}
        levels, _m = mountains_mod.build_ridge_part(
            [line], 3467000.0, export_nside=16, max_quadtree_nside=16,
            table=table, verbose=False, planet_name="tarsis_8")
        for _ipix, payload in levels[-1][1]:
            for _cov, _bidx, props, _nv in _records_of(payload):
                self.assertAlmostEqual(self._named(table, props)["impurity_intensity"][1], 1.7,
                                       places=5)

    def test_level_policy_stops_at_export_nside(self):
        pol = mg.level_policy(64, 8192)
        self.assertEqual(pol["mountain"]["max"], 64)
        self.assertEqual(pol["ridge"]["max"], 64)
        self.assertEqual(dsmp.KIND_NAMES[dsmp.KIND_MOUNTAIN], "mountain")
        self.assertEqual(dsmp.KIND_NAMES[dsmp.KIND_RIDGE], "ridge")


# ── Linker ──────────────────────────────────────────────────────────────

class TestLinker(unittest.TestCase):
    """The requirement in one class: exporting one kind must not touch another."""

    def setUp(self):
        self.export_dir = tempfile.mkdtemp(prefix="dsmp_link_")
        self.planet = "testplanet"
        self.chunks = link_modifiers.chunks_dir_for(self.planet, self.export_dir)
        self.parts = os.path.join(self.chunks, "parts")
        os.makedirs(self.parts, exist_ok=True)
        self.table = StringTable()

    def tearDown(self):
        shutil.rmtree(self.export_dir, ignore_errors=True)

    def _base_manifest(self, kind, max_nside=64):
        return {
            "kind": kind, "max_nside": max_nside, "min_nside": 1,
            "planet_name": self.planet, "radius": RADIUS,
            "export_nside": 64, "max_quadtree_nside": 64,
            "generated_by": "test",
        }

    def _write_roads(self, width=6.0):
        rec = dsmp.pack_road(
            self.table.intern("road"), self.table.intern("asphalt"),
            self.table.intern("route"), 2, width, 100.0, 1,
            [(1.0, 2.0, 0.0), (1.01, 2.0, 50.0)])
        levels = [(64, [(5, dsmp.part_tile(1, rec))])]
        dsmp.write_part(link_modifiers.part_path(self.planet, "road", self.export_dir),
                        dsmp.KIND_ROAD, levels, self._base_manifest("road"))
        self.table.save(self.parts)

    def _write_craters(self, radius_m=500.0):
        rec = dsmp.pack_crater(1.0, 2.0, radius_m, 40.0)
        levels = [(64, [(5, dsmp.part_tile(1, rec)), (9, dsmp.part_tile(1, rec))])]
        dsmp.write_part(link_modifiers.part_path(self.planet, "crater", self.export_dir),
                        dsmp.KIND_CRATER, levels, self._base_manifest("crater"))
        self.table.save(self.parts)

    def _read_pack(self):
        return dsmp.read_container(
            os.path.join(self.chunks, "terrainmodifier.pack"))

    def _blocks_at(self, pack, nside, ipix):
        for ns, tiles in pack["levels"]:
            if ns != nside:
                continue
            for ip, payload in tiles:
                if ip == ipix:
                    return dsmp.split_pack_tile(payload)
        return {}

    def test_link_merges_kinds_into_one_tile(self):
        self._write_roads()
        self._write_craters()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        blocks = self._blocks_at(self._read_pack(), 64, 5)
        self.assertIn(dsmp.KIND_ROAD, blocks)
        self.assertIn(dsmp.KIND_CRATER, blocks)
        # Tile 9 only has craters.
        self.assertEqual(sorted(self._blocks_at(self._read_pack(), 64, 9)),
                         [dsmp.KIND_CRATER])

    def test_relink_replaces_only_its_own_kind(self):
        # The core requirement: re-export roads, craters must come out
        # bit-identical.
        self._write_roads(width=6.0)
        self._write_craters()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        before = self._blocks_at(self._read_pack(), 64, 5)

        self._write_roads(width=12.0)
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        after = self._blocks_at(self._read_pack(), 64, 5)

        self.assertEqual(before[dsmp.KIND_CRATER], after[dsmp.KIND_CRATER],
                         "craters untouched by a roads re-export")
        self.assertNotEqual(before[dsmp.KIND_ROAD], after[dsmp.KIND_ROAD],
                            "roads did change")

    def _write_mountains(self):
        rec = dsmp.pack_populate(self.table.intern("mountain_range"), 0, dsmp.COVERAGE_FULL,
                                 [(self.table.intern("amplitude_m"), dsmp.VTYPE_F32, 500.0)])
        levels = [(64, [(5, dsmp.part_tile(1, rec))])]
        dsmp.write_part(link_modifiers.part_path(self.planet, "mountain", self.export_dir),
                        dsmp.KIND_MOUNTAIN, levels, self._base_manifest("mountain"))
        rec2 = dsmp.pack_populate(self.table.intern("ridge"), 0, dsmp.COVERAGE_PARTIAL,
                                  [(self.table.intern("height_m"), dsmp.VTYPE_F32, 300.0)],
                                  vertices=[(1.0, 2.0), (1.1, 2.1)], min_vertices=2)
        levels = [(64, [(5, dsmp.part_tile(1, rec2)), (9, dsmp.part_tile(1, rec2))])]
        dsmp.write_part(link_modifiers.part_path(self.planet, "ridge", self.export_dir),
                        dsmp.KIND_RIDGE, levels, self._base_manifest("ridge"))
        self.table.save(self.parts)

    def test_link_carries_mountain_and_ridge_kinds(self):
        self._write_roads()
        self._write_craters()
        self._write_mountains()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        pack = self._read_pack()
        blocks = self._blocks_at(pack, 64, 5)
        self.assertEqual(sorted(blocks), [dsmp.KIND_CRATER, dsmp.KIND_ROAD,
                                          dsmp.KIND_MOUNTAIN, dsmp.KIND_RIDGE])
        self.assertEqual(sorted(self._blocks_at(pack, 64, 9)), [dsmp.KIND_CRATER, dsmp.KIND_RIDGE])
        parts = pack["manifest"]["parts"]
        self.assertIn("mountain", parts)
        self.assertIn("ridge", parts)
        self.assertEqual(os.path.basename(parts["mountain"]["file"]), "mountains.dsmpart")
        self.assertEqual(os.path.basename(parts["ridge"]["file"]), "ridges.dsmpart")

    def test_link_carries_volcano_lava_and_fumarole_kinds(self):
        self._write_roads()
        v = dsmp.pack_populate(self.table.intern("volcano"), 0, dsmp.COVERAGE_POINT,
                               [(self.table.intern("height_m"), dsmp.VTYPE_F32, 900.0)],
                               lon=1.0, lat=2.0)
        dsmp.write_part(link_modifiers.part_path(self.planet, "volcano", self.export_dir),
                        dsmp.KIND_VOLCANO, [(64, [(5, dsmp.part_tile(1, v))])],
                        self._base_manifest("volcano"))
        lava = dsmp.pack_lava(self.table.intern("lava_river"), self.table.intern("active"),
                              dsmp.SID_NONE, 10.0, 20.0, 3.0, 500.0, (1 << 30),
                              [(1.0, 2.0, 0.0), (1.01, 2.0, 100.0)])
        m = self._base_manifest("lava")
        m["record_layout"] = dsmp.LAVA_RECORD_LAYOUT
        dsmp.write_part(link_modifiers.part_path(self.planet, "lava", self.export_dir),
                        dsmp.KIND_LAVA, [(64, [(5, dsmp.part_tile(1, lava))])], m)
        f = dsmp.pack_populate(self.table.intern("fumarole_field"), 0, dsmp.COVERAGE_FULL,
                               [(self.table.intern("density"), dsmp.VTYPE_F32, 20.0)])
        dsmp.write_part(link_modifiers.part_path(self.planet, "fumarole", self.export_dir),
                        dsmp.KIND_FUMAROLE, [(64, [(5, dsmp.part_tile(1, f))])],
                        self._base_manifest("fumarole"))
        self.table.save(self.parts)
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        pack = self._read_pack()
        self.assertEqual(sorted(self._blocks_at(pack, 64, 5)),
                         [dsmp.KIND_ROAD, dsmp.KIND_VOLCANO, dsmp.KIND_LAVA, dsmp.KIND_FUMAROLE])
        parts = pack["manifest"]["parts"]
        self.assertEqual(parts["volcano"]["file"], "volcanoes.dsmpart")
        self.assertEqual(parts["lava"]["file"], "lava_flows.dsmpart")
        self.assertEqual(parts["fumarole"]["file"], "fumaroles.dsmpart")
        self.assertEqual(parts["lava"]["record_layout"], dsmp.LAVA_RECORD_LAYOUT)

    def test_link_rejects_shallow_lava_level(self):
        lava = dsmp.pack_lava(0, 0, dsmp.SID_NONE, 10.0, 20.0, 3.0, 500.0, (1 << 30),
                              [(1.0, 2.0, 0.0), (1.01, 2.0, 100.0)])
        m = self._base_manifest("lava", max_nside=64)
        m["max_quadtree_nside"] = 8192
        dsmp.write_part(link_modifiers.part_path(self.planet, "lava", self.export_dir),
                        dsmp.KIND_LAVA, [(64, [(5, dsmp.part_tile(1, lava))])], m)
        self.table.save(self.parts)
        with self.assertRaises(dsmp.DsmpError) as ctx:
            link_modifiers.link(self.planet, self.export_dir, verbose=False)
        self.assertIn("lava flow twice", str(ctx.exception))

    def test_link_is_idempotent(self):
        self._write_roads()
        self._write_craters()
        p = link_modifiers.link(self.planet, self.export_dir, verbose=False)
        first = hashlib.sha256(open(p, "rb").read()).hexdigest()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        second = hashlib.sha256(open(p, "rb").read()).hexdigest()
        self.assertEqual(first, second, "unchanged parts → identical pack")

    def test_explode_round_trip(self):
        self._write_roads()
        self._write_craters()
        p = link_modifiers.link(self.planet, self.export_dir, verbose=False)
        before = hashlib.sha256(open(p, "rb").read()).hexdigest()

        for f in os.listdir(self.parts):
            os.remove(os.path.join(self.parts, f))
        link_modifiers.explode(self.planet, self.export_dir, verbose=False)
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        after = hashlib.sha256(open(p, "rb").read()).hexdigest()
        self.assertEqual(before, after, "link(explode(pack)) == pack")

    def test_explode_brings_back_an_empty_family(self):
        # tarsis_3 has a fumarole part with no fumarole in it: no tile names it, yet it is
        # in the manifest, and without it the relinked pack was no longer byte-identical —
        # which is what the parts kept on the server (publish_remote.pull) rely on.
        self._write_roads()
        m = self._base_manifest("fumarole")
        m["counts"] = {"features": 0, "records_per_level": {"1": 0, "64": 0}}
        dsmp.write_part(link_modifiers.part_path(self.planet, "fumarole", self.export_dir),
                        dsmp.KIND_FUMAROLE, [(1, []), (64, [])], m)
        p = link_modifiers.link(self.planet, self.export_dir, verbose=False)
        before = open(p, "rb").read()
        for f in os.listdir(self.parts):
            os.remove(os.path.join(self.parts, f))
        link_modifiers.explode(self.planet, self.export_dir, verbose=False)
        self.assertTrue(os.path.exists(os.path.join(self.parts, "fumaroles.dsmpart")))
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        self.assertEqual(open(p, "rb").read(), before)

    def test_link_rejects_shallow_road_level(self):
        # A road baked shallower than the quadtree would make deep chunks share
        # an ancestor tile — the doubling bug.
        rec = dsmp.pack_road(0, 0, 0, None, 6.0, 100.0, 1,
                             [(1.0, 2.0, 0.0), (1.01, 2.0, 50.0)])
        m = self._base_manifest("road", max_nside=64)
        m["max_quadtree_nside"] = 8192
        dsmp.write_part(link_modifiers.part_path(self.planet, "road", self.export_dir),
                        dsmp.KIND_ROAD, [(64, [(5, dsmp.part_tile(1, rec))])], m)
        self.table.save(self.parts)
        with self.assertRaises(dsmp.DsmpError) as ctx:
            link_modifiers.link(self.planet, self.export_dir, verbose=False)
        self.assertIn("render the road twice", str(ctx.exception))

    def test_link_rejects_disagreeing_parts(self):
        self._write_roads()
        m = self._base_manifest("crater")
        m["radius"] = 1234.0          # stale part from another planet geometry
        rec = dsmp.pack_crater(1.0, 2.0, 10.0, 1.0)
        dsmp.write_part(link_modifiers.part_path(self.planet, "crater", self.export_dir),
                        dsmp.KIND_CRATER, [(64, [(5, dsmp.part_tile(1, rec))])], m)
        with self.assertRaises(dsmp.DsmpError):
            link_modifiers.link(self.planet, self.export_dir, verbose=False)

    def test_link_without_parts_fails_clearly(self):
        with self.assertRaises(dsmp.DsmpError):
            link_modifiers.link(self.planet, self.export_dir, verbose=False)

    def test_manifest_records_part_provenance(self):
        self._write_roads()
        self._write_craters()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        m = self._read_pack()["manifest"]
        self.assertEqual(sorted(m["parts"]), ["crater", "road"])
        self.assertEqual(m["kind_max_nside"]["road"], 64)
        self.assertEqual(m["strings"], self.table.as_list())

def _lava_records_of(payload):
    """[(type_sid, state_sid, w0, w1, depth, total, fid, [(lon, lat, along)…]), …]."""
    _count, blob = dsmp.split_part_tile(payload)
    out = []
    p = 0
    while p < len(blob):
        tsid, ssid, _nsid, _rsv, w0, w1, depth, total, fid, n = \
            struct.unpack_from("<HHHHffffII", blob, p)
        p += dsmp.LAVA_HEADER_SIZE
        pts = []
        for _ in range(n):
            lon, lat, along = struct.unpack_from("<iif", blob, p)
            pts.append((lon * 1e-7, lat * 1e-7, along))
            p += 12
        out.append((tsid, ssid, w0, w1, depth, total, fid, pts))
    return out


class TestVolcanoParts(unittest.TestCase):
    """volcano points, lava_flow lines, fumarole fields / vents."""
    R = 3467000.0

    def _named(self, table, props):
        strings = table.as_list()
        return {strings[k]: v for k, v in props.items()}

    def test_presets_fill_nulls_keep_overrides_and_snap_the_exponent(self):
        f = volcanoes_mod.resolve_volcano({"type": "shield", "height_m": 800.0,
                                           "flank_exponent": "1.8", "has_lava_lake": 1})
        self.assertEqual(f["type"], "shield")
        self.assertEqual(f["height_m"], 800.0, "an explicit value wins")
        self.assertEqual(f["base_diameter_m"], volcanoes_mod.PRESETS["shield"]["base_diameter_m"])
        self.assertEqual(f["flank_exponent"], 2.0, "snapped to pow_fast's exact set")
        self.assertEqual(f["has_lava_lake"], 1)
        self.assertEqual(f["activity"], "dormant")
        g = volcanoes_mod.resolve_volcano({"type": "nonsense"})
        self.assertEqual(g["type"], volcanoes_mod.DEFAULT_TYPE)
        for preset in volcanoes_mod.PRESETS.values():
            self.assertIn(preset["flank_exponent"], volcanoes_mod.EXPONENTS)

    def test_volcano_part_tiles_the_point_within_its_reach(self):
        table = StringTable()
        pts = [{"lon": 10.0, "lat": 20.0, "props": {"type": "cinder_cone", "name": "Puy"}},
               {"lon": -40.0, "lat": 5.0, "props": {"type": "shield", "impurity_intensity": 0.0}}]
        levels, manifest, warnings = volcanoes_mod.build_volcano_part(
            pts, self.R, export_nside=64, max_quadtree_nside=8192, table=table,
            verbose=False, planet_name="p")
        self.assertEqual(manifest["kind"], "volcano")
        self.assertEqual(manifest["max_nside"], 64, "stops at export_nside")
        self.assertEqual(manifest["counts"]["features"], 2)
        self.assertEqual(warnings, [])
        nside, tiles = levels[-1]
        self.assertEqual(nside, 64)
        home = mg.pix_of(64, 10.0, 20.0)
        seen_home = False
        for ipix, payload in tiles:
            for cov, _bidx, props, _nv in _records_of(payload):
                self.assertEqual(cov, dsmp.COVERAGE_POINT)
                named = self._named(table, props)
                c = (named["cx"][1], named["cy"][1], named["cz"][1])
                self.assertAlmostEqual(math.sqrt(sum(x * x for x in c)), 1.0, places=6)
                if ipix == home and table.as_list()[named["type"][1]] == "cinder_cone":
                    seen_home = True
                    self.assertAlmostEqual(named["base_diameter_m"][1], 800.0, places=1)
                    self.assertGreaterEqual(named["impurity_intensity"][1], 0.6)
                if table.as_list()[named["type"][1]] == "shield":
                    self.assertEqual(named["impurity_intensity"][1], 0.0, "0 typed stays sterile")
        self.assertTrue(seen_home)
        # The shield's 40 km foot spans several n64 tiles (54 km pixels on this radius).
        shield_tiles = mg.tiles_for_point(64, -40.0, 5.0, 20000.0 * 1.25, self.R)
        self.assertGreaterEqual(len(shield_tiles), 1)

    def test_volcano_fingerprint_follows_the_features(self):
        def fp(h):
            t = StringTable()
            return volcanoes_mod.build_volcano_part(
                [{"lon": 1.0, "lat": 2.0, "props": {"height_m": h}}], self.R, 64, 8192, t,
                verbose=False)[1]["fingerprint"]
        self.assertEqual(fp(100.0), fp(100.0))
        self.assertNotEqual(fp(100.0), fp(200.0))

    def test_volcano_warnings(self):
        t = StringTable()
        pts = [{"lon": 0.0, "lat": 0.0, "props": {"type": "caldera", "crater_diameter_m": 19000.0}},
               {"lon": 0.05, "lat": 0.0, "props": {"type": "cinder_cone"}}]
        _l, _m, warnings = volcanoes_mod.build_volcano_part(pts, self.R, 64, 8192, t, verbose=False)
        self.assertTrue(any("crater" in w for w in warnings))
        self.assertTrue(any("overlap" in w for w in warnings))

    def test_noise_free_profile(self):
        f = volcanoes_mod.resolve_volcano({"type": "stratovolcano"})
        c = volcanoes_mod.unit_centre(0.0, 0.0)
        top = volcanoes_mod.volcano_height_offset(f, c, 0.0, 0.0, self.R)
        self.assertAlmostEqual(top, f["height_m"] - f["crater_depth_m"], places=6, msg="crater floor")
        far = volcanoes_mod.volcano_height_offset(f, c, 1.0, 0.0, self.R)
        self.assertEqual(far, 0.0)

    def test_lava_part_is_partitioned_deep_with_the_true_along(self):
        table = StringTable()
        flow = {"centerline": [(1.0, 2.0), (1.2, 2.05), (1.4, 2.1)],
                "props": {"state": "solid", "width_start_m": 12.0}}
        levels, manifest, warnings = volcanoes_mod.build_lava_part(
            [flow], self.R, export_nside=64, max_quadtree_nside=1024, table=table,
            verbose=False, height_at=lambda lon, lat: -100.0 * lon)
        self.assertEqual(manifest["kind"], "lava")
        self.assertEqual(manifest["max_nside"], 1024, "baked down to the quadtree")
        self.assertEqual(manifest["record_layout"], dsmp.LAVA_RECORD_LAYOUT)
        self.assertEqual(manifest["uphill"], [], "the ground falls along the flow")
        self.assertEqual(warnings, [])
        nside, tiles = levels[-1]
        self.assertEqual(nside, 1024)
        alongs = []
        for _ipix, payload in tiles:
            for tsid, ssid, w0, w1, depth, total, fid, pts in _lava_records_of(payload):
                self.assertEqual(table.as_list()[tsid], "lava_river")
                self.assertEqual(table.as_list()[ssid], "solid")
                self.assertEqual(w0, 12.0, "explicit width kept")
                self.assertEqual(w1, volcanoes_mod.LAVA_PRESETS["solid"]["width_end_m"])
                self.assertEqual(depth, volcanoes_mod.LAVA_PRESETS["solid"]["depth_m"])
                self.assertGreaterEqual(fid, volcanoes_mod.LAVA_FID_BASE)
                alongs += [p[2] for p in pts]
                self.assertGreater(total, 0.0)
        self.assertGreater(len(tiles), 1, "partitioned, not one tile")
        self.assertAlmostEqual(min(alongs), 0.0, places=3)
        self.assertGreater(max(alongs), 20000.0, "along-metres from the true start")

    def test_lava_uphill_is_reported(self):
        t = StringTable()
        flow = {"centerline": [(1.0, 2.0), (1.2, 2.0)], "props": {"name": "Wrong way"}}
        _l, manifest, warnings = volcanoes_mod.build_lava_part(
            [flow], self.R, 64, 256, t, verbose=False,
            height_at=lambda lon, lat: 1000.0 * lon)
        self.assertEqual(len(manifest["uphill"]), 1)
        self.assertAlmostEqual(manifest["uphill"][0]["rise_m"], 200.0, places=3)
        self.assertTrue(warnings and "ABOVE" in warnings[0])

    def test_lake_shore_radius_solves_the_crater_profile(self):
        f = volcanoes_mod.resolve_volcano({"type": "stratovolcano", "has_lava_lake": 1})
        r = volcanoes_mod.lake_shore_radius(f)
        c = volcanoes_mod.unit_centre(0.0, 0.0)
        mpd = mg.m_per_deg(self.R)
        level = f["height_m"] - f["crater_depth_m"] + f["lake_fill_m"]
        h = volcanoes_mod.volcano_height_offset(f, c, r / mpd, 0.0, self.R)
        self.assertAlmostEqual(h, level, places=3, msg="the wall meets the lake at the shore")
        # Golden value shared with test_volcano_relief.gd.
        self.assertAlmostEqual(r, 131.1180221884, places=6)
        self.assertIsNone(volcanoes_mod.lake_shore_radius(
            volcanoes_mod.resolve_volcano({"type": "stratovolcano"})), "no lake, no shore")

    def test_a_flow_starting_by_a_lake_starts_on_its_shore(self):
        mpd = mg.m_per_deg(self.R)
        f = volcanoes_mod.resolve_volcano({"type": "stratovolcano", "has_lava_lake": 1})
        r = volcanoes_mod.lake_shore_radius(f)
        lakes = [(volcanoes_mod.unit_centre(0.0, 0.0), f, "V")]

        def dist_m(p):
            return math.sqrt(sum((a - b) ** 2 for a, b in zip(
                volcanoes_mod.unit_centre(*p), volcanoes_mod.unit_centre(0.0, 0.0)))) * self.R
        # Inside the lake: the source is replaced.
        cl = [(30.0 / mpd, 0.0), (2000.0 / mpd, 0.0)]
        out, lake = volcanoes_mod.snap_to_lakes(cl, lakes, self.R)
        self.assertEqual(lake, "V")
        self.assertEqual(len(out), 2)
        self.assertAlmostEqual(dist_m(out[0]), r, places=2)
        self.assertGreater(out[0][0], 0.0, "on the ray toward the flow")
        # 150 m past the shore: the shore point is prepended.
        cl = [((r + 150.0) / mpd, 0.0), (2000.0 / mpd, 0.0)]
        out, _lake = volcanoes_mod.snap_to_lakes(cl, lakes, self.R)
        self.assertEqual(len(out), 3)
        self.assertAlmostEqual(dist_m(out[0]), r, places=2)
        # 250 m past the shore: untouched.
        cl = [((r + 250.0) / mpd, 0.0), (2000.0 / mpd, 0.0)]
        out, lake = volcanoes_mod.snap_to_lakes(cl, lakes, self.R)
        self.assertIsNone(lake)
        self.assertEqual(out, cl)
        # Through build_lava_part: the record starts on the shore.
        t = StringTable()
        levels, _m, _w = volcanoes_mod.build_lava_part(
            [{"centerline": [(30.0 / mpd, 0.0), (2000.0 / mpd, 0.0)], "props": {}}],
            self.R, 64, 64, t, verbose=False,
            volcanoes=[{"lon": 0.0, "lat": 0.0, "props": {"has_lava_lake": 1}}])
        starts = [pts[0] for _i, payload in levels[-1][1]
                  for *_x, pts in _lava_records_of(payload) if pts[0][2] == 0.0]
        self.assertEqual(len(starts), 1)
        # The flow tilts the rim toward it: the shore on its side is the tilted one.
        ft = dict(f)
        ft.update(volcanoes_mod.lake_breach(
            {"lon": 0.0, "lat": 0.0, "props": {"has_lava_lake": 1}},
            [{"centerline": [(30.0 / mpd, 0.0), (2000.0 / mpd, 0.0)]}], self.R))
        self.assertAlmostEqual(dist_m(starts[0][:2]), volcanoes_mod.lake_shore_radius(ft, 1.0),
                               delta=0.05)

    def test_a_flow_wandering_in_the_crater_never_runs_back_through_the_lake(self):
        mpd = mg.m_per_deg(self.R)
        volcano = {"lon": 0.0, "lat": 0.0, "props": {"type": "stratovolcano", "has_lava_lake": 1}}
        # Drawn like tarsis_3's: near the rim, back toward the summit, then out.
        cl = [(200.0 / mpd, 0.0), (50.0 / mpd, 0.0), (330.0 / mpd, 0.0), (3000.0 / mpd, 0.0)]
        f = volcanoes_mod.resolve_volcano(volcano["props"])
        f.update(volcanoes_mod.lake_breach(volcano, [{"centerline": cl}], self.R))
        out, lake = volcanoes_mod.snap_to_lakes(cl, [(volcanoes_mod.unit_centre(0.0, 0.0), f, "V")],
                                                self.R)
        self.assertEqual(lake, "V")
        self.assertEqual(len(out), 3, "the two in-lake points dropped, the shore prepended")
        self.assertEqual(out[1:], cl[2:])
        xs = [p[0] * mpd for p in out]
        self.assertEqual(xs, sorted(xs), "the flow only moves away from the summit")

    def test_a_flow_leaving_a_lake_tilts_the_rim_toward_it(self):
        mpd = mg.m_per_deg(self.R)
        volcano = {"lon": 0.0, "lat": 0.0, "props": {"type": "stratovolcano", "has_lava_lake": 1}}
        flow = {"centerline": [(30.0 / mpd, 0.0), (3000.0 / mpd, 0.0)], "props": {}}
        br = volcanoes_mod.lake_breach(volcano, [flow], self.R)
        f = volcanoes_mod.resolve_volcano(volcano["props"])
        self.assertAlmostEqual(br["tilt_m"], f["crater_depth_m"] - f["lake_fill_m"]
                               - volcanoes_mod.RIM_FREEBOARD_M, places=6)
        self.assertAlmostEqual(br["fz"], -1.0, places=6, msg="east at lon 0 = -z")
        f.update(br)
        lake = f["height_m"] - f["crater_depth_m"] + f["lake_fill_m"]
        self.assertAlmostEqual(volcanoes_mod.rim_height(f, 1.0), lake + volcanoes_mod.RIM_FREEBOARD_M,
                               places=6, msg="the flow's side: 2 m above the lake")
        self.assertEqual(volcanoes_mod.rim_height(f, -1.0), f["height_m"], "opposite: untouched")
        # The shore on the flow's side is near the lowered rim, far from the summit.
        self.assertGreater(volcanoes_mod.lake_shore_radius(f, 1.0), volcanoes_mod.lake_shore_radius(f))
        self.assertEqual(volcanoes_mod.lake_breach(volcano, [], self.R), {}, "no flow, level rim")
        far = {"centerline": [(5000.0 / mpd, 0.0), (6000.0 / mpd, 0.0)], "props": {}}
        self.assertEqual(volcanoes_mod.lake_breach(volcano, [far], self.R), {})
        # Written into the record.
        t = StringTable()
        levels, _m, _w = volcanoes_mod.build_volcano_part([volcano], self.R, 64, 64, t,
                                                          verbose=False, flows=[flow])
        props = self._named(t, _records_of(levels[-1][1][0][1])[0][2])
        self.assertIn("tilt_m", props)
        self.assertIn("fx", props)

    def test_fumarole_part_holds_fields_and_vents(self):
        table = StringTable()
        square = [(10.0, 10.0), (10.3, 10.0), (10.3, 10.3), (10.0, 10.3)]
        levels, manifest = volcanoes_mod.build_fumarole_part(
            [{"ring": square, "props": {"gas": "steam"}}],
            [{"lon": 20.0, "lat": 20.0, "props": {}}],
            self.R, export_nside=64, max_quadtree_nside=8192, table=table, verbose=False)
        self.assertEqual(manifest["kind"], "fumarole")
        self.assertEqual(manifest["counts"]["fields"], 1)
        self.assertEqual(manifest["counts"]["vents"], 1)
        kinds = set()
        for _ipix, payload in levels[-1][1]:
            for cov, _bidx, props, _nv in _records_of(payload):
                named = self._named(table, props)
                gas = table.as_list()[named["gas"][1]]
                kinds.add(cov)
                if cov == dsmp.COVERAGE_POINT:
                    self.assertEqual(gas, volcanoes_mod.DEFAULT_GAS)
                    self.assertNotIn("density", named, "a vent has no density")
                else:
                    self.assertEqual(gas, "steam")
                    self.assertAlmostEqual(named["density"][1],
                                           volcanoes_mod.GAS_PRESETS["steam"]["density"], places=3)
        self.assertIn(dsmp.COVERAGE_POINT, kinds)
        self.assertTrue(kinds & {dsmp.COVERAGE_FULL, dsmp.COVERAGE_PARTIAL})


class TestPublishGuard(TestLinker):
    """A pack that lost families of the team's is never published (link_modifiers._publish_guard).

    2026-11-25: the pull of the team's parts failed (wrong server settings), the roads export
    linked a roads-only tarsis_3 pack and handed it to the publication — which only failed on a
    typo of the server's python. Published, it would have wiped every mountain, region and
    volcano of the planet off the tile service."""

    def setUp(self):
        super().setUp()
        self._env = {k: os.environ.get(k) for k in ("DS_EXPORT_DIR", "DS_PUBLISH_SSH")}
        os.environ["DS_EXPORT_DIR"] = self.export_dir   # the guard only runs in the export dir
        os.environ["DS_PUBLISH_SSH"] = ""                # and nothing is ever sent

    def tearDown(self):
        for k, v in self._env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        super().tearDown()

    def _team(self):
        p = os.path.join(self.chunks, link_modifiers.TEAM_PARTS_FILE)
        with open(p) as fh:
            return set(json.load(fh))

    def _published_before(self):
        with open(os.path.join(self.chunks, ".published.json"), "w") as fh:
            json.dump({"terrainmodifier.pack": {"body": "testplanet.mod", "version": "x"}}, fh)

    def test_a_first_publication_records_the_families(self):
        self._write_roads()
        self._write_craters()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        self.assertEqual(self._team(), {"road", "crater"})

    def test_a_pack_missing_a_team_family_is_refused(self):
        self._write_roads()
        self._write_craters()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)
        os.remove(link_modifiers.part_path(self.planet, "crater", self.export_dir))
        with self.assertRaises(link_modifiers.PublishRefused) as ctx:
            link_modifiers.link(self.planet, self.export_dir, verbose=False)
        self.assertIn("crater", str(ctx.exception))

    def test_published_before_but_never_pulled_is_refused(self):
        self._published_before()
        self._write_roads()
        with self.assertRaises(link_modifiers.PublishRefused):
            link_modifiers.link(self.planet, self.export_dir, verbose=False)

    def test_explode_notes_the_team_s_families_then_an_export_on_top_passes(self):
        self._published_before()
        self._write_roads()
        self._write_craters()
        link_modifiers.link(self.planet, self.export_dir, verbose=False, publish=False)
        for name in os.listdir(self.parts):
            os.remove(os.path.join(self.parts, name))
        link_modifiers.explode(self.planet, self.export_dir, verbose=False)   # = the pull
        self.assertEqual(self._team(), {"road", "crater"})
        self._write_roads(width=8.0)                                         # the new export
        link_modifiers.link(self.planet, self.export_dir, verbose=False)

    def test_outside_the_export_dir_nothing_is_checked(self):
        elsewhere = tempfile.mkdtemp(prefix="elsewhere_")
        self.addCleanup(shutil.rmtree, elsewhere, True)
        os.environ["DS_EXPORT_DIR"] = elsewhere
        self._published_before()
        self._write_roads()
        link_modifiers.link(self.planet, self.export_dir, verbose=False)


# ── Canyon / cliff line parts (kinds 13 / 14, layout clipped_v2) ─────────

def _line_records_of(payload):
    """[(feature number, props {key: value}, [(lon, lat), …]), …] of a canyon / cliff tile."""
    _count, blob = dsmp.split_part_tile(payload)
    out = []
    p = 0
    while p < len(blob):
        _sid, cov, nprops, bidx, nverts, _rsv = struct.unpack_from("<HBBiHH", blob, p)
        p += 12
        props = {}
        for _ in range(nprops):
            key, vtype, _pad = struct.unpack_from("<HBB", blob, p)
            raw = blob[p + 4:p + 8]
            props[key] = (struct.unpack("<f", raw)[0] if vtype == dsmp.VTYPE_F32
                          else struct.unpack("<I", raw)[0] if vtype == dsmp.VTYPE_SID
                          else struct.unpack("<i", raw)[0])
            p += 8
        verts = []
        for _ in range(nverts):
            a, b = struct.unpack_from("<ii", blob, p)
            verts.append((a * dsmp.COORD_SCALE, b * dsmp.COORD_SCALE))
            p += 8
        out.append((bidx, props, verts))
    return out


def _dist_to_polyline_m(lon, lat, verts):
    best = float("inf")
    clat = math.cos(math.radians(lat))
    px, py = lon * clat * MPD, lat * MPD
    for (a0, a1), (b0, b1) in zip(verts[:-1], verts[1:]):
        ax, ay = a0 * clat * MPD, a1 * MPD
        bx, by = b0 * clat * MPD, b1 * MPD
        dx, dy = bx - ax, by - ay
        seg = dx * dx + dy * dy
        t = 0.0 if seg <= 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / seg))
        best = min(best, math.hypot(px - (ax + t * dx), py - (ay + t * dy)))
    return best


class TestCanyonLineParts(unittest.TestCase):
    """The canyon / cliff line records are clipped to the tile + reach, keep the
    abscissa along the whole line, lose no feature and stay continuous."""

    @staticmethod
    def _meander(lon0, lat0, lon1, lat1, n, amp_deg):
        out = []
        for i in range(n + 1):
            t = i / float(n)
            lon = lon0 + (lon1 - lon0) * t
            lat = lat0 + (lat1 - lat0) * t + amp_deg * math.sin(t * 9.0 * math.pi)
            out.append((lon, lat))
        return out

    def setUp(self):
        from export.planet import canyons as canyons_mod
        self.cm = canyons_mod
        self.lines = [
            # a long regional canyon, 2 km wide
            {"points": self._meander(10.0, 5.0, 28.0, 14.0, 400, 0.4),
             "props": {"depth": 600.0, "width_top": 2000.0, "width_bottom": 150.0, "profile": "staircase"}},
            # a 150 km wide trough
            {"points": self._meander(-40.0, -20.0, -30.0, -18.0, 120, 0.3),
             "props": {"depth": 2800.0, "width_top": 150000.0, "width_bottom": 100000.0, "profile": "u"}},
        ]
        self.cliffs = [{"points": self._meander(60.0, 30.0, 64.0, 33.0, 80, 0.1),
                        "props": {"height": 400.0, "shape": "fractured"}}]

    def _build(self, kind, lines, export_nside=64):
        table = StringTable()
        levels, man = self.cm.build_line_part(kind, lines, RADIUS, export_nside, export_nside,
                                              table, verbose=False)
        return levels, man, table.as_list()

    def test_high_latitude_line_through_curved_coarse_tiles(self):
        """A long line at 55-72 N crosses the curved edges of the n1..n16 tiles: the corner box of a
        tile misses their bulge, the conservative box must not (no tile under the line without a piece)."""
        lines = [{"points": self._meander(-150.0, 55.0, 150.0, 72.0, 900, 1.5),
                  "props": {"depth": 900.0, "width_top": 6000.0, "width_bottom": 600.0, "profile": "staircase"}},
                 {"points": self._meander(-100.0, -70.0, 80.0, -58.0, 700, 1.0),
                  "props": {"depth": 2000.0, "width_top": 60000.0, "width_bottom": 40000.0, "profile": "u"}}]
        self._check_cover("canyon", lines)

    def test_line_next_to_the_seam(self):
        """Cliffs at 178.2-179.4 W: the seam tile's corner box came out in 180..360 deg and missed them."""
        cliffs = [{"points": self._meander(-179.4, -0.6, -178.4, 0.4, 60, 0.05),
                   "props": {"height": 300.0, "shape": "eroded"}},
                  {"points": self._meander(-179.35, 66.8, -178.2, 67.4, 60, 0.05),
                   "props": {"height": 300.0, "shape": "eroded"}}]
        self._check_cover("cliff", cliffs)

    def test_reach_is_half_width_plus_capped_wander(self):
        self.assertAlmostEqual(self.cm.line_reach_m("canyon", {"width_top": 2000.0}), 2000.0)
        self.assertAlmostEqual(self.cm.line_reach_m("canyon", {"width_top": 150000.0}),
                               75000.0 + self.cm.CANYON_WANDER_MAX_M)
        self.assertAlmostEqual(self.cm.line_reach_m("cliff", {"height": 400.0}), 1200.0)

    def test_wide_trough_values_survive(self):
        levels, man, strings = self._build("canyon", self.lines)
        self.assertEqual(man["line_records"], "clipped_v2")
        k = {s: i for i, s in enumerate(strings)}
        seen = set()
        for _nside, tiles in levels:
            for _ipix, payload in tiles:
                for bidx, props, _verts in _line_records_of(payload):
                    if bidx == 1:
                        self.assertEqual(props[k["width_top"]], 150000.0)
                        self.assertEqual(props[k["width_bottom"]], 100000.0)
                        seen.add(bidx)
        self.assertEqual(seen, {1})

    def _check_cover(self, kind, lines):
        levels, man, strings = self._build(kind, lines)
        k = {s: i for i, s in enumerate(strings)}
        for nside, tiles in levels:
            by_tile = {ipix: _line_records_of(payload) for ipix, payload in tiles}
            for li, ln in enumerate(lines):
                along = mg.with_cumulative(ln["points"], MPD)
                L = along[-1][2]
                fields = self.cm.resolve_preset(ln["props"], "profile" if kind == "canyon" else "shape",
                                                self.cm.CANYON_PRESETS if kind == "canyon"
                                                else self.cm.CLIFF_PRESETS, "v" if kind == "canyon" else "eroded")
                eps = self.cm.line_eps_m(nside, RADIUS, self.cm.line_reach_m(kind, fields))
                # (1) no feature lost: the pieces' abscissae cover [0, L] without a gap
                spans = sorted((p[k["along_start_m"]], p[k["along_end_m"]])
                               for recs in by_tile.values() for b, p, _v in recs if b == li)
                self.assertTrue(spans, "feature %d missing at n%d" % (li, nside))
                self.assertAlmostEqual(spans[0][0], 0.0, delta=1.0)
                reach = 0.0
                for a, b in spans:
                    self.assertLessEqual(a, reach + 1.0, "gap in feature %d at n%d" % (li, nside))
                    reach = max(reach, b)
                self.assertAlmostEqual(reach, L, delta=max(1.0, 1e-6 * L))
                for recs in by_tile.values():
                    for b, p, _v in recs:
                        if b == li:
                            self.assertAlmostEqual(p[k["line_length_m"]], L, delta=max(1.0, 1e-6 * L))
                # (2) continuity: wherever the line passes, the tile under it holds a piece within eps
                for lon, lat in mg._densify(ln["points"], 0.25 * mg.pixel_side_deg(nside)):
                    ipix = mg.pix_of(nside, lon, lat)
                    recs = [v for b, _p, v in by_tile.get(ipix, []) if b == li]
                    self.assertTrue(recs, "n%d tile %d lost feature %d" % (nside, ipix, li))
                    d = min(_dist_to_polyline_m(lon, lat, v) for v in recs)
                    self.assertLessEqual(d, eps + 0.05, "n%d: piece %.1f m off the line" % (nside, d))
        return levels

    def test_canyons_cover_and_continuity(self):
        self._check_cover("canyon", self.lines)

    def test_cliffs_cover_and_continuity(self):
        self._check_cover("cliff", self.cliffs)

    def test_clipped_much_smaller_than_whole_lines(self):
        levels, _man, _strings = self._build("canyon", self.lines[:1])
        clipped = sum(len(payload) for _n, tiles in levels for _i, payload in tiles)
        whole_rec = len(dsmp.pack_populate(0, 0, dsmp.COVERAGE_PARTIAL, [(0, dsmp.VTYPE_F32, 0.0)] * 7,
                                           vertices=self.lines[0]["points"], min_vertices=2))
        whole = sum(whole_rec * len(tiles) for _n, tiles in levels)
        self.assertLess(clipped, 0.25 * whole, "clipped %d B vs whole-line %d B" % (clipped, whole))



#: The shore cliff lines of the canonical SHORE_CLIFF block: test/unit/test_shore_cliff.gd encodes the same lines with
#: its own writer and asserts the same SHA-256 (SHORE_BLOCK_SHA256), then reads it back in C# and GDScript.
SHORE_LINES = [
    {"id": 7, "points": [(10.0, 20.0), (10.001, 20.0005), (10.002, 20.0)],
     "props": {"lip_m": 3393.7, "drop_m": 193.7, "land_flat_m": 600.0, "land_blend_m": 3191.0, "sea_flat_m": 1150.0,
               "sea_blend_m": 600.0, "end_taper_m": 900.0, "seed": 529753, "open_start": 0, "open_end": 1}},
    {"id": 12, "points": [(-22.6361551, 29.92442765), (-22.6362, 29.9245)],
     "props": {"lip_m": 3450.0, "seed": 1216}},
]
SHORE_BLOCK_SHA256 = "15bdb0e1f9b04728bafc24c72b558d2f12d910ddac61b47ea53eb0b1dfb22ed3"


class TestShoreCliffPart(unittest.TestCase):
    """Dying Cliffs' lines (kind 15): whole lines at n1, exact metres, linked like any part."""

    def _build(self, lines=SHORE_LINES):
        table = StringTable()
        levels, man = shore_mod.build_part(lines, RADIUS, table, verbose=False)
        return levels, man, table

    def test_canonical_block(self):
        levels, _man, table = self._build()
        self.assertEqual(table.as_list()[:11], ["shore_cliff"] + list(shore_mod.PROP_KEYS))
        blocks = b"".join(dsmp.split_part_tile(payload)[1] for _n, tiles in levels for _i, payload in tiles)
        self.assertEqual(hashlib.sha256(blocks).hexdigest(), SHORE_BLOCK_SHA256)

    def test_one_whole_record_per_line_at_n1(self):
        levels, man, table = self._build()
        self.assertEqual([n for n, _t in levels], [1])
        self.assertEqual((man["min_nside"], man["max_nside"], man["levels"]), (1, 1, [1]))
        self.assertEqual(man["line_records"], "whole_line_v1")
        back = shore_mod.decode_part_lines({"levels": levels}, table.as_list())
        self.assertEqual(sorted(l["id"] for l in back), [7, 12])
        for ln in SHORE_LINES:
            got = next(l for l in back if l["id"] == ln["id"])
            self.assertEqual(len(got["points"]), len(ln["points"]))
            for (x, y), (gx, gy) in zip(ln["points"], got["points"]):
                self.assertAlmostEqual(x, gx, delta=0.51e-7)
                self.assertAlmostEqual(y, gy, delta=0.51e-7)
            tile = [i for _n, tiles in levels for i, payload in tiles
                    if any(r["id"] == ln["id"] for r in shore_mod.decode_part_lines({"levels": [(1, [(i, payload)])]},
                                                                                    table.as_list()))]
            self.assertEqual(tile, [mg.pix_of(1, ln["points"][0][0], ln["points"][0][1])])
        a = next(l for l in back if l["id"] == 7)["props"]
        self.assertEqual(a["lip_m"], 3393.7, "millimetres come back exactly (an f32 would not)")
        self.assertEqual(a["drop_m"], 193.7)
        self.assertEqual((a["seed"], a["open_start"], a["open_end"]), (529753, False, True))
        b = next(l for l in back if l["id"] == 12)["props"]
        self.assertEqual((b["lip_m"], b["drop_m"], b["end_taper_m"], b["seed"]), (3450.0, 200.0, 300.0, 1216),
                         "a NULL field takes the game's default")

    def test_refuses_a_repeated_id_or_a_point(self):
        with self.assertRaises(dsmp.DsmpError):
            self._build(SHORE_LINES + [dict(SHORE_LINES[0])])
        with self.assertRaises(dsmp.DsmpError):
            self._build([{"id": 1, "points": [(0.0, 0.0)], "props": {}}])

    def test_linked_with_its_fingerprint(self):
        tmp = tempfile.mkdtemp()
        try:
            parts = os.path.join(tmp, "tarsis_3_chunks", "parts")
            os.makedirs(parts)
            table = StringTable()
            levels, man = shore_mod.build_part(SHORE_LINES, RADIUS, table, verbose=False)
            dsmp.write_part(link_modifiers.part_path("tarsis_3", "shore_cliff", tmp), dsmp.KIND_SHORE_CLIFF, levels,
                            man)
            table.save(parts)
            path = link_modifiers.link("tarsis_3", tmp, verbose=False, publish=False)
            pack = dsmp.read_container(path)
            info = pack["manifest"]["parts"]["shore_cliff"]
            self.assertEqual(info["file"], "shore_cliffs.dsmpart")
            self.assertEqual(info["fingerprint"], man["fingerprint"])
            self.assertEqual(pack["manifest"]["kind_max_nside"]["shore_cliff"], 1)
        finally:
            shutil.rmtree(tmp)


if __name__ == "__main__":
    print("canonical tile SHA-256: %s" % CANONICAL_TILE_SHA256)
    unittest.main(verbosity=2)
