"""Our face's texture square, and pictures of faces laid on it with their light taken off. Shared by this folder's scripts
(README.md). Needs opencv, numpy and scipy, and MediaPipe for the photos' skin mask: run with the MediaPipe venv."""
import os

import cv2
import numpy as np
from scipy.spatial import Delaunay

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, os.pardir, os.pardir)
SKIN = os.path.join(REPO, "assets/_universe/characters/human/skin")
BANK = os.path.join(REPO, "build/character/human_bank.npz")
FFHQ = os.path.expanduser("~/datasets/ffhq")
CORRESPONDENCE = os.path.join(FFHQ, "survey/corr.npz")
SEGMENTER = os.path.join(FFHQ, "models_seg/selfie_multiclass_256x256.tflite")

SIDE = 256  # texels of the layout each way, 1 mm of skin each
CELLS = 128  # cells of the model's maps each way
COARSE = 64  # and of its mottling
LUMA = np.array([0.2126, 0.7152, 0.0722], np.float32)

# MediaPipe's landmarks
EYES = ((33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7),
        (263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249))
BROWS = ((70, 63, 105, 66, 107, 55, 65, 52, 53, 46), (300, 293, 334, 296, 336, 285, 295, 282, 283, 276))
MOUTH_OPENING = (78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308, 324, 318, 402, 317, 14, 87, 178, 88, 95)
MOUTH_OUTLINE = (61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291, 375, 321, 405, 314, 17, 84, 181, 91, 146)
UNDER_EYES = (230, 450, 229, 449, 231, 451)
# What every colour is told over: the skin of both cheeks and of the forehead, bare on a man and a woman alike.
REFERENCE = ((50, 205, 118, 101, 117, 123), (280, 425, 347, 330, 346, 352), (151, 9, 108, 337, 69, 299))


def linear(srgb):
    return np.where(srgb <= 0.04045, srgb / 12.92, ((srgb + 0.055) / 1.055) ** 2.4)


def traits(sex, years, tone, asian):
    """The eight numbers a mean skin is worked out from (ComplexionNative.Bake): sex -1 a man, 1 a woman; tone 0..1, the
    game's; asian 0..1."""
    a = (np.clip(years, 18, 80) - 40.0) / 20.0
    u = (tone - 0.2) / 0.56
    return np.stack([np.ones_like(a), a, a * a - 0.5, u, u * u, asian, sex, sex * a], -1).astype(np.float32)


def mirrored(field):
    """A field over the square, the same on both sides of the face."""
    return 0.5 * (field + field[:, ::-1])


def ellipse(reach):
    return cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * reach + 1, 2 * reach + 1))


def hull(places, ids, grow, side=SIDE):
    """The convex outline of landmarks, grown by [grow] texels; [places] is Layout.places."""
    out = np.zeros((side, side), np.uint8)
    p = places[list(ids)]
    p = p[~np.isnan(p[:, 0])]
    cv2.fillPoly(out, [cv2.convexHull(np.round(p * side - 0.5).astype(np.int32))], 1)
    return cv2.dilate(out, ellipse(grow)) > 0


def discs(places, ids, radius, side=CELLS):
    """A disc round each landmark."""
    out = np.zeros((side, side), np.uint8)
    for i in ids:
        if not np.isnan(places[i, 0]):
            cv2.circle(out, tuple(np.round(places[i] * side - 0.5).astype(int).tolist()), radius, 1, -1)
    return out > 0


def filled(field, known, smooth=0.0, spreads=(24, 12, 6, 3, 1.5), reach=3.0, least=0.02):
    """[field] (y, x, channels) carried from where it is known into the rest, from far to near, then smoothed."""
    shape = field.shape
    field = field.reshape(shape[0], shape[1], -1)
    value = np.where(known[..., None], field, 0).astype(np.float32)
    weight = known.astype(np.float32)
    out = value.copy()
    for s in spreads:
        k = cv2.GaussianBlur(weight, (0, 0), s)
        near = cv2.GaussianBlur(value, (0, 0), s).reshape(value.shape) / np.maximum(k, 1e-4)[..., None]
        a = (np.clip(k * reach, 0, 1) * (k > least))[..., None]
        out = np.where(known[..., None], value, out * (1 - a) + near * a)
    if smooth > 0:
        out = cv2.GaussianBlur(out, (0, 0), smooth)
    return out.reshape(shape)


def shrunk(values, weight, side):
    """(values averaged over the seen texels of each cell, the share of it that is seen)."""
    w = cv2.resize(weight, (side, side), interpolation=cv2.INTER_AREA)
    v = cv2.resize((values * weight[..., None]).astype(np.float32), (side, side), interpolation=cv2.INTER_AREA)
    return v / np.maximum(w, 1e-3)[..., None], w


class Layout:
    """Per texel of the face's square: the three landmarks round it and their weights, our head's normal, whether it is skin."""

    def __init__(self, side):
        self.side = side
        bank = np.load(BANK, allow_pickle=True)
        found = np.load(CORRESPONDENCE)
        zone = [str(n) for n in bank["zone_names"]].index("Face")
        rows, indices = bank["zone_vertex_ptr"], bank["zone_index_ptr"]
        uv, vertex = bank["body_uv"].astype(np.float64), bank["body_vertex"]
        triangles = bank["body_index"][indices[zone]:indices[zone + 1]].reshape(-1, 3)
        if triangles.max() < rows[zone + 1] - rows[zone] and rows[zone] > 0:
            triangles = triangles + rows[zone]
        row_of = {}
        for r in range(rows[zone], rows[zone + 1]):
            row_of.setdefault(int(vertex[r]), r)
        self.places = np.full((478, 2), np.nan)  # each landmark's place in the square, 0..1
        for i in range(468):
            corners = found["vertices"][i]
            if found["valid"][i] and all(int(v) in row_of for v in corners):
                at = np.array([uv[row_of[int(v)]] for v in corners])
                if np.ptp(at, axis=0).max() < 0.1:  # (not across a seam)
                    self.places[i] = (found["bary"][i][:, None] * at).sum(0)
        ids = np.where(~np.isnan(self.places[:, 0]))[0]
        base = bank["base"].astype(np.float64)
        faces = vertex[triangles]
        self.at = (found["bary"][:, :, None] * base[found["vertices"]]).sum(1)  # each landmark on our head (m)
        self.skin, self.skin_uv = base[faces], uv[triangles]
        across = np.cross(base[faces[:, 1]] - base[faces[:, 0]], base[faces[:, 2]] - base[faces[:, 0]])
        normals = np.zeros_like(base)
        for k in range(3):
            np.add.at(normals, faces[:, k], across)
        normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-12)
        own = np.arange(rows[zone], rows[zone + 1])
        drawn, seen = self._raster(uv[own], triangles - rows[zone], np.concatenate([normals[vertex[own]], base[vertex[own]]], 1))
        self.normal = drawn[..., :3] / np.maximum(np.linalg.norm(drawn[..., :3], axis=-1, keepdims=True), 1e-9)
        middle = seen & (np.abs(drawn[..., 3]) < 0.01) & (drawn[..., 5] > 0.06)
        if self.normal[middle][:, 2].mean() < 0:
            self.normal = -self.normal
        mesh = Delaunay(self.places[ids])
        y, x = np.mgrid[0:side, 0:side]
        texels = np.stack([(x + 0.5) / side, (y + 0.5) / side], -1).reshape(-1, 2)
        simplex = mesh.find_simplex(texels)
        inside = simplex >= 0
        turn = mesh.transform[simplex]
        two = np.einsum("nij,nj->ni", turn[:, :2], texels - turn[:, 2])
        weights = np.concatenate([two, 1 - two.sum(1, keepdims=True)], 1)
        self.corners = ids[mesh.simplices[np.where(inside, simplex, 0)]].astype(np.int32)
        self.weights = np.where(inside[:, None], weights, 0).astype(np.float32)
        holes = np.zeros((side, side), np.uint8)
        for ring in (*EYES, MOUTH_OPENING):
            p = self.places[list(ring)]
            cv2.fillPoly(holes, [np.round(p[~np.isnan(p[:, 0])] * side - 0.5).astype(np.int32)], 1)
        grow = max(1, int(round(side / 256)))
        holes = cv2.dilate(holes, np.ones((2 * grow + 1, 2 * grow + 1), np.uint8))
        self.mask = inside.reshape(side, side) & seen & (holes == 0)

    def lower_lip_line(self, ids):
        """The lower lip's own side of the line between the lips, for landmarks on that line. [places] has them on the upper
        lip's side: closed, the lips touch there, but on the map the inside of the mouth lies between the two."""
        at, uv = self.skin, self.skin_uv
        out = self.places[list(ids)].copy()
        a, b, c = at[:, 0], at[:, 1], at[:, 2]
        area = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (c[:, 0] - a[:, 0]) * (b[:, 1] - a[:, 1])
        for k, i in enumerate(ids):
            x, y = self.at[i, :2]
            above = None
            for down in np.arange(-0.0005, 0.0035, 0.0001):  # down the face, the frontmost skin of each step
                row = y - down
                w1 = ((x - a[:, 0]) * (c[:, 1] - a[:, 1]) - (c[:, 0] - a[:, 0]) * (row - a[:, 1])) / area
                w2 = ((b[:, 0] - a[:, 0]) * (row - a[:, 1]) - (x - a[:, 0]) * (b[:, 1] - a[:, 1])) / area
                w0 = 1 - w1 - w2
                hit = np.where((w0 >= 0) & (w1 >= 0) & (w2 >= 0) & (np.abs(area) > 1e-12))[0]
                if not len(hit):
                    continue
                t = hit[np.argmax((w0 * a[:, 2] + w1 * b[:, 2] + w2 * c[:, 2])[hit])]
                place = w0[t] * uv[t, 0] + w1[t] * uv[t, 1] + w2[t] * uv[t, 2]
                if above is not None and place[1] - above[1] > 0.01:  # over the inside of the mouth
                    out[k] = place
                    break
                above = place
        return out

    def _raster(self, uv, triangles, values):
        """Per-vertex values drawn over the square."""
        side = self.side
        out = np.zeros((side, side, values.shape[1]), np.float32)
        seen = np.zeros((side, side), bool)
        at = uv * side - 0.5
        for t in triangles:
            a, b, c = at[t]
            low = np.clip(np.floor(np.minimum(np.minimum(a, b), c)).astype(int), 0, side - 1)
            high = np.clip(np.ceil(np.maximum(np.maximum(a, b), c)).astype(int), 0, side - 1)
            xs, ys = np.meshgrid(np.arange(low[0], high[0] + 1), np.arange(low[1], high[1] + 1))
            u, v = b - a, c - a
            area = u[0] * v[1] - v[0] * u[1]
            if abs(area) < 1e-12:
                continue
            w1 = ((xs - a[0]) * v[1] - v[0] * (ys - a[1])) / area
            w2 = (u[0] * (ys - a[1]) - (xs - a[0]) * u[1]) / area
            w0 = 1 - w1 - w2
            hit = (w0 >= -1e-3) & (w1 >= -1e-3) & (w2 >= -1e-3)
            if hit.any():
                drawn = w0[..., None] * values[t[0]] + w1[..., None] * values[t[1]] + w2[..., None] * values[t[2]]
                out[ys[hit], xs[hit]] = drawn[hit]
                seen[ys[hit], xs[hit]] = True
        return out, seen


def harmonics(n):
    """Spherical harmonics of order 2 of directions: what a diffuse light can do to a surface."""
    x, y, z = n[..., 0], n[..., 1], n[..., 2]
    return np.stack([np.ones_like(x), x, y, z, x * y, x * z, y * z, x * x - y * y, 3 * z * z - 1], -1)


def lay(path, points, matrix, layout, segmenter=None):
    """A picture on the layout, its light taken off: (ln of each texel's linear rgb over the person's middle, NaN where unseen;
    how far the light fit is off; how strong the light is), or None. [points], [matrix]: face_survey/landmarks.py's."""
    image = cv2.imread(path)
    if image is None:
        return None
    side = layout.side
    h, w = image.shape[:2]
    at = (points[:, :2] * (w, h)).astype(np.float32)
    # brought to about the layout's own scale, so that a texel reads what it covers
    scale = np.linalg.norm(layout.places[33] - layout.places[263]) * side / max(np.linalg.norm(at[33] - at[263]), 1e-3)
    small = linear(image[:, :, ::-1].astype(np.float32) / 255.0).astype(np.float32)
    if scale < 1:
        small = cv2.resize(small, (max(1, int(w * scale)), max(1, int(h * scale))), interpolation=cv2.INTER_AREA)
    size = np.array([small.shape[1] / w, small.shape[0] / h], np.float32)
    where = (layout.weights[..., None] * (at[layout.corners] * size)).sum(1).reshape(side, side, 2) - 0.5
    seen = cv2.remap(small, where[..., 0], where[..., 1], cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT, borderValue=(0, 0, 0))
    good = layout.mask.copy()
    if segmenter is not None:
        good &= _skin_mask(image, where, small.shape, segmenter)
    turn = matrix[:3, :3] / np.maximum(np.linalg.norm(matrix[:3, :3], axis=0, keepdims=True), 1e-9)
    normal = layout.normal @ turn.T
    good &= normal[..., 2] > 0.25
    good &= (seen @ LUMA > 0.004) & (seen.max(-1) < 0.985)
    if good.sum() < 0.35 * layout.mask.sum():
        return None
    basis, value = harmonics(normal)[good], seen[good]
    # (the ridge keeps the light from taking what the skin's own pattern is; order 2 more than order 1)
    ridge = np.diag([0] + [0.004] * 3 + [0.03] * 5) * len(value)
    weight = np.ones(len(value))
    for _ in range(8):
        light = np.linalg.solve((basis * weight[:, None]).T @ basis + ridge, (basis * weight[:, None]).T @ value)
        fit = np.maximum(basis @ light, 1e-4)
        off = np.log(np.maximum(value @ LUMA, 1e-4)) - np.log(fit @ LUMA)
        off -= np.median(off)
        spread = 1.4826 * np.median(np.abs(off)) + 1e-3
        weight = 1 / np.maximum(np.abs(off) / (1.5 * spread), 1.0) * np.where(off > 2.0 * spread, 0.3, 1.0)  # shine is no skin
    shade = harmonics(normal) @ light
    middle = np.median(shade[good], 0)
    strength = float(np.log(np.quantile(fit @ LUMA, 0.95) / max(np.quantile(fit @ LUMA, 0.05), 1e-4)))
    good &= (shade @ LUMA) > 0.35 * (middle @ LUMA)
    skin = np.log(np.maximum(seen, 1e-4)) - np.log(np.maximum(shade, 0.3 * middle))
    skin -= np.median(skin[good], 0)
    skin[~good] = np.nan
    return skin.astype(np.float16), float(spread), strength


def _skin_mask(image, where, shape, segmenter):
    """Which texels are of a face's skin on the photo: no hair, no hand, no cloth."""
    import mediapipe
    rgb = cv2.resize(image[:, :, ::-1], (512, 512), interpolation=cv2.INTER_AREA).copy()
    face = np.ascontiguousarray(segmenter.segment(mediapipe.Image(image_format=mediapipe.ImageFormat.SRGB, data=rgb))
                                .confidence_masks[3].numpy_view())
    return cv2.remap(face, where[..., 0] / shape[1] * face.shape[1], where[..., 1] / shape[0] * face.shape[0],
                     cv2.INTER_LINEAR) > 0.6
