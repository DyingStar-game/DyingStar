#!/usr/bin/env python3
"""What the make-up of the eyes does to the lids on photos, for PhotoMakeup to read it and CharacterAppearance's shadows to look like it.

    python lids_measure.py photos <labels.npz> <ffhq root> <out.npz> [per kind]   # FFHQ's women, made up and bare
    python lids_measure.py law <out.npz>                                         # PhotoMakeup's constants, printed
    <a Python with onnxruntime> lids_measure.py odds <crops dir> <face_traits.onnx> <odds.npz>   # how sure the network is
    python lids_measure.py sure <out.npz> <labels.npz> <ffhq root> <odds.npz>    # BY_SURE, printed

A lid is read as PhotoMakeup.lids() reads it, number for number: the light of ROWS x COLUMNS places of both eyes over the skin's, as a
logarithm. What bare lids are told by the skin's lightness and the origin; what is left of a made-up one, against how bare lids differ
among themselves, is how much shadow it wears, in units of what the made-up women wear on average. Its colour is told once the light
that falls on the eyes is taken off, which their white shows (PhotoAppearance's "sclera"). (`photos` keeps those numbers only.)
"""
import os
import sys
from multiprocessing import Pool

import numpy as np

# Landmarks of each eye, from its outer corner to its inner one: the upper lashes, the fold over the lid, under the brow, the lower
# lashes, just under them.
LINES = [
    [[246, 161, 160, 159, 158, 157, 173], [466, 388, 387, 386, 385, 384, 398]],
    [[247, 30, 29, 27, 28, 56, 190], [467, 260, 259, 257, 258, 286, 414]],
    [[113, 225, 224, 223, 222, 221, 189], [342, 445, 444, 443, 442, 441, 413]],
    [[7, 163, 144, 145, 153, 154, 155], [249, 390, 373, 374, 380, 381, 382]],
    [[25, 110, 24, 23, 22, 26, 112], [255, 339, 254, 253, 252, 256, 341]],
]
# A place is so far between two of those lines, and the mean of these of their points.
ROWS = [(0, 1, 0.35), (0, 1, 0.65), (1, 2, 0.7), (3, 4, 0.6), (3, 4, 1.0)]
COLUMNS = [(0, 1), (2, 3, 4), (5, 6)]
SKIN_AT = [50, 280, 101, 330, 36, 266, 205, 425, 151, 108, 337]
EYES = [(33, 133), (362, 263)]
# Each eye's opening, all round, and its iris: the middle, the edge.
OPENINGS = [[33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246],
            [263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466]]
IRISES = [(468, (469, 470, 471, 472)), (473, (474, 475, 476, 477))]
# Deviations of what a place is seen through, of the distance between the eyes.
WIDE, SKIN_WIDE = 0.0113, 0.03
WEARS = 14  # labels' column of eye make-up
EAST_ASIAN, AFRICAN = (3, 4), 1


def linear(x):
    x = np.asarray(x, np.float64) / 255.0
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4)


def seen(image, at, wide):
    """The light (linear) of `image` (sRGB bytes, RGB) about the pixel `at`, through a bell `wide` pixels wide."""
    step = max(1, int(wide / 2.0))
    reach = max(1, int(np.ceil(2.0 * wide / step)))
    cx, cy = int(np.floor(at[0])), int(np.floor(at[1]))
    xs = cx + np.arange(-reach, reach + 1) * step
    ys = cy + np.arange(-reach, reach + 1) * step
    xs, ys = xs[(xs >= 0) & (xs < image.shape[1])], ys[(ys >= 0) & (ys < image.shape[0])]
    if len(xs) == 0 or len(ys) == 0:
        return np.zeros(3)
    dx, dy = np.meshgrid(xs + 0.5 - at[0], ys + 0.5 - at[1])
    weight = np.exp(-0.5 * (dx * dx + dy * dy) / (wide * wide))
    return (linear(image[np.ix_(ys, xs)]) * weight[..., None]).sum((0, 1)) / weight.sum()


def lids(image, points):
    """The places' light over the skin's (15 x 3, linear, both eyes' mean), and the skin's."""
    middles = [points[list(pair), :2].mean(0) for pair in EYES]
    apart = float(np.linalg.norm(middles[1] - middles[0]))
    skin = np.median([seen(image, points[i, :2], SKIN_WIDE * apart) for i in SKIN_AT], 0)
    out = np.zeros((len(ROWS) * len(COLUMNS), 3))
    for r, (low, high, share) in enumerate(ROWS):
        for c, columns in enumerate(COLUMNS):
            for eye in (0, 1):
                for k in columns:
                    a, b = points[LINES[low][eye][k], :2], points[LINES[high][eye][k], :2]
                    out[r * len(COLUMNS) + c] += seen(image, a + (b - a) * share, WIDE * apart)
            out[r * len(COLUMNS) + c] /= 2 * len(columns)
    return out / np.maximum(skin, 1e-4), skin


def white(image, points):
    """The lit white of both eyes (linear): inside the lids, past the iris, the lashes' shade and the glare left out; NaN for none."""
    import cv2
    seen_white = []
    for ring in OPENINGS:
        outline = points[ring, :2]
        middle, edge = min(IRISES, key=lambda iris: np.linalg.norm(points[iris[0], :2] - outline.mean(0)))
        low = np.floor(outline.min(0)).astype(int)
        size = np.ceil(outline.max(0)).astype(int) - low + 1
        inside = np.zeros((size[1], size[0]), np.uint8)
        cv2.fillPoly(inside, [np.round((outline - low) * 16).astype(np.int32)], 1, shift=4)
        y, x = np.nonzero(inside)
        y, x = y + low[1], x + low[0]
        far = np.hypot(x - points[middle, 0], y - points[middle, 1]) / np.linalg.norm(points[list(edge), :2] - points[middle, :2], axis=1).mean()
        kept = (far > 1.15) & (x >= 0) & (y >= 0) & (x < image.shape[1]) & (y < image.shape[0])
        seen_white.append(linear(image[y[kept], x[kept]]))
    seen_white = np.concatenate(seen_white)
    if len(seen_white) < 12:
        return np.full(3, np.nan)
    order = np.argsort(seen_white @ [0.2126, 0.7152, 0.0722])
    return seen_white[order[int(0.8 * len(order)):max(int(0.98 * len(order)), int(0.8 * len(order)) + 1)]].mean(0)


def of_photo(job):
    import cv2
    cv2.setNumThreads(1)
    path, points = job
    image = cv2.imread(path)
    if image is None:
        return None
    image = cv2.cvtColor(image, cv2.COLOR_BGR2RGB)
    points = points[:, :2].astype(np.float64) * [image.shape[1], image.shape[0]]
    return (*lids(image, points), white(image, points))


def photos(labels, root, out, per_kind):
    z = np.load(labels)
    y, points, groups = z["y"], z["points"], z["groups"]
    across = np.abs(points[:, 454, 0] - points[:, 234, 0])
    turn = (points[:, 1, 0] - 0.5 * (points[:, 234, 0] + points[:, 454, 0])) / across
    fit = ((y[:, 17] == 1) & (y[:, 15] == 0) & (y[:, 16] == 0) & (y[:, 3] == 0) & (y[:, 0] < 0.5) & (z["sexes"][:, 0] < 0.5)
           & (y[:, 1] >= 16) & (np.abs(turn) < 0.12) & (groups.max(1) > 0.5))
    rng = np.random.default_rng(5)
    kept = np.concatenate([rng.permutation(np.flatnonzero(fit & (y[:, WEARS] == worn)))[:per_kind] for worn in (1, 0)])
    jobs = [(os.path.join(root, "images1024x1024", "%05d" % (int(z["ids"][i]) // 1000 * 1000), "%s.png" % z["ids"][i]), points[i]) for i in kept]
    with Pool(6) as pool:
        read = pool.map(of_photo, jobs, 8)
    there = [k for k, r in enumerate(read) if r is not None]
    np.savez(out, id=z["ids"][kept[there]], over=np.stack([read[k][0] for k in there]), skin=np.stack([read[k][1] for k in there]),
             white=np.stack([read[k][2] for k in there]), worn=y[kept[there], WEARS], age=y[kept[there], 1], groups=groups[kept[there]])
    print(len(there), "women")


def told_by(skin, groups, usual):
    """What bare lids are told by: 1, the skin's light (as a logarithm, less the `usual`), the odds of East Asian and African origins."""
    light = np.log(np.maximum(skin @ [0.2126, 0.7152, 0.0722], 1e-4)) - usual
    return np.stack([np.ones(len(light)), light, groups[:, EAST_ASIAN[0]] + groups[:, EAST_ASIAN[1]], groups[:, AFRICAN]], 1)


def weights(by, light, worn, dark):
    """What bare lids are for each term of `by`, and what each place's difference from that weighs in how much is worn."""
    bare = np.linalg.lstsq(by[~worn], light[~worn], rcond=None)[0]
    left = light - by @ bare
    spread = np.cov(left[~worn & ~dark].T) + 0.02 * np.eye(light.shape[1])
    more = left[worn & ~dark].mean(0)
    weight = np.linalg.solve(spread, more)
    return bare, weight / (more @ weight)


def law(path):
    z = np.load(path)
    worn = z["worn"] == 1
    light = np.log(np.maximum(z["over"] @ [0.2126, 0.7152, 0.0722], 1e-4))
    usual = float(np.log(z["skin"] @ [0.2126, 0.7152, 0.0722]).mean())
    by = told_by(z["skin"], z["groups"], usual)
    dark = z["groups"].argmax(1) == AFRICAN
    bare, weight = weights(by, light, worn, dark)
    left = light - by @ bare
    more = left[worn & ~dark].mean(0)
    told = left @ weight
    print("skin's usual light %.3f" % usual)
    print("BARE = [%s]" % ", ".join("Vector4(%.2f, %.2f, %.2f, %.2f)" % tuple(bare[:, k]) for k in range(light.shape[1])))
    print("WEIGHTS = [%s]" % ", ".join("%.2f" % w for w in weight))
    print("made up, on average:", more.round(2).tolist())
    for name, who in (("bare", ~worn & ~dark), ("made up", worn & ~dark), ("African, bare", ~worn & dark), ("African, made up", worn & dark)):
        q = np.percentile(told[who], [10, 25, 50, 75, 90])
        print("%-18s %4d  mean %.2f  sd %.2f  %s" % (name, who.sum(), told[who].mean(), told[who].std(), q.round(2)))
    noise = told[~worn & ~dark].std()
    print("their own spread %.2f, the reading's %.2f" % (np.sqrt(max(told[worn & ~dark].var() - noise ** 2, 0.0)), noise))
    # The colour: red over green and green over blue, on the lids' outer half, against what bare lids of that skin have there in the
    # light that their eyes' white shows.
    lid = [0, 1, 3, 4]
    colour = lambda c: np.stack([np.log(c[..., 0] / c[..., 1]), np.log(c[..., 1] / c[..., 2])], -1)
    hue = colour(z["over"][:, lid]).mean(1)
    whites = colour(np.maximum(z["white"] / z["skin"], 1e-4))
    usual_white = np.nanmean(whites[~worn], 0)
    by = np.concatenate([by, np.nan_to_num(whites - usual_white)], 1)
    of_bare = np.linalg.lstsq(by[~worn], hue[~worn], rcond=None)[0]
    off = hue - by @ of_bare
    print("BARE_HUE = [%s]" % ", ".join("Vector4(%.3f, %.3f, %.3f, %.3f)" % tuple(of_bare[:4, k]) for k in range(2)))
    print("EYE_WHITE = Vector2(%.3f, %.3f), BY_EYE_WHITE = [%s]" % (*usual_white, ", ".join("Vector2(%.2f, %.2f)" % tuple(of_bare[4:, k]) for k in range(2))))
    print("bare hue's own spread", off[~worn].std(0).round(3), "made up: mean", off[worn].mean(0).round(3), "sd", off[worn].std(0).round(3))
    for low, high in ((-9, 0.5), (0.5, 1.2), (1.2, 2.0), (2.0, 9)):
        who = worn & (told >= low) & (told < high)
        print("   shadow %.1f..%.1f: %4d, hue %s sd %s" % (low, high, who.sum(), off[who].mean(0).round(3), off[who].std(0).round(3)))


def odds(crops, network, out):
    """The network's logit of eye make-up on look_crops.py's photos that it was never taught (their number, modulo 20, is 7)."""
    import onnxruntime

    ids = np.load(os.path.join(crops, "labels.npz"))["ids"]
    pictures = np.load(os.path.join(crops, "crops.npy"), mmap_mode="r")
    kept = np.flatnonzero([int(i) % 20 == 7 for i in ids])
    told = onnxruntime.InferenceSession(network, providers=["CPUExecutionProvider"])
    read = []
    for k in range(0, len(kept), 64):
        x = np.stack([pictures[i] for i in kept[k:k + 64]]).astype(np.float32).transpose(0, 3, 1, 2) / 255.0
        read.append(0.5 * (told.run(None, {"face": x})[0][:, 20] + told.run(None, {"face": x[..., ::-1].copy()})[0][:, 20]))
    np.savez(out, id=ids[kept], logit=np.concatenate(read))


def sure(path, labels, root, odds_path):
    """How much is worn on average for each unit of that logit, over the photos the network takes for made up."""
    z, o = np.load(path), np.load(odds_path)
    logit = dict(zip(o["id"], o["logit"]))
    worn = z["worn"] == 1
    light = np.log(np.maximum(z["over"] @ [0.2126, 0.7152, 0.0722], 1e-4))
    usual = float(np.log(z["skin"] @ [0.2126, 0.7152, 0.0722]).mean())
    by = told_by(z["skin"], z["groups"], usual)
    bare, weight = weights(by, light, worn, z["groups"].argmax(1) == AFRICAN)
    l = np.load(labels)
    y, points, groups = l["y"], l["points"], l["groups"]
    turn = (points[:, 1, 0] - 0.5 * (points[:, 234, 0] + points[:, 454, 0])) / np.abs(points[:, 454, 0] - points[:, 234, 0])
    kept = np.flatnonzero([i in logit for i in l["ids"]] & (l["sexes"][:, 0] < 0.5) & (y[:, 0] < 0.5) & (y[:, 1] >= 16) & (np.abs(turn) < 0.3))
    with Pool(6) as pool:
        read = pool.map(of_photo, [(os.path.join(root, "images1024x1024", "%05d" % (int(l["ids"][i]) // 1000 * 1000),
                                                 "%s.png" % l["ids"][i]), points[i].copy()) for i in kept], 8)
    told = (np.log(np.maximum(np.stack([r[0] for r in read]) @ [0.2126, 0.7152, 0.0722], 1e-4))
            - told_by(np.stack([r[1] for r in read]), groups[kept], usual) @ bare) @ weight
    x = np.array([logit[i] for i in l["ids"][kept]])
    for low, high in ((-9, 0), (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 99)):
        who = (x >= low) & (x < high)
        print("logit %3d..%3d: %4d women, wear %.2f on average, sd %.2f" % (low, high, who.sum(), told[who].mean(), told[who].std()))
    x, told = x[x > 0], told[x > 0]
    print("BY_SURE = %.3f" % ((x @ told) / (x @ x)))


if __name__ == "__main__":
    if len(sys.argv) >= 5 and sys.argv[1] == "photos":
        photos(sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]) if len(sys.argv) > 5 else 1600)
    elif len(sys.argv) == 3 and sys.argv[1] == "law":
        law(sys.argv[2])
    elif len(sys.argv) == 5 and sys.argv[1] == "odds":
        odds(*sys.argv[2:5])
    elif len(sys.argv) == 6 and sys.argv[1] == "sure":
        sure(*sys.argv[2:6])
    else:
        sys.exit(__doc__)
