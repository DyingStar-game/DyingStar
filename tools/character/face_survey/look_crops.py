#!/usr/bin/env python3
"""Every labelled photo of FFHQ, cut as the game cuts one for its network (FaceDetectNative.Traits), with what its labels say.

    .venv/bin/python look_crops.py <out dir>

Reads the survey's landmarks (landmarks.py: survey/adults_lm.npz, teens_lm.npz), the sex and the origins FairFace reads
(ethnicity.py: survey/ethnicity.npz, ethnicity_teens.npz) and ffhq-features' labels (features/json). Writes crops.npy (N x 176 x 176
x 3 bytes: the eyes and the mouth level, the hair in the frame) and labels.npz: what look_train.py learns who people are from, and
look_views.tscn's backdrops (--backs). 35 622 photos, 6 minutes. They stay beside the photos (~/datasets), never in the project.
"""
import json
import os
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from PIL import Image

FFHQ = os.path.expanduser("~/datasets/ffhq")
SIZE = 176
# MediaPipe's irises and the mouth's corners: what a photo is framed by.
FRAMED_BY = (468, 473, 61, 291)
COLOURS = ("black", "brown", "blond", "gray", "red", "other")
# labels.npz's "y", a column each: what ffhq-features says of a photo's first face.
LABELS = ("male", "age", "bald", "hair hidden", *COLOURS, "moustache", "beard", "sideburns", "lip make-up", "eye make-up", "hat",
          "glasses", "faces")


def axes(eye_l, eye_r, mouth_l, mouth_r):
    """The crop's half width and half height (level with the eyes and the mouth) and its centre: FFHQ's own framing."""
    eyes = (eye_l + eye_r) / 2
    across = eye_r - eye_l
    down = (mouth_l + mouth_r) / 2 - eyes
    x = across - np.array([-down[1], down[0]])
    x *= max(np.hypot(*across) * 2.0, np.hypot(*down) * 1.8) / np.hypot(*x)
    return x, np.array([-x[1], x[0]]), eyes + down * 0.1


def crop(job):
    """One photo's crop: (its number, the picture)."""
    number, path, points = job
    picture = Image.open(path).convert("RGB")
    x, y, centre = axes(*(points[i, :2] * picture.width for i in FRAMED_BY))
    corners = np.stack([centre - x - y, centre - x + y, centre + x + y, centre + x - y])
    shrunk = max(1, int(2 * np.hypot(*x) // (SIZE * 1.5)))
    if shrunk > 1:
        picture = picture.reduce(shrunk)
    out = picture.transform((SIZE, SIZE), Image.QUAD, (corners / shrunk).reshape(-1).tolist(), Image.BILINEAR)
    return number, np.asarray(out)


def label(path):
    """LABELS' values for a photo; None where ffhq-features found no face."""
    faces = json.load(open(os.path.join(FFHQ, "features/json", os.path.basename(path)[:5] + ".json")))
    if not faces:
        return None
    face = faces[0]["faceAttributes"]
    hair, beard, makeup = face["hair"], face["facialHair"], face["makeup"]
    colours = {c["color"]: c["confidence"] for c in hair["hairColor"]}
    return [face["gender"] == "male", face["age"], hair["bald"], hair["invisible"], *[colours.get(c, 0.0) for c in COLOURS],
            beard["moustache"], beard["beard"], beard["sideburns"], makeup["lipMakeup"], makeup["eyeMakeup"],
            any(a["type"] == "headwear" for a in face["accessories"]), face["glasses"] != "NoGlasses", len(faces)]


def survey():
    """Every photo the survey has landmarks and origins of: its path, points, seven origins' odds, two sexes' odds."""
    out = []
    for marks, origins in (("adults_lm.npz", "ethnicity.npz"), ("teens_lm.npz", "ethnicity_teens.npz")):
        marks = np.load(os.path.join(FFHQ, "survey", marks), allow_pickle=True)
        origins = np.load(os.path.join(FFHQ, "survey", origins), allow_pickle=True)
        at = {path: k for k, path in enumerate(origins["paths"])}
        groups, sexes = origins["groups"], origins["sexes"]  # read once: each access reads the file again
        for path, points in zip(marks["paths"], marks["points"]):
            if path in at and np.isfinite(points[:, :2]).all() and np.ptp(points[:, 0]) > 0.05:
                out.append((path, np.array(points, np.float64), groups[at[path]], sexes[at[path]]))
    return out


def main():
    """Cuts them all."""
    folder = sys.argv[1]
    os.makedirs(folder, exist_ok=True)
    seen = [(*one, label(one[0])) for one in survey()]
    kept = [one for one in seen if one[4] is not None]
    print(len(seen), "photos,", len(kept), "labelled", flush=True)
    crops = np.lib.format.open_memmap(os.path.join(folder, "crops.npy"), mode="w+", dtype=np.uint8, shape=(len(kept), SIZE, SIZE, 3))
    with ProcessPoolExecutor(12) as pool:
        for number, picture in pool.map(crop, [(k, one[0], one[1]) for k, one in enumerate(kept)], chunksize=32):
            crops[number] = picture
            if number % 5000 == 0:
                print(number, flush=True)
    crops.flush()
    np.savez(os.path.join(folder, "labels.npz"), ids=np.array([os.path.basename(one[0])[:5] for one in kept]),
             y=np.array([one[4] for one in kept], np.float32), groups=np.array([one[2] for one in kept], np.float32),
             sexes=np.array([one[3] for one in kept], np.float32), points=np.array([one[1] for one in kept], np.float32))


if __name__ == "__main__":
    main()
