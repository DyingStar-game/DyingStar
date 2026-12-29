#!/usr/bin/env python3
"""Real faces for the network that reads a face's shape (shape_train.py), cut as the game cuts one for it (FaceDetectNative.Shape):
the face alone, its eyes level.

    .venv/bin/python shape_crops.py <look_crops.py's labels.npz> <Ava-256's landmarks.jsonl>[,<smiling>[,<turned>]] <out dir>
        [<left out.txt>]
    .venv/bin/python shape_crops.py --drawn <look_views.tscn's folder> <face_landmarker.task>

photos.npy, photos.npz   FFHQ's (N x SIZE x SIZE x 3 bytes; "male", "years"), whose shape nobody knows: every adult alone on theirs, but
                         those of <left out.txt> (numbers, one a line: the photos the game is judged on)
photos.points.npy        their 478 landmarks as they fall on those cuts, -1 to 1 from side to side
relief/views.tsv         the squares of them ../real_heads/david.py is to read, for shape_relief.py
marks.f32                who each of them shows and its landmarks, for shape_marks.tscn to tell what they say of its shape
people.npy, people.npz   Ava-256's 256 people from the front and aside, whose heads were captured: "who", "camera", "turn", and how much
                         of each of face_population.json's keys theirs has ("face": ../real_heads/keys.py) and the mean one of people
                         like them ("usual"); then, "smiling", from the front as they smile; then turned a little; people.points.npy,
                         their landmarks
people.f32               as marks.f32, those photos of theirs from the front, numbered by their place in people.npy
relief_people/views.tsv  as relief/views.tsv, of people.npy's photos

<landmarks.jsonl>, <smiling>, <turned>: dump_landmarks.tscn's on Ava's photos (../real_heads/README.md, 10.), at rest, smiling (ava/
fetch.py, --smiles) and turned a little (--between), developed (ava/develop.py): as they come they are dark and greenish, like no photo of
a player's. All of it stays beside the photos (~/datasets).

--drawn: views_<seed>.points.npy, MediaPipe's landmarks on each of our own pictures, the same way (NaN where it sees no face).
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
SIZE = 256
RELIEF = 1.9  # the side of the square David reads, in the face's heights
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


def placed(points, framed):
    """Landmarks (n x 478 x 2 and more, px) as they fall on what is cut of a photo by [framed] (n x 4 x 2): -1 to 1 from side to side."""
    out = np.zeros((len(points), points.shape[1], 2), np.float32)
    for k, (p, marks) in enumerate(zip(points, framed)):
        right, down, centre = axes(*marks)
        out[k] = np.linalg.solve(np.stack([right, down], 1), (p[:, :2] - centre).T).T
    return out


def _marks(job):
    """MediaPipe's landmarks on a run of our pictures."""
    import mediapipe as mp
    from landmarks import _init
    path, first, count, side, model = job
    _init(model)
    from landmarks import _landmarker
    out = np.full((count, 478, 2), np.nan, np.float32)
    pictures = np.memmap(path, np.uint8, "r", offset=first * side * side * 3, shape=(count, side, side, 3))
    for k in range(count):
        found = _landmarker.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=np.ascontiguousarray(pictures[k]))).face_landmarks
        if found:
            out[k] = [[2 * p.x - 1, 2 * p.y - 1] for p in found[0]]
    return out


def drawn(folder, model, side=340, run=500):
    """views_<seed>.points.npy, of every views_<seed>.bin of a folder."""
    for name in sorted(os.listdir(folder)):
        if name.startswith("views_") and name.endswith(".bin"):
            path = os.path.join(folder, name)
            count = os.path.getsize(path) // (side * side * 3)
            with ProcessPoolExecutor(6) as pool:
                out = np.concatenate(list(pool.map(_marks, [(path, k, min(run, count - k), side, model) for k in range(0, count, run)])))
            np.save(path[:-4] + ".points.npy", out)
            print("%s: %d pictures, a face seen on %d" % (name, count, np.isfinite(out[:, 0, 0]).sum()), flush=True)


def cut(jobs, path):
    out = np.lib.format.open_memmap(path, mode="w+", dtype=np.uint8, shape=(len(jobs), SIZE, SIZE, 3))
    with ProcessPoolExecutor(6) as pool:
        for k, picture in enumerate(pool.map(crop, jobs, chunksize=32)):
            out[k] = picture
    out.flush()


def squares(folder, names, paths, points):
    """What David is to read of these photos: views.tsv."""
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "views.tsv"), "w") as f:
        for name, path, (top, chin) in zip(names, paths, np.asarray(points)[:, (10, 152), :2]):
            side = RELIEF * np.hypot(*(top - chin))
            f.write("%s\t%s\t%.1f\t%.1f\t%.1f\n" % (name, path, *((top + chin) / 2 - side / 2), side))


def true_faces():
    """Per person of Ava's: their face, the mean one of their origin, sex and age (keys' weights), whether a man, how old, their group."""
    import head
    import population
    from people import People

    people = People(head.Face())
    keys = np.load(head.work("keys.npz"))
    amounts = keys["amounts"]
    with open(population.PATH) as f:
        law = json.load(f)
    cheeks = np.r_[0, population.cheeks_forward(people.head, keys["fields"][1:].astype(float), population.law_root())]
    group_of = {v: k for k, v in population.GROUPS.items()}
    group_of[4] = "East Asian"  # (Southeast Asian people: the game has one for both)
    out = {}
    for i, who in enumerate(people.who):
        sex = "male" if people.male[i] else "female"
        older = (people.age[i] - law["mean_age"]) / 15
        mean = np.array(law["means"][group_of[people.group[i]]][sex]) + np.array(law["per_15_years"][sex]) * older
        # (The captures have the cheekbones too far back, which their mean face was then given: theirs too.)
        out[who] = (amounts[i] + population.CHEEKS[sex] * cheeks, mean, bool(people.male[i]), float(people.age[i]), people.group[i])
    return out


def rows(numbers, male, years, group, points):
    """marks.f32's: photos' [numbers], who they show, their landmarks (px), people alike one after the other."""
    kind = np.stack([male, np.clip(np.round(years / 6) * 6, 18, 84)], 1)  # (as few kinds of people as will do)
    out = np.c_[numbers, kind, np.eye(7)[group], points.reshape(len(points), -1)]
    return out[np.lexsort((group, kind[:, 1], kind[:, 0]))].astype(np.float32)


def main():
    if sys.argv[1] == "--drawn":
        drawn(*sys.argv[2:4])
        return
    labels, marks, folder = np.load(sys.argv[1]), sys.argv[2].split(","), sys.argv[3]
    left_out = np.loadtxt(sys.argv[4], int, ndmin=1) if len(sys.argv) > 4 else []
    os.makedirs(folder, exist_ok=True)
    y, points = labels["y"], labels["points"]
    good = np.flatnonzero((y[:, 1] >= 18) & (y[:, 17] == 1) & ~np.isin(labels["ids"].astype(int), left_out))
    ids = [str(i).zfill(5) for i in labels["ids"][good]]
    paths = [os.path.join(FFHQ, i[:2] + "000", i + ".png") for i in ids]
    squares(os.path.join(folder, "relief"), ids, paths, points[good] * 1024.0)
    cut([(path, points[k][list(FRAMED_BY), :2] * 1024.0) for path, k in zip(paths, good)], os.path.join(folder, "photos.npy"))
    np.savez(os.path.join(folder, "photos.npz"), ids=ids, male=y[good, 0] > 0.5, years=y[good, 1])
    np.save(os.path.join(folder, "photos.points.npy"), placed(points[good] * 1024.0, points[good][:, list(FRAMED_BY), :2] * 1024.0))
    rows(np.arange(len(good)), y[good, 0] > 0.5, y[good, 1], labels["groups"][good].argmax(1), points[good] * 1024.0).tofile(
        os.path.join(folder, "marks.f32"))
    print(len(ids), "photos", flush=True)
    true, jobs, told, theirs = true_faces(), [], [], []
    for kind, path in enumerate(marks):
        with open(path) as f:
            for one in map(json.loads, f):
                who, camera = os.path.basename(os.path.dirname(one["path"])), os.path.splitext(one["path"])[0].split("_")[-1]
                if one["found"] and who in true and camera.rstrip("0123456789") in ("front", "left", "right"):
                    theirs.append(np.array(one["points"]).reshape(-1, 3))
                    jobs.append((one["path"], theirs[-1][list(FRAMED_BY), :2]))
                    told.append((who, camera, one["turn"], *true[who], kind == 1))
    cut(jobs, os.path.join(folder, "people.npy"))
    np.save(os.path.join(folder, "people.points.npy"), placed(np.array(theirs), [marks for _, marks in jobs]))
    names = ["%s_%s" % (one[0], os.path.splitext(os.path.basename(path))[0]) for one, (path, _) in zip(told, jobs)]
    squares(os.path.join(folder, "relief_people"), names, [path for path, _ in jobs], theirs)
    who, camera, turn, face, usual, male, years, group, smiling = (np.array(of) for of in zip(*told))
    np.savez(os.path.join(folder, "people.npz"), who=who, camera=camera, turn=turn, face=face.astype(np.float32),
             usual=usual.astype(np.float32), male=male, years=years, smiling=smiling)
    front = np.flatnonzero(camera == "front")
    rows(front, male[front], years[front], group[front], np.array(theirs)[front]).tofile(os.path.join(folder, "people.f32"))
    print(len(jobs), "pictures of", len(set(who)), "people,", smiling.sum(), "of them as they smile")


if __name__ == "__main__":
    main()
