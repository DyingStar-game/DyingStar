"""
common.py — what the shore cliffs' steps share: paths, command-line options, sphere helpers, the log.

Every step reads its inputs and writes its outputs where its options say. The intermediate files of a run live in one
work folder (``--work``), under the fixed names below, so the steps chain without naming every file.
"""

import math
import os
import time

import numpy as np

from elevation_tiles import DEFAULT_CACHE, DEFAULT_SERVER

HERE = os.path.dirname(os.path.abspath(__file__))
# The body's radius the steps measure with (Tarsis 3), metres.
R = 6356000.0
MPD = R * math.pi / 180.0
# The dust sea's mean top: the shore is the contour at this altitude, metres.
SEA_TOP = 3300.0

# Intermediate files, in the work folder.
DEM_FILE = "dem_n64_%s.npy"              # coarse_dem.py, per tile version
POINTS_FILE = "shore_points_n256.npy"     # shore_points.py
BIOMES_FILE = "shore_biomes_n256.npz"     # biomes.py
BASE_FILE = "base_runs.json"              # trace.py
BASE_STATS_FILE = "base_runs_stats.json"  # trace.py
SEGMENTS_FILE = "sculpt_segments.json"    # sculpt.py
SCULPT_STATS_FILE = "sculpt_stats.json"   # sculpt.py


def repo_root():
    """The repository holding this tool: the first parent with a project.godot."""
    d = HERE
    while d != os.path.dirname(d):
        if os.path.exists(os.path.join(d, "project.godot")):
            return d
        d = os.path.dirname(d)
    return os.getcwd()


def export_dir():
    """The repository's assets/qgis/export (the game's res://assets/qgis/export)."""
    return os.path.join(repo_root(), "assets", "qgis", "export")


def add_work_arg(ap):
    ap.add_argument("--work", required=True, help="folder of the run's intermediate files (created if missing)")


def add_tile_args(ap, version_help="tile service map version (default: the one the unstable channel points at)"):
    ap.add_argument("--planet", default="tarsis_3", help="body name on the tile service and in file names")
    ap.add_argument("--tile-version", default=None, help=version_help)
    ap.add_argument("--tile-server", default=DEFAULT_SERVER, help="tile service base URL")
    ap.add_argument("--cache", default=DEFAULT_CACHE,
                    help="disk cache of downloaded tiles (default: %(default)s); never the game's user:// cache")
    ap.add_argument("--workers", type=int, default=16, help="parallel tile downloads")


def open_source(args, version=None):
    """The tile Source the options name (``version`` overrides --tile-version)."""
    from elevation_tiles import Source
    return Source(version if version is not None else args.tile_version, workers=args.workers,
                  cache_dir=args.cache, planet=args.planet, server=args.tile_server)


def unit(lon, lat):
    """Unit vectors of lon / lat in degrees, in the game's frame (x, y = north, z)."""
    lo, la = np.radians(lon), np.radians(lat)
    return np.stack([np.cos(la) * np.cos(lo), np.sin(la), -np.cos(la) * np.sin(lo)], -1)


def lonlat_of(u):
    """lon, lat in degrees of (unit) vectors in the game's frame."""
    return np.degrees(np.arctan2(-u[..., 2], u[..., 0])), np.degrees(np.arcsin(np.clip(u[..., 1], -1, 1)))


class Log:
    """Progress lines stamped with the seconds since the step started."""

    def __init__(self):
        self.t0 = time.time()

    def __call__(self, *a):
        print("%6.0f s  " % (time.time() - self.t0) + " ".join(str(x) for x in a), flush=True)


def ensure_parent(path):
    d = os.path.dirname(os.path.abspath(path))
    os.makedirs(d, exist_ok=True)
