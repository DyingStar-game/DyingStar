#!/usr/bin/env python3
"""The hair library (assets/_universe/characters/human/hair_library.json) PhotoHair.match_cut tells the cuts of photos by,
for hair_stats.py: our own renders of the cuts CharacterAppearance.random() draws (those people wear, a woman's on
a woman's head and a man's on a man's), each seen from the front and turned 45 degrees each way, measured by the
game itself (measure_photos.tscn --only=hair: PhotoHair.measure), with the cut's settings.

    godot --headless --path . res://tools/character/face_survey/hair_library_looks.tscn -- --out=<dir> --count=200 --short=200 --long=240
    for turn in 45 -45; do                             # the front view comes with each: one is kept
      godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --looks=<dir>/looks.json \
          --out=<dir>/turn_$turn --turn=$turn --light=day --view=0.5 --size=1024 --rise=7
    done
    # <dir>/tiles/<name>_y0.png, <name>_y45.png, <name>_y-45.png: the front and the two turned views, renamed
    ls <dir>/tiles/*.png > tiles.txt
    godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --list=tiles.txt --out=m.json --only=hair
    python3 pack_hair_library.py <dir>/cuts.txt m.json [--out assets/_universe/characters/human/hair_library.json]

Seen from 7 degrees over the face (--rise=7), as photos of people are taken (FFHQ: some 8 degrees). Seen as the
creator's camera sees them, 3 degrees under, the same hair stands lower over the brows: the photos read, and the random
hair drawn from their statistics, came out some 1.3 cm too tall on top (2026-12-25).

A tile is <name>_y<yaw>.png; cuts.txt has "<name> <female 0|1> <cut bytes, hex>". Only our renders' numbers are
kept: no person's data.

The library's "spread" (each measure's standard deviation over its renders: what a match's distances are counted in)
leaves out the long cuts drawn evenly (WIDENING): they are there for a photo's hair to find a like, not to set the
yardstick. Counted in, their extremes -- coils a head wide, hair down the back -- made the crown's height and the
hair's width count for half as much, and FFHQ's men's short hair read longer (median 4.8 -> 6.1 cm on top, 2026-12-13).
"""
import argparse
import json
import os
import re
import sys

import numpy as np

WIDENING = ("l",)  # the names' first letter of hair_library_looks.tscn --long's cuts
FEATURES = ("turn", "amount", "crown", "forehead", "fringe", "fringe_side", "temples", "below_chin", "cropped", "width",
            "coherence")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cuts")
    ap.add_argument("measures")
    ap.add_argument("--out", default="assets/_universe/characters/human/hair_library.json")
    args = ap.parse_args()
    cuts = {}
    for line in open(args.cuts):
        name, female, key = line.split()
        cuts[name] = (int(female), key)
    entries = {}
    for m in json.load(open(args.measures)):
        name = os.path.basename(m["path"])
        found = re.match(r"(\w+?)_y(-?\d+)\.png", name)
        shape = m.get("hair_shape", {})
        if not found or not shape:
            continue
        who, yaw = found.group(1), found.group(2)
        if who not in cuts:
            continue
        entry = entries.setdefault(who, {"cut": cuts[who][1], "female": cuts[who][0], "views": {}, "name": who})
        entry["views"][yaw] = {f: round(float(shape[f]), 4) for f in FEATURES if f in shape}
    # Only cuts seen from the front, and at least one side.
    kept = [e for e in entries.values() if "0" in e["views"] and len(e["views"]) >= 2]
    turns = [e["views"]["45"]["turn"] for e in kept if "45" in e["views"]]
    spread = {}
    for f in FEATURES:
        values = [v[f] for e in kept if not e["name"].startswith(WIDENING) for v in e["views"].values()
                  if f in v and not (f == "coherence" and v[f] < 0)]
        spread[f] = round(float(np.std(values)), 4) if values else 1.0
    for e in kept:
        del e["name"]
    library = {
        "_doc": "Our renders of the hair cuts CharacterAppearance.random() draws and of short and long cuts drawn evenly "
                "(hair_library_looks.tscn), measured from the front and turned 45 degrees each way by PhotoHair.measure; "
                "pack_hair_library.py. No person's data.",
        "turn_45": "45" if np.median(turns) > 0 else "-45",
        "spread": spread,
        "cuts": kept,
    }
    with open(args.out, "w") as f:
        json.dump(library, f, separators=(",", ":"))
    print(f"{len(kept)} cuts of {len(entries)} ({sum(len(e['views']) for e in kept)} views) -> {args.out}; "
          f"the +45 view turns {np.median(turns):+.2f}")


if __name__ == "__main__":
    sys.exit(main())
