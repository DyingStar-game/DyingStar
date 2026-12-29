#!/usr/bin/env python3
"""The dimples of chins, people's and ours, seen the same way: what human_skin_cleft.gdshaderinc is drawn from, and what a photo's is read by.

    python lines_read.py chins <labels.npz> <FFHQ dir> <chins.npz>       # people's, their kinds told by eye (chins_told.json)
    python cleft_measure.py <chins.npz> [<ours.tsv>] [--sheet=<out.jpg>]

ours.tsv: "<picture>\\t<depth>\\t<seed, 0..1>" lines, our heads drawn with a dimple (skin_detail.z and skin_marks.z of the head's skin).
Printed, by kind: how dark the dimple is (ln of the lightness, under the lighter of what is 2.9 mm either side of it), how far under the
middle of the chin's landmarks (mm), and the mean shade across it, each laid on its own middle. Then, of ours, how dark a depth shows: what
depth() turns a photo's darkness back with. --sheet: some of ours over some of theirs, kind by kind.

207 of 1 450 chins looked at have a plain one (2026-12-28; in 16,000 beardless adults of FFHQ about one in fifty): a pit 58, a groove 63 (a
third of them forked), a notch low down 86. On their mean a pit is half as dark 3 mm aside of its middle, a groove 2 and a notch 4, both
wider to their bottom. Drawn from what one imagines, ours were too high by 3 to 5 mm and looked like navels.
"""
import argparse
import sys

import cv2
import numpy as np

PX, WIDE, HIGH = 4.0, 160, 144
PUPILS_MM = 63.0
# The chin's landmarks, whose middle is MIDDLE of the way down the picture.
CHIN, MIDDLE = (199, 200, 175), 0.45
CODES = np.arange(256) / 255.0
LINEAR = np.where(CODES <= 0.04045, CODES / 12.92, ((CODES + 0.055) / 1.055) ** 2.4).astype(np.float32)
LIGHT = np.float32([0.2126, 0.7152, 0.0722])
KINDS = ("groove", "notch", "pit")  # the shader's order
OF_LETTER = {"y": 0, "g": 0, "l": 1, "p": 2}
# Where the shader puts the middle of each (mm under the landmarks'), how far either way it goes, and up to where each kind is picked.
MIDDLES, REACH, PICKED = (2.3, 5.7, 1.7), 3.0, (0.3, 0.72)
# How dark a depth shows: NONE + RISE x depth ^ BEND, by kind.
NONE, RISE, BEND = 0.03, (0.30, 0.34, 0.31), (1.0, 1.3, 1.7)


def chin(picture, points):
    """The chin of a face (its landmarks in pixels), level with its eyes, PX to the millimetre; as the picture is coded."""
    across = points[473] - points[468]
    apart = np.linalg.norm(across)
    c, s = across / apart * (PX * PUPILS_MM / apart)
    turn = np.array([[c, s], [-s, c]])
    at = np.c_[turn, np.array([WIDE / 2, HIGH * MIDDLE]) - turn @ points[list(CHIN)].mean(0)]
    way = cv2.INTER_AREA if np.hypot(c, s) < 1 else cv2.INTER_CUBIC
    return cv2.warpAffine(picture, at, (WIDE, HIGH), flags=way, borderMode=cv2.BORDER_REPLICATE)


def lightness(crop):
    return cv2.GaussianBlur(np.log(np.maximum(LINEAR[crop[:, :, ::-1]] @ LIGHT, 2e-3)), (0, 0), 1.6)


def dip(crop):
    """The darkest groove about the chin's middle: how dark (ln), how far down and to the right of the landmarks' middle (mm)."""
    band = cv2.blur(cv2.boxFilter(lightness(crop), -1, (1, int(5 * PX))), (int(1.8 * PX), 1))
    aside = int(2.9 * PX)
    under = np.minimum(np.roll(band, aside, 1), np.roll(band, -aside, 1)) - band
    top, left = int(0.22 * HIGH), int(WIDE / 2 - 4 * PX)
    there = under[top:int(0.86 * HIGH), left:int(WIDE / 2 + 4 * PX)]
    row, column = np.unravel_index(there.argmax(), there.shape)
    return there.max(), (row + top - HIGH * MIDDLE) / PX, (column + left - WIDE / 2) / PX


def depth(dark, kind):
    """How deep (Chin_ChinCleft) one of ours of that kind would show as dark."""
    return np.clip(np.maximum(np.asarray(dark) - NONE, 0.0) / np.array(RISE)[kind], 0.0, 2.0) ** (1.0 / np.array(BEND)[kind])


def height(down, kind):
    """Where between the lowest and the highest of its kind it is, 0 (up) .. 1, as the shader has it."""
    return np.clip(0.5 + (np.asarray(down) - np.array(MIDDLES)[kind]) / (2.0 * REACH), 0.0, 1.0)


def laid(crops, dips):
    """The mean shade of dimples, each on its own middle, less that of the skin 10 mm either side: 24 x 24 mm."""
    side, each = int(24 * PX), []
    for crop, (_, down, right) in zip(crops, dips):
        at = np.float32([[1, 0, side / 2 - (right * PX + WIDE / 2)], [0, 1, side / 2 - (down * PX + HIGH * MIDDLE)]])
        shade = cv2.warpAffine(lightness(crop), at, (side, side), borderMode=cv2.BORDER_REPLICATE)
        shade = (shade + shade[:, ::-1]) / 2
        each.append(shade - shade[int(10 * PX):int(14 * PX), int(2 * PX)].mean())
    return np.median(each, 0)


def told(name, crops, dips):
    mean = laid(crops, dips)
    row = lambda y: " ".join("%+.2f" % mean[int((12 + y) * PX) - 3:int((12 + y) * PX) + 4, int((12 + x) * PX) - 1:int((12 + x) * PX) + 2].mean()  # noqa: E731
                             for x in (0, 1, 2, 3, 4, 6, 8))
    print("%-16s (%3d) dark %.2f %.2f %.2f, down %+.1f %+.1f %+.1f mm | 0 to 8 mm aside, at its middle %s, 4 mm under %s" % (
        name, len(crops), *np.quantile(dips[:, 0], (0.1, 0.5, 0.9)), *np.quantile(dips[:, 1], (0.1, 0.5, 0.9)), row(0), row(4)))


def drawn(path):
    """Our chins, their dips, and the depth and kind each was drawn with."""
    import mediapipe as mp

    import skin_patches

    marks, crops, asked = skin_patches.landmarker(), [], []
    for line in open(path, encoding="utf-8"):
        file, deep, seed = line.rstrip("\n").split("\t")[:3]
        picture = cv2.imread(file)[:, :, :3]
        found = marks.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(picture, cv2.COLOR_BGR2RGB))).face_landmarks
        if found:
            crops.append(chin(picture, np.array([(q.x * picture.shape[1], q.y * picture.shape[0]) for q in found[0]])))
            pick = float(seed) * 29.31 % 1.0
            asked.append((float(deep), sum(pick >= p for p in PICKED), float(seed) * 17.93 % 1.0))
    return np.array(crops), np.array([dip(c) for c in crops]), np.array(asked)


def shown(crop, text):
    level = crop[20:120, 30:130].mean()
    out = np.clip(crop.astype(np.float32) * 150.0 / max(level, 20.0), 0, 255).astype(np.uint8)
    cv2.putText(out, text, (3, 13), 0, 0.4, (0, 0, 0), 2)
    cv2.putText(out, text, (3, 13), 0, 0.4, (255, 255, 255), 1)
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("chins")
    parser.add_argument("ours", nargs="?")
    parser.add_argument("--sheet")
    args = parser.parse_args()
    theirs = np.load(args.chins)
    kind = np.array([OF_LETTER.get(str(k), -1) for k in theirs["kind"]])
    for k, name in enumerate(KINDS):
        told("their " + name, theirs["img"][kind == k], theirs["dip"][kind == k])
    told("none", theirs["img"][theirs["kind"] == "0"], theirs["dip"][theirs["kind"] == "0"])
    if not args.ours:
        return
    crops, dips, asked = drawn(args.ours)
    rows, rng = [], np.random.default_rng(3)
    for k, name in enumerate(KINDS):
        mine = (asked[:, 1] == k) & (asked[:, 0] > 0.5)
        told("our " + name, crops[mine], dips[mine])
        if args.sheet:
            for some, of in ((np.nonzero(mine)[0], crops), (np.nonzero(kind == k)[0], theirs["img"])):
                some = rng.choice(some, min(9, len(some)), replace=False)
                text = ["%.2f" % asked[i, 0] if of is crops else str(theirs["index"][i]) for i in some]
                rows.append(np.hstack([shown(of[i], t) for i, t in zip(some, text)] + [np.zeros((HIGH, WIDE, 3), np.uint8)] * (9 - len(some))))
    print("how dark a depth shows: none %.3f; " % np.median(dips[asked[:, 0] == 0, 0]) + "; ".join("%s %s" % (name, " ".join(
        "%.1f: %.2f" % (at, np.median(dips[near, 0])) for at in (0.2, 0.4, 0.6, 0.8, 1.0)
        for near in ((asked[:, 1] == k) & (np.abs(asked[:, 0] - at) < 0.1),) if near.sum() > 2)) for k, name in enumerate(KINDS)))
    if args.sheet:
        cv2.imwrite(args.sheet, np.vstack(rows), [cv2.IMWRITE_JPEG_QUALITY, 92])


if __name__ == "__main__":
    sys.exit(main())
