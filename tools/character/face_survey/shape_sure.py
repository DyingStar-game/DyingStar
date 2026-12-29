#!/usr/bin/env python3
"""How far shape_train.py's network is to be believed on photos of people it never saw (shape_export.py's <sure.npz>).

    .venv/bin/python shape_sure.py <metric.npz> <shape_crops.py's dir> <smile_seen.npz> <sure.npz> <net.pt.people.npz>...

Each .people.npz is one of its runs on the people of Ava-256's it was not taught (--fold): what it told of their photos, and what their
captured heads are. <smile_seen.npz>: smile_seen.py's; beside it, how much the network sees each photo smile, and what it tells of
FFHQ's. It tells less of a face than there is, and more of some ways than of others:

    told = seen @ face + leaves @ smile + middle + error            (told along the law's ways, from the middle of all people)

so what it says of a face is told as a measure of it, once what the smile adds is off it ("leaves", per unit of FaceFitData.SMILES):
"gain" @ (told - leaves @ smile) + "off", as wrong as the inverse of "sure" says, together. Nothing here is of who the person is or of
what is usual: that is the law of faces', which FaceFit puts beside it. A smile leaves in it what Ava's people say (the same face at rest
and smiling, but smiles asked for) and what FFHQ's do (15 000 people's own, one photo each: smile_seen.by_others), half and half.

Learnt four times. From the front, at rest ("rest_...") and smiling ("smile_..."): it tells a face at rest better than one that smiles, and
one word for both was too sure of the second and not enough of the first. How much a photo smiles is told before (smile_seen.py), and
shape_export.py goes by it. With the landmarks', which go by it too (../real_heads/misread.py), its word then tells, of what sets the relief
of a face apart from that of people like it, 0.39 at rest for 0.38, and 0.25 for 0.20 of the photos that smile (256 people it never saw,
judged by a word learnt on the others, 2026-12-28). Then of heads turned a little ("turned_...", by 15 to 28 degrees) and aside
("aside_...", by 45), the nose to the picture's right (the others in a mirror). What it says of them is worth nearly as much, taken for
what it is: of the whole of a face, by itself, it tells 0.39 from the front, 0.40 at 15 degrees, 0.36 at 28, 0.30 at 45. Taken for a word
from the front: 0.39, 0.38, 0.24 and 0.10 (2026-12-29).

Few people for so many ways: "seen" is drawn towards the same share of each (RIDGE), the errors' covariance towards errors that do not
go together (APART), both as they told most of people left out when put with the landmarks, as FaceFit does. Its errors and the landmarks'
are of one photo: at rest its word counts whole all the same (counted at three quarters it told no more); in a smile both take the same
smile for the same face, and it tells the most counted at 0.7 (TOGETHER).
"""
import os
import sys

import numpy as np

from smile_seen import SMILES as BOTH
from smile_seen import Photos, by_others, said

RIDGE, APART = 1000.0, 0.4
SMILES = 0.3                   # asked for a smile, people did other faces too: a photo smiles from this much of an ordinary one on
TOGETHER = {"rest": 1.0, "smile": 0.7, "turned": 1.0, "aside": 1.0}
UNEVEN = 8                     # the last ways are of a lopsided face (shape_train.py's)


def seen_as(face, told, smile=None, both_ways=False):
    """"seen", "leaves", "middle" and the errors' covariance of what was [told] (n x ways) of people of these [face]s and [smile]s (n x 2;
    without them, nothing is said to be left of a smile). [both_ways]: their mirror images would have been told of so too."""
    ways = face.shape[1]
    smile = np.zeros((len(face), 0)) if smile is None else smile
    ridge = RIDGE
    if both_ways:
        way = np.where(np.arange(ways) < ways - UNEVEN, 1, -1)
        face, told, smile, ridge = np.r_[face, face * way], np.r_[told, told * way], np.r_[smile, smile], 2 * RIDGE
    given = np.c_[face, smile]
    x, y = given - given.mean(0), told - told.mean(0)
    same = (x[:, :ways] * y).sum() / (x[:, :ways] ** 2).sum()
    towards = np.r_[ridge * same * np.eye(ways), np.zeros((smile.shape[1], ways))]
    drawn = np.linalg.solve(x.T @ x + np.diag(np.r_[np.full(ways, ridge), np.full(smile.shape[1], 1e-3)]), x.T @ y + towards).T
    middle = told.mean(0) - drawn @ given.mean(0)
    error = told - given @ drawn.T - middle
    error = error.T @ error / len(face)
    alone = (np.diag(np.diag(error)) + np.eye(ways) * np.trace(error) / ways) / 2
    return drawn[:, :ways], drawn[:, ways:], middle, (1 - APART) * error + APART * alone


def seen_smiling(seen, name):
    """How much of each smile the network sees on each of these photos, by their numbers."""
    return np.fromfile(os.path.join(seen, "smiles_%s.f32" % name), np.float32).reshape(-1, BOTH)[1:].astype(float)


def main():
    metric, crops, seen_by, out = np.load(sys.argv[1]), sys.argv[2], os.path.dirname(sys.argv[3]), sys.argv[4]
    pictures, runs = np.load(crops + "/people.npz")["who"], [np.load(path) for path in sys.argv[5:]]
    told, face, turn, camera, asked = (np.concatenate([run[name] for run in runs]) for name in ("told", "true", "turn", "camera", "smiling"))
    smiles, told_of = np.zeros((len(pictures), BOTH)), seen_smiling(seen_by, "people")  # (told from the front alone)
    smiles[:len(told_of)] = told_of
    smiles = np.concatenate([smiles[np.isin(pictures, run["who"])] for run in runs])
    told, face, front = told.astype(float), face.astype(float), camera == "front"
    for of in told, face:
        of[np.ix_(~front & (turn < 0), np.arange(of.shape[1]) >= of.shape[1] - UNEVEN)] *= -1
    little = np.array([one[-1].isdigit() for one in camera])
    kinds = {"rest": front & ~asked, "smile": front & asked & (smiles.sum(1) > SMILES), "turned": little, "aside": ~front & ~little}
    learnt = {}
    for kind, of in kinds.items():
        seen, leaves, middle, error = seen_as(face[of], told[of], smiles[of] if kind == "smile" else None, kind in ("rest", "smile"))
        apart = seen.T @ np.linalg.inv(error)
        sure = apart @ seen
        gain = np.linalg.solve(sure, apart)
        off = -gain @ middle
        if kind == "smile":
            photos = Photos(crops, "marks.f32")
            words = said(photos, np.load(crops + "/photos.npz")["ids"])
            known = np.isfinite(words).all(1)
            others = by_others(np.load(os.path.join(seen_by, "told_photos.npy"))[photos.numbers[known]].astype(float),
                               seen_smiling(seen_by, "photos")[photos.numbers[known]], words[known], photos.alike[known]).T
            size = lambda of: np.linalg.norm(gain @ of, axis=0)  # noqa: E731
            print("a smile leaves in it, in deviations: Ava's people %.1f (shut) %.1f (teeth), FFHQ's %.1f %.1f; alike %.2f %.2f" % (
                *size(leaves), *size(others), *((gain @ leaves) * (gain @ others)).sum(0) / size(leaves) / size(others)))
            others[-UNEVEN:] = 0  # (their mirror images smile as much)
            learnt["leaves"] = leaves = (leaves + others) / 2
            off = (face[of] - (told[of] - smiles[of] @ leaves.T) @ gain.T).mean(0)  # (right on Ava's people as a rule, whatever is taken off)
            off[-UNEVEN:] = 0
        sure = TOGETHER[kind] * (sure + sure.T) / 2
        learnt.update({kind + "_gain": gain, kind + "_off": off, kind + "_sure": sure})
        worth = np.linalg.eigvalsh(sure)
        print("%s, %d photos: a way is told of at %.2f of what it is (%.2f to %.2f); as much as %.1f ways known for sure" % (
            kind, of.sum(), np.trace(seen) / len(seen), np.diag(seen).min(), np.diag(seen).max(), (worth / (1 + worth)).sum()))
        left = np.linalg.inv(np.eye(len(sure)) + sure)
        for name in ("whole", "relief"):
            print("    of the %s, %.0f %% told" % (name, 100 * (1 - np.trace(metric[name] @ left) / np.trace(metric[name]))))
    np.savez(out, **learnt)


if __name__ == "__main__":
    main()
