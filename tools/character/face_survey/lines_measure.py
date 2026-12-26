#!/usr/bin/env python3
"""How marked a face's lines are at each age, zone by zone, on photos and on ours: what ComplexionMaps.LINES_MAN and LINES_WOMAN are
set on, with skin_texture_measure.py for the skin between them.

    python landmarks.py face_landmarker.task photos_lm.npz photos.txt     # the photos (their blend shapes tell who smiles)
    godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --looks=looks.json --front --bare --out=renders
    python landmarks.py face_landmarker.task renders_lm.npz renders.txt   # ours, of any people of those ages
    python lines_measure.py photos_lm.npz photos.tsv [renders_lm.npz renders.tsv]

The .tsv say who is who: "<path>\\t<female 0|1>\\t<years>". Every picture is brought to EYES px between the irises (some 0.26 mm a
pixel), then in each zone (a patch of 9 mm, both sides of the face) the standard deviation of the lightness (L*) each of three bands
holds is taken: 0.6 to 1.3 mm (fine lines), 1.3 to 2.5 and 2.5 to 5 (a fold and its shade). Photos of people who smile are left out: a
smile digs folds and crow's feet of its own. Medians by sex and age; ours over the photos' when both are given.

Two zones tell less than they seem: beside the eyes and at the temples photos have lashes, make-up and hair, bare heads none, so there it
is the growth with age that compares, not the level.

Needs opencv (cv2) and numpy: run with the MediaPipe venv.
"""
import argparse
import os
import sys

import cv2
import numpy as np

EYES = 240.0  # px between the irises
MM = EYES / 62.0  # px
PATCH = 36  # px
SIGMAS = (1.2, 2.4, 4.8, 9.6)  # px
IRISES = (468, 473)
NOSE_TIP = 1
TURNED = 0.12  # how far the nose's tip may be off the middle, over the distance between the irises
SMILES = 0.25  # the most a smile's blend shape may be
AGES = ((18, 24), (24, 28), (28, 33), (33, 38), (38, 45), (45, 55), (55, 75))
# A landmark on either side, and how far from it (mm outwards, mm down).
ZONES = {"crow's feet": (33, 263, 15, 6), "under the eye": (145, 374, -8, 11), "cheek": (50, 280, 0, 0), "nose to mouth": (203, 423, 2, 3),
         "mouth's corner": (61, 291, 7, 7), "frown": (9, 9, 0, 0), "forehead": (151, 151, 0, -4)}


def contrasts(path, points):
    """zones x bands of the face in [path] ([points]: its landmarks, 0..1), None when it is turned or cannot be read."""
    image = cv2.imread(path)
    if image is None:
        return None
    high, wide = image.shape[:2]
    p = points[:, :2] * (wide, high)
    apart = np.linalg.norm(p[IRISES[0]] - p[IRISES[1]])
    across = (p[IRISES[1]] - p[IRISES[0]]) / apart
    if abs((p[NOSE_TIP] - (p[IRISES[0]] + p[IRISES[1]]) / 2.0) @ across) / apart > TURNED:
        return None
    scale = EYES / apart
    image = cv2.resize(image, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA if scale < 1.0 else cv2.INTER_CUBIC)
    down = np.array([-across[1], across[0]])
    reach = PATCH // 2 + int(3 * SIGMAS[-1])
    inside = slice(reach - PATCH // 2, reach + PATCH // 2)
    out = np.full((len(ZONES), 2, len(SIGMAS) - 1), np.nan)
    for zone, (left, right, outwards, lower) in enumerate(ZONES.values()):
        for side, (mark, way) in enumerate(((left, -1.0), (right, 1.0))):
            x, y = (p[mark] * scale + (across * way * outwards + down * lower) * MM).astype(int) - reach
            if min(x, y) < 0 or y + 2 * reach > image.shape[0] or x + 2 * reach > image.shape[1]:
                continue
            around = image[y:y + 2 * reach, x:x + 2 * reach].astype(np.float32) / 255.0
            light = cv2.cvtColor(around, cv2.COLOR_BGR2LAB)[..., 0]
            blurred = [cv2.GaussianBlur(light, (0, 0), s) for s in SIGMAS]
            out[zone, side] = [(a - b)[inside, inside].std() for a, b in zip(blurred, blurred[1:])]
    return np.nanmean(out, axis=1)


def by_age(landmarks, people):
    """{(female, the youngest of the band): the median of its faces' contrasts}, and how many they are."""
    who = {}
    for line in open(people):
        path, female, years = line.rstrip("\n").split("\t")[:3]
        who[os.path.basename(path)] = (female == "1", float(years))
    z = np.load(landmarks, allow_pickle=True)
    names = [str(n) for n in z["blendshape_names"]] if "blendshape_names" in z else []
    smiles = z["scores"][:, [names.index("mouthSmileLeft"), names.index("mouthSmileRight")]].max(1) if names else np.zeros(len(z["paths"]))
    groups = {}
    for i, path in enumerate(z["paths"]):
        female, years = who.get(os.path.basename(str(path)), (False, -1.0))
        band = next((lo for lo, hi in AGES if lo <= years < hi), None)
        if band is None or smiles[i] > SMILES:
            continue
        got = contrasts(str(path), z["points"][i].astype(float))
        if got is not None:
            groups.setdefault((female, band), []).append(got)
    return {k: (np.nanmedian(v, axis=0), len(v)) for k, v in groups.items()}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("photos")
    ap.add_argument("people")
    ap.add_argument("renders", nargs="?")
    ap.add_argument("rendered", nargs="?")
    args = ap.parse_args()
    photos = by_age(args.photos, args.people)
    ours = by_age(args.renders, args.rendered) if args.renders else None
    print("L*, 0.6-1.3 / 1.3-2.5 / 2.5-5 mm" + ("" if ours is None else "; ours over the photos'"))
    for key in sorted(photos):
        if ours is not None and key not in ours:
            continue
        shown, count = photos[key] if ours is None else (ours[key][0] / photos[key][0], ours[key][1])
        print(f"{'women' if key[0] else 'men  '} from {key[1]} ({count})")
        for zone, bands in zip(ZONES, shown):
            print(f"    {zone:16}" + "".join(f"{v:7.2f}" for v in bands))


if __name__ == "__main__":
    sys.exit(main())
