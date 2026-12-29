#!/usr/bin/env python3
"""How much texture skin has, scale by scale and zone by zone: ours beside the photos'. A skin that reads as smooth, or as
a video game's, is short of contrast at some scale (pores, blotches, folds): this says which, and where.

    python landmarks.py face_landmarker.task photos_lm.npz photos.txt          # the photos
    godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --list=photos.tsv --out=renders   # ours of the same faces
    python landmarks.py face_landmarker.task renders_lm.npz renders_front.txt  # their front views
    python skin_texture_measure.py photos_lm.npz renders_lm.npz [--people photos.tsv] [--channel L|a|b] [--rows]

Every picture is brought to EYES px between the irises (some 0.26 mm a pixel), then per zone (a patch of PATCH px on the
cheeks, the forehead, the chin, the nose) the standard deviation of what each of BANDS holds is taken in Lab: a band is the
difference of two blurs, named by the size of what shows in it. The table is the median over the people of each sex, ours
over the photos': 1 = as much texture as a photo, less = smoother. --people (photos.tsv: "<path>\\t<female 0|1>\\t<years>")
splits them by sex and tells the old from the young; renders are matched with photos by their name's first part
("00809_front.png" with "00809.png"), and only those in both are counted.

Compressed or soft photos lack the finest band (WebP keeps half of it): compare photos of 1024 px or more.
Needs opencv (cv2) and numpy: run with the MediaPipe venv.
"""
import argparse
import os
import sys

import cv2
import numpy as np

EYES = 240.0
PATCH = 52
SIGMAS = (1.2, 2.4, 4.8, 9.6, 19.2)  # px of the brought-to-size picture
BANDS = ("0.6-1.3", "1.3-2.5", "2.5-5", "5-10")  # mm
ZONES = {"forehead": (151, 9, 108), "cheek left": (50, 205, 118), "cheek right": (280, 425, 347), "chin": (199, 175, 200),
         "nose": (4, 5, 195)}
IRISES = (468, 473)
OLD = 45.0  # years


def textures(path, points, channel):
    """Per zone, the contrast of each band (Lab units); None where the picture cannot be read."""
    image = cv2.imread(str(path))
    if image is None:
        return None
    h, w = image.shape[:2]
    p = points[:, :2] * (w, h)
    scale = EYES / max(np.linalg.norm(p[IRISES[0]] - p[IRISES[1]]), 1e-3)
    size = (max(int(round(w * scale)), 1), max(int(round(h * scale)), 1))
    image = cv2.resize(image, size, interpolation=cv2.INTER_AREA if scale < 1.0 else cv2.INTER_CUBIC)
    p = points[:, :2] * size
    lab = cv2.cvtColor(image.astype(np.float32) / 255.0, cv2.COLOR_BGR2LAB)[:, :, "Lab".index(channel)]
    out = {}
    for zone, ids in ZONES.items():
        x, y = p[list(ids)].mean(0)
        reach = PATCH // 2 + int(3 * SIGMAS[-1])
        x0, y0 = int(x) - reach, int(y) - reach
        if x0 < 0 or y0 < 0 or x0 + 2 * reach > size[0] or y0 + 2 * reach > size[1]:
            out[zone] = [np.nan] * len(BANDS)
            continue
        around = lab[y0:y0 + 2 * reach, x0:x0 + 2 * reach]
        blurred = [cv2.GaussianBlur(around, (0, 0), s) for s in SIGMAS]
        inside = slice(reach - PATCH // 2, reach + PATCH // 2)
        out[zone] = [float((blurred[k] - blurred[k + 1])[inside, inside].std()) for k in range(len(BANDS))]
    return out


def read(landmarks, channel, wanted):
    """name -> its zones' textures, for the pictures whose name is in [wanted] (None: all)."""
    z = np.load(landmarks, allow_pickle=True)
    paths, points = z["paths"], z["points"]
    out = {}
    for i, path in enumerate(paths):
        name = os.path.splitext(os.path.basename(str(path)))[0].split("_")[0]
        if wanted is None or name in wanted:
            got = textures(path, points[i], channel)
            if got is not None:
                out[name] = got
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("photos")
    ap.add_argument("renders")
    ap.add_argument("--people", help="photos.tsv: path, female 0|1, years")
    ap.add_argument("--channel", default="L", choices=("L", "a", "b"))
    ap.add_argument("--rows", action="store_true", help="the photos' and ours' own values too")
    args = ap.parse_args()
    ours = read(args.renders, args.channel, None)
    photos = read(args.photos, args.channel, set(ours))
    names = sorted(set(ours) & set(photos))
    groups = {"all": names}
    if args.people:
        who = {}
        for line in open(args.people):
            cols = line.rstrip("\n").split("\t")
            if len(cols) >= 3:
                who[os.path.splitext(os.path.basename(cols[0]))[0]] = (cols[1] == "1", float(cols[2]))
        for label, female in (("women", True), ("men", False)):
            groups[label] = [n for n in names if n in who and who[n][0] == female]
            groups[f"{label} over {OLD:.0f}"] = [n for n in groups[label] if who[n][1] >= OLD]
    print(f"{len(names)} people, {args.channel}*; ours over the photos', by the size of what shows (mm)")
    print(f"{'':28}" + "".join(f"{b:>10}" for b in BANDS))
    for label, chosen in groups.items():
        if not chosen:
            continue
        for zone in ZONES:
            mine = np.nanmedian([ours[n][zone] for n in chosen], axis=0)
            real = np.nanmedian([photos[n][zone] for n in chosen], axis=0)
            print(f"{label + ' ' + str(len(chosen)):16}{zone:12}" + "".join(f"{v:10.2f}" for v in mine / np.maximum(real, 1e-6)))
            if args.rows:
                print(f"{'':16}{'  ours':12}" + "".join(f"{v:10.3f}" for v in mine))
                print(f"{'':16}{'  photos':12}" + "".join(f"{v:10.3f}" for v in real))


if __name__ == "__main__":
    sys.exit(main())
