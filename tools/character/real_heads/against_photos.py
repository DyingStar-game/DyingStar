"""The means of each origin and sex, 256 people's, beside FFHQ's thousands of photos (README.md: a check, the means are not set on it).

    python against_photos.py <random_shapes.json> <random series> <people series> [means.json]

<random_shapes.json>: looks.tscn --random=<seed>:2000; its series and that of the 256 people (features.py's): photo_pairs.tscn
--bare --front --rise=5, with landmarks.py's lm.npz. FFHQ: survey/adults_lm.npz (landmarks.py) and ethnicity.npz.

Landmarks do not say the same of a photo and of a drawing: what the detector adds to ours is read on the 256 people, drawn and
photographed; so is the height a photo was taken from; and how a nearer camera changes a face is worked out in 3D. What is left
between our random faces and the photos' is then told in the photos' own ways to differ, and the smallest change of the means
that takes it off is looked for, along the keys as real heads vary along them: what all share, what a sex shares, then each group.

Prints the gap before and after, in deviations of the photos; writes, where asked, what would have to be added to the means (population.py
takes it).
"""
import json
import os
import sys

import numpy as np

import ava_heads as ava
import head
from ava_common import load_ply
from marks import OnOurHead, measures, spread, together
from people import People
from population import GROUPS, PATH

FFHQ = os.path.expanduser("~/datasets/ffhq/survey")
RISE = 5.0                # degrees over the face our series is drawn from: about where FFHQ's photographers stood
GROUP = {0: 1, 1: 3, 2: 0, 3: 2, 4: 6, 5: 5}   # our main origin (5: any South Asian one) -> FairFace's group
CELLS = [(g, m) for g in GROUPS.values() for m in (0, 1)]
YEARS = np.array([1.5, 6, 15, 25, 35, 45, 55, 65, 75])  # FairFace's age bands
WAYS = 16                 # how many of the photos' ways to differ are looked at
UNSURE = 0.35             # what the comparison itself may be off by, in deviations
ALL, SEX, OWN = 0.35, 0.25, 0.3   # how far the means may move: all together, a sex, one group (deviations of the keys)
SKIN_MARKS = 468


def score(z, *names):
    known = [str(n) for n in z["blendshape_names"]]
    return np.mean([z["scores"][:, known.index(n)] for n in names], 0)


def smile(z):
    return score(z, "mouthSmileLeft", "mouthSmileRight")


def near(yaw, pitch, at):
    return 1 / (1 + (yaw / 8) ** 2 + ((pitch - at) / 8) ** 2)


class Ava:
    """The 256 people's photos: the camera's height and distance to each head."""

    def __init__(self, people, targets):
        self.lm = dict(np.load(head.work("photos.npz"), allow_pickle=True))
        z = np.load(head.work("heads.npz"))
        opened, front = z["opened"].astype(float), z["front"]
        self.person, up, far = [], [], []
        for path in self.lm["paths"]:
            person, frame, meta = ava.picture(str(path))
            n = people.who.index(person)
            pose, t = np.array(meta["head_pose"][frame]), np.array(meta["cameras"]["front"]["T"])
            camera = pose[:, :3].T @ (-t[:3, :3].T @ t[:3, 3] - pose[:, 3])
            far.append(np.linalg.norm(camera))
            r, s = head.rigid(load_ply(f"{os.path.dirname(str(path))}/{frame}.ply")[front], opened[n][front])
            r2, k, s2 = head.similarity(people.captured[n][people.seen], (people.bases[n] + targets[n])[people.seen], True)
            at = k * (r2 @ (r @ camera + s)) + s2 - head.MIDDLE - [0, 0, 60]
            up.append(np.degrees(np.arctan2(at[1], at[2])))
            self.person.append(n)
        self.person, self.distance = np.array(self.person), np.mean(far)
        self.yaw, self.pitch = head.euler(self.lm["matrices"])
        up = np.array(up)
        self.read = np.linalg.lstsq(np.c_[np.ones(len(up)), up], self.pitch, rcond=None)[0]
        print("a photo taken from h degrees over a face reads %.2f + %.2f h; Ava's from %.0f mm" % (*self.read, self.distance))


def photos(at):
    """FFHQ's adults, neutral, facing the camera, whose group and sex are read surely."""
    lm = dict(np.load(FFHQ + "/adults_lm.npz", allow_pickle=True))
    who = np.load(FFHQ + "/ethnicity.npz", allow_pickle=True)
    yaw, pitch = head.euler(lm["matrices"])
    group, years, grin, jaw = who["groups"].argmax(1), (who["ages"] * YEARS).sum(1), smile(lm), score(lm, "jawOpen")
    k = (abs(yaw) < 12) & (abs(pitch - at) < 12) & (jaw < 0.05) & (grin < 0.25) & (who["groups"].max(1) > 0.5) \
        & (abs(who["sexes"][:, 0] - 0.5) > 0.3) & (years > 18) & np.isin(group, list(GROUPS.values()))
    return {"points": lm["points"][k], "yaw": yaw[k], "pitch": pitch[k], "smile": grin[k], "jaw": jaw[k], "group": group[k],
            "male": who["sexes"][k, 0] > 0.5, "years": years[k]}


def random_faces(shapes, series):
    lm = dict(np.load(os.path.join(series, "lm.npz"), allow_pickle=True))
    who = [os.path.basename(str(p)).replace("_front.png", "") for p in lm["paths"]]
    told = [shapes[w] for w in who]
    return {"points": lm["points"], "group": np.array([GROUP[min(int(t["origin"]), 5)] for t in told]),
            "male": np.array([not t["female"] for t in told]), "years": np.array([t["years"] for t in told]),
            "sliders": [t["sliders"] for t in told]}


def told(faces, more=()):
    """One column per group and sex, age and its square for each sex, and [more]."""
    old = (faces["years"] - 35) / 15
    cells = [(faces["group"] == g) & (faces["male"] == m) for g, m in CELLS]
    return np.stack([c.astype(float) for c in cells] + [old, old ** 2, old * faces["male"], old ** 2 * faces["male"]] + list(more), 1)


class Shape:
    """Landmarks as shapes: laid on one another whatever their place, size and turn, both sides alike."""

    def __init__(self, points):
        c = self._centred(points)
        ref = c.mean(0)
        for _ in range(4):
            ref = self._turned(c, ref).mean(0)
            ref /= np.sqrt((abs(ref) ** 2).sum())
        self.ref = ref * np.exp(-1j * np.angle(ref[263] + ref[362] - ref[33] - ref[133]))
        self.mirror = np.load(head.work("marks_mean.npz"))["mirror"]

    @staticmethod
    def _centred(points):
        c = points[:, :SKIN_MARKS, 0].astype(float) + 1j * points[:, :SKIN_MARKS, 1]
        c = c - c.mean(1, keepdims=True)
        return c / np.sqrt((abs(c) ** 2).sum(1, keepdims=True))

    @staticmethod
    def _turned(c, ref):
        a = (np.conj(c) * ref).sum(1, keepdims=True)
        return c * a / abs(a)

    def of(self, points):
        c = self._turned(self._centred(points), self.ref)
        c = (c - np.conj(c[:, self.mirror])) / 2
        return np.concatenate([c.real, c.imag], 1)


def weighed(x, y, w):
    return np.linalg.lstsq(x * w[:, None], y * w[:, None], rcond=None)[0]


def detector(people, known, shape, series, at):
    """What the detector reads on our drawings of the people less what it reads on their photos, per cell."""
    lm = dict(np.load(os.path.join(series, "lm.npz"), allow_pickle=True))
    ours = {os.path.basename(str(p)).replace("_front.png", ""): i for i, p in enumerate(lm["paths"])}
    k = [ours[people.who[n]] for n in known.person]
    gap = shape.of(lm["points"])[k] - shape.of(known.lm["points"][..., :2] * ava.SIZE)
    grin, jaw, tilt = smile(known.lm), score(known.lm, "jawOpen"), known.pitch - at
    w = 1 / (1 + (known.yaw / 8) ** 2 + (tilt / 8) ** 2 + (grin / 0.2) ** 2)
    x = np.c_[np.ones(len(gap)), known.yaw, tilt, known.yaw ** 2, tilt ** 2, grin, jaw]
    c = weighed(x, gap, w)
    left, out = gap - x @ c, []
    for g, m in CELLS:
        k = (people.group[known.person] == g) & (people.male[known.person] == m)
        n = k.sum() / 2
        out.append(c[0] + ((left[k] * w[k, None]).sum(0) / w[k].sum() * n / (n + 6) if n else 0))
    return np.array(out)


def main():
    with open(sys.argv[1]) as f:
        shapes = json.load(f)["people"]
    with open(PATH) as f:
        population = json.load(f)
    people = People(head.Face())
    known = Ava(people, np.load(head.work("targets_photos.npz"))["targets"].astype(float))
    at = known.read[0] + known.read[1] * RISE
    real, ours = photos(at), random_faces(shapes, sys.argv[2])
    print("%d photos, %d of ours" % (len(real["points"]), len(ours["points"])))
    shape = Shape(ours["points"])
    a, b = shape.of(ours["points"]), shape.of(real["points"])
    # The photos at 35 years, seen as ours are, without a smile.
    tilt = real["pitch"] - at
    view = [real["yaw"], tilt, real["yaw"] ** 2, tilt ** 2, real["smile"], real["jaw"]]
    seen, x = near(real["yaw"], real["pitch"], at), told(real, view)
    c = weighed(x, b, seen)
    left, theirs = b - x @ c, c[:len(CELLS)]
    # Ours, and how the landmarks follow the keys.
    keys = population["keys"][1:population["both_sides"]]
    x = np.c_[told(ours), [[s.get(k, 0.0) for k in keys] for s in ours["sliders"]]]
    c = np.linalg.solve(x.T @ x + np.diag(np.r_[np.full(16, 1e-3), np.full(len(keys), 5.0)]), x.T @ a)
    follow = c[16:]
    name = {g: n for n, g in GROUPS.items()}
    means = np.array([population["means"][name[g]]["male" if m else "female"][1:len(keys) + 1] for g, m in CELLS])
    mine = c[:len(CELLS)] + means @ follow
    # What a nearer camera does: how much of it the photos show is looked for with the rest.
    places, heads = OnOurHead(people.head), people.bases + np.load(head.work("clean.npz"))["fields"]
    distance = (shape.of(places.drawn(heads)) - shape.of(places.drawn(heads, known.distance))).mean(0)
    k = (abs(real["yaw"]) < 7) & (abs(tilt) < 7)
    _, size, ways = np.linalg.svd(left[k] - left[k].mean(0), full_matrices=False)
    ways = ways[:WAYS] / (size[:WAYS, None] / np.sqrt(k.sum()))
    gap = (mine - theirs - detector(people, known, shape, sys.argv[3], at)) @ ways.T
    nearer = distance @ ways.T
    root = np.array([r + [0.0] * (len(population["spread"]) - len(r)) for r in population["spread"]])
    root = np.linalg.cholesky((root @ root.T)[:len(keys), :len(keys)])
    shown = root.T @ follow @ ways.T
    many = [seen[(real["group"] == g) & (real["male"] == m)].sum() for g, m in CELLS]
    own = [np.sqrt(OWN ** 2 + 1 / (((people.group == g) & (people.male == m)).sum() + 4)) for g, m in CELLS]
    n, rows, right = len(keys), [], []
    for i, (_, m) in enumerate(CELLS):
        row = np.zeros((WAYS, n * (2 + len(CELLS)) + 1))
        row[:, :n], row[:, n:2 * n], row[:, (2 + i) * n:(3 + i) * n] = shown.T * ALL, shown.T * SEX * (1 if m else -1), shown.T * own[i]
        row[:, -1] = nearer
        noise = np.sqrt(1 / many[i] + UNSURE ** 2)
        rows.append(row / noise)
        right.append(-gap[i] / noise)
    held = np.eye(rows[0].shape[1])
    held[-1, -1] = 50  # the photos' distance: about 1.4 m, whatever the rest
    y = np.linalg.lstsq(np.concatenate(rows + [held]), np.concatenate(right + [np.r_[np.zeros(len(held) - 1), 0.6 * 50]]), rcond=None)[0]
    add = np.array([root @ (ALL * y[:n] + SEX * (1 if m else -1) * y[n:2 * n] + own[i] * y[(2 + i) * n:(3 + i) * n])
                    for i, (_, m) in enumerate(CELLS)])
    for label, g in (("before", gap + y[-1] * nearer), ("after", gap + y[-1] * nearer + add @ follow @ ways.T)):
        print("%-7s the means are off by (deviations, women then men of %s): %s" % (
            label, ", ".join(GROUPS), " ".join("%.2f" % v for v in np.sqrt((g ** 2).mean(1)))))
    of = [np.stack(list(measures(f["points"]).values()), 1) for f in (ours, real)]
    s, r = spread(of[0], told(ours))
    s2, r2 = spread(of[1][k], told(real, view)[k])
    print("random faces' measures vary %.2f times as the photos' (median); their correlations are %.3f apart" % (
        np.median(s / s2), together(r, r2)))
    if len(sys.argv) > 4:
        out = {}
        for (g, m), v in zip(CELLS, add):
            out.setdefault(name[g], {})["male" if m else "female"] = [0.0] + [round(float(q), 3) for q in v] \
                + [0.0] * (len(population["keys"]) - 1 - len(keys))
        with open(sys.argv[4], "w") as f:
            json.dump({"means": out}, f)


if __name__ == "__main__":
    main()
