"""How MediaPipe's landmarks lie on photos, off the place of our head where they are supposed to: the photo reader's errors (FaceFit).

    python misread.py <people> <photos.jsonl> <corr.npz> <misread.npz>

A detector reads a whole brow, a jaw or a cheek's edge a few millimetres off, all its landmarks together, and more so on an unusual
face, which it draws back to a usual one. Taken for noise of each landmark, that went into the faces made from photos. It is learnt
on the 256 people, whose heads are known: their head as the game wears it is stood before each photo of theirs, and what is left
between its landmarks and the photo's is the reader's. Told apart, for the photo of a face and for one turned aside:
  usual   what it does to everybody
  ways    the WAYS main ways it errs from one photo to the next, one deviation each
  unsure  how far each landmark still is once both are told
All in metres on the head, in its own directions. No photo nor anybody's face comes out of here, only how a detector errs over all.

<people>: looks.tscn's <name> for people.json. <photos.jsonl>: dump_landmarks.tscn's on Ava-256's photos (*_front, *_left, *_right).
<corr.npz>: reader_marks.py's. Then: pack_face_fit.tscn --misread=<misread.npz>.

(What a photo adds to the same head drawn by the game was learnt too, for PhotoMirror to set a whole face right by: it took the faces
further from the true ones, and is gone.)
"""
import json
import os
import sys
from multiprocessing import Pool

import numpy as np

import features

WAYS = 40
FLOOR = 0.15e-3        # m: no landmark is surer than this
TOLD = 0.5             # a landmark that shows on fewer photos of a kind, or less than this, is told by none
IRISES = [473, 476, 475, 474, 477, 468, 471, 470, 469, 472]  # each iris landmark's on the other eye
MARKS = 478


def similarity(head, seen, count):
    count = count / count.sum()
    mh, ms = count @ head, count @ seen
    u, size, vt = np.linalg.svd(((seen - ms) * count[:, None]).T @ (head - mh))
    flip = np.array([1, 1, np.sign(np.linalg.det(u @ vt))])
    turn = u @ np.diag(flip) @ vt
    scale = (size * flip).sum() / (count @ ((head - mh) ** 2).sum(1))
    return scale, turn, ms - scale * turn @ mh


def shown(normals, sure, turn):
    """What each landmark counts, as its skin faces the camera (FaceFitNative.Visible)."""
    t = np.clip((normals @ turn[2] - 0.05) / 0.3, 0, 1)
    return sure * t * t * (3 - 2 * t)


def turned(v):
    angle = np.linalg.norm(v)
    x, y, z = v / max(angle, 1e-15)
    k = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return np.eye(3) + np.sin(angle) * k + (1 - np.cos(angle)) * k @ k


def errors(head, normals, sure, points, near):
    """The head stood before a photo as near as it was taken (FaceFitNative.Settle) -> how far each landmark of the photo is from its own,
    in the head's directions (m), and what it counts there."""
    seen = points * [1, -1, -1]
    scale, turn, at = similarity(head, seen, sure)
    scale, turn, at = similarity(head, seen, shown(normals, sure, turn))
    middle = sure @ head / sure.sum()
    at = turn @ middle * scale + at
    for step in range(12):
        count = shown(normals, sure, turn)
        x, y, z = turn @ (head - middle).T
        f = 1 / (1 - near * z)
        bend, one, none = f * f * near, np.ones(len(x)), np.zeros(len(x))
        off = np.stack([(seen[:, 0] - at[0]) / scale - x * f, (seen[:, 1] - at[1]) / scale - y * f])
        if step == 11:
            break
        rows = np.stack([[x * bend * y, z * f - x * bend * x, -y * f, one, none, x * f],
                         [-z * f + y * bend * y, -y * bend * x, x * f, none, one, y * f]])  # axis, unknown, landmark
        normal = np.einsum("aui,i,avi->uv", rows, count, rows)
        d = np.linalg.solve(normal, np.einsum("aui,i,ai->u", rows, count, off))
        turn = turned(d[:3]) @ turn
        at = at + np.array([d[3], d[4], 0]) * scale
        scale *= np.exp(d[5])
    return np.c_[off.T, none] @ turn, count / sure


def _errors(job):
    return errors(*job)


def read(path):
    with open(path) as f:
        return [e for e in map(json.loads, f) if e["found"]]


def distance(folder, frame, camera):
    """From the camera to the head, m."""
    with open(os.path.join(folder, "meta.json")) as f:
        meta = json.load(f)
    pose, to = np.array(meta["head_pose"][frame]), np.array(meta["cameras"][camera]["T"])
    far = np.linalg.norm(to[:3, :3] @ pose[:, 3] + to[:3, 3])
    return far / 1000 if far > 20 else far


def learn(e, count, both_sides):
    """{usual, ways, unsure} of errors (photos, landmarks, 3)."""
    told = count.mean(0) > TOLD
    e = np.where(told[None, :, None], e, 0.0)
    if both_sides:
        e = np.concatenate([e, e[:, MIRROR] * [-1, 1, 1]])
    usual = e.mean(0)
    own = (e - usual).reshape(len(e), -1)
    size, way = np.linalg.eigh(own.T @ own / len(own))
    ways = (np.sqrt(np.maximum(size[::-1][:WAYS], 0)) * way[:, ::-1][:, :WAYS]).T
    left = np.maximum((own ** 2).mean(0) - (ways ** 2).sum(0), 0).reshape(-1, 3).sum(1) / 2  # (across the photo: two directions)
    rms = 1000 * np.sqrt((own.reshape(len(e), -1, 3)[:, told] ** 2).sum(2).mean())
    print("  %d photos, %d landmarks: usual %.2f mm, a photo's own %.2f, once its ways are told %.2f" % (
        len(e), told.sum(), 1000 * np.sqrt((usual[told] ** 2).sum(1).mean()), rms, 1000 * np.sqrt(2 * left[told].mean())))
    return usual, ways.reshape(WAYS, MARKS, 3), np.where(told, np.sqrt(left + FLOOR ** 2), 0.0)


def main():
    global MIRROR
    MIRROR = np.r_[features.mark_mirror(), IRISES]
    people, photos = sys.argv[1], read(sys.argv[2])
    corr = np.load(sys.argv[3])
    sure = np.where(corr["valid"], corr["sureness"], 0).astype(float)
    with open(people + "_looks.json") as f:
        names = list(json.load(f))
    marks = np.fromfile(people + "_marks.f32", np.float32).astype(float).reshape(len(names), 2, MARKS, 3)
    jobs, of = [], []
    for e in photos:
        folder, name = os.path.split(e["path"])
        frame, camera = name[:-len(".png")].split("_")
        who = os.path.basename(folder)
        if camera in ("front", "left", "right"):
            jobs.append((*marks[names.index(who)], sure, np.array(e["points"]).reshape(-1, 3), 1 / distance(folder, frame, camera)))
            of.append((camera, e["turn"]))
    with Pool(12) as pool:
        off, count = (np.array(x) for x in zip(*pool.map(_errors, jobs, chunksize=16)))
    kind, turn = (np.array(x) for x in zip(*of))
    print("photos of a face:")
    front = kind == "front"
    readings = [learn(off[front], count[front], True)]
    print("turned aside (the nose to the picture's right; the others in a mirror):")
    side = (kind == "left") | (kind == "right")
    mirrored = (turn[side] < 0)[:, None, None]
    readings.append(learn(np.where(mirrored, off[side][:, MIRROR] * [-1, 1, 1], off[side]),
                          np.where(mirrored[..., 0], count[side][:, MIRROR], count[side]), False))
    usual, ways, unsure = (np.array(x).astype(np.float32) for x in zip(*readings))
    np.savez_compressed(sys.argv[4], usual=usual, ways=ways, unsure=unsure, mirror=MIRROR.astype(np.int32))


if __name__ == "__main__":
    main()
