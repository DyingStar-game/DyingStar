"""Our head, for the tools that learn faces from real ones (README.md): the face's vertices in millimetres, what of it may
move, and smooth fields of displacement over it.

Everything here is in our head's frame: x to its left, y up, z forward, millimetres. A field is one displacement per vertex
of the face's zone, (n, 3).
"""
import os
import sys

import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl
from scipy.sparse.csgraph import dijkstra
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
sys.path[:0] = [os.path.join(HERE, "..", d) for d in ("face_survey", "face_survey/ava", "hair_groom", "flame")]
import groom  # noqa: E402
from eval_now import closest_on_mesh, similarity  # noqa: E402,F401 (the other tools take them from here)
from fit import Bank  # noqa: E402

HUMAN = os.path.join(ROOT, "assets/_universe/characters/human")
BANK = os.path.join(ROOT, "build/character/human_bank.npz")
WORK = os.path.expanduser(os.environ.get("REAL_HEADS", "~/datasets/ava256/real_heads"))

ZONES = ("Face", "Mouth", "Iris", "Pupil", "Sclera_Cornea", "Tearline")
MIDDLE = np.array([0.0, 1604.0, 0.0])  # what the creator's camera, and ours here, look at
EYE = (33.5, 1634.6)                   # an eye's middle (x of the left one, y)
LIP_LINE = 1563.2                      # the height of the line between the lips


def work(name):
    os.makedirs(WORK, exist_ok=True)
    return os.path.join(WORK, name)


def step(a, b, x):
    """0 up to a, 1 from b on, smooth between."""
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def rigid(a, b, weight=None):
    """The turn and the shift (r, t) that lay points a on b."""
    w = np.ones(len(a)) if weight is None else weight
    w = (w / w.sum())[:, None]
    ma, mb = (a * w).sum(0), (b * w).sum(0)
    u, _, vt = np.linalg.svd(((b - mb) * w).T @ (a - ma))
    r = u @ np.diag([1, 1, np.sign(np.linalg.det(u @ vt))]) @ vt
    return r, mb - r @ ma


def normals(v, faces):
    n = np.cross(v[faces[:, 1]] - v[faces[:, 0]], v[faces[:, 2]] - v[faces[:, 0]])
    out = np.zeros_like(v)
    for k in range(3):
        np.add.at(out, faces[:, k], n)
    return out / (np.linalg.norm(out, axis=1, keepdims=True) + 1e-12)


class Face:
    """The face's zone of our neutral head: its n vertices (positions in the body: ids), and what is known of each."""

    def __init__(self, path=BANK):
        self.bank = Bank(path)
        raw = dict(np.load(path, allow_pickle=True))
        self.raw = raw
        self.body = raw["base"].astype(np.float64) * 1000
        self.triangles = {z: self._zone(z) for z in ZONES}  # per zone: triangles (body vertices), their uvs
        whole = self.triangles["Face"][0]
        self.ids = np.unique(whole)
        self.local = np.full(len(self.body), -1)
        self.local[self.ids] = np.arange(len(self.ids))
        self.rest = self.body[self.ids]
        self.n = len(self.ids)
        self.faces = self.local[whole]
        a, b, c = (self.rest[self.faces[:, k]] for k in range(3))
        area = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 6
        self.area = np.zeros(self.n)
        for k in range(3):
            np.add.at(self.area, self.faces[:, k], area)
        self.other = cKDTree(self.rest).query(self.rest * [-1, 1, 1])[1]  # the same place on the other side
        # What stays: where hair grows (it is one rigid mesh), and the join with the neck.
        self.scalp_head = groom.Head(raw)
        way = groom.unit(self.bank.base[self.ids] - self.scalp_head.centre)
        line = self.scalp_head.hairline(np.arctan2(way[:, 0], way[:, 2]))
        self.above = (way[:, 1] - line) / 0.07  # over the hairline: 0 on it, -1 about 7 mm under
        self.scalp = step(-1, 0, self.above)
        self.neck = 1 - step(1484, 1512, self.rest[:, 1])
        self.still = np.maximum(self.scalp, self.neck)
        self._laplacians()
        self.eyes = {side: self._eyeball(side) for side in (1, -1)}  # 1 the left one (x > 0): centre, radius
        self._solved = {}
        self._targets = {}
        self._upper = None

    def _zone(self, name):
        raw = self.raw
        z = [str(k) for k in raw["zone_names"]].index(name)
        corner = raw["zone_vertex_ptr"][z] + raw["body_index"][raw["zone_index_ptr"][z]:raw["zone_index_ptr"][z + 1]].astype(np.int64)
        return raw["body_vertex"][corner].reshape(-1, 3).astype(int), raw["body_uv"][corner].reshape(-1, 3, 2)

    def zone_vertices(self, name):
        raw = self.raw
        z = [str(k) for k in raw["zone_names"]].index(name)
        return np.unique(raw["body_vertex"][raw["zone_vertex_ptr"][z]:raw["zone_vertex_ptr"][z + 1]])

    def _laplacians(self):
        f = self.faces
        edges = np.unique(np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1), axis=0)
        near = 1 / np.linalg.norm(self.rest[edges[:, 0]] - self.rest[edges[:, 1]], axis=1)
        self.weights = sp.csr_matrix((np.r_[near, near], (np.r_[edges[:, 0], edges[:, 1]], np.r_[edges[:, 1], edges[:, 0]])),
                                     (self.n, self.n))
        degree = np.asarray(self.weights.sum(1)).ravel()
        self.laplacian = sp.diags(degree) - self.weights
        self.bent = 1 / np.maximum(degree / degree.mean(), 1e-3)
        self.bending = self.stiff(1.0)
        self.blur = sp.diags(1 / degree) @ self.weights

    def stiff(self, by):
        """What bending a field costs, [by] saying how much at each vertex, or everywhere."""
        return self.laplacian.T @ sp.diags(by * self.bent) @ self.laplacian

    def _eyeball(self, side):
        p = self.body[self.zone_vertices("Sclera_Cornea")]
        p = p[p[:, 0] * side > 0]
        s = np.linalg.lstsq(np.c_[2 * p, np.ones(len(p))], (p ** 2).sum(1), rcond=None)[0]
        return s[:3], np.sqrt(s[3] + (s[:3] ** 2).sum())

    def target(self, name):
        """A shape key's displacement at weight 1."""
        if name not in self._targets:
            self._targets[name] = self.bank.target(name)[self.ids] * 1000
        return self._targets[name]

    def hold(self, fields):
        """Shape keys taken as told here ({key: displacement at weight 1}), whatever the bank holds."""
        self._targets.update(fields)

    def stack(self, weights, but=()):
        """The head that shape keys make at these weights ({key: weight}), some of them left out by the start of their name."""
        out = self.rest.copy()
        for name, w in weights.items():
            if abs(w) > 1e-6 and not name.startswith(tuple(but)):
                out += w * self.target(name)
        return out

    # --- fields -----------------------------------------------------------------------------------------------------------

    def mirror(self, u):
        return u[self.other] * [-1, 1, 1]

    def even(self, u):
        """Both sides alike."""
        return (u + self.mirror(u)) / 2

    def solve(self, key, matrix, right):
        """One smooth solve; the factors are kept under [key]."""
        if key not in self._solved:
            self._solved[key] = spl.splu(matrix().tocsc())
        return np.stack([self._solved[key].solve(right[:, k]) for k in range(right.shape[1])], 1)

    def extend(self, u, known, smooth):
        """A field known in places (known: 0 to 1 per vertex) carried smoothly over the rest, to nothing where the head is still."""
        def matrix():
            return sp.diags(known + 60 * self.still ** 3 + 1e-7) + smooth * self.bending + 1e-4 * self.laplacian
        return self.solve((known.tobytes(), smooth), matrix, known[:, None] * u)

    def _lids(self, rest, side, inner, outer):
        """How much each vertex is an eye's lid (0 to 1), and how far it is from the eyeball's centre, on a head."""
        centre, radius = self.eyes[side]
        far = np.linalg.norm(rest - centre, axis=1)
        gap, across = far - radius, (rest[:, 0] - centre[0]) * side
        here = (rest[:, 0] * side > 0) & (far < radius + 14)
        lid = (1 - step(1.5, 6.5, gap)) * step(-0.6, 0.2, gap) * here * (rest[:, 2] > centre[2] - 2)
        return lid * step(-13.5, -inner, across) * (1 - step(outer, outer + 3, across)), far, here, across

    def on_eyes(self, rest, u, inner=8.0, outer=8.5, shift=None):
        """A field with the lids kept as far from the eyeballs as on [rest] (each eyeball itself moved by shift[side]), and
        what lies behind them under them still. Free from [inner] mm towards the nose and [outer] the other way: the corners."""
        out = u.copy()
        for side, (centre, radius) in self.eyes.items():
            moved = centre + (0 if shift is None else shift[side])
            lid, was, here, across = self._lids(rest, side, inner, outer)
            gap = was - radius

            def towards(distance):
                q = rest + out - moved
                r = np.linalg.norm(q, axis=1)
                return r, q * (distance / np.maximum(r, 1e-6))[:, None] - q

            out += lid[:, None] * towards(was)[1]
            floor = np.minimum(was, radius + 1.2)
            r, up = towards(floor)
            low = here & (gap >= 0) & (r < floor)
            out[low] += up[low]
            r, down = towards(was)
            high = here & (gap < 0) & (r > was) & (across < outer + 1)
            out[high] += down[high]
        return out

    def eye_shift(self, u, loose=0.15):
        """Where each eyeball goes for a field to change its lids least ({side: (3,)}): under them, not along with all that is round it,
        which left a roll of skin under flat faces' eyes. loose: how little the lids' own move says of it beside their fit."""
        out = {}
        for side, (centre, _) in self.eyes.items():
            lid, was, _, _ = self._lids(self.rest, side, 9.0, 8.5)
            w = (lid * self.area / (lid * self.area).sum())[:, None]
            along = (u * w).sum(0)
            shift = along
            for _ in range(4):
                q = self.rest + u - centre - shift
                r = np.linalg.norm(q, axis=1)
                way = q / np.maximum(r, 1e-6)[:, None]
                shift = shift + np.linalg.solve((way * w).T @ way + loose ** 2 * np.eye(3),
                                                (way * w).T @ (r - was) + loose ** 2 * (along - shift))
            out[side] = shift
        return out

    def upper_lip(self, anchors):
        """Which vertices about the mouth go with the upper lip: those nearer to its line along the skin. Told by their height, some of
        each lip were taken for the other's, a tooth of skin in the middle of a thin mouth."""
        if self._upper is None:
            along = self.weights.copy()
            along.data = 1 / along.data
            far = [dijkstra(along, indices=np.unique([self.local[v] for t, _, corners, b in anchors if t == tag
                                                      for v, w in zip(corners, b) if w > 0.05]), min_only=True) for tag in ("in up", "in down")]
            self._upper = far[0] < far[1]
        return self._upper

    def seal(self, u, anchors):
        """Both lips moved alike where they meet, so that a closed mouth stays closed."""
        def line(field, tag):
            return np.array([(field[self.local[v]] * b[:, None]).sum(0) for t, _, v, b in anchors if t == tag])
        x = line(self.rest, "in up")[:, 0]
        order = np.argsort(x)
        half = (line(u, "in up") - line(u, "in down"))[order] / 2
        p = self.rest
        near = (abs(p[:, 0]) < 24) & (p[:, 2] > 55) & (abs(p[:, 1] - 1563) < 9)
        share = (1 - step(0, 7, abs(p[:, 1] - LIP_LINE))) * near * (1 - step(20, 24, abs(p[:, 0])))
        gap = np.stack([np.interp(p[:, 0], x[order], half[:, k]) for k in range(3)], 1)
        return u + share[:, None] * np.where(self.upper_lip(anchors)[:, None], -gap, gap)

    # --- pictures ---------------------------------------------------------------------------------------------------------

    def raster(self, body, box, scale, zones=ZONES):
        """What a front view shows of the whole body's vertices: per pixel the zone (its place in [zones], -1 none), the
        triangle and the place in it. box: x0, x1, y0, y1 (mm); scale: pixels a millimetre."""
        x0, x1, y0, y1 = box
        w, h = int((x1 - x0) * scale), int((y1 - y0) * scale)
        depth, zone, tri = np.full((h, w), -1e9), np.full((h, w), -1), np.full((h, w), -1)
        bary = np.zeros((h, w, 3))
        for z, name in enumerate(zones):
            p = body[self.triangles[name][0]]
            q = np.stack([(p[..., 0] - x0) * scale, (y1 - p[..., 1]) * scale], -1)
            lo, hi = np.floor(q.min(1)).astype(int), np.ceil(q.max(1)).astype(int)
            shown = (hi >= 0).all(1) & (lo[:, 0] < w) & (lo[:, 1] < h) & (p[..., 2].max(1) > 20)
            for t in np.flatnonzero(shown):
                xs, ys = np.arange(max(lo[t, 0], 0), min(hi[t, 0] + 1, w)), np.arange(max(lo[t, 1], 0), min(hi[t, 1] + 1, h))
                if not len(xs) or not len(ys):
                    continue
                gx, gy = np.meshgrid(xs + 0.5, ys + 0.5)
                b = inside(q[t], np.stack([gx, gy], -1))
                if b is None:
                    continue
                d = b @ p[t, :, 2]
                block = np.ix_(ys, xs)
                m = (b >= -1e-6).all(-1) & (d > depth[block])
                for image, value in ((depth, d[m]), (zone, z), (tri, t), (bary, b[m])):
                    part = image[block]
                    part[m] = value
                    image[block] = part
        return {"zone": zone, "tri": tri, "bary": bary}

    def seen_from(self, face, yaws=(0, -50, 50)):
        """Which vertices of the face's zone show from the front or from a side."""
        out = np.zeros(self.n, bool)
        for yaw in yaws:
            a = np.radians(yaw)
            turn = np.array([[np.cos(a), 0, np.sin(a)], [0, 1, 0], [-np.sin(a), 0, np.cos(a)]])
            body = np.zeros_like(self.body)
            body[self.ids] = face @ turn.T + [0, 0, 100]
            r = self.raster(body, (-95, 95, -110, 110), 5, ("Face",))
            out[np.unique(self.faces[np.unique(r["tri"][r["zone"] == 0])])] = True
        return out


def inside(triangle, points):
    """Barycentrics of points (..., 2) in a triangle (3, 2); None for a flat one."""
    a, b, c = triangle
    den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
    if abs(den) < 1e-9:
        return None
    u = ((b[1] - c[1]) * (points[..., 0] - c[0]) + (c[0] - b[0]) * (points[..., 1] - c[1])) / den
    v = ((c[1] - a[1]) * (points[..., 0] - c[0]) + (a[0] - c[0]) * (points[..., 1] - c[1])) / den
    return np.stack([u, v, 1 - u - v], -1)


def cast(uv, depth, faces, points):
    """Per point of a picture, what the mesh drawn there shows first: (triangle, or -1; its three barycentrics)."""
    a, b, c = (uv[faces[:, k]] for k in range(3))
    den = (b[:, 1] - c[:, 1]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 1] - c[:, 1])
    den = np.where(abs(den) < 1e-12, 1e-12, den)
    out = np.zeros((len(points), 4))
    out[:, 0] = -1
    for i, p in enumerate(points):
        u = ((b[:, 1] - c[:, 1]) * (p[0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (p[1] - c[:, 1])) / den
        v = ((c[:, 1] - a[:, 1]) * (p[0] - c[:, 0]) + (a[:, 0] - c[:, 0]) * (p[1] - c[:, 1])) / den
        w = 1 - u - v
        hit = np.flatnonzero((u >= 0) & (v >= 0) & (w >= 0))
        if len(hit):
            d = u[hit] * depth[faces[hit, 0]] + v[hit] * depth[faces[hit, 1]] + w[hit] * depth[faces[hit, 2]]
            j = hit[d.argmin()]
            out[i] = j, u[j], v[j], w[j]
    return out


def clay(v, faces, yaw=0, box=(-85, 85, -95, 95), scale=2, colour=None):
    """A plain shaded picture of a head turned by yaw degrees, to compare shapes by eye."""
    a = np.radians(yaw)
    turn = np.array([[np.cos(a), 0, np.sin(a)], [0, 1, 0], [-np.sin(a), 0, np.cos(a)]])
    p, n = (v - MIDDLE) @ turn.T, normals(v, faces) @ turn.T
    lights = [np.array(d) / np.linalg.norm(d) for d in ((-0.45, 0.55, 0.7), (0.8, 0.1, 0.5))]
    shade = 0.16 + 0.78 * np.clip(n @ lights[0], 0, 1) + 0.22 * np.clip(n @ lights[1], 0, 1)
    shade = shade[:, None] * (np.full((len(v), 3), 200.0) if colour is None else colour)
    x0, x1, y0, y1 = box
    w, h = int((x1 - x0) * scale), int((y1 - y0) * scale)
    q = np.stack([(p[:, 0] - x0) * scale, (y1 - p[:, 1]) * scale], -1)
    image, depth = np.full((h, w, 3), 30.0), np.full((h, w), -1e9)
    for t in faces[n[faces].mean(1)[:, 2] > -0.15]:
        lo, hi = np.floor(q[t].min(0)).astype(int), np.ceil(q[t].max(0)).astype(int)
        xs, ys = np.arange(max(lo[0], 0), min(hi[0] + 1, w)), np.arange(max(lo[1], 0), min(hi[1] + 1, h))
        if not len(xs) or not len(ys):
            continue
        gx, gy = np.meshgrid(xs + 0.5, ys + 0.5)
        b = inside(q[t], np.stack([gx, gy], -1))
        if b is None:
            continue
        d = b @ p[t, 2]
        block = np.ix_(ys, xs)
        m = (b >= -1e-6).all(-1) & (d > depth[block])
        for target, value in ((depth, d), (image, b @ shade[t])):
            part = target[block]
            part[m] = value[m]
            target[block] = part
    return np.clip(image, 0, 255).astype(np.uint8)


def euler(matrices):
    """Yaw and pitch (degrees) of MediaPipe's head matrices, as it reads them (landmarks.py's npz)."""
    return (np.degrees(np.arctan2(matrices[:, 0, 2], matrices[:, 2, 2])),
            np.degrees(np.arcsin(np.clip(-matrices[:, 1, 2], -1, 1))))
