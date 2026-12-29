#!/usr/bin/env python3
"""How many lines a face has in each zone, how long they are, and which faces have them: of people, by age, and of ours.

    python lines_stats.py crops <FFHQ-Wrinkle masks dir> <labels.npz> <FFHQ dir> <traced.npz>     # people's, traced by hand
    python lines_stats.py crops --pictures=<tsv> <drawn.npz>                                       # any others, for lines_train.py --trace
    python lines_stats.py count <traced.npz> [<ours.npz> ...] [--rest]                             # the tables, one per file
    python lines_stats.py where <traced.npz> [<ours.npz> ...]                                      # where those under the eyes run
    python lines_stats.py hue <traced.npz> [<ours.npz> ...]                                        # what colour they are

What make_face_lines.py's layouts and ComplexionMaps.LINES_* are set on. The .tsv: "<path>\\t<female 0|1>\\t<years>" lines.
Every face is laid upright at 3.2 px a millimetre (480 x 608), its lines there traced by hand or by the network of lines_train.py; then
each line is told from the others, thinned to its middle, and put in the zone most of it is in, all by the face's landmarks. A stroke
under 4 mm counts for nothing. --rest: the faces that do not smile alone (a smile folds the cheeks and the eyes' corners).

FFHQ-Wrinkle (Moon et al. 2024): 1 000 photos of FFHQ whose lines were traced by hand, CC BY-NC-SA 4.0. Statistics alone leave this machine.
"""
import argparse
import glob
import os
import sys
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

CROP_WIDE, HIGH, PX = 480, 608, 3.2
PUPILS_MM = 63.0
IRISES = (468, 473)
AGES = ((18, 28), (28, 38), (38, 48), (48, 80))
LEAST_MM = 4.0
# How sure of a line a pixel must be, 0..1.
SURE = 0.35
ZONES = ("forehead", "frown", "crow's feet", "under the eyes", "nose to mouth", "mouth's corner", "cheek", "chin")
# What a line's darkness is told between: blurs, mm.
FINE, WIDE = (0.4, 1.6), (1.0, 4.0)
LIGHT = (0.2126, 0.7152, 0.0722)
CODES = np.arange(256) / 255.0
LINEAR = np.where(CODES <= 0.04045, CODES / 12.92, ((CODES + 0.055) / 1.055) ** 2.4)
# The lower lids' edges, from the outer corner to the inner one, the fifth under the pupil (MediaPipe's landmarks).
LOWER_LIDS = ((33, 7, 163, 144, 145, 153, 154, 155, 133), (263, 249, 390, 373, 374, 380, 381, 382, 362))
# At rest: the mouth no wider than this over the pupils' distance (two people in five of FFHQ's), and shut.
REST_WIDE, REST_OPEN = 0.93, 0.06


def place(points):
    """What lays a face upright, its eyes' middle 0.37 down (2 x 3)."""
    left, right = points[IRISES[0]], points[IRISES[1]]
    apart = np.linalg.norm(right - left)
    c, s = (right - left) / apart * (PX * PUPILS_MM / apart)
    turn = np.array([[c, s], [-s, c]])
    return np.c_[turn, np.array([CROP_WIDE / 2, 0.37 * HIGH]) - turn @ ((left + right) / 2)]


def laid(picture, points, mask=None):
    """The face at PX to the millimetre, its landmarks there, and its mask when there is one."""
    at = place(points)
    way = cv2.INTER_AREA if abs(at[0, 0]) < 1 else cv2.INTER_CUBIC
    face = cv2.warpAffine(picture, at, (CROP_WIDE, HIGH), flags=way, borderMode=cv2.BORDER_REPLICATE)
    lines = None if mask is None else cv2.warpAffine(mask, at, (CROP_WIDE, HIGH), flags=cv2.INTER_AREA)
    return face, (points @ at[:, :2].T + at[:, 2]).astype(np.float32), lines


def smiles(points):
    """Whether the face smiles or speaks."""
    apart = np.linalg.norm(points[IRISES[0]] - points[IRISES[1]])
    return (np.linalg.norm(points[61] - points[291]) / apart > REST_WIDE) or (np.linalg.norm(points[13] - points[14]) / apart > REST_OPEN)


def zone_map(points):
    """Which zone each pixel is in (-1 = none), from the landmarks."""
    y, x = np.mgrid[0:HIGH, 0:CROP_WIDE].astype(np.float32)
    mm = np.linalg.norm(points[IRISES[0]] - points[IRISES[1]]) / PUPILS_MM
    middle = (points[IRISES[0]] + points[IRISES[1]]) / 2
    a, v = (x - middle[0]) / mm, (y - middle[1]) / mm  # mm from the eyes' middle, across (left < 0) and down
    outer = [abs(points[k][0] - middle[0]) / mm for k in (33, 263)]
    outer = np.where(a < 0, outer[0], outer[1])
    corner = [points[k] for k in (61, 291)]
    corner_x = np.where(a < 0, abs(corner[0][0] - middle[0]), abs(corner[1][0] - middle[0])) / mm
    corner_y = np.where(a < 0, corner[0][1] - middle[1], corner[1][1] - middle[1]) / mm
    wing = [points[k] for k in (129, 358)]
    wing_x = np.where(a < 0, abs(wing[0][0] - middle[0]), abs(wing[1][0] - middle[0])) / mm
    wing_y = np.where(a < 0, wing[0][1] - middle[1], wing[1][1] - middle[1]) / mm
    brow_y = np.where(a < 0, points[105][1] - middle[1], points[334][1] - middle[1]) / mm
    lip = (points[17][1] - middle[1]) / mm
    a = np.abs(a)
    out = np.full((HIGH, CROP_WIDE), -1, np.int8)
    down = np.clip((v - wing_y) / np.maximum(corner_y - wing_y, 1.0), 0.0, 1.5)
    fold = wing_x + (corner_x + 6.0 - wing_x) * down  # where the fold beside the mouth runs, give or take 8 mm
    out[(v > 6.0) & (a > 12.0) & (v < 25.0) & (a < outer)] = 3
    out[(v > 16.0) & (v < corner_y + 28.0) & (a > fold + 8.0)] = 6
    out[(v > wing_y - 9.0) & (v <= corner_y) & (np.abs(a - fold) <= 8.0)] = 4
    out[(v > corner_y) & (v < corner_y + 28.0) & (a > corner_x - 9.0) & (a <= corner_x + 12.0)] = 5
    out[(v > lip) & (v < lip + 22.0) & (a <= corner_x - 9.0)] = 7
    out[(a > outer - 1.0) & (v > -14.0) & (v < 24.0)] = 2
    out[v < brow_y - 2.0] = 0
    out[(a < 12.0) & (v > -30.0) & (v < 10.0)] = 1
    return out


def pieces(lines, points):
    """The strokes of a face's lines (h x w, 0..1): which one each pixel of their middles is of (0: none), and per stroke the zone it is in
    (-1: none, or too short to count) and its length, mm."""
    middle = cv2.ximgproc.thinning(((lines > SURE) * 255).astype(np.uint8))
    count, which = cv2.connectedComponents(middle, connectivity=8)
    zones, on = zone_map(points), middle > 0
    # The length along it: a step to a neighbour beside is 1, to one across the corner 1.41 (less what the corner counts twice).
    beside = np.zeros(count)
    np.add.at(beside, which[:, 1:][on[:, 1:] & on[:, :-1]], 1.0)
    np.add.at(beside, which[1:][on[1:] & on[:-1]], 1.0)
    np.add.at(beside, which[1:, 1:][on[1:, 1:] & on[:-1, :-1] & ~on[1:, :-1] & ~on[:-1, 1:]], 1.414)
    np.add.at(beside, which[1:, :-1][on[1:, :-1] & on[:-1, 1:] & ~on[1:, 1:] & ~on[:-1, :-1]], 1.414)
    in_zone = np.zeros((count, len(ZONES)))
    known = on & (zones >= 0)
    np.add.at(in_zone, (which[known], zones[known]), 1.0)
    counts = (beside / PX >= LEAST_MM) & in_zone.any(1)
    counts[0] = False
    return which, np.where(counts, in_zone.argmax(1), -1), beside / PX


def strokes(lines, points):
    """[(zone, length mm)] of the lines (h x w, 0..1) of a face."""
    _, zone, length = pieces(lines, points)
    return [(int(z), n) for z, n in zip(zone, length) if z >= 0]


def inked(face, lines, points):
    """Per zone: how many strokes, their mm in all, and those mm times how much darker the line is than the skin beside it (ln of the
    light): FINE, under 0.4 mm against 1.6 around it, and WIDE, 1 against 4: a fold's shade. What a line's depth is told by: long and
    faint, or short and dark, it is as much ink."""
    which, zone, length = pieces(lines, points)
    light = np.log(np.maximum((LINEAR[face[:, :, ::-1]] @ LIGHT).astype(np.float32), 2e-3))
    soft = {mm: cv2.GaussianBlur(light, (0, 0), mm * PX) for pair in (FINE, WIDE) for mm in pair}
    out = np.zeros((len(ZONES), 4))
    for k in np.nonzero(zone >= 0)[0]:
        on = which == k
        dark = [(soft[wide] - soft[thin])[on].mean() for thin, wide in (FINE, WIDE)]
        out[zone[k]] += (1.0, length[k], length[k] * dark[0], length[k] * dark[1])
    return out


def bare(face, points):
    """How much of the forehead shows, 0..1: the share of its zone coloured as the cheeks are, give or take a shade (not hair, nor a hat)."""
    seen = np.log(np.maximum(cv2.GaussianBlur(LINEAR[face[:, :, ::-1]].astype(np.float32), (0, 0), 1.5), 2e-3))
    told = np.stack([seen[..., 1], seen[..., 0] - seen[..., 1], seen[..., 1] - seen[..., 2]], -1)
    y, x = np.mgrid[0:HIGH, 0:CROP_WIDE]
    cheeks = np.zeros((HIGH, CROP_WIDE), dtype=bool)
    for k in (205, 425):
        cheeks |= (x - points[k, 0]) ** 2 + (y - points[k, 1]) ** 2 < (8.0 * PX) ** 2
    off = np.abs(told - np.median(told[cheeks], 0))
    there = zone_map(points) == 0
    return float(((off < (0.9, 0.3, 0.45)).all(-1) & there).sum() / max(there.sum(), 1))


def told(path, rest):
    """A file's table: by zone and age, the share of the faces with a line, how many and how long, and how much in all."""
    data = np.load(path)
    lines, points, years = data["mask"], data["lm"], data["years"]
    keep = np.array([not (rest and smiles(p)) for p in points])
    faces = [strokes(m.astype(np.float32) / 255.0, p) if k else [] for m, p, k in zip(lines, points, keep)]
    print("%s: %d faces" % (os.path.basename(path), keep.sum()))
    print("%-16s" % "" + " | ".join("%-31s" % ("%d to %d (%d)" % (a, b, (keep & (years >= a) & (years < b)).sum())) for a, b in AGES))
    print("%-16s" % "" + " | ".join("%-31s" % "have it  strokes  mm      in all" for _ in AGES))
    out = np.zeros((len(ZONES), len(AGES), 4))
    for z, name in enumerate(ZONES):
        cells = []
        for k, (a, b) in enumerate(AGES):
            of_age = [[n for y, n in f if y == z] for f, y0, ok in zip(faces, years, keep) if ok and a <= y0 < b]
            have = [f for f in of_age if f]
            each = [n for f in have for n in f]
            row = (len(have) / max(len(of_age), 1), np.mean([len(f) for f in have]) if have else 0, np.median(each) if each else 0,
                   np.median([sum(f) for f in have]) if have else 0)
            out[z, k] = row
            cells.append("%4.0f %%   %4.1f   %4.0f      %4.0f   " % (100 * row[0], *row[1:]))
        print("%-16s" % name + " | ".join(cells))
    return out


def where(path):
    """The lines under the eyes: how far under the lower lid each is (its edge by the landmarks), how long, from where to where outwards of
    the pupil's middle, and how dark beside the longest of its eye."""
    data = np.load(path)
    rows = []
    for number, (face, mask, points, years) in enumerate(zip(data["img"], data["mask"], data["lm"], data["years"])):
        which, zone, length = pieces(mask.astype(np.float32) / 255.0, points)
        light = np.log(np.maximum((LINEAR[face[:, :, ::-1]] @ LIGHT).astype(np.float32), 2e-3))
        darker = cv2.GaussianBlur(light, (0, 0), FINE[1] * PX) - cv2.GaussianBlur(light, (0, 0), FINE[0] * PX)
        for side, lid in enumerate(LOWER_LIDS):
            out = -1.0 if side == 0 else 1.0
            edge = (points[list(lid)] - points[lid[4]]) / PX * (out, 1.0)
            edge = edge[np.argsort(edge[:, 0])]
            for k in np.nonzero((zone == 3) | (zone == 2))[0]:
                y, x = np.nonzero(which == k)
                across, down = (x - points[lid[4]][0]) / PX * out, (y - points[lid[4]][1]) / PX
                under = down - np.interp(across, edge[:, 0], edge[:, 1])
                if np.median(across) > -14.0 and across.min() < 12.0 and np.median(under) > 4.0 and abs(np.median(across)) < 25.0:
                    rows.append((number, side, years, np.median(under), length[k], *np.percentile(across, (3, 97)), darker[y, x].mean()))
    rows = np.array(rows)
    print("%s: %d lines under the eyes of %d faces" % (os.path.basename(path), len(rows), len(data["img"])))
    for young, old in ((18, 35), (35, 50), (50, 90)):
        aged = rows[(rows[:, 2] >= young) & (rows[:, 2] < old)]
        eyes = {}
        for row in aged:
            eyes.setdefault((row[0], row[1]), []).append(row)
        if not eyes:
            continue
        longest = np.array([max(eye, key=lambda one: one[4]) for eye in eyes.values()])
        lower = np.array([(one[3] - first[3], one[4], one[7] / first[7]) for eye, first in zip(eyes.values(), longest) for one in eye
                          if one[3] > first[3] + 1.0 and first[7] > 0.02] or [(np.nan,) * 3])
        print("  %d to %d: %.1f an eye that has one; the longest %.1f mm under the lid, %.0f mm long, from %.0f to %.0f mm outwards; one under "
              "it on %.0f %% of those eyes, %.1f mm lower, %.0f mm long, %.2f times as dark; lower than 16 mm: %.0f %% of all" % (
                  young, old, len(aged) / len(eyes), *np.median(longest[:, 3:7], 0), 100.0 * np.isfinite(lower[:, 0]).sum() / len(eyes),
                  *np.median(lower, 0), 100.0 * (aged[:, 3] > 16.0).mean()))


def coloured(job):
    """Per line of a face: its zone, its length, and how much darker than the skin beside it it is in red, in green and in blue (ln)."""
    face, mask, points = job
    which, zone, length = pieces(mask.astype(np.float32) / 255.0, points)
    light = np.log(np.maximum(LINEAR[face[:, :, ::-1]].astype(np.float32), 2e-3))
    darker = cv2.GaussianBlur(light, (0, 0), FINE[1] * PX) - cv2.GaussianBlur(light, (0, 0), FINE[0] * PX)
    return [(zone[k], length[k], *darker[which == k].mean(0)) for k in np.nonzero(zone >= 0)[0]]


def hue(path):
    """What of each colour a line takes: how much darker it is in green, and that in red and in blue over it, longer ones counting for more."""
    data = np.load(path)
    with ProcessPoolExecutor(3) as pool:
        rows = np.array([row for face in pool.map(coloured, zip(data["img"], data["mask"], data["lm"]), chunksize=8) for row in face])
    print("%s: %d lines of %d faces" % (os.path.basename(path), len(rows), len(data["img"])))
    for z, name in enumerate(ZONES):
        of_zone = rows[rows[:, 0] == z]
        if len(of_zone) >= 8:
            red, green, blue = np.average(of_zone[:, 2:], axis=0, weights=of_zone[:, 1])
            print("  %-16s %4d lines, %.3f darker (green); of the red %.2f of it, of the blue %.2f" % (name, len(of_zone), green, red / green, blue / green))


def cropped(job):
    path, mask, points, female, years = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    if points is None:
        return None
    face, there, lines = laid(picture, points * (picture.shape[1], picture.shape[0]), mask if mask is None else cv2.imread(mask, 0))
    return os.path.splitext(os.path.basename(path))[0], face, there, lines, female, years


def crops(args):
    jobs = []
    if args.pictures:
        import mediapipe as mp
        import skin_patches
        marks = skin_patches.landmarker()
        with open(args.pictures, encoding="utf-8") as listed:
            for line in listed:
                path, female, years = line.rstrip("\n").split("\t")[:3]
                seen = cv2.imread(path)
                found = marks.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(seen, cv2.COLOR_BGR2RGB))).face_landmarks
                if found:
                    jobs.append((path, None, np.array([(q.x, q.y) for q in found[0]]), int(female), float(years)))
        out = args.files[0]
    else:
        masks, labels, photos, out = args.files
        data = np.load(labels, allow_pickle=True)
        at = {k: i for i, k in enumerate(data["ids"].tolist())}
        who, points = data["y"], data["points"]
        for mask in sorted(glob.glob(os.path.join(masks, "*.png"))):
            name = os.path.splitext(os.path.basename(mask))[0]
            path = os.path.join(photos, "%05d" % (int(name) // 1000 * 1000), name + ".png")
            if name in at and os.path.exists(path):
                k = at[name]
                jobs.append((path, mask, points[k, :, :2], int(who[k, 0] < 0.5), float(who[k, 1])))
    with ProcessPoolExecutor(3) as pool:
        made = [m for m in pool.map(cropped, jobs, chunksize=16) if m is not None]
    kept = {"ids": np.array([m[0] for m in made]), "img": np.stack([m[1] for m in made]), "lm": np.stack([m[2] for m in made]),
            "female": np.array([m[4] for m in made]), "years": np.array([m[5] for m in made])}
    if made and made[0][3] is not None:
        kept["mask"] = np.stack([m[3] for m in made])
    np.savez(out, **kept)
    print("%d faces -> %s" % (len(made), out))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("what", choices=("crops", "count", "where", "hue"))
    parser.add_argument("files", nargs="+")
    parser.add_argument("--pictures")
    parser.add_argument("--rest", action="store_true")
    args = parser.parse_args()
    if args.what == "crops":
        crops(args)
        return
    for path in args.files:
        if args.what == "count":
            told(path, args.rest)
        else:
            {"where": where, "hue": hue}[args.what](path)


if __name__ == "__main__":
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    main()
