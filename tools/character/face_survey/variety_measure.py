#!/usr/bin/env python3
"""How varied our random faces are beside real ones, measure by measure, and whether their measures go together as real faces'
do. Never per person: spreads over groups.

    python variety_measure.py <origin> <renders' landmarks.npz>... [--tight 5] [--ffhq ~/datasets/ffhq]

<origin>: european, african or east_asian (survey/<origin>.tsv, ethnicity.py's). The renders are photo_pairs.tscn's
random faces of that origin (--random=<first seed>:<count>:<origin index> --bare --view=0.30, as the photos are
framed), their landmarks landmarks.py's, written beside the renders' folder (<dir>.npz for <dir>/faces.tsv). Several
runs are shown side by side: the same seeds before and after a change.

Per sex and measure (age_measure.py's, and a few more; every length over the distance between the pupils), with the
age's trend taken off both: our spread over the photos' (1 = as varied as real faces), and the gap of our mean to
theirs in the photos' standard deviations. Last, how far apart the measures' correlations are (rms over their pairs), beside
what as many photos drawn at random are from all of them, by chance: a wide jaw should come with the nose it goes with.

A photo's measures also move with the head's pose and the mouth's state, which our renders do not have: --tight N
keeps the photos whose head is within N degrees of the front and whose mouth is shut and unsmiling. On Europeans
(2026-12-11, 238 men at 5 degrees) the skull's proportions then spread 0.8-0.9 as much as the photos', the lips'
thickness 0.55, the eyes' opening 0.45: what the bank's 50 FLAME directions do not carry.

Needs numpy: run with the MediaPipe venv.
"""
import argparse
import os

import numpy as np

from age_measure import measures as proportions


def measures(points):
    """age_measure's, and a few more: (n, 478, 3) MediaPipe landmarks -> {name: per-face value}."""
    out = proportions(points)
    iod = np.linalg.norm(points[:, 468, :2] - points[:, 473, :2], axis=1)
    level = points[:, 473, :2] - points[:, 468, :2]
    angle = -np.arctan2(level[:, 1], level[:, 0])
    c, s = np.cos(angle)[:, None], np.sin(angle)[:, None]
    x = points[:, :, 0] * c - points[:, :, 1] * s
    y = points[:, :, 0] * s + points[:, :, 1] * c
    out["inner eyes"] = np.abs(x[:, 133] - x[:, 362]) / iod
    out["face height"] = (y[:, 152] - y[:, 10]) / iod
    out["gonion width"] = np.abs(x[:, 58] - x[:, 288]) / iod
    out["cheek width"] = np.abs(x[:, 123] - x[:, 352]) / iod
    out["eye slant"] = ((y[:, 133] - y[:, 33]) + (y[:, 362] - y[:, 263])) / 2 / iod
    out["brow width"] = (np.abs(x[:, 70] - x[:, 107]) + np.abs(x[:, 300] - x[:, 336])) / 2 / iod
    out["lips height"] = (y[:, 17] - y[:, 0]) / iod
    return out


def trend(age):
    """The columns a measure's age trend is fitted on."""
    return np.c_[np.ones(len(age)), age, age ** 2]


def photos(root, origin, tight):
    """FFHQ's neutral front adults of an origin: (measures, female, age)."""
    stored = np.load(os.path.join(root, "survey/adults_lm.npz"), allow_pickle=True)
    keep = {int(line) for line in open(os.path.join(root, "keep_neutral.txt")) if line.strip()}
    rows = {}
    for line in open(os.path.join(root, "survey/%s.tsv" % origin)):
        cols = line.rstrip("\n").split("\t")
        rows[int(os.path.basename(cols[0]).split(".")[0])] = (cols[1] == "1", float(cols[2]))
    ids = np.array([int(os.path.basename(str(p)).split(".")[0]) for p in stored["paths"]])
    kept = np.array([i in keep and i in rows for i in ids])
    if tight > 0.0:
        matrix = stored["matrices"]
        yaw = np.degrees(np.arctan2(matrix[:, 0, 2], matrix[:, 2, 2]))
        pitch = np.degrees(np.arcsin(np.clip(-matrix[:, 1, 2], -1.0, 1.0)))
        names = list(stored["blendshape_names"])
        scores = stored["scores"]
        smile = (scores[:, names.index("mouthSmileLeft")] + scores[:, names.index("mouthSmileRight")]) / 2
        kept &= (np.abs(yaw) < tight) & (np.abs(pitch - np.median(pitch[kept])) < tight)
        kept &= (scores[:, names.index("jawOpen")] < 0.03) & (smile < 0.1)
    female = np.array([rows[i][0] for i in ids[kept]])
    age = np.array([rows[i][1] for i in ids[kept]])
    return measures(stored["points"][kept].astype(np.float64)), female, age


def renders(path):
    """A run's faces: (measures, female, age), from its landmarks and the faces.tsv of its folder."""
    stored = np.load(path, allow_pickle=True)
    who = {}
    for line in open(os.path.join(os.path.splitext(path)[0], "faces.tsv")):
        cols = line.split("\t")
        who[cols[0]] = (cols[1] == "1", float(cols[2]))
    names = [os.path.basename(str(p)).replace("_front.png", "") for p in stored["paths"]]
    return (measures(stored["points"].astype(np.float64)), np.array([who[n][0] for n in names]),
            np.array([who[n][1] for n in names]))


def together(ours, theirs):
    """How far apart the correlations of two sets of measures (people, measures) are."""
    pairs = np.triu_indices(ours.shape[1], 1)
    return np.sqrt(((np.corrcoef(ours.T) - np.corrcoef(theirs.T))[pairs] ** 2).mean())


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("origin")
    parser.add_argument("landmarks", nargs="+")
    parser.add_argument("--tight", type=float, default=0.0)
    parser.add_argument("--ffhq", default=os.path.expanduser("~/datasets/ffhq"))
    args = parser.parse_args()
    ref, ref_female, ref_age = photos(args.ffhq, args.origin, args.tight)
    runs = [(os.path.splitext(os.path.basename(p))[0],) + renders(p) for p in args.landmarks]
    for female, label in ((False, "MEN"), (True, "WOMEN")):
        group = ref_female == female
        print("\n%s %s: %d photos; %s" % (args.origin, label, group.sum(),
                ", ".join("%s %d" % (name, (f == female).sum()) for name, _, f, _ in runs)))
        print("%-14s %8s | %s" % ("", "photos", " | ".join("%-13s" % (name[:6] + " sd, gap") for name, *_ in runs)))
        ratios, left, theirs = {name: [] for name, *_ in runs}, {name: [] for name, *_ in runs}, []
        for key in ref:
            coef = np.linalg.lstsq(trend(ref_age[group]), ref[key][group], rcond=None)[0]
            theirs.append(ref[key][group] - trend(ref_age[group]) @ coef)
            spread = theirs[-1].std()
            row = "%-14s %8.4f" % (key, spread)
            for name, mine, f, age in runs:
                own = f == female
                values = mine[key][own]
                flat = values - trend(age[own]) @ np.linalg.lstsq(trend(age[own]), values, rcond=None)[0]
                ratios[name].append(flat.std() / spread)
                left[name].append(flat)
                row += " | %5.2f %+6.2f" % (flat.std() / spread, (values - trend(age[own]) @ coef).mean() / spread)
            print(row)
        print("%-14s %8s" % ("median", "") + "".join(" | %5.2f       " % np.median(ratios[name]) for name, *_ in runs))
        theirs, dice, apart = np.array(theirs).T, np.random.default_rng(1), []
        for name, *_ in runs:
            ours = np.array(left[name]).T
            some = [theirs[dice.choice(len(theirs), min(len(ours), len(theirs)), False)] for _ in range(20)]
            apart.append(" | %5.2f (%.2f) " % (together(ours, theirs), np.mean([together(s, theirs) for s in some])))
        print("%-14s %8s" % ("correlations", "") + "".join(apart))


if __name__ == "__main__":
    main()
