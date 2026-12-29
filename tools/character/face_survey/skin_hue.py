#!/usr/bin/env python3
"""What of a photo's skin colour is the lamp's, and what is the person's: PhotoAppearance.SKIN_LAW and SKIN_KEPT; and how far our skins are
from people's: CharacterAppearance.SKIN_RED and SKIN_OF_KIN.

    python skin_hue.py <labels.npz> <FFHQ dir> [--count 3000] [--jobs 4] [--out law.npz]
    python skin_hue.py --studio <pairs.tsv>

A lamp colours a face as much as its blood does: on everyday photos the skin's red (ln red over green) and gold (ln green over blue) vary
three times as much as on 256 people photographed under one set of lamps (Ava-256, linear pictures: 0.06 and 0.086 once their lightness is
told). The white of the eyes is lit by the same lamp, and tells most of it. Learnt here, on FFHQ's adults: the red and the gold a skin is
expected to have on a photo, from how light it is there, from the white of the eyes beside it, and from who shows it (their origins, sex and
age: the white itself reddens and yellows with age). What a photo's skin has over that is the person's, or the photo's still: of so much, the
share that is theirs is (what skins vary by / what is left unexplained) squared.

The patches and the bands are PhotoAppearance.measure()'s. FFHQ is CC BY-NC-SA 4.0: a dozen numbers alone leave this machine.

--studio: "<our picture>\t<their studio photo>\t<origin>" a line, the same people, ours with skin_rose and skin_warmth at 0.5: how much redder and
more golden (ln) ours are, by origin, on the forehead and on the cheeks. Ava-256's photos are linear, in the colours of the camera's sensor (read
as sRGB they turned every skin yellow and pale): developed() makes ordinary pictures of them. Which yellow is right is not known to 0.05, the
sensor's own matrix not being told: what differs from one person to the next is.
"""
import argparse
import os
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

EYES = (([33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7], 468, [469, 470, 471, 472]),
        ([263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249], 473, [474, 475, 476, 477]))
CHEEKS, FOREHEAD, PATCH = (205, 425), 151, 0.22
LIGHT = np.array([0.2126, 0.7152, 0.0722])
# Real skins' spread once their lightness is told: red, gold.
SPREAD = (0.06, 0.086)
# A sensor's own colours to linear sRGB: its white balance, then its matrix.
WHITE = np.array([1.14, 1.0, 1.46])
MATRIX = np.array([[1.60, -0.45, -0.15], [-0.25, 1.55, -0.30], [0.02, -0.45, 1.43]])
CODES = np.arange(256) / 255.0
LINEAR = np.where(CODES <= 0.04045, CODES / 12.92, ((CODES + 0.055) / 1.055) ** 2.4)
NAMES = ("one", "light", "light squared", "white's red", "white's gold", "white's light over the skin's", "age", "age squared", "man")


def band(colours, low, high):
    """The mean of those between two quantiles of their light."""
    order = colours[np.argsort(colours @ LIGHT, kind="stable")]
    first = int(low * len(order))
    return order[first:max(int(high * len(order)), first + 1)].mean(0)


def hue(colour):
    c = np.maximum(colour, 1e-4)
    return np.array([np.log(c[0] / c[1]), np.log(c[1] / c[2]), np.log(c[1])])


def measured(job):
    """[red, gold, light of the skin; of the white of the eyes], or None."""
    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    seen = LINEAR[picture[:, :, ::-1]]
    high, wide = seen.shape[:2]
    p = points[:, :2] * (wide, high)
    y, x = np.mgrid[0:high, 0:wide] + 0.5
    radius = PATCH * np.linalg.norm(p[468] - p[473])
    skins = []
    for marks in (CHEEKS, (FOREHEAD,)):
        inside = np.zeros((high, wide), dtype=bool)
        for k in marks:
            inside |= (x - p[k, 0]) ** 2 + (y - p[k, 1]) ** 2 < radius * radius
        skins.append(hue(band(seen[inside], 0.25, 0.75)))
    white = []
    for ring, centre, rim in EYES:
        opened = np.zeros((high, wide), dtype=np.uint8)
        cv2.fillPoly(opened, [np.round(p[ring]).astype(np.int32)], 1)
        iris = np.linalg.norm(p[rim] - p[centre], axis=1).mean()
        white.append(seen[(opened > 0) & ((x - p[centre, 0]) ** 2 + (y - p[centre, 1]) ** 2 > (1.15 * iris) ** 2)])
    white = np.concatenate(white)
    if len(white) < 40:
        return None
    skin = (skins[0] + skins[1]) / 2
    skin[2] = skins[0][2]
    return np.concatenate([skin, hue(band(white, 0.8, 0.98))])


def terms(seen, years, man, groups):
    """What the skin's red and gold are told by, a column each (NAMES, then the origins')."""
    light, old = seen[:, 2], (years - 40.0) / 20.0
    return np.c_[np.ones(len(seen)), light, light ** 2, seen[:, 3], seen[:, 4], seen[:, 5] - light, old, old ** 2, man, groups[:, 1:]]


def spread(values):
    return 1.4826 * np.median(np.abs(values - np.median(values)))


def fitted(told, wanted):
    """Least squares that a photo far off moves little."""
    weight = np.ones(len(wanted))
    for _ in range(8):
        law = np.linalg.solve((told * weight[:, None]).T @ told + 0.1 * np.eye(told.shape[1]), (told * weight[:, None]).T @ wanted)
        off = wanted - told @ law
        weight = 1.0 / np.maximum(1.0, np.abs(off) / (1.5 * spread(off)))
    return law, off


def developed(path, front=None):
    """One of Ava-256's photos (linear, its sensor's colours) as an ordinary picture, its face as light as a portrait's; BGR. [front]: the
    same person's photo from the front, for one from a side, in whose middle there may be hair or nothing: the dome lights them alike (0.99
    and 1.02 of the front's light, in the middle of 256 people)."""
    def light(photo):
        return np.maximum((cv2.imread(photo)[:, :, ::-1] / 255.0 * WHITE) @ MATRIX.T, 1e-5)

    colours, facing = light(path), light(front or path)
    high, wide = facing.shape[:2]
    middle = facing[int(0.3 * high):int(0.7 * high), int(0.35 * wide):int(0.65 * wide), 1]
    lit = np.clip(colours * 0.36 / np.percentile(middle, 70), 0.0, 1.0)
    coded = np.where(lit <= 0.0031308, lit * 12.92, 1.055 * np.maximum(lit, 1e-9) ** (1 / 2.4) - 0.055)
    return (coded[:, :, ::-1] * 255.0 + 0.5).astype(np.uint8)


def studio(pairs):
    """Prints how much redder and more golden our skins are than the same people's, by origin."""
    import mediapipe as mp

    import skin_patches

    marks, off, origins = skin_patches.landmarker(), [], []
    for line in open(pairs, encoding="utf-8"):
        ours, theirs, origin = line.rstrip("\n").split("\t")
        told = []
        for picture in (cv2.imread(ours), developed(theirs)):
            found = marks.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(picture, cv2.COLOR_BGR2RGB))).face_landmarks
            points = np.array([(q.x * picture.shape[1], q.y * picture.shape[0]) for q in found[0]])
            colours = LINEAR[picture[:, :, ::-1]]
            told.append([hue(band(colours[mask > 0], 0.3, 0.9))[:2] for mask in skin_patches.regions(points, picture.shape[:2])])
        off.append(np.array(told[0]) - np.array(told[1]))
        origins.append(origin)
    off = np.array(off)
    for origin in dict.fromkeys(origins):
        some = off[[one == origin for one in origins]]
        print("%-16s (%d) forehead red %+.3f gold %+.3f | cheeks red %+.3f gold %+.3f" % (
            origin, len(some), *np.median(some[:, 0], 0), *np.median(some[:, 1:].mean(1), 0)))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("labels", nargs="?")
    parser.add_argument("photos", nargs="?")
    parser.add_argument("--studio")
    parser.add_argument("--count", type=int, default=3000)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--out")
    args = parser.parse_args()
    if args.studio:
        studio(args.studio)
        return
    labels = np.load(args.labels, allow_pickle=True)
    told, points, ids, groups = labels["y"], labels["points"], labels["ids"], labels["groups"]
    turned = np.abs((points[:, 1, 0] - points[:, 234, 0]) / np.maximum(points[:, 454, 0] - points[:, 234, 0], 1e-3) - 0.5)
    usable = np.where((told[:, 1] >= 17) & (told[:, 16] < 0.3) & (told[:, 17] < 1.5) & (turned < 0.15))[0]
    # As many of each age and origin as there are, up to a point: most of FFHQ's are white and in their twenties.
    kind = groups[usable].argmax(1) * 10 + np.digitize(told[usable, 1], (30, 45, 60))
    share = 1.0 / np.sqrt(np.bincount(kind)[kind])
    chosen = np.random.default_rng(7).choice(usable, min(args.count, len(usable)), replace=False, p=share / share.sum())
    jobs = [(os.path.join(args.photos, "%05d" % (int(ids[i]) // 1000 * 1000), "%s.png" % ids[i]), points[i]) for i in chosen]
    with ProcessPoolExecutor(args.jobs) as pool:
        got = list(pool.map(measured, jobs, chunksize=16))
    kept = [k for k, one in enumerate(got) if one is not None and np.isfinite(one).all()]
    seen, chosen = np.array([got[k] for k in kept]), chosen[kept]
    years, man = told[chosen, 1].astype(float), (told[chosen, 0] > 0.5).astype(float)
    x = terms(seen, years, man, groups[chosen] / groups[chosen].sum(1, keepdims=True))
    print(len(seen), "photos; the skin's red and gold vary by %.3f and %.3f" % (spread(seen[:, 0]), spread(seen[:, 1])))
    out = {}
    for k, name in enumerate(("red", "gold")):
        plain, left = fitted(np.delete(x, (3, 4, 5), 1), seen[:, k])
        law, off = fitted(x, seen[:, k])
        out[name] = law
        print("%s: %.3f left by who it is alone, %.3f with the white of the eyes; theirs: %.2f of it" % (
            name, spread(left), spread(off), min(1.0, (SPREAD[k] / spread(off)) ** 2)))
        print("   " + ", ".join("%s %.3f" % pair for pair in zip(NAMES + tuple(str(n) for n in labels["group_names"][1:]), law)))
        print("   by age (under 30, 45, 60, over): " + " ".join("%+.3f" % np.median(off[(years >= a) & (years < b)])
                                                                 for a, b in ((0, 30), (30, 45), (45, 60), (60, 99))))
    if args.out:
        np.savez(args.out, seen=seen, years=years, man=man, chosen=chosen, **out)


if __name__ == "__main__":
    main()
