#!/usr/bin/env python3
"""The hue of bare lids on photos, over the skin's, for PhotoMakeup to tell a shadow's colour by.

    python lids_measure.py photos <labels.npz> <ffhq root> <out.npz> [per kind]   # FFHQ's women, made up and bare
    python lids_measure.py law <out.npz>                                         # PhotoMakeup's constants, printed

A lid is read as PhotoMakeup.lids() reads it, number for number: the light of four places of both eyes over the skin's, as a logarithm. The
hue of bare lids is told by the skin's lightness, the origin and the light that falls on the eyes, which their white shows (PhotoAppearance's
"sclera"). What a shadow adds to it, makeup_read.py tells, and how much is worn: not the light of the lids, which the shade of an eye set deep
darkens as a shadow does. (`photos` keeps those numbers only.)
"""
import os
import sys
from multiprocessing import Pool

import numpy as np

# Landmarks of each eye, from its outer corner to its middle: the upper lashes, the fold over the lid.
LINES = [
    [[246, 161, 160, 159, 158], [466, 388, 387, 386, 385]],
    [[247, 30, 29, 27, 28], [467, 260, 259, 257, 258]],
]
# A place is so far between those two lines, and the mean of these of their points.
ROWS = [0.35, 0.65]
COLUMNS = [(0, 1), (2, 3, 4)]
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
    """The places' light over the skin's (4 x 3, linear, both eyes' mean), and the skin's."""
    middles = [points[list(pair), :2].mean(0) for pair in EYES]
    apart = float(np.linalg.norm(middles[1] - middles[0]))
    skin = np.median([seen(image, points[i, :2], SKIN_WIDE * apart) for i in SKIN_AT], 0)
    out = np.zeros((len(ROWS) * len(COLUMNS), 3))
    for r, share in enumerate(ROWS):
        for c, columns in enumerate(COLUMNS):
            for eye in (0, 1):
                for k in columns:
                    a, b = points[LINES[0][eye][k], :2], points[LINES[1][eye][k], :2]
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


def hues(light):
    """Red over green and green over blue (logarithms) of `light` (.. x 3)."""
    light = np.maximum(light, 1e-4)
    return np.stack([np.log(light[..., 0] / light[..., 1]), np.log(light[..., 1] / light[..., 2])], -1)


def law(path):
    z = np.load(path)
    worn = z["worn"] == 1
    light = np.log(np.maximum(z["skin"] @ [0.2126, 0.7152, 0.0722], 1e-4))
    hue = hues(z["over"]).mean(1)
    whites = hues(z["white"] / z["skin"])
    usual, usual_white = light.mean(), np.nanmean(whites[~worn], 0)
    by = np.c_[np.ones(len(light)), light - usual, z["groups"][:, list(EAST_ASIAN)].sum(1), z["groups"][:, AFRICAN], np.nan_to_num(whites - usual_white)]
    of_bare = np.linalg.lstsq(by[~worn], hue[~worn], rcond=None)[0]
    off = hue - by @ of_bare
    print("USUAL_LIGHT = %.3f" % usual)
    print("BARE_HUE = [%s]" % ", ".join("Vector2(%.3f, %.3f)" % tuple(row) for row in of_bare[:4]))
    print("EYE_WHITE = Vector2(%.3f, %.3f), BY_EYE_WHITE = [%s]" % (*usual_white, ", ".join("Vector2(%.2f, %.2f)" % tuple(of_bare[4:, k]) for k in range(2))))
    print("bare hue's own spread", off[~worn].std(0).round(3), "made up: mean", off[worn].mean(0).round(3), "sd", off[worn].std(0).round(3))


if __name__ == "__main__":
    if len(sys.argv) >= 5 and sys.argv[1] == "photos":
        photos(sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]) if len(sys.argv) > 5 else 1600)
    elif len(sys.argv) == 3 and sys.argv[1] == "law":
        law(sys.argv[2])
    else:
        sys.exit(__doc__)
