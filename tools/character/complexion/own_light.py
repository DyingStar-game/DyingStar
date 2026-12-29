"""What our heads' skin lacks, told in each photo's own light: how light it is by itself where its colour does not say so (the
cheekbones, the hollow under them, the nose's ridge: ComplexionModel's own_light, beside the lips' and the lids'), and how red and how
golden each part of a face is (its mean).

A colour's lightness was told by its redness, as blood darkens a skin: red cheeks came out dark, and a face flat. A photo tells it
better, once its light is off. Light adds up: whatever light a photo was taken in is a mix of our head's pictures under one lamp at a
time (../face_survey/light_stage.tscn), found on the skin itself. What the photo then has over our head, the same on people lit from
every side, is the skin's.

    python own_light.py lack <drawn series> <light stage> <lack.npz>
    python own_light.py set <lack.npz> <model.npz> <next model.npz> [--gain 1]
    python own_light.py relit <drawn series> <light stage> <folder>
    python own_light.py colour <drawn series> <folder> <photos_model.npz> <model.npz> <next model.npz> [--gain 1]
    python own_light.py cheeks <drawn series> <light stage> <the same, cheeks forward> [--forward 2]

<drawn series>: photo_likeness.tscn's folder (its seen_*.json: per person the photo's landmarks, sex, age and tone, and <name>_photo.png).
<light stage>: the same people's looks there (its --looks, from made_*.json), and lm.jsonl: dump_landmarks.tscn's on their first
pictures (<name>_00.png). <model.npz>: fit_complexion.py's, or match_photos.py's; then pack_complexion.tscn. Two rounds: draw the stage
again with the first, `set` at a gain of 0.8.

relit, colour: our heads as their own photos would show them, lit as those are, then read as FFHQ's photos are read (lay_photos.py), and
the maps' colours brought to what thousands of bare photos have at the same age, sex, tone and origin (<photos_model.npz>:
learn_photos.py's). Read the same way on both sides, what a photo's light does to a skin's colour is on both. How light each part is
stays what it was.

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
import subprocess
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
import lay_photos  # noqa: E402
import learn_photos  # noqa: E402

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
TRAITS, RIDGE = (0, 6, 3), np.diag([2.0, 12.0, 12.0, 6.0])  # (the last: whether they wear make-up)
DARKEST_TOLD = 0.76      # (ComplexionNative.DarkestTold)
LINK = (-1.24, 0.44)     # the lightness a change of r/g and of b/g brings in the game (ComplexionNative)
SHOWN = (0.85, 1.0)      # what a picture makes of a change of either in the skin (match_photos.py)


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
        # What colours are told over, as the maps' are: the skin of the cheeks and of the forehead.
        self.reference = np.any([self.filled(group) > 0 for group in face_layout.REFERENCE], 0) & self.skin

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
        """A picture's face, cell by cell (linear rgb)."""
        picture = cv2.imread(path)[..., ::-1].astype(np.float32) / 255
        p = np.asarray(points, float).reshape(len(points), -1)[:468, :2]
        p = p * picture.shape[1::-1] if p.max() <= 2 else p
        light = np.where(picture <= 0.04045, picture / 12.92, ((picture + 0.055) / 1.055) ** 2.4)
        size = np.linalg.norm(p[[33, 133]].mean(0) - p[[362, 263]].mean(0)) / EYES
        light = cv2.GaussianBlur(light, (0, 0), max(0.8 * size, 0.5))
        at = (p[self.of] * self.share[..., None]).sum(1).reshape(*ACROSS.shape, 2).astype(np.float32)
        return cv2.remap(light, at[..., 0], at[..., 1], cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT,
                         borderValue=(np.nan,) * 3).astype(float)


def pictures(job):
    """A person's photo over the skin, and our head of them under each lamp (linear rgb, NaN where unseen)."""
    cv2.setNumThreads(1)
    photo, points, stage, marks = job
    return PLAN.laid(photo, points), np.array([PLAN.laid("%s_%02d.png" % (stage, k), marks) for k in range(LAMPS)])


def seen(job):
    """How light each of them is."""
    return tuple(one @ LUMA for one in pictures(job))


def over(job):
    """What a person's photo has over our head of them in its own light: lightness, r/g and b/g (ln, NaN where unseen). A light has
    its colours, the sky's from above, the ground's from below: each channel's mix of lamps is found by itself."""
    photo, lit = pictures(job)
    red, green, blue = (beyond(photo[..., c], lit[..., c]) for c in range(3))
    colours = np.stack([red - green, blue - green])
    return np.concatenate([beyond(photo @ LUMA, lit @ LUMA)[None], colours - np.nanmedian(colours[:, PLAN.reference], 1)[:, None, None]])


def beyond(true, lit):
    """The same of how light the two are, or of one channel of theirs."""
    return in_its_light(true, lit)[0]


def in_its_light(true, lit):
    """(that, how much of each lamp is in the photo's light)."""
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
    return out - np.nanmedian(out), mix


def light_up(job):
    """Our head of a person as their photo's light has it, written as a picture beside the stage's."""
    *these, path = job
    photo, lit = pictures(these)
    mixes = [in_its_light(photo[..., c], lit[..., c])[1] for c in range(3)]
    whole = 0.0
    for k in range(LAMPS):
        one = cv2.imread("%s_%02d.png" % (these[2], k))[..., ::-1].astype(np.float32) / 255
        whole = whole + np.where(one <= 0.04045, one / 12.92, ((one + 0.055) / 1.055) ** 2.4) * [mix[k] for mix in mixes]
    whole = np.clip(whole, 0, 1)
    whole = np.where(whole <= 0.0031308, whole * 12.92, 1.055 * whole ** (1 / 2.4) - 0.055)
    cv2.imwrite(path, np.round(whole[..., ::-1] * 255).astype(np.uint8))


def relit(series, stage, folder):
    people = read_series(series)
    names = [n for n in people if n in marks_of(stage)]
    os.makedirs(folder, exist_ok=True)
    jobs = [(*job, os.path.join(folder, n + ".png")) for n, job in zip(names, jobs_of(series, people, names, stage))]
    with workers() as pool:
        pool.map(light_up, jobs, 1)
    print("%d heads in their photos' light" % len(jobs))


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
        left = np.array(pool.map(over, jobs_of(series, people, names, stage), 1)).astype(np.float32)
    worn = [min(people[n]["traits"]["eyes"], people[n]["traits"]["lips"]) > 0.5 for n in names]
    np.savez_compressed(path, names=names, left=left[:, 0], colours=np.moveaxis(left[:, 1:], 1, -1),
                        female=[bool(people[n]["female"]) for n in names], years=[float(people[n]["years"]) for n in names],
                        tone=[float(people[n]["set"]["skin_tone"]) for n in names], made_up=worn)
    print("%d people; left over the skin (ln, median of each one's spread): lightness %.3f, r/g %.3f, b/g %.3f" % (
        len(names), *np.median(np.nanstd(left, (2, 3)), 0)))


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


def told(z, left):
    """What all of them share of [left], by sex, by tone and by whether they wear make-up (cells x 4), both sides alike; NaN where too
    few show it."""
    left = np.concatenate([left, left[:, :, ::-1]]).astype(float)
    sex = np.tile(np.where(z["female"], 1.0, -1.0), 2)
    tone = np.tile((np.minimum(z["tone"], DARKEST_TOLD) - 0.2) / 0.56, 2)
    x = np.stack([np.ones(len(left)), sex, tone, np.tile(z["made_up"], 2)], 1)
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


def spread(c, known, trust):
    """What is told in each cell (cells x columns) carried smoothly to where it is not, as far as it is [trust]ed, on the maps' square."""
    def blurred(v, size):
        return gaussian_filter(np.where(known, v, 0.0), size) / np.maximum(gaussian_filter(known.astype(float), size), 1e-3)
    near = gaussian_filter(known.astype(float), 4.0) > 0.3
    maps = np.stack([np.where(near, blurred(v, 4.0), blurred(v, 9.0)) for v in np.moveaxis(c, -1, 0)], -1)
    return on_the_map(maps * trust[..., None])


def told_over_the_reference(maps, m):
    """[maps] with nothing left, on the whole, of what every colour is told over (the cheeks' and the forehead's skin)."""
    skin = m["places"][..., 2].astype(float)
    half = maps.shape[1]
    moved = np.pad((np.abs(maps).max(-1) > 0.004).astype(float), ((0, 0), (0, half)), mode="symmetric")
    moved = np.minimum(1, gaussian_filter(moved, 2)[:, :half])
    return maps - (maps * skin[..., None]).sum((0, 1)) / skin.sum() * moved[..., None]


def add(path, model, out, gain):
    z = np.load(path)
    nose = np.exp(-((np.abs(ACROSS) / 21) ** 6 + ((UP + 37) / 9.5) ** 6))  # (its wings' shade is the shape's)
    c = told(z, z["left"])[..., :len(TRAITS)]
    m = dict(np.load(model))
    maps = told_over_the_reference(spread(c, np.isfinite(c[..., 0]) & (nose < 0.5), trusted()), m)
    light = m["own_light"].astype(np.float32)
    for k, trait in enumerate(TRAITS):
        light[..., trait] += gain * maps[..., k]
    m["own_light"] = light.astype("<f2")
    np.savez_compressed(out, **m)
    print("own light moved by %.2f to %.2f for all, %.2f by sex, %.2f by tone" % (maps[..., 0].min(), maps[..., 0].max(),
                                                                                *np.abs(maps[..., 1:]).max((0, 1))))


def read_as_photos(folder, people):
    """The pictures of [folder] (relit's) laid on the texture square and read as FFHQ's photos were (learn_photos.Photos), and the traits
    of whom they show, in its order."""
    paths = sorted(glob.glob(os.path.join(folder, "*.png")))
    found, script = os.path.join(folder, "lm.npz"), os.path.join(os.path.dirname(os.path.abspath(__file__)), "../face_survey/landmarks.py")
    subprocess.run([sys.executable, script, os.path.join(face_layout.FFHQ, "face_landmarker.task"), found, *paths], check=True,
                   stderr=subprocess.DEVNULL)
    z = np.load(found, allow_pickle=True)
    known = []
    for path in map(str, z["paths"]):
        who = people[os.path.basename(path)[:-len(".png")]]
        groups = np.array(who["traits"]["groups"], float)
        known.append({"path": path, "female": bool(who["female"]), "age": float(who["years"]), "groups": groups, "smile": 0.0, "blur": 0,
                      "noise": 0, "eye_makeup": False, "lip_makeup": False, "tone": float(who["set"]["skin_tone"])})
    lay_photos.write(folder, list(zip(map(str, z["paths"]), z["points"], z["matrices"])), known, int(os.environ.get("CPUS", 10)))
    ours = learn_photos.Photos(folder)
    tone = np.load(os.path.join(folder, "people.npz"), allow_pickle=True)["tone"][ours.which]
    return ours, face_layout.traits(ours.sex, ours.age, tone, (ours.groups[:, 3] + ours.groups[:, 4]) / ours.groups.sum(1))


def colour(series, folder, photos, model, out, gain):
    """The maps' r/g and b/g brought to those of bare skins as thousands of photos have them ([photos]: learn_photos.py's), ours read in
    the light of a photo each, laid and freed of it the same way. How light each place is stays what it was."""
    ours, traits = read_as_photos(folder, read_series(series))
    maps = np.load(photos)["maps"]
    off = np.einsum("yxtc,nt->nyxc", maps, traits) - ours.y[..., 1:]
    off[ours.seen < 0.5] = np.nan
    m = dict(np.load(model))
    mean, light = m["mean"].astype(np.float32), m["own_light"].astype(np.float32)
    lip, half = m["places"][..., 0].astype(np.float32), mean.shape[1]
    trust = on_the_map(trusted()[..., None])
    x = np.tile(traits[:, TRAITS], (2, 1))
    for k, name in enumerate(("r/g", "b/g")):
        both = np.concatenate([off[..., k], off[:, :, ::-1, k]])[:, :, :half].reshape(len(x), -1)
        seen = np.isfinite(both)
        told = learn_photos.solve(x, np.nan_to_num(both)[..., None], seen.astype(np.float32), np.diag(RIDGE)[:len(TRAITS)])[..., 0]
        told = told.reshape(-1, half, len(TRAITS))
        known = (seen.sum(0) > 40).reshape(-1, half)
        whole = np.concatenate([np.where(known[..., None], told, 0), np.where(known[..., None], told, 0)[:, ::-1]], 1)
        told = face_layout.filled(whole, np.concatenate([known, known[:, ::-1]], 1), 1.5)[:, :half]
        maps_of = told_over_the_reference(told * trust, m) * gain / SHOWN[k]
        for i, trait in enumerate(TRAITS):
            mean[..., trait, k] += maps_of[..., i]
            light[..., trait] -= maps_of[..., i] * LINK[k] * (1 - lip)
        print("%s of %d heads moved by %.2f to %.2f for all, %.2f by sex, %.2f by tone" % (
            name, len(traits), maps_of[..., 0].min(), maps_of[..., 0].max(), *np.abs(maps_of[..., 1:]).max((0, 1))))
    m["mean"], m["own_light"] = mean.astype("<f2"), light.astype("<f2")
    np.savez_compressed(out, **m)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("lack", "set", "relit", "colour", "cheeks"))
    parser.add_argument("files", nargs="+")
    parser.add_argument("--gain", type=float, default=1.0)
    parser.add_argument("--forward", type=float, default=2.0)
    given = parser.parse_args()
    PLAN = Plan()
    if given.step == "lack":
        lack(*given.files)
    elif given.step == "set":
        add(*given.files, given.gain)
    elif given.step == "relit":
        relit(*given.files)
    elif given.step == "colour":
        colour(*given.files, given.gain)
    else:
        cheeks(*given.files, given.forward)
