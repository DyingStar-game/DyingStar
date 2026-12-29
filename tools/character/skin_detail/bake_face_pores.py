"""The pores and fine lines of the face, seen as they are on a photo: as small dark marks in the skin's colour. A pore is
0.2 mm deep and a third of a millimetre wide; a normal map alone draws it as a bump, light on one side, and close to
nothing once light has scattered in the skin around it. What makes them in the sculpt's own relief (its height map) is
kept, the same strength everywhere on the face, then as strong as each zone's are on photos.

    python3 tools/character/skin_detail/bake_face_pores.py build/character/vitruvian_tex/face_height.npy .

Needs numpy, scipy and Pillow. Writes

  assets/_universe/characters/human/skin/skin_detail_face_pores.webp   red only (one channel compresses best alone), 0.5 =
        the skin's own lightness, SPAN of ln(lightness) from there to 0 or 1; human_skin.gdshader multiplies the skin's
        colour by it (PORE_SPAN there).

Its strength by zone (ZONES) is the contrast measured on the photos of 184 people (between 0.6 and 2.5 mm), over a cheek's.
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy.interpolate import RBFInterpolator
from scipy.ndimage import gaussian_filter, median_filter

OUT_REL = "assets/_universe/characters/human/skin/skin_detail_face_pores.webp"
REGIONS_REL = "assets/_universe/characters/human/skin/skin_detail_face_regions.webp"
SIZE = 2048
FACE_MM = 260.0  # what the face's UV square spans on a face
SMALLEST_MM = 0.10  # radii (sd of the blur) between which the relief is kept: finer is the scan's noise,
LARGEST_MM = 1.1  # wider is the face's shape and its folds, which the lights draw
EVEN_MM = 5.0  # the strength is evened out over this radius
SPAN = 0.3  # ln(lightness) from 0.5 to 0 or 1
DEPTH = 0.05  # ln(lightness), the standard deviation on a cheek
# u, v of points in the middle of each zone, and how strong the marks are there, 1 = a cheek. Left half: the other mirrors it.
ZONES = (
    (1.15, ((0.50, 0.17), (0.43, 0.20), (0.50, 0.27), (0.42, 0.28))),  # forehead
    (1.0, ((0.27, 0.40), (0.24, 0.30))),  # temple
    (1.0, ((0.30, 0.52), (0.36, 0.55), (0.25, 0.60), (0.33, 0.62))),  # cheek
    (1.25, ((0.50, 0.50), (0.46, 0.52), (0.50, 0.42))),  # nose
    (1.1, ((0.50, 0.77), (0.43, 0.75), (0.36, 0.74))),  # chin
    (1.0, ((0.44, 0.60), (0.50, 0.59))),  # over the lip
    (0.75, ((0.38, 0.455), (0.33, 0.44))),  # under the eye
    (0.45, ((0.38, 0.39), (0.34, 0.385), (0.42, 0.40))),  # eyelids
    (0.7, ((0.05, 0.05), (0.05, 0.5), (0.05, 0.95), (0.5, 0.03), (0.5, 0.95), (0.25, 0.95))),  # head and neck
)


def strength(regions):
    """How strong the marks are over the UV square, SIZE x SIZE."""
    points, values = [], []
    for value, places in ZONES:
        for u, v in places:
            points += [(u, v), (1.0 - u, v)]
            values += [value, value]
    side = 64
    at = (np.stack(np.meshgrid(np.arange(side), np.arange(side)), -1).reshape(-1, 2) + 0.5) / side
    unique, index = np.unique(np.array(points), axis=0, return_index=True)
    coarse = RBFInterpolator(unique, np.array(values)[index], kernel="linear", smoothing=0.002)(at).reshape(side, side)
    coarse = np.clip(coarse, 0.3, 1.5).astype(np.float32)
    fine = np.asarray(Image.fromarray(coarse, mode="F").resize((SIZE, SIZE), Image.BICUBIC))
    # Not where no mark goes: the lips (their creases, a little), the lids' rims, in the nostrils.
    allowed = np.asarray(Image.fromarray(regions).resize((SIZE, SIZE), Image.BILINEAR), dtype=np.float32) / 255.0
    return fine * (0.35 + 0.65 * gaussian_filter(allowed, SIZE / FACE_MM * 0.8))


def main():
    height = np.load(sys.argv[1]).astype(np.float32)
    height = height.reshape(height.shape[0], height.shape[1], -1)[:, :, 0]
    root = sys.argv[2] if len(sys.argv) > 2 else "."
    height = median_filter(height, 3)  # the scan's lone specks
    step = height.shape[0] // SIZE
    height = height[:SIZE * step, :SIZE * step].reshape(SIZE, step, SIZE, step).mean((1, 3))
    mm = SIZE / FACE_MM
    marks = gaussian_filter(height, SMALLEST_MM * mm) - gaussian_filter(height, LARGEST_MM * mm)
    marks -= gaussian_filter(marks, EVEN_MM * mm)
    spread = np.sqrt(gaussian_filter(np.minimum(marks * marks, np.percentile(marks * marks, 99.0)), EVEN_MM * mm))
    marks /= np.maximum(spread, np.percentile(spread, 10.0))
    marks = np.where(marks < 0.0, 3.5 * np.tanh(marks / 3.5), 1.6 * np.tanh(marks / 1.6))  # pits, not bumps
    regions = np.asarray(Image.open(os.path.join(root, REGIONS_REL)))[:, :, 3]
    logs = marks * strength(regions) * DEPTH
    logs -= gaussian_filter(logs, EVEN_MM * mm)
    grey = np.clip(0.5 + logs * (0.5 / SPAN), 0.0, 1.0)
    out = os.path.join(root, OUT_REL)
    red = np.zeros((SIZE, SIZE, 3), dtype=np.uint8)
    red[:, :, 0] = (grey * 255.0 + 0.5).astype(np.uint8)
    Image.fromarray(red).save(out, lossless=True, quality=100, method=6)
    print("%s: sd %.3f, darkest %.2f, lightest %.2f" % (out, logs.std(), logs.min(), logs.max()))


if __name__ == "__main__":
    main()
