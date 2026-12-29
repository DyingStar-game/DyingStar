#!/usr/bin/env python3
"""Which eye colours people have, and what tells them on a photo: PhotoAppearance.EYE_FAMILY_LAW and the shares of RandomLook.

    python eye_family.py read <labels.npz> <out.npz> [--labels iris_labels.json | --count 260]
    python eye_family.py fit <read.npz> iris_labels.json
    python eye_family.py people <read.npz>

read    the irises, the white beside them and the cheeks (linear RGB) as the game reads them (PhotoAppearance.measure), of the photos
        labelled, each at its full size and shrunk to irises of 8 .. 3 pixels of radius saved as JPEG; or, --count, of that many adults
        of each of our six groups of origins at their full size. <labels.npz>: ids, landmarks, traits and groups (traits_label.py).
fit     the linear discriminants of brown, hazel or green, and blue or grey eyes, all the sizes together, and how many they tell right on
        photos left out of the fit. iris_labels.json: {photo's id: "n" brown, "h" hazel or green, "b" blue or grey, "x" unreadable},
        told by eye on irises enlarged; the photos and those labels stay on the machine.
people  with the law and the colours written in photo_appearance.gd: which of ours each group's irises are nearest.

Only the constants go into the game. Needs opencv and numpy: run with the MediaPipe venv.
"""
import argparse
import json
import os
import re
import sys
from multiprocessing import Pool

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "../../../scenes/_universe/characters/human/photo/photo_appearance.gd")
PHOTOS = os.path.expanduser("~/datasets/ffhq/images1024x1024")
EYES = (  # (contour, iris centre, iris rim)
    ([33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7], 468, (469, 470, 471, 472)),
    ([263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249], 473, (474, 475, 476, 477)),
)
CHEEKS = (205, 425)
SIZES = ((0.0, 0), (8.0, 85), (5.5, 85), (4.0, 85), (3.0, 85), (4.0, 60))  # the iris' radius (px; 0: as it is) and the JPEG's quality
LUMA = np.array([0.2126, 0.7152, 0.0722])
OURS = (2, 0, 3, 1, 1, 5, 4)  # FairFace's seven groups in FacePopulation.GROUPS' order
GROUPS = ("African", "East Asian", "European", "Latino", "Middle Eastern", "South Asian")
THEIRS = (1, 3, 0, 2, 6, 5)  # and the place of each in PhotoAppearance.EYE_FAMILY_ODDS
KEPT = 0.03  # share of the photos the white's hue over the cheeks' is held to, on either side
SHRINK = 0.05  # of the spread towards the same in every direction: 267 photos for 8 measures
# Each photo is learnt under so many other lamps as well, this much redder and bluer over the green (deviations of the logarithm): a law of the
# photos alone counts on their own light, and gave one iris in ten another colour under a lamp (0.62 told right, 0.71 since).
LAMPS, LAMP = 6, (0.08, 0.15)


def linear(srgb):
    s = srgb.astype(np.float64) / 255.0
    return np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)


def band(colours, low, high):
    """PhotoAppearance._band_mean: the mean of the colours between two quantiles of light."""
    if not len(colours):
        return np.zeros(3)
    by_light = colours[np.argsort(colours @ LUMA, kind="stable")]
    first = int(low * len(by_light))
    return by_light[first:min(max(int(high * len(by_light)), first + 1), len(by_light))].mean(0)


def read(rgb, points):
    """[iris, white, cheeks] of a picture, `points` its landmarks (px): PhotoAppearance.measure's, or None at the picture's edge."""
    iris, white, skin = [], [], []
    for contour, centre, rim in EYES:
        poly, c = points[contour].copy(), points[centre].copy()
        radius = np.mean([np.hypot(*(points[k] - c)) for k in rim])
        zoom = min(max(int(np.ceil(6.0 / max(radius, 0.1))), 1), 4)
        low, high = np.floor(poly.min(0)).astype(int) - 2, np.ceil(poly.max(0)).astype(int) + 2
        low = np.maximum(low, 0)
        part = rgb[low[1]:high[1], low[0]:high[0]]
        if part.size == 0:
            return None
        if zoom > 1:
            part = cv2.resize(part, None, fx=zoom, fy=zoom, interpolation=cv2.INTER_LANCZOS4)
        poly, c, radius = (poly - low) * zoom, (c - low) * zoom, radius * zoom
        inside = np.zeros(part.shape[:2], np.uint8)
        cv2.fillPoly(inside, [np.round((poly - 0.5) * 16).astype(np.int32)], 1, shift=4)
        yy, xx = np.mgrid[:part.shape[0], :part.shape[1]]
        out = np.hypot(xx + 0.5 - c[0], yy + 0.5 - c[1]) / max(radius, 1.0)
        light, inside = linear(part), inside > 0
        iris.append(light[inside & (out > 0.45) & (out < 0.85)])
        white.append(light[inside & (out > 1.15)])
    half = np.hypot(*(points[468] - points[473])) * 0.12
    for k in CHEEKS:
        x, y = points[k]
        patch = rgb[max(int(y - half), 0):int(y + half) + 1, max(int(x - half), 0):int(x + half) + 1]
        if patch.size:
            skin.append(linear(patch).reshape(-1, 3).mean(0))
    return np.r_[band(np.concatenate(iris), 0.1, 0.7), band(np.concatenate(white), 0.8, 0.98), np.median(skin, 0) if skin else np.zeros(3)]


def read_photo(job):
    name, points, sizes = job
    cv2.setNumThreads(1)
    image = cv2.imread(os.path.join(PHOTOS, "%05d" % (int(name) // 1000 * 1000), name + ".png"))
    if image is None:
        return None
    points = points[:, :2] * [image.shape[1], image.shape[0]]
    full = np.mean([np.hypot(*(points[k] - points[468])) for k in EYES[0][2]])
    rows = []
    for radius, quality in sizes:
        small, at = image, points
        if radius:
            small = cv2.resize(image, None, fx=radius / full, fy=radius / full, interpolation=cv2.INTER_AREA)
            small = cv2.imdecode(cv2.imencode(".jpg", small, [cv2.IMWRITE_JPEG_QUALITY, quality])[1], 1)
            at = points * [small.shape[1] / image.shape[1], small.shape[0] / image.shape[0]]
        rows.append(read(small[:, :, ::-1], at))
    return None if any(r is None for r in rows) else np.array(rows)


def hue(c):
    c = np.maximum(c, 1e-4)
    return np.stack([np.log(c[..., 0] / c[..., 1]), np.log(c[..., 2] / c[..., 1])], -1)


def features(rows, limits=None):
    """What EYE_FAMILY_LAW weighs, the leading 1 left out."""
    rows = np.maximum(rows.astype(np.float64), 1e-4)
    iris, white, skin = rows[..., :3], rows[..., 3:6], rows[..., 6:9]
    of_white, of_skin = hue(white), hue(skin)
    if limits is not None:
        of_white = of_skin + np.clip(of_white - of_skin, *limits)
    light = np.log(iris @ LUMA)
    lights = np.stack([light - np.log(skin @ LUMA), light - np.log(white @ LUMA)], -1)
    return np.concatenate([lights, hue(iris), of_white, of_skin], -1)


def law_of(x, y):
    """(weights, offsets) of the three families' linear discriminants, brown's taken off."""
    scale = x.std(0)
    means = np.array([x[y == k].mean(0) for k in range(3)])
    spread = sum(np.cov((x[y == k] / scale).T) * ((y == k).sum() - 1) for k in range(3)) / (len(y) - 3)
    spread = (1.0 - SHRINK) * spread + SHRINK * np.eye(x.shape[1]) * np.trace(spread) / x.shape[1]
    inverse = np.linalg.inv(spread) / np.outer(scale, scale)
    weights, offsets = means @ inverse, -0.5 * np.einsum("ki,ij,kj->k", means, inverse, means)
    return weights - weights[0], offsets - offsets[0]


def under_lamps(rows, y, limits):
    """The measures of the photos and of the same under other lamps, and the families, one row each."""
    luck, sizes = np.random.default_rng(2), rows.shape[1]
    shone = [rows] + [rows * np.tile(np.exp(luck.normal(size=rows.shape[:-1] + (3,)) * (LAMP[0], 0.0, LAMP[1])), 3) for _ in range(LAMPS)]
    return np.concatenate([features(some, limits).reshape(-1, 8) for some in shone]), np.tile(np.repeat(y, sizes), len(shone))


def fit(path, labels):
    data, told = np.load(path), json.load(open(labels))
    keep = [i for i, name in enumerate(data["id"]) if told.get(name, "x") != "x"]
    rows, y = data["rows"][keep], np.array(["nhb".index(told[data["id"][i]]) for i in keep])
    over = hue(rows[..., 3:6]) - hue(rows[..., 6:9])
    limits = np.quantile(over.reshape(-1, 2), [KEPT, 1.0 - KEPT], axis=0)
    x, sizes = features(rows, limits), rows.shape[1]
    share, folds = np.bincount(y, minlength=3) / len(y), np.random.default_rng(1).integers(0, 8, len(y))
    right = np.zeros((sizes, len(y)), bool)
    for f in range(8):
        weights, offsets = law_of(*under_lamps(rows[folds != f], y[folds != f], limits))
        right[:, folds == f] = ((x[folds == f] @ weights.T + offsets + np.log(share)).argmax(-1) == y[folds == f][:, None]).T
    for (radius, quality), row in zip(data["sizes"], right):
        print("iris of %s: %.2f told right (%s)" % ("%.1f px, JPEG %d" % (radius, quality) if radius else "its full size", row.mean(),
              ", ".join("%s %.2f" % (n, row[y == k].mean()) for k, n in enumerate(("brown", "hazel or green", "blue or grey")))))
    weights, offsets = law_of(*under_lamps(rows, y, limits))
    print("EYE_FAMILY_LAW", [[round(float(v), 3) for v in np.r_[o, w]] for o, w in zip(offsets, weights)])
    print("EYE_WHITE_LEAST, EYE_WHITE_MOST", np.round(limits, 2).tolist())
    usual = x.reshape(-1, 8).mean(0)
    skin, white = (np.exp([h[0], 0.0, h[1]]) for h in (usual[6:8], usual[4:6]))
    print("EYE_SKIN_USUAL", np.round(skin / white * (white @ LUMA) / (skin @ LUMA) * np.exp(usual[1] - usual[0]), 3).tolist())
    light, of = x.reshape(-1, 8)[:, 1], np.repeat(y, sizes)
    print("EYE_LIGHTNESS", [round(float(light[of == k].mean()), 3) for k in range(3)],
          "EYE_LIGHTNESS_SPREAD %.3f" % (1.0 / np.mean([light[of == k].var() for k in range(3)])))


def constant(name):
    """The numbers of a constant of photo_appearance.gd."""
    source = open(SCRIPT).read()
    body = source[source.index("const %s" % name):]
    body = body[body.index("=") + 1:]
    return np.array([float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", re.sub(r"Vector\d", "", body[:re.search(r"\n(?=const |## |\n)", body).start()]))])


def people(path):
    data = np.load(path)
    catalogue = json.load(open(os.path.join(HERE, "../../../assets/_universe/characters/human/human_catalogue.json")))["eye_colours"]
    drawn, error = constant("EYES_DRAWN").reshape(-1, 3), constant("EYES_ERROR")
    law, odds = constant("EYE_FAMILY_LAW").reshape(3, 9), constant("EYE_FAMILY_ODDS").reshape(-1, 3)
    source = open(SCRIPT).read()
    families = json.loads(re.search(r"const EYE_FAMILIES: Array = (\[.*\])", source).group(1))
    rows = data["rows"].reshape(len(data["id"]), -1, 9)[:, 0]
    x = features(rows, (constant("EYE_WHITE_LEAST"), constant("EYE_WHITE_MOST")))
    dark = rows[:, :3] @ LUMA < constant("DARK_IRIS")[0]
    seen = np.c_[x[:, 0], x[:, 2:4] - x[:, 6:8]]
    print("%-15s" % "" + " ".join("%10s" % name for name in catalogue))
    for g, name in enumerate(GROUPS):
        of = data["group"] == g
        family = (x[of] @ law[:, 1:].T + law[:, 0] + np.log(odds[THEIRS[g]])).argmax(1)
        family[dark[of]] = 0
        off = (((seen[of][:, None] - drawn[None]) / error) ** 2).sum(2)
        for f, colours in enumerate(families):
            off[np.ix_(family != f, colours)] = np.inf
        print("%-15s" % name + " ".join("%10.3f" % share for share in np.bincount(off.argmin(1), minlength=len(drawn)) / of.sum()),
              "of", of.sum())


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("what", choices=("read", "fit", "people"))
    parser.add_argument("source")
    parser.add_argument("other", nargs="?")
    parser.add_argument("--labels")
    parser.add_argument("--count", type=int, default=260)
    parser.add_argument("--jobs", type=int, default=6)
    args = parser.parse_args()
    if args.what == "fit":
        return fit(args.source, args.other)
    if args.what == "people":
        return people(args.source)
    data = np.load(args.source)
    ids, points, y = data["ids"], data["points"], data["y"]
    group = np.zeros((len(ids), len(GROUPS)))
    for theirs, ours in enumerate(OURS):
        group[:, ours] += data["groups"][:, theirs]
    if args.labels:
        told = json.load(open(args.labels))
        chosen, sizes = [i for i, name in enumerate(ids) if name in told], SIZES
    else:
        turn = np.abs(points[:, 1, 0] - 0.5 * (points[:, 234, 0] + points[:, 454, 0])) / np.abs(points[:, 454, 0] - points[:, 234, 0])
        usable = (turn < np.median(turn)) & (y[:, 1] >= 17) & (y[:, 16] < 0.3) & (y[:, 17] < 1.5)  # facing, adult, no glasses, alone
        shuffle, chosen, sizes = np.random.default_rng(3), [], SIZES[:1]
        for g in range(len(GROUPS)):
            sure = np.flatnonzero(usable & (group[:, g] > (0.8 if g < 3 else 0.6)))
            chosen += shuffle.permutation(sure)[:args.count].tolist()
    jobs = [(str(ids[i]), points[i].astype(np.float64).copy(), sizes) for i in chosen]
    with Pool(args.jobs) as pool:
        rows = pool.map(read_photo, jobs, 8)
    done = [k for k, r in enumerate(rows) if r is not None]
    np.savez(args.other, id=np.array([jobs[k][0] for k in done]), rows=np.array([rows[k] for k in done], np.float32),
             sizes=np.array(sizes), group=group[chosen][done].argmax(1))
    print(len(done), "photos read")


if __name__ == "__main__":
    sys.exit(main())
