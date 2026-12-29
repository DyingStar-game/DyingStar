#!/usr/bin/env python3
"""What colour eyebrows are, on photos and on our people: CharacterAppearance.BROW_HUE.

    python brow_hue.py photos <labels.npz> <FFHQ dir>          # people's, by the colour of their hair
    python brow_hue.py drawn <landmarks.npz> [<name part>]     # ours: landmarks.py's of pictures of them, one a line

A photo's light colours a brow and the skin beside it alike, so a brow is told by its hue over the skin's: the logarithms of its red over
its green and of its green over its blue, less the skin's, and by how light it is over it. At three places of each brow, the darkest third
of a cut across it, and the skin over it.

2 500 people of FFHQ's from the front (2026-12-28), where a brow is 0.4 to 0.5 times as light as the skin: over it, those of fair people are
at +0.19 and +0.10, of brown-haired ones at +0.14 and +0.03, of black-haired ones at -0.04 and -0.12. Coloured as our heads of hair, ours
were at 0.00 and +0.24 (fair), +0.18 and +0.14 (brown). Of what is changed of the pigment, all shows on a fair brow, a quarter on a dark one.
"""
import argparse
import os
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

LUMA = np.array([0.2126, 0.7152, 0.0722])
# The upper and the lower edge of each brow at three places, from its head to its tail (MediaPipe's landmarks).
PLACES = ((66, 65), (105, 52), (63, 53), (296, 295), (334, 282), (293, 283))
PUPILS = (468, 473)
HAIR = {2: "blond", 1: "brown", 0: "black", 4: "red"}  # the columns of the labels' hair colours
LIGHTS = (-0.25, -0.45, -0.7, -1.0, -1.4, -1.9, -3.0)
MOST = 420          # people of each colour and sex
LEAST_WIDE = 190.0  # px between the pupils
cv2.setNumThreads(1)


def told(picture, points):
    """[ln light, ln r/g, ln g/b] of the brows over the skin above them (the median of the places); None when too few are seen."""
    coded = picture[..., ::-1].astype(np.float32) / 255.0
    light = np.where(coded <= 0.04045, coded / 12.92, ((coded + 0.055) / 1.055) ** 2.4)
    apart = np.linalg.norm(points[PUPILS[0]] - points[PUPILS[1]])
    light = cv2.GaussianBlur(light, (0, 0), max(0.006 * apart, 0.6))
    out = []
    for upper, lower in PLACES:
        up = (points[upper] - points[lower]) / np.linalg.norm(points[upper] - points[lower])
        way = np.arange(-0.09, 0.2, 0.005) * apart
        at = ((points[upper] + points[lower]) / 2 + way[:, None] * up).astype(np.float32)
        cut = cv2.remap(light, at[:, :1], at[:, 1:], cv2.INTER_LINEAR).reshape(-1, 3)
        across = np.flatnonzero(np.abs(way) < 0.07 * apart)
        darkest = across[np.argsort(cut[across] @ LUMA)[:max(int(len(across) * 0.3), 3)]]
        brow, skin = cut[darkest].mean(0), np.median(cut[way > 0.12 * apart], 0)
        if min(brow.min(), skin.min()) > 0.002:
            hue = np.log(brow) - np.log(skin)
            out.append([np.log(brow @ LUMA / (skin @ LUMA)), hue[0] - hue[1], hue[1] - hue[2]])
    return np.median(out, 0) if len(out) >= 3 else None


def of_file(job):
    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    points = points[:, :2].astype(float) * ((picture.shape[1], picture.shape[0]) if points.max() < 3.0 else 1.0)
    return told(picture, points) if np.linalg.norm(points[PUPILS[0]] - points[PUPILS[1]]) > LEAST_WIDE else None


def photos(labels, folder):
    data = np.load(labels, allow_pickle=True)
    who, points = data["y"], data["points"]
    turned = np.abs((points[:, 1, 0] - points[:, [33, 263], 0].mean(1)) / (points[:, 263, 0] - points[:, 33, 0]))
    clear = (turned < 0.12) & (who[:, 3] < 0.5) & (who[:, 16] < 1) & (who[:, 17] <= 1) & (who[:, 1] > 18)
    dice, colours, jobs, kinds = np.random.default_rng(5), who[:, 4:10], [], []
    for colour in HAIR:
        for man in (False, True):
            k = np.flatnonzero(clear & (colours.argmax(1) == colour) & ((who[:, 0] > 0.8) == man) & (colours[:, colour] > 0.9))
            for i in dice.choice(k, min(len(k), MOST), replace=False):
                name = "%05d" % int(np.ravel(data["ids"][i])[0])
                jobs.append((os.path.join(folder, name[:2] + "000", name + ".png"), points[i]))
                kinds.append(colour)
    with ProcessPoolExecutor(4) as pool:
        read = list(pool.map(of_file, jobs, chunksize=8))
    seen = np.array([r for r in read if r is not None])
    kinds = np.array([k for k, r in zip(kinds, read) if r is not None])
    for colour, name in HAIR.items():
        for lighter, darker in zip(LIGHTS, LIGHTS[1:]):
            here = seen[(kinds == colour) & (seen[:, 0] <= lighter) & (seen[:, 0] > darker)]
            if len(here) > 9:
                print("%-6s %.2f to %.2f as light as the skin, %4d | r/g %+.3f | g/b %+.3f" % (
                    name, np.exp(darker), np.exp(lighter), len(here), *np.median(here[:, 1:], 0)))


def drawn(landmarks, part):
    data = np.load(landmarks, allow_pickle=True)
    for path, points in zip(data["paths"], data["points"]):
        one = of_file((str(path), points)) if part in str(path) else None
        if one is not None:
            print("%-28s %.2f as light as the skin | r/g %+.3f | g/b %+.3f" % (os.path.basename(str(path)), np.exp(one[0]), one[1], one[2]))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("what", choices=("photos", "drawn"))
    parser.add_argument("files", nargs="+")
    args = parser.parse_args()
    if args.what == "photos":
        photos(args.files[0], args.files[1])
    else:
        drawn(args.files[0], args.files[1] if len(args.files) > 1 else "")


if __name__ == "__main__":
    main()
