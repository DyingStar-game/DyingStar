"""
biomes.py — step 3: the ground of the published map at each shore point
=======================================================================

For every n256 shore point (shore_points.py), the biome the game would pick there (map_parts.Biomes, the logic of
ModifierPack.populate_zones_at) and its rock type, read from the published map's biomes.dsmpart. trace.py keeps the
shores of the corundum plateau (``outcrop-plateau``) and names each run after its rock.

The points are sorted by 2° longitude band then latitude, so a worker's chunk stays in few tiles (cache hits).

Output: <work>/shore_biomes_n256.npz: ``type`` and ``rock`` (int16 index per point, in the points' order), ``types``
and ``rocks`` (the names, sorted).

    python tools/planettech/shore_cliffs/biomes.py --work <dir> --parts <published map>/<planet>_chunks/parts
"""

import argparse
import functools
import os
import sys
from multiprocessing import Pool

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402
import map_parts  # noqa: E402

CHUNK = 4000
_B = None


def _init(parts_dir):
    global _B
    if os.path.dirname(os.path.abspath(__file__)) not in sys.path:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    strings = map_parts.load_strings(os.path.join(parts_dir, "strings.json"))
    _B = map_parts.Biomes(os.path.join(parts_dir, "biomes.dsmpart"), strings)
    _B._records = functools.lru_cache(maxsize=100000)(_B._records)


def _work(chunk):
    out = []
    for lon, lat in chunk:
        b = _B.at(float(lon), float(lat))
        out.append((b.get("_type", "") if b else "", b.get("rock_type", "") if b else ""))
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    common.add_work_arg(ap)
    ap.add_argument("--parts", required=True,
                    help="the published map's parts folder (strings.json, biomes.dsmpart…), read only")
    ap.add_argument("--points", help="shore points (default: <work>/%s)" % common.POINTS_FILE)
    ap.add_argument("--out", help="output (default: <work>/%s)" % common.BIOMES_FILE)
    ap.add_argument("--processes", type=int, default=12, help="worker processes")
    args = ap.parse_args(argv)
    log = common.Log()
    a = np.load(args.points or os.path.join(args.work, common.POINTS_FILE))
    order = np.lexsort((a[:, 1], np.floor(a[:, 0] / 2.0)))
    pts = a[order, :2]
    chunks = [pts[i:i + CHUNK] for i in range(0, len(pts), CHUNK)]
    with Pool(args.processes, initializer=_init, initargs=(args.parts,)) as pool:
        res = []
        for k, r in enumerate(pool.imap(_work, chunks)):
            res += r
            if k % 20 == 0:
                log("%d / %d" % (len(res), len(pts)))
    types = sorted({t for t, _ in res})
    rocks = sorted({r for _, r in res})
    ti = np.empty(len(a), np.int16)
    ri = np.empty(len(a), np.int16)
    ti[order] = [types.index(t) for t, _ in res]
    ri[order] = [rocks.index(r) for _, r in res]
    out = args.out or os.path.join(args.work, common.BIOMES_FILE)
    common.ensure_parent(out)
    np.savez(out, type=ti, rock=ri, types=np.array(types), rocks=np.array(rocks))
    w = a[:, 2]
    for k, t in enumerate(types):
        m = ti == k
        print("%-40s %5.1f %% of the length" % (t, 100 * w[m].sum() / w.sum()))
    log("done ->", out)


if __name__ == "__main__":
    main()
