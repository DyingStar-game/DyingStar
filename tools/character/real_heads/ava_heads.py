"""Ava-256's 256 people, ready to be learnt from: their heads laid on one another, and MediaPipe's landmarks of their photos
cast on those heads.

    python ava_heads.py photos.npz who.tsv

photos.npz: landmarks.py on two neutral front views of each person (data/<person>/<frame>_front.png, ../face_survey/ava).
who.tsv: per line "<person>\\t<male 0..1>\\t<years>\\t<seven FairFace shares, commas>\\t<beard 0..3, as seen>" -- ethnicity.py's
reading of the same photos and one look at the men's; it stays with the data.

-> heads.npz: heads (people, vertices, 3; mm, their size kept), their mean, the vertices they are laid by, who they are, how far
apart their lips are on the photos; marks_mean.npz: where each landmark falls on the mean head, how surely, and which one is its
mirror.
"""
import collections
import json
import os
import sys
from multiprocessing import Pool

import numpy as np
from scipy.optimize import linear_sum_assignment

import head
from ava_common import DATA, ROOT as AVA, load_ply, project

SIZE = np.array([667.0, 1024.0])  # the photos', px
# The mesh's own lines: each eye's opening from its outer corner (the right one) or its inner one (the left one), and the lips
# where they meet, all from the head's right to its left.
RIGHT_UP = [1363, 1362, 1361, 1368, 1369, 1370, 1371, 1372, 1373, 1374, 1375, 1376, 1377, 1378]
RIGHT_DOWN = [1363, 1364, 1390, 1389, 1388, 1387, 1386, 1385, 1515, 1384, 1383, 1382, 1381, 1380, 1379]
LEFT_UP = [5789, 5787, 5785, 5783, 5781, 5779, 5777, 5775, 5774, 5773, 5772, 5771, 5770, 5767, 5765]
LEFT_DOWN = [5789, 5790, 5791, 5792, 5793, 5794, 5796, 5798, 5799, 5802, 5804, 5806, 5808, 5810, 5811, 5765]
LIP_UP = [275, 1964, 272, 271, 270, 1584, 269, 1068, 268, 894, 3414, 4055, 5257, 4058, 4057, 4062, 4061, 4065, 4066, 4069, 4068,
          4073, 4080]
LIP_DOWN = [275, 1047, 278, 279, 1586, 280, 1070, 281, 895, 3198, 4100, 4101, 5258, 4096, 4097, 4092, 4093, 4091, 4086, 4087,
            4082, 4080]
CORNERS = [1363, 1379, 5789, 5765, 275, 4080]  # of the eyes and the mouth
CORNER_MARKS = [33, 133, 362, 263, 61, 291]    # the same ones as MediaPipe's
OUTER_EYES = 89.3   # mm between the eyes' outer corners, the mean of the 256: the photos' scale
LIP_REACH = 9.0     # mm around the lips' line that closing them moves
MEAN = np.load(os.path.join(AVA, "registration_vertices_mean.npy")).astype(float)
OUTER = np.load(os.path.join(AVA, "ava_outer.npy"))  # the vertices that are skin seen from outside


def mesh_faces(skin=False):
    """The captures' triangles; with skin, those outside alone."""
    out = []
    for line in open(os.path.join(AVA, "repo/assets/face_topology.obj")):
        if line.startswith("f "):
            f = [int(x.split("/")[0]) - 1 for x in line.split()[1:]]
            out += [[f[0], f[k], f[k + 1]] for k in range(1, len(f) - 1)]
    out = np.array(out)
    return out[np.isin(out, OUTER).all(1)] if skin else out


def in_photo(meta, frame, view, v):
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


def picture(path):
    """(person, frame, the capture's description) of one photo."""
    folder = os.path.dirname(path)
    with open(folder + "/meta.json") as f:
        return os.path.basename(folder), os.path.basename(path)[:6], json.load(f)


def cast_one(job):
    """One photo's landmarks on the mesh drawn over it, once its corners are set on the photo's."""
    path, points = job
    _, frame, meta = picture(path)
    uv, depth = project(meta, frame, "front", load_ply(f"{os.path.dirname(path)}/{frame}.ply"))
    p = points[:, :2] * SIZE
    return head.cast(uv, depth, mesh_faces(), p + (uv[CORNERS] - p[CORNER_MARKS]).mean(0))


def mirror_of(place):
    """The landmark of the other side of each of the first 468, from their places on a head."""
    p = place[:468].copy()
    for _ in range(2):
        far = ((p[:, None] * [-1, 1, 1] - p[None]) ** 2).sum(2)
        other = linear_sum_assignment(far + far.T)[1]
        p[:, 0] -= (p[:, 0] + p[other, 0]).mean() / 2
    assert (other[other] == np.arange(468)).all() and other[33] == 263 and other[61] == 291
    return other


def marks_mean(photos):
    faces = mesh_faces()
    with Pool(8) as pool:
        got = np.array(pool.map(cast_one, [(str(p), q) for p, q in zip(photos["paths"], photos["points"])], chunksize=4))
    tri = got[..., 0].astype(int)
    place = (MEAN[faces[np.maximum(tri, 0)]] * got[..., 1:, None]).sum(2)
    place[tri < 0] = np.nan
    mean = np.nanmedian(place, 0)
    np.savez(head.work("marks_mean.npz"), mean=mean, sd=np.nanstd(place, 0), found=(tri >= 0).mean(0), mirror=mirror_of(mean))
    print("landmarks cast on the meshes: %.3f found" % (tri >= 0).mean())


def read_people():
    """Each person's mesh, the mean of their two neutral frames."""
    who, heads = [], []
    for person in sorted(os.listdir(DATA)):
        path = f"{DATA}/{person}/meta.json"
        if os.path.exists(path):
            with open(path) as f:
                frames = json.load(f)["frames"]
            heads.append(np.mean([load_ply(f"{DATA}/{person}/{k}.ply") for k in frames], 0))
            who.append(person)
    return who, np.array(heads)


def laid_on_one_another(heads):
    front = OUTER[(MEAN[OUTER, 2] > 5) & (abs(MEAN[OUTER, 1]) < 85) & (abs(MEAN[OUTER, 0]) < 62)]
    mean = MEAN.copy()
    for _ in range(6):
        out = []
        for v in heads:
            r, t = head.rigid(v[front], mean[front])
            out.append(v @ r.T + t)
        out = np.array(out)
        mean = out.mean(0)
        r, t = head.rigid(mean[front], MEAN[front])
        mean = mean @ r.T + t
    spread = np.linalg.norm(out - mean, axis=2)[:, front]
    print("%d heads, laid by %d vertices: %.2f mm rms from their mean" % (len(out), len(front), np.sqrt((spread ** 2).mean())))
    return out, front


def closed(v):
    """A head with its lips brought together: the captures leave 3 mm between lips that touch on the photos."""
    up, down = (v[ids][np.argsort(v[ids][:, 0])] for ids in (LIP_UP, LIP_DOWN))
    x, y = v[:, 0], v[:, 1]
    near = (x > up[0, 0]) & (x < up[-1, 0]) & (v[:, 2] > up[:, 2].min() - 14) & (abs(y - up[:, 1].mean()) < 25)
    above, below = (np.stack([np.interp(x, line[:, 0], line[:, k]) for k in range(3)], 1) for line in (up, down))
    middle = (above + below) / 2
    upper = y >= middle[:, 1]
    share = 1 - head.step(0, 1, np.where(upper, y - above[:, 1], below[:, 1] - y) / LIP_REACH)
    shift = np.where(upper[:, None], middle - above, middle - below)
    shift[:, 0] = 0
    return v + (share * near)[:, None] * shift


def read_who(path, people):
    rows = {}
    with open(path) as f:
        for line in f:
            r = line.rstrip("\n").split("\t")
            rows[r[0]] = r[1:]
    return {"male": np.array([float(rows[p][0]) for p in people]), "age": np.array([float(rows[p][1]) for p in people]),
            "groups": np.array([[float(x) for x in rows[p][2].split(",")] for p in people]),
            "beard": np.array([float(rows[p][3]) for p in people])}


def main():
    photos = dict(np.load(sys.argv[1], allow_pickle=True))
    marks_mean(photos)
    people, heads = read_people()
    opened, front = laid_on_one_another(heads)
    heads = np.stack([closed(v) for v in opened])
    # How far apart the lips are on the photos: their eyes' outer corners give the scale.
    p = photos["points"][..., :2] * SIZE
    apart = (p[:, 14, 1] - p[:, 13, 1]) * OUTER_EYES / np.linalg.norm(p[:, 33] - p[:, 263], axis=1)
    of = collections.defaultdict(list)
    for path, gap in zip(photos["paths"], apart):
        of[os.path.basename(os.path.dirname(str(path)))].append(gap)
    np.savez_compressed(head.work("heads.npz"), heads=heads.astype(np.float32), opened=opened.astype(np.float32),
                        mean=heads.mean(0), front=front, who=people, lips_apart=np.array([np.mean(of[w]) for w in people]),
                        **read_who(sys.argv[2], people))


if __name__ == "__main__":
    main()
