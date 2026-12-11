#!/usr/bin/env python3
"""What age and sex do to a face's proportions, on FFHQ's neutral front adults and on our plain faces: the numbers
HumanMacros.AGE_FEATURES are set on. Never per person: medians over groups.

    python age_measure.py <renders' landmarks.npz> [--ffhq ~/datasets/ffhq]

The renders are photo_pairs.tscn's plain faces, named <m|f><years>_<anything> (--plain="m30_2:0:30:2;f62_0:1:62:0;...",
--bare, --view=0.30, as the photos are framed), their landmarks landmarks.py's. FFHQ's are survey/adults_lm.npz, kept
to keep_neutral.txt, their sex and age Azure's labels (features/json).

Per sex, for each age of ours and the photos of the band around it: the gap of our median to theirs, then what age
does from the youngest band (theirs / ours), then women against men. All in the photos' standard deviations, every
length over the distance between the pupils.

Needs numpy: run with the MediaPipe venv.
"""
import argparse
import json
import os
import re

import numpy as np

# Years of ours -> the photos' band (years, both ends in).
BANDS = {30: (22, 38), 47: (40, 54), 62: (55, 69), 77: (66, 99)}


def measures(points):
    """(n, 478, 3) MediaPipe landmarks -> {name: per-face value over the distance between the pupils}; image y down."""
    iod = np.linalg.norm(points[:, 468, :2] - points[:, 473, :2], axis=1)
    level = points[:, 473, :2] - points[:, 468, :2]
    angle = -np.arctan2(level[:, 1], level[:, 0])
    c, s = np.cos(angle)[:, None], np.sin(angle)[:, None]
    x = points[:, :, 0] * c - points[:, :, 1] * s
    y = points[:, :, 0] * s + points[:, :, 1] * c

    def wide(a, b):
        return np.abs(x[:, a] - x[:, b]) / iod

    def high(a, b):
        return (y[:, b] - y[:, a]) / iod

    return {
        "face width": wide(454, 234), "jaw width": wide(397, 172), "jaw low width": wide(365, 136),
        "chin width": wide(377, 148), "eyes to chin": high(168, 152), "nose to chin": high(2, 152),
        "nose length": high(168, 2), "nose width": wide(294, 64), "philtrum": high(2, 0),
        "upper lip": high(0, 13), "lower lip": high(14, 17), "mouth width": wide(291, 61),
        "corners below": ((y[:, 61] + y[:, 291]) / 2 - (y[:, 13] + y[:, 14]) / 2) / iod,
        "eye opening": (high(159, 145) + high(386, 374)) / 2, "eye width": (wide(33, 133) + wide(362, 263)) / 2,
        "brow to eye": (high(105, 159) + high(334, 386)) / 2, "brow in/out": (high(107, 105) + high(336, 334)) / 2,
    }


def photos(root):
    """FFHQ's neutral front adults: (measures, age, male)."""
    stored = np.load(os.path.join(root, "survey/adults_lm.npz"), allow_pickle=True)
    keep = {int(line) for line in open(os.path.join(root, "keep_neutral.txt")) if line.strip()}
    ids = np.array([int(os.path.basename(str(p)).split(".")[0]) for p in stored["paths"]])
    kept = np.array([i in keep for i in ids])
    age, male = [], []
    for i in ids[kept]:
        label = json.load(open(os.path.join(root, "features/json/%05d.json" % i)))[0]["faceAttributes"]
        age.append(label["age"])
        male.append(label["gender"] == "male")
    return measures(stored["points"][kept].astype(np.float64)), np.array(age), np.array(male)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("landmarks")
    parser.add_argument("--ffhq", default=os.path.expanduser("~/datasets/ffhq"))
    args = parser.parse_args()
    ref, age, male = photos(args.ffhq)
    stored = np.load(args.landmarks, allow_pickle=True)
    ours = measures(stored["points"].astype(np.float64))
    names = [os.path.basename(str(p)) for p in stored["paths"]]
    is_man = np.array([n[0] == "m" for n in names])
    years = np.array([int(re.match(r"[mf](\d+)", n).group(1)) for n in names])
    keys = list(ref)
    head = "%-9s" % "" + " ".join("%9s" % k[:9] for k in keys)
    for man, label in ((True, "MEN"), (False, "WOMEN")):
        print("\n%s: gap to the photos of that sex and age (years, photos)\n%s" % (label, head))
        spread = {k: ref[k][male == man].std() for k in keys}
        rows = []
        for ours_years, (low, high) in BANDS.items():
            group = (male == man) & (age >= low) & (age <= high)
            mine = (is_man == man) & (years == ours_years)
            if not mine.any():
                continue
            theirs = {k: np.median(ref[k][group]) for k in keys}
            median = {k: np.median(ours[k][mine]) for k in keys}
            rows.append((ours_years, theirs, median))
            print("%-4d%5d" % (ours_years, group.sum()), " ".join("%9.2f" % ((median[k] - theirs[k]) / spread[k]) for k in keys))
        print("  what age does from %d: photos / ours" % rows[0][0])
        for ours_years, theirs, median in rows[1:]:
            print("%-9d" % ours_years, " ".join("%4.1f/%4.1f" % ((theirs[k] - rows[0][1][k]) / spread[k],
                    (median[k] - rows[0][2][k]) / spread[k]) for k in keys))
    print("\nWOMEN minus MEN at each age: photos / ours\n%s" % head)
    spread = {k: ref[k].std() for k in keys}
    for ours_years, (low, high) in BANDS.items():
        band = (age >= low) & (age <= high)
        mine = years == ours_years
        if not (mine & is_man).any() or not (mine & ~is_man).any():
            continue
        print("%-9d" % ours_years, " ".join("%4.1f/%4.1f" % (
                (np.median(ref[k][band & ~male]) - np.median(ref[k][band & male])) / spread[k],
                (np.median(ours[k][mine & ~is_man]) - np.median(ours[k][mine & is_man])) / spread[k]) for k in keys))


if __name__ == "__main__":
    main()
