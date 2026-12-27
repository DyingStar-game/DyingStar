"""How far the captured heads are from their own people, told by what no camera misses: the edge of the far cheek on a photo.

    python outlines.py        (after population.py; Ava-256's photos from three quarters, their cameras known: ../face_survey/ava)

A capture is a mesh pulled until photos agree on its skin, and kept smooth where they have little to agree on: a bare cheek. Its edge
seen from three quarters should be the photo's all along the face. Our heads (keys.py) are laid on each capture and seen by the photo's
own camera, and the photo's edge is followed across theirs. Prints how much further out it is at each height, over what it is beside
the cheek (a photo's blur), what is left of that with the law's cheekbones (population.py CHEEKS, FORWARD), and how far forward they
should come.
"""
import glob
import json
import os
from multiprocessing import get_context

import cv2
import numpy as np

import ava_heads as ava
import head
from people import People
from population import CHEEKS, cheeks_forward, law_root

VIEWS = {"left": 1, "right": -1}   # and the side of the picture the far cheek is on
EYES = [1793, 85, 5847, 5767]      # the eyes' corners, in the captures' vertices
HEIGHTS = np.arange(8, -80, -2)    # mm over the eyes' line
CHEEK = (HEIGHTS <= -12) & (HEIGHTS >= -26)
BESIDE = ((HEIGHTS <= -54) & (HEIGHTS >= -76)) | (abs(HEIGHTS) <= 4)  # where a photo's edge is out by what it always is: its blur
REACH = 14                         # px each side of the edge it is looked for in
GAMMA = 2.2


def seen(meta, frame, view, v):
    """A head's vertices in a photo (px), and how many mm a pixel is at each: the camera's lens and all."""
    pose, camera = np.array(meta["head_pose"][frame]), meta["cameras"][view]
    k, place = np.array(camera["K"]), np.array(camera["T"])
    p = (v @ pose[:, :3].T + pose[:, 3]) @ place[:3, :3].T + place[:3, 3]
    x, y = p[:, 0] / p[:, 2], p[:, 1] / p[:, 2]
    k1, k2, p1, p2 = camera["distortion"]
    r = x * x + y * y
    far = 1 + k1 * r + k2 * r * r
    x, y = x * far + 2 * p1 * x * y + p2 * (r + 2 * x * x), y * far + p1 * (r + 2 * y * y) + 2 * p2 * x * y
    return np.stack([k[0, 0] * x + k[0, 2], k[1, 1] * y + k[1, 2]], 1), p[:, 2] / k[0, 0]


def edge(v, faces, px, mm, side, eyes):
    """Per height, the point of a head furthest out on [side] of the photo: x, y (px), mm a pixel."""
    a, b = (np.concatenate([faces[:, i] for i in k]) for k in ((0, 1, 2), (1, 2, 0)))
    front = np.minimum(v[a, 2], v[b, 2]) > -60
    a, b = a[front], b[front]
    out = np.full((len(HEIGHTS), 3), np.nan)
    for k, height in enumerate(eyes + HEIGHTS):
        up, down = v[a, 1] - height, v[b, 1] - height
        cut = np.flatnonzero(up * down < 0)
        t = up[cut] / (up[cut] - down[cut])
        points = px[a[cut]] * (1 - t)[:, None] + px[b[cut]] * t[:, None]
        if len(cut):
            i = (side * points[:, 0]).argmax()
            out[k] = *points[i], mm[a[cut[i]]]
    return out


def photo_edge(picture, at, out):
    """How far (px) along [out] from [at] a lit skin gives way to the dark behind it; NaN where hair or a lamp is there."""
    s = np.arange(-REACH, REACH + 0.01, 0.25)
    where = at[:, None] + s * out[:, None]
    line = cv2.remap(picture, where[:1].astype(np.float32), where[1:].astype(np.float32), cv2.INTER_LINEAR)[0]
    skin, behind = np.median(line[:14]), np.median(line[-14:])
    if skin < 2 or behind > 0.25 * skin:
        return np.nan
    half = (skin + behind) / 2
    falls = np.flatnonzero((line[:-1] >= half) & (line[1:] < half))
    between = np.count_nonzero((line < 0.8 * skin + 0.2 * behind) & (line > 0.2 * skin + 0.8 * behind))
    if len(falls) != 1 or between >= 16:
        return np.nan
    i = falls[0]
    return s[i] + 0.25 * (line[i] - half) / (line[i] - line[i + 1])


def look(job):
    """One photo: per height, how far out (mm) its edge is, our head's, and ours with its cheeks 1 mm forward, over the capture's."""
    capture, ours, forward, laid_by, folder, frame, view = job
    with open(folder + "/meta.json") as f:
        meta = json.load(f)
    v = ava.load_ply(f"{folder}/{frame}.ply")
    r, t = head.rigid(capture[ava.OUTER], v[ava.OUTER])
    s = laid_by
    heads = [(v, SKIN)] + [((s[1] * p @ s[0].T + s[2]) @ r.T + t, FACES) for p in (ours, ours + forward)]
    side, eyes = VIEWS[view], v[EYES, 1].mean()
    edges = [edge(p, faces, *seen(meta, frame, view, p), side, eyes) for p, faces in heads]
    picture = cv2.imread(f"{folder}/{frame}_{view}.png").astype(np.float32) / 255
    picture = cv2.GaussianBlur((picture ** GAMMA).mean(2) * 255, (0, 0), 0.6)
    along = np.gradient(edges[0][:, :2], axis=0)
    out = np.stack([side * abs(along[:, 1]), -side * along[:, 0] * np.sign(along[:, 1])], 1) / np.hypot(*along.T)[:, None]
    got = np.full((len(HEIGHTS), 3), np.nan)
    for k in np.flatnonzero(np.isfinite(out).all(1)):
        got[k, 0] = photo_edge(picture, edges[0][k, :2], out[k])
        got[k, 1:] = [(e[k, :2] - edges[0][k, :2]) @ out[k] for e in edges[1:]]
    return got * edges[0][:, 2:]


def main():
    global SKIN, FACES
    face = head.Face()
    people = People(face)
    keys = np.load(head.work("keys.npz"))
    fields = keys["fields"][1:].astype(float)
    forward = np.tensordot(cheeks_forward(face, fields, law_root()), fields, 1)
    ours = people.bases + np.load(head.work("clean.npz"))["fields"]
    captures = np.load(head.work("heads.npz"))["heads"].astype(float)
    SKIN = ava.mesh_faces(skin=True)
    FACES = face.faces[(face.rest[face.faces][:, :, 2] > -45).all(1)]
    jobs, whose = [], []
    for i, who in enumerate(people.who):
        laid_by = head.similarity(ours[i][people.seen], people.captured[i][people.seen], True)
        for path in sorted(glob.glob(f"{ava.DATA}/{who}/*.ply")):
            for view in VIEWS:
                jobs.append((captures[i], ours[i], forward, laid_by, os.path.dirname(path), os.path.basename(path)[:-4], view))
                whose.append(i)
    with get_context("fork").Pool(min(10, os.cpu_count())) as pool:
        got = np.array(pool.map(look, jobs, 8))
    each = np.array([np.nanmean(got[np.array(whose) == i], 0) for i in range(people.count)])
    out, gives = each[..., 0] - each[..., 1], each[..., 2] - each[..., 1]
    shaven = people.beard < 0.15
    random = np.random.default_rng(0)
    for name, of in (("women", ~people.male), ("men", people.male), ("men, no beard", people.male & shaven)):
        def travel(some):
            far, by = np.nanmedian(out[some], 0), np.nanmedian(gives[some], 0)
            return ((far - far[BESIDE].mean()) * by)[CHEEK].sum() / (by ** 2)[CHEEK].sum()
        of = np.flatnonzero(of)
        low, high = np.percentile([travel(random.choice(of, len(of))) for _ in range(300)], (5, 95))
        far = np.nanmedian(out[of], 0)
        print("%s (%d): cheekbones %.1f mm further forward (%.1f to %.1f)" % (name, len(of), travel(of), low, high))
        print("   mm under the eyes ", *("%5d" % -h for h in HEIGHTS[4::3]))
        left = far - CHEEKS["female" if name == "women" else "male"] * np.nanmedian(gives[of], 0)
        for what, edges in (("edge further out  ", far), ("   with the law's  ", left)):
            print("   " + what, *("%+5.2f" % x for x in (edges - edges[BESIDE].mean())[4::3]))


if __name__ == "__main__":
    main()
