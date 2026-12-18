"""
sculpt.py — step 5: from each base line (trace.py) a cliff, written as the game's shore lines file
==================================================================================================

1. Height. The plateau behind the shore (median altitude 300 m to 1 km inland, every 250 m) and its width (first point
   back under 3 300 m, up to 4.5 km) give each piece its lip, drop and ramps (``lip_rule``): a visible wall of 100 to
   150 m above the dust sea's mean top (3 300 m), the plateau raised by RAISE_MAX m at most, the land-side ramp at most
   SLOPE_MAX steep. The plateau's shores are nearly at sea level almost everywhere, so the wall mostly comes from the
   raised plateau. Too low or too narrow: a lower cliff, or none (listed in the segments file). The rule is applied
   per 5 km window; neighbouring windows with the same verdict and a lip within 15 m make one cliff.
2. A toothed coast (``teeth``): spurs, re-entrants, saw teeth, promontories every 3 to 7 km and straight stretches,
   straight segments with sharp corners broken by small fractures (``kinked``). The offsets from the base are bounded
   by its curvature (45 % of the radius) and, inland, by the plateau's width. Where the base is straight for
   kilometres (contour-line relief), it first meanders (``meander``). All draws are seeded from the piece's first point:
   the same shore gives the same coast. A coast that crosses itself is redone gentler (0.6, then 0.35), else left
   untoothed.
3. Lines of at most PIECE_M (open ends between two pieces of one shore: no end taper there). Where two shores face each
   other closer than 3.5 km, the sea-side bands are narrowed.

Outputs: the shore lines file (default <repo>/assets/qgis/export/<planet>_shores.json; format version 5, land on the
LEFT, read by PlanetData.prepare_shores), <work>/sculpt_segments.json (every piece: plateau, width, lip, verdict) and
<work>/sculpt_stats.json.

    python tools/planettech/shore_cliffs/sculpt.py --work <dir> [--out <file>]
"""

import argparse
import collections
import hashlib
import json
import math
import os
import sys

import numpy as np
from scipy.ndimage import gaussian_filter1d, minimum_filter1d
from scipy.spatial import cKDTree
from shapely.geometry import LineString

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402
from common import R, lonlat_of, unit  # noqa: E402
from elevation_tiles import sample_v  # noqa: E402

SEA_TOP = common.SEA_TOP        # the dust sea's mean top
FOOT_UNDER = 100.0              # the wall's foot this far under the sea's mean top (site 1: 3 200 m)
VIS_MIN, VIS_MAX = 100.0, 150.0  # visible wall aimed at
RAISE_MAX = 110.0               # the plateau is raised by at most
LOW_VIS = 50.0                  # below: no cliff
SLOPE_MAX = 0.03                # land-side ramp slope
BLEND_MAX = 3600.0              # longest ramp
NARROW_SLOPE = 0.05             # slope allowed on a narrow plateau
PIECE_M = 30000.0               # longest line
NS = 1024                       # tile level the plateau is surveyed at

# Verdicts of a piece.
CLIFF, LOW, NONE = "cliff", "low", "none"


class Plane:
    """A local tangent plane (metres) around the mean of a set of points."""

    def __init__(self, lon, lat):
        u = unit(lon, lat)
        c = u.mean(0)
        c /= np.linalg.norm(c)
        e = np.array([c[2], 0.0, -c[0]])
        e /= np.linalg.norm(e)
        n = np.cross(c, e)
        self.c, self.e, self.n = c, e, n

    def xy(self, lon, lat):
        u = unit(lon, lat) - self.c
        return np.stack([u @ self.e * R, u @ self.n * R], -1)

    def ll(self, P):
        u = self.c + (np.outer(P[:, 0], self.e) + np.outer(P[:, 1], self.n)) / R
        u /= np.linalg.norm(u, axis=1)[:, None]
        return lonlat_of(u)


def resample(P, step):
    """P resampled evenly at about ``step`` metres (ends kept), and the abscissae."""
    s = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(P, axis=0).T))])
    n = max(2, int(math.ceil(s[-1] / step)) + 1)
    t = np.linspace(0, s[-1], n)
    return np.stack([np.interp(t, s, P[:, 0]), np.interp(t, s, P[:, 1])], 1), t


def resample_keep(P, step):
    """P with every segment split to at most ``step`` metres (every vertex kept: the corners stay sharp)."""
    out = [P[0]]
    for a, b in zip(P[:-1], P[1:]):
        L = float(np.hypot(*(b - a)))
        n = max(1, int(math.ceil(L / step)))
        for i in range(1, n + 1):
            out.append(a + (b - a) * i / n)
    return np.array(out)


def kinked(P, rng):
    """Small fractures: segments longer than 70 m get a few vertices pushed sideways (12 m or 5 % at most)."""
    out = [P[0]]
    for a, b in zip(P[:-1], P[1:]):
        L = float(np.hypot(*(b - a)))
        if L > 70.0:
            k = 1 + int(L // 160.0)
            ts = np.sort(rng.uniform(0.15, 0.85, k))
            t_dir = (b - a) / L
            nrm = np.array([-t_dir[1], t_dir[0]])
            for t in ts:
                out.append(a + t * (b - a) + nrm * rng.uniform(-1.0, 1.0) * min(12.0, 0.05 * L))
        out.append(b)
    return np.array(out)


def frames(B):
    """Unit tangents and the normals towards the land (on the left)."""
    t = np.gradient(B, axis=0)
    t /= np.linalg.norm(t, axis=1)[:, None]
    nl = np.stack([-t[:, 1], t[:, 0]], 1)
    return t, nl


def curvature_radius(B, step):
    t, _ = frames(B)
    ang = np.unwrap(np.arctan2(t[:, 1], t[:, 0]))
    k = np.abs(np.gradient(ang)) / step
    return 1.0 / np.maximum(k, 1e-6)


# ---------------------------------------------------------------- the plateau behind the shore
INLAND = np.array([300.0, 600.0, 1000.0, 1500.0, 2200.0, 3000.0, 3800.0, 4500.0])
SEAWARD = np.array([400.0, 1000.0, 1800.0])


def survey(src, pl, B, step=250.0):
    """Plateau altitude (median of the first three inland samples), width, sea-side altitudes and the share of
    "round" terraces along B, every ``step`` metres."""
    S, s = resample(B, step)
    _, nl = frames(S)
    pts = []
    for d in INLAND:
        pts.append(S + nl * d)
    for d in SEAWARD:
        pts.append(S - nl * d)
    allp = np.concatenate(pts)
    lon, lat = pl.ll(allp)
    h = sample_v(src, np.asarray(lon), np.asarray(lat), NS).reshape(len(INLAND) + len(SEAWARD), len(S))
    land, sea = h[:len(INLAND)], h[len(INLAND):]
    ph = np.median(land[:3], axis=0)
    # width: first inland sample under the sea level
    below = land < SEA_TOP
    width = np.where(below.any(0), INLAND[np.argmax(below, axis=0)], 5000.0)
    # round terraces: altitudes exactly on a multiple of 50 m (relief interpolated from contour lines)
    rnd = (np.abs(land[:3] - np.round(land[:3] / 50.0) * 50.0) < 0.3).mean(0)
    return {"s": s, "ph": ph, "width": width, "sea": sea, "round": rnd}


def lip_rule(ph, width):
    """Lip, drop and ramps from the plateau altitude and width; and the verdict (cliff, low, none) with its reason.
    The plateau's shores are nearly at sea level (medians: 3 302 m at 500 m, 3 316 m at 4 km): the visible wall
    mostly comes from the raised plateau."""
    if ph >= SEA_TOP + VIS_MIN - 30.0:
        lip = min(SEA_TOP + VIS_MAX, ph + 30.0)
    else:
        lip = SEA_TOP + VIS_MIN
    lip = max(lip, ph)
    raise_ = min(lip - ph, RAISE_MAX)
    lip = ph + raise_ if lip - ph > RAISE_MAX else lip
    flat = 600.0
    blend = float(np.clip(raise_ / SLOPE_MAX, 600.0, BLEND_MAX))
    why = ""
    if width < flat + blend:
        if width < 1000.0:
            return {"lip_m": 0.0, "drop_m": 0.0, "raise_m": 0.0, "visible_m": ph - SEA_TOP, "land_flat_m": 0.0,
                    "land_blend_m": 0.0, "verdict": NONE, "why": "plateau too narrow (%.0f m)" % width}
        flat, blend = 0.2 * width, 0.6 * width
        if raise_ / blend > NARROW_SLOPE:
            raise_ = NARROW_SLOPE * blend
            lip = ph + raise_
        why = "narrow plateau (%.0f m)" % width
    vis = lip - SEA_TOP
    verdict = CLIFF if vis >= VIS_MIN - 0.5 else LOW
    if verdict == LOW and not why:
        why = "low plateau (%.0f m)" % ph
    if vis < LOW_VIS:
        verdict = NONE
    return {"lip_m": round(float(lip), 1), "drop_m": round(float(lip - (SEA_TOP - FOOT_UNDER)), 1),
            "raise_m": float(raise_), "visible_m": float(vis), "land_flat_m": round(float(flat), 0),
            "land_blend_m": round(float(blend), 0), "verdict": verdict, "why": why,
            # raised volume (m³ per metre of shore): the flat plus half the ramp
            "volume_m3_per_m": float(raise_ * (flat + 0.5 * blend))}


# ---------------------------------------------------------------- the toothed coast
def teeth(B, step, rng, width, curv):
    """Corners (s, o) along the base (o > 0 towards the sea), sorted by s."""
    L = (len(B) - 1) * step
    corners = [(0.0, 0.0)]
    pos = rng.uniform(100.0, 400.0)
    next_prom = rng.uniform(1500.0, 5000.0)
    end_keep = 700.0
    while pos < L - end_keep - 500.0:
        if pos >= next_prom:
            kind = "prom"
            next_prom = pos + rng.uniform(3000.0, 7000.0)
        else:
            kind = rng.choice(["spur", "re", "saw", "flat"], p=[0.38, 0.27, 0.25, 0.10])
        f1, f2 = rng.uniform(8, 35), rng.uniform(8, 35)
        if kind == "spur":
            w, o = rng.uniform(150, 450), rng.uniform(60, 220)
            cs = [(pos, 0.0), (pos + f1, o), (pos + w - f2, o * rng.uniform(0.7, 1.3)), (pos + w, 0.0)]
        elif kind == "prom":
            w, o = rng.uniform(500, 900), rng.uniform(220, 420)
            cs = [(pos, 0.0), (pos + f1, o * 0.8), (pos + 0.5 * w, o), (pos + w - f2, o * rng.uniform(0.8, 1.1)),
                  (pos + w, 0.0)]
        elif kind == "re":
            w, o = rng.uniform(80, 350), -rng.uniform(80, 330)
            cs = [(pos, 0.0), (pos + f1, o), (pos + w - f2, o * rng.uniform(0.7, 1.3)), (pos + w, 0.0)]
        elif kind == "saw":
            cs = []
            p = pos
            for _ in range(rng.integers(2, 5)):
                fl = rng.uniform(150, 320)
                up = rng.uniform(40, 130)
                cs += [(p, 0.0), (p + fl, up), (p + fl + rng.uniform(8, 25), 0.0)]
                p += fl + 25.0
            w = p - pos
        else:
            w = rng.uniform(200, 500)
            cs = [(pos, 0.0), (pos + w, 0.0)]
        # bounds: the base's curvature radius, the plateau's width (re-entrants), some room on the sea side
        i0, i1 = int(pos / step), min(int((pos + w) / step) + 1, len(B) - 1)
        rmin = float(curv[max(i0 - 10, 0):i1 + 10].min())
        lim_out = min(0.45 * rmin, 450.0)
        lim_in = min(0.45 * rmin, max(0.25 * width, 60.0), 350.0)
        cs = [(a, float(np.clip(o, -lim_in, lim_out))) for a, o in cs]
        corners += cs
        pos += w + rng.uniform(40.0, 400.0)
    corners.append((L, 0.0))
    corners.sort(key=lambda c: c[0])
    return corners


def meander(B, step, rng, width, curv):
    """Where the base stays straight for kilometres (straight shores of contour-line relief), it undulates: two random
    sines (2.5 to 4.5 km, 150 to 300 m; 0.9 to 1.6 km, 50 to 120 m), full where the curvature radius stays above 8 km
    within ±1.5 km, nil under 3 km, faded out over the first and last kilometre; at most a quarter of the plateau's
    width (300 m) towards the land, 350 m towards the sea. Returns the new base and the largest offset."""
    n = len(B)
    s = np.arange(n) * step
    L = s[-1]
    rloc = minimum_filter1d(curv, 2 * int(1500 / step) + 1, mode="nearest")
    straight = np.clip((rloc - 3000.0) / 5000.0, 0.0, 1.0)
    d = np.zeros(n)
    for lam, amp in ((rng.uniform(2500, 4500), rng.uniform(150, 300)), (rng.uniform(900, 1600), rng.uniform(50, 120))):
        d += amp * np.sin(2 * np.pi * s / lam + rng.uniform(0, 2 * np.pi))
    d *= gaussian_filter1d(straight, 300.0 / step, mode="nearest")
    d *= np.clip(s / 1000.0, 0, 1) * np.clip((L - s) / 1000.0, 0, 1)
    d = np.clip(d, -min(0.25 * width, 300.0), 350.0)
    _, nl = frames(B)
    return B - nl * d[:, None], float(np.abs(d).max()) if n else 0.0


def place(B, step, corners, scale):
    """The corners as plane points: abscissa along B, offset (scaled) along its seaward normal."""
    _, nl = frames(B)
    out = []
    for a, o in corners:
        i = min(int(a / step), len(B) - 2)
        f = a / step - i
        p = B[i] * (1 - f) + B[i + 1] * f
        n = nl[i] * (1 - f) + nl[i + 1] * f
        n /= np.linalg.norm(n)
        out.append(p - n * o * scale)
    return np.array(out)


# ---------------------------------------------------------------- lines
def sculpt_runs(src, base, say):
    """Every base run -> (game lines, segment records, length per verdict, [(visible m, length m)])."""
    lines, tron = [], []
    verdicts = collections.Counter()
    vis_hist = []
    next_id = 1001
    for k, run in enumerate(base):
        lon, lat = np.array(run["lon"]), np.array(run["lat"])
        pl = Plane(lon, lat)
        P = pl.xy(lon, lat)
        B, _ = resample(P, 25.0)
        B = np.stack([gaussian_filter1d(B[:, 0], 10, mode="nearest"), gaussian_filter1d(B[:, 1], 10, mode="nearest")],
                     1)
        B, _ = resample(B, 10.0)
        sv = survey(src, pl, B)
        # windows: the lip follows the plateau per 5 km window
        win = 20
        chunks = []
        for i in range(0, len(sv["s"]), win):
            ph = float(np.median(sv["ph"][i:i + win]))
            wd = float(np.median(sv["width"][i:i + win]))
            rule = lip_rule(ph, wd)
            rule["round"] = float(np.mean(sv["round"][i:i + win]))
            chunks.append((sv["s"][i], min(sv["s"][min(i + win, len(sv["s"]) - 1)], sv["s"][-1]), rule, ph, wd))
        # merged windows: same verdict and lip within 15 m of the group's first -> one cliff (lip = median)
        groups = []
        for c in chunks:
            if groups and groups[-1]["verdict"] == c[2]["verdict"] and abs(groups[-1]["lip0"] - c[2]["lip_m"]) <= 15.0:
                groups[-1]["s1"] = c[1]
                groups[-1]["items"].append(c)
            else:
                groups.append({"s0": c[0], "s1": c[1], "verdict": c[2]["verdict"], "lip0": c[2]["lip_m"], "items": [c]})
        for g in groups:
            phs = np.array([c[3] for c in g["items"]])
            wds = np.array([c[4] for c in g["items"]])
            rule = lip_rule(float(np.median(phs)), float(np.min(wds)))
            rnd = float(np.mean([c[2]["round"] for c in g["items"]]))
            seglen = g["s1"] - g["s0"]
            t = {"run": k, "s0": float(g["s0"]), "s1": float(g["s1"]), "length_m": float(seglen), "rock": run["rock"],
                 "plateau_m": float(np.median(phs)), "width_m": float(np.min(wds)), "round_share": rnd, **rule}
            if rnd > 0.5 and t["verdict"] == CLIFF:
                t["flag"] = "round terraces (contour-line relief)"
            verdicts[t["verdict"]] += seglen
            if seglen < 2500.0 or t["verdict"] == NONE:
                if seglen < 2500.0 and t["verdict"] != NONE:
                    t["verdict"], t["why"] = NONE, "too short (%.0f m)" % seglen
                tron.append(t)
                continue
            vis_hist.append((t["visible_m"], seglen))
            # the toothed coast on this piece of the base
            i0, i1 = int(g["s0"] / 10.0), min(int(g["s1"] / 10.0) + 1, len(B))
            Bg = B[i0:i1]
            if len(Bg) < 50:
                continue
            seed = int(hashlib.md5(("%.4f,%.4f" % tuple(pl.ll(Bg[:1])[i][0] for i in range(2))).encode())
                       .hexdigest()[:8], 16)
            rng = np.random.default_rng(seed)
            curv = curvature_radius(Bg, 10.0)
            Bg, t["meander_m"] = meander(Bg, 10.0, np.random.default_rng(seed + 7), t["width_m"], curv)
            curv = curvature_radius(Bg, 10.0)
            corners = teeth(Bg, 10.0, rng, t["width_m"], curv)
            Q = None
            for scale in (1.0, 0.6, 0.35):
                C = place(Bg, 10.0, corners, scale)
                Qc = resample_keep(kinked(C, np.random.default_rng(seed + 1)), 12.0)
                if LineString(Qc).is_simple:
                    Q = Qc
                    t["teeth_scale"] = scale
                    break
            if Q is None:
                Q = resample_keep(Bg, 12.0)
                t["teeth_scale"] = 0.0
            t["seed"] = seed % 1000000
            # pieces of PIECE_M at most
            s = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(Q, axis=0).T))])
            npieces = max(1, int(math.ceil(s[-1] / PIECE_M)))
            cuts = [int(np.searchsorted(s, s[-1] * j / npieces)) for j in range(npieces + 1)]
            cuts[-1] = len(Q) - 1
            t["lines"] = []
            for j in range(npieces):
                q = Q[cuts[j]:cuts[j + 1] + 1]
                lo_, la_ = pl.ll(q)
                line = {"id": next_id, "name": "auto run %d part %d" % (k, j),
                        "points": [[round(float(a), 6), round(float(b), 6)] for a, b in zip(lo_, la_)],
                        "lip_m": t["lip_m"], "drop_m": t["drop_m"], "land_flat_m": t["land_flat_m"],
                        "land_blend_m": t["land_blend_m"], "sea_flat_m": 1150.0, "sea_blend_m": 600.0,
                        "end_taper_m": 900.0, "seed": t["seed"], "open_start": j > 0, "open_end": j < npieces - 1}
                t["lines"].append(next_id)
                next_id += 1
                lines.append(line)
            tron.append(t)
        if k % 50 == 0:
            say("base run %d / %d: %d lines" % (k, len(base), len(lines)))
    return lines, tron, verdicts, vis_hist


def narrow_facing_shores(lines):
    """Where another line (not the next or previous id) comes within 3.5 km, the sea-side bands shrink with the gap.
    Returns the number of lines narrowed."""
    pts, owner = [], []
    for li, l in enumerate(lines):
        q = np.array(l["points"])[::8]
        pts.append(unit(q[:, 0], q[:, 1]))
        owner += [li] * len(q)
    pts = np.concatenate(pts)
    owner = np.array(owner)
    tree = cKDTree(pts)
    tight = 0
    for li, l in enumerate(lines):
        q = np.array(l["points"])[::8]
        d, j = tree.query(unit(q[:, 0], q[:, 1]), k=40, distance_upper_bound=4000.0 / R)
        gap = np.inf
        for row_d, row_j in zip(d, j):
            for dd, jj in zip(row_d, row_j):
                if np.isfinite(dd) and owner[jj] != li and not (abs(lines[owner[jj]]["id"] - l["id"]) == 1):
                    gap = min(gap, dd * R)
        if gap < 3500.0:
            l["sea_flat_m"] = round(min(1150.0, 0.35 * gap), 0)
            l["sea_blend_m"] = round(min(600.0, 0.15 * gap), 0)
            tight += 1
    return tight


def statistics(lines, tron, verdicts, vis_hist, tight, txt):
    total = sum(t["length_m"] for t in tron if t.get("lines"))
    vh = np.array(vis_hist) if vis_hist else np.zeros((0, 2))
    hist = {}
    for a, b in [(0, 50), (50, 75), (75, 100), (100, 125), (125, 150), (150, 200), (200, 1e9)]:
        m = (vh[:, 0] >= a) & (vh[:, 0] < b) if len(vh) else []
        hist["%d-%s m" % (a, "" if b > 1e8 else int(b))] = round(float(vh[m, 1].sum() / 1000), 1) if len(vh) else 0
    with_lines = [t for t in tron if t.get("lines")]
    return {"lines": len(lines), "cliff_segments": len(with_lines),
            "cliff_length_km": round(total / 1000, 1),
            "length_by_verdict_km": {k: round(v / 1000, 1) for k, v in verdicts.items()},
            "cliff_by_rock_km": {r: round(sum(t["length_m"] for t in with_lines if t["rock"] == r) / 1000, 1)
                                 for r in sorted({t["rock"] for t in tron})},
            "visible_wall_km": hist,
            "lines_with_narrowed_sea_band": tight,
            "file_bytes": len(txt), "points": sum(len(l["points"]) for l in lines),
            "round_terraces_km": round(sum(t["length_m"] for t in tron if t.get("flag")) / 1000, 1),
            "reduced_teeth_km": round(sum(t["length_m"] for t in with_lines if t.get("teeth_scale", 1) < 1) / 1000, 1),
            "raised_volume_km3": round(sum(t.get("volume_m3_per_m", 0) * t["length_m"] for t in with_lines) / 1e9, 1),
            "weighted_raise_m": round(sum(t["raise_m"] * t["length_m"] for t in with_lines) / max(total, 1), 1),
            "weighted_ramp_m": round(sum(t["land_blend_m"] * t["length_m"] for t in with_lines) / max(total, 1), 0),
            "untoothed_km": round(sum(t["length_m"] for t in with_lines if t.get("teeth_scale", 1) == 0) / 1000, 1)}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    common.add_work_arg(ap)
    common.add_tile_args(ap, version_help="tile service map version (default: the base lines' version)")
    ap.add_argument("--base", help="base lines (default: <work>/%s)" % common.BASE_FILE)
    ap.add_argument("--out", help="shore lines file (default: <repo>/assets/qgis/export/<planet>_shores.json)")
    ap.add_argument("--segments-out", help="per-piece record (default: <work>/%s)" % common.SEGMENTS_FILE)
    ap.add_argument("--stats-out", help="statistics (default: <work>/%s)" % common.SCULPT_STATS_FILE)
    args = ap.parse_args(argv)
    say = common.Log()
    with open(args.base or os.path.join(args.work, common.BASE_FILE)) as fh:
        base_doc = json.load(fh)
    base = base_doc["runs"]
    src = common.open_source(args, version=args.tile_version or base_doc["version"])
    say("base runs:", len(base))
    lines, tron, verdicts, vis_hist = sculpt_runs(src, base, say)
    tight = narrow_facing_shores(lines)

    out = {"comment": "Dying Cliffs: every edge of the corundum plateau (outcrop-plateau) on the dust sea, traced by "
                      "tools/planettech/shore_cliffs from the unstable map %s. "
                      "Land on the LEFT. Local file, never published." % src.version, "version": 5, "lines": lines}
    txt = json.dumps(out, separators=(",", ":"))
    out_path = args.out or os.path.join(common.export_dir(), "%s_shores.json" % args.planet)
    seg_path = args.segments_out or os.path.join(args.work, common.SEGMENTS_FILE)
    stats_path = args.stats_out or os.path.join(args.work, common.SCULPT_STATS_FILE)
    for p in (out_path, seg_path, stats_path):
        common.ensure_parent(p)
    with open(out_path, "w", newline="\n") as fh:
        fh.write(txt)
    with open(seg_path, "w", encoding="utf-8") as fh:
        json.dump(tron, fh, indent=0, ensure_ascii=False)
    stats = statistics(lines, tron, verdicts, vis_hist, tight, txt)
    with open(stats_path, "w", encoding="utf-8") as fh:
        json.dump(stats, fh, indent=1, ensure_ascii=False)
    print(json.dumps(stats, indent=1, ensure_ascii=False))
    say("done ->", out_path)


if __name__ == "__main__":
    main()
