"""The lines of a face -- forehead, frown, crow's feet, under the eyes, the folds beside the mouth, cheeks, lips, chin, neck --
in LAYOUTS different layouts, so that two old faces do not wear the same ones.

    python3 tools/character/skin_detail/make_face_lines.py build/character/human_bank.npz .

Needs numpy, scipy and Pillow. Where lines are, which way they run, how many and how long come from the wrinkles traced by
hand on 601 photos of FFHQ (FFHQ-Wrinkle), laid on our face's UV square and averaged: face_line_stats.npz holds the mean
direction at each place (cos and sin of twice the angle, weighted by how sure it is) and how often a line is there, under
35, from 35 to 50 and over 50. Every line is drawn anew along those directions; none is anyone's.

Between the lines the skin is not flat either (uneven()): soft hills and hollows, 3 to 10 mm across. On 1 791 unsmiling faces of
FFHQ, zone by zone and age by age, the colours of our older skins had the contrast of photos' (0.9 to 1.2 of it), their light half
to two thirds of it on the cheeks, at the mouth's corners and on the brow: what was missing was relief, and they looked too smooth
and too young. They come with the lines, as deep as each zone's are: a skin of twenty has none.

Writes, under assets/_universe/characters/human/skin/ (credit: skin_detail_face_lines.txt):

  skin_detail_face_lines.webp   the layouts side by side, SIZE px each, imported as a texture array:
        RG = the relief's slopes (tangent space, 0.5 = flat, SLOPE_RANGE to either end), B = how deep in a line the skin is
        (1 = smooth, 0 = the deepest). human_skin_detail.gdshaderinc draws one, chosen by the person's seed.
  skin_detail_face_line_zones.webp   which lines an expression deepens: R forehead (brows up), G frown, B round the eyes,
        A beside the mouth. The nine zones() go to the complexion's model (tools/character/complexion): how much of each
        zone's lines a person has is baked with their skin. `python3 make_face_lines.py zones .` writes this one alone.

The fold of the upper lid is one of them, though no wrinkle: everyone's from birth or nobody's, whatever the age. On 850
photos it shows on 70 to 90 % of the faces (40 to 60 % of East Asian ones), 3 to 7 mm over the lashes, 4 to 9 L darker than
the skin on either side; the sculpt has one too soft to be seen.
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, gaussian_filter1d, map_coordinates
from scipy.spatial import cKDTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_skin_detail import dilate, rasterise, smoothstep  # noqa: E402

OUT_REL = "assets/_universe/characters/human/skin"
SIZE = 1024
LAYOUTS = 4
UNITS = 260.0  # lengths below are in 260ths of the face's UV square: a unit is 1 to 1.5 mm on a face
DEEPEST = 0.42  # a line of depth 1
SLOPE_RANGE = 0.8
SEED = 20261224
STEP = 0.4
# Places on the left half of the face (u, v): the other mirrors them.
OUTER_EYE = (0.318, 0.362)
INNER_EYE = (0.428, 0.378)
# The fold beside the mouth, from the nose's wing down: the median of where the tracers put it on 78 faces at rest, level by level.
MOUTH_FOLD = ((0.414, 0.470), (0.411, 0.478), (0.404, 0.494), (0.397, 0.510), (0.387, 0.526), (0.376, 0.542), (0.365, 0.558),
              (0.356, 0.574), (0.350, 0.590), (0.347, 0.606), (0.347, 0.622), (0.350, 0.638), (0.354, 0.654), (0.355, 0.670))
# Where a smile stops deepening it (v, from none of it to all): the mouth's corner is at 0.613.
SMILE_ENDS = (0.645, 0.6)
# From the mouth's corner to the jaw, where the fold above goes on, bending in under the lip.
MOUTH_LINE = ((0.3535, 0.628), (0.355, 0.645), (0.356, 0.662), (0.360, 0.678), (0.366, 0.692), (0.375, 0.706))
# The crease under the lower lid, from beside the outer corner inward, and the long fold of a cheek, from under its bone to the jaw. (These
# three: the crests of where the tracers put lines on those over 50, face_line_stats' density. Drawn by eye, the first was 3 mm too low and
# stopped short of the corner, and the second was a few short strokes down the cheek: scars.)
LID_CREASE = ((0.287, 0.379), (0.297, 0.387), (0.310, 0.395), (0.323, 0.401), (0.348, 0.403), (0.373, 0.402), (0.398, 0.400),
              (0.423, 0.395), (0.438, 0.389))
CHEEK_FOLD = ((0.290, 0.528), (0.296, 0.548), (0.300, 0.572), (0.302, 0.604), (0.305, 0.634), (0.313, 0.664), (0.324, 0.694),
              (0.337, 0.720))
# The upper lid from the eye's inner corner outward, past its outer one: where the sculpt folds it, and the lashes' line.
LID_FOLD = ((0.4235, 0.3700), (0.418, 0.3625), (0.409, 0.3535), (0.398, 0.3455), (0.385, 0.3395), (0.370, 0.3355), (0.355, 0.3340),
            (0.342, 0.3345), (0.331, 0.3375), (0.322, 0.3425), (0.313, 0.3480), (0.304, 0.3540))
LASH_LINE = ((0.4240, 0.3725), (0.420, 0.3670), (0.405, 0.3630), (0.390, 0.3620), (0.360, 0.3630), (0.330, 0.3630), (0.318, 0.3620),
             (0.300, 0.3620))
# What the layouts have, each its own: forehead lines (how many, how long, how deep), the frown's (u of each line from the
# middle, in thousandths, with its length and its depth), how many crow's feet, folds under the eye below the lid's crease, how
# deep the cheek's long fold is (0 = none), how marked the edge of the bags under the eyes is (0..1), and the upper lid's fold:
# how high it is (share of the sculpt's height over the lashes, 6 mm), how deep, and how much the skin over it hangs on the outer
# side. (One fold only: two of the layouts had a second over it, as one lid in four has at twenty and one in three past fifty, and
# half of the young women they went to looked forty.)
LAYOUT = (
    {"forehead": (4, 74.0, 0.9), "frown": ((-20, 15, 0.9), (22, 13, 0.7)), "feet": 4, "under": 2, "cheek": 0.6, "second_fold": 0.5,
     "bag": 0.9, "lid": (1.25, 1.0, 0.0)},
    {"forehead": (3, 42.0, 0.7), "frown": ((-21, 17, 0.8), (17, 10, 0.45)), "feet": 3, "under": 1, "cheek": 0.0, "second_fold": 0.0,
     "bag": 0.35, "lid": (1.5, 0.9, 0.0)},
    {"forehead": (6, 56.0, 0.6), "frown": ((-25, 11, 0.6), (3, 9, 0.45), (24, 14, 0.7)), "feet": 6, "under": 3, "cheek": 0.8,
     "second_fold": 0.7, "bag": 0.6, "lid": (1.02, 0.9, 0.55)},
    {"forehead": (3, 96.0, 1.0), "frown": ((-22, 12, 0.5), (19, 18, 1.0)), "feet": 5, "under": 1, "cheek": 0.35, "second_fold": 0.35,
     "bag": 1.0, "lid": (1.36, 1.0, 0.3)},
)
# The soft relief between the lines (uneven()): (how wide its lumps are, in units, and how many times longer than wide) -> how steep it is,
# at depth 1, on the forehead, the frown's place, the crow's feet's, under the eyes, beside the mouth, on the cheeks, on the lips and chin,
# on the neck, and besides about the mouth's corners.
UNEVEN = {
    (0.8, 1.3): (0.04, 0.05, 0.06, 0.025, 0.03, 0.014, 0.0, 0.03, 0.05),
    (1.7, 1.3): (0.065, 0.06, 0.1, 0.03, 0.035, 0.032, 0.0, 0.04, 0.075),
    (3.2, 1.2): (0.07, 0.06, 0.11, 0.04, 0.03, 0.045, 0.0, 0.05, 0.09),
}


class Field:
    """Which way a face's lines run at each place."""

    def __init__(self, path):
        stats = np.load(path)
        self.cos2 = gaussian_filter(stats["cos2"].astype(np.float32), 0.8)
        self.sin2 = gaussian_filter(stats["sin2"].astype(np.float32), 0.8)
        self.side = self.cos2.shape[0]

    def at(self, u, v):
        """The angle there (radians, u to the right and v down), and how sure it is, 0..1."""
        where = [[v * self.side - 0.5], [u * self.side - 0.5]]
        c = float(map_coordinates(self.cos2, where, order=1, mode="nearest")[0])
        s = float(map_coordinates(self.sin2, where, order=1, mode="nearest")[0])
        return 0.5 * np.arctan2(s, c), min(np.hypot(c, s) * 1.5, 1.0)


def trace(field, start, heading, length, rng, wander=0.12, follow=1.0, bend=0.0, slow=0.0):
    """A line from start (u, v), first towards heading (radians), length long: along the field where it is sure (follow
    of it), else straight on, bending by bend radians every 10 units; it wavers by wander radians, and by slow in waves of 20 to 50
    units."""
    points = [np.array(start, dtype=np.float64)]
    angle = heading
    drift = 0.0
    waves = [(rng.uniform(0.13, 0.31), rng.uniform(0.0, 6.28)) for _ in range(2)]
    for step in range(int(length / STEP)):
        u, v = points[-1]
        run, sure = field.at(u, v)
        if np.cos(run - angle) < 0.0:
            run += np.pi
        turn = np.arctan2(np.sin(run - angle), np.cos(run - angle))
        if abs(turn) < 1.0:
            angle += turn * sure * follow * 0.25
        angle += bend * STEP / 10.0
        drift = 0.94 * drift + rng.normal(0.0, wander * 0.34)
        towards = angle + drift + slow * sum(np.sin(step * STEP * f + phase) for f, phase in waves)
        points.append(points[-1] + np.array([np.cos(towards), np.sin(towards)]) * STEP / UNITS)
    return np.array(points)


def across(field, middle, length, rng, bend=0.0, **how):
    """A line running both ways from its middle, one end bending as the other does."""
    right = trace(field, middle, 0.0, length * rng.uniform(0.4, 0.6), rng, bend=bend, **how)
    left = trace(field, middle, np.pi, length * rng.uniform(0.4, 0.6), rng, bend=-bend, **how)
    # Each half wavers on its own: smoothed over a few units, they meet without a point.
    return gaussian_filter1d(np.concatenate([left[:0:-1], right]), 3.5 / STEP, axis=0, mode="nearest")


class Canvas:
    """The relief of a layout: its lines (groove, 0..1) and the skin risen beside them (rise)."""

    def __init__(self, size):
        self.size = size
        self.px = size / UNITS
        self.groove = np.zeros((size, size), dtype=np.float32)
        self.rise = np.zeros((size, size), dtype=np.float32)
        self.shade = np.zeros((size, size), dtype=np.float32)
        self.hills = np.zeros((size, size), dtype=np.float32)

    def fold(self, points, strength, below, width=0.5, reach=8.0):
        """Skin folded over itself along points (u, v): a sharp line, the skin over it hanging a little and what it hides from
        the light below it, fading away from it. strength (0..1) at each point; below: the side of the line, seen along it,
        the hidden skin is on (1 or -1)."""
        at = points * self.size - 0.5
        dense = np.linspace(0.0, len(at) - 1.0, 900)
        path = np.stack([np.interp(dense, np.arange(len(at)), at[:, k]) for k in (0, 1)], -1)
        along = np.interp(dense, np.arange(len(at)), strength)
        way = gaussian_filter1d(np.gradient(path, axis=0), 12.0, axis=0, mode="nearest")
        way /= np.linalg.norm(way, axis=1, keepdims=True)
        far = reach * self.px
        lo = np.floor(path.min(0) - far).astype(int)
        hi = np.ceil(path.max(0) + far).astype(int)
        ys, xs = np.mgrid[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1]
        texels = np.stack([xs, ys], -1).reshape(-1, 2).astype(np.float64)
        away, nearest = cKDTree(path).query(texels)
        off = texels - path[nearest]
        under = (off[:, 0] * way[nearest, 1] - off[:, 1] * way[nearest, 0]) * below > 0.0
        d = away / self.px
        s = along[nearest]
        window = np.s_[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1]
        cut = s * (0.8 * np.exp(-(d / width) ** 2) + np.where(under, 0.28 * np.exp(-d / 1.1), 0.0))
        self.groove[window] = np.maximum(self.groove[window], cut.reshape(ys.shape))
        lift = np.where(under, 0.0, s * 0.26 * np.exp(-((d - 1.7) / 1.3) ** 2))
        self.rise[window] = np.maximum(self.rise[window], lift.reshape(ys.shape))
        dark = s * np.where(under, 0.85 * np.exp(-d / 4.0), 0.4 * np.exp(-(d / 0.9) ** 2))
        self.shade[window] = np.maximum(self.shade[window], dark.reshape(ys.shape))

    def line(self, points, depth, width, rng, ends=(0.35, 0.35), broken=0.3, swell=0.22):
        """A groove along points (u, v): depth 0..1, width (where it is a third of its depth), thinning out over the
        ends (shares of its length), broken 0..1 = how much it comes and goes, the skin beside it swelling by swell."""
        at = points * self.size - 0.5
        dense = np.linspace(0.0, len(at) - 1.0, max(int(len(at) * STEP * self.px * 2.0), 8))
        index = np.minimum(dense.astype(int), len(at) - 2)
        path = at[index] + (at[index + 1] - at[index]) * (dense - index)[:, None]
        t = dense / (len(at) - 1.0)
        length = len(at) * STEP
        strength = smoothstep(0.0, max(ends[0], 1e-3), t) * smoothstep(0.0, max(ends[1], 1e-3), 1.0 - t)
        waves = sum(np.sin(t * length * f + rng.uniform(0.0, 6.28)) for f in rng.uniform(0.25, 1.1, 3)) / 3.0
        strength = strength * np.clip(1.0 - broken * (0.6 + 1.2 * waves), 0.05, 1.15) * depth
        reach = width * 5.0 * self.px
        lo = np.clip(np.floor(path.min(0) - reach).astype(int), 0, self.size - 1)
        hi = np.clip(np.ceil(path.max(0) + reach).astype(int), 0, self.size - 1)
        if (hi <= lo).any():
            return
        ys, xs = np.mgrid[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1]
        away, nearest = cKDTree(path).query(np.stack([xs, ys], -1).reshape(-1, 2), distance_upper_bound=reach)
        inside = np.isfinite(away)
        d = away[inside] / self.px
        s = strength[nearest[inside]]
        w = width * (0.55 + 0.45 * np.minimum(s / max(depth, 1e-6), 1.0))
        cut = np.zeros(away.shape, dtype=np.float32)
        lift = np.zeros(away.shape, dtype=np.float32)
        cut[inside] = s * (0.7 * np.exp(-(d / w) ** 2) + 0.3 * np.exp(-(d / (0.45 * w)) ** 2))
        lift[inside] = s * swell * np.exp(-((d - 2.2 * w) / (1.1 * w)) ** 2)
        window = np.s_[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1]
        self.groove[window] = np.maximum(self.groove[window], cut.reshape(ys.shape))
        self.rise[window] = np.maximum(self.rise[window], lift.reshape(ys.shape))


def both_sides():
    return ((0, 1.0), (1, -1.0))


def place(point, side):
    return (point[0], point[1]) if side == 0 else (1.0 - point[0], point[1])


def forehead(canvas, field, rng, kind):
    count, length, depth = kind["forehead"]
    spacing = 0.135 / count
    for k in range(count):
        v = 0.272 - (k + 0.35) * spacing + rng.uniform(-0.12, 0.12) * spacing
        u = 0.5 + rng.uniform(-0.03, 0.03)
        left = length * rng.lognormal(0.0, 0.25)
        pieces = 1 if rng.uniform() < 0.35 else 2
        for piece in range(pieces):
            own = left / pieces * rng.uniform(0.9, 1.3)
            middle = u + (piece - 0.5 * (pieces - 1)) * (left / pieces + rng.uniform(-5.0, 5.0)) / UNITS
            at = (middle, v + rng.uniform(-0.006, 0.006))
            points = across(field, at, own, rng, bend=rng.uniform(0.01, 0.06), wander=0.1, follow=0.4, slow=0.11)
            canvas.line(points, depth * rng.uniform(0.65, 0.95) * (1.0 - 0.07 * k), rng.uniform(1.0, 1.5), rng, ends=(0.3, 0.3), broken=0.3,
                        swell=0.32)
    for _ in range(count * 4):  # finer ones between
        at = (0.5 + rng.normal(0.0, 0.085), rng.uniform(0.125, 0.275))
        points = trace(field, at, rng.choice([0.0, np.pi]), rng.uniform(5.0, 15.0), rng, wander=0.18, follow=0.5)
        canvas.line(points, rng.uniform(0.12, 0.32), rng.uniform(0.4, 0.6), rng, swell=0.1)


def frown(canvas, field, rng, kind):
    for from_middle, length, depth in kind["frown"]:
        u = 0.5 + from_middle * 0.001
        lean = np.sign(from_middle) * rng.uniform(0.05, 0.3)  # apart as they go up
        points = trace(field, (u - np.sin(lean) * 0.012, 0.318), -np.pi * 0.5 + lean, length, rng, wander=0.16, follow=0.3)
        canvas.line(points, depth, rng.uniform(0.8, 1.2), rng, ends=(0.4, 0.45), broken=0.2)
    for _ in range(rng.integers(1, 4)):  # across the root of the nose
        at = (0.5 - rng.uniform(0.012, 0.03), rng.uniform(0.352, 0.4))
        points = trace(field, at, rng.uniform(-0.15, 0.15), rng.uniform(7.0, 13.0), rng, wander=0.14, follow=0.3)
        canvas.line(points, rng.uniform(0.25, 0.6), rng.uniform(0.6, 0.9), rng, ends=(0.4, 0.4))


def crows_feet(canvas, field, rng, kind):
    for side, sign in both_sides():
        count = max(kind["feet"] + rng.integers(-1, 2), 2)
        for k in range(count):
            share = k / (count - 1.0)
            angle = -0.62 + 1.3 * share + rng.normal(0.0, 0.09)  # from up to down, away from the eye
            start = np.array(OUTER_EYE) + np.array([-np.cos(angle), np.sin(angle)]) * rng.uniform(2.5, 5.0) / UNITS
            heading = np.pi - angle if side == 0 else angle
            # (Traced, half of them stop within 9 units of the corner, and next to none goes past 20.)
            points = trace(field, place(start, side), heading, rng.uniform(8.0, 19.0) * (1.0 - 0.3 * abs(share - 0.55)), rng,
                           wander=0.12, follow=0.15, bend=sign * rng.uniform(-0.3, 0.12) * share, slow=0.08)
            canvas.line(points, rng.uniform(0.45, 0.95), rng.uniform(0.5, 0.8), rng, ends=(0.15, 0.6), broken=0.3)
        for _ in range(rng.integers(1, 3)):  # down along the orbit's rim, where the cheek hangs from it
            start = (rng.uniform(0.284, 0.304), rng.uniform(0.392, 0.408))
            heading = np.pi * 0.5 + (0.3 if side == 0 else -0.3) * rng.uniform(0.2, 1.4)
            points = trace(field, place(start, side), heading, rng.uniform(8.0, 17.0), rng, wander=0.1, follow=0.4)
            canvas.line(points, rng.uniform(0.3, 0.6), rng.uniform(0.55, 0.85), rng, ends=(0.3, 0.6), broken=0.3)
        for _ in range(6):
            angle = rng.uniform(-0.7, 0.9)
            start = np.array(OUTER_EYE) + np.array([-np.cos(angle), np.sin(angle)]) * rng.uniform(5.0, 15.0) / UNITS
            points = trace(field, place(start, side), (np.pi - angle if side == 0 else angle), rng.uniform(4.0, 9.0), rng, wander=0.2,
                           follow=0.3)
            canvas.line(points, rng.uniform(0.12, 0.3), rng.uniform(0.35, 0.5), rng, swell=0.1)


def under_eyes(canvas, field, rng, kind):
    for side, _ in both_sides():
        outward = np.pi if side == 0 else 0.0
        # The crease under the lower lid, all along it: the line most people have, and the deepest there.
        path = resampled(np.array(LID_CREASE) + (0.0, rng.uniform(-0.003, 0.004)))
        if side == 1:
            path[:, 0] = 1.0 - path[:, 0]
        path = path[int(rng.uniform(0.0, 0.1) * len(path)):int(rng.uniform(0.68, 0.98) * len(path))]
        canvas.line(path, rng.uniform(0.75, 1.0), rng.uniform(0.75, 1.05), rng, ends=(0.12, 0.5), broken=0.2, swell=0.3)
        for k in range(1, 1 + kind["under"]):  # the lid's own folds below it
            v = 0.402 + 0.0135 * k + rng.uniform(-0.003, 0.003)
            start = (0.415 - 0.006 * k - rng.uniform(0.0, 0.02), v)
            points = trace(field, place(start, side), outward, rng.uniform(17.0, 30.0), rng, wander=0.1, follow=0.9, slow=0.06)
            canvas.line(points, rng.uniform(0.3, 0.6) * (1.0 - 0.12 * k), rng.uniform(0.45, 0.7), rng, broken=0.45, swell=0.16)
        for _ in range(20):  # crepe
            start = (rng.uniform(0.335, 0.415), rng.uniform(0.4, 0.455))
            points = trace(field, place(start, side), outward, rng.uniform(4.0, 9.0), rng, wander=0.22, follow=0.8)
            canvas.line(points, rng.uniform(0.1, 0.24), rng.uniform(0.3, 0.45), rng, swell=0.05)
        # The hollow from the inner corner, down and out: soft, no line.
        heading = (np.pi - 0.75) if side == 0 else 0.75
        points = trace(field, place((INNER_EYE[0] - 0.004, INNER_EYE[1] + 0.03), side), heading, rng.uniform(26.0, 38.0), rng,
                       wander=0.05, follow=0.12, bend=0.33 if side == 0 else -0.33)
        canvas.line(points, rng.uniform(0.35, 0.6), rng.uniform(1.8, 2.6), rng, ends=(0.3, 0.5), broken=0.15, swell=0.3)


def bags(canvas, rng, kind):
    """The lower edge of the pouch under each eye, an arc hung from the inner corner to below the outer one (the pouch itself is
    a shape of the head's: Eyes_EyeBags*)."""
    along = np.linspace(-0.62, 0.6, 60)
    for side, _ in both_sides():
        middle, half, drop = 0.381 + rng.uniform(-0.004, 0.004), rng.uniform(0.055, 0.063), rng.uniform(0.04, 0.05)
        edge = np.stack([middle + along * half, 0.3945 + drop * (0.5 + 0.5 * np.cos(np.pi * along))], -1)
        if side == 1:
            edge[:, 0] = 1.0 - edge[:, 0]
        canvas.line(edge, 0.5 * kind["bag"] * rng.uniform(0.75, 1.15), rng.uniform(1.3, 1.9), rng, ends=(0.45, 0.45), broken=0.3, swell=0.2)


def soft_noise(size, rng, reach):
    """Smooth noise (0 on average, 1 of deviation) whose lumps are about `reach` units wide."""
    out = gaussian_filter(rng.normal(size=(size, size)).astype(np.float32), reach * size / UNITS, mode="wrap")
    return out / out.std()


def creased(size, rng, angle, apart):
    """Fine creases all over the square, 0..1: side by side along angle (radians), `apart` from each other, wavering, each with
    its own depth, coming and going along its length."""
    y, x = np.mgrid[0:size, 0:size].astype(np.float32) / size * UNITS
    phase = (y * np.cos(angle) - x * np.sin(angle)) / apart + 1.3 * soft_noise(size, rng, 13.0) + 0.35 * soft_noise(size, rng, 4.0)
    index = np.floor(phase).astype(int)
    own = rng.uniform(0.3, 1.0, index.max() - index.min() + 1)[index - index.min()]
    return np.exp(-((phase - index - 0.5) / 0.14) ** 2) * own * np.clip(0.55 + 0.6 * soft_noise(size, rng, 3.5), 0.0, 1.0)


def crepe(canvas, rng):
    """The fine creases of a thinned skin: down the cheeks to the jaw, and across below the eyes. (No others across the cheeks': seen from
    the side, by the ear, they read as scales.)"""
    size = canvas.size
    v, u = (np.mgrid[0:size, 0:size] + 0.5) / size
    for side, sign in both_sides():
        a = u if side == 0 else 1.0 - u
        cheek = smoothstep(0.2, 0.28, a) * smoothstep(0.375, 0.33, a) * smoothstep(0.42, 0.48, v) * smoothstep(0.8, 0.7, v)
        lid = smoothstep(0.31, 0.34, a) * smoothstep(0.43, 0.41, a) * smoothstep(0.392, 0.402, v) * smoothstep(0.47, 0.44, v)
        patchy = np.clip(0.65 + 0.35 * soft_noise(size, rng, 11.0), 0.1, 1.2)
        net = 0.28 * creased(size, rng, np.pi * 0.5 + sign * rng.uniform(0.15, 0.4), 2.7)  # down the cheek, leaning in
        fine = 0.4 * creased(size, rng, sign * rng.uniform(0.05, 0.25), 1.9)
        canvas.groove = np.maximum(canvas.groove, ((cheek * net + lid * fine) * patchy).astype(np.float32))


def resampled(points):
    """Points (u, v) along a bent line, STEP apart, its corners rounded."""
    fine = np.linspace(0.0, len(points) - 1.0, 400)
    curve = np.stack([np.interp(fine, np.arange(len(points)), points[:, k]) for k in (0, 1)], -1)
    curve = gaussian_filter1d(curve, 14.0, axis=0, mode="nearest")
    run = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(curve, axis=0), axis=1))]) * UNITS
    at = np.arange(0.0, run[-1], STEP)
    return np.stack([np.interp(at, run, curve[:, k]) for k in (0, 1)], -1)


def along(crest, aside, side, rng):
    """A person's own line along crest (u, v of the left half), up to aside to either side of it and bending as it goes."""
    path = np.array(crest)
    down = np.linspace(0.0, 1.0, len(path))
    path[:, 0] += rng.uniform(-1.0, 1.0) * aside + 0.4 * aside * np.sin(down * rng.uniform(3.0, 6.0) + rng.uniform(0.0, 6.28))
    if side == 1:
        path[:, 0] = 1.0 - path[:, 0]
    return path


def mouth_folds(canvas, field, rng, kind):
    for side, _ in both_sides():
        # The fold itself, where photos have it, give or take 1 mm by the nose and 3 by the mouth: a soft shadow, the crease in
        # it faint. (Followed along the field from the nose's wing, it ended 1 cm too far out: a scar on the cheek.)
        path = np.array(MOUTH_FOLD)
        down = np.linspace(0.0, 1.0, len(path))
        aside = rng.uniform(-1.0, 1.0) * (0.002 + 0.006 * down)
        path[:, 0] += aside + 0.0025 * np.sin(down * rng.uniform(3.0, 6.0) + rng.uniform(0.0, 6.28))
        if side == 1:
            path[:, 0] = 1.0 - path[:, 0]
        points = resampled(path)
        points = points[:int(len(points) * rng.uniform(0.72, 0.97))]
        canvas.line(points, rng.uniform(0.85, 1.0), rng.uniform(1.8, 2.4), rng, ends=(0.12, 0.55), broken=0.08, swell=0.35)
        canvas.line(points[4:-12], rng.uniform(0.2, 0.45), rng.uniform(0.6, 0.85), rng, ends=(0.3, 0.5), broken=0.35)
        if kind["second_fold"] > 0.0:
            down = (np.pi * 0.5 + 0.55) if side == 0 else (np.pi * 0.5 - 0.55)
            beside = (0.362 - rng.uniform(0.0, 0.012), rng.uniform(0.522, 0.55))
            points = trace(field, place(beside, side), down, rng.uniform(16.0, 27.0), rng, wander=0.08, follow=0.6)
            canvas.line(points, kind["second_fold"], rng.uniform(0.9, 1.3), rng, ends=(0.45, 0.45), broken=0.25)
        points = resampled(along(MOUTH_LINE, 0.004, side, rng))
        canvas.line(points[int(rng.uniform(0.0, 0.25) * len(points)):], rng.uniform(0.6, 0.95), rng.uniform(1.2, 1.8), rng, ends=(0.3, 0.5),
                    broken=0.15, swell=0.3)


def cheeks(canvas, field, rng, kind):
    for side, _ in both_sides():
        if kind["cheek"] > 0.0:  # one long fold, soft as the one beside the mouth, or a part of it
            points = resampled(along(CHEEK_FOLD, 0.007, side, rng))
            points = points[int(rng.uniform(0.0, 0.3) * len(points)):int(rng.uniform(0.75, 1.0) * len(points))]
            canvas.line(points, kind["cheek"] * rng.uniform(0.8, 1.0), rng.uniform(1.2, 1.8), rng, ends=(0.45, 0.5), broken=0.12, swell=0.3)
        for _ in range(8):
            start = (rng.uniform(0.2, 0.34), rng.uniform(0.43, 0.66))
            points = trace(field, place(start, side), np.pi * 0.5, rng.uniform(5.0, 12.0), rng, wander=0.2, follow=0.7)
            canvas.line(points, rng.uniform(0.1, 0.28), rng.uniform(0.4, 0.55), rng, swell=0.08)


def lips_and_chin(canvas, field, rng):
    for _ in range(rng.integers(9, 15)):  # up from the upper lip's edge
        aside = rng.uniform(-0.1, 0.1)
        start = (0.5 + aside, 0.6 + 3.0 * aside * aside)
        points = trace(field, start, -np.pi * 0.5 + aside * 3.0, rng.uniform(5.0, 11.0), rng, wander=0.1, follow=0.0)
        canvas.line(points, rng.uniform(0.2, 0.55), rng.uniform(0.4, 0.6), rng, ends=(0.05, 0.6))
    middle = (0.5 + rng.uniform(-0.012, 0.012), 0.716 + rng.uniform(-0.004, 0.004))
    points = across(field, middle, rng.uniform(17.0, 27.0), rng, bend=0.25, wander=0.05, follow=0.5)
    canvas.line(points, 0.5, 1.6, rng, ends=(0.4, 0.4), broken=0.1)  # under the lower one


def neck(canvas, rng, places):
    """Rings under the jaw, by where the skin is on the body (places: x, y, z in m for every texel)."""
    x, y, z = places[..., 0], places[..., 1], places[..., 2]
    chin = 1.505
    for level in (chin - 0.045 - rng.uniform(0.0, 0.008), chin - 0.07 - rng.uniform(0.0, 0.01)):
        waver = sum(np.sin(x * f + rng.uniform(0.0, 6.28)) for f in rng.uniform(40.0, 130.0, 3)) / 3.0
        gap = (y - level - 0.004 * (x / 0.05) ** 2 - 0.002 * waver) * 1000.0
        shown = smoothstep(-0.01, 0.03, z) * (y < chin - 0.02) * np.clip(0.75 + 0.6 * waver, 0.2, 1.0) * 0.6
        canvas.groove = np.maximum(canvas.groove, (shown * np.exp(-(gap / 1.5) ** 2)).astype(np.float32))


def upper_lids(canvas, rng, kind):
    """The fold over the lashes, from the inner corner to past the outer one."""
    high, deep, hangs = kind["lid"]
    fold, lashes = np.array(LID_FOLD), np.array(LASH_LINE)
    t = np.linspace(0.0, 1.0, 60)
    fold = np.stack([np.interp(t, np.linspace(0.0, 1.0, len(fold)), fold[:, k]) for k in (0, 1)], -1)
    fold = gaussian_filter1d(fold, 2.5, axis=0, mode="nearest")
    edge = np.interp(fold[:, 0], lashes[::-1, 0], lashes[::-1, 1])
    v, u = (np.mgrid[0:canvas.size, 0:canvas.size] + 0.5) / canvas.size
    for side, sign in both_sides():
        own = high * rng.uniform(0.94, 1.06)
        # Hanging skin comes down on the outer half, and its fold goes on past the eye.
        share = own * (1.0 - 0.45 * hangs * smoothstep(0.45, 0.85, t)) + 0.012 * np.sin(t * 9.0 + rng.uniform(0.0, 6.28))
        line = np.stack([fold[:, 0], edge + (fold[:, 1] - edge) * share], -1)
        strength = deep * smoothstep(0.02, 0.22, t) * smoothstep(0.98, 0.74 + 0.12 * hangs, t)
        if side == 1:
            line = np.stack([1.0 - line[:, 0], line[:, 1]], -1)
        canvas.fold(line, strength, sign)
    # No shade on the eye's side of the lashes, whose skin is the lid's rim.
    rim = np.interp(0.5 - np.abs(u - 0.5), lashes[::-1, 0], lashes[::-1, 1])
    canvas.shade *= smoothstep(rim + 0.004, rim, v)


def zones(size):
    """How much of each zone every texel is in (they sum to 1 at most): forehead, frown, crow's feet, under the eyes, folds
    beside the mouth, cheeks, lips and chin, neck, the upper lids."""
    v, u = (np.mgrid[0:size, 0:size] + 0.5) / size
    a = np.abs(u - 0.5)
    brow = smoothstep(0.298, 0.278, v)
    middle = smoothstep(0.075, 0.05, a)
    lower = smoothstep(0.255, 0.285, v)
    frown_at = middle * lower * smoothstep(0.425, 0.405, v)
    forehead_at = brow * (1.0 - frown_at)
    eye_band = smoothstep(0.285, 0.305, v) * (1.0 - frown_at)
    outside = smoothstep(0.172, 0.187, a)
    feet = eye_band * outside * smoothstep(0.47, 0.42, v)
    lid = eye_band * (1.0 - outside) * smoothstep(0.38, 0.366, v)
    under = eye_band * (1.0 - outside) * smoothstep(0.475, 0.455, v) - lid
    below = 1.0 - np.clip(brow + frown_at + feet + under + lid, 0.0, 1.0)
    throat = smoothstep(0.83, 0.86, v)
    beside = below * (1.0 - throat)
    fold = beside * smoothstep(0.168, 0.148, a) * smoothstep(0.07, 0.085, a)
    centre = beside * smoothstep(0.085, 0.07, a)
    cheek = beside * smoothstep(0.148, 0.168, a)
    return np.stack([forehead_at, frown_at, feet, under, fold, cheek, centre, below * throat, lid], -1).astype(np.float32)


def moved(size):
    """Which lines an expression deepens, as a picture (the head of this file)."""
    parts = zones(size)
    v = ((np.arange(size) + 0.5) / size)[:, None]
    # A smile folds the cheek down to the mouth's corner. What runs from there to the jaw, and the lines of the lips, come with age and
    # are there at rest: deepened by the smile of a face of twenty, they made it forty (of eleven of FFHQ's, none has a line there).
    beside = parts[..., 4] * smoothstep(*SMILE_ENDS, v)
    told = np.stack([parts[..., 0], parts[..., 1], parts[..., 2] + parts[..., 3], beside], -1)
    return Image.fromarray((np.clip(told, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8), "RGBA")


def swells(size, rng, reach, longer, angle):
    """Smooth noise (0 on average, 1 of deviation), its lumps `reach` units wide and `longer` times that along angle (radians)."""
    fy, fx = np.meshgrid(np.fft.fftfreq(size) * size / UNITS, np.fft.fftfreq(size) * size / UNITS, indexing="ij")
    on, off = fx * np.cos(angle) + fy * np.sin(angle), fy * np.cos(angle) - fx * np.sin(angle)
    keep = np.exp(-2.0 * np.pi ** 2 * ((on * reach * longer) ** 2 + (off * reach) ** 2))
    out = np.fft.ifft2(np.fft.fft2(rng.normal(size=(size, size))) * keep).real
    return (out / out.std()).astype(np.float32)


def uneven(canvas, rng):
    """The soft hills and hollows, 3 to 10 mm across, of a skin that has thinned and lost its hold: what the light finds on an older
    face between its lines (without them the colours of our older skins had the contrast of photos', their light half of it)."""
    size = canvas.size
    v, u = (np.mgrid[0:size, 0:size] + 0.5) / size
    a = np.abs(u - 0.5)
    parts = zones(size)
    mouth = np.exp(-((a - 0.135) / 0.035) ** 2 - ((v - 0.675) / 0.05) ** 2)
    eye = smoothstep(0.2, 0.17, a) * smoothstep(0.29, 0.31, v) * smoothstep(0.41, 0.39, v) * smoothstep(0.05, 0.07, a)
    apple = np.exp(-((a - 0.165) / 0.05) ** 2 - ((v - 0.505) / 0.05) ** 2)  # which stays the fullest, and the jaw's edge
    jaw = smoothstep(0.7, 0.78, v)
    # Along the brow and round the eye's outer corner they lie across, down the cheeks they hang, leaning in: each way by how much of it.
    flat = gaussian_filter(np.clip(parts[..., 0] + parts[..., 2], 0.0, 1.0), 6.0 * canvas.px)
    left = (1.0 - flat) * smoothstep(0.56, 0.44, u)
    ways = np.sqrt(np.stack([flat, left, np.clip(1.0 - flat - left, 0.0, 1.0)]))
    for (reach, longer), slopes in UNEVEN.items():
        level = sum(parts[..., zone] * slopes[zone] for zone in range(8)) + mouth * slopes[8]
        level = gaussian_filter(level * (1.0 - 0.75 * apple) * (1.0 - 0.3 * jaw), 4.0 * canvas.px) * (1.0 - eye)
        hills = sum(way * swells(size, rng, reach, longer, angle) for way, angle in zip(ways, (0.0, np.pi * 0.5 + 0.3, np.pi * 0.5 - 0.3)))
        canvas.hills += (hills * level * reach * 1.41 / DEEPEST).astype(np.float32)


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(sys.argv[2], OUT_REL)
    moved(256).save(os.path.join(out, "skin_detail_face_line_zones.webp"), "WEBP", lossless=True, exact=True, method=6)
    if sys.argv[1] == "zones":
        return
    field = Field(os.path.join(here, "face_line_stats.npz"))
    bank = np.load(sys.argv[1], allow_pickle=True)
    z = [str(name) for name in bank["zone_names"]].index("Face")
    first, last = bank["zone_vertex_ptr"][z], bank["zone_vertex_ptr"][z + 1]
    places, seen = rasterise(bank["body_uv"][first:last].astype(np.float64), bank["body_index"][
        bank["zone_index_ptr"][z]:bank["zone_index_ptr"][z + 1]].reshape(-1, 3), bank["base"].astype(np.float64)[
        bank["body_vertex"][first:last]], SIZE // 2)
    places = np.repeat(np.repeat(dilate(places, seen), 2, 0), 2, 1)
    tiles = []
    for index, kind in enumerate(LAYOUT):
        rng = np.random.default_rng([SEED, index])
        canvas = Canvas(SIZE)
        forehead(canvas, field, rng, kind)
        frown(canvas, field, rng, kind)
        crows_feet(canvas, field, rng, kind)
        under_eyes(canvas, field, rng, kind)
        bags(canvas, rng, kind)
        crepe(canvas, rng)
        mouth_folds(canvas, field, rng, kind)
        cheeks(canvas, field, rng, kind)
        lips_and_chin(canvas, field, rng)
        neck(canvas, rng, places)
        upper_lids(canvas, rng, kind)
        uneven(canvas, rng)
        height = (canvas.rise * (1.0 - np.minimum(canvas.groove * 2.0, 1.0)) - canvas.groove + canvas.hills) * DEEPEST
        mm = UNITS / SIZE
        du = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5 / mm
        dv = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5 / mm
        slopes = np.stack([-du, dv], -1) / SLOPE_RANGE
        print("layout %d: steepest %.2f, 1 %% of the skin over %.2f" % (index, np.abs(slopes).max() * SLOPE_RANGE,
                                                                       np.percentile(np.abs(slopes).max(-1), 99.0) * SLOPE_RANGE))
        tile = np.concatenate([np.clip(slopes * 0.5 + 0.5, 0.0, 1.0), 1.0 - np.clip(canvas.groove + canvas.shade, 0.0, 1.0)[..., None]], -1)
        tiles.append((tile * 255.0 + 0.5).astype(np.uint8))
    sheet = np.vstack([np.hstack(tiles[:2]), np.hstack(tiles[2:])])
    Image.fromarray(sheet, "RGB").save(os.path.join(out, "skin_detail_face_lines.webp"), "WEBP", lossless=True, method=6)
    print("written to", out)


if __name__ == "__main__":
    main()
