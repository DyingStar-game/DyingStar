"""
coarse_dem.py — step 1: the whole body's coarse elevation (level n64, ~3.2 km a sample)
======================================================================================

The twelve HEALPix faces as 12 × (64·tile_res)² float32 metres (2048² with 32-sample tiles), read from the tile
service. Later steps use it to find where the shore runs (shore_points.py) and as the background under the fine tiles
when tracing contours (trace.py).

Output: <work>/dem_n64_<version>.npy

    python tools/planettech/shore_cliffs/coarse_dem.py --work <dir> --tile-version <version>
"""

import argparse
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    common.add_work_arg(ap)
    common.add_tile_args(ap)
    args = ap.parse_args(argv)
    log = common.Log()
    src = common.open_source(args)
    os.makedirs(args.work, exist_ok=True)
    faces = []
    for f in range(12):
        faces.append(src.block(64, f, 0, 0, 64, 64))
        log("face", f, "tiles downloaded", src.fetched)
    faces = np.stack(faces)
    out = os.path.join(args.work, common.DEM_FILE % src.version)
    np.save(out, faces.astype(np.float32))
    log("version", src.version, "spacing %.0f m" % src.m_per_sample(64),
        "min %.0f max %.0f" % (faces.min(), faces.max()), "tiles downloaded", src.fetched, "->", out)


if __name__ == "__main__":
    main()
