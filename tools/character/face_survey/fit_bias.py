#!/usr/bin/env python3
"""What the photo fit adds to any face: renders of known random faces (creator_survey.tscn --controls --no-types)
fitted as FFHQ's photos are (fit_photos.tscn, same origin), against the sliders they were made with -> per sex and
shape key, the fit's value for a face whose true value is 0 (a regression's intercept where the key varies, its mean
otherwise), in stored slider values. face_types.py --fit-bias takes it off every photo.

Found 2026-11-21: the types' mean face was 0.5-1 sd wider (face, cheekbones, jaw) than FFHQ's photos of its origin,
measured with MediaPipe -- the fit's outline, not the photos.

    python3 fit_bias.py --fits '<renders>/fit_*.jsonl' --samples <dir>/samples.json [--samples ...] --out bias.json

The game takes it off the faces it makes from photos too (FaceFit.without_bias): --pack gathers the origins' files into
its table, assets/_universe/characters/human/fit_bias.json, by catalogue origin index, with their mean for the origins
that have none ("other"). Only what the fit does to our own renders: no photo's nor any person's numbers.

    python3 fit_bias.py --pack 0=fit_bias_african.json 1=fit_bias_east_asian.json 2=fit_bias_european.json \
        --out assets/_universe/characters/human/fit_bias.json
"""
import argparse
import glob
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from face_types import FLAME_PREFIX, JAW_KEYS, NOSE_KEYS  # noqa: E402


def pack(pairs, out_path):
    """The game's table: per origin index and sex, { key: bias }; "other" their mean (a key one lacks counts as 0)."""
    origins = {}
    for pair in pairs:
        index, path = pair.split("=", 1)
        origins[str(int(index))] = json.load(open(os.path.expanduser(path)))
    other = {}
    for sex in ("female", "male"):
        keys = sorted({k for b in origins.values() for k in b.get(sex, {})})
        mean = {k: float(np.mean([b.get(sex, {}).get(k, 0.0) for b in origins.values()])) for k in keys}
        other[sex] = {k: round(v, 4) for k, v in mean.items() if abs(v) >= 0.005}
    table = {
        "_doc": "What the photo fit adds to any face, in stored slider values, per catalogue origin index and sex "
                "(FaceFit.without_bias takes it off); 'other' for the origins without a table. Made by "
                "tools/character/face_survey/fit_bias.py --pack from fits of our own renders: no person's data.",
        "origins": origins, "other": other,
    }
    with open(out_path, "w") as f:
        json.dump(table, f, separators=(",", ":"), sort_keys=True)
        f.write("\n")
    print("wrote", out_path, {k: {s: len(v) for s, v in b.items()} for k, b in origins.items()})
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fits", help="glob of fit_photos.tscn's JSON lines, over the renders")
    ap.add_argument("--samples", action="append", help="the renders' samples.json (one per folder)")
    ap.add_argument("--pack", nargs="+", metavar="ORIGIN=BIAS.json", help="gather origins' bias files into the game's table")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    if a.pack:
        return pack(a.pack, a.out)
    if not a.fits or not a.samples:
        ap.error("--fits and --samples, or --pack")
    truth = {}
    for f in a.samples:
        d = os.path.dirname(os.path.abspath(os.path.expanduser(f)))
        for x in json.load(open(os.path.expanduser(f))):
            truth[os.path.join(d, "%d_front.png" % x["id"])] = x
    rows = []
    for f in sorted(glob.glob(os.path.expanduser(a.fits))):
        for line in open(f):
            r = json.loads(line)
            if r.get("found", True) and r["path"] in truth:
                second = sorted(truth[r["path"]]["origins"])[-2]
                if second <= 0.05:  # a face of one origin, as the fit's base is: a mixed one leans another way
                    rows.append(r)
    keys = sorted({k for r in rows for k in r["weights"]
                   if k.startswith(FLAME_PREFIX) or k in JAW_KEYS or k in NOSE_KEYS})
    out = {}
    for sex, fem in (("female", True), ("male", False)):
        mine = [r for r in rows if bool(truth[r["path"]]["female"]) == fem]
        fit = np.array([[r["weights"].get(k, 0.0) for k in keys] for r in mine])
        true = np.array([[truth[r["path"]]["sliders"].get(k, 0.0) for k in keys] for r in mine])
        bias = {}
        for j, k in enumerate(keys):
            if true[:, j].std() > 1e-3:
                slope, icpt = np.polyfit(true[:, j], fit[:, j], 1)
            else:
                icpt = fit[:, j].mean()
            if abs(icpt) >= 0.005:
                bias[k] = round(float(icpt), 4)
        out[sex] = bias
        top = sorted(bias.items(), key=lambda kv: -abs(kv[1]))[:6]
        print(f"{sex}: {len(mine)} renders, {len(bias)} keys; largest {top}")
    with open(a.out, "w") as f:
        json.dump(out, f, indent=1)
        f.write("\n")
    print("wrote", a.out)


if __name__ == "__main__":
    sys.exit(main())
