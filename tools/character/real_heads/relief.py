"""The 256 heads with the relief their own photos show.

    python relief.py views <folder>       their photos in ordinary colours, and the squares of them david.py is to read
    python relief.py sculpt <folder>      (after features.py and david.py) -> targets_relief.npz

A capture is a mesh pulled until photos agree on its skin, and kept smooth where they have little to agree on. What is a centimetre wide or
less is worn away on it, on everybody alike: the wings of the nose, the lips, the fold beside the mouth. Learnt from captures alone, all
our faces had one nose, a wedge, and flat lips. DAViD (david.py) reads on a photo which way the skin faces at each pixel. It sees those
well and the wide shape of a head badly, the capture the other way round: each is asked what it knows.

A head starts as the plain body carried where the capture says, with the plain body's own relief where a capture has none (round the nose,
at the lips, under a beard). It is then slid and sculpted together, until each vertex faces the way DAViD reads where that vertex falls on
up to fourteen photos of the person, seen by their true cameras.

-> targets_relief.npz: targets as targets.npz's; skin: per person and vertex, whether bare skin shows there on their photos (0 to 1: hair and
beards hide it); seen: how well the photos see the place.
"""
import json
import os
import sys
from multiprocessing import Pool

import cv2
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl
from scipy.spatial import cKDTree

import ava_heads as ava
import features
import head
from people import People

VIEWS = ("front", "left", "right", "left75", "right75", "left90", "right90")
SQUARE = 1.9           # what DAViD is shown, over the height of the face
READ = 512             # px, the side of its pictures
# The sculpting, round after round: how stiff what is added is (mm2), and how much DAViD's picture is blurred (mm).
ROUNDS = ((4, 2.2), (1.5, 1.8), (0.6, 1.4), (0.25, 1.1), (0.15, 0.9), (0.15, 0.9))
OUTWARDS, ALONG = 0.003, 0.006  # 1/mm2: how much a vertex holds to its start, along its normal and across it
WIDE = 24              # steps of a blur over the mesh, about 9 mm: what is wider than that of DAViD's reading is the capture's to say
FAR = 0.35             # where they differ by more than this over such a width, DAViD looks at hair
STRAY = 0.5            # a reading further than this from the vertex's own normal counts less
MOST = 2.0             # mm a vertex may move in one round
UNDER_BEARD = 0.5      # DAViD guesses the skin a beard hides, and is half believed
OF_THE_BODY = 5        # steps of blur: what of a capture is finer than that is not kept where the plain body's relief is better
IN_BEARD = 14          # and under a beard
EYES = features.LID
BLURRED = ((1, 4, 5, 195, 197, 6, 129, 98, 64, 48, 358, 327, 294, 278, 102, 331, 2, 97, 326), 9)  # landmarks of the nose, how far around, mm
LIPS = ((0, 17, 37, 267, 84, 314, 39, 269, 40, 270, 91, 321, 181, 405, 61, 291, 13, 14), 4)
LIP_LINE = features.IN_UP + features.IN_DOWN
MIDDLE = (33, 133, 263, 362, 159, 386, 105, 334, 107, 336, 9, 1, 2, 4, 5, 195, 129, 358, 61, 291, 0, 17, 200, 205, 425, 50, 280)
OWN_SKIN = (50, 280, 117, 346, 205, 425, 4, 5, 195, 151, 9, 108, 337, 101, 330, 36, 266)  # where a face is always bare
IN_THREES = np.array([(a, b, 4 - a - b) for a in range(5) for b in range(5 - a)]) / 4.0  # places inside a triangle
FLIP = np.array([1.0, -1.0, -1.0])  # a camera's x y z to those of a picture's reader: right, up, towards us


class Places:
    """Where things are on our head, 0 to 1 per vertex, by the landmarks round them."""

    def __init__(self, face):
        self.face = face
        with np.load(head.work("marks_ours.npz")) as ours:
            self.corner, self.bary = ours["corner"], ours["bary"]
        self.marks = (face.rest[self.corner] * self.bary[..., None]).sum(1)
        p, near, mirror = face.rest, self.near, features.mark_mirror()
        self.lips = np.clip(1.6 * near(*LIPS), 0, 1)
        self.brows = near(features.BROWS, 4.5)
        self.lids = near(EYES + [int(mirror[i]) for i in EYES], 5.0)
        self.line = near(LIP_LINE, 2.5)
        self.middle = np.clip(1.6 * near(MIDDLE, 15), 0, 1)
        self.worn = np.clip(near(*BLURRED) + near((*LIPS[0], 61, 291), 8), 0, 1)  # where a capture is blurred and the plain body is not
        beard = 1 - head.step(1579, 1588, p[:, 1] - 0.16 * np.clip(abs(p[:, 0]) - 18, 0, 60))
        self.under_beard = beard * (1 - self.lips) * (p[:, 2] > -40)
        self.own = (near(OWN_SKIN, 9) > 0.4) & (self.brows < 0.1) & (self.lids < 0.1) & (self.lips < 0.1)

    def near(self, marks, reach):
        """1 at these landmarks, down to nothing around them."""
        return np.exp(-(cKDTree(self.marks[list(marks)]).query(self.face.rest)[0] / reach) ** 2)


def unhidden(face, px, depth, cell):
    """Which vertices nothing of the head hides, for a camera: where they fall (px), how far they are (mm), and how fine to look (px)."""
    q = (px[face.faces][:, None] * IN_THREES[None, ..., None]).sum(2).reshape(-1, 2)
    z = (depth[face.faces][:, None] * IN_THREES[None]).sum(2).ravel()
    origin = q.min(0) - cell
    g, v = ((q - origin) / cell).astype(int), ((px - origin) / cell).astype(int)
    width = g[:, 0].max() + 2
    nearest = np.full((g[:, 1].max() + 2) * width, 1e9)
    np.minimum.at(nearest, g[:, 1] * width + g[:, 0], z)
    return depth < nearest[v[:, 1] * width + v[:, 0]] + 4.0


def sampled(image, px):
    """A picture's values at places (px)."""
    x, y = px[:, 0].astype(np.float32), px[:, 1].astype(np.float32)
    return cv2.remap(image, x, y, cv2.INTER_LINEAR, borderValue=0).reshape(-1, image.shape[2])


def own_skin(image, px, places, weight, a_pixel):
    """Per vertex, how much a photo (bytes) has the colour of the person's own skin where it falls (px), 0 to 1: that of the middle of their
    face, where nothing hides it; None, too little of that to know it by. weight: how well each is seen; a_pixel: mm."""
    image = cv2.GaussianBlur(image.astype(np.float32), (0, 0), 1.3 / a_pixel)
    c = np.log(np.maximum(sampled(image, px), 4) / 255)
    c = np.stack([c @ [0.114, 0.587, 0.299], c[:, 2] - c[:, 1], c[:, 1] - c[:, 0]], 1)  # how light, how red, how golden
    sure = places.own & (weight > 0.4)
    if sure.sum() < 25:
        return None
    usual = np.median(c[sure], 0)
    off = (c - usual) / np.maximum(1.4826 * np.median(abs(c[sure] - usual), 0), [0.10, 0.035, 0.055])
    far = np.where(off[:, 0] < 0, off[:, 0] / 2.6, off[:, 0] / 4.0) ** 2 + (off[:, 1] / 3.2) ** 2 + (off[:, 2] / 3.2) ** 2
    return np.exp(-0.5 * far ** 1.5)


class Sculptor(Places):
    """What the work needs to know of the mesh and of the people."""

    def __init__(self, folder):
        super().__init__(head.Face())
        self.folder = folder
        self.people = people = People(self.face)
        self.start = people.bases + np.load(head.work("targets_photos.npz"))["targets"].astype(float)
        self.caught = np.load(head.work("heads.npz"))["heads"].astype(float)
        self._mesh()
        self.beard = np.clip(people.beard * people.male / 0.75, 0, 1)
        self.views = {}
        with open(os.path.join(folder, "views.tsv")) as f:
            for line in f:
                name, _, x, y, size = line.rstrip("\n").split("\t")
                person, frame, view = name.split("_")
                self.views.setdefault(person, []).append((frame, view, name, float(x), float(y), float(size)))

    def _mesh(self):
        face = self.face
        f, n = face.faces, face.n
        edges = np.unique(np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1), axis=0)
        long = np.linalg.norm(face.rest[edges[:, 0]] - face.rest[edges[:, 1]], axis=1)
        step = np.zeros(n)
        for k in (0, 1):
            np.add.at(step, edges[:, k], long)
        step /= np.maximum(np.asarray(face.weights.astype(bool).sum(1)).ravel(), 1)
        second = sp.diags(4 / np.maximum(step, 1.2) ** 2) @ (face.blur - sp.eye(n))
        self.bend = sp.kron(second.T @ sp.diags(face.area) @ second, sp.eye(3)).tocsr()
        self.both = np.r_[edges, edges[:, ::-1]]
        at = np.arange(n)[:, None, None] * 3
        self.rows = (at + np.arange(3)[None, :, None] + np.zeros((1, 1, 3), int)).ravel()
        self.columns = (at + np.arange(3)[None, None, :] + np.zeros((1, 3, 1), int)).ravel()

    # --- the mesh ---------------------------------------------------------------------------------------------------------

    def blurred(self, u, steps):
        for _ in range(steps):
            u = 0.5 * u + 0.5 * (self.face.blur @ u)
        return u

    def wide(self, u, weight):
        """What is wide of a field known where [weight] says so."""
        return self.blurred(u * weight[:, None], WIDE) / np.maximum(self.blurred(weight, WIDE), 1e-4)[:, None]

    def blocks(self, m):
        """A matrix of one 3 by 3 block per vertex."""
        n = 3 * self.face.n
        return sp.csr_matrix((m.ravel(), (self.rows, self.columns)), (n, n))

    def turned(self, v, n):
        """What small moves of the vertices do to their normals, as a matrix."""
        a, b = self.both[:, 0], self.both[:, 1]
        e = v[b] - v[a]
        t = e - (e * n[a]).sum(1)[:, None] * n[a]
        w = 1 / np.maximum((e * e).sum(1), 0.09)
        spread = n[:, :, None] * n[:, None, :]
        np.add.at(spread, a, (w[:, None] * t)[:, :, None] * t[:, None, :])
        g = np.einsum("eij,ej->ei", np.linalg.inv(spread)[a], w[:, None] * t)
        block = (-g[:, :, None] * n[a][:, None, :]).ravel()
        row = (a[:, None, None] * 3 + np.arange(3)[None, :, None] + np.zeros((1, 1, 3), int)).ravel()
        there, here = ((k[:, None, None] * 3 + np.arange(3)[None, None, :] + np.zeros((1, 3, 1), int)).ravel() for k in (b, a))
        return sp.csr_matrix((np.r_[block, -block], (np.r_[row, row], np.r_[there, here])), (3 * len(n), 3 * len(n)))

    def turning_in(self, v):
        """0 where the surface folds inwards (between the lips, at the nostrils' and the lids' edges): a normal there is nobody's."""
        f = self.face.faces
        flat = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
        flat /= np.maximum(np.linalg.norm(flat, axis=1, keepdims=True), 1e-9)
        n, least = head.normals(v, f), np.ones(len(v))
        for k in range(3):
            np.minimum.at(least, f[:, k], (flat * n[f[:, k]]).sum(1))
        return head.step(0.15, 0.55, least)

    # --- the photos -------------------------------------------------------------------------------------------------------

    def stood(self, i):
        """Person i's head before their photos: how it goes from ours to each frame's, and the frames' description."""
        people = self.people
        folder = f"{ava.DATA}/{people.who[i]}"
        with open(folder + "/meta.json") as f:
            meta = json.load(f)
        laid = head.similarity(self.start[i][people.seen], people.captured[i][people.seen], True)
        frames = {}
        for frame in sorted({v[0] for v in self.views[people.who[i]]}):
            frames[frame] = head.rigid(self.caught[i][ava.OUTER], ava.load_ply(f"{folder}/{frame}.ply")[ava.OUTER])
        return meta, laid, frames

    def look(self, v, n, standing, view):
        """A head seen by one photo's camera: where its vertices fall (px), how much each faces us, the camera's turn and its slopes."""
        meta, (turn, size, shift), frames = standing
        frame, camera, _, x, y, side = view
        r, t = frames[frame]
        pose, own = np.array(meta["head_pose"][frame]), meta["cameras"][camera]
        lens, place = np.array(own["K"]), np.array(own["T"])
        q = (size * v @ turn.T + shift) @ r.T + t
        px, mm = ava.in_photo(meta, frame, camera, q)
        q = (q @ pose[:, :3].T + pose[:, 3]) @ place[:3, :3].T + place[:3, 3]
        # DAViD takes its square for the middle of a picture: the camera is turned towards it.
        ray = np.array([(x + side / 2 - lens[0, 2]) / lens[0, 0], (y + side / 2 - lens[1, 2]) / lens[1, 1], 1.0])
        axis = np.cross(ray / np.linalg.norm(ray), [0, 0, 1.0])
        far = np.linalg.norm(axis)
        aside = cv2.Rodrigues(axis / max(far, 1e-9) * np.arcsin(far))[0]
        to_camera = place[:3, :3] @ pose[:, :3] @ r @ turn
        to_reader = np.diag(FLIP) @ aside @ to_camera
        eye = -(q @ aside.T) * FLIP
        facing = ((n @ to_reader.T) * (eye / np.linalg.norm(eye, axis=1, keepdims=True))).sum(1)
        a_pixel = np.median(mm)
        facing = np.where(unhidden(self.face, px, q[:, 2], 2.2 / a_pixel), facing, 0)
        m, f = size * to_camera, lens[0, 0] / q[:, 2]
        across = f[:, None] * (m[0] - (q[:, 0] / q[:, 2])[:, None] * m[2])
        down = f[:, None] * (m[1] - (q[:, 1] / q[:, 2])[:, None] * m[2])
        return px, facing, a_pixel, to_reader, across, down

    def bare_skin(self, i):
        """Per vertex of person i, whether the photos show their own skin there (its colour in the middle of the face), and how well."""
        n, standing = head.normals(self.start[i], self.face.faces), self.stood(i)
        got, seen = np.zeros(self.face.n), np.zeros(self.face.n)
        for view in self.views[self.people.who[i]]:
            px, facing, a_pixel, *_ = self.look(self.start[i], n, standing, view)
            image = cv2.imread(os.path.join(self.folder, view[2] + ".jpg"))
            h, w = image.shape[:2]
            weight = np.clip((facing - 0.3) / 0.4, 0, 1) * ((px > 3).all(1) & (px[:, 0] < w - 4) & (px[:, 1] < h - 4))
            own = own_skin(image, px, self, weight, a_pixel)
            if own is not None:
                got += weight * own
                seen += weight
        return self.blurred(got / np.maximum(seen, 1e-6), 3), seen

    # --- the work ---------------------------------------------------------------------------------------------------------

    def begun(self, i):
        """Person i's head as it starts: the capture's, but for the plain body's relief where the capture has none or is a beard's."""
        base = self.people.bases[i]
        u, beard = self.start[i] - base, self.beard[i]
        worn = np.maximum(self.worn, beard * self.under_beard)[:, None]
        soft = self.blurred(u, OF_THE_BODY)
        softer = beard * (self.under_beard * (1 - self.worn))[:, None] * (self.blurred(u, IN_BEARD) - soft)
        return base + u + worn * (soft - u) + softer

    def sculpt(self, i):
        """-> person i, their field over the plain body, their bare skin and how well it is seen."""
        face = self.face
        area = face.area
        start = self.begun(i)
        skin, seen = self.bare_skin(i)
        beard = self.beard[i]
        there = np.clip(self.middle + (beard > 0) * beard * self.under_beard + np.clip((skin - 0.15) / 0.35, 0, 1) * (seen > 0.3), 0, 1)
        trust = there * self.turning_in(start) * (1 - 0.65 * self.brows) * (1 - 0.9 * self.lids) * (1 - face.still) \
            * (1 - UNDER_BEARD * beard * self.under_beard)
        was = head.normals(start, face.faces)
        standing = self.stood(i)
        out = was[:, :, None] * was[:, None, :]
        held = area * (1 + 40 * face.still ** 2 + 150 * self.lids ** 2)
        keep = self.blocks(held[:, None, None] * (OUTWARDS * out + ALONG * (np.eye(3) - out))) \
            + sp.diags(np.repeat(area * self.line ** 2, 3) * np.tile([1.0, 1.0, 0.0], face.n))  # the line of the lips is where photos show it
        read = {view[2]: np.load(os.path.join(self.folder, view[2] + ".npy")).astype(np.float32) for view in self.views[self.people.who[i]]}
        v = start.copy()
        for stiff, blur in ROUNDS:
            n = head.normals(v, face.faces)
            v = v + self._round(v, start, n, was, trust, keep + stiff * self.bend, [
                self._asked(v, n, was, standing, view, read[view[2]], blur) for view in self.views[self.people.who[i]]])
        return i, v - self.people.bases[i], skin, seen

    def _asked(self, v, n, was, standing, view, read, blur):
        """What one photo asks of each vertex: how much it counts, how far its normal is off, and what sliding over the picture changes."""
        px, facing, a_pixel, turn, across, down = self.look(v, n, standing, view)
        scale = READ / view[5]
        read = cv2.GaussianBlur(read, (0, 0), blur * scale / a_pixel)
        at = (px - [view[3], view[4]]) * scale
        told = sampled(read, at)
        size = np.linalg.norm(told, axis=1)
        weight = np.clip((facing - 0.25) / 0.5, 0, 1) ** 1.5 * (size > 0.3)
        told = told / np.maximum(size, 1e-6)[:, None] @ turn
        wide = self.wide(told - was, weight)
        weight = weight * np.exp(-(wide ** 2).sum(1) / FAR ** 2)
        off = told - wide - n
        weight = weight * np.minimum(1, STRAY / np.maximum(np.linalg.norm(off, axis=1), 1e-6))
        slide = np.zeros((len(v), 3, 3))
        for way, by in (((1.5, 0), across), ((0, 1.5), down)):
            change = (sampled(read, at + way) - sampled(read, at - way)) / 3 / np.maximum(size, 0.3)[:, None] @ turn
            slide += change[:, :, None] * (scale * by)[:, None, :]
        return weight, off, slide

    def _round(self, v, start, n, was, trust, rest, asked):
        """How far each vertex moves for its normal to be what the photos ask, all of them together."""
        area = self.face.area
        total = sum(w for w, _, _ in asked)
        share = area * np.sqrt(np.minimum(total / 3, 1)) * trust / np.maximum(total, 1e-6)
        first = sum(w[:, None, None] * s for w, _, s in asked) * share[:, None, None]
        second = sum(w[:, None, None] * np.einsum("nki,nkj->nij", s, s) for w, _, s in asked) * share[:, None, None]
        off = sum(w[:, None] * o for w, o, _ in asked) * share[:, None]
        slid = sum(w[:, None] * np.einsum("nki,nk->ni", s, o) for w, o, s in asked) * share[:, None]
        turned, cross = self.turned(v, n), self.blocks(first)
        system = self.blocks(second) - cross.T @ turned - turned.T @ cross \
            + turned.T @ sp.diags(np.repeat(total * share, 3)) @ turned + rest
        move = solved(system.tocsr(), turned.T @ off.ravel() - slid.ravel() - rest @ (v - start).ravel()).reshape(-1, 3)
        return move * np.minimum(1, MOST / np.maximum(np.linalg.norm(move, axis=1), 1e-6))[:, None]


def solved(system, right):
    """Conjugate gradients, each vertex's own 3 by 3 block taken out first."""
    n = system.shape[0] // 3
    b = system.tobsr((3, 3))
    row = np.repeat(np.arange(n), np.diff(b.indptr))
    own = np.zeros((n, 3, 3))
    own[row[b.indices == row]] = b.data[b.indices == row]
    own = np.linalg.inv(own)
    first = spl.LinearOperator(system.shape, lambda x: np.einsum("nij,nj->ni", own, x.reshape(-1, 3)).ravel())
    return spl.cg(system, right, rtol=1e-4, maxiter=1500, M=first)[0]


def _view(i):
    """Person i's photos in ordinary colours, and the square of each that holds the face."""
    s, out = _sculptor, []
    person = s.people.who[i]
    folder = f"{ava.DATA}/{person}"
    with open(folder + "/meta.json") as f:
        meta = json.load(f)
    turn, size, shift = head.similarity(s.start[i][s.people.seen], s.people.captured[i][s.people.seen], True)
    for frame in meta["frames"]:
        r, t = head.rigid(s.caught[i][ava.OUTER], ava.load_ply(f"{folder}/{frame}.ply")[ava.OUTER])
        marks = ((size * s.start[i] @ turn.T + shift)[s.corner] * s.bary[..., None]).sum(1) @ r.T + t
        for view in VIEWS:
            path = f"{folder}/{frame}_{view}.png"
            if view not in meta["cameras"] or not os.path.exists(path):
                continue
            name = f"{person}_{frame}_{view}"
            picture = os.path.join(s.folder, name + ".jpg")
            if not os.path.exists(picture):
                front = f"{folder}/{frame}_front.png"
                cv2.imwrite(picture, _developed(path, front if os.path.exists(front) else None), [cv2.IMWRITE_JPEG_QUALITY, 95])
            px, mm = ava.in_photo(meta, frame, view, marks)
            middle = (px[10] + px[152]) / 2
            if view != "front":
                middle = 0.8 * middle + 0.2 * px[1]
            side = SQUARE * np.linalg.norm(marks[10] - marks[152]) / mm[[10, 152]].mean()
            out.append((name, picture, *(middle - side / 2), side))
    return out


def views(folder):
    """Every photo in ordinary colours (Ava-256's are coded in proportion to light), and views.tsv, the squares david.py reads."""
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "views.tsv"), "w"):
        pass
    global _sculptor, _developed
    from skin_hue import developed as _developed
    _sculptor = Sculptor(folder)
    with Pool(5) as pool:
        rows = [r for person in pool.map(_view, range(_sculptor.people.count), chunksize=2) for r in person]
    with open(os.path.join(folder, "views.tsv"), "w") as f:
        f.writelines("%s\t%s\t%.1f\t%.1f\t%.1f\n" % r for r in rows)
    print("%d photos" % len(rows))


def _sculpt(i):
    return _sculptor.sculpt(i)


def sculpt(folder, some=""):
    """Everybody's heads, or those of [some] alone (their names, with commas), the others' kept."""
    global _sculptor
    _sculptor = Sculptor(folder)
    people = _sculptor.people
    whose = [people.who.index(w) for w in some.split(",")] if some else range(people.count)
    with Pool(5) as pool:
        got = dict(zip(whose, pool.map(_sculpt, whose, chunksize=1)))
    if some:
        with np.load(head.work("targets_relief.npz")) as z:
            got = {i: got.get(i, (i, z["targets"][i], z["skin"][i], z["seen"][i])) for i in range(people.count)}
    targets, skin, seen = (np.stack([got[i][k] for i in range(people.count)]).astype(np.float32) for k in (1, 2, 3))
    print("moved by %.2f mm rms over the face" % people.rms(people.bases + targets - _sculptor.start))
    np.savez_compressed(head.work("targets_relief.npz"), targets=targets, skin=skin, seen=seen)


if __name__ == "__main__":
    os.environ.setdefault("OMP_NUM_THREADS", "1")
    {"views": views, "sculpt": sculpt}[sys.argv[1]](*sys.argv[2:])
