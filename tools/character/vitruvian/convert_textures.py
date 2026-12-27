"""Encode the dumped Vitruvian textures (dump_textures.py's .npy) as the game's WebP files.

  *_light, *_dark, *_colour   linear colour -> sRGB, lossy WebP. The face's with its holes painted (hollows.py)
                                 and the edges of its eyes put right (eye_edges.py)
  *_height                    -> tangent-space normal map (OpenGL convention, as Godot reads them), its
                                 strength set so the 99th percentile slope is SLOPE_P99: the heights have no
                                 stated unit, and what matters is that pores and folds read at a glance.
                                 The face's without the folds of its eyelids (without_lid_folds) nor the
                                 crease under its left mouth corner (without_mouth_crease), its finest grain
                                 softened (softer_grain)
  *_roughness                 -> grey WebP

Writes assets/_universe/characters/human/skin/vitruvian_<name>.webp and the credit file vitruvian.txt.

usage: python3 convert_textures.py <dump dir> <project root> [--only=face_height,...]
"""
import glob
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

import eye_edges
import hollows

OUT_REL = "assets/_universe/characters/human/skin"
CREDIT = "Blender Artists - Hopefullyidont1 - https://blenderartists.org/t/open-source-customizable-digital-human-vitruvian-project/1457388 - CC0\n"
SLOPE_P99 = {"default": 0.45, "age_height": 0.6, "tension": 0.6}
SKIP = ("tension",)  # the expression wrinkles: encoded when the face units use them


def to_srgb(linear: np.ndarray) -> np.ndarray:
    linear = np.clip(linear, 0.0, 1.0)
    return np.where(linear <= 0.0031308, linear * 12.92, 1.055 * np.power(linear, 1.0 / 2.4) - 0.055)


# The model's own eyelids are sculpted in its relief: the fold over the eye, the rim under it, the creases past its outer corner. Every
# head has its own fold since, in its shape, and wore that one over it: a pale ridge along the first, that of a woman twice her age.
# About each eye (centre and half sizes, on the face's square; the other eye is its mirror) the relief keeps what is finer than
# LID_FINE (mm, a bell's deviation: the skin's fine lines), and LID_RELIEF of that.
LID_AT = (0.361, 0.357)
LID_SIZE = (0.082, 0.064)
LID_FINE = 0.25
LID_RELIEF = 0.7
FACE_MM = (278.0, 167.0)  # the face's square about the eyes, across and down


def without_lid_folds(slopes: np.ndarray) -> np.ndarray:
    size = slopes.shape[0]
    at = (np.arange(size) + 0.5) / size
    across = (np.minimum(at, 1.0 - at) - LID_AT[0]) / LID_SIZE[0]
    down = (at - LID_AT[1]) / LID_SIZE[1]
    away = np.sqrt(across[None, :] ** 2 + down[:, None] ** 2)
    inside = 1.0 - np.clip((away - 0.65) / 0.35, 0.0, 1.0)
    inside = (inside * inside * (3.0 - 2.0 * inside))[..., None].astype(np.float32)
    wide = [LID_FINE * size / FACE_MM[1], LID_FINE * size / FACE_MM[0], 0.0]
    fine = (slopes - gaussian_filter(slopes, wide)) * LID_RELIEF
    return slopes + (fine - slopes) * inside


# The model's left mouth corner has a crease going down to its chin, which its right has not: a line of sixty on every face, whatever its age
# (a face's own lines are skin_detail/make_face_lines.py's). About that corner (centre and half sizes, on the face's square) the relief is
# the right one's, mirrored.
CREASE_AT = (0.638, 0.672)
CREASE_SIZE = (0.066, 0.110)


def without_mouth_crease(slopes: np.ndarray) -> np.ndarray:
    size = slopes.shape[0]
    at = (np.arange(size) + 0.5) / size
    away = np.hypot((at[None, :] - CREASE_AT[0]) / CREASE_SIZE[0], (at[:, None] - CREASE_AT[1]) / CREASE_SIZE[1])
    inside = 1.0 - np.clip((away - 0.65) / 0.35, 0.0, 1.0)
    inside = (inside * inside * (3.0 - 2.0 * inside))[..., None].astype(np.float32)
    return slopes + (slopes[:, ::-1] * np.array([-1.0, 1.0], np.float32) - slopes) * inside


# What the relief has finer than GRAIN_FINE (mm, a bell's deviation) keeps GRAIN_RELIEF of its depth, the face over but on its nose and its
# lips (centres and half sizes). On cheeks it showed 1.4 to 1.7 times the contrast photos do at 0.6 to 1.3 mm, at every age and on both
# sexes, 0.84 without it (2026-12-26, 80 people made from their photos against 709 of FFHQ's, skin_texture_measure.py): a skin of twenty
# was as coarse as a real one of sixty.
GRAIN_FINE = 0.6
GRAIN_RELIEF = 0.55
AS_SCULPTED = (((0.5, 0.47), (0.08, 0.075)), ((0.5, 0.632), (0.13, 0.05)))


def softer_grain(slopes: np.ndarray) -> np.ndarray:
    size = slopes.shape[0]
    at = (np.arange(size) + 0.5) / size
    kept = np.zeros((size, size), np.float32)
    for centre, half in AS_SCULPTED:
        away = np.hypot((at[None, :] - centre[0]) / half[0], (at[:, None] - centre[1]) / half[1])
        kept = np.maximum(kept, 1.0 - np.clip((away - 0.75) / 0.5, 0.0, 1.0))
    share = (GRAIN_RELIEF + (1.0 - GRAIN_RELIEF) * kept * kept * (3.0 - 2.0 * kept))[..., None].astype(np.float32)
    broad = gaussian_filter(slopes, [GRAIN_FINE * size / FACE_MM[1], GRAIN_FINE * size / FACE_MM[0], 0.0])
    return broad + (slopes - broad) * share


def normal_from_height(height: np.ndarray, slope_p99: float, face: bool = False) -> np.ndarray:
    du = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5
    dv = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5
    scale = slope_p99 / max(float(np.percentile(np.hypot(du, dv), 99.0)), 1e-9)
    slopes = np.stack([-du * scale, dv * scale], axis=-1)
    if face:
        slopes = without_lid_folds(without_mouth_crease(softer_grain(slopes)))
    n = np.concatenate([slopes, np.ones_like(height)[..., None]], axis=-1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return n * 0.5 + 0.5


def main():
    dump, root = sys.argv[1], sys.argv[2]
    out_dir = os.path.join(root, OUT_REL)
    os.makedirs(out_dir, exist_ok=True)
    total = 0
    only = [a.split("=", 1)[1].split(",") for a in sys.argv[3:] if a.startswith("--only=")]
    for path in sorted(glob.glob(os.path.join(dump, "*.npy"))):
        name = os.path.basename(path)[:-4]
        if any(s in name for s in SKIP) or (only and name not in only[0]):
            continue
        data = np.load(path).astype(np.float32)
        dst = os.path.join(out_dir, f"vitruvian_{name.replace('_height', '_normal')}.webp")
        if data.shape[2] == 3:
            if name in ("face_light", "face_dark"):
                data = eye_edges.painted(hollows.painted(data))
            Image.fromarray((to_srgb(data) * 255.0 + 0.5).astype(np.uint8), "RGB").save(dst, "WEBP", quality=92, method=6)
        elif name.endswith("height"):
            kind = "age_height" if "age_height" in name else "default"
            normal = normal_from_height(data[..., 0], SLOPE_P99[kind], face=name == "face_height")
            Image.fromarray((normal * 255.0 + 0.5).astype(np.uint8), "RGB").save(dst, "WEBP", quality=95, method=6)
        else:
            Image.fromarray((np.clip(data[..., 0], 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8), "L").save(dst, "WEBP", quality=90, method=6)
        total += os.path.getsize(dst)
        print(f"{os.path.basename(dst)}: {data.shape[1]} px, {os.path.getsize(dst) / 1e6:.2f} MB")
    with open(os.path.join(out_dir, "vitruvian.txt"), "w") as f:
        f.write(CREDIT)
    print(f"total {total / 1e6:.1f} MB in {out_dir}")


if __name__ == "__main__":
    main()
