#!/usr/bin/env python3
"""What the ways of the law of faces (FacePopulation: one deviation of people each) are worth, for shape_train.py to weigh its errors by.

    .venv/bin/python shape_metric.py <out.npz>

root     what each way adds to each of face_population.json's keys (but the first)
middle   the keys' weights they are told from: the mean of its means, at its mean age
whole    how far the face's skin is moved by an error along them: mm2, e @ whole @ e
relief   how much of a relief it makes, which the light shows: what is moved straight out, between SMALL and LARGE mm
"""
import json
import os
import sys

import numpy as np
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../real_heads"))
import head  # noqa: E402
import population  # noqa: E402
from people import People  # noqa: E402

SMALL, LARGE = 2.5, 10.0


def smoothed(p, area, values, size):
    """values (k, n) at points p over a neighbourhood of [size] mm."""
    tree = cKDTree(p)
    out = np.zeros_like(values)
    for i, near in enumerate(tree.query_ball_point(p, 2.5 * size)):
        w = area[near] * np.exp(-0.5 * ((p[near] - p[i]) ** 2).sum(1) / size ** 2)
        out[:, i] = values[:, near] @ w / w.sum()
    return out


def main():
    people = People(head.Face())
    face = people.head
    with open(population.PATH) as f:
        law = json.load(f)
    root = np.zeros((len(law["spread"]),) * 2)
    for k, row in enumerate(law["spread"]):
        root[k, :len(row)] = row
    ways = np.tensordot(root.T, np.load(head.work("keys.npz"))["fields"][1:].astype(float), 1)[:, people.seen]
    area = face.area[people.seen]
    share = area / area.sum()
    whole = np.einsum("kvi,v,lvi->kl", ways, share, ways)
    out = (ways * head.normals(face.rest, face.faces)[people.seen]).sum(2)
    p = face.rest[people.seen]
    band = smoothed(p, area, out, SMALL) - smoothed(p, area, out, LARGE)
    relief = (band * share) @ band.T
    middle = np.mean([law["means"][group][sex] for group in law["means"] for sex in law["means"][group]], 0)
    np.savez(sys.argv[1], root=root, middle=middle, whole=whole, relief=relief)
    print("%d ways: somebody is %.2f mm from the mean face, their relief %.2f" % (
        len(root), np.sqrt(np.trace(whole)), np.sqrt(np.trace(relief))))


if __name__ == "__main__":
    main()
