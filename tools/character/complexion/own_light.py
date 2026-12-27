"""How light the skin is by itself where its colour does not say so: the cheekbones, the hollow under them, the nose's ridge
(ComplexionModel's own_light, beside the lips' and the lids').

A colour's lightness was told by its redness, as blood darkens a skin: red cheeks came out dark, and a face flat. A photo tells it
better, once its light is off. Light adds up: whatever light a photo was taken in is a mix of our head's pictures under one lamp at a
time (../face_survey/light_stage.tscn), found on the skin itself. What the photo then has over our head, the same on people lit from
every side, is the skin's.

    python own_light.py lack <drawn series> <light stage> <lack.npz>
    python own_light.py set <lack.npz> <model.npz> <next model.npz> [--gain 1]
    python own_light.py cheeks <drawn series> <light stage> <the same, cheeks forward> [--forward 2]

<drawn series>: photo_likeness.tscn's folder (its seen_*.json: per person the photo's landmarks, sex, age and tone, and <name>_photo.png).
<light stage>: the same people's looks there (its --looks, from made_*.json), and lm.jsonl: dump_landmarks.tscn's on their first
pictures (<name>_00.png). <model.npz>: fit_complexion.py's, or match_photos.py's; then pack_complexion.tscn. Two rounds: draw the stage
again with the first, `set` at a gain of 0.8.

cheeks: how much further forward than ours the cheeks of a sex stand, told by the shade alone. <the same, cheeks forward>: the light
stage of the same looks, their cheeks --forward mm further (light_stage.tscn --moved, ../real_heads/population.py --cheeks). Whatever
is common to all the photos of a sex is taken for their skin's; the travel that leaves the least of the rest is theirs
(../real_heads/population.py CHEEKS).

On 80 photos (2026-12-26): the apples of the cheeks 0.15 to 0.2 (ln) lighter than ours, the skin under the bone 0.08 darker, the chin
0.2 darker, a woman's nose 0.07 to 0.2 lighter along its ridge, a man's 0.07 darker. Alike on both sexes (r 0.80), on fair and dark
skins (0.77), on narrow and wide mouths (0.87: no smile's doing), and on the 13 people of Multiface, evenly lit (0.7).
"""
import argparse
import glob
import json
import os
import sys

# One thread a process: ten of them with sixteen each choke the machine.
for one in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS"):
    os.environ.setdefault(one, "1")
from multiprocessing import Pool  # noqa: E402

import cv2  # noqa: E402
import numpy as np  # noqa: E402
from scipy.ndimage import gaussian_filter  # noqa: E402
from scipy.optimize import nnls  # noqa: E402
from scipy.spatial import Delaunay, cKDTree  # noqa: E402

import face_layout  # noqa: E402

LUMA = np.array([0.2126, 0.7152, 0.0722])
LAMPS = 28               # light_stage.gd's pictures: the ambient light's, then the lamps'
LABELS = os.path.expanduser("~/datasets/face_realism/2026-12-25/traits/labels.npz")  # ../face_survey/look_crops.py's: how faces lie
# The face every one is laid on: mm, the eyes' middle at 0, EYES apart, each landmark at its mean place.
EYES = 62.0
X, Y = np.arange(-80, 80.1), np.arange(75, -95.1, -1.0)
ACROSS, UP = np.meshgrid(X, Y)
DARKEST = 0.003          # what is darker than this on a photo tells nothing
DARK = 1e-5              # what a lamp does not reach
OUTLINE = [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172, 58,
           132, 93, 234, 127, 162, 21, 54, 103, 67, 109]
LIDS = ([33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7],
        [263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249])
BROWS = ([70, 63, 105, 66, 107, 55, 65, 52, 53, 46], [300, 293, 334, 296, 336, 285, 295, 282, 283, 276])
LIPS = ([61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291, 375, 321, 405, 314, 17, 84, 181, 91, 146],)
NOSTRILS = (98, 327, 97, 326, 2)
# own_light's traits this tells (fit_complexion.py's order), and how surely each is believed: a ridge over the people that tell it.
TRAITS, RIDGE = (0, 6, 3), np.diag([2.0, 12.0, 12.0])
DARKEST_TOLD = 0.76      # (ComplexionNative.DarkestTold)


def smooth(low, high, v):
    t = np.clip((v - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


def level(p):
    """Landmarks (px, y down) as they lie from the middle of the eyes, in mm."""
    a, b = p[[33, 133]].mean(0), p[[362, 263]].mean(0)
    if a[0] > b[0]:
        a, b = b, a
    u = (b - a) / EYES
    q = p - (a + b) / 2
    return np.stack([q @ u, -(q @ np.array([-u[1], u[0]]))], 1) / (u @ u)


class Plan:
    """Where each cell of the face lies between its landmarks."""

    def __init__(self):
        z = np.load(LABELS)
        y, p = z["y"], z["points"]
        turned = np.abs((p[:, 1, 0] - p[:, [234, 454], 0].mean(1)) / (p[:, 454, 0] - p[:, 234, 0]))
        some = np.flatnonzero((y[:, 17] == 1) & (turned < 0.05) & (y[:, 1] > 16) & (y[:, 1] < 45) & (y[:, 3] == 0))[:3000]
        marks = np.median([level(p[i, :468, :2].astype(float)) for i in some], 0)
        self.marks = (marks + (marks * [-1, 1])[cKDTree(marks).query(marks * [-1, 1])[1]]) / 2
        between = Delaunay(self.marks)
        cells = np.stack([ACROSS, UP], -1).reshape(-1, 2)
        found = between.find_simplex(cells)
        to = between.transform[found]
        share = np.einsum("nij,nj->ni", to[:, :2], cells - to[:, 2])
        self.share = np.c_[share, 1 - share.sum(1)]
        self.share[found < 0] = np.nan
        self.of = between.simplices[found]
        self.skin = self._skin()

    def at(self, landmarks):
        return np.round(np.stack([self.marks[landmarks, 0] - X[0], Y[0] - self.marks[landmarks, 1]], 1)).astype(np.int32)

    def filled(self, group, grow=0):
        out = np.zeros(ACROSS.shape, np.uint8)
        cv2.fillPoly(out, [cv2.convexHull(self.at(group))], 1)
        return cv2.dilate(out, np.ones((grow, grow), np.uint8)) if grow else out

    def _skin(self):
        """The bare skin: inside the outline, off the eyes, the brows, the lips and the nostrils."""
        out = np.zeros(ACROSS.shape, np.uint8)
        cv2.fillPoly(out, [self.at(OUTLINE)], 1)
        out = cv2.erode(out, np.ones((9, 9), np.uint8))
        for groups, grow in ((LIDS, 7), (BROWS, 9), (LIPS, 5)):
            for group in groups:
                out[self.filled(group, grow) > 0] = 0
        for x, y in self.at(NOSTRILS):
            cv2.circle(out, (int(x), int(y)), 5, 0, -1)
        return out > 0

    def laid(self, path, points):
        """How light a picture's face is in each cell (linear)."""
        picture = cv2.imread(path)[..., ::-1].astype(np.float32) / 255
        p = np.asarray(points, float).reshape(len(points), -1)[:468, :2]
        p = p * picture.shape[1::-1] if p.max() <= 2 else p
        light = np.where(picture <= 0.04045, picture / 12.92, ((picture + 0.055) / 1.055) ** 2.4) @ LUMA
        size = np.linalg.norm(p[[33, 133]].mean(0) - p[[362, 263]].mean(0)) / EYES
        light = cv2.GaussianBlur(light, (0, 0), max(0.8 * size, 0.5))
        at = (p[self.of] * self.share[..., None]).sum(1).reshape(*ACROSS.shape, 2).astype(np.float32)
        return cv2.remap(light, at[..., 0], at[..., 1], cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT, borderValue=np.nan).astype(float)


def seen(job):
    """How light a person's photo is over the skin, and our head of them under each lamp (NaN where unseen)."""
    cv2.setNumThreads(1)
    photo, points, stage, marks = job
    return PLAN.laid(photo, points), np.array([PLAN.laid("%s_%02d.png" % (stage, k), marks) for k in range(LAMPS)])


def over(job):
    """What a person's photo has over our head of them in its own light (ln, NaN where unseen)."""
    return beyond(*seen(job))


def beyond(true, lit):
    """The same of what seen() gives."""
    told = PLAN.skin & np.isfinite(true) & np.isfinite(lit).all(0) & (true > DARKEST)
    rows = lit[:, told].T / true[told][:, None]  # (an error is a share of the light there)
    held = (0.02 * rows.mean()) ** 2 * len(rows) * np.eye(LAMPS)
    count = np.ones(len(rows))
    for _ in range(12):
        w = rows * count[:, None]
        root = np.linalg.cholesky(w.T @ w + held).T
        mix = nnls(root, np.linalg.solve(root.T, w.T @ count))[0]
        off = -np.log(np.maximum(rows @ mix, 1e-5))
        count = 1 / np.maximum(1, np.abs(off) / (2 * 1.4826 * np.median(np.abs(off))))  # a mole, a shadow, a hair
    out = np.full(true.shape, np.nan)
    out[told] = off
    return out - np.nanmedian(out)


def read_series(folder):
    out = {}
    for path in sorted(glob.glob(os.path.join(folder, "seen_*.json"))):
        with open(path) as f:
            out.update(json.load(f))
    return out


def marks_of(stage):
    with open(os.path.join(stage, "lm.jsonl")) as f:
        found = [one for one in map(json.loads, f) if one["found"]]
    return {os.path.basename(one["path"])[:-len("_00.png")]: np.array(one["points"]).reshape(-1, 3) for one in found}


def jobs_of(series, people, names, stage):
    marks = marks_of(stage)
    return [(os.path.join(series, n + "_photo.png"), np.array(people[n]["photo"]["points"]).reshape(478, -1),
             os.path.join(stage, n), marks[n]) for n in names]


def workers():
    return Pool(int(os.environ.get("CPUS", 10)))


def lack(series, stage, path):
    people = read_series(series)
    names = [n for n in people if n in marks_of(stage)]
    with workers() as pool:
        left = np.array(pool.map(over, jobs_of(series, people, names, stage), 1))
    np.savez_compressed(path, names=names, left=left.astype(np.float32), female=[bool(people[n]["female"]) for n in names],
                        years=[float(people[n]["years"]) for n in names], tone=[float(people[n]["set"]["skin_tone"]) for n in names])
    print("%d people; left over the skin %.3f (ln, median of each one's spread)" % (len(names), np.median(np.nanstd(left, (1, 2)))))


def with_cheeks(job):
    """beyond(), our head's cheeks brought [share] of the way to the second's, the skin of [own] (ln) on it."""
    true, *both, share, own = job
    lit, forward = (np.log(np.maximum(one, DARK)) for one in both)  # (or what no light reaches would count at some shares alone)
    return beyond(true, np.exp((1 - share) * lit + share * forward + own))


def cheeks(series, stage, forward, by):
    """How far forward cheeks stand on photos over ours: by sex, prints what each travel leaves of the shade over them, and the best."""
    people = read_series(series)
    names = [n for n in people if n in marks_of(stage) and n in marks_of(forward)]
    over_them = PLAN.skin & (np.abs(ACROSS) > 12) & (np.abs(ACROSS) < 58) & (UP < -6) & (UP > -66)
    travels = np.array([0.0, 0.5, 1.0, 1.5]) * by
    with workers() as pool:
        first, second = (pool.map(seen, jobs_of(series, people, names, folder), 1) for folder in (stage, forward))
        for sex in (True, False):
            some = [i for i, n in enumerate(names) if bool(people[n]["female"]) == sex]
            left = []
            for travel in travels:
                own = np.zeros(ACROSS.shape)
                for _ in range(4):  # (what all have over ours is the skin's, whose light each photo's is then found on)
                    jobs = [(*first[i], second[i][1], travel / by, own) for i in some]
                    off = np.array(pool.map(with_cheeks, jobs, 1))
                    own = own + np.nan_to_num(np.nanmedian(off, 0))
                off = off[:, over_them] - np.nanmedian(off[:, over_them], 1, keepdims=True)
                left.append(np.nanmean(np.minimum(np.abs(off), 0.4) ** 2, 1))
            left = np.array(left)

            def best(of):
                fit = np.polyfit(travels, left[:, of].mean(1), 2)
                return -fit[1] / (2 * fit[0])
            random = np.random.default_rng(0)
            low, high = np.percentile([best(random.integers(0, len(some), len(some))) for _ in range(400)], (10, 90))
            print("%-5s %2d photos: left over the cheeks %s; the least %+.1f mm further (%.1f to %.1f)" % (
                "women" if sex else "men", len(some), ", ".join("%.4f at %g mm" % (np.sqrt(e), t) for e, t in zip(left.mean(1), travels)),
                best(np.arange(len(some))), low, high))


def told(z):
    """What all of them share, by sex and by tone (cells x TRAITS), both sides alike; NaN where too few show it."""
    left = np.concatenate([z["left"], z["left"][:, :, ::-1]]).astype(float)
    sex = np.tile(np.where(z["female"], 1.0, -1.0), 2)
    tone = np.tile((np.minimum(z["tone"], DARKEST_TOLD) - 0.2) / 0.56, 2)
    x = np.stack([np.ones(len(left)), sex, tone], 1)
    beard = (UP < -40) & (np.abs(ACROSS) < 46)  # a shaven one darkens a man's skin: there, women tell for both
    counts = np.where(beard[None], (sex > 0)[:, None, None], True) * np.isfinite(left)
    values, w = np.nan_to_num(left), counts.astype(float)
    for _ in range(8):
        a = np.einsum("nij,na,nb->ijab", w, x, x) + RIDGE
        c = np.linalg.solve(a, np.einsum("nij,na,nij->ija", w, x, values)[..., None])[..., 0]
        off = np.abs(values - np.einsum("na,ija->nij", x, c))
        usual = 1.4826 * np.nanmedian(np.where(np.isfinite(left), off, np.nan), 0) + 1e-3
        w = counts * np.minimum(1, 1.3 * usual / np.maximum(off, 1e-6))
    c[beard, 1] = 0
    c[np.isfinite(left).sum(0) <= 40] = np.nan
    return c


def trusted():
    """Where that is the skin's: off the lids, the lips, the brows and what surrounds them, the outline and the hair, a mouth's folds."""
    inside = np.zeros(ACROSS.shape, np.uint8)
    cv2.fillPoly(inside, [PLAN.at(OUTLINE)], 1)
    out = smooth(5, 20, cv2.distanceTransform(inside, cv2.DIST_L2, 5))
    far = np.abs(ACROSS)
    out *= (1 - smooth(40, 54, far) * smooth(-22, -6, UP)) * (1 - smooth(22, 44, UP)) * (1 - smooth(16, 34, far) * smooth(6, 20, UP))
    own = np.max([PLAN.filled(g) for g in (*LIDS, *BROWS, *LIPS)], 0)
    away = cv2.distanceTransform(1 - own, cv2.DIST_L2, 5)
    return out * smooth(1, 9, away) * smooth(5, 15, -UP) * (1 - 0.5 * smooth(60, 70, -UP))


def on_the_map(values):
    """Cells x traits -> the maps' own square (their left half: both sides are alike)."""
    side = face_layout.CELLS
    places = face_layout.Layout(side).places[:468]
    marks = np.flatnonzero(~np.isnan(places[:, 0]))
    between = Delaunay(places[marks])
    cells = (np.stack(np.meshgrid(np.arange(side), np.arange(side)), -1).reshape(-1, 2) + 0.5) / side
    found = between.find_simplex(cells)
    to = between.transform[found]
    share = np.einsum("nij,nj->ni", to[:, :2], cells - to[:, 2])
    at = (PLAN.marks[marks][between.simplices[found]] * np.c_[share, 1 - share.sum(1)][..., None]).sum(1)
    at[found < 0] = 500
    at = at.reshape(side, side, 2)
    x, y = (at[..., 0] - X[0]).astype(np.float32), (Y[0] - at[..., 1]).astype(np.float32)
    out = np.stack([gaussian_filter(cv2.remap(v.astype(np.float32), x, y, cv2.INTER_LINEAR, borderValue=0), 0.8)
                    for v in np.moveaxis(values, -1, 0)], -1)
    return (out + out[:, ::-1])[:, :side // 2] / 2


def add(path, model, out, gain):
    c = told(np.load(path))
    nose = np.exp(-((np.abs(ACROSS) / 21) ** 6 + ((UP + 37) / 9.5) ** 6))  # (its wings' shade is the shape's)
    known = np.isfinite(c[..., 0]) & (nose < 0.5)

    def blurred(v, size):
        return gaussian_filter(np.where(known, v, 0.0), size) / np.maximum(gaussian_filter(known.astype(float), size), 1e-3)
    near = gaussian_filter(known.astype(float), 4.0) > 0.3
    maps = np.stack([np.where(near, blurred(v, 4.0), blurred(v, 9.0)) for v in np.moveaxis(c, -1, 0)], -1)
    maps = on_the_map(maps * trusted()[..., None])
    m = dict(np.load(model))
    skin = m["places"][..., 2].astype(float)  # what every colour is told over: the cheeks' and the forehead's
    half = maps.shape[1]
    moved = np.pad((np.abs(maps).max(-1) > 0.004).astype(float), ((0, 0), (0, half)), mode="symmetric")
    moved = np.minimum(1, gaussian_filter(moved, 2)[:, :half])
    maps -= (maps * skin[..., None]).sum((0, 1)) / skin.sum() * moved[..., None]
    light = m["own_light"].astype(np.float32)
    for k, trait in enumerate(TRAITS):
        light[..., trait] += gain * maps[..., k]
    m["own_light"] = light.astype("<f2")
    np.savez_compressed(out, **m)
    print("own light moved by %.2f to %.2f for all, %.2f by sex, %.2f by tone" % (maps[..., 0].min(), maps[..., 0].max(),
                                                                                *np.abs(maps[..., 1:]).max((0, 1))))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("lack", "set", "cheeks"))
    parser.add_argument("files", nargs=3)
    parser.add_argument("--gain", type=float, default=1.0)
    parser.add_argument("--forward", type=float, default=2.0)
    given = parser.parse_args()
    PLAN = Plan()
    if given.step == "lack":
        lack(*given.files)
    elif given.step == "set":
        add(*given.files, given.gain)
    else:
        cheeks(*given.files, given.forward)
