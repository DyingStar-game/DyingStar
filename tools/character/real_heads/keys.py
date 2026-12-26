"""The shape keys real faces are made of: the mean of the 256 heads over the plain bodies, then the ways they differ.

    python keys.py [targets.npz | targets_photos.npz]      (the second by default)

-> keys.npz: names (Head_Real_00, the mean, worn whole; Head_Real_01.. the ways both sides share, a few of them the eyes' and the
mouth's alone; Head_Uneven_01.. the lopsided ones), fields (one deviation of people each), eyes (how far each moves the two
eyeballs), amounts (per person, how much of each key makes them), forehead_* (what they miss of a sex's forehead); clean.npz: the
people's own fields, as the keys follow them; and people.json: those people told by the keys, for looks.tscn (their pictures are what
features.py reads).

Only means and principal directions come out of here: nobody's face, nor anything of the size of a detail.
"""
import json
import sys

import numpy as np

import head
import lay
from marks import OnOurHead, measures, spread
from people import GROUPS, People
from skull import Skull

ALIKE, EYES, MOUTH, UNEVEN = 42, 6, 4, 8   # how many ways of each
SMOOTH = 0.5
SURFACE_NOISE, MARK_NOISE = 1.6, 0.5       # mm: a vertex of the surface and a landmark weigh by these
SKIN_MARKS = 468


def told_of(people):
    """What a face owes to who the person is: their group, sex, both together, age past what our own ageing does."""
    sex = np.where(people.male, 1.0, -1.0)
    groups = np.eye(len(GROUPS))[people.group]
    age = (people.age - 35) / 15
    return np.c_[groups, sex, groups * sex[:, None], age, age * sex]


def cells(people):
    """For spreads within a group and a sex: one column each, and age."""
    age = (people.age - 35) / 15
    return np.c_[np.eye(2 * len(GROUPS))[people.group * 2 + people.male], age, age * people.male]


def fairly(people):
    """Weights that keep the many White people from telling for all."""
    kind = people.group * 2 + people.male
    w = 1 / np.sqrt(np.maximum(np.bincount(kind, minlength=2 * len(GROUPS))[kind], 4))
    return w / w.mean()


def bare(people, targets):
    """The people's fields without their beards and parted lips."""
    n = len(targets)
    apart = np.clip(people.lips_apart, 0, 4)
    beard = people.beard * people.male
    extra = np.c_[beard, beard ** 2, apart - apart.min()]
    x = np.c_[extra, told_of(people)]
    ridge = np.r_[np.full(3, 0.5), np.full(8, 0.02), np.full(7, 3.0), 2.0, 3.0]
    c = np.linalg.solve(x.T @ x + np.diag(ridge), x.T @ targets.reshape(n, -1))
    return targets - (extra @ c[:3]).reshape(targets.shape)


def cleaned(people, fields, skull):
    """bare()'s fields carried over the whole head."""
    out = np.stack([skull.over(u, m, g, SMOOTH) for u, m, g in zip(fields, people.male, people.group)])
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
    def __init__(self, people, places):
        self.people, self.places = people, places
        self.cells = cells(people)

    def told(self, fields):
        """Fields as numbers whose differences count as they show: the surface, and the landmarks for the features."""
        p = self.people
        surface = (fields * p.weight[None, :, None])[:, p.seen].reshape(len(fields), -1) / SURFACE_NOISE
        return np.concatenate([surface, self.places.on(fields)[:, :SKIN_MARKS].reshape(len(fields), -1) / MARK_NOISE], 1)

    def main(self, fields, count, weight):
        """The [count] main ways fields differ, one deviation of people (within a group and a sex) each, and each person's amounts."""
        v = self.told(fields) * np.sqrt(weight)[:, None]
        size, u = np.linalg.eigh(v @ v.T)
        first = np.argsort(size)[::-1][:count]
        mix = u[:, first] * np.sqrt(weight)[:, None] / np.sqrt(size[first])
        ways = np.tensordot(mix.T, fields, 1)
        amounts = self.told(fields) @ self.told(ways).T
        left = amounts - self.cells @ np.linalg.lstsq(self.cells, amounts, rcond=None)[0]
        one = left.std(0) * np.where(ways[..., 2].sum(1) < 0, -1, 1)
        print("  %d ways hold %.3f of the differences" % (count, size[first].sum() / size.sum()))
        return ways * one[:, None, None], amounts / one


def finished(people, anchors, u, alike):
    """A way made fit to be worn: lids on their eyeballs, which it moves, lips shut."""
    face = people.head
    shift = face.eye_shift(u, people.told)
    if alike:
        middle = (shift[1] + shift[-1] * [-1, 1, 1]) / 2
        shift = {1: middle, -1: middle * [-1, 1, 1]}
    u = face.seal(face.on_eyes(face.rest, u, 9.0, shift=shift), anchors)
    return face.even(u) if alike else u, np.stack([shift[1], shift[-1]])


def main():
    face = head.Face()
    people = People(face)
    targets = np.load(head.work(sys.argv[1] if len(sys.argv) > 1 else "targets_photos.npz"))["targets"].astype(float)
    own, skull = bare(people, targets), Skull(people, targets)
    fields = cleaned(people, own, skull)
    ways, anchors = Ways(people, OnOurHead(face)), lay.read_anchors()
    mirrored = np.stack([face.mirror(u) for u in fields])
    alike, uneven = (fields + mirrored) / 2, (fields - mirrored) / 2
    uneven -= uneven.mean(0)  # what every capture leans by is the capture's
    # The mean: every group and sex counting alike, but for the few they are told by.
    kinds = [(people.group == g) & (people.male == m) for g in range(len(GROUPS)) for m in (False, True)]
    kinds = [k for k in kinds if k.any()]
    count = np.array([k.sum() for k in kinds])
    mean = np.tensordot(count / (count + 6), np.array([alike[k].mean(0) for k in kinds]), 1) / (count / (count + 6)).sum()
    weight = fairly(people)
    main_ways, amounts = ways.main(alike - mean, ALIKE, weight)
    made, used = [main_ways], [amounts]
    # What those leave of the eyes and of the mouth, small and seen first: a few ways of their own, each round its feature.
    p = face.rest
    rest = alike - mean - np.tensordot(amounts, main_ways, 1)
    at_eyes = (1 - head.step(15, 25, np.hypot((abs(p[:, 0]) - head.EYE[0]) / 1.15, p[:, 1] - head.EYE[1]))) * (p[:, 2] > 30)
    at_mouth = (1 - head.step(20, 31, np.hypot(p[:, 0] / 1.25, (p[:, 1] - 1563.0) / 0.9))) * (p[:, 2] > 45)
    for near, n in ((at_eyes, EYES), (at_mouth, MOUTH)):
        more, amounts = ways.main(rest * near[None, :, None], n, weight)
        rest = rest - np.tensordot(amounts, more, 1)
        made.append(more)
        used.append(amounts)
    lopsided, amounts = ways.main(uneven, UNEVEN, np.ones(people.count))
    both = [mean] + [u for part in made for u in part]
    done = [finished(people, anchors, u, True) for u in both] + [finished(people, anchors, u, False) for u in lopsided]
    keys, eyes = (np.array(k) for k in zip(*done))
    amounts = np.c_[np.ones(people.count), np.concatenate(used, 1), amounts]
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
    of = [spread(np.stack(list(measures(ways.places.drawn(people.bases + f)).values()), 1), ways.cells)[0] for f in (remade, fields)]
    print("%d keys: these people within %.2f mm, their measures' spread kept %.2f" % (
        len(names), people.rms(remade - fields), np.median(of[0] / of[1])))


if __name__ == "__main__":
    main()
