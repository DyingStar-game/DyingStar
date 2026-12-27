#!/usr/bin/env python3
"""Real faces for the network that reads a face's shape (shape_train.py), cut as the game cuts one for it (FaceDetectNative.Shape):
the face alone, its eyes level.

    .venv/bin/python shape_crops.py <look_crops.py's labels.npz> <Ava-256's landmarks.jsonl> <out dir> [photos=16000]

photos.npy, photos.npz   FFHQ's (N x SIZE x SIZE x 3 bytes; "male", "years"), whose shape nobody knows: what a photo looks like
marks.f32                who each of them shows and its landmarks, for shape_marks.tscn to tell what they say of its shape
people.npy, people.npz   Ava-256's 256 people from the front and aside, whose heads were captured: "who", "camera", "turn", and how much
                         of each of face_population.json's keys theirs has ("face": ../real_heads/keys.py) and the mean one of people
                         like them ("usual")

<landmarks.jsonl>: dump_landmarks.tscn's on Ava's photos (../real_heads/README.md, 9.). All of it stays beside the photos
(~/datasets).
"""
import json
import os
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "../real_heads")]
from look_crops import FRAMED_BY  # noqa: E402

FFHQ = os.path.expanduser("~/datasets/ffhq/images1024x1024")
SIZE = 192
# Half the square, in the eyes' distances or from the eyes to the mouth, and how far down between them its middle is.
WIDE, TALL, DOWN = 1.5, 1.35, 0.35


def axes(eye_l, eye_r, mouth_l, mouth_r):
    """The crop's half width and half height and its centre."""
    eyes = (eye_l + eye_r) / 2
    across = eye_r - eye_l
    down = (mouth_l + mouth_r) / 2 - eyes
    x = across - np.array([-down[1], down[0]])
    x *= max(np.hypot(*across) * WIDE, np.hypot(*down) * TALL) / np.hypot(*x)
    return x, np.array([-x[1], x[0]]), eyes + down * DOWN


def crop(job):
    path, points = job
    picture = Image.open(path).convert("RGB")
    x, y, centre = axes(*(points[i] for i in range(4)))
    corners = np.stack([centre - x - y, centre - x + y, centre + x + y, centre + x - y])
    shrunk = max(1, int(2 * np.hypot(*x) // (SIZE * 1.5)))
    if shrunk > 1:
        picture = picture.reduce(shrunk)
    return np.asarray(picture.transform((SIZE, SIZE), Image.QUAD, (corners / shrunk).reshape(-1).tolist(), Image.BILINEAR))


def cut(jobs, path):
    out = np.lib.format.open_memmap(path, mode="w+", dtype=np.uint8, shape=(len(jobs), SIZE, SIZE, 3))
    with ProcessPoolExecutor(6) as pool:
        for k, picture in enumerate(pool.map(crop, jobs, chunksize=32)):
            out[k] = picture
    out.flush()


def true_faces():
    """Per person of Ava's: their face, the mean one of their origin, sex and age (keys' weights), whether a man, how old."""
    import head
    import population
    from people import People

    people = People(head.Face())
    keys = np.load(head.work("keys.npz"))
    amounts = keys["amounts"]
    with open(population.PATH) as f:
        law = json.load(f)
    root = np.zeros((len(law["spread"]),) * 2)
    for k, row in enumerate(law["spread"]):
        root[k, :len(row)] = row
    cheeks = np.r_[0, population.cheeks_forward(people.head, keys["fields"][1:].astype(float), root)]
    group_of = {v: k for k, v in population.GROUPS.items()}
    group_of[4] = "East Asian"  # (Southeast Asian people: the game has one for both)
    out = {}
    for i, who in enumerate(people.who):
        sex = "male" if people.male[i] else "female"
        older = (people.age[i] - law["mean_age"]) / 15
        mean = np.array(law["means"][group_of[people.group[i]]][sex]) + np.array(law["per_15_years"][sex]) * older
        # (The captures have women's cheeks too far back, which their mean face was then given: theirs too.)
        out[who] = (amounts[i] + population.CHEEKS[sex] * cheeks, mean, bool(people.male[i]), float(people.age[i]))
    return out


def main():
    labels, marks, folder = np.load(sys.argv[1]), sys.argv[2], sys.argv[3]
    most = int(sys.argv[4]) if len(sys.argv) > 4 else 16000
    os.makedirs(folder, exist_ok=True)
    y, points = labels["y"], labels["points"]
    good = np.flatnonzero((y[:, 1] >= 18) & (y[:, 17] == 1))
    good = np.sort(np.random.default_rng(3).permutation(good)[:most])
    ids = [str(i).zfill(5) for i in labels["ids"][good]]
    cut([(os.path.join(FFHQ, i[:2] + "000", i + ".png"), points[k][list(FRAMED_BY), :2] * 1024.0) for i, k in zip(ids, good)],
        os.path.join(folder, "photos.npy"))
    np.savez(os.path.join(folder, "photos.npz"), ids=ids, male=y[good, 0] > 0.5, years=y[good, 1])
    kind = np.stack([y[good, 0] > 0.5, np.clip(np.round(y[good, 1] / 6) * 6, 18, 84)], 1)  # (as few kinds of people as will do)
    group = labels["groups"][good].argmax(1)
    rows = np.c_[np.arange(len(good)), kind, np.eye(7)[group], points[good].reshape(len(good), -1) * 1024.0]
    rows[np.lexsort((group, kind[:, 1], kind[:, 0]))].astype(np.float32).tofile(os.path.join(folder, "marks.f32"))
    print(len(ids), "photos", flush=True)
    true, jobs, told = true_faces(), [], []
    with open(marks) as f:
        for one in map(json.loads, f):
            who, camera = os.path.basename(os.path.dirname(one["path"])), os.path.splitext(one["path"])[0].split("_")[-1]
            if one["found"] and who in true and camera in ("front", "left", "right"):
                jobs.append((one["path"], np.array(one["points"]).reshape(-1, 3)[list(FRAMED_BY), :2]))
                told.append((who, camera, one["turn"], *true[who]))
    cut(jobs, os.path.join(folder, "people.npy"))
    np.savez(os.path.join(folder, "people.npz"), who=[t[0] for t in told], camera=[t[1] for t in told], turn=[t[2] for t in told],
             face=np.array([t[3] for t in told], np.float32), usual=np.array([t[4] for t in told], np.float32), male=[t[5] for t in told],
             years=[t[6] for t in told])
    print(len(jobs), "pictures of", len({t[0] for t in told}), "people")


if __name__ == "__main__":
    main()
