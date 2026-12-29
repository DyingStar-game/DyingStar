"""The shape keys real faces are made of: the mean of the 256 heads over the plain bodies, then the ways they differ.

    python keys.py [targets.npz | targets_photos.npz | targets_relief.npz]      (the last by default)

-> keys.npz: names (Head_Real_00, the mean, worn whole; Head_Real_01.. the ways both sides share; Head_Uneven_01.. the lopsided ones),
fields (one deviation of people each, or more where peoples are far apart: REACH), eyes (how far each moves the two eyeballs), amounts (per
person, how much of each key makes them), forehead_* (what they miss of a sex's forehead); clean.npz: the people's own fields, as the keys
follow them; and people.json: those people told by the keys, for looks.tscn (their pictures are what features.py reads).

Only means and principal directions come out of here: nobody's face, nor anything of the size of a detail.
"""
import json
import os
import sys

import numpy as np

import head
import hidden
import lay
from edges import Edges
from hidden import fairly, told_of
from marks import OnOurHead, measures, spread
from metric import Metric
from people import GROUPS, People
from relief import Places
from skull import Skull

ALIKE, UNEVEN = 60, 8   # how many ways of each
SMOOTH = 0.03           # what is smoothed of a face as it is carried over the whole head: next to nothing, the ways do it
REACH = 4.0             # how far a slider goes, in its key's units (FacePopulation.RANGE): every people's mean, at any age, and
BEYOND = 2.5            # so many deviations of its people past it, are to be within


def cells(people):
    """For spreads within a group and a sex: one column each, and age."""
    age = (people.age - 35) / 15
    return np.c_[np.eye(2 * len(GROUPS))[people.group * 2 + people.male], age, age * people.male]


def cleaned(people, fields, skull):
    """The people's fields carried over the whole head."""
    out = np.stack([skull.over(u, base, SMOOTH) for u, base in zip(fields, people.bases)])
    for man in (True, False):
        everyone = fields[people.male == man].mean(0)
        for g, name in enumerate(GROUPS):
            k = np.flatnonzero((people.group == g) & (people.male == man))
            if len(k):
                mean = people.head.even((fields[k].sum(0) + 4 * everyone) / (len(k) + 4))
                more, size, to = skull.to_real(people.bases[k].mean(0), mean, man, g, SMOOTH)
                out[k] += people.head.even(more)
                print("%-16s %-5s skull %.0f x %.0f mm (real: %.0f x %.0f)" % (name, "men" if man else "women", *size, *to))
    return out


def foreheads(people, fields, made):
    """What the keys miss of a sex's forehead, over what they make of its people: { "Male", "Female": a field }.

    Hair hides it on most captures, a woman's above all: from one person to the next it says nothing, and the keys carry the brows' slope on
    up there, which left every woman a forehead 1.3 mm too full. Over a hundred people the hair is told, and the mean is the forehead's.
    (On NoW's scanned people, who are not among these: women's heads 1.72 mm off before, 1.66 after.)
    """
    face, out = people.head, {}
    p, weight = face.rest, fairly(people)
    up, wide = p[:, 1] - head.EYE[1], abs(p[:, 0])
    share = head.step(20, 40, up) * (1 - head.step(44, 62, wide)) * (p[:, 2] > 0)
    for name, sex in (("Male", people.male), ("Female", ~people.male)):
        left = face.even(np.tensordot(weight[sex] / weight[sex].sum(), fields[sex] - made[sex], 1))
        # Its level, which is all that is sure: how far the whole of it stands before or behind, never the marks of a hairline.
        skin = share * face.area * (up < 52) * (wide < 40) * (face.above < 0)
        level = (left[:, 2] * skin).sum() / (share * skin).sum()
        out[name] = face.even(head.normals(p, face.faces) * [1, 0, 1] * (level * share)[:, None])
        print("%-6s foreheads: %+.2f mm" % (name, level))
    return out


class Ways:
    def __init__(self, people, metric):
        self.metric, self.cells = metric, cells(people)

    def main(self, fields, count, weight):
        """The [count] main ways fields differ, one deviation of people (within a group and a sex) each, and each person's amounts.

        A way that tells peoples apart more than people is worn further than its slider goes, counted so: White men's mean was five deviations
        from the middle of all along the first one, and every White face was cut at four, 0.56 mm of it lost (2026-12-28). Its unit is larger.
        """
        rows = self.metric.numbers(fields)
        v = rows * np.sqrt(weight)[:, None]
        size, u = np.linalg.eigh(v @ v.T)
        first = np.argsort(size)[::-1][:count]
        mix = u[:, first] * np.sqrt(weight)[:, None] / np.sqrt(size[first])
        ways = np.tensordot(mix.T, fields, 1)
        amounts = rows @ (mix.T @ rows).T
        told = np.linalg.lstsq(self.cells, amounts, rcond=None)[0]
        one = (amounts - self.cells @ told).std(0)
        kinds = np.unique(self.cells[:, :-2], axis=0)
        men, old = kinds[:, 1::2].sum(1), (np.array([18, 80]) - 35) / 15
        means = np.stack([np.c_[kinds, np.full(len(kinds), age), men * age] @ told for age in old])
        far = np.maximum(1, (abs(means).max((0, 1)) / one + BEYOND) / REACH)
        print("  %d ways hold %.3f of the differences; a unit is %s deviations of people" % (
            count, size[first].sum() / size.sum(), ", ".join("%.2f (way %d)" % (far[k], k + 1) for k in np.flatnonzero(far > 1)) or "one"))
        one = one * far * np.where(ways[..., 2].sum(1) < 0, -1, 1)
        return ways * one[:, None, None], amounts / one


def finished(people, anchors, u, alike):
    """A way made fit to be worn: lids on their eyeballs, which it moves, lips shut."""
    face = people.head
    shift = face.eye_shift(u)
    if alike:
        middle = (shift[1] + shift[-1] * [-1, 1, 1]) / 2
        shift = {1: middle, -1: middle * [-1, 1, 1]}
    u = face.seal(face.on_eyes(face.rest, u, 9.0, shift=shift), anchors)
    return face.even(u) if alike else u, np.stack([shift[1], shift[-1]])


def main():
    face = head.Face()
    people = People(face)
    told = np.load(head.work(sys.argv[1] if len(sys.argv) > 1 else "targets_relief.npz"))
    region, on_head = hidden.where(people), OnOurHead(face)
    metric = Metric(face, region, on_head)
    own = told["targets"].astype(float)
    if "skin" in told.files:
        seen = hidden.known(people, region, told, Places(face))
        edges = None
        if os.path.exists(head.work("edges.npz")):  # (edges.py: what is far past the edge a photo shows is hair)
            edges, was = Edges(face, people, own), seen.copy()
            seen = np.array([edges.doubted(i, people.bases[i] + own[i], seen[i]) for i in range(people.count)])
            print("hair taken for skin: %d people" % ((was - seen)[:, region].max(1) > 0.5).sum())
        print("seen of the faces: women %.2f, men %.2f" % tuple(seen[k][:, region].mean() for k in (~people.male, people.male)))
        own = hidden.guessed(people, own, seen, metric, edges)
    fields = cleaned(people, own, Skull(people, region))
    ways, anchors = Ways(people, metric), lay.read_anchors()
    mirrored = np.stack([face.mirror(u) for u in fields])
    alike, uneven = (fields + mirrored) / 2, (fields - mirrored) / 2
    uneven -= uneven.mean(0)  # what every capture leans by is the capture's
    # The mean: every group and sex counting alike, but for the few they are told by.
    kinds = [(people.group == g) & (people.male == m) for g in range(len(GROUPS)) for m in (False, True)]
    kinds = [k for k in kinds if k.any()]
    count = np.array([k.sum() for k in kinds])
    mean = np.tensordot(count / (count + 6), np.array([alike[k].mean(0) for k in kinds]), 1) / (count / (count + 6)).sum()
    shared, used = ways.main(alike - mean, ALIKE, fairly(people))
    lopsided, amounts = ways.main(uneven, UNEVEN, np.ones(people.count))
    both = [mean, *shared]
    done = [finished(people, anchors, u, True) for u in both] + [finished(people, anchors, u, False) for u in lopsided]
    keys, eyes = (np.array(k) for k in zip(*done))
    amounts = np.c_[np.ones(people.count), used, amounts]
    names = ["Head_Real_%02d" % i for i in range(len(both))] + ["Head_Uneven_%02d" % (i + 1) for i in range(UNEVEN)]
    remade = np.tensordot(amounts, keys, 1)
    fronts = foreheads(people, own, remade)
    np.savez_compressed(head.work("keys.npz"), names=names, fields=keys.astype(np.float32), eyes=eyes, amounts=amounts,
                        **{"forehead_" + sex: u for sex, u in fronts.items()})
    np.savez_compressed(head.work("clean.npz"), fields=fields.astype(np.float32))
    with open(head.work("plain.json")) as f:
        plain = json.load(f)
    with open(head.work("people.json"), "w") as f:
        json.dump({w: {**plain[w], "sliders": dict(zip(names, row))} for w, row in zip(people.who, amounts.tolist())}, f)
    of = [spread(np.stack(list(measures(on_head.drawn(people.bases + f)).values()), 1), ways.cells)[0] for f in (remade, fields)]
    print("%d keys: these people within %.2f mm, their measures' spread kept %.2f" % (
        len(names), people.rms(remade - fields), np.median(of[0] / of[1])))


if __name__ == "__main__":
    main()
