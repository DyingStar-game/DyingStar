"""Where each of MediaPipe's landmarks lies on our heads as the game draws them: the photo reader's table (FaceFit).

    python reader_marks.py <people_shapes.json> <series> <former corr.npz> <corr.npz>

A photo is read by laying our head's landmarks on the photo's, so they must be where the detector sees them on our own pictures.
The first table (../face_survey/correspond.py) told it from one picture of the base model's neutral head: once faces had real
lids, noses and lips, the detector no longer saw them there. Here it is the median place over a few hundred random people, and how
far each landmark wanders from it says how much it counts in the fit (sureness). These people's mouths are shut, where the lips'
inner lines meet: each is laid on its own lip (own_lips).
<people_shapes.json>, <series>: looks.tscn --random's people and their pictures, as features.py's (hair and all: photos show it),
at --rise=5, about where photographers stand. <former corr.npz>: for the irises, read on the eyeballs, which this face has not.
Then: pack_face_fit.tscn --npz=<corr.npz> --reader=<ava_reader.npz>, and FaceFromPhoto.RENDER_LEAN measured again.
"""
import json
import sys
from types import SimpleNamespace

import numpy as np

import features
import head

HALF_SURE = 1.0  # mm: a landmark that wanders this far from its place counts half as much as one that never moves
CORNERS = [33, 133, 263, 362]  # the eyes', whose sureness the irises take
JAW = "FACS_aa_02"  # the shape key that takes the lower lip down and leaves the upper one
LOWER_EDGE = [146, 91, 181, 84, 17, 314, 405, 321, 375]  # the lower lip's edge, a landmark under each of the inner lines'


def sureness(seen):
    """Per landmark, how much it counts, 1 for a middling one inside the face: by its spread over the pictures, both sides alike."""
    spread = 1.4826 * np.nanmedian(abs(seen - np.nanmedian(seen, 0)), 0)
    off = np.hypot(spread[:, 0], spread[:, 1])  # across the face: its depth is a guess of the detector's
    off[:468] = (off[:468] + off[features.mark_mirror()]) / 2
    sure = HALF_SURE ** 2 / (HALF_SURE ** 2 + off ** 2)
    sure[468:] = sure[CORNERS].mean()
    return np.nan_to_num(sure / np.nanmedian(sure[[i for i in range(468) if i not in features.OVAL]]))


def own_lips(face, front, corner, bary, place):
    """The lips' inner lines each on its own lip, in place: the lower one's lay on the upper lip, which an open mouth pulled down."""
    drop = -face.target(JAW)[:, 1]
    moved = []
    for line, lower in ((features.IN_UP[1:-1], False), (features.IN_DOWN, True)):
        for mark, edge in zip(line, LOWER_EDGE):
            half = 0.6 * (drop[corner[edge]] * bary[edge]).sum()
            lip = front[((drop[front] > half) == lower).all(1)]
            _, t, b, off = head.closest_on_mesh(place[mark][None], face.rest, lip)
            corner[mark], bary[mark] = lip[t[0]], b[0]
            moved.append(off[0])
    print("the lips' inner lines laid on their own lips, %.1f mm away at most" % max(moved))


def main():
    face = head.Face()
    with open(sys.argv[1]) as f:
        shapes = json.load(f)["people"]
    former = np.load(sys.argv[3])
    drawn = features.Drawn(SimpleNamespace(head=face), shapes, sys.argv[2])
    seen = drawn.seen()
    corner, bary, place = drawn.places(seen)
    own_lips(face, drawn.front, corner, bary, place)
    sure = sureness(seen)
    vertices, weights, valid = former["vertices"].copy(), former["bary"].copy(), former["valid"].copy()
    face_only = slice(0, 468)
    vertices[face_only], weights[face_only], valid[face_only] = face.ids[corner[face_only]], bary[face_only], True
    before = (face.body[former["vertices"]] * former["bary"][..., None]).sum(1)
    off = np.linalg.norm(before[face_only] - place[face_only], axis=1)
    known = former["valid"][face_only]
    print("landmarks moved by %.1f mm (median), %.1f mm (one in ten)" % tuple(np.percentile(off[known], [50, 90])))
    print("sureness: %.2f to %.2f, the outline's %.2f" % (sure.min(), sure.max(), np.median(sure[sorted(features.OVAL)])))
    np.savez_compressed(sys.argv[4], vertices=vertices.astype(np.int32), bary=weights.astype(np.float32), valid=valid,
                        sureness=sure.astype(np.float32), depth_scale=former["depth_scale"])


if __name__ == "__main__":
    main()
