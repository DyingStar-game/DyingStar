#!/usr/bin/env python3
"""The lips and the cheeks of the complexion model set on photos, through the game's own renders (step 5 of README.md).

    python match_photos.py measure <landmarks.npz> <out.npz> [--labelled]   # photos of FFHQ (--labelled) or our renders
    python match_photos.py lips|cheeks <photos.npz> <ours.npz> <faces.tsv>  # says how far ours are
    python match_photos.py lips|cheeks <photos.npz> <ours.npz> <faces.tsv> --model <in.npz> <out.npz> [--gain 0.8]

What a map holds is not what the screen shows: light, shine, the scattering under the skin and the picture's tone curve come
between. So both are measured on pictures, the same way -- the lips over the cheeks, the cheeks over the forehead -- and told
as a function of age, tone, origin and sex; the maps are then moved by what separates the two. Two or three rounds do
(measure, move, pack, render again): each closes most of the gap. Ours are front views of photo_pairs.tscn (--bare) in the
creator's light, faces.tsv the list it writes beside them.
"""
import argparse
import os
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

import face_layout as fl
import lay_photos

UPPER = ((61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291), (78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308))
LOWER = ((61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291), (78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308))
# Each lip in two bands, from its outline (0) to the line between the lips (1).
BANDS = {"upper, outside": (UPPER, 0.08, 0.5), "upper, inside": (UPPER, 0.5, 0.9), "lower, inside": (LOWER, 0.5, 0.9),
         "lower, outside": (LOWER, 0.08, 0.5)}
# The same bands on the maps, a little over the outline.
PAINTED = ((UPPER, -0.3, 0.5), (UPPER, 0.5, 1.0), (LOWER, 0.5, 1.0), (LOWER, -0.3, 0.5))
PLACES = ("cheeks", "forehead", *BANDS)
# The game's tone of FairFace's groups, as PhotoAppearance reads skins.
TONES = np.array([0.16, 0.74, 0.35, 0.2, 0.3, 0.5, 0.3])
SHOWN = np.array([0.8, 0.85, 1.0])  # what a picture makes of a change of the skin: lightness, r/g, b/g
# Of face_layout.traits, those a fit can tell apart here: all but age squared for the lips, but tone squared for the cheeks.
TRAITS = {"lips": (0, 1, 3, 4, 5, 6, 7), "cheeks": (0, 1, 2, 3, 5, 6)}
RIDGE = {"lips": (1e-6, 2, 0.5, 0.5, 2, 2, 4), "cheeks": (1e-6, 2, 2, 2, 3, 3)}
FEATURES = {"lips": tuple(BANDS), "cheeks": ("cheeks",)}
SAMPLE = (("man 25, fair", -1, 25, 0.16, 0), ("man 65, fair", -1, 65, 0.16, 0), ("woman 25, fair", 1, 25, 0.16, 0),
          ("woman 65, fair", 1, 65, 0.16, 0), ("woman 30, East Asian", 1, 30, 0.2, 1), ("man 30, brown", -1, 30, 0.45, 0),
          ("man 30, dark", -1, 30, 0.75, 0), ("woman 30, dark", 1, 30, 0.75, 0))


def middling(pixels):
    """The mean colour of the middle half of the pixels by lightness: no shine, no shade between the lips."""
    if len(pixels) < 20:
        return np.full(3, np.nan)
    order = np.argsort(pixels @ fl.LUMA)
    return pixels[order[int(len(order) * 0.25):int(len(order) * 0.75)]].mean(0)


def measure_one(job):
    """The linear colour of PLACES on one picture."""
    path, points = job
    image = cv2.imread(path)
    if image is None:
        return np.full((len(PLACES), 3), np.nan)
    h, w = image.shape[:2]
    at = points[:, :2] * ((w, h) if points[:, :2].max() < 3 else (1, 1))
    rgb = fl.linear(np.arange(256) / 255.0)[image[:, :, ::-1]]
    reach = 0.22 * np.linalg.norm(at[468] - at[473])

    def patch(i):
        x, y = at[i]
        return rgb[max(int(y - reach), 0):int(y + reach) + 1, max(int(x - reach), 0):int(x + reach) + 1].reshape(-1, 3)

    out = [middling(np.concatenate([patch(205), patch(425)])), middling(patch(151))]
    for (outline, line), start, end in BANDS.values():
        a = at[list(outline)] * (1 - start) + at[list(line)] * start
        b = at[list(outline)] * (1 - end) + at[list(line)] * end
        mask = np.zeros((h, w), np.uint8)
        cv2.fillPoly(mask, [np.round(np.concatenate([a[1:-1], b[1:-1][::-1]])).astype(np.int32)], 1)
        out.append(middling(rgb[mask > 0]))
    return np.stack(out)


def measure(landmarks, out, labelled):
    z = np.load(landmarks, allow_pickle=True)
    paths, points = [str(p) for p in z["paths"]], z["points"]
    if not labelled:
        with ProcessPoolExecutor(8) as pool:
            np.savez(out, colours=np.array(list(pool.map(measure_one, zip(paths, points)))),
                     names=np.array([os.path.basename(p).split("_front")[0] for p in paths]))
        return
    e = np.load(os.path.join(fl.FFHQ, "survey/ethnicity.npz"), allow_pickle=True)
    origin = {os.path.basename(str(p)): g for p, g in zip(e["paths"], e["groups"])}
    turned = np.abs(points[:, 234, 2] - points[:, 454, 2]) / np.abs(points[:, 234, 0] - points[:, 454, 0])
    parted = np.abs(points[:, 13, 1] - points[:, 14, 1]) / np.linalg.norm(points[:, 468, :2] - points[:, 473, :2], axis=1)
    chosen = []
    for i in np.flatnonzero((turned < 0.14) & (parted < 0.04)):
        d = lay_photos.labels(paths[i])
        groups = origin.get(os.path.basename(paths[i]))
        if d is not None and groups is not None:
            chosen.append((i, d, groups))
    with ProcessPoolExecutor(14) as pool:
        colours = list(pool.map(measure_one, ((paths[i], points[i]) for i, _, _ in chosen), chunksize=16))
    groups = np.array([g for _, _, g in chosen])
    np.savez(out, colours=np.array(colours), sex=np.array([1.0 if d["female"] else -1.0 for _, d, _ in chosen]),
             years=np.array([d["age"] for _, d, _ in chosen]), tone=(groups @ TONES) / groups.sum(1),
             asian=groups[:, 3] / groups.sum(1), sure=groups.max(1) > 0.5,
             made_up=np.array([d["lip_makeup"] for _, d, _ in chosen]), beard=np.array([d["beard"] for _, d, _ in chosen]))
    print("%d photos" % len(chosen))


def over(colours, features, under):
    """Per feature, ln lightness, ln r/g and ln b/g over the place under it."""
    out = []
    for name in features:
        r = np.log(np.maximum(colours[:, PLACES.index(name)], 1e-4) / np.maximum(colours[:, PLACES.index(under)], 1e-4))
        out += [np.log(np.exp(r) @ fl.LUMA), r[:, 0] - r[:, 1], r[:, 2] - r[:, 1]]
    return np.stack(out, 1)


def fit(x, y, weight, ridge):
    """Robust least squares, each column of y with its own outliers."""
    ok = np.isfinite(y).all(1)
    x, y, weight = x[ok], y[ok], weight[ok]
    out = np.zeros((x.shape[1], y.shape[1]))
    w = np.repeat(weight[:, None], y.shape[1], 1)
    for _ in range(30):
        for c in range(y.shape[1]):
            out[:, c] = np.linalg.solve((x * w[:, c:c + 1]).T @ x + np.diag(ridge), (x * w[:, c:c + 1]).T @ y[:, c])
        off = np.abs(y - x @ out)
        w = weight[:, None] / np.maximum(1, off / (1.3 * 1.4826 * np.median(off, 0)))
    return out


def evenly(sex, years, tone):
    """Weights that keep the many young and fair photos from telling for the rest."""
    kind = (np.clip((years - 15) // 15, 0, 4) * 10 + np.clip(tone // 0.2, 0, 4) * 2 + (sex > 0)).astype(int)
    return 1 / np.sqrt(np.bincount(kind)[kind])


def gap(what, photos, ours, faces):
    """What the photos' fit has over ours, per trait and column; prints both on SAMPLE."""
    under = "cheeks" if what == "lips" else "forehead"
    use = list(TRAITS[what])

    def fitted(colours, sex, years, tone, asian):
        x = fl.traits(sex, years, tone, asian).astype(np.float64)[:, use]
        return fit(x, over(colours, FEATURES[what], under), evenly(sex, years, tone), RIDGE[what])

    p = np.load(photos)
    keep = p["sure"] & (p["beard"] < 0.5)
    if what == "lips":
        keep &= p["made_up"] == 0
    theirs = fitted(*(p[k][keep] for k in ("colours", "sex", "years", "tone", "asian")))
    with open(faces) as f:
        rows = {r[0]: [float(v) for v in r[1:5]] for r in (line.rstrip("\n").split("\t") for line in f)}
    o = np.load(ours)
    known = [i for i, n in enumerate(o["names"]) if str(n) in rows]
    female, years, origin, tone = np.array([rows[str(o["names"][i])] for i in known]).T
    mine = fitted(o["colours"][known], 2 * female - 1, years, tone, (origin == 1).astype(float))
    print("%d photos, %d renders. %s over the %s, ln: lightness, r/g, b/g (photos, then ours)" % (
        keep.sum(), len(known), " | ".join(FEATURES[what]), under))
    for name, *who in SAMPLE:
        x = fl.traits(*(np.array([float(v)]) for v in who)).astype(np.float64)[:, use]
        for label, c in ((name, theirs), ("", mine)):
            print("%-22s" % label, " | ".join(" ".join("%+.2f" % v for v in three) for three in (x @ c)[0].reshape(-1, 3)))
    return theirs - mine


def lip_bands(places):
    """Per band of PAINTED, how much each cell of the model's (left) half is of it: they sum to 1, near the lips and far."""
    out = []
    for (outline, line), start, end in PAINTED:
        a = places[list(outline)] * (1 - start) + places[list(line)] * start
        b = places[list(outline)] * (1 - end) + places[list(line)] * end
        ring = np.concatenate([a, b[::-1]])
        mask = np.zeros((1024, 1024), np.uint8)
        cv2.fillPoly(mask, [np.round(ring[np.isfinite(ring).all(1)] * 1024).astype(np.int32)], 1)
        soft = cv2.GaussianBlur(fl.mirrored(mask.astype(np.float32)), (0, 0), 5)
        soft = cv2.resize(soft, (fl.CELLS, fl.CELLS), interpolation=cv2.INTER_AREA)[:, :fl.CELLS // 2]
        out.append(cv2.GaussianBlur(soft, (0, 0), 0.7) + 1e-5 * cv2.GaussianBlur(soft, (0, 0), 6.0))
    out = np.stack(out)
    total = out.sum(0)
    return np.where(total > 1e-9, out / np.maximum(total, 1e-9), 0).astype(np.float32)


def move(what, missing, source, target, gain):
    """The model's maps moved by [gain] of what is missing."""
    model = dict(np.load(source))
    mean, light = model["mean"].astype(np.float32), model["lip_light"].astype(np.float32)
    in_lips = np.clip(model["places"][..., 0].astype(np.float32) * 1.2, 0, 1)
    places = fl.Layout(fl.SIDE).places
    if what == "lips":
        for band, share in enumerate(lip_bands(places)):
            for row, trait in enumerate(TRAITS[what]):
                of = gain * missing[row, band * 3:band * 3 + 3] / SHOWN
                light[..., trait] += of[0] * share
                mean[..., trait, 0] += of[1] * share * in_lips
                mean[..., trait, 1] += of[2] * share * in_lips
    else:  # redness, where blood shows; and the lips with it, which are told over the cheeks
        blood = model["axes"][..., 0, 0].astype(np.float32)
        blood /= blood.max()

        def at(i):
            u, v = places[i]
            x, y = int(min(u, 1 - u) * fl.CELLS), int(v * fl.CELLS)
            return blood[y - 6:y + 7, max(x - 6, 0):x + 7].mean()

        share = np.minimum(blood / (0.5 * (at(205) + at(425)) - at(151)), 1.6)
        for row, trait in enumerate(TRAITS[what]):
            mean[..., trait, 0] += gain * missing[row, 1] / SHOWN[1] * (share * (1 - in_lips) + in_lips)
    assert np.isfinite(mean).all() and np.isfinite(light).all()
    model["mean"], model["lip_light"] = (a.astype("<f2").copy(order="C") for a in (mean, light))
    np.savez(target, **model)
    print("->", target)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("what", choices=("measure", "lips", "cheeks"))
    ap.add_argument("files", nargs="+")
    ap.add_argument("--labelled", action="store_true")
    ap.add_argument("--model", nargs=2)
    ap.add_argument("--gain", type=float, default=0.8)
    args = ap.parse_args()
    if args.what == "measure":
        measure(args.files[0], args.files[1], args.labelled)
        return
    np.seterr(divide="ignore", invalid="ignore")
    missing = gap(args.what, *args.files[:3])
    if args.model:
        move(args.what, missing, *args.model, args.gain)


if __name__ == "__main__":
    main()
