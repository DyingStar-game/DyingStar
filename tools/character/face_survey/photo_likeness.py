"""Is the character made from a photo that person? Compares what photo_likeness.gd wrote.

    python3 photo_likeness.py <dir> [<dir before>] --sface <sface.onnx> [--sheet out.jpg] [--front]

Three questions, each on the photo's own angle:
  - who is it: a face recognition network (OpenCV Zoo's SFace, Apache-2.0; a measuring tool, never shipped) on both pictures.
    "own" is how alike a character and its own photo are (cosine), "rank" where its photo comes among all of them, "first" the
    share of the characters whose own photo is the nearest one;
  - where things are: the 478 landmarks of both, laid one over the other, by part (hundredths of the distance between the eyes);
  - what covers what: the segmenter's hair and face skin on both, where the photo goes (intersection over union), and the colours
    it reads (Lab).
Needs numpy, pillow and onnxruntime.
"""

import argparse
import glob
import json
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont

# Where SFace expects the eyes, the nose's tip and the mouth's corners on its 112 px square, and MediaPipe's landmarks of them.
ALIGNED = np.array([[38.2946, 51.6963], [73.5318, 51.5014], [56.0252, 71.7366], [41.5493, 92.3655], [70.7299, 92.2041]])
FIVE = [468, 473, 4, 61, 291]
PARTS = {
    "outline": [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150,
                136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109],
    "eyes": [33, 160, 159, 158, 133, 153, 145, 144, 263, 387, 386, 385, 362, 380, 374, 373],
    "brows": [70, 63, 105, 66, 107, 46, 53, 52, 65, 55, 300, 293, 334, 296, 336, 276, 283, 282, 295, 285],
    "nose": [6, 197, 195, 5, 4, 1, 2, 98, 327, 129, 358, 48, 278, 64, 294],
    "mouth": [61, 40, 37, 0, 267, 270, 291, 321, 314, 17, 84, 91, 13, 14],
}
# What the parts are laid over each other by: points that no expression moves much and that lie all over the face.
LAID_BY = PARTS["outline"][:9] + PARTS["outline"][27:] + PARTS["eyes"] + PARTS["nose"]
HAIR, FACE_SKIN = 1, 3


def similarity(src, dst):
    """The scale, turn and shift (2 x 3) that lay the points src on dst best (Umeyama)."""
    ms, md = src.mean(0), dst.mean(0)
    a, b = src - ms, dst - md
    u, s, vt = np.linalg.svd(b.T @ a / len(src))
    d = np.array([1.0, np.sign(np.linalg.det(u) * np.linalg.det(vt))])
    turn = u @ np.diag(d) @ vt
    scale = (s * d).sum() / (a**2).sum() * len(src)
    return np.hstack([scale * turn, (md - scale * turn @ ms)[:, None]])


def face(picture, points):
    """The face as SFace takes it: 112 px, laid on its five points."""
    m = similarity(ALIGNED, points[FIVE])  # from the square to the picture, as PIL's transform wants it
    return np.asarray(picture.transform((112, 112), Image.AFFINE, m.reshape(-1).tolist(), Image.BICUBIC), np.float32)


def lab(c):
    """CIE Lab (D65) of a linear RGB colour."""
    m = np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]])
    t = m @ np.asarray(c, float) / np.array([0.9505, 1.0, 1.089])
    f = np.where(t > 0.008856, np.cbrt(t), 7.787 * t + 16.0 / 116.0)
    return np.array([116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])])


def inside(photo, cells):
    """The cells of the segmenter's grid (cells a side) that the photo covers. Its square goes on, black, past the edges of a photo
    taken from near: the segmenter sees hair there, and a head made whole has some."""
    block = photo.size[0] // cells
    light = np.asarray(photo).max(-1)[: block * cells, : block * cells]
    lit = light.reshape(cells, block, cells, block).max((1, 3)) > 6
    rows, columns = np.where(lit.mean(1) > 0.3)[0], np.where(lit.mean(0) > 0.3)[0]
    out = np.zeros_like(lit)
    if len(rows) and len(columns):
        out[rows[0] : rows[-1] + 1, columns[0] : columns[-1] + 1] = True
    return out


def read(folder, session):
    """Per name: { "own" (its features, photo and made), the gaps by part, the overlaps, the colours } of one run."""
    seen = {}
    for path in sorted(glob.glob(os.path.join(folder, "seen_*.json"))):
        seen.update(json.load(open(path)))
    out = {}
    for name, one in sorted(seen.items()):
        if not one["photo"] or not one["made"]:
            continue
        p, m = (np.array(one[k]["points"]) for k in ("photo", "made"))
        features = []
        for kind, points in (("photo", p), ("made", m)):
            picture = Image.open(os.path.join(folder, "%s_%s.png" % (name, kind))).convert("RGB")
            tile = face(picture, points)
            both = np.stack([tile, tile[:, ::-1]]).transpose(0, 3, 1, 2)
            f = session.run(None, {session.get_inputs()[0].name: both.astype(np.float32)[:1]})[0]
            g = session.run(None, {session.get_inputs()[0].name: both.astype(np.float32)[1:].copy()})[0]
            f = (f + g).reshape(-1)
            features.append(f / np.linalg.norm(f))
        a = similarity(m[LAID_BY], p[LAID_BY])
        laid = m @ a[:, :2].T + a[:, 2]
        apart = np.linalg.norm(p[468] - p[473])
        gaps = {k: 100 * np.linalg.norm(laid[i] - p[i], axis=1).mean() / apart for k, i in PARTS.items()}
        cp, cm = (np.array(one[k]["classes"]) for k in ("photo", "made"))
        covered = inside(Image.open(os.path.join(folder, "%s_photo.png" % name)).convert("RGB"), int(round(len(cp) ** 0.5))).reshape(-1)
        cp, cm = cp[covered], cm[covered]
        over = {}
        for k, c in (("hair", HAIR), ("skin", FACE_SKIN)):
            both, any_ = ((cp == c) & (cm == c)).sum(), ((cp == c) | (cm == c)).sum()
            over[k] = both / max(any_, 1)
        colours = {}
        for k in ("skin", "hair", "lips"):
            if k in one["photo"]["colours"] and k in one["made"]["colours"]:
                colours[k] = (lab(one["photo"]["colours"][k]), lab(one["made"]["colours"][k]))
        out[name] = {"photo": features[0], "made": features[1], "gaps": gaps, "over": over, "colours": colours,
                     "female": one["female"], "years": one["years"], "ms": one.get("ms", 0)}
    return out


def told(run):
    """What a run gives, printed; its names' own likeness and rank."""
    names = list(run)
    photos, made = (np.stack([run[n][k] for n in names]) for k in ("photo", "made"))
    like = made @ photos.T
    own = np.diag(like)
    rank = (like > own[:, None]).sum(1) + 1
    others = like[~np.eye(len(names), dtype=bool)]
    print("%d characters: own %.3f (others' %.3f), first %.0f %%, rank %.1f in the middle, %.1f on average"
          % (len(names), own.mean(), others.mean(), 100 * (rank == 1).mean(), np.median(rank), rank.mean()))
    # The same after what every character shares is taken away (a render is a render): what is left is who it is.
    c, q = made - made.mean(0), photos - photos.mean(0)
    c, q = c / np.linalg.norm(c, axis=1, keepdims=True), q / np.linalg.norm(q, axis=1, keepdims=True)
    like = c @ q.T
    rank2 = (like > np.diag(like)[:, None]).sum(1) + 1
    print("   without what they share: own %.3f, first %.0f %%, among the 5 first %.0f %%, rank %.1f on average"
          % (np.diag(like).mean(), 100 * (rank2 == 1).mean(), 100 * (rank2 <= 5).mean(), rank2.mean()))
    print("   off (hundredths of the eyes' distance): " + ", ".join(
        "%s %.1f" % (k, np.mean([run[n]["gaps"][k] for n in names])) for k in PARTS))
    print("   over each other: " + ", ".join("%s %.2f" % (k, np.mean([run[n]["over"][k] for n in names])) for k in ("hair", "skin")))
    for k in ("skin", "hair", "lips"):
        d = np.array([run[n]["colours"][k][1] - run[n]["colours"][k][0] for n in names if k in run[n]["colours"]])
        if len(d):
            print("   %s: made less photo L %+.1f a %+.1f b %+.1f; off by %.1f" % (k, *d.mean(0), np.linalg.norm(d, axis=1).mean()))
    return {n: (float(np.diag(like)[i]), int(rank2[i])) for i, n in enumerate(names)}


def sheet(folders, names, scores, path, front):
    """A sheet: per person the photo, then the character of each run, its likeness and rank under it."""
    kinds = [("photo", folders[-1])] + [("made", f) for f in folders] + ([("front", folders[-1])] if front else [])
    tile, per_row = 220, max(1, 1760 // (220 * len(kinds)))
    rows = (len(names) + per_row - 1) // per_row
    out = Image.new("RGB", (per_row * (tile * len(kinds) + 8), rows * (tile + 18)), (24, 24, 26))
    draw, font = ImageDraw.Draw(out), ImageFont.load_default()
    for i, n in enumerate(names):
        x0, y0 = (i % per_row) * (tile * len(kinds) + 8), (i // per_row) * (tile + 18)
        for k, (kind, folder) in enumerate(kinds):
            picture = Image.open(os.path.join(folder, "%s_%s.png" % (n, kind))).convert("RGB")
            w = picture.size[0]
            cut, top = int(0.12 * w), int(0.06 * w)
            square = picture.crop((cut, top, w - cut, w - 2 * cut + top)).resize((tile, tile), Image.LANCZOS)
            out.paste(square, (x0 + k * tile, y0 + 16))
        draw.text((x0 + 2, y0 + 2), "%s  %s" % (n, "  ".join("%.2f (%d)" % s[n] for s in scores if n in s)), (220, 220, 220), font=font)
    out.save(path, quality=88)
    print(path, out.size)


def main():
    """Reads the command line and tells."""
    parser = argparse.ArgumentParser()
    parser.add_argument("folders", nargs="+")
    parser.add_argument("--sface", default=os.path.expanduser("~/datasets/models_offline/sface/sface.onnx"))
    parser.add_argument("--sheet")
    parser.add_argument("--front", action="store_true")
    parser.add_argument("--of", type=int, default=0, help="which part of the sheet, 24 people each")
    args = parser.parse_args()
    import onnxruntime

    options = onnxruntime.SessionOptions()
    options.intra_op_num_threads = 4
    options.log_severity_level = 3
    session = onnxruntime.InferenceSession(args.sface, options, providers=["CPUExecutionProvider"])
    scores, runs = [], []
    for folder in reversed(args.folders):
        print(folder)
        runs.append(read(folder, session))
        scores.append(told(runs[-1]))
    if args.sheet:
        names = [n for n in runs[-1] if all(n in r for r in runs)][24 * args.of:24 * args.of + 24]
        sheet(list(reversed(args.folders)), names, scores, args.sheet, args.front)


if __name__ == "__main__":
    main()
