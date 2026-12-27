#!/usr/bin/env python3
"""The skin's detail maps, generated from the Vitruvian body's own geometry (nothing photographed).

    python3 tools/character/skin_detail/make_skin_detail.py build/character/human_bank.npz . [build/character/hair_head.npz]
    python3 tools/character/skin_detail/make_skin_detail.py --beard build/character/hair_head.npz .   (the beard's map alone)
    python3 tools/character/skin_detail/make_skin_detail.py --smile build/character/human_bank.npz .   (the smile's alone)

For each skin zone (face, torso, arms, legs) the neutral body is rasterised into the zone's UV square: every
texel learns where it is on the body (a position map). Anatomical regions and a smile's folds are then drawn as
functions of that position, so they land where they belong whatever the UV layout.

Writes assets/_universe/characters/human/skin/:

  skin_detail_<zone>_regions.webp  RGBA, where each skin detail of human_skin.gdshader may show:
        R = redness (cheeks, nose, chin, ears; knuckles, elbows, knees)
        G = freckles (nose bridge and cheeks first, then forehead; shoulders, upper back, forearms)
        B = the eyelids: up to 0.5 their thin skin, above it their moist rims, inside the lashes (the face's only)
        A = 1 where marks are allowed (freckles, moles), 0.5 where none are (round the lips, the eyelids' rims, inside the
            nostrils, behind the head where they would not be round), and from there down to 0 the lips
  skin_detail_face_smile.webp      RGBA, what a smile does to the skin: RG = its dimples (tangent-space slopes, 0.5 = flat),
        B = nothing, A = how much light its folds beside the mouth leave on it (1 = all).
        human_skin.gdshader adds them as the face smiles (FaceLife), the dimples by the person's own amount.
  skin_detail_face_beard.webp      RGBA, how much of each zone of a man's beard grows there (moustache, chin, cheeks,
        neck), from the head's (hair_head.npz beard_map, beard_zones.py's; written only when it is given):
        human_skin.gdshader shades the skin under a beard, and a shaven man's, by it.
  (A face's lines: make_face_lines.py. Its pores: bake_face_pores.py.)
  skin_detail.txt                  credit (the prefix covers every skin_detail_* file).
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy.interpolate import CubicSpline
from scipy.ndimage import gaussian_filter
from scipy.spatial import cKDTree

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "flame"))
from transfer_flame import read_targets  # noqa: E402

OUT_REL = "assets/_universe/characters/human/skin"
SIZES = {"Face": 2048, "Torso": 1024, "Arms": 1024, "Legs": 1024}
CREDIT = "Discord - ddurieux - 456525763215228948\n"
# The fold beside the mouth, from the nose's wing down, on the base body's left half (x, y in mm): the median of where
# FFHQ-Wrinkle's tracers put it on 383 smiling faces, level by level; and where a dimple is.
FOLD = ((20.4, 1601.9), (21.3, 1599.2), (23.5, 1594.1), (27.1, 1588.5), (30.6, 1583.4), (33.4, 1578.8), (34.7, 1574.6),
        (36.0, 1570.3), (35.9, 1566.3), (35.3, 1562.7), (34.8, 1558.7), (34.8, 1554.4), (34.1, 1550.1))
DIMPLE = (39.5, 1557.5)
# How far the fold's shade goes on either side of it, where 1/e of it is left (mm): towards the lips, and into the cheek (the light across
# it on 360 photos of women and men of 18 to 27, at rest and smiling: ../face_survey/fold_measure.py).
FOLD_WIDTH = (3.2, 4.2)
# The skin of a smile is not where it is at rest: the keys of the bank that take it there (real_heads/smile_keys.py), and how much of each.
SMILE_KEYS = {"Smile_Real_Shut_Left": 0.23, "Smile_Real_Teeth_Left": 0.23}
# The lips' outline on the face's UV square, from a corner to the middle: where photos have it (MediaPipe's landmarks on our
# face, tools/character/complexion/face_layout.py); and how far past it their colour still is (units of the square).
UPPER_LIP = ((0.3854, 0.6307), (0.4040, 0.6121), (0.4206, 0.6017), (0.4411, 0.5904), (0.4684, 0.5865), (0.5000, 0.5969))
LOWER_LIP = ((0.3854, 0.6307), (0.4048, 0.6513), (0.4216, 0.6626), (0.4420, 0.6738), (0.4708, 0.6798), (0.5000, 0.6820))
PAST_LIPS = 0.0014
# The lashes' two rows on the same square, from the eye's outer corner to the inner: the lids' moist rims lie between them, and
# are all there within RIM_SOFT.
UPPER_LASHES = ((0.318, 0.3630), (0.360, 0.3635), (0.390, 0.3625), (0.405, 0.3635), (0.420, 0.3670), (0.430, 0.3725))
LOWER_LASHES = ((0.318, 0.3770), (0.330, 0.3820), (0.350, 0.3850), (0.370, 0.3850), (0.390, 0.3840), (0.410, 0.3820), (0.420, 0.3795),
                (0.430, 0.3735))
RIM_SOFT = 0.0018
DIMPLE_SLOPE = 0.42
# How many times longer than wide the skin is on its square where marks begin to be fewer, and where there are none: the back of
# the head is laid out four times narrower than it is, and a mole there was a dash two centimetres long.
ROUND_ENOUGH, TOO_LONG = 2.2, 3.0


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def blob(p, centre, sigma):
    """Gaussian bump around a point; sigma per axis (x, y, z)."""
    d = (p - np.asarray(centre)) / np.asarray(sigma)
    return np.exp(-0.5 * (d * d).sum(-1))


def groove(distance, width):
    return np.exp(-(distance / width) ** 2)


def rasterise(uv, tris, values, size):
    """Interpolate per-vertex values (n, c) over the triangles in UV space -> (size, size, c), and a coverage mask."""
    c = values.shape[1]
    out = np.zeros((size, size, c), dtype=np.float32)
    seen = np.zeros((size, size), dtype=bool)
    px = uv * np.array([size, size]) - 0.5  # texel centres
    for t in tris:
        a, b, d = px[t[0]], px[t[1]], px[t[2]]
        lo = np.floor(np.minimum(np.minimum(a, b), d)).astype(int)
        hi = np.ceil(np.maximum(np.maximum(a, b), d)).astype(int)
        lo = np.clip(lo, 0, size - 1)
        hi = np.clip(hi, 0, size - 1)
        if hi[0] < lo[0] or hi[1] < lo[1]:
            continue
        xs, ys = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1))
        q = np.stack([xs, ys], -1).astype(np.float64)
        v0, v1, v2 = b - a, d - a, q - a
        den = v0[0] * v1[1] - v1[0] * v0[1]
        if abs(den) < 1e-12:
            continue
        w1 = (v2[..., 0] * v1[1] - v1[0] * v2[..., 1]) / den
        w2 = (v0[0] * v2[..., 1] - v2[..., 0] * v0[1]) / den
        w0 = 1.0 - w1 - w2
        inside = (w0 >= -1e-3) & (w1 >= -1e-3) & (w2 >= -1e-3)
        if not inside.any():
            continue
        val = w0[..., None] * values[t[0]] + w1[..., None] * values[t[1]] + w2[..., None] * values[t[2]]
        yy, xx = ys[inside], xs[inside]
        out[yy, xx] = val[inside]
        seen[yy, xx] = True
    return out, seen


def dilate(image, seen, passes=8):
    """Spread the covered texels into the empty ones around (no seam where mipmaps reach past an island)."""
    image, seen = image.copy(), seen.copy()
    for _ in range(passes):
        acc = np.zeros_like(image)
        cnt = np.zeros(seen.shape, dtype=np.float32)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            s = np.roll(np.roll(seen, dy, 0), dx, 1)
            acc += np.roll(np.roll(image, dy, 0), dx, 1) * s[..., None]
            cnt += s
        grow = (~seen) & (cnt > 0)
        image[grow] = acc[grow] / cnt[grow][:, None]
        seen = seen | grow
    return image


class Landmarks:
    """Points of the neutral face, measured on the mesh."""

    def __init__(self, bank):
        verts = bank["base"].astype(np.float64)
        zones = [str(z) for z in bank["zone_names"]]
        vptr = bank["zone_vertex_ptr"]

        def zone_points(name):
            z = zones.index(name)
            return verts[np.unique(bank["body_vertex"][vptr[z]:vptr[z + 1]])]

        iris = zone_points("Iris")
        left = iris[iris[:, 0] > 0]
        self.eye = left.mean(0)  # the character's left eye (+x); the right one is its mirror
        sclera = zone_points("Sclera_Cornea")
        sclera = sclera[sclera[:, 0] > 0]
        front = sclera[sclera[:, 2] > self.eye[2] - 0.012]
        self.eye_outer = front[np.argmax(front[:, 0])]
        self.eye_inner = front[np.argmin(front[:, 0])]
        self.eye_half_height = float(np.ptp(front[:, 1])) * 0.5
        # The ball of the eye: the sphere its white lies on.
        fit = np.linalg.lstsq(np.c_[2.0 * sclera, np.ones(len(sclera))], (sclera ** 2).sum(1), rcond=None)[0]
        self.ball, self.ball_radius = fit[:3], float(np.sqrt(fit[3] + (fit[:3] ** 2).sum()))
        face = zone_points("Face")
        mid = face[np.abs(face[:, 0]) < 0.003]
        self.nose_tip = mid[np.argmax(mid[:, 2])]
        # The nose's wing: the widest point of the nose, a little above its base, well in front of the cheeks.
        band = face[(np.abs(face[:, 1] - (self.nose_tip[1] - 0.012)) < 0.004) & (face[:, 2] > self.nose_tip[2] - 0.03)
                    & (np.abs(face[:, 0]) < 0.03)]
        self.nose_wing = band[np.argmax(band[:, 0])]
        mouth = zone_points("Mouth")
        lips = face[(np.abs(face[:, 1] - 1.556) < 0.02) & (face[:, 2] > 0.05)]
        self.mouth_corner = np.array([max(0.019, float(np.abs(mouth[:, 0]).max()) * 0.6), 1.5514, 0.0671])
        self.mouth_y = 1.560
        self.lips_half = (0.026, 0.0115)
        chin_front = mid[mid[:, 2] > 0.03]
        self.chin = chin_front[np.argmin(chin_front[:, 1])]
        self.brow_y = self.eye[1] + 0.019
        self.top = float(face[:, 1].max())
        print(f"eye {self.eye.round(4)} outer {self.eye_outer.round(4)} inner {self.eye_inner.round(4)} "
              f"nose tip {self.nose_tip.round(4)} wing {self.nose_wing.round(4)} chin {self.chin.round(4)} "
              f"lips {len(lips)} pts, top {self.top:.3f}")


def rims(size):
    """How much of the lids' moist rims each texel of the face is, 0..1: what lies between the two rows of lashes."""
    v, u = (np.mgrid[0:size, 0:size] + 0.5) / size
    u = np.minimum(u, 1.0 - u)
    over, under = (np.interp(u, *zip(*line)) for line in (UPPER_LASHES, LOWER_LASHES))
    ends = smoothstep(UPPER_LASHES[0][0], UPPER_LASHES[0][0] + RIM_SOFT, u) * smoothstep(
        UPPER_LASHES[-1][0], UPPER_LASHES[-1][0] - RIM_SOFT, u)
    return ends * smoothstep(over, over + RIM_SOFT, v) * smoothstep(under, under - RIM_SOFT, v)


def lips(size):
    """How much of a lip each texel of the face is, 0..1: the outline bent smoothly through its points, its edge soft."""
    fine = 4
    sides = []
    for half in (UPPER_LIP, LOWER_LIP):
        points = np.array(half + tuple((1.0 - u, v) for u, v in half[-2::-1]))
        t = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))])
        spline = CubicSpline(t, points)
        curve = spline(np.linspace(0.0, t[-1], 400))
        away = spline(np.linspace(0.0, t[-1], 400), 1)
        away = np.stack([away[:, 1], -away[:, 0]], -1) / np.linalg.norm(away, axis=1, keepdims=True)
        sides.append(curve + away * PAST_LIPS * (1.0 if half is UPPER_LIP else -1.0))
    drawn = Image.new("L", (size * fine // 2, size * fine // 2))
    ring = np.concatenate([sides[0], sides[1][::-1]]) * (size * fine // 2)
    ImageDraw.Draw(drawn).polygon([tuple(p) for p in ring], fill=255)
    soft = gaussian_filter(np.asarray(drawn.resize((size, size), Image.BOX), dtype=np.float32) / 255.0, 1.4 * size / 2048.0)
    return np.clip(soft, 0.0, 1.0)


def stretch(pos, uv, tris):
    """How many times longer than wide a round spot of the UV square is on the skin, at each vertex."""
    e1, e2 = pos[tris[:, 1]] - pos[tris[:, 0]], pos[tris[:, 2]] - pos[tris[:, 0]]
    u1, u2 = uv[tris[:, 1]] - uv[tris[:, 0]], uv[tris[:, 2]] - uv[tris[:, 0]]
    det = u1[:, 0] * u2[:, 1] - u2[:, 0] * u1[:, 1]
    det = np.where(np.abs(det) < 1e-14, 1e-14, det)[:, None]
    du = (e1 * u2[:, 1:2] - e2 * u1[:, 1:2]) / det
    dv = (e2 * u1[:, 0:1] - e1 * u2[:, 0:1]) / det
    a, b, c = (du * du).sum(1), (du * dv).sum(1), (dv * dv).sum(1)
    middle, apart = (a + c) * 0.5, np.sqrt(((a - c) * 0.5) ** 2 + b * b)
    longer = np.sqrt((middle + apart) / np.maximum(middle - apart, 1e-12))
    area = np.linalg.norm(np.cross(e1, e2), axis=1)
    total, weight = np.zeros(len(pos)), np.zeros(len(pos))
    for corner in range(3):
        np.add.at(total, tris[:, corner], np.minimum(longer, 10.0) * area)
        np.add.at(weight, tris[:, corner], area)
    return total / np.maximum(weight, 1e-12)


def face_regions(p, lm, longer):
    """R redness, G freckles, B eyelids, A marks allowed and lips -- for points p of the face zone, the skin [longer] there
    than wide on its square (stretch)."""
    q = p.copy()
    q[..., 0] = np.abs(q[..., 0])  # symmetric
    front = smoothstep(0.0, 0.035, q[..., 2])
    cheek = (lm.eye_outer[0] - 0.008, lm.nose_wing[1] + 0.006, lm.nose_wing[2] - 0.012)
    red = (blob(q, cheek, (0.016, 0.016, 0.03)) * 0.85
           + blob(q, lm.nose_tip, (0.012, 0.012, 0.02)) * 0.8
           + blob(q, lm.nose_wing, (0.007, 0.007, 0.02)) * 0.6
           + blob(q, lm.chin + np.array([0.0, 0.012, 0.0]), (0.012, 0.01, 0.03)) * 0.35
           + smoothstep(0.072, 0.082, q[..., 0]) * smoothstep(1.575, 1.59, q[..., 1]) * smoothstep(1.68, 1.665, q[..., 1]) * 0.7)
    bridge = (0.0, lm.eye[1] - 0.012, lm.nose_tip[2] - 0.012)
    freckles = (blob(q, bridge, (0.012, 0.012, 0.04))
                + blob(q, cheek, (0.02, 0.016, 0.04)) * 0.95
                + blob(q, (0.0, lm.nose_tip[1] + 0.008, lm.nose_tip[2]), (0.01, 0.01, 0.03)) * 0.7
                + smoothstep(lm.brow_y + 0.01, lm.brow_y + 0.03, q[..., 1]) * smoothstep(lm.top - 0.01, lm.top - 0.04, q[..., 1]) * 0.35
                ) * front
    # The lids, by how far from the eyeball the skin is, and their rims, between the two rows of lashes.
    off = np.linalg.norm(q - lm.ball, axis=-1) - lm.ball_radius
    lids = smoothstep(0.0095, 0.0045, off) * 0.5 + rims(p.shape[0]) * 0.5
    # Not on the lips, the lids' rims, inside the nostrils.
    lip = ((q[..., 0] / lm.lips_half[0]) ** 2 + ((q[..., 1] - lm.mouth_y) / lm.lips_half[1]) ** 2 < 1.0) & (q[..., 2] > 0.05)
    eye_d = np.hypot((q[..., 0] - lm.eye[0]) / 0.017, (q[..., 1] - lm.eye[1]) / (lm.eye_half_height + 0.003))
    lid = (eye_d < 1.0) & (q[..., 2] > lm.eye[2] - 0.02)
    nostril = (np.hypot(q[..., 0] - lm.nose_wing[0] * 0.55, q[..., 1] - (lm.nose_wing[1] - 0.004)) < 0.006) & (q[..., 2] > 0.06)
    round_there = smoothstep(TOO_LONG, ROUND_ENOUGH, longer)
    marks = (0.5 + 0.5 * round_there * ~(lip | lid | nostril)) * (1.0 - lips(p.shape[0]))
    return np.stack([np.clip(red, 0, 1), np.clip(freckles, 0, 1), lids, marks], -1)


def body_regions(p, zone):
    q = p.copy()
    q[..., 0] = np.abs(q[..., 0])
    if zone == "Torso":
        shoulders = smoothstep(1.2, 1.38, q[..., 1]) * (0.6 + 0.4 * smoothstep(0.05, 0.16, q[..., 0]))
        return np.stack([np.zeros_like(shoulders), shoulders, np.zeros_like(shoulders), np.ones_like(shoulders)], -1)
    if zone == "Arms":
        # Arms hang down in the A pose: the further from the shoulder, the lower.
        forearm = smoothstep(1.25, 0.95, q[..., 1]) * 0.8 + 0.35
        elbow = blob(q, (0.24, 1.08, -0.06), (0.03, 0.03, 0.03)) * 0.6
        knuckles = smoothstep(0.86, 0.80, q[..., 1]) * 0.5
        return np.stack([np.clip(elbow + knuckles, 0, 1), np.clip(forearm, 0, 1), np.zeros_like(forearm), np.ones_like(forearm)], -1)
    knees = blob(q, (0.1, 0.5, 0.07), (0.05, 0.04, 0.04)) * 0.6
    return np.stack([knees, np.full(knees.shape, 0.2), np.zeros_like(knees), np.ones_like(knees)], -1)


def at_rest(bank, line):
    """Where on the left half of the face at rest the skin is that a smile brings under a line (x, y in mm)."""
    rest = bank["base"].astype(np.float64)
    moved = rest.copy()
    for name, ids, delta, scale in read_targets(bank):
        if name in SMILE_KEYS:
            moved[ids] += delta * scale * SMILE_KEYS[name]
    zone = [str(z) for z in bank["zone_names"]].index("Face")
    skin = np.unique(bank["body_vertex"][bank["zone_vertex_ptr"][zone]:bank["zone_vertex_ptr"][zone + 1]])
    skin = skin[(rest[skin, 0] > 0.0) & (rest[skin, 2] > 0.03)]
    away, near = cKDTree(moved[skin, :2] * 1000.0).query(line, k=6)
    share = 1.0 / np.maximum(away, 0.01) ** 2
    share /= share.sum(1, keepdims=True)
    return line - (((moved - rest)[skin[near], :2] * 1000.0) * share[..., None]).sum(1)


def smile(p, lm, fold_line):
    """What a smile does to the skin at points p of the face: how much its folds shade it, 0..1, and the height of its dimples (negative = in)."""
    x, y, z = np.abs(p[..., 0]) * 1000.0, p[..., 1] * 1000.0, p[..., 2] * 1000.0
    front = smoothstep(20.0, 45.0, z)
    # The fold beside the mouth: a shade as wide as on photos (FOLD_WIDTH), strongest from the nose's wing to over the mouth's corner,
    # hardly any past it. (A relief, the cheek rising over it in 4 mm, caught the light in a pale ridge beside a thin dark line: on a face
    # of twenty, the fold of someone twice that age.)
    beyond, t = beside(x, y, fold_line)
    across = np.exp(-(np.abs(beyond) / np.where(beyond > 0.0, FOLD_WIDTH[1], FOLD_WIDTH[0])) ** 1.6)
    fold = across * smoothstep(-0.06, 0.1, t) * (1.0 - 0.7 * smoothstep(0.45, 0.75, t)) * smoothstep(1.0, 0.75, t) * front
    # (No crow's feet here: fine grooves caught the light as white scratches; the age's own lines do.)
    # Dimples: a dent in the cheek, longer than wide, beside the mouth's corner.
    dimple = -np.exp(-((x - DIMPLE[0]) / 4.2) ** 2 - ((y - DIMPLE[1]) / 7.0) ** 2) * front
    # Nothing on the lips (nor the mouth's inside, whose corners lie there too).
    lips = smoothstep(1.0, 1.4, np.hypot(x / (lm.lips_half[0] * 1000.0), (y - lm.mouth_y * 1000.0) / (lm.lips_half[1] * 1000.0)))
    return fold * lips, dimple * lips


def write_smile(posmap, seen, lm, bank, out):
    """The smile's map (the head of this file), from the face's position map."""
    fold, dimple = (dilate(made[..., None], seen)[..., 0] for made in smile(posmap, lm, at_rest(bank, np.array(FOLD))))
    left = 1.0 - 0.98 * fold  # (never quite 0: the importer repaints what an alpha of 0 hides)
    drawn = np.concatenate([scaled_slopes(dimple, DIMPLE_SLOPE) * 0.5 + 0.5, np.zeros_like(fold)[..., None], left[..., None]], -1)
    half = drawn.reshape(drawn.shape[0] // 2, 2, drawn.shape[1] // 2, 2, 4).mean((1, 3))
    Image.fromarray((half * 255 + 0.5).astype(np.uint8), "RGBA").save(
        os.path.join(out, "skin_detail_face_smile.webp"), "WEBP", lossless=True, exact=True, method=6)


def beside(x, y, line):
    """How far points are from a line (its points from the top down), less than 0 on its inner side, and where along it (0..1)."""
    best = np.full(x.shape, np.inf)
    side = np.ones(x.shape)
    along = np.zeros(x.shape)
    for k, (a, b) in enumerate(zip(line, line[1:])):
        ab = b - a
        t = ((x - a[0]) * ab[0] + (y - a[1]) * ab[1]) / (ab @ ab)
        inside = np.clip(t, 0.0, 1.0)
        away = np.hypot(x - a[0] - ab[0] * inside, y - a[1] - ab[1] * inside)
        nearer = away < best
        best = np.where(nearer, away, best)
        side = np.where(nearer, np.sign(ab[0] * (y - a[1]) - ab[1] * (x - a[0])), side)
        along = np.where(nearer, (k + np.clip(t, 0.0 if k else -1.0, 1.0 if k < len(line) - 2 else 2.0)) / (len(line) - 1.0), along)
    return best * side, along


def scaled_slopes(height, steepest):
    """Tangent-space slopes (x, y of the normal, OpenGL convention) of a height map, scaled so the steepest is `steepest`."""
    du = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5
    dv = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5
    scale = steepest / max(float(np.percentile(np.hypot(du, dv), 99.99)), 1e-9)
    return np.clip(np.stack([-du * scale, dv * scale], -1), -1.0, 1.0)


def write_beard(head, out):
    """The zones of a beard as the skin's shader reads them ([head]: hair_head.npz)."""
    # (Lossless, and exact: the other three zones count where the neck's, the alpha, is 0.)
    Image.fromarray(head["beard_map"], "RGBA").save(os.path.join(out, "skin_detail_face_beard.webp"), "WEBP", lossless=True,
                                                    exact=True, method=6)


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    if sys.argv[1] == "--beard":
        write_beard(np.load(sys.argv[2]), os.path.join(sys.argv[3], OUT_REL))
        return
    only_smile = sys.argv[1] == "--smile"
    if only_smile:
        del sys.argv[1]
    kept = np.load(sys.argv[1], allow_pickle=True)
    bank = {name: kept[name] for name in kept.files}  # (each read of the file's opens it again)
    out = os.path.join(sys.argv[2], OUT_REL)
    verts = bank["base"].astype(np.float64)
    zones = [str(z) for z in bank["zone_names"]]
    vptr, iptr = bank["zone_vertex_ptr"], bank["zone_index_ptr"]
    lm = Landmarks(bank)
    for zone, size in SIZES.items():
        if only_smile and zone != "Face":
            continue
        z = zones.index(zone)
        uv = bank["body_uv"][vptr[z]:vptr[z + 1]].astype(np.float64)
        pos = verts[bank["body_vertex"][vptr[z]:vptr[z + 1]]]
        tris = bank["body_index"][iptr[z]:iptr[z + 1]].reshape(-1, 3)
        posmap, seen = rasterise(uv, tris, np.column_stack([pos, stretch(pos, uv, tris)]), size)
        posmap = dilate(posmap, seen)
        posmap, longer = posmap[..., :3], posmap[..., 3]
        print(f"{zone}: {seen.mean() * 100:.0f} % of the UV square covered")
        if zone == "Face":
            write_smile(posmap, seen, lm, bank, out)
        if only_smile:
            return
        regions = face_regions(posmap, lm, longer) if zone == "Face" else body_regions(posmap, zone)
        Image.fromarray((np.clip(regions, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(
            os.path.join(out, f"skin_detail_{zone.lower()}_regions.webp"), "WEBP", quality=90, exact=True, method=6)
    if len(sys.argv) > 3:
        write_beard(np.load(sys.argv[3]), out)
    with open(os.path.join(out, "skin_detail.txt"), "w") as f:
        f.write(CREDIT)
    print("written to", out)


if __name__ == "__main__":
    main()
