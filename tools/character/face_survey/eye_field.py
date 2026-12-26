#!/usr/bin/env python3
"""The colours about an eye, on photos and on our heads, and what the painted skin lacks of them (../vitruvian/eye_edges.py).

    python eye_field.py photos <labels.npz> <ffhq root> <out.npz> [f|m]   # FFHQ's faces of 16 to 40: women made up and bare, or men
    python eye_field.py drawn <pictures' folder> <out.npz>               # ours, with lm.jsonl (dump_landmarks.tscn) beside them
    python eye_field.py compare <photos.npz> <drawn.npz>                 # how far ours are from them, by place
    python eye_field.py correct <women.npz> <men.npz> <pictures' folder> <../vitruvian/eye_edges.npz> [share]

A field is laid on each eye by its two corners: x from the inner one (0) to the outer one (25.6 mm, whatever the eye's own width), y up,
every 0.4 mm, the logarithm of red, green and blue over the cheeks'. Faces do not line up to the millimetre a line is drawn by unless
each is measured so. (`photos` keeps those numbers only.)

`correct`: our heads bare-eyed, drawn twice from the same place (photo_pairs.tscn --looks=<looks> --front --bare --size=1024 --view=0.30
--out=<folder>, then the same with --texture and --out=<folder>/uv: where on the face's square each pixel is). What the photos' median
is over ours goes to that square through those second pictures, never by hand: the square is askew about the eye, and a millimetre of it
down the lower lid is 2.5 seen. It is added to what eye_edges.npz holds (made again from there: draw, correct, convert_textures.py,
import, three or four times over; `share` 0.8 of it each time). A look's name begins with f or m.
"""
import json
import os
import sys
from multiprocessing import Pool

import numpy as np
from scipy.ndimage import gaussian_filter

import lids_measure

ACROSS = np.arange(-8.0, 34.01, 0.4)
UP = np.arange(12.0, -12.01, -0.4)
EYE_LONG = 25.6  # mm between an eye's corners
PUPILS = 62.0  # mm between the eyes' middles
CORNERS = ((33, 133), (263, 362))  # outer, inner
RIMS = ((33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7),
        (263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249))
LIGHT = np.array([0.2126, 0.7152, 0.0722])
# The part of the face's square a correction covers (across from, to; down from, to), its cells and those it is kept at.
BOX = (0.29, 0.45, 0.325, 0.405)
CELL = 0.0005
KEPT = 2


def frame(points, outer, inner):
    """An eye's own axes on its picture (px a mm): from its inner corner to its outer one, and up."""
    along = (points[outer] - points[inner]) / EYE_LONG
    up = np.array([along[1], -along[0]])
    return points[inner], along, up if up[1] < 0 else -up


def spots(points, outer, inner):
    origin, along, up = frame(points, outer, inner)
    return (origin + ACROSS[None, :, None] * along + UP[:, None, None] * up).astype(np.float32)


def fields(image, points):
    """Both eyes' field (2 x down x across x 3) on an image (sRGB bytes, RGB), and how open they are (over their width)."""
    import cv2
    middles = [points[list(pair)].mean(0) for pair in lids_measure.EYES]
    apart = float(np.linalg.norm(middles[1] - middles[0]))
    skin = np.median([lids_measure.seen(image, points[i], lids_measure.SKIN_WIDE * apart) for i in lids_measure.SKIN_AT], 0)
    soft = cv2.GaussianBlur(lids_measure.linear(image).astype(np.float32), (0, 0), max(0.2 * apart / PUPILS, 0.5))
    out = []
    for outer, inner in CORNERS:
        at = spots(points, outer, inner)
        seen = cv2.remap(soft, at[..., 0], at[..., 1], cv2.INTER_LINEAR).astype(np.float64)
        out.append(np.log(np.maximum(seen, 1e-4) / np.maximum(skin, 1e-4)))
    gap = [np.linalg.norm(points[a] - points[b]) / np.linalg.norm(points[c] - points[d])
           for (a, b), (c, d) in zip(((159, 145), (386, 374)), CORNERS)]
    return np.array(out, np.float32), float(np.mean(gap))


def of_picture(job):
    import cv2
    cv2.setNumThreads(1)
    path, points = job
    image = cv2.imread(path)
    if image is None:
        return None
    points = np.asarray(points, np.float64).reshape(len(points), -1)[:, :2]
    if points.max() <= 2.0:
        points = points * [image.shape[1], image.shape[0]]
    return fields(image[:, :, ::-1], points)


def ours(folder):
    """[path, landmarks] of the pictures of ours in a folder."""
    out = []
    with open(os.path.join(folder, "lm.jsonl")) as lines:
        for line in lines:
            entry = json.loads(line)
            if entry.get("found"):
                out.append((entry["path"], np.array(entry["points"], float).reshape(478, -1)[:468]))
    return out


def photos(labels, root, out, women):
    z = np.load(labels)
    y, points, groups = z["y"], z["points"], z["groups"]
    across = np.abs(points[:, 454, 0] - points[:, 234, 0])
    turn = (points[:, 1, 0] - 0.5 * (points[:, 234, 0] + points[:, 454, 0])) / across
    sex = (y[:, 0] < 0.5) & (z["sexes"][:, 0] < 0.5) if women else (y[:, 0] > 0.5) & (z["sexes"][:, 0] > 0.5)
    fit = ((y[:, 17] == 1) & (y[:, 15] == 0) & (y[:, 16] == 0) & (y[:, 3] == 0) & sex & (y[:, 1] >= 16) & (y[:, 1] < 40)
           & (np.abs(turn) < 0.1) & (groups.max(1) > 0.5))
    rng = np.random.default_rng(5)
    worn = y[:, lids_measure.WEARS]
    kept = np.concatenate([rng.permutation(np.flatnonzero(fit & (worn == w)))[:450] for w in ((1, 0) if women else (0,))])
    jobs = [(os.path.join(root, "images1024x1024", "%05d" % (int(z["ids"][i]) // 1000 * 1000), "%s.png" % z["ids"][i]), points[i, :468])
            for i in kept]
    save(out, jobs, worn[kept], z["ids"][kept])


def save(out, jobs, worn, ids):
    with Pool(6) as pool:
        read = pool.map(of_picture, jobs, 4)
    there = [k for k, r in enumerate(read) if r is not None]
    np.savez_compressed(out, field=np.array([read[k][0] for k in there]), open=np.array([read[k][1] for k in there]),
                        worn=np.asarray(worn)[there], ids=np.asarray(ids)[there])
    print(len(there), "faces")


def middle(field):
    return np.median(field.reshape(-1, *field.shape[2:]), 0)


def bare(path):
    z = np.load(path)
    return middle(z["field"][z["worn"] == 0])


def compare(theirs, mine):
    gap = middle(np.load(mine)["field"]) - bare(theirs)
    light = gap @ LIGHT
    print("light of ours over the photos' (a logarithm); mm: down, from the lid's fold to under the eye; across, from the nose outwards")
    columns = range(0, len(ACROSS), 6)
    print("      " + " ".join("%5.0f" % ACROSS[c] for c in columns))
    for r in range(0, len(UP), 4):
        print("%5.1f " % UP[r] + " ".join("%+.2f" % light[r, c] for c in columns))
    print("red over green, within the same: mean %.3f" % np.abs(gap[..., 0] - gap[..., 1]).mean())


def step(low, high, at):
    t = np.clip((at - low) / (high - low), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def place(job):
    """One of ours: its field, where on the face's square each of its spots is (across, down, 1 = on the skin) and its lids' rims."""
    import cv2
    cv2.setNumThreads(1)
    path, points = job
    image = cv2.imread(path)
    points = np.asarray(points, np.float64)[:, :2]
    where = cv2.imread(os.path.join(os.path.dirname(path), "uv", os.path.basename(path))).astype(np.float32) / 255.0
    across, down, finer = where[..., 2], where[..., 1], where[..., 0]
    skin = cv2.erode(((across > 0.02) & (down > 0.02)).astype(np.float32), np.ones((3, 3)))
    # Down to 1/4080 with its finer part; across, read to 1/255, smoothed.
    down = (np.round(down * 16.0 - finer) + finer) / 16.0
    soft = lambda a: cv2.GaussianBlur(a * skin, (0, 0), 2.5) / np.maximum(cv2.GaussianBlur(skin, (0, 0), 2.5), 1e-3)
    across = soft(np.minimum(across, 1.0 - across))
    spread, rims = [], []
    for (outer, inner), rim in zip(CORNERS, RIMS):
        at = spots(points, outer, inner)
        read = lambda a, how: cv2.remap(a, at[..., 0], at[..., 1], how).astype(np.float64)
        spread.append(np.stack([read(across, cv2.INTER_LINEAR), read(down, cv2.INTER_NEAREST), read(skin, cv2.INTER_NEAREST)], -1))
        origin, along, up = frame(points, outer, inner)
        rims.append((points[list(rim)] - origin) @ np.stack([along, up], 1) / (along @ along))
    return fields(image[:, :, ::-1], points)[0], np.array(spread, np.float32), np.array(rims)


def lacks(women, men, field, female, rims):
    """What the skin about our eyes lacks (down x across x 3): the light both sexes lack near the lids' edges, the colour a little further."""
    import cv2
    gaps = []
    for theirs, who in ((bare(women), female), (bare(men), ~female)):
        gaps.append(np.stack([gaussian_filter((theirs - middle(field[who]))[..., c], 1.0) for c in range(3)], -1))
    of_light = lambda gap: (gap @ (LIGHT * [1.7, 1.0, 0.72] / (LIGHT @ [1.7, 1.0, 0.72])))[..., None]
    light = 0.5 * (of_light(gaps[0]) + of_light(gaps[1]))
    hue = 0.5 * sum(gap - of_light(gap) for gap in gaps)
    x, y = np.meshgrid(ACROSS, UP)
    rim = rims.reshape(-1, 16, 2).mean(0).astype(np.float32)
    out = np.array([[-cv2.pointPolygonTest(rim.reshape(-1, 1, 2), (float(a), float(b)), True) for a in ACROSS] for b in UP])
    order = np.argsort(rim[:9, 0])
    upper = np.interp(x, rim[:9, 0][order], rim[:9, 1][order])
    # Not the skin's: the upper lashes, the eyeball, and what the lower lid hides or shows of the iris.
    lashes = step(4.0, 8.0, x) * (1.0 - step(22.0, 24.5, x)) * np.exp(-((y - upper - 0.6) / 1.6) ** 2)
    ball = step(3.5, 5.5, x) * (1.0 - step(22.5, 24.5, x)) * step(-1.0, 0.2, -out)
    iris = step(6.0, 9.0, x) * (1.0 - step(20.0, 22.5, x)) * (y < upper - 1.5) * (1.0 - step(0.5, 2.0, out))
    near = (1.0 - step(2.2, 5.0, out)) * (1.0 - lashes) * (1.0 - ball) * (1.0 - iris)
    wider = (1.0 - step(3.5, 8.0, out)) * (1.0 - ball) * (1.0 - 0.7 * lashes)
    return np.clip(light * near[..., None] + hue * wider[..., None], -1.3, 1.0)


def on_square(lack, spread):
    """`lack` brought to BOX's cells by every head's own picture of where its spots are: fine where many say, broader where few do."""
    size = (round((BOX[3] - BOX[2]) / CELL), round((BOX[1] - BOX[0]) / CELL))
    total, count = np.zeros(size + (3,)), np.zeros(size)
    for eye in spread.reshape(-1, *spread.shape[2:]):
        across, down, skin = (eye[..., c] for c in range(3))
        there = ((skin > 0.5) & (across > BOX[0]) & (across < BOX[1] - CELL) & (down > BOX[2]) & (down < BOX[3] - CELL))
        cells = ((down[there] - BOX[2]) / CELL).astype(int), ((across[there] - BOX[0]) / CELL).astype(int)
        np.add.at(total, cells, lack[there])
        np.add.at(count, cells, 1.0)
    out, told = np.zeros_like(total), np.zeros(size + (1,))
    for wide in (2.0, 4.0, 8.0, 16.0):
        many = gaussian_filter(count, wide)
        mean = np.stack([gaussian_filter(total[..., c], wide) for c in range(3)], -1) / np.maximum(many, 1e-6)[..., None]
        sure = np.clip(many / 0.6, 0.0, 1.0)[..., None] * (1.0 - told)
        out += mean * sure
        told += sure
    return out


def correct(women, men, folder, edges, share):
    jobs = ours(folder)
    female = np.array([os.path.basename(path)[0] == "f" for path, _ in jobs])
    with Pool(8) as pool:
        read = pool.map(place, jobs, 2)
    field, spread, rims = (np.array([r[i] for r in read]) for i in range(3))
    more = on_square(share * lacks(women, men, field, female, rims), spread)
    more = more.reshape(more.shape[0] // KEPT, KEPT, more.shape[1] // KEPT, KEPT, 3).mean((1, 3))
    if os.path.exists(edges):
        more += np.load(edges)["ln"] / 100.0
    np.savez_compressed(edges, ln=np.clip(np.round(100.0 * np.clip(more, -1.6, 1.0)), -127, 127).astype(np.int8), box=np.array(BOX))
    print(len(jobs), "heads; now from %.2f to %.2f" % (more.min(), more.max()))


if __name__ == "__main__":
    how = sys.argv[1] if len(sys.argv) > 1 else ""
    if how == "photos" and len(sys.argv) >= 5:
        photos(sys.argv[2], sys.argv[3], sys.argv[4], len(sys.argv) < 6 or sys.argv[5] == "f")
    elif how == "drawn" and len(sys.argv) == 4:
        found = ours(sys.argv[2])
        save(sys.argv[3], found, np.zeros(len(found)), [os.path.basename(path) for path, _ in found])
    elif how == "compare" and len(sys.argv) == 4:
        compare(sys.argv[2], sys.argv[3])
    elif how == "correct" and len(sys.argv) >= 6:
        correct(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5], float(sys.argv[6]) if len(sys.argv) > 6 else 0.8)
    else:
        sys.exit(__doc__)
