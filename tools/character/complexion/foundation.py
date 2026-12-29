#!/usr/bin/env python3
"""What foundation and blusher do to a face's colours: FFHQ's made-up women beside bare ones of the same ages and origins; and how much of
ours they wear (PhotoMakeup.SKIN_WITH_BOTH, SKIN_WITH_EYES, SKIN_WITH_LIPS).

    python foundation.py <landmarks.npz> [--each 260] [--workers 10] [--keep <read_%d.npz>]
    python foundation.py --kept <read_%d.npz> --ours <bare> <foundation> <both>

FFHQ's labels tell whether the eyes and the lips are made up, not the skin; but the skin of those who wear both is another: less red
about the nose, the mouth and the eyes' inner corners, lighter there, redder on the outer cheekbones. What the first prints, per age and
make-up: how much of the bare women's own pattern (how much redder each part of a face is than its cheeks and forehead) is gone, as one
number for the whole face, 1 = all of it; then the same of how mottled the skin is, in r/g and in lightness, by the size of its blotches
(mm). --keep: what is read of each photo, an .npz per age.

The second tells what they have over the bare ones in the same of ours: the same characters without either, with a whole foundation, then
with a whole blusher too, in their photos' own light (own_light.py relit), read as the photos are.

On 2026-12-27 (3 118 women, 260 of each kind and age at most), foundation and blusher, of a whole one each (+- 0.1 to 0.2):
             18 to 27     27 to 33     33 to 41     41 to 60
  both       0.89 0.55    0.71 0.78    0.41 0.60    0.21 0.64
  eyes       0.35 0.00    0.19 0.24    0.17 0.29    0.00 0.45
  lips       0.43 0.12    0.53 0.14    0.58 0.39    0.00 0.41
"""
import argparse
import glob
import os
import subprocess
import sys
import tempfile

# One thread a process: ten of them with sixteen each choke the machine.
for one in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS"):
    os.environ.setdefault(one, "1")
from concurrent.futures import ProcessPoolExecutor  # noqa: E402

import cv2  # noqa: E402
import numpy as np  # noqa: E402

import face_layout as fl  # noqa: E402
import lay_photos  # noqa: E402

LAID = 512
MM = fl.SIDE / LAID  # of skin a texel
BROAD = 2.5  # mm: what the pattern is told through
SIZES = ((0.6, 1.2), (1.2, 2.5), (2.5, 5.0), (5.0, 10.0))  # of blotches, mm
# Where blood shows, by the landmarks round it: from the nose's root to the chin, as wide as the cheeks. Past them a photo tells its shade.
MIDDLE = (168, 50, 280, 205, 425, 214, 434, 118, 347, 200)
AGES = (18, 27, 33, 41, 60)
WORN = {"both": (True, True), "eyes": (True, False), "lips": (False, True)}


def _through(values, seen, mm):
    """[values] seen through a bell of [mm], where they are."""
    weight = cv2.GaussianBlur(seen.astype(np.float32), (0, 0), mm / MM)
    return cv2.GaussianBlur(np.where(seen, values, 0).astype(np.float32), (0, 0), mm / MM) / np.maximum(weight, 1e-3)


def of_photo(job):
    """(r/g and lightness of a photo's skin over its cheeks' and forehead's, a quarter of the layout each way, NaN where unseen; how
    much it is mottled: SIZES in r/g, then in lightness), or None."""
    layout, segmenter = lay_photos._layout, lay_photos._segmenter
    laid = fl.lay(*job, layout, segmenter)
    if laid is None:
        return None
    skin = laid[0].astype(np.float32)
    places, seen = layout.places, np.isfinite(skin[..., 0])
    for ids, grow in ((fl.EYES[0], 9), (fl.EYES[1], 9), (fl.BROWS[0], 9), (fl.BROWS[1], 9), (fl.MOUTH_OUTLINE, 8)):
        seen &= ~fl.hull(places, ids, int(grow / MM / 2), LAID)
    red, light = skin[..., 0] - skin[..., 1], skin @ fl.LUMA
    told_over = np.zeros(seen.shape, bool)
    for ids in fl.REFERENCE:
        told_over |= fl.discs(places, ids, int(8 / MM), LAID)
    told_over &= seen
    if told_over.sum() < 2000:
        return None
    broad = _through(red, seen, BROAD)
    pale = _through(light, seen, BROAD)
    fields = np.stack([broad - np.median(broad[told_over]), pale - np.median(pale[told_over])], -1)
    small, share = fl.shrunk(fields, seen.astype(np.float32), LAID // 4)
    small[share < 0.5] = np.nan
    mottled = []
    for field in (red, light):
        for fine, coarse in SIZES:
            band = (_through(field, seen, fine) - _through(field, seen, coarse))[told_over]
            mottled.append(1.4826 * np.median(np.abs(band - np.median(band))))
    return small, np.array(mottled)


def hidden(bare, worn, dice, rounds=100):
    """(how much of the mean pattern of [bare] is gone from [worn]'s, how far off that is): what is left is [worn]'s mean along
    [bare]'s, whose own size is told by two halves of them, not to count what each face has of its own."""
    middle = fl.hull(fl.Layout(LAID // 4).places, MIDDLE, 0, LAID // 4)
    known = middle & (np.isfinite(bare).mean(0) > 0.6) & (np.isfinite(worn).mean(0) > 0.6)
    a, b = bare[:, known], worn[:, known]

    def once(i, j):
        half = len(i) // 2
        one, two, made = np.nanmean(a[i[:half]], 0), np.nanmean(a[i[half:]], 0), np.nanmean(b[j], 0)
        return 1.0 - 0.5 * (made @ one + made @ two) / (one @ two)
    draws = [once(dice.choice(len(a), len(a)), dice.choice(len(b), len(b))) for _ in range(rounds)]
    return np.mean([once(dice.permutation(len(a)), np.arange(len(b))) for _ in range(rounds)]), np.std(draws)


def _read(jobs, workers):
    with ProcessPoolExecutor(workers, initializer=lay_photos._start) as pool:
        return list(pool.map(of_photo, jobs, chunksize=4))


def of_people(args):
    z = np.load(args.landmarks, allow_pickle=True)
    paths, points, matrices = [str(p) for p in z["paths"]], z["points"], z["matrices"]
    origins = np.load(os.path.join(fl.FFHQ, "survey/ethnicity.npz"), allow_pickle=True)["groups"].argmax(1)
    turned = np.abs(points[:, 234, 2] - points[:, 454, 2]) / np.maximum(np.abs(points[:, 234, 0] - points[:, 454, 0]), 1e-3)
    dice = np.random.default_rng(3)
    found = {}
    for i in dice.permutation(np.where(turned < 0.2)[0]):
        d = lay_photos.labels(paths[i])
        if d is None or not d["female"] or d["glasses"] or d["blur"] or d["noise"] or not AGES[0] <= d["age"] < AGES[-1]:
            continue
        age = int(np.searchsorted(AGES, d["age"], "right")) - 1
        found.setdefault((age, bool(d["eye_makeup"]), bool(d["lip_makeup"])), []).append(i)
    for age in range(len(AGES) - 1):
        bare = found[(age, False, False)]
        chosen, jobs = {}, []
        for name, worn in WORN.items():  # as many bare ones of each origin as made-up ones
            chosen[name] = found.get((age, *worn), [])[:args.each]
        for name, some in list(chosen.items()):
            of = [[i for i in bare if origins[i] == g] for g in range(origins.max() + 1)]
            chosen[name + " bare"] = [i for g, there in enumerate(of) for i in there[:sum(origins[k] == g for k in some)]]
        wanted = sorted({i for some in chosen.values() for i in some})
        jobs = [(paths[i], points[i], matrices[i]) for i in wanted]
        read = {i: r for i, r in zip(wanted, _read(jobs, args.workers)) if r is not None}
        if args.keep:  # (what is read of each photo, to look into)
            np.savez(args.keep % age, of=np.array(list(read)), maps=np.array([r[0] for r in read.values()]), mottled=np.array(
                     [r[1] for r in read.values()]), **{k.replace(" ", "_"): np.array(v) for k, v in chosen.items()})
        for name in WORN:
            worn, without = [[read[i] for i in chosen[k] if i in read] for k in (name, name + " bare")]
            if min(len(worn), len(without)) < 20:
                continue
            share, off = hidden(np.array([r[0][..., 0] for r in without]), np.array([r[0][..., 0] for r in worn]), dice)
            even = np.median([r[1] for r in worn], 0) / np.median([r[1] for r in without], 0)
            print("%d-%d  %-5s %4d (bare %4d): %.2f +- %.2f hidden | mottled r/g %s, light %s" % (AGES[age], AGES[age + 1], name, len(worn),
                  len(without), share, off, " ".join("%.2f" % v for v in even[:4]), " ".join("%.2f" % v for v in even[4:])), flush=True)


def of_ours(folder, workers):
    """What is read of each picture of [folder] (<name>.png)."""
    paths = sorted(glob.glob(os.path.join(folder, "*.png")))
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "face_survey", "landmarks.py")
    with tempfile.TemporaryDirectory() as where:
        found = os.path.join(where, "landmarks.npz")
        subprocess.run([sys.executable, script, os.path.join(fl.FFHQ, "face_landmarker.task"), found, *paths], check=True,
                       stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
        z = np.load(found, allow_pickle=True)
        paths, points, matrices = [str(p) for p in z["paths"]], z["points"], z["matrices"]
    read = zip(paths, _read(list(zip(paths, points, matrices)), workers))
    return {os.path.basename(path): one[0] for path, one in read if one is not None}


def usual(maps):
    """The mean of [maps], both sides of the face alike; NaN where few show it."""
    seen = np.isfinite(maps[..., 0]).mean(0) >= 0.4
    mean = np.where(seen[..., None], np.nanmean(np.where(seen[..., None], maps, 0), 0), np.nan)
    return (mean + mean[:, ::-1]) / 2


def worn(args):
    """How much of a whole foundation and of a whole blusher of ours the made-up women wear, by age and by what else they wear."""
    bare, covered, both = (of_ours(folder, args.workers) for folder in args.ours)
    names = [n for n in both if n in bare and n in covered]
    bare, covered, both = (usual(np.array([of[n] for n in names])) for of in (bare, covered, both))
    ours = np.stack([covered - bare, both - covered])
    above = np.mgrid[0:LAID // 4, 0:LAID // 4][0] < 0.72 * LAID // 4  # (under the chin a photo tells its shade)
    dice = np.random.default_rng(3)

    def shares(some, others):
        over = usual(some) - usual(others)
        known = above & np.isfinite(over[..., 0]) & np.isfinite(ours[..., 0]).all(0)
        # The lightness counts for a third of the r/g: a photo's light is in it. Each is told but for a constant, its reference's.
        rows, wanted = [], []
        for k, weight in enumerate((1.0, 0.35)):
            level = np.zeros((2, known.sum()))
            level[k] = weight
            rows.append(np.concatenate([ours[..., k][:, known] * weight, level]).T)
            wanted.append(over[..., k][known] * weight)
        return np.linalg.lstsq(np.concatenate(rows), np.concatenate(wanted), rcond=None)[0][:2]
    for age in range(len(AGES) - 1):
        z = np.load(args.kept % age)
        at = {int(i): k for k, i in enumerate(z["of"])}
        for name in WORN:
            some, others = ([at[int(i)] for i in z[key] if int(i) in at] for key in (name, name + "_bare"))
            told = shares(z["maps"][some], z["maps"][others])
            off = np.std([shares(z["maps"][dice.choice(some, len(some))], z["maps"][dice.choice(others, len(others))])
                          for _ in range(12)], 0)
            print("%d-%d  %-5s %4d (bare %4d): foundation %.2f +- %.2f, blusher %.2f +- %.2f" % (
                AGES[age], AGES[age + 1], name, len(some), len(others), told[0], off[0], told[1], off[1]), flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("landmarks", nargs="?")
    ap.add_argument("--each", type=int, default=260)
    ap.add_argument("--workers", type=int, default=10)
    ap.add_argument("--keep")
    ap.add_argument("--kept")
    ap.add_argument("--ours", nargs=3)
    args = ap.parse_args()
    worn(args) if args.ours else of_people(args)


if __name__ == "__main__":
    main()
