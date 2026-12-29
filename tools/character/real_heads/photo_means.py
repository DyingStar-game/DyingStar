"""The mean face of each sex and origin as thousands of photos show it -> what population.py adds to that of the 256 people.

    python photo_means.py <people> <photos> <labels.npz> <means.json>
    python photo_means.py --told <means.json> <former means.json|none> <fits.f32> <marks.f32> <out.f32>

The 256 people are few: nine African men, two Hispanic, one from the Middle East. And volunteers of one town are not everybody: their mouths
and the lower half of the men's faces are wider than those of FFHQ's thousands, seen by the same detector.

<people>, <photos>: "<marks.f32>,<fits>,<views.tsv>": who they show and their landmarks (../face_survey/shape_crops.py), what these say of
each face (shape_marks.tscn's folder), the photos' names (david.py's). <labels.npz>: what is known of FFHQ's photos (look_crops.py).

A photo's landmarks tell a face with a doubt: they are most sure of what the eyes, the nose and the mouth show, and least of a jaw. Its
word here is weighed by it, in the ways the law of faces is told by (population.law_root); so is how much people differ. Only faces at rest
and from the front are asked. What a detector reads otherwise than it is on any photo is read on the 256 people, whose heads are known, and
taken off; what a made-up eye or a beard adds, told apart from the face. (Told by drawings of ours beside photos, until 2026-12-26, the
means went the other way: a detector does not read the two alike.)

Half of it is believed (BELIEVED): the 256 people are seen in 3D and few, the photos are thousands and flat, and what an everyday photo has
that theirs have not, a camera, a light, an angle, may pass for a shape. Prints how well what four fifths of the photos tell tells the last
fifth, by how far a group may stand from the others (OWN), and the widths it changes.

--told: the fits of photos (shape_marks.tscn's rows, or shape_relief.py tell's) as they are once told from these means and not from the former:
what is told of a face keeps its word, only what it does not tell goes with the mean. Exact, and a minute where the fits take an hour.
"""
import json
import os
import sys

import numpy as np

import head
import population

WHO, MARKS = 9, 478         # marks.f32: the number, then a man or not, the years, the seven groups' odds, the landmarks
GROUPS = {"European": (0,), "African": (1,), "Hispanic": (2,), "East Asian": (3, 4), "South Asian": (5,), "Middle Eastern": (6,)}
WOMAN, MAN, ORIGINS_WEIGHT = 0.03, 0.97, 0.9   # what PhotoTraits.blank makes of a sex and of an origin: a little of the others too
REST, FRONT = 0.3, 0.12     # how much a face may smile, and be turned (the nose's tip off the eyes' middle, over their distance)
MADE_UP, BEARD = 14, 10     # labels.npz's columns
# How far a mean may stand from the 256 people's (deviations of people, each way): a sex's; a group's own beside it; what 15 years do; and
# what a made-up eye or a beard may seem to do to it.
ALL, OWN, AGED, ASIDE = 1.0, 0.3, 0.15, 0.25
BELIEVED = 0.5
FOLDS = 5
WIDTHS = {"cheekbones": (234, 454), "jaw's corners": (172, 397), "chin": (149, 378), "mouth": (61, 291), "nose": (129, 358)}


def rows_of(folder, ways):
    """The fits of a folder, or of a file: number, usual weights, ways from it, how surely, smiles."""
    paths = [folder] if os.path.isfile(folder) else [os.path.join(folder, f) for f in sorted(os.listdir(folder)) if f.startswith("fit_")]
    return [np.memmap(path, np.float32, "r").reshape(-1, 1 + ways * (ways + 2) + 2) for path in paths]


def marks_of(path):
    return {int(r[0]): r[1:] for r in np.fromfile(path, np.float32).reshape(-1, 1 + WHO + MARKS * 3)}


def turned(points):
    left, right = points[33, 0], points[263, 0]
    return (points[1, 0] - (left + right) / 2) / max(abs(right - left), 1e-6)


class Told:
    """What photos at rest and from the front say of their faces: per photo who it shows, how much of each way it tells (ways, ways) and
    that times how far the face is from the usual one."""

    def __init__(self, photos, ways, keep=lambda name: True):
        marks, fits, views = photos.split(",")
        with open(views) as f:
            names = [line.split("\t")[0] for line in f]
        known = marks_of(marks)
        self.names, self.who, self.usual, tells, told = [], [], [], [], []
        for part in rows_of(fits, ways):
            for i in np.flatnonzero(np.asarray(part[:, -2:]).sum(1) < REST):
                number = int(part[i, 0])
                who = known[number]
                if not keep(names[number]) or abs(turned(who[WHO:].reshape(MARKS, 3))) > FRONT:
                    continue
                row = np.asarray(part[i], float)
                sure = row[1 + 2 * ways:-2].reshape(ways, ways)
                tells.append((np.eye(ways) - np.linalg.inv((sure + sure.T) / 2)).astype(np.float32))
                told.append(row[1 + ways:1 + 2 * ways])
                self.usual.append(row[1:1 + ways])
                self.names.append(names[number])
                self.who.append(who[:WHO])
        self.who, self.usual, self.tells, self.told = (np.array(of) for of in (self.who, self.usual, tells, told))
        self.male, self.old = self.who[:, 0] > 0.5, (self.who[:, 1] - 35) / 15
        odds = np.stack([self.who[:, [2 + g for g in groups]].sum(1) for groups in GROUPS.values()], 1)
        self.groups = odds / odds.sum(1, keepdims=True)

    def less(self, true):
        """What is told once the faces are known to stand at [true] from the usual one."""
        return self.told - np.einsum("nij,nj->ni", self.tells, true)


def asked(z, told, k):
    """The normal equations of the shifts each column of z adds, over the photos k."""
    n, ways = z.shape[1], told.told.shape[1]
    square = np.einsum("na,nb,nij->aibj", z[k], z[k], told.tells[k], optimize=True).reshape(n * ways, n * ways)
    return square, (z[k].T @ told.off[k]).ravel()


def shifts(z, told, k, may):
    square, right = asked(z, told, k)
    ways = told.told.shape[1]
    return np.linalg.solve(square + np.diag(np.repeat(1 / np.square(may), ways)), right).reshape(len(may), ways)


def column(told, aside, own):
    """What a photo's face is told by, and how far each may go: its sex (all of these are of one), its group, its years, what is aside."""
    return np.c_[np.ones(len(told.male)), told.groups, told.old, aside], np.r_[ALL, np.full(len(GROUPS), own), AGED, ASIDE]


def true_ways(told, root):
    """The ways of the 256 people from the usual face of their kind."""
    from people import People
    people, amounts = People(head.Face()), np.load(head.work("keys.npz"))["amounts"][:, 1:].astype(float)
    of = [people.who.index(name.split("_")[0]) for name in told.names]
    return (amounts[of] - told.usual) @ np.linalg.inv(root).T


def law_of(path):
    with open(path) as f:
        return json.load(f)


def usual(law, who):
    """The weights of the usual face of people like who (marks.f32's), as a photo of one begins with it (PhotoTraits.blank)."""
    odds, man = np.array([who[[2 + g for g in groups]].sum() for groups in GROUPS.values()]), MAN if who[0] > 0.5 else WOMAN
    odds = odds / odds.sum() * ORIGINS_WEIGHT + (1 - ORIGINS_WEIGHT) / len(odds)
    means = np.array([[law["means"][name][sex] for name in GROUPS] for sex in ("female", "male")])
    aged = np.array([law["per_15_years"][sex] for sex in ("female", "male")])
    both = np.tensordot(odds, means, (0, 1)) + (np.clip(who[1], 18, 80) - law["mean_age"]) / 15 * aged
    return ((1 - man) * both[0] + man * both[1])[1:]


def main():
    root = population.law_root()
    ways, alike = len(root), law_of(population.PATH)["both_sides"] - 1
    people = Told(sys.argv[1], ways, lambda name: "front" in name)
    people.off = people.less(true_ways(people, root))
    photos = Told(sys.argv[2], ways)
    with np.load(sys.argv[3]) as z:
        at = {int(np.ravel(i)[0]): k for k, i in enumerate(z["ids"])}
        labels = z["y"][[at[int(name)] for name in photos.names]]
    keys = np.load(head.work("keys.npz"))["fields"].astype(float)
    corner, bary = (np.load(head.work("reader/corr.npz"))[k] for k in ("vertices", "bary"))
    moves = np.tensordot(root.T, (keys[1:, head.Face().local[corner]] * bary[None, ..., None]).sum(2), 1)
    out = {"means": {name: {} for name in GROUPS}, "per_15_years": {}}
    for male, sex in ((True, "male"), (False, "female")):
        k = people.male == male
        bias = shifts(np.c_[np.ones(k.sum())], _of(people, k), slice(None), [ALL])[0]
        mine = _of(photos, photos.male == male)
        mine.off = mine.told - mine.tells @ bias
        aside = np.clip(labels[photos.male == male, BEARD if male else MADE_UP], 0, 1)
        fold = np.random.default_rng(3).permutation(len(aside)) % FOLDS
        for own in (0.05, OWN, 0.6):
            gain = 0.0
            for f in range(FOLDS):
                z, may = column(mine, aside, own)
                made, (square, right) = shifts(z, mine, fold != f, may).ravel(), asked(z, mine, fold == f)
                gain += made @ right - made @ square @ made / 2
            print("%-6s %d photos, a group %.2f from the others at most: the others' faces are told better by %.4f a photo" % (
                sex, len(aside), own, gain / len(aside)))
        z, may = column(mine, aside, OWN)
        made = shifts(z, mine, slice(None), may) * BELIEVED
        made[:, alike:] = 0  # (a mean face has two sides alike)
        for g, name in enumerate(GROUPS):
            shift = made[0] + made[1 + g]
            out["means"][name][sex] = [0.0] + [round(float(v), 4) for v in root @ shift]
            moved = np.tensordot(shift, moves, 1)
            print("  %-15s %-6s (%4d) %.2f of a deviation each way; mm wider: %s" % (name, sex, round(mine.groups[:, g].sum()), np.sqrt(
                (shift[:alike] ** 2).mean()), ", ".join("%s %+.1f" % (n, moved[j, 0] - moved[i, 0]) for n, (i, j) in WIDTHS.items())))
        out["per_15_years"][sex] = [0.0] + [round(float(v), 4) for v in root @ made[1 + len(GROUPS)]]
    with open(sys.argv[4], "w") as f:
        json.dump(out, f)


def _of(told, k):
    """Of the photos told, those k."""
    out = object.__new__(Told)
    for name, value in vars(told).items():
        setattr(out, name, [n for n, kept in zip(value, k) if kept] if name == "names" else value[k])
    return out


def told_again(means, former, fits, marks, out):
    """The fits of photos whose usual face is moved."""
    root, law = population.law_root(), law_of(population.PATH)
    ways, back, known = len(root), np.linalg.inv(root), marks_of(marks)

    def moved(path):
        added = {"means": {}, "per_15_years": {}, "mean_age": law["mean_age"]}
        if path == "none":
            return None
        added.update(law_of(path))
        return added
    new, old = moved(means), moved(former)
    rows = np.concatenate([np.asarray(r) for r in rows_of(fits, ways)])
    for row in rows:
        who = known[int(row[0])]
        shift = usual(new, who) - (usual(old, who) if old else 0)
        sure = row[1 + 2 * ways:-2].reshape(ways, ways).astype(float)
        told = np.linalg.solve((sure + sure.T) / 2, back @ shift)  # (what of the shift is not told by the photo)
        row[1:1 + ways] += shift
        row[1 + ways:1 + 2 * ways] += told - back @ shift
    rows.tofile(out)
    print("%d photos told from the new means" % len(rows))


if __name__ == "__main__":
    if sys.argv[1] == "--told":
        told_again(*sys.argv[2:7])
    else:
        main()
