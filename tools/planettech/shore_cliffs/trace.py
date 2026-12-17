"""
trace.py — step 4: the base lines, the 3 300 m shore of every edge of the corundum plateau
==========================================================================================

1. The n256 shore points (shore_points.py) on the corundum plateau (``outcrop-plateau``, biomes.py) select the n1024
   tiles to read: each such point's tile and its 8 neighbours.
2. Per face, the selected tiles are grouped (8-connected) and read in windows of at most WIN tiles a side (one tile of
   overlap) over the coarse elevation (coarse_dem.py) as background; the 3 300 m contours are traced at ~198 m a sample
   and kept only where they lie in read tiles (4 samples away from unread ones, where the coarse background makes
   squares).
3. Along each contour, the nearest shore point (within 1.5 km) tells whether it is plateau and its rock; gaps of other
   ground shorter than BRIDGE_M are filled (the map's ground is not drawn to the metre).
4. The contour is cut where it comes within KEEP metres of a road, volcano, Dying Mountain massif or canyon of the
   published map's parts, or within a POI's radius + POI_MARGIN (the cliff and its land-side bands, 2.6 km at most,
   must not reach them). Pieces shorter than MIN_RUN_M are not cliffs.
5. Each piece is turned so that the land is on its LEFT (altitude 400 m left of its middle above that on the right).

The plateau's cracks are not in the tiles: the game already notches the lip where a crack crosses it (SetCracks).

Outputs: <work>/base_runs.json ({"version", "level_m", "runs": [{"lon", "lat", "length_m", "rock",
"land_left_check_m"}]}) and <work>/base_runs_stats.json.

    python tools/planettech/shore_cliffs/trace.py --work <dir> --tile-version <version> \\
        --parts <published map>/<planet>_chunks/parts
"""

import argparse
import collections
import json
import math
import os
import sys

import numpy as np
from scipy.ndimage import binary_erosion, find_objects, label
from scipy.spatial import cKDTree
from skimage import measure

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402
import map_parts  # noqa: E402
from common import MPD, R, lonlat_of, unit  # noqa: E402
from elevation_tiles import face_xy_to_lonlat, lonlat_to_face_xy_v, sample_v, spread_bits  # noqa: E402

LEVEL = common.SEA_TOP
NS = 1024
# Distance kept from the other features (m): the cliff and its bands (2.6 km land side at most) never touch them.
KEEP = {"road": 1500.0, "volcano": 4000.0, "massif": 2500.0, "canyon": 2000.0}
POI_MARGIN = 2500.0
MIN_RUN_M = 2500.0          # a shorter piece is not a cliff
BRIDGE_M = 600.0            # gap of other ground filled (the map's ground is not drawn to the metre)
WIN = 160                   # largest side of a window of n1024 tiles (beyond: split, with overlap)
PLATEAU_BIOME = "outcrop-plateau"


def ipix(f, x, y):
    return f * NS * NS + int(spread_bits(x)) + (int(spread_bits(y)) << 1)


def pts_of(parts_dir, strings, name, filt=None, densify=100.0):
    """Every vertex of a part's records (finest level), segments densified to ``densify`` metres, as (lon, lat)."""
    out = []
    for r in map_parts.decode(os.path.join(parts_dir, name + ".dsmpart"), strings)["records"]:
        if filt and not filt(r):
            continue
        q = np.array([(p[0], p[1]) for p in r["points"]], float)
        if len(q) == 0:
            continue
        out.append(q[:1])
        for p0, p1 in zip(q[:-1], q[1:]):
            dl = math.hypot((p1[0] - p0[0]) * math.cos(math.radians(p0[1])), p1[1] - p0[1]) * MPD
            k = max(1, int(dl // densify))
            t = np.linspace(0, 1, k + 1)[1:, None]
            out.append(p0 + (p1 - p0) * t)
    return np.concatenate(out) if out else np.zeros((0, 2))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    common.add_work_arg(ap)
    common.add_tile_args(ap)
    ap.add_argument("--parts", required=True,
                    help="the published map's parts folder (strings.json, roads/volcanoes/mountains/canyons.dsmpart)")
    ap.add_argument("--poi", help="the body's POI file (default: <repo>/assets/qgis/export/<planet>_poi.json)")
    ap.add_argument("--points", help="shore points (default: <work>/%s)" % common.POINTS_FILE)
    ap.add_argument("--biomes", help="their ground (default: <work>/%s)" % common.BIOMES_FILE)
    ap.add_argument("--dem", help="coarse elevation (default: <work>/dem_n64_<version>.npy)")
    ap.add_argument("--out", help="base lines (default: <work>/%s)" % common.BASE_FILE)
    ap.add_argument("--stats-out", help="statistics (default: <work>/%s)" % common.BASE_STATS_FILE)
    args = ap.parse_args(argv)
    say = common.Log()
    poi_path = args.poi or os.path.join(common.export_dir(), "%s_poi.json" % args.planet)

    # ------------------------------------------------------------ 1. the plateau's shore points (~794 m apart)
    a = np.load(args.points or os.path.join(args.work, common.POINTS_FILE))
    so = np.load(args.biomes or os.path.join(args.work, common.BIOMES_FILE))
    types = list(so["types"])
    rocks = list(so["rocks"])
    plateau = so["type"] == types.index(PLATEAU_BIOME)
    say("n256 points:", len(a), "on the plateau:", int(plateau.sum()),
        "plateau shore ~ %.0f km" % (a[plateau, 2].sum() * 794.0 / 1000))
    tree_all = cKDTree(unit(a[:, 0], a[:, 1]))
    is_plat = plateau
    rock_of = so["rock"]

    # ------------------------------------------------------------ 2. the n1024 tiles to read
    face, fx, fy = lonlat_to_face_xy_v(a[plateau, 0], a[plateau, 1], NS)
    need = set()
    for f, x, y in zip(face, np.floor(fx).astype(int), np.floor(fy).astype(int)):
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                if 0 <= x + dx < NS and 0 <= y + dy < NS:
                    need.add((int(f), x + dx, y + dy))
    say("n1024 tiles around the plateau's shores:", len(need))
    src = common.open_source(args)
    TR = src.tr
    src.prefetch([(NS, ipix(f, x, y)) for f, x, y in need])
    say("tiles read (cache or server)")
    dem64 = np.load(args.dem or os.path.join(args.work, common.DEM_FILE % src.version), mmap_mode="r")

    # ------------------------------------------------------------ 3. contours at 3 300 m, window by window
    contours = []   # (lon[], lat[])
    by_face = collections.defaultdict(list)
    for f, x, y in need:
        by_face[f].append((x, y))
    for f, tl in by_face.items():
        grid = np.zeros((NS, NS), bool)
        for x, y in tl:
            grid[y, x] = True
        lab, nlab = label(grid, structure=np.ones((3, 3)))
        sl = find_objects(lab)
        for k, s in enumerate(sl):
            y0, y1, x0, x1 = s[0].start, s[0].stop, s[1].start, s[1].stop
            # windows of WIN tiles at most, one tile of overlap
            for wy in range(y0, y1, WIN - 1):
                for wx in range(x0, x1, WIN - 1):
                    ya, yb, xa, xb = wy, min(wy + WIN, y1), wx, min(wx + WIN, x1)
                    sub = lab[ya:yb, xa:xb] == k + 1
                    if not sub.any():
                        continue
                    H, W = (yb - ya) * TR, (xb - xa) * TR
                    img = np.empty((H, W), np.float32)
                    # background: the coarse n64 elevation (3.2 km), upsampled; the read tiles over it
                    rows = (np.arange(H) + ya * TR) // 16
                    cols = (np.arange(W) + xa * TR) // 16
                    img[:] = dem64[f][np.clip(rows, 0, 2047)][:, np.clip(cols, 0, 2047)]
                    for j in range(yb - ya):
                        for i in range(xb - xa):
                            if sub[j, i]:
                                img[j * TR:(j + 1) * TR, i * TR:(i + 1) * TR] = src.tile(NS, ipix(f, xa + i, ya + j))
                    # no contour next to unread tiles (the coarse background makes squares there)
                    mask = binary_erosion(np.kron(sub, np.ones((TR, TR), bool)), iterations=4)
                    for c in measure.find_contours(img, LEVEL):
                        # only the pieces inside read tiles
                        r_, c_ = np.clip(c[:, 0].astype(int), 0, H - 1), np.clip(c[:, 1].astype(int), 0, W - 1)
                        ok = mask[r_, c_]
                        if ok.sum() < 3:
                            continue
                        # cut where the contour leaves the read tiles
                        idx = np.nonzero(ok)[0]
                        breaks = np.nonzero(np.diff(idx) > 1)[0]
                        for part in np.split(idx, breaks + 1):
                            if len(part) < 3:
                                continue
                            cc = c[part]
                            lon, lat = face_xy_to_lonlat(f, xa + (cc[:, 1] + 0.5) / TR, ya + (cc[:, 0] + 0.5) / TR, NS)
                            contours.append((np.asarray(lon, float), np.asarray(lat, float)))
        say("face", f, ":", len(tl), "tiles,", nlab, "groups, contours so far", len(contours))

    # ------------------------------------------------------------ 4. what to keep away from
    strings = map_parts.load_strings(os.path.join(args.parts, "strings.json"))
    conf = {"road": pts_of(args.parts, strings, "roads"), "volcano": pts_of(args.parts, strings, "volcanoes"),
            "massif": pts_of(args.parts, strings, "mountains",
                             lambda r: str(r["props"].get("name", "")).startswith("DM")),
            "canyon": pts_of(args.parts, strings, "canyons")}
    ctree = {k: cKDTree(unit(v[:, 0], v[:, 1])) for k, v in conf.items() if len(v)}
    with open(poi_path, encoding="utf-8") as fh:
        pois = json.load(fh)["pois"]
    pa = np.array([(q["lon"], q["lat"]) for q in pois])
    prad = np.array([float(q.get("radius") or 0.0) for q in pois])
    ptree = cKDTree(unit(pa[:, 0], pa[:, 1]))
    say("kept away from:", {k: len(v) for k, v in conf.items()}, "POI", len(pois))

    # ------------------------------------------------------------ 5. plateau runs, land on the left
    runs = []
    removed = collections.Counter()
    total_plateau_m = 0.0
    for lon, lat in contours:
        u = unit(lon, lat)
        seg = np.linalg.norm(np.diff(u, axis=0), axis=1) * R
        if seg.sum() < MIN_RUN_M:
            continue
        d, k = tree_all.query(u, distance_upper_bound=1500.0 / R)
        plat = np.zeros(len(u), bool)
        okk = np.isfinite(d)
        plat[okk] = is_plat[k[okk]]
        rk = np.full(len(u), -1)
        rk[okk] = rock_of[k[okk]]
        # fill the small gaps
        s = np.concatenate([[0], np.cumsum(seg)])
        lab, n = label(~plat)
        for g in range(1, n + 1):
            m = lab == g
            ii = np.nonzero(m)[0]
            if ii[0] > 0 and ii[-1] < len(u) - 1 and s[ii[-1]] - s[ii[0]] < BRIDGE_M:
                plat[m] = True
        # what is too near another feature
        bad = np.zeros(len(u), bool)
        why = np.full(len(u), "", object)
        for name, tr in ctree.items():
            dd, _ = tr.query(u, distance_upper_bound=KEEP[name] / R)
            m = np.isfinite(dd) & plat & ~bad
            bad |= m
            why[m] = name
        near = ptree.query_ball_point(u, (POI_MARGIN + prad.max()) / R)
        for i, cand in enumerate(near):
            if plat[i] and not bad[i]:
                for c in cand:
                    if np.linalg.norm(u[i] - ptree.data[c]) * R < prad[c] + POI_MARGIN:
                        bad[i] = True
                        why[i] = "poi"
                        break
        seg_mid = np.concatenate([seg, [0]])
        total_plateau_m += float(seg_mid[plat].sum())
        for name in ("road", "volcano", "massif", "canyon", "poi"):
            removed[name] += float(seg_mid[plat & (why == name)].sum())
        keep = plat & ~bad
        lab, n = label(keep)
        for g in range(1, n + 1):
            ii = np.nonzero(lab == g)[0]
            if s[ii[-1]] - s[ii[0]] < MIN_RUN_M:
                removed["short"] += float(s[ii[-1]] - s[ii[0]])
                continue
            lo_, la_ = lon[ii], lat[ii]
            uu = u[ii]
            # land on the left: the altitude 400 m left of the middle must be above the one on the right
            mid = len(ii) // 2
            t = uu[min(mid + 1, len(ii) - 1)] - uu[max(mid - 1, 0)]
            left = np.cross(uu[mid], t)
            left /= np.linalg.norm(left)
            pl = uu[mid] + left * 400.0 / R
            pl /= np.linalg.norm(pl)
            pr = uu[mid] - left * 400.0 / R
            pr /= np.linalg.norm(pr)
            hl = sample_v(src, *[np.array([v]) for v in lonlat_of(pl)], NS)[0]
            hr = sample_v(src, *[np.array([v]) for v in lonlat_of(pr)], NS)[0]
            if hl < hr:
                lo_, la_, ii = lo_[::-1], la_[::-1], ii[::-1]
            rr = collections.Counter(int(x) for x in rk[ii] if x >= 0).most_common(1)
            runs.append({"lon": lo_.tolist(), "lat": la_.tolist(), "length_m": float(s[ii].max() - s[ii].min()),
                         "rock": rocks[rr[0][0]] if rr else "", "land_left_check_m": [float(hl), float(hr)]})
    say("base runs:", len(runs), "length %.0f km" % (sum(r["length_m"] for r in runs) / 1000))
    stats = {"plateau_shore_n1024_km": total_plateau_m / 1000, "removed_km": {k: v / 1000 for k, v in removed.items()},
             "runs": len(runs), "length_km": sum(r["length_m"] for r in runs) / 1000,
             "by_rock_km": {k: sum(r["length_m"] for r in runs if r["rock"] == k) / 1000
                            for k in sorted({r["rock"] for r in runs})}}
    out = args.out or os.path.join(args.work, common.BASE_FILE)
    stats_out = args.stats_out or os.path.join(args.work, common.BASE_STATS_FILE)
    common.ensure_parent(out)
    common.ensure_parent(stats_out)
    with open(out, "w") as fh:
        json.dump({"version": src.version, "level_m": LEVEL, "runs": runs}, fh)
    with open(stats_out, "w", encoding="utf-8") as fh:
        json.dump(stats, fh, indent=1, ensure_ascii=False)
    print(json.dumps(stats, indent=1, ensure_ascii=False))
    say("done ->", out)


if __name__ == "__main__":
    main()
