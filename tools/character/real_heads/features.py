"""Each of the 256 heads with its features where the person's photos show them.

    python features.py [<people_shapes.json> <series>]      (without them: the places read last time, marks_ours.npz)

The captures tell a face's surface well, but not what is drawn on it: lids, corners of the eyes and the mouth, edges of the lips
and the nostrils slid by 1 to 2 mm from a person to the next. MediaPipe reads those on photos; so that it reads the same thing on
both sides, where each of its landmarks falls on our own heads is first read on our own pictures of these people. The surface
stays, the features slide on it.

<people_shapes.json>: looks.tscn's, for these people as they were drawn; <series>: that drawing's folder, photo_pairs.tscn --bare
--front --rise=5 --poses, with landmarks.py's lm.npz.
-> targets_photos.npz: targets as targets.npz's.

The lips' places are not read on our pictures, but where our lips are painted (painted_lips): there is where photos show them end, all round
to the corners, within half a millimetre (512 photos of these people, by how red it is). Read, they ran away: the heads sculpted from photos
have a fold past the mouth's corner, the detector took its end for the corner, that place of our head was laid on the photos', and the painted
lips drew back from it, further at each round. On 2026-12-28 they stopped 2 mm short of the corners and those hung 1.5 mm too low: everybody
had a short, sad mouth, narrower than NoW's scans by 3 mm. Neither the lids nor the nose's base did so (0.3 and 0.4 mm from the photos' and the
captures').
"""
import json
import os
import sys
from multiprocessing import Pool

import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl

import cv2
import ava_heads as ava
import head
import lay
from ava_common import load_ply, project
from people import People

LID = [33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7]  # an eye's opening, all round
LIP_EDGE = [61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291, 146, 91, 181, 84, 17, 314, 405, 321, 375]
IN_UP = [78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308]
IN_DOWN = [95, 88, 178, 87, 14, 317, 402, 318, 324]
NOSE = [129, 358, 98, 327, 64, 294, 48, 278, 2, 97, 326]
FACING = dict(zip(IN_UP[1:-1], IN_DOWN))      # each place of the upper lip's inner line, and the lower one's under it
UNDER_LIP = (146, 91, 181, 84, 17, 314, 405, 321, 375)
OVAL = {10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172, 58, 132,
        93, 234, 127, 162, 21, 54, 103, 67, 109}
BROWS = {70, 63, 105, 66, 107, 55, 65, 52, 53, 46, 300, 293, 334, 296, 336, 285, 295, 282, 283, 276}
EYES_AND_MOUTH = (33, 133, 159, 145, 158, 153, 160, 144, 362, 263, 386, 374, 385, 380, 387, 373, 61, 291, 0, 37, 267, 17, 84, 314, 13, 14, 40, 270,
                  91, 321, 129, 358, 98, 327, 2)  # what tells their size and their place, the nose's too
LIPS = LIP_EDGE + IN_UP + IN_DOWN
LIP_CORNERS = (61, 291)
FARTHEST = 6.0  # mm a feature may slide in one round
BLINKING = 0.8  # of the widest a person's eyes open on their photos: under it, that photo does not tell their lids


def mark_mirror():
    """The landmark of the other side of each."""
    return np.load(head.work("marks_mean.npz"))["mirror"]


class Drawn:
    """Our pictures of these people: which place of our head each landmark is read on."""

    def __init__(self, people, shapes, series):
        self.people, face = people, people.head
        self.lm = dict(np.load(os.path.join(series, "lm.npz"), allow_pickle=True))
        with open(os.path.join(series, "poses.json")) as f:
            self.poses = json.load(f)
        self.heads = {w: face.stack(s["weights"]) * s["stature"] for w, s in shapes.items()}
        self.front = face.faces[(face.rest[face.faces][..., 2] > -60).any(1)]

    def cast(self, i):
        name = os.path.basename(str(self.lm["paths"][i]))[:-len(".png")]
        pose = np.array(self.poses[name])
        v = (self.heads[name[:-len("_front")]] - pose[:3] * 1000) @ pose[3:12].reshape(3, 3).T
        size = pose[13]
        far = size / 2 / np.tan(np.radians(pose[12] / 2)) / -v[:, 2]
        uv = np.stack([size / 2 + far * v[:, 0], size / 2 - far * v[:, 1]], 1)
        return head.cast(uv, -v[:, 2], self.front, self.lm["points"][i][:, :2] * size)

    def seen(self):
        """Per picture, its landmarks on our head at rest, mm; NaN for those that fell beside the face."""
        global _drawn
        _drawn = self
        with Pool(8) as pool:
            got = np.array(pool.map(_cast_drawn, range(len(self.lm["paths"])), chunksize=4))
        tri = got[..., 0].astype(int)
        p = (self.people.head.rest[self.front[np.maximum(tri, 0)]] * got[..., 1:, None]).sum(2)
        p[tri < 0] = np.nan
        print("landmarks on our own drawings: found %.3f" % (tri >= 0).mean())
        return p

    def places(self, seen=None):
        """Per landmark, its median place on our head at rest, both sides alike: (vertices, barycentrics), and the points."""
        p = np.nanmedian(self.seen() if seen is None else seen, 0)
        p[:468] = (p[:468] + p[mark_mirror()] * [-1, 1, 1]) / 2
        _, t, b, off = head.closest_on_mesh(p, self.people.head.rest, self.front)
        print("their median places: %.2f mm off the surface at most" % off[:468].max())
        return self.front[t], b, p


def painted_lips(face, points):
    """Where the lips' landmarks are on our head, by its paint: {landmark: a point of it at rest}, each as far along the mouth as it is on
    photos ([points]: their landmarks), the outer ones on the edge of the coloured lips, the inner ones on the line between them."""
    regions = cv2.imread(os.path.join(head.HUMAN, "skin", "skin_detail_face_regions.webp"), cv2.IMREAD_UNCHANGED)
    skin = regions[..., 3].astype(float) / 255  # (the lips' under a half: the shader's)
    corners, uvs = face.triangles["Face"]
    corners = face.local[corners]
    middle = face.rest[corners].mean(1)
    k = (abs(middle[:, 0]) < 40) & (abs(middle[:, 1] - head.LIP_LINE) < 22) & (middle[:, 2] > 40)
    fine = np.array([(i, j, 24 - i - j) for i in range(25) for j in range(25 - i)]) / 24
    p = np.einsum("gk,tkc->tgc", fine, face.rest[corners[k]]).reshape(-1, 3)
    at = (np.einsum("gk,tkc->tgc", fine, uvs[k]).reshape(-1, 2) * skin.shape[::-1]).astype(int)
    p = p[skin[np.clip(at[:, 1], 0, len(skin) - 1), np.clip(at[:, 0], 0, skin.shape[1] - 1)] < 0.25]
    p[:, 0] = abs(p[:, 0])
    half = p[:, 0].max()
    lines = {tag: np.array([(face.body[v] * b[:, None]).sum(0) for t, _, v, b in lay.read_anchors() if t == tag]) for tag in ("in up", "in down")}
    axis = points[:, 291, :2] - points[:, 61, :2]
    along = ((points[..., :2] - (points[:, 291, :2] + points[:, 61, :2])[:, None] / 2) * axis[:, None]).sum(2) / (axis ** 2).sum(1)[:, None] * 2
    along, out = np.median(along, 0), {}
    along = (along - along[mark_mirror()[:468].tolist() + list(range(468, 478))]) / 2  # both sides alike
    for i in LIPS:
        x = along[i] * half
        if i in LIP_EDGE:
            near = p[abs(p[:, 0] - min(abs(x), half)) < 0.3]
            out[i] = (near.mean(0) if i in LIP_CORNERS else near[near[:, 1].argmax() if i in LIP_EDGE[:11] else near[:, 1].argmin()])
            out[i] = out[i] * [np.sign(x) if x else 1, 1, 1]
        else:
            out[i] = lay.across(lines["in up" if i in IN_UP else "in down"], (x / lines["in up"][:, 0].max() + 1) / 2)
    return out


def _cast_drawn(i):
    return _drawn.cast(i)


def _cast_photo(job):
    """A photo's landmarks on its own frame's mesh, then laid as the person's head was among the others."""
    path, points = job
    person, frame, meta = ava.picture(path)
    v = load_ply(f"{os.path.dirname(path)}/{frame}.ply")
    uv, depth = project(meta, frame, "front", v)
    faces = ava.mesh_faces()
    got = head.cast(uv, depth, faces, points[:, :2] * ava.SIZE)
    tri = got[:, 0].astype(int)
    q = (v[faces[np.maximum(tri, 0)]] * got[:, 1:, None]).sum(1)
    q[tri < 0] = np.nan
    n = _people.who.index(person)
    r, t = head.rigid(v[_opened[1]], _opened[0][n][_opened[1]])
    return n, q @ r.T + t


def photo_marks(people, photos, targets):
    """Every photo's landmarks in our head's frame, mm, and whose photo it is."""
    global _people, _opened
    z = np.load(head.work("heads.npz"))
    _people, _opened = people, (z["opened"].astype(float), z["front"])
    with Pool(8) as pool:
        got = pool.map(_cast_photo, [(str(p), q) for p, q in zip(photos["paths"], photos["points"])], chunksize=4)
    whose, out = np.array([g[0] for g in got]), []
    for n, q in got:
        r, s, t = head.similarity(people.captured[n][people.seen], (people.bases[n] + targets[n])[people.seen], True)
        out.append((s * (r @ q.T)).T + t)
    return np.array(out), whose


def laid(q, p, by):
    """Points q laid on p by some of them, those that stray left out."""
    k = by[np.isfinite(q[by, 0])]
    r, s, t = head.similarity(q[k], p[k], True)
    off = np.linalg.norm((s * (r @ q[k].T)).T + t - p[k], axis=1)
    k = k[off < np.median(off) * 2.5 + 0.5]
    r, s, t = head.similarity(q[k], p[k], True)
    return (s * (r @ q.T)).T + t


def eyes_open(marks, whose):
    """The photos' landmarks, without the lids of those on which their person blinks (ten of the 256, on one photo of two)."""
    lids = np.array(LID + [int(i) for i in mark_mirror()[LID]])
    opening = sum(np.linalg.norm(marks[:, up] - marks[:, down], axis=1) for up, down in ((159, 145), (386, 374)))
    for n in np.unique(whose):
        mine = np.flatnonzero(whose == n)
        for k in mine[opening[mine] < BLINKING * np.nanmax(opening[mine])]:
            marks[k, lids] = np.nan
    return marks


def shown(marks, whose, places, count, inside):
    """Per person, where each landmark should be: the mean of their photos', the lips brought together. places: (people, 478, 3)."""
    out, photos = np.zeros((count, 478, 3)), np.zeros((count, 478, 1))
    for q, n in zip(marks, whose):
        o = laid(q, places[n], inside)
        apart = np.clip(o[13, 1] - o[14, 1], 0, 6)
        for a, b in FACING.items():  # the lower lip goes up
            o[a, 1] -= 0.15 * np.clip(o[a, 1] - o[b, 1], 0, 6)
            o[b, 1] = o[a, 1]
        for a in UNDER_LIP:
            o[a, 1] += 0.85 * apart * (1.0 if a in (181, 84, 17, 314, 405) else 0.6)
        out[n] += np.nan_to_num(o)
        photos[n] += np.isfinite(o[:, :1])
    return np.where(photos > 0, out / np.maximum(photos, 1), places)


def tilt(v, z, faces, rest):
    """The slope of a head's front, dz/dx and dz/dy per vertex, on smoothed depths z."""
    a, b, c = (faces[:, k] for k in range(3))
    u1, v1, u2, v2 = v[b, 0] - v[a, 0], v[b, 1] - v[a, 1], v[c, 0] - v[a, 0], v[c, 1] - v[a, 1]
    det = u1 * v2 - u2 * v1
    flat = abs(det) > 0.02
    det1 = np.where(flat, det, 1)
    gx = np.clip(np.where(flat, ((z[b] - z[a]) * v2 - (z[c] - z[a]) * v1) / det1, 0), -1.5, 1.5)
    gy = np.clip(np.where(flat, ((z[c] - z[a]) * u1 - (z[b] - z[a]) * u2) / det1, 0), -1.5, 1.5)
    out = np.zeros((len(v), 3))
    for k in range(3):
        np.add.at(out, faces[:, k], np.c_[gx, gy, np.ones(len(gx))] * abs(det)[:, None])
    return out[:, :2] / np.maximum(out[:, 2:], 1e-6)


def on_paint(face, corner, bary, points):
    """marks_ours.npz's places with the lips' on their paint (painted_lips)."""
    lips = painted_lips(face, points)
    _, t, b, _ = head.closest_on_mesh(np.array([lips[i] for i in LIPS]), face.rest, face.faces)
    corner, bary = corner.copy(), bary.copy()
    corner[LIPS], bary[LIPS] = face.faces[t], b
    return corner, bary


def slide(people, targets, corner, bary, marks, whose, inside, rounds=3):
    """The features moved to their places along each head's own surface, what is around them following."""
    face, mirror = people.head, mark_mirror()
    counts = {**{i: 1.0 for i in LID}, **{int(mirror[i]): 1.0 for i in LID}, **{i: 0.8 for i in LIP_EDGE},
              **{i: 1.2 for i in IN_UP + IN_DOWN}, **{i: 0.35 for i in NOSE}}
    use = np.array(sorted(counts))
    w = 3 * np.array([counts[i] for i in use])
    ids, b = corner[use], bary[use]
    at = sp.csr_matrix((b.ravel(), (np.repeat(np.arange(len(use)), 3), ids.ravel())), (len(use), face.n))
    far = np.min(np.linalg.norm(face.rest[:, None, :2] - face.rest[ids[:, 0]][None, :, :2], axis=2), 1)
    stay = 0.25 * head.step(9, 20, far) * people.told
    lu = spl.splu((at.T @ sp.diags(w) @ at + sp.diags(stay + 60 * face.still ** 3 + 1e-6) + 0.12 * face.bending
                   + 2e-4 * face.laplacian).tocsc())
    heads = people.bases + targets
    for turn in range(rounds + 1):
        places = (heads[:, corner] * bary[None, ..., None]).sum(2)
        off = (shown(marks, whose, places, people.count, inside) - places)[:, use]
        print("features off by %.2f mm rms" % np.sqrt((off[..., :2] ** 2).sum(2).mean()))
        if turn == rounds:
            return heads - people.bases
        off = np.clip(off, -FARTHEST, FARTHEST)
        depth = heads[..., 2].T.copy()
        for _ in range(60):
            depth = 0.5 * depth + 0.5 * (face.blur @ depth)
        move = np.stack([lu.solve(at.T @ (w[:, None] * off[..., k].T)).T for k in range(2)], -1)
        for i in range(people.count):
            g = tilt(heads[i], depth[:, i], face.faces, face.rest)
            heads[i, :, :2] += move[i]
            heads[i, :, 2] += (g * move[i]).sum(1)


def main():
    face = head.Face()
    people = People(face)
    photos = dict(np.load(head.work("photos.npz"), allow_pickle=True))
    if len(sys.argv) > 2:
        with open(sys.argv[1]) as f:
            shapes = json.load(f)["people"]
        corner, bary, place = Drawn(people, shapes, sys.argv[2]).places()
    else:
        with np.load(head.work("marks_ours.npz")) as ours:
            corner, bary, place = ours["corner"], ours["bary"], ours["place"]
    corner, bary = on_paint(face, corner, bary, photos["points"].astype(float))
    place[LIPS] = (face.rest[corner[LIPS]] * bary[LIPS][..., None]).sum(1)
    np.savez(head.work("marks_ours.npz"), corner=corner, bary=bary, place=place)
    inside = np.array([i for i in range(468) if i not in OVAL and i not in BROWS and place[i, 2] > 35 and 1540 < place[i, 1] < 1650])
    targets = np.load(head.work("targets.npz"))["targets"].astype(float)
    marks, whose = photo_marks(people, photos, targets)
    marks = eyes_open(marks, whose)
    out = slide(people, targets, corner, bary, marks, whose, inside)
    print("moved by %.2f mm rms over the face" % people.rms(out - targets))
    np.savez_compressed(head.work("targets_photos.npz"), targets=out.astype(np.float32))


if __name__ == "__main__":
    main()
