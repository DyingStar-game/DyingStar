"""The lines of a face -- forehead, frown, crow's feet, under the eyes, the folds beside the mouth, cheeks, lips, chin, neck --
in LAYOUTS different layouts, so that two old faces do not wear the same ones.

    python3 tools/character/skin_detail/make_face_lines.py build/character/human_bank.npz .

Needs numpy, scipy and Pillow. Where lines are, which way they run, how many and how long come from the wrinkles traced by
hand on 601 photos of FFHQ (FFHQ-Wrinkle), laid on our face's UV square and averaged: face_line_stats.npz holds the mean
direction at each place (cos and sin of twice the angle, weighted by how sure it is) and how often a line is there, under
35, from 35 to 50 and over 50. Every line is drawn anew along those directions; none is anyone's.

How many a face has and how long they are is theirs too (face_survey/lines_stats.py): on faces at rest a forehead has 2 to 4 strokes of
27 mm at forty and 5 past fifty, an eye's corner 1 or 2 of 13 mm on each side, a nose-to-mouth fold 22 mm long at twenty and 38 past
fifty; under an eye runs one line, 8 mm under the lid, and a second, 4 mm lower and half as dark, on one eye in six (`lines_stats.py where`);
and which zones are lined goes with nobody's other zones (the amounts of two zones go together by 0.0 to 0.3 once the age is taken out): each
zone has its layouts, and a person one of each.

Few lines, then, long and whole. (Until 2026-12-28 they were many and broken, with a net of fine creases down the cheeks and soft hills
between: set on what a judge of ages, which misreads our pictures, said of them, they crumpled every skin past thirty.)

Writes, under assets/_universe/characters/human/skin/ (credit: skin_detail_face_lines.txt):

  skin_detail_face_lines.webp   the layouts side by side, SIZE px each, imported as a texture array:
        RG = the relief's slopes (tangent space, 0.5 = flat, SLOPE_RANGE to either end), B = how deep in a line the skin is
        (1 = smooth, 0 = the deepest). human_skin_detail.gdshaderinc draws one, chosen by the person's seed.
  skin_detail_face_line_zones.webp   which lines an expression deepens: R forehead (brows up), G frown, B round the eyes,
        A beside the mouth.
  and build/character/line_zones.npz, the ten zones(): how much of each zone's lines a person has is baked with their skin, by the
        complexion's model, which takes them with
        godot --headless --path . res://tools/character/complexion/pack_complexion.tscn -- --zones=$PWD/build/character/line_zones.npz
        `python3 make_face_lines.py zones .` writes these two alone.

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
MOUTH_FOLD = ((0.4185, 0.460), (0.414, 0.470), (0.411, 0.478), (0.404, 0.494), (0.397, 0.510), (0.387, 0.526), (0.376, 0.542), (0.365, 0.558),
              (0.356, 0.574), (0.350, 0.590), (0.347, 0.606), (0.347, 0.622), (0.350, 0.638), (0.354, 0.654), (0.355, 0.670))
# Where a smile stops deepening it (v, from none of it to all): the mouth's corner is at 0.613.
SMILE_ENDS = (0.645, 0.6)
# From the mouth's corner, out over the end of the lips' own crease and down towards the jaw, bending in under the lip: past fifty the
# tracers' lines crowd at (0.353, 0.643), and lead there from the corner (0.385, 0.630). (Drawn from beside the corner straight down until
# 2026-12-29, it was a bar of its own on each side of the mouth: a puppet's jaw.)
MOUTH_LINE = ((0.3795, 0.6315), (0.3690, 0.6335), (0.3600, 0.6375), (0.3545, 0.6450), (0.3522, 0.6555), (0.3522, 0.6675), (0.3545, 0.6810),
              (0.3590, 0.6960))
# The crease under the lower lid, from beside the outer corner inward: where the longest line the tracers put under each of 830 eyes runs,
# 5 mm under the lid by the nose, 8 under the pupil, 10 beside it.
LID_CREASE = ((0.2924, 0.3824), (0.3032, 0.3887), (0.3172, 0.3940), (0.3397, 0.3990), (0.3624, 0.3988), (0.3852, 0.3955), (0.4082, 0.3909),
              (0.4261, 0.3865))
# The long fold of a cheek, from under its bone to the jaw. (It and MOUTH_LINE: the crests of where the tracers put lines on those over 50,
# face_line_stats' density. Drawn by eye, it was a few short strokes down the cheek: scars.)
CHEEK_FOLD = ((0.292, 0.490), (0.294, 0.520), (0.297, 0.548), (0.299, 0.572), (0.302, 0.604), (0.306, 0.634), (0.313, 0.664),
              (0.323, 0.690))
# The upper lid from the eye's inner corner outward, past its outer one: where the sculpt folds it, and the lashes' line.
LID_FOLD = ((0.4235, 0.3700), (0.418, 0.3625), (0.409, 0.3535), (0.398, 0.3455), (0.385, 0.3395), (0.370, 0.3355), (0.355, 0.3340),
            (0.342, 0.3345), (0.331, 0.3375), (0.322, 0.3425), (0.313, 0.3480), (0.304, 0.3540))
LASH_LINE = ((0.4240, 0.3725), (0.420, 0.3670), (0.405, 0.3630), (0.390, 0.3620), (0.360, 0.3630), (0.330, 0.3630), (0.318, 0.3620),
             (0.300, 0.3620))
# What the layouts have, each its own. A line's depth is its share of the deepest's: those at 1 are the first to show, those at a third
# only on the oldest. Forehead: each line's height over the brows (units), length, depth; and how they all bend (units): how far they dip
# in the middle, between the brows' arches, and how far they come down at the temples. Frown: each line's place from the middle
# (thousandths of the square), length, depth. How deep each crow's foot is, from the lowest to the highest. The lines beside the crease of
# each lower lid, left then right: how far under it (units; over it: under 0), depth, from where to where along it (shares, from the outer
# end). The long lines of the cheek, from the inner one out. How far down the fold beside the mouth goes (share), and how deep its line
# from the mouth's corner is. How deep the crease under the lower lip is. How marked the edge of the bags under the eyes is (0..1). And the
# upper lid's fold: how high it is (share of the sculpt's height over the lashes, 6 mm), how deep, and how much the skin over it hangs on
# the outer side. (One fold only: two of the layouts had a second over it, as one lid in four has at twenty and one in three past fifty,
# and half of the young women they went to looked forty.)
LAYOUT = (
    {"forehead": ((7.0, 58.0, 0.4), (14.0, 92.0, 1.0), (22.0, 82.0, 0.62), (30.0, 60.0, 0.25)), "bend": (1.8, 5.0),
     "frown": ((-20, 21, 0.9), (23, 17, 0.65)), "feet": (0.75, 1.0, 0.65),
     "under": (((2.9, 0.45, 0.24, 0.7),), ()), "cheek": (0.7,), "mouth": (0.8, 0.7),
     "chin": 0.7, "bag": 0.7, "lid": (1.25, 1.0, 0.0)},
    {"forehead": ((10.0, 88.0, 1.0), (20.0, 66.0, 0.45)), "bend": (-1.2, 6.5),
     "frown": ((-18, 23, 0.9),), "feet": (1.0, 0.7), "under": ((), ((-2.4, 0.25, 0.2, 0.6),)), "cheek": (0.4,), "mouth": (0.66, 0.3),
     "chin": 0.2, "bag": 0.3, "lid": (1.5, 0.9, 0.0)},
    {"forehead": ((5.0, 50.0, 0.35), (11.0, 80.0, 0.65), (17.5, 98.0, 1.0), (24.5, 86.0, 0.7), (32.0, 58.0, 0.4)), "bend": (3.4, 6.0),
     "frown": ((-25, 19, 0.75), (25, 23, 0.9)), "feet": (0.6, 0.95, 1.0, 0.75),
     "under": (((3.1, 0.5, 0.18, 0.62), (-2.3, 0.25, 0.3, 0.7)), ((2.7, 0.4, 0.3, 0.75),)), "cheek": (0.8, 0.4), "mouth": (0.95, 0.95), "chin": 1.0, "bag": 0.5, "lid": (1.02, 0.9, 0.55)},
    {"forehead": ((8.0, 72.0, 0.55), (16.5, 94.0, 1.0), (26.0, 70.0, 0.35)), "bend": (0.6, 3.5),
     "frown": ((-14, 15, 0.5), (20, 25, 0.9)), "feet": (0.9, 1.0, 0.8),
     "under": ((), ()), "cheek": (0.55,), "mouth": (0.88, 0.5),
     "chin": 0.35, "bag": 0.85, "lid": (1.36, 1.0, 0.3)},
)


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
        drift = 0.97 * drift + rng.normal(0.0, wander * 0.24)
        towards = angle + drift + slow * sum(np.sin(step * STEP * f + phase) for f, phase in waves)
        points.append(points[-1] + np.array([np.cos(towards), np.sin(towards)]) * STEP / UNITS)
    return gaussian_filter1d(np.array(points), 2.0 / STEP, axis=0, mode="nearest")


class Canvas:
    """The relief of a layout: its lines (groove, 0..1) and the skin risen beside them (rise)."""

    def __init__(self, size):
        self.size = size
        self.px = size / UNITS
        self.groove = np.zeros((size, size), dtype=np.float32)
        self.rise = np.zeros((size, size), dtype=np.float32)
        self.shade = np.zeros((size, size), dtype=np.float32)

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

    def line(self, points, depth, width, rng, ends=(0.35, 0.35), wavers=0.25, swell=0.22, hangs=0.0, slopes=0.0, far=2.2):
        """A groove along points (u, v): depth 0..1, width (where it is a third of its depth), thinning out over the
        ends (shares of its length), wavers 0..1 = how much shallower it gets here and there, in waves of 20 to 60 mm, the skin
        beside it swelling by swell. hangs, -1..1: a fold more than a groove, the skin on its right (seen along it: 1) or on its
        left (-1) swollen over it, further out, and flat on the other. slopes, -1..1: how much of its depth the skin comes down
        slowly on that side, over far units, as a cheek does to the fold beside the mouth, whose other side is a step."""
        at = points * self.size - 0.5
        dense = np.linspace(0.0, len(at) - 1.0, max(int(len(at) * STEP * self.px * 2.0), 8))
        index = np.minimum(dense.astype(int), len(at) - 2)
        path = at[index] + (at[index + 1] - at[index]) * (dense - index)[:, None]
        t = dense / (len(at) - 1.0)
        length = len(at) * STEP
        strength = smoothstep(0.0, max(ends[0], 1e-3), t) * smoothstep(0.0, max(ends[1], 1e-3), 1.0 - t)
        waves = sum(np.sin(t * length * f + rng.uniform(0.0, 6.28)) for f in rng.uniform(0.14, 0.42, 2)) / 2.0
        strength = strength * (1.0 - wavers * (0.5 + 0.5 * waves)) * depth
        reach = max(width * 5.0, far * 4.0 if slopes else 0.0) * self.px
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
        across = 0.7 * np.exp(-(d / w) ** 2) + 0.3 * np.exp(-(d / (0.45 * w)) ** 2)
        over = 0.0
        if hangs or slopes:
            way = np.gradient(path, axis=0)
            off = np.stack([xs, ys], -1).reshape(-1, 2)[inside] - path[nearest[inside]]
            right = off[:, 1] * way[nearest[inside], 0] - off[:, 0] * way[nearest[inside], 1] > 0.0
            over = np.where(right, hangs, -hangs)
            long = abs(slopes) * (right == (slopes > 0.0))
            across = (1.0 - long) * across + long * np.exp(-d / far)
        cut[inside] = s * across
        out = np.maximum(over, 0.0)
        lift[inside] = s * swell * (1.0 + over) * np.exp(-((d - (2.2 + 0.5 * out) * w) / ((1.1 + 0.3 * out) * w)) ** 2)
        window = np.s_[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1]
        self.groove[window] = np.maximum(self.groove[window], cut.reshape(ys.shape))
        self.rise[window] = np.maximum(self.rise[window], lift.reshape(ys.shape))


def both_sides():
    return ((0, 1.0), (1, -1.0))


def place(point, side):
    return (point[0], point[1]) if side == 0 else (1.0 - point[0], point[1])


def forehead(canvas, rng, kind):
    """Its lines go from one temple to the other, one over the other, and bend together: they are one muscle's. Up over the brows, down
    between them on some, and down at the temples; whole, or in two or three pieces that pass each other."""
    x = np.arange(-60.0, 60.0, STEP)
    dip, fall = kind["bend"]
    aside = x - rng.uniform(-3.0, 3.0)
    bent = dip * np.exp(-(aside / 13.0) ** 2) + fall * (np.abs(aside) / 46.0) ** 2.6 + rng.uniform(-0.03, 0.03) * aside
    for height, length, depth in kind["forehead"]:
        middle = rng.uniform(-4.0, 4.0)
        cuts = np.sort(rng.uniform(-0.3, 0.3, rng.choice(3, p=(0.4, 0.4, 0.2))))
        ends = np.concatenate([[-0.5], cuts, [0.5]])
        for k in range(len(ends) - 1):
            left, right = ends[k] - (0.05 if k else 0.0), ends[k + 1] + (0.05 if k < len(ends) - 2 else 0.0)
            if right - left < 0.16:
                continue
            own = 0.5 * np.sin(x * rng.uniform(0.07, 0.15) + rng.uniform(0.0, 6.28)) + 0.1 * np.sin(x * rng.uniform(0.25, 0.4) + rng.uniform(0.0, 6.28))
            passes = (k % 2) * rng.uniform(1.6, 2.6) * rng.choice((-1.0, 1.0))
            here = (x > left * length) & (x < right * length)
            points = np.stack([0.5 + (x + middle) / UNITS, 0.285 - (height - bent * (0.7 + 0.012 * height) + own + passes) / UNITS], -1)[here]
            canvas.line(points, depth * rng.uniform(0.75, 1.0), rng.uniform(0.42, 0.58), rng, ends=(0.25, 0.25), wavers=0.6, swell=0.45, hangs=0.6)
    for _ in range(len(kind["forehead"])):  # and a short faint one here and there, most of them over a brow
        at = rng.choice((-1.0, 1.0)) * rng.uniform(8.0, 34.0)
        half = rng.uniform(5.0, 10.0)
        here = np.abs(x - at) < half
        points = np.stack([0.5 + x[here] / UNITS, 0.285 - (rng.uniform(7.0, 36.0) - bent[here]) / UNITS], -1)
        canvas.line(points, rng.uniform(0.15, 0.3), rng.uniform(0.4, 0.5), rng, swell=0.2, hangs=0.6)


def frown(canvas, field, rng, kind):
    for from_middle, length, depth in kind["frown"]:
        u = 0.5 + from_middle * 0.001
        lean = np.sign(from_middle) * rng.uniform(0.05, 0.28)  # apart as they go up
        points = trace(field, (u - np.sin(lean) * 0.012, rng.uniform(0.342, 0.352)), -np.pi * 0.5 + lean, length, rng, wander=0.1, follow=0.3)
        canvas.line(points, depth, rng.uniform(0.47, 0.66), rng, ends=(0.4, 0.45), wavers=0.15)
    at = (0.5 - rng.uniform(0.014, 0.026), rng.uniform(0.344, 0.366))  # across the root of the nose, a third as dark
    points = trace(field, at, rng.uniform(-0.12, 0.12), rng.uniform(9.0, 14.0), rng, wander=0.08, follow=0.3)
    canvas.line(points, rng.uniform(0.2, 0.36), rng.uniform(0.5, 0.75), rng, ends=(0.4, 0.4), wavers=0.15)


def crows_feet(canvas, field, rng, kind):
    """From the eye's outer corner, spreading: half of them stop within 9 units of it, and next to none goes past 20."""
    for side, sign in both_sides():
        count = len(kind["feet"])
        for k, depth in enumerate(kind["feet"]):
            share = k / (count - 1.0)
            angle = 0.5 - 1.1 * share + rng.normal(0.0, 0.07)  # from down to up, away from the eye
            start = np.array(OUTER_EYE) + np.array([-np.cos(angle), np.sin(angle)]) * rng.uniform(2.6, 4.2) / UNITS
            heading = np.pi - angle if side == 0 else angle
            points = trace(field, place(start, side), heading, rng.uniform(9.5, 14.0) * (0.7 + 0.5 * depth), rng,
                           wander=0.06, follow=0.12, bend=sign * rng.uniform(-0.2, 0.05), slow=0.05)
            canvas.line(points, depth * rng.uniform(0.92, 1.0), rng.uniform(0.5, 0.75), rng, ends=(0.2, 0.6), wavers=0.15)


def under_eyes(canvas, field, rng, kind):
    for side, _ in both_sides():
        # The crease under the lower lid, all along it: on six eyes in ten the only line there, and the deepest on the others.
        crease = resampled(np.array(LID_CREASE) + (0.0, rng.uniform(-0.003, 0.003)))
        if side == 1:
            crease[:, 0] = 1.0 - crease[:, 0]
        path = crease[int(rng.uniform(0.0, 0.08) * len(crease)):int(rng.uniform(0.88, 1.0) * len(crease))]
        canvas.line(path, rng.uniform(0.7, 0.8), rng.uniform(0.44, 0.58), rng, ends=(0.25, 0.4), wavers=0.3, swell=0.25)
        # A shorter one beside it, half as dark, that parts from it as it goes out. (Until 2026-12-28 there were one to three on every face,
        # each 3 mm under the last, down to 21 mm under the lid, and darker than the crease: scratches. Of the tracers' lines, one in thirty
        # is lower than 16 mm.)
        for off, depth, first, last in kind["under"][side]:
            beside = crease[int(first * len(crease)):int(last * len(crease))].copy()
            beside[:, 1] += off * np.linspace(1.2, 0.8, len(beside)) / UNITS
            canvas.line(beside, depth, rng.uniform(0.4, 0.5), rng, ends=(0.4, 0.45), wavers=0.35, swell=0.2)
        # The hollow from the inner corner, down and out: soft, no line.
        heading = (np.pi - 0.75) if side == 0 else 0.75
        points = trace(field, place((INNER_EYE[0] - 0.004, INNER_EYE[1] + 0.03), side), heading, rng.uniform(26.0, 36.0), rng,
                       wander=0.04, follow=0.12, bend=0.33 if side == 0 else -0.33)
        canvas.line(points, rng.uniform(0.2, 0.3), rng.uniform(1.8, 2.4), rng, ends=(0.35, 0.5), wavers=0.1, swell=0.2)


def bags(canvas, rng, kind):
    """The lower edge of the pouch under each eye, an arc hung from the inner corner to below the outer one (the pouch itself is
    a shape of the head's: Eyes_EyeBags*)."""
    along_it = np.linspace(-0.62, 0.6, 60)
    for side, _ in both_sides():
        middle, half, drop = 0.381 + rng.uniform(-0.004, 0.004), rng.uniform(0.055, 0.063), rng.uniform(0.04, 0.05)
        edge = np.stack([middle + along_it * half, 0.3945 + drop * (0.5 + 0.5 * np.cos(np.pi * along_it))], -1)
        if side == 1:
            edge[:, 0] = 1.0 - edge[:, 0]
        canvas.line(edge, 0.3 * kind["bag"], rng.uniform(1.5, 2.1), rng, ends=(0.45, 0.45), wavers=0.15, swell=0.15)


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


def mouth_folds(canvas, rng, kind):
    far, corner = kind["mouth"]
    for side, _ in both_sides():
        # The fold itself, where photos have it, give or take 1 mm by the nose and 3 by the mouth: a soft shadow that fades on its way
        # down, and the crease at the bottom of it. (Followed along the field from the nose's wing, it ended 1 cm too far out: a scar.)
        path = np.array(MOUTH_FOLD)
        down = np.linspace(0.0, 1.0, len(path))
        path[:, 0] += rng.uniform(-1.0, 1.0) * (0.002 + 0.006 * down) + 0.002 * np.sin(down * rng.uniform(3.0, 5.0) + rng.uniform(0.0, 6.28))
        if side == 1:
            path[:, 0] = 1.0 - path[:, 0]
        points = resampled(path)
        points = points[:int(len(points) * far * rng.uniform(0.94, 1.0))]
        cheek = 1.0 if side == 0 else -1.0
        canvas.line(points, rng.uniform(0.6, 0.7), rng.uniform(1.0, 1.3), rng, ends=(0.12, 0.7), wavers=0.08, swell=0.2, slopes=0.75 * cheek)
        canvas.line(points[3:int(0.92 * len(points))], rng.uniform(0.75, 0.9), rng.uniform(0.6, 0.75), rng, ends=(0.1, 0.65), wavers=0.12,
                    swell=0.1)
        # From the mouth's corner down: the cheek's edge, that hangs a little over the chin's side. A soft shade, the darkest by the corner,
        # gone 1 cm lower. (As thin as a wrinkle and the darkest halfway, it was a comma beside the chin.)
        points = resampled(along(MOUTH_LINE, 0.002, side, rng))
        points = points[:int(rng.uniform(0.75, 1.0) * len(points))]
        canvas.line(points, corner * rng.uniform(0.6, 0.7), rng.uniform(1.6, 2.1), rng, ends=(0.15, 0.8), wavers=0.12, swell=0.2,
                    hangs=0.6 * cheek, slopes=0.6 * cheek, far=3.0)


def cheeks(canvas, rng, kind):
    """Long soft lines from under the cheekbone to the jaw, side by side with the fold of the mouth: a hollow of the cheek more than a crease
    (thin and dark, they were scars)."""
    for side, _ in both_sides():
        for k, depth in enumerate(kind["cheek"]):
            crest = np.array(CHEEK_FOLD) + (0.014 - 0.026 * k, -0.012 * k)
            points = resampled(along(crest, 0.005, side, rng))
            points = points[int(rng.uniform(0.0, 0.2) * len(points)):int(rng.uniform(0.75, 1.0) * len(points))]
            canvas.line(points, depth * rng.uniform(0.6, 0.75), rng.uniform(1.0, 1.5), rng, ends=(0.3, 0.35), wavers=0.4, swell=0.3,
                        hangs=0.5 if side == 0 else -0.5)


def lips_and_chin(canvas, field, rng, kind):
    for _ in range(rng.integers(5, 9)):  # up from the upper lip's edge, short and faint: the oldest show them
        aside = rng.uniform(-0.085, 0.085)
        start = (0.5 + aside, 0.598 + 3.0 * aside * aside)
        points = trace(field, start, -np.pi * 0.5 + aside * 3.0 + rng.normal(0.0, 0.08), rng.uniform(4.0, 8.5), rng, wander=0.06, follow=0.0)
        canvas.line(points, rng.uniform(0.15, 0.4), rng.uniform(0.4, 0.55), rng, ends=(0.15, 0.6), swell=0.1)
    # Under the lower lip, an arc whose ends rise towards the mouth's corners.
    x = np.arange(-1.0, 1.0, 0.02) * rng.uniform(19.0, 25.0)
    points = np.stack([0.5 + (x + rng.uniform(-1.5, 1.5)) / UNITS, 0.7215 + rng.uniform(-0.003, 0.003) - 0.011 * (x / 23.0) ** 2], -1)
    canvas.line(points, kind["chin"], rng.uniform(0.8, 1.1), rng, ends=(0.3, 0.3), wavers=0.15, swell=0.3, hangs=0.7, slopes=-0.5)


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
    """How much of each zone every texel is in (they sum to 1 at most): forehead, frown, crow's feet, under the eyes, the fold from the
    nose to the mouth's corner, cheeks, lips and chin, neck, the line from the mouth's corner to the jaw, the upper lids. (That line comes
    twenty years after the fold it goes on from: as deep as it, it was there at thirty.)"""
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
    corner = (fold + cheek * smoothstep(0.176, 0.162, a)) * smoothstep(0.606, 0.63, v)
    fold, cheek = fold * smoothstep(0.63, 0.606, v), cheek - np.minimum(cheek, corner)
    return np.stack([forehead_at, frown_at, feet, under, fold, cheek, centre, below * throat, corner, lid], -1).astype(np.float32)


def told_zones():
    """The zones as ComplexionModel.line_zones has them: 64 x 64 (left half) x 10 bytes."""
    return (np.clip(zones(64)[:, :32], 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8).copy(order="C")


def moved(size):
    """Which lines an expression deepens, as a picture (the head of this file)."""
    parts = zones(size)
    v = ((np.arange(size) + 0.5) / size)[:, None]
    # A smile folds the cheek down to the mouth's corner. What runs from there to the jaw, and the lines of the lips, come with age and
    # are there at rest: deepened by the smile of a face of twenty, they made it forty (of eleven of FFHQ's, none has a line there).
    beside = (parts[..., 4] + parts[..., 8]) * smoothstep(*SMILE_ENDS, v)
    told = np.stack([parts[..., 0], parts[..., 1], parts[..., 2] + parts[..., 3], beside], -1)
    return Image.fromarray((np.clip(told, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8), "RGBA")


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(sys.argv[2], OUT_REL)
    moved(256).save(os.path.join(out, "skin_detail_face_line_zones.webp"), "WEBP", lossless=True, exact=True, method=6)
    os.makedirs(os.path.join(sys.argv[2], "build", "character"), exist_ok=True)
    np.savez(os.path.join(sys.argv[2], "build", "character", "line_zones.npz"), line_zones=told_zones())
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
        forehead(canvas, rng, kind)
        frown(canvas, field, rng, kind)
        crows_feet(canvas, field, rng, kind)
        under_eyes(canvas, field, rng, kind)
        bags(canvas, rng, kind)
        mouth_folds(canvas, rng, kind)
        cheeks(canvas, rng, kind)
        lips_and_chin(canvas, field, rng, kind)
        neck(canvas, rng, places)
        upper_lids(canvas, rng, kind)
        height = (canvas.rise * (1.0 - np.minimum(canvas.groove * 2.0, 1.0)) - canvas.groove) * DEEPEST
        mm = UNITS / SIZE
        du = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5 / mm
        dv = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5 / mm
        slopes = np.stack([-du, dv], -1) / SLOPE_RANGE
        print("layout %d: steepest %.2f, 1 %% of the skin over %.2f" % (index, np.abs(slopes).max() * SLOPE_RANGE,
                                                                       np.percentile(np.abs(slopes).max(-1), 99.0) * SLOPE_RANGE))
        # A forehead's line is dark in its upper wall, and the skin under it catches the light: the dark is a texel over the groove.
        dark = canvas.groove + canvas.shade
        brows = int(0.285 * SIZE)
        dark[:brows] = np.roll(dark, -1, axis=0)[:brows]
        tile = np.concatenate([np.clip(slopes * 0.5 + 0.5, 0.0, 1.0), 1.0 - np.clip(dark, 0.0, 1.0)[..., None]], -1)
        tiles.append((tile * 255.0 + 0.5).astype(np.uint8))
    sheet = np.vstack([np.hstack(tiles[:2]), np.hstack(tiles[2:])])
    Image.fromarray(sheet, "RGB").save(os.path.join(out, "skin_detail_face_lines.webp"), "WEBP", lossless=True, method=6)
    print("written to", out)


if __name__ == "__main__":
    main()
