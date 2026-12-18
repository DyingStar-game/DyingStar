"""
shore_points.py — step 2: where the shore runs, sampled every ~794 m (level n256)
=================================================================================

1. On the coarse elevation (coarse_dem.py, n64), every sample whose neighbour lies on the other side of the 3 300 m
   contour marks a fine tile (n1024) the shore crosses.
2. Every n256 tile holding one of them is read; in each, the 3 300 m crossings between neighbouring samples are the
   shore points. Each gets its Cauchy-Crofton weight (1 / (|nx| + |ny|) of the contour's normal, in samples) and the
   altitudes 800 m inland and 800 m seaward along the normal; points whose 1.6 km transect leaves the tile are dropped.

The points only locate the shore and tell the plateau's shores from the others (biomes.py); the cliffs are traced on
the finer n1024 tiles (trace.py).

Output: <work>/shore_points_n256.npy, float32 rows
    [lon, lat, weight (samples), altitude 800 m inland, drop over 1.6 km, share of exactly flat neighbours in the tile]

    python tools/planettech/shore_cliffs/shore_points.py --work <dir> --tile-version <version>
"""

import argparse
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402
from elevation_tiles import compress_bits, face_xy_to_lonlat, spread_bits  # noqa: E402

LEVEL = common.SEA_TOP


def coarse_shore_tiles(dem, level):
    """Sorted n1024 tiles the contour at ``level`` crosses on the n64 elevation (2 n64 samples per n1024 tile)."""
    tiles = set()
    for f in range(12):
        a = dem[f] > level
        cx = a[:, 1:] != a[:, :-1]
        cy = a[1:, :] != a[:-1, :]
        m = np.zeros_like(a)
        m[:, 1:] |= cx
        m[:, :-1] |= cx
        m[1:, :] |= cy
        m[:-1, :] |= cy
        ys, xs = np.nonzero(m)
        tx, ty = xs // 2, ys // 2   # 2 048 n64 samples = 1 024 n1024 tiles along a face side
        ok = (tx >= 0) & (tx < 1024) & (ty >= 0) & (ty < 1024)
        ip = f * 1024 * 1024 + spread_bits(tx[ok]) + (spread_bits(ty[ok]) << 1)
        tiles.update(ip.tolist())
    return sorted(tiles)


def bilin(img, x, y):
    x0 = np.floor(x).astype(int)
    y0 = np.floor(y).astype(int)
    fx, fy = x - x0, y - y0
    x0 = np.clip(x0, 0, img.shape[1] - 2)
    y0 = np.clip(y0, 0, img.shape[0] - 2)
    return (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy)
            + img[y0 + 1, x0] * (1 - fx) * fy + img[y0 + 1, x0 + 1] * fx * fy)


def crossings(img, level):
    """Points (x, y in samples) where the contour at ``level`` crosses a row or column between two samples."""
    a = img - level
    s = np.sign(a)
    pts = []
    ys, xs = np.nonzero(s[:, 1:] != s[:, :-1])
    t = a[ys, xs] / (a[ys, xs] - a[ys, xs + 1])
    pts.append(np.stack([xs + t, ys.astype(float)], 1))
    ys, xs = np.nonzero(s[1:, :] != s[:-1, :])
    t = a[ys, xs] / (a[ys, xs] - a[ys + 1, xs])
    pts.append(np.stack([xs.astype(float), ys + t], 1))
    return np.concatenate(pts)


def transects(img, p, dx_m, dists):
    """Altitudes up and down the gradient at each point, for each named (up_m, down_m); NaN out of the tile."""
    gy, gx = np.gradient(img)
    gxs, gys = bilin(gx, p[:, 0], p[:, 1]), bilin(gy, p[:, 0], p[:, 1])
    gn = np.hypot(gxs, gys) + 1e-9
    nx, ny = gxs / gn, gys / gn
    w = 1.0 / (np.abs(nx) + np.abs(ny) + 1e-9)
    out = {"w": w, "nx": nx, "ny": ny}
    H, W = img.shape
    for name, (up_m, down_m) in dists.items():
        xa, ya = p[:, 0] + nx * up_m / dx_m, p[:, 1] + ny * up_m / dx_m
        xb, yb = p[:, 0] - nx * down_m / dx_m, p[:, 1] - ny * down_m / dx_m
        ok = (np.minimum(xa, xb) >= 0) & (np.maximum(xa, xb) <= W - 1) & \
             (np.minimum(ya, yb) >= 0) & (np.maximum(ya, yb) <= H - 1)
        ha, hb = bilin(img, xa, ya), bilin(img, xb, yb)
        ha[~ok] = np.nan
        hb[~ok] = np.nan
        out[name] = (ha, hb)
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    common.add_work_arg(ap)
    common.add_tile_args(ap)
    ap.add_argument("--dem", help="coarse elevation (default: <work>/dem_n64_<version>.npy)")
    ap.add_argument("--out", help="output points (default: <work>/%s)" % common.POINTS_FILE)
    args = ap.parse_args(argv)
    log = common.Log()
    src = common.open_source(args)
    dem = np.load(args.dem or os.path.join(args.work, common.DEM_FILE % src.version))
    t1024 = np.array(coarse_shore_tiles(dem, LEVEL), dtype=np.int64)
    t256 = np.unique(t1024 >> 4)
    src.prefetch([(256, int(i)) for i in t256])
    log("n256: %d tiles" % len(t256))
    dx256 = src.m_per_sample(256)
    tr = src.tr
    rows = []
    for ip in t256:
        img = src.tile(256, int(ip)).astype(np.float64)
        p = crossings(img, LEVEL)
        if not len(p):
            continue
        tra = transects(img, p, dx256, {"d1600": (800.0, 800.0)})
        ha, hb = tra["d1600"]
        face, loc = int(ip) // 65536, int(ip) % 65536
        tx, ty = int(compress_bits(loc)), int(compress_bits(loc >> 1))
        lon, lat = face_xy_to_lonlat(face, tx + (p[:, 0] + 0.5) / tr, ty + (p[:, 1] + 0.5) / tr, 256)
        # "Stepped" ground (round flat terraces, one-sample jumps): share of exactly equal neighbours.
        flat = (np.abs(np.diff(img, axis=1)) < 0.01).mean() * 0.5 + (np.abs(np.diff(img, axis=0)) < 0.01).mean() * 0.5
        rows.append(np.stack([lon, lat, tra["w"], ha, ha - hb, np.full(len(lon), flat)], 1))
    arr = np.concatenate(rows)
    arr = arr[~np.isnan(arr[:, 4])]
    out = args.out or os.path.join(args.work, common.POINTS_FILE)
    common.ensure_parent(out)
    np.save(out, arr.astype(np.float32))
    log("n256 crossings: %d -> %s" % (len(arr), out))


if __name__ == "__main__":
    main()
