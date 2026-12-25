"""What separates each of the 256 people from the plain body of their sex, age and origins: the shapes the faces are learnt from.

    python targets.py            (after lay.py, and looks.tscn on plain.json)

-> targets.npz: targets (people, n, 3; mm). Each head is laid on ours by the whole face, and to lay it well it is first followed
by our own sliders and by what they cannot make: its main directions, both sides alike and lopsided.
"""
import numpy as np

import head
import lay
from people import People

# Sliders with nothing to do here: the skull's, the neck's, a cleft chin, what the captures do not tell.
NO_FACE = {"Chin_ChinCleft", "Head_TopScalpPotrusion", "Head_SideScalpPotrusion", "Head_BackScalpPotrusion", "Neck_Girth", "Neck_Length",
           "Head_SphenoidBone", "Head_ParietalFlatness", "Nose_NostrilSize", "Nose_BottomFlatness", "Cheeks_BoneDefinition"}
TABS = ("head", "eyes", "nose", "mouth", "jaw", "flame")
ALIKE, LOPSIDED = 14, 4
NOISE = 1.2  # mm a vertex, what the fit does not try to follow


def follow(people, shapes, prior, rounds=4):
    """Each person by shapes (k, n, 3) of these spreads: what is left, once laid on what they make; and how much of each."""
    a = (shapes * people.weight[None, :, None])[:, people.seen].reshape(len(shapes), -1).T
    solver = np.linalg.inv(a.T @ a + np.diag((NOISE / prior) ** 2))
    left, used = [], []
    for base, p in zip(people.bases, people.captured):
        w = np.zeros(len(shapes))
        for turn in range(rounds + 1):
            made = base + np.tensordot(w, shapes, 1)
            if turn < rounds:
                r, s, t = head.similarity(p[people.seen], made[people.seen], True)
                laid = (s * (r @ p.T)).T + t
                w = solver @ (a.T @ ((laid - base) * people.weight[:, None])[people.seen].reshape(-1))
        left.append(laid - made)
        used.append(w)
    return np.array(left), np.array(used)


def directions(people, fields, count):
    """Their main directions, one deviation each."""
    w = np.repeat(people.weight, 3)
    z = (fields - fields.mean(0)).reshape(len(fields), -1)
    u = np.linalg.svd(z * w, full_matrices=False)[0][:, :count] * np.sqrt(len(z))
    return [(u[:, j] @ z / len(z)).reshape(-1, 3) for j in range(count)]


def left_over(people, left):
    """What our sliders cannot make of them, as clean fields."""
    face = people.head

    def without(fields, told, who):
        a = np.c_[told[who], np.ones(who.sum())]
        y = fields[who].reshape(who.sum(), -1)
        fields[who] = (y - told[who] @ np.linalg.lstsq(a, y, rcond=None)[0][:-1]).reshape(-1, face.n, 3)
    without(left, np.c_[people.beard, people.beard ** 2], people.male)
    without(left, np.clip(people.lips_apart, 0, 4)[:, None], np.ones(people.count, bool))
    known = people.sure.astype(float)
    alike = np.stack([face.even(face.extend(u, known, 1.0)) for u in left])
    own = []
    for base, p in zip(people.bases, people.captured):
        r, s, t = head.similarity(p[people.seen], base[people.seen], True)
        q = face.extend((s * (r @ p.T)).T + t - base, known, 1.0)
        own.append(q - face.even(q))
    anchors, out = lay.read_anchors(), []
    for u in directions(people, alike, ALIKE) + directions(people, np.array(own), LOPSIDED):
        u = u * (1 - face.still)[:, None]
        out.append(face.seal(face.on_eyes(face.rest, u, 9.0, shift=face.eye_shift(u, people.told)), anchors))
    return np.array(out)


def main():
    face = head.Face()
    people = People(face)
    sliders = [s for s in people.sliders if s["tab"] in TABS and s["key"] in face.bank.names and s["key"] != "Generic_Assymetry"]
    shapes = np.stack([face.target(s["key"]) for s in sliders])
    prior = np.array([1.0 if s["tab"] == "flame" else 0.35 * s["range"] for s in sliders])
    left, _ = follow(people, shapes, prior)
    print("our sliders leave %.2f mm rms of them" % people.rms(left))
    more = left_over(people, left)
    ok = np.array([s["key"] not in NO_FACE and not s["key"].startswith("Ear") for s in sliders] + [True] * len(more))
    shapes, prior = np.concatenate([shapes, more])[ok], np.r_[prior, np.ones(len(more))][ok]
    left, used = follow(people, shapes, prior)
    print("with %d directions more, %.2f mm" % (len(more), people.rms(left)))
    np.savez_compressed(head.work("targets.npz"), targets=(left + np.tensordot(used, shapes, 1)).astype(np.float32))


if __name__ == "__main__":
    main()
