"""Our neutral head laid on the mean of the 256 real ones, then each of them told in our head's own vertices.

    python lay.py          (after ava_heads.py)

The two meshes have nothing in common: they are matched by what a face shows -- the lids' and the lips' lines, traced on ours by
drawing it, the coloured lips' edge, the places MediaPipe reads on both -- and between them by the surface.

-> anchors.npz: those lines on our head; people.npz: every person's face, vertex for vertex ours (people, n, 3; mm, Ava's
size), and which vertices are told well.
"""
import os

import cv2
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl

import ava_heads as ava
import head

CORR = os.path.expanduser("~/datasets/ffhq/survey/corr.npz")  # where MediaPipe reads each landmark on our own head (fit.py)
MISPLACED = [58, 288]  # of those, two landmarks of the jaw read elsewhere on us
LIPS_UP = [61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291]  # MediaPipe's outline of the coloured lips
LIPS_DOWN = [61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291]
EYE_MARKS = set([249, 263, 362, 373, 374, 380, 381, 382, 384, 385, 386, 387, 388, 390, 398, 466, 7, 33, 133, 144, 145, 153, 154, 155,
                 157, 158, 159, 160, 161, 163, 173, 246] + list(range(468, 478)))
LIP_MARKS = set(LIPS_UP + LIPS_DOWN + [13, 14, 78, 80, 81, 82, 87, 88, 91, 95, 178, 191, 308, 310, 311, 312, 317, 318, 324, 402, 415])
OVAL = set([10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172,
            58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109])  # the outline: where it falls depends on the view
# How much the smoothness, the anchors and the surface weigh, round after round.
ROUNDS = [(60, 20, 0)] * 2 + [(30, 20, 0.3)] * 3 + [(10, 15, 1)] * 4 + [(4, 10, 1)] * 6


def largest(mask, connectivity=8):
    _, label, stats, _ = cv2.connectedComponentsWithStats(mask.astype(np.uint8), connectivity=connectivity)
    return label == 1 + np.argmax(stats[1:, 4])


def edges_of(face, picture, hole, shares, tags):
    """The skin just over and just under a hole of a drawing, at shares of its width: (tag, share, vertices, barycentrics)."""
    columns = np.flatnonzero(hole.any(0))
    out = []
    for f in shares:
        x = int(round(columns[0] + f * (columns[-1] - columns[0])))
        rows = np.flatnonzero(hole[:, x])
        for tag, y, way in ((tags[0], rows[0] - 1, -1), (tags[1], rows[-1] + 1, 1)):
            while picture["zone"][y, x] != 0:
                y += way
            out.append((tag, f, face.triangles["Face"][0][picture["tri"][y, x]], picture["bary"][y, x]))
    return out


def our_eyes(face):
    out = []
    for name, box in (("left", (16, 50, 1622, 1646)), ("right", (-50, -16, 1622, 1646))):
        r = face.raster(face.body, box, 20)
        out += edges_of(face, r, largest(r["zone"] != 0, 4), np.linspace(0, 1, 15), (name + " up", name + " down"))
    return out


def our_mouth(face):
    """The lips' line, seen on the head with its mouth open, and the coloured lips' edge, on the painted maps."""
    opened = face.body + 1000 * (0.8 * face.bank.target("FACS_aa_02") + 0.3 * face.bank.target("FACS_Opened_GLOBAL_Left")
                                 + 0.3 * face.bank.target("FACS_Opened_GLOBAL_Right"))
    r = face.raster(opened, (-34, 34, 1510, 1580), 20)
    out = edges_of(face, r, largest(r["zone"] != 0, 4), np.linspace(0, 1, 17), ("in up", "in down"))
    x = np.array([(face.body[v] * b[:, None]).sum(0)[0] for _, _, v, b in out])
    box = (-34, 34, 1530, 1580)
    r = face.raster(face.body, box, 20)
    k = r["zone"] == 0
    triangles, uvs = face.triangles["Face"]
    uv = np.zeros(k.shape + (2,))
    uv[k] = (uvs[r["tri"][k]] * r["bary"][k][..., None]).sum(1)

    def texture(name):
        image = cv2.imread(os.path.join(head.HUMAN, "skin", name), cv2.IMREAD_UNCHANGED).astype(np.float32) / 255
        h, w = image.shape[:2]
        return cv2.remap(image, (uv[..., 0] * w - 0.5).astype(np.float32), (uv[..., 1] * h - 0.5).astype(np.float32), cv2.INTER_LINEAR)
    paint = texture("vitruvian_face_light.webp")[..., :3]
    paint = np.where(paint <= 0.04045, paint / 12.92, ((paint + 0.055) / 1.055) ** 2.4)
    red = (paint[..., 2] - paint[..., 1]) / (paint.sum(-1) + 1e-4)
    lips = largest((1 - texture("skin_detail_face_regions.webp")[..., 3]) * head.step(0.29, 0.34, red) * k > 0.5)
    for f in np.linspace(0, 1, 17)[1:-1]:
        at = int(round((x.min() + f * (x.max() - x.min()) - box[0]) * 20))
        rows = np.flatnonzero(lips[:, at])
        if len(rows) >= 4:
            out += [(tag, f, triangles[r["tri"][y, at]], r["bary"][y, at]) for tag, y in (("out up", rows[0]), ("out down", rows[-1]))]
    return out


def read_anchors():
    z = np.load(head.work("anchors.npz"))
    return [(str(t), float(f), v, b) for t, f, v, b in zip(z["tags"], z["shares"], z["vertices"], z["bary"])]


def across(line, f):
    """The point of a line at a share f of the way between its ends, by x."""
    t = (line[:, 0] - line[0, 0]) / (line[-1, 0] - line[0, 0])
    order = np.argsort(t)
    return np.array([np.interp(f, t[order], line[order, k]) for k in range(3)])


def matches(face, anchors, mean, skin):
    """What our head must meet on the real one: our vertices, their barycentrics, the place, how much it counts."""
    lines = {"right up": ava.RIGHT_UP, "right down": ava.RIGHT_DOWN, "left up": ava.LEFT_UP, "left down": ava.LEFT_DOWN,
             "in up": ava.LIP_UP, "in down": ava.LIP_DOWN}
    read = np.load(head.work("marks_mean.npz"))
    _, t, b, _ = head.closest_on_mesh(np.nan_to_num(read["mean"]), ava.MEAN, skin)
    marks = (mean[skin[t]] * b[..., None]).sum(1)
    out = []
    for tag, f, v, bary in anchors:
        if tag in lines:
            out.append((v, bary, across(mean[lines[tag]], f), 2.0 if tag.startswith("in") else 3.0))
        else:
            out.append((v, bary, across(marks[LIPS_UP if tag == "out up" else LIPS_DOWN], f), 1.0))
    corr = np.load(CORR)
    left_out = EYE_MARKS | LIP_MARKS | OVAL | set(MISPLACED)
    for i in range(468):
        if corr["valid"][i] and i not in left_out and read["found"][i] > 0.9 and read["sd"][i].max() < 4:
            out.append((corr["vertices"][i].astype(int), corr["bary"][i].astype(float), marks[i], 0.25))
    return [np.array(k) for k in zip(*out)]


def laid(face, anchors, mean, skin):
    """Our neutral head brought onto the mean real one: a smooth displacement that meets the anchors, then the surface."""
    corner, bary, place, weight = matches(face, anchors, mean, skin)
    r, s, t = head.similarity((face.body[corner] * bary[..., None]).sum(1), place, True)
    x = (s * (r @ face.rest.T)).T + t
    rows = np.repeat(np.arange(len(place)), 3)
    at = sp.csr_matrix((bary.ravel(), (rows, face.local[corner].ravel())), (len(place), face.n))
    f = face.faces
    edges = np.unique(np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1), axis=0)
    slack = 1 / np.linalg.norm(x[edges[:, 0]] - x[edges[:, 1]], axis=1)
    grid = np.r_[np.arange(len(edges)), np.arange(len(edges))]
    slope = sp.csr_matrix((np.r_[slack, -slack], (grid, np.r_[edges[:, 0], edges[:, 1]])), (len(edges), face.n))
    seen = face.seen_from(x)
    theirs = head.normals(mean, skin)
    y = x.copy()
    for smooth, hold, surface in ROUNDS:
        system = smooth * (slope.T @ slope) + hold * at.T @ sp.diags(weight) @ at
        right = hold * at.T @ sp.diags(weight) @ (place - at @ x)
        if surface:
            q, tri, b, far = head.closest_on_mesh(y, mean, skin)
            alike = abs(((theirs[skin[tri]] * b[..., None]).sum(1) * head.normals(y, f)).sum(1)) > 0.6
            near = seen & alike & (far < 8) & (b.min(1) > 1e-3) & (q[:, 2] > -35)
            w = sp.diags(surface * near.astype(float))
            system, right = system + w, right + w @ (q - x)
        y = x + np.stack([spl.spsolve(system.tocsc(), right[:, k]) for k in range(3)], 1)
    off = at @ y - place
    print("our head on the mean of theirs: lines met within %.2f mm rms" % np.sqrt(((off ** 2).sum(1) * weight).sum() / weight.sum()))
    return y, seen


def sampled(face, y, seen, heads, mean, skin):
    """Every person's face in our vertices, through the mean head ours is laid on."""
    q, tri, b, far = head.closest_on_mesh(y, mean, skin)
    out_of = (head.normals(mean, skin)[skin[tri]] * b[..., None]).sum(1)
    good = seen & (far < 1.5) & ((out_of * head.normals(y, face.faces)).sum(1) > 0.7) & (b.min(1) > 1e-4)
    over = np.clip(((y - q) * out_of).sum(1), -1.5, 1.5)
    out = np.empty((len(heads), face.n, 3), np.float32)
    for i, v in enumerate(heads):
        n = (head.normals(v, skin)[skin[tri]] * b[..., None]).sum(1)
        n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
        out[i] = (v[skin[tri]] * b[..., None]).sum(1) + n * over[:, None]
    print("%d of our %d vertices told well" % (good.sum(), face.n))
    return out, good


def main():
    face = head.Face()
    anchors = our_eyes(face) + our_mouth(face)
    tags, shares, vertices, bary = (np.array(k) for k in zip(*anchors))
    np.savez(head.work("anchors.npz"), tags=tags, shares=shares, vertices=vertices, bary=bary)
    z = np.load(head.work("heads.npz"))
    skin = ava.mesh_faces(skin=True)
    y, seen = laid(face, anchors, z["mean"], skin)
    people, good = sampled(face, y, seen, z["heads"].astype(float), z["mean"], skin)
    np.savez(head.work("people.npz"), people=people, good=good, laid=y)


if __name__ == "__main__":
    main()
