"""Never somebody: whether a random face comes nearer to a real one than two people come to each other.

    python nearest.py <random_shapes.json> [<random series> <people series>]

<random_shapes.json>: looks.tscn --random=<seed>:<count>. Asked twice, each time as a distance to the nearest of as many people:
- of the 256 heads the shapes were learnt from, each as the keys tell it -- as the game itself could draw them: a random face's
  distance to the nearest, beside each person's to the nearest other;
- with the series against_photos.py takes (photo_pairs.tscn --bare --front --rise=5, with landmarks.py's lm.npz), of FFHQ's
  photos: the same with landmarks, beside how far two photos of one person are (Ava-256's). A copy would be there.

Distances are between shapes laid on one another, whatever their place, turn and size.
"""
import json
import sys

import numpy as np

import ava_heads as ava
import head
from against_photos import RISE, Ava, Shape, detector, near, photos, random_faces, told, weighed
from people import People

SHARES = (0, 1, 10, 50)  # per cent of the faces nearer than what is printed


def as_shapes(heads, weight):
    """Heads (k, n, 3) centred and of size 1, their vertices weighing [weight]; and their mean size (mm, rms)."""
    w = weight / weight.sum()
    c = (heads - (heads * w[:, None]).sum(1, keepdims=True)) * np.sqrt(w)[:, None]
    size = np.sqrt((c ** 2).sum((1, 2), keepdims=True))
    return c / size, size.mean()


def apart(a, b, size):
    """How far each of [a] is from each of [b], best laid on it (mm, rms)."""
    m = np.stack([np.stack([a[..., i] @ b[..., j].T for j in range(3)], -1) for i in range(3)], -2)
    s = np.linalg.svd(m, compute_uv=False)
    s[..., 2] *= np.sign(np.linalg.det(m))
    return size * np.sqrt(np.maximum(1 - s.sum(-1) ** 2, 0))


def nearest(distances, but=None):
    """The nearest of each row, itself left out (but: which column it is)."""
    d = distances.copy()
    if but is not None:
        d[np.arange(len(d)), but] = np.inf
    return d.min(1)


def show(what, values, unit):
    print("  %-46s %s %s" % (what, "  ".join("%5.2f" % v for v in np.percentile(values, SHARES)), unit))


def heads(people, shapes):
    face, keys = people.head, np.load(head.work("keys.npz"))
    known = people.bases + np.tensordot(keys["amounts"], keys["fields"].astype(float), 1)
    names = sorted({k for t in shapes.values() for k in t["weights"]})
    weights = np.array([[t["weights"].get(k, 0.0) for k in names] for t in shapes.values()])
    ours = face.rest + np.tensordot(weights, np.stack([face.target(k) for k in names]), 1)
    w = people.weight[people.seen] ** 2
    (a, _), (b, size) = as_shapes(ours[:, people.seen], w), as_shapes(known[:, people.seen], w)
    print("%d random faces, %d heads: distance to the nearest (nearest of all, then 1, 10 and 50 %% of them)" % (len(a), len(b)))
    show("a person to the nearest other", nearest(apart(b, b, size), np.arange(len(b))), "mm")
    show("a random face to the nearest person", nearest(apart(a, b, size)), "mm")
    show("a random face to the nearest other", nearest(apart(a, a, size), np.arange(len(a))), "mm")


def pictures(people, shapes, series):
    known = Ava(people, np.load(head.work("targets_photos.npz"))["targets"].astype(float))
    at = known.read[0] + known.read[1] * RISE
    real, ours = photos(at), random_faces(shapes, series)
    shape = Shape(ours["points"])
    a, b = shape.of(ours["points"]), shape.of(real["points"])
    tilt = real["pitch"] - at
    view = np.stack([real["yaw"], tilt, real["yaw"] ** 2, tilt ** 2, real["smile"], real["jaw"]], 1)
    c = weighed(told(real, view.T), b, near(real["yaw"], real["pitch"], at))
    b = (b - view @ c[-view.shape[1]:])[(abs(real["yaw"]) < 7) & (abs(tilt) < 7)]
    a = a - detector(people, known, shape, sys.argv[3], at).mean(0)
    same = shape.of(known.lm["points"][..., :2] * ava.SIZE)
    pairs = [np.flatnonzero(known.person == n)[:2] for n in np.unique(known.person)]
    one, two = np.array([p for p in pairs if len(p) == 2]).T

    def far(p, q):
        return 100 * np.sqrt(np.maximum((p ** 2).sum(1)[:, None] + (q ** 2).sum(1)[None] - 2 * p @ q.T, 0))
    print("%d random faces, %d photos of FFHQ: distance to the nearest" % (len(a), len(b)))
    show("two photos of one person (Ava-256)", 100 * np.sqrt(((same[one] - same[two]) ** 2).sum(1)), "% of a face")
    show("a photo to the nearest other", nearest(far(b, b), np.arange(len(b))), "% of a face")
    show("a random face to the nearest photo", nearest(far(a, b)), "% of a face")


def main():
    with open(sys.argv[1]) as f:
        shapes = json.load(f)["people"]
    people = People(head.Face())
    heads(people, shapes)
    if len(sys.argv) > 3:
        pictures(people, shapes, sys.argv[2])


if __name__ == "__main__":
    main()
