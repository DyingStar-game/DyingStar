#!/usr/bin/env python3
"""The game's hair library (assets/_universe/characters/human/hair_library.json) for the photo-to-character's
PhotoHair.match_cut: our own renders of the cuts CharacterAppearance.random() draws (those people wear, a woman's on
a woman's head and a man's on a man's), each seen from the front and turned 45 degrees each way, measured by the
game itself (measure_photos.tscn --only=hair: PhotoHair.measure), with the cut's settings.

    godot --headless --path . res://tools/character/face_survey/hair_library_looks.tscn -- --out=<dir> --count=200 --short=200
    for turn in 45 -45; do                             # the front view comes with each: one is kept
      godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --looks=<dir>/looks.json \
          --out=<dir>/turn_$turn --turn=$turn --light=day --view=0.5 --size=1024
    done
    # <dir>/tiles/<name>_y0.png, <name>_y45.png, <name>_y-45.png: the front and the two turned views, renamed
    ls <dir>/tiles/*.png > tiles.txt
    godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --list=tiles.txt --out=m.json --only=hair
    python3 pack_hair_library.py <dir>/cuts.txt m.json [--out assets/_universe/characters/human/hair_library.json]

A tile is <name>_y<yaw>.png; cuts.txt has "<name> <female 0|1> <cut bytes, hex>". Only our renders' numbers are
kept: no person's data.
"""
import argparse
import json
import os
import re
import sys

import numpy as np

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
        entry = entries.setdefault(who, {"cut": cuts[who][1], "female": cuts[who][0], "views": {}})
        entry["views"][yaw] = {f: round(float(shape[f]), 4) for f in FEATURES if f in shape}
    # Only cuts seen from the front, and at least one side.
    kept = [e for e in entries.values() if "0" in e["views"] and len(e["views"]) >= 2]
    turns = [e["views"]["45"]["turn"] for e in kept if "45" in e["views"]]
    spread = {}
    for f in FEATURES:
        values = [v[f] for e in kept for v in e["views"].values() if f in v and not (f == "coherence" and v[f] < 0)]
        spread[f] = round(float(np.std(values)), 4) if values else 1.0
    library = {
        "_doc": "Our renders of the hair cuts CharacterAppearance.random() draws and of short cuts drawn evenly "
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
