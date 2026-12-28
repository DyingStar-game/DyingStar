#!/usr/bin/env python3
"""How a face's skin varies from place to place, by the size of the patch: its lightness, its red (ln red/green) and its gold
(ln green/blue), and how red and gold a darker patch is.

    skin_patches.py [--noise] [--groups=<tsv>] [--json=<out>] [--sheet=<out.jpg>] <picture> ...

A photo's grain looks like spots: the strength of our skin's was once set on ordinary photos, and every face came out mottled red.
So: set it on studio photos, or with --noise, which takes off what the finest band holds of white noise (a phone's own smoothing
leaves blotches that no measure tells from skin: such photos say nothing here).

Printed for the forehead and the cheeks, by band (mm): the spread (x1000, ln) of lightness, red and gold, then how much redder and
more golden a patch is for each unit it is darker (a slope: 0 = a grey shade, 1 = as much in colour as in lightness).
--groups: a file of "<group>\\t...\\t<picture>" lines; the medians of each group are printed too.
--sheet: each picture's skin, and under it its colours alone, three times as strong at one lightness.
"""
import argparse
import json
import os
import sys

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as tasks
from mediapipe.tasks.python import vision

MODEL = os.path.expanduser("~/datasets/ffhq/face_landmarker.task")
FOREHEAD = [109, 10, 338, 337, 336, 9, 107, 108]
CHEEKS = ([117, 118, 101, 205, 187, 147, 123, 116], [346, 347, 330, 425, 411, 376, 352, 345])
IRISES = (468, 473)
# Pixels to the millimetre the skin is measured at, and the distance between the pupils (mm) that tells a face's scale.
PX = 3.0
PUPILS_MM = 63.0
# (what is finer than FINEST is taken for noise, with --noise)
FINEST = 0.7
BANDS = ((FINEST, 1.3), (1.3, 2.5), (2.5, 5.0), (5.0, 10.0), (10.0, 20.0))
LUMINANCE = np.array([0.2126, 0.7152, 0.0722], np.float32)
CHANNELS = ("light", "red", "gold")


def linear(image: np.ndarray) -> np.ndarray:
    v = image / 255.0
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def srgb(v: np.ndarray) -> np.ndarray:
    return np.clip(np.where(v <= 0.0031308, v * 12.92, 1.055 * np.maximum(v, 1e-9) ** (1 / 2.4) - 0.055), 0, 1) * 255


def landmarker():
    options = vision.FaceLandmarkerOptions(base_options=tasks.BaseOptions(model_asset_path=MODEL), num_faces=1)
    return vision.FaceLandmarker.create_from_options(options)


def face(path: str, marks):
    """The face of a picture at PX to the millimetre: its linear colours, its landmarks there, the pixels between its pupils."""
    image = cv2.imread(path)
    if image is None:
        raise SystemExit(f"cannot read {path}")
    found = marks.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(image, cv2.COLOR_BGR2RGB))).face_landmarks
    if not found:
        return None
    points = np.array([(q.x * image.shape[1], q.y * image.shape[0]) for q in found[0]])
    apart = np.linalg.norm(points[IRISES[0]] - points[IRISES[1]])
    zoom = PX * PUPILS_MM / apart
    middle = (points[IRISES[0]] + points[IRISES[1]]) / 2
    width, height = int(130 * PX), int(165 * PX)
    place = np.array([[zoom, 0, width / 2 - middle[0] * zoom], [0, zoom, 62 * PX - middle[1] * zoom]])
    colours = linear(image[:, :, ::-1].astype(np.float32)).astype(np.float32)
    colours = cv2.warpAffine(colours, place, (width, height), flags=cv2.INTER_AREA if zoom < 1 else cv2.INTER_CUBIC,
                             borderMode=cv2.BORDER_REPLICATE)
    return np.maximum(colours, 1e-4), points @ place[:, :2].T + place[:, 2], apart


def regions(points: np.ndarray, shape) -> list:
    out = []
    for corners in (FOREHEAD,) + CHEEKS:
        mask = np.zeros(shape, np.float32)
        cv2.fillConvexPoly(mask, cv2.convexHull(points[corners].astype(np.float32)).astype(int), 1.0)
        out.append(mask)
    return out


def channels(colours: np.ndarray) -> list:
    return [np.log(colours @ LUMINANCE).astype(np.float32), np.log(colours[..., 0] / colours[..., 1]).astype(np.float32),
            np.log(colours[..., 1] / colours[..., 2]).astype(np.float32)]


def blurred(channel: np.ndarray, mask: np.ndarray, mm: float) -> np.ndarray:
    """A channel seen through a window [mm] wide, from inside the region alone."""
    sigma = mm * PX / 2.355
    return cv2.GaussianBlur(channel * mask, (0, 0), sigma) / np.maximum(cv2.GaussianBlur(mask, (0, 0), sigma), 1e-3)


def white_share(band) -> float:
    """How much of a white noise's variance a band keeps, or what is finer than one width (0, mm)."""
    a, b = (mm * PX / 2.355 for mm in band)
    if a == 0.0:
        return 1.0 - 2.0 / (2.0 * np.pi * b * b) + 1 / (4 * np.pi * b * b)
    return 1 / (4 * np.pi * a * a) + 1 / (4 * np.pi * b * b) - 1 / (np.pi * (a * a + b * b))


def measure(colours: np.ndarray, points: np.ndarray, no_noise: bool = False) -> np.ndarray:
    """(forehead, cheeks) x bands x (spread of light, red, gold; how much redder, more golden where darker)."""
    out = []
    for mask in regions(points, colours.shape[:2]):
        kept = channels(colours)
        area = mask.sum()
        spread = lambda parts: np.array([[(p * q * mask).sum() / area for q in parts] for p in parts])  # noqa: E731
        # what is finer than the finest patch, taken for white noise (some of it is skin: this takes off too much rather than too little)
        fine = spread([c - blurred(c, mask, FINEST) for c in kept]) / white_share((0.0, FINEST)) if no_noise else np.zeros((3, 3))
        rows = []
        for band in BANDS:
            var = spread([blurred(c, mask, band[0]) - blurred(c, mask, band[1]) for c in kept]) - fine * white_share(band)
            rows.append([np.sqrt(max(var[k, k], 0.0)) for k in range(3)] + [-var[k, 0] / max(var[0, 0], 1e-12) for k in (1, 2)])
        out.append(rows)
    out = np.array(out)
    return np.stack([out[0], (out[1] + out[2]) / 2])


def told(values: np.ndarray) -> str:
    """One region's line: light | red | gold (x1000) | redder | more golden."""
    spreads = " | ".join(" ".join("%5.1f" % (1000 * v) for v in values[:, k]) for k in range(3))
    return spreads + " | " + " | ".join(" ".join("%5.2f" % v for v in values[:, k]) for k in (3, 4))


def painted(colours: np.ndarray, points: np.ndarray, name: str) -> np.ndarray:
    """The skin, and its colours alone at one lightness, three times as strong."""
    _, red, gold = channels(colours)
    mask = np.clip(sum(regions(points, colours.shape[:2])), 0, 1)
    pair = np.stack([red, gold], -1)
    middle = (pair * mask[..., None]).sum((0, 1)) / mask.sum()
    pair = middle + 3.0 * (cv2.GaussianBlur(pair, (0, 0), 0.45 * PX) - middle)
    flat = np.stack([np.exp(pair[..., 0]), np.ones_like(red), np.exp(-pair[..., 1])], -1)
    flat *= (0.30 / (flat @ LUMINANCE))[..., None]
    seen, alone = srgb(colours)[:, :, ::-1].astype(np.uint8).copy(), srgb(flat)[:, :, ::-1].astype(np.uint8)
    cv2.putText(seen, name, (6, 16), 0, 0.45, (255, 255, 255), 1, cv2.LINE_AA)
    return np.vstack([seen, alone])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("pictures", nargs="*")
    parser.add_argument("--noise", action="store_true")
    parser.add_argument("--groups")
    parser.add_argument("--json")
    parser.add_argument("--sheet")
    args = parser.parse_args()
    listed = [(None, p) for p in args.pictures]
    if args.groups:
        with open(args.groups, encoding="utf-8") as lines:
            listed += [(line.split("\t")[0], line.rstrip("\n").split("\t")[-1]) for line in lines if line.strip()]
    marks = landmarker()
    rows, kept, sheet = [], {}, []
    print("mm " + " ".join("%g-%g" % b for b in BANDS) + ": light | red | gold (x1000) | redder | more golden, where darker")
    for group, path in listed:
        name = os.path.splitext(os.path.basename(path))[0]
        got = face(path, marks)
        if got is None:
            print(f"{name}: no face", file=sys.stderr)
            continue
        values = measure(got[0], got[1], args.noise)
        rows.append((group, values))
        kept[path] = values.tolist()
        if not args.groups:
            print("%-26s forehead %s\n%-26s cheeks   %s" % (name + " (%d px)" % got[2], told(values[0]), "", told(values[1])))
        if args.sheet:
            sheet.append(painted(got[0], got[1], name))
    for group in dict.fromkeys(g for g, _ in rows if g):
        several = np.array([v for g, v in rows if g == group])
        middle = np.median(several, axis=0)
        print("%-26s forehead %s\n%-26s cheeks   %s" % (f"{group} ({len(several)})", told(middle[0]), "", told(middle[1])))
    if args.json:
        with open(args.json, "w", encoding="utf-8") as out:
            json.dump(kept, out)
    if args.sheet and sheet:
        cv2.imwrite(args.sheet, np.hstack(sheet), [cv2.IMWRITE_JPEG_QUALITY, 93])


if __name__ == "__main__":
    main()
