"""The relief a capture smooths away, told by the mean face of thousands of scans.

    python scans.py <flame2023_Open.pkl>          (after population.py, before write_keys.py)

-> keys.npz: Head_Real_00, the mean that everybody wears, with that relief ("scans": what was added; run again, it is taken off first).

Ava-256's heads are meshes pulled until photos agree on their skin, and kept smooth where photos have little to agree on. relief.py reads on
those photos the relief of the features; what is as wide as a brow or as the middle of a cheek neither of them tells: our mean face had a
forehead that ran down to the eyes with hardly a brow, and cheeks as flat as a plate. FLAME's mean face (3 800 people of CAESAR's, scanned;
CC BY 4.0) has both. It is laid on the mean of our Europeans, women and men in equal parts, who most of its people are, and what it has over
it between FINE and WIDE is given to every face: over the brows and on the cheeks, where our own relief is not read. What is wider than that
is another people's shape, not a relief: ours stays as it is.

Measured (2026-12-28) on NoW's 20 scans, which taught none of it: the faces made of one photo are 0.02 mm nearer them, their size left aside
(1.20 for 1.22; 0.04 with it), for 18 people of 20. With the whole of FLAME's shape instead of its relief alone, 0.16 further.
"""
import os
import sys

import numpy as np
from scipy.spatial import cKDTree

import head
import population
from head import closest_on_mesh, similarity, step
from people import People

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "flame"))
from flame_model import Flame  # noqa: E402

FINE, WIDE = 4.0, 15.0  # mm: how wide a neighbourhood the relief is told over, and what of it is the face's shape
FAR = 8.0               # mm: further than this from ours, it is no longer the same place
LAPS = 50


def our_mean(face, keys):
    """The mean of the captured Europeans as the game draws them, women and men in equal parts, without what this file adds."""
    people, fields = People(face), keys["fields"].astype(float)
    if "scans" in keys:
        fields[0] -= keys["scans"]
    cheeks = np.r_[0, population.cheeks_forward(face, fields[1:], population.law_root())]
    out = 0
    for sex, man in (("female", False), ("male", True)):
        k = (people.group == 0) & (people.male == man)
        worn = keys["amounts"][k].mean(0) + population.CHEEKS[sex] * cheeks
        out = out + (people.bases[k].mean(0) + np.tensordot(worn, fields, 1)) / 2
    return out


def laid(ours, theirs, triangles):
    """Another head's vertices laid on points of ours, turned and grown to them. Both face the same way, a nose's tip foremost."""
    v = theirs - theirs[theirs[:, 2].argmax()] + ours[ours[:, 2].argmax()]
    for lap in range(LAPS):
        q, _, _, far = closest_on_mesh(ours, v, triangles)
        k = far < (12 if lap < 10 else 6)
        r, s, t = similarity(q[k], ours[k], True)
        v = s * v @ r.T + t
    return v


def smoothed(p, values, known, size):
    """[values] at points p over a neighbourhood of [size] mm of those [known]."""
    k = np.flatnonzero(known)
    far, near = cKDTree(p[k]).query(p, k=min(400, len(k)), distance_upper_bound=3 * size)
    count = np.where(np.isfinite(far), np.exp(-far ** 2 / (2 * size ** 2)), 0)
    return (count * values[k][np.minimum(near, len(k) - 1)]).sum(1) / np.maximum(count.sum(1), 1e-9)


def places(face):
    """Where the relief is taken, 0 to 1: the brows and what is over them, and the cheeks; not the features, which the photos tell, nor the
    face's rims, where one people's width is taken for a relief."""
    p = face.rest
    across, up = abs(p[:, 0]), p[:, 1] - head.EYE[1]
    brows = step(-12, -4, up) * (1 - step(40, 56, up)) * (1 - step(46, 60, across))
    cheeks = step(16, 22, across) * (1 - step(-14, -6, up)) * step(-68, -56, up) * (1 - step(52, 66, across))
    eyes = np.prod([step(radius + 4, radius + 8, np.linalg.norm(p - centre, axis=1)) for centre, radius in face.eyes.values()], 0)
    return np.maximum(brows, cheeks) * eyes * (p[:, 2] > 0) * (1 - face.still)


def main():
    face = head.Face()
    keys = dict(np.load(head.work("keys.npz")))
    ours = our_mean(face, keys)
    flame = Flame(sys.argv[1])
    skin = flame.part == 0
    triangles = flame.faces[skin[flame.faces].all(1)]
    p = face.rest
    front = (p[:, 1] > 1530) & (p[:, 1] < 1672) & (abs(p[:, 0]) < 66) & (p[:, 2] > 10)
    theirs = laid(ours[front], flame.template * 1000, triangles)
    out = head.normals(ours, face.faces)
    around = (p[:, 1] > 1518) & (p[:, 1] < 1695) & (p[:, 2] > -10) & (face.still < 0.5)
    q, _, _, far = closest_on_mesh(ours[around], theirs, triangles)
    over, known = np.zeros(face.n), np.zeros(face.n, bool)
    over[around], known[around] = ((q - ours[around]) * out[around]).sum(1), far < FAR
    relief = smoothed(ours, over, known, FINE) - smoothed(ours, over, known, WIDE)
    lacks = face.even(out * (relief * places(face))[:, None])
    mean = keys["fields"][0].astype(float) - keys.get("scans", 0) + lacks
    keys["fields"] = np.concatenate([mean[None].astype(np.float32), keys["fields"][1:]])
    keys["scans"] = lacks.astype(np.float32)
    np.savez_compressed(head.work("keys.npz"), **keys)
    much = np.linalg.norm(lacks, axis=1)
    print("FLAME's mean face: %.2f mm from ours; given of its relief: %.2f mm at most, %.2f where it is taken" % (
        np.sqrt((over[front & known] ** 2).mean()), much.max(), np.sqrt((much[places(face) > 0.5] ** 2).mean())))


if __name__ == "__main__":
    main()
