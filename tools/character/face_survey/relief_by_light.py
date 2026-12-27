#!/usr/bin/env python3
"""How marked a skin is by how light it is: ours against photos of people of the same sex and age (ComplexionMaps.LINES_BY_TONE).

    python landmarks.py face_landmarker.task photos_lm.npz photos.txt   # photos of people of every skin and age
    python landmarks.py face_landmarker.task ours_lm.npz ours.txt       # our characters, drawn at 1 200 px or more
    python relief_by_light.py photos.tsv photos_lm.npz ours.tsv ours_lm.npz

photos.tsv and ours.tsv: "<path>\\t<female 0|1>\\t<years>". Unlike skin_texture_measure.py, which lays a character over its own photo,
they need not show the same people: few photos show a dark skin past forty.

A relief of 1.3 to 5 mm (lines, folds, bags) is told by the contrast it makes, over how light the skin round it is: the standard deviation
of what two blurs differ by in L*, over the mean L* of the cheeks and the forehead. On photos it grows by a tenth in ten years, is a
sixth less on women and a quarter more on a skin 10 L* darker, where shine shows it; those three lines are fitted, and what ours have
over them is told by how light they are. 1 = as marked as people of their sex, age and skin.

1 078 photos of FFHQ, hardly smiling (2026-12-27): with their lines as deep on every skin, ours past 38 had 0.71 of it on the fairest, 0.81
on the middle ones and 1.04 on the darkest.

Needs opencv (cv2) and numpy: run with the MediaPipe venv.
"""
import os
import sys

import cv2
import numpy as np

EYES = 240.0  # px between the irises, some 0.26 mm each
MM = EYES / 62.0
PATCH = 36
SIGMAS = (2.4, 4.8, 9.6)  # px: from 1.3 to 5 mm
# The middle of each patch: a landmark on either side of the face, then how far outwards and down from it (mm).
ZONES = {"forehead": (151, 151, 0, -4), "frown": (9, 9, 0, 0), "under the eye": (145, 374, -4, 9), "inner cheek": (50, 280, -6, -3),
         "fold beside the mouth": (203, 423, 2, 3), "mouth's corner": (61, 291, 7, 7), "upper lip": (164, 164, 0, 0)}
LIGHT = (50, 280, 151)
IRISES = (468, 473)
BINS = (0.0, 48.0, 53.0, 58.0, 62.0, 100.0)  # L*


def relief(path, points):
    """(the log of its contrast over the skin's light, that light in L*) of the face of a picture; None where it cannot be read."""
    image = cv2.imread(str(path))
    if image is None:
        return None
    p = points[:, :2] * image.shape[1::-1]
    scale = EYES / max(np.linalg.norm(p[IRISES[0]] - p[IRISES[1]]), 1e-3)
    image = cv2.resize(image, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA if scale < 1.0 else cv2.INTER_CUBIC)
    p = p * scale
    lab = cv2.cvtColor(image.astype(np.float32) / 255.0, cv2.COLOR_BGR2LAB)[:, :, 0]
    along = (p[IRISES[1]] - p[IRISES[0]]) / EYES
    down = np.array([-along[1], along[0]])
    reach = PATCH // 2 + int(3 * SIGMAS[-1])
    inside = slice(reach - PATCH // 2, reach + PATCH // 2)
    found = []
    for left, right, out, under in ZONES.values():
        for mark, way in ((left, -1.0), (right, 1.0)):
            x, y = (p[mark] + (along * way * out + down * under) * MM).astype(int) - reach
            if min(x, y) < 0 or y + 2 * reach > lab.shape[0] or x + 2 * reach > lab.shape[1]:
                continue
            blurred = [cv2.GaussianBlur(lab[y:y + 2 * reach, x:x + 2 * reach], (0, 0), s) for s in SIGMAS]
            found += [np.log(max((blurred[k] - blurred[k + 1])[inside, inside].std(), 1e-3)) for k in range(len(SIGMAS) - 1)]
    if not found:
        return None
    patches = [lab[int(p[i][1]) - 6:int(p[i][1]) + 6, int(p[i][0]) - 6:int(p[i][0]) + 6] for i in LIGHT]
    light = float(np.mean([c.mean() for c in patches if c.size]))
    return np.mean(found) - np.log(light), light


def people(table, landmarks):
    """[relief, light, female, years] of each picture of a table that could be read."""
    who = {}
    for line in open(table):
        cols = line.rstrip("\n").split("\t")
        if len(cols) >= 3:
            who[os.path.basename(cols[0])] = (float(cols[1] == "1"), float(cols[2]))
    z = np.load(landmarks, allow_pickle=True)
    out = []
    for path, points in zip(z["paths"], z["points"]):
        name = os.path.basename(str(path))
        got = relief(path, points) if name in who else None
        if got is not None:
            out.append((*got, *who[name]))
    return np.array(out)


def terms(rows):
    return np.c_[np.ones(len(rows)), (rows[:, 3] - 40.0) / 10.0, rows[:, 2] - 0.5, (rows[:, 1] - 60.0) / 10.0]


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    photos, ours = people(*sys.argv[1:3]), people(*sys.argv[3:5])
    line = np.linalg.lstsq(terms(photos), photos[:, 0], rcond=None)[0]
    print(f"{len(photos)} photos: {line[1]:+.3f} a decade, {line[2]:+.3f} on women, {line[3]:+.3f} for a skin 10 L* lighter (logarithms)")
    over = ours[:, 0] - terms(ours) @ line
    for low, high in zip(BINS[:-1], BINS[1:]):
        some = over[(ours[:, 1] >= low) & (ours[:, 1] < high)]
        if len(some) > 1:
            print(f"L* {low:3.0f} to {high:3.0f}, {len(some):3} of ours: {np.exp(some.mean()):.2f} of it "
                  f"(~{some.std() / np.sqrt(len(some)):.2f})")


if __name__ == "__main__":
    sys.exit(main())
