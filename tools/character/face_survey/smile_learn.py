#!/usr/bin/env python3
"""What a smile does to a face's landmarks, learnt over FFHQ's adults: how they lie as people smile and as their teeth show, sex,
age and origins being equal. Each photo is somebody else: nobody's own smile is in it, only what is common to 26 000 of them.

    .venv/bin/python smile_learn.py <labels.npz> <out.npz>

Reads the survey's landmarks and expression scores (landmarks.py: ~/datasets/ffhq/survey/adults_lm.npz) and who people are
(look_crops.py's labels.npz). Writes "shut" and "teeth" (478 x 3 each): by how much each landmark moves for an ordinary smile and for
what showing the teeth adds to it, x to the photo's right, y up, z to the camera, in distances between the eyes' centres.
pack_face_fit.tscn --smiles=<out.npz> puts them in the game's face_fit.res, where FaceFit takes a photo's smile off its face.
"""
import os
import re
import sys

import numpy as np

NATIVE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../scenes/_universe/characters/human/native/FaceDetectNative.cs")
SURVEY = os.path.expanduser("~/datasets/ffhq/survey/adults_lm.npz")
# What a smile leaves where it is: the forehead, the temples, the bridge of the nose and the eyes' corners. Heads are laid by them.
STILL = [10, 338, 297, 332, 284, 251, 389, 356, 127, 162, 21, 54, 103, 67, 109, 151, 9, 8, 168, 6, 197, 195, 33, 133, 362, 263]
EYES = ((33, 133), (263, 362))
LIPS_INSIDE = (13, 14)
# The lips' gap (over the eyes' distance) of a shut mouth, as the detector reads it.
SHUT = 0.012
# From this much of MediaPipe's own smile score a face smiles: the ordinary smile is the mean of those that do.
SMILING = 0.4
TURNED = 15.0  # degrees off the camera, past which a photo is left out


def mirrored():
    """Each landmark's on the other side of the face, as the game has them."""
    with open(NATIVE) as f:
        table = re.search(r"Mirrored =\s*\{(.*?)\}", f.read(), re.S).group(1)
    return np.array([int(k) for k in table.split(",") if k.strip()])


def lay(heads, on, by):
    """Each of heads (N x 478 x 3) laid on a head by its landmarks "by": moved, turned and sized (Umeyama)."""
    ours, theirs = heads[:, by], on[by]
    middle, there = ours.mean(1, keepdims=True), theirs.mean(0)
    ours, theirs = ours - middle, theirs - there
    u, sizes, vt = np.linalg.svd(np.einsum("nij,ik->njk", ours, theirs))
    flips = np.ones((len(heads), 3))
    flips[:, 2] = np.sign(np.linalg.det(np.einsum("nij,njk->nik", u, vt)))
    turns = np.einsum("nij,nj,njk->nik", u, flips, vt)
    scale = (sizes * flips).sum(1) / (ours ** 2).sum((1, 2))
    return np.einsum("nij,njk->nik", heads - middle, turns) * scale[:, None, None] + there


def sized(head):
    """A head about the middle of its eyes, their distance its unit."""
    left, right = (head[list(corners)].mean(0) for corners in EYES)
    return (head - (left + right) / 2) / np.hypot(*(left - right)[:2])


def mean_head(heads):
    """The mean of heads, once laid on each other: the same on both sides; and each landmark's twin on the other side."""
    from scipy.optimize import linear_sum_assignment  # (smile_seen.py reads this file where there is none)

    mean = heads[0]
    for _ in range(5):
        mean = sized(lay(heads, mean, list(range(478))).mean(0))
    mirrored = mean * [-1, 1, 1]
    apart = ((mirrored[:, None] - mean[None]) ** 2).sum(2)
    twins = linear_sum_assignment(apart + apart.T)[1]
    assert (twins[twins] == np.arange(478)).all()
    return sized((mean + mirrored[twins]) / 2), twins


def main():
    """Learns both moves and writes them."""
    survey = np.load(SURVEY, allow_pickle=True)
    names = [str(name) for name in survey["blendshape_names"]]
    labels = np.load(sys.argv[1], allow_pickle=True)
    row = {str(number): k for k, number in enumerate(labels["ids"])}
    who = np.array([row.get(os.path.basename(str(path))[:5], -1) for path in survey["paths"]])
    turns = survey["matrices"][:, :3, :3]
    turns = turns / np.linalg.norm(turns, axis=1, keepdims=True)
    yaw = np.degrees(np.arctan2(turns[:, 0, 2], turns[:, 2, 2]))
    pitch = np.degrees(np.arcsin(np.clip(-turns[:, 1, 2], -1, 1)))
    pitch -= np.median(pitch)
    kept = (who >= 0) & (np.abs(yaw) < TURNED) & (np.abs(pitch) < TURNED)
    who, yaw, pitch = who[kept], yaw[kept] / 10, pitch[kept] / 10
    heads = survey["points"][kept].astype(float) * [1, -1, -1]
    smile = survey["scores"][kept][:, [names.index("mouthSmileLeft"), names.index("mouthSmileRight")]].mean(1)

    mean, twins = mean_head(heads[(smile < 0.05) & (np.abs(yaw) < 0.5)])
    heads = lay(heads, mean, STILL)
    teeth = np.maximum(np.hypot(*(heads[:, LIPS_INSIDE[0]] - heads[:, LIPS_INSIDE[1]])[:, :2].T) - SHUT, 0)
    male, years = labels["y"][who, 0], labels["y"][who, 1] / 50
    # (Odds already, flattened once more: the table the game has was learnt so. As they are, no landmark moves by 0.0002 of the eyes' distance.)
    origins = np.exp(labels["groups"][who] - labels["groups"][who].max(1, keepdims=True))
    origins /= origins.sum(1, keepdims=True)
    told = np.c_[smile, teeth, np.ones(len(who)), male, years, years ** 2, origins[:, 1:], pitch, yaw ** 2, yaw]
    # Each photo twice, as it is and seen in a mirror: a smile is as much of one side as of the other.
    mirrored = told * np.r_[np.ones(told.shape[1] - 1), -1]
    both = np.concatenate([told, mirrored])
    moves = np.concatenate([heads - mean, (heads * [-1, 1, 1])[:, twins] - mean]).reshape(2 * len(heads), -1)
    told_by = np.linalg.solve(both.T @ both + 1e-3 * np.eye(both.shape[1]), both.T @ moves)
    smiling = smile > SMILING
    out = {"shut": told_by[0] * smile[smiling].mean(), "teeth": told_by[1] * teeth[smiling].mean()}
    np.savez(sys.argv[2], **{name: move.reshape(478, 3).astype("<f4") for name, move in out.items()})
    print(f"{len(who)} photos, {smiling.mean():.0%} smiling: their score {smile[smiling].mean():.2f}, lips {teeth[smiling].mean():.3f} apart")
    for name, move in out.items():
        moved = mean + move.reshape(478, 3)
        wider = [100 * (np.hypot(*(moved[a] - moved[b])[:2]) - np.hypot(*(mean[a] - mean[b])[:2]))
                 for a, b in ((61, 291), (129, 358), (132, 361), (172, 397))]
        print(f"  {name}: in hundredths of the eyes' distance, the mouth {wider[0]:+.1f} wide, the nose {wider[1]:+.1f}, "
              f"the jaw {wider[2]:+.1f} under the ears and {wider[3]:+.1f} at its angle")


if __name__ == "__main__":
    main()
