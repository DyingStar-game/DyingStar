#!/usr/bin/env python3
"""How a skin's colour goes over a face under an even light, from Multiface's 13 people (step 3 of README.md).

    python learn_even_light.py prepare <multiface dir> <work dir>    # their mean textures, as faces MediaPipe finds
    python ../face_survey/landmarks.py face_landmarker.task <work dir>/landmarks.npz <work dir>/list.txt
    python learn_even_light.py learn <multiface dir> <work dir> <dir of lay_photos.py>    # -> <that dir>/even_light.npz

<multiface dir> holds one folder a person, with the dataset's tex_mean.png (facebookresearch/multiface, CC BY-NC 4.0): a face
unwrapped, filmed from everywhere under lights all round. It has no shade to take off, which FFHQ's photos never lack.
"""
import glob
import os
import sys
import warnings

import cv2
import numpy as np
from scipy.interpolate import RBFInterpolator

import face_layout as fl

warnings.simplefilter("ignore")

S, T = fl.SIDE, fl.CELLS
# Of the thirteen, in the order of their folders: the women.
WOMEN = np.array([1, 0, 0, 1, 0, 1, 1, 1, 0, 0, 0, 1, 1]) > 0
# Raw camera colours, white balanced, to linear sRGB ones, as ln(r/g) and ln(b/g) about a skin.
RAW_TO_LINEAR = np.array([[1.6, 0.15], [0.2, 1.6]], np.float32)
WHITE, BLACK = np.array([1.4, 1.1, 1.6]), 3 / 255
# The unwrapped face as a picture: narrower, on a wide ground.
FACE, GROUND, CORNER = (760, 1024), 1400, (320, 150)
LOOSE = 14.0  # px of 1024: landmarks that move more from one person to the next do not place the texture
DARKEST = -0.42  # ln: under it, hair, a beard, the hollow of an eye


def textures(folder):
    return sorted(glob.glob(os.path.join(folder, "*", "tex_mean.png")))


def prepare(folder, work):
    os.makedirs(work, exist_ok=True)
    listed = []
    for path in textures(folder):
        image = cv2.imread(path)[:, :, ::-1].astype(np.float32) / 255
        lit = np.clip(image * WHITE / 1.1 - BLACK, 0, 2) * 0.95 / (1 - BLACK)
        lit = np.clip(np.clip(lit ** 0.5 - 15 / 255, 0, 1) * 1.5, 0, 1)
        ground = np.full((GROUND, GROUND, 3), 40, np.uint8)
        x, y = CORNER
        ground[y:y + FACE[1], x:x + FACE[0]] = cv2.resize((lit * 255).astype(np.uint8), FACE, interpolation=cv2.INTER_AREA)
        listed.append(os.path.join(work, os.path.basename(os.path.dirname(path)) + ".png"))
        cv2.imwrite(listed[-1], ground[:, :, ::-1])
    with open(os.path.join(work, "list.txt"), "w") as f:
        f.write("\n".join(listed) + "\n")


def laid(folder, work, places, reference):
    """Every person's skin on our layout: (ln lightness, ln r/g, ln b/g of the raw camera) over the cheeks' and forehead's."""
    points = np.load(os.path.join(work, "landmarks.npz"), allow_pickle=True)["points"][..., :2].copy()
    if points.max() < 3:
        points *= GROUND
    points = np.stack([(points[..., 0] - CORNER[0]) / FACE[0] * FACE[1], points[..., 1] - CORNER[1]], -1)
    middle = np.median(points, 0)
    moves = np.median(np.linalg.norm(points - middle, axis=-1), 0)
    ids = [i for i in range(468) if not np.isnan(places[i, 0]) and moves[i] < LOOSE]
    to_texture = RBFInterpolator(places[ids], middle[ids], smoothing=2e-4, kernel="thin_plate_spline", degree=1)
    grid = (np.stack(np.meshgrid(np.arange(S), np.arange(S)), -1).reshape(-1, 2) + 0.5) / S
    where = to_texture(grid).reshape(S, S, 2).astype(np.float32)
    out = []
    for path in textures(folder):
        image = cv2.GaussianBlur(cv2.imread(path)[:, :, ::-1].astype(np.float32) / 255, (0, 0), 1.6)
        raw = np.maximum(cv2.remap(image, where[..., 0], where[..., 1], cv2.INTER_LINEAR) - BLACK, 1e-3)
        ln = np.log(raw)
        skin = np.stack([np.log(raw @ np.array([0.3, 0.6, 0.1])), ln[..., 0] - ln[..., 1], ln[..., 2] - ln[..., 1]], -1)
        out.append(skin - np.median(skin[reference], 0))
    return np.array(out, np.float32)


def seen_skin(skins, p):
    """Per person, where the skin shows: no hair, no hollow, no mouth, no ground of a man's beard."""
    mouth = fl.hull(p["places"], fl.MOUTH_OUTLINE, 9)
    out = np.ones(skins.shape[:3], bool)
    for k, skin in enumerate(skins):
        out[k] = (cv2.GaussianBlur(skin[..., 0], (0, 0), 2.0) > DARKEST) & ~p["hidden"] & ~mouth
        if not WOMEN[k]:
            out[k] &= ~p["bearded"]
        out[k] = cv2.erode(out[k].astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
    return out


def broad_colours(skins, seen, reference):
    """Per person, the broad pattern of the colours, 128 x 128, the same on both sides; and where it is known."""
    colour = np.where(seen[..., None], skins[..., 1:] @ RAW_TO_LINEAR.T, 0)
    sides = seen.astype(int) + seen[:, :, ::-1]
    colour = (colour + colour[:, :, ::-1]) / np.maximum(sides, 1)[..., None]
    out, known = [], []
    for c, ok in zip(colour, (sides > 0).astype(np.float32)):
        soft = cv2.GaussianBlur(c * ok[..., None], (0, 0), 2.2) / np.maximum(cv2.GaussianBlur(ok, (0, 0), 2.2), 1e-3)[..., None]
        soft = np.where(ok[..., None] > 0, soft, 0).astype(np.float32)
        share = cv2.resize(ok, (T, T), interpolation=cv2.INTER_AREA)
        soft = cv2.resize(soft, (T, T), interpolation=cv2.INTER_AREA) / np.maximum(share, 1e-3)[..., None]
        here = share > 0.5
        out.append(soft - np.median(soft[here & reference], 0))
        known.append(here)
    return np.array(out), np.array(known)


def robust_mean(values, known):
    values = np.where(known[..., None], values, np.nan)
    middle = np.nanmedian(values, 0)
    return np.nan_to_num(0.5 * middle + 0.5 * np.nanmean(np.where(np.abs(values - middle) < 0.12, values, np.nan), 0))


def mottling(skins, known):
    """Per band, the covariance of the colours' mottling (as learn_photos.mottling), and where enough of them show it."""
    side = fl.COARSE
    big = [cv2.resize(k.astype(np.uint8), (S, S), interpolation=cv2.INTER_NEAREST) > 0 for k in known]
    out, sure = [], []
    for b in range(3):
        s = 1 << b
        total, weight = np.zeros((S, S, 3), np.float32), np.zeros((S, S), np.float32)
        for skin, ok in zip(skins, big):
            colour = (skin[..., 1:] @ RAW_TO_LINEAR.T).astype(np.float32)
            d = cv2.GaussianBlur(colour, (0, 0), s) - cv2.GaussianBlur(colour, (0, 0), 2 * s)
            w = cv2.erode(ok.astype(np.uint8), np.ones((2 * s + 3,) * 2, np.uint8)).astype(np.float32)
            w = w * (np.abs(d) < 3 * np.sqrt((d[w > 0] ** 2).mean(0))).all(-1)
            total += np.stack([d[..., 0] ** 2, d[..., 1] ** 2, d[..., 0] * d[..., 1]], -1) * w[..., None]
            weight += w
        share = cv2.resize(cv2.GaussianBlur(weight, (0, 0), 5), (side, side), interpolation=cv2.INTER_AREA)
        square = cv2.resize(cv2.GaussianBlur(total, (0, 0), 5), (side, side), interpolation=cv2.INTER_AREA)
        out.append(square / np.maximum(share, 1e-3)[..., None])
        sure.append(share > 0.6)
    return np.array(out), np.array(sure)


def learn(folder, work, photos):
    p = np.load(os.path.join(photos, "photos_model.npz"))
    whole = np.zeros((T, T), bool)
    for ids in fl.REFERENCE:
        whole |= cv2.resize(fl.hull(p["places"], ids, 2).astype(np.uint8), (T, T), interpolation=cv2.INTER_NEAREST) > 0
    skins = laid(folder, work, p["places"], cv2.resize(whole.astype(np.uint8), (S, S), interpolation=cv2.INTER_NEAREST) > 0)
    colours, known = broad_colours(skins, seen_skin(skins, p), whole)
    cov, sure = mottling(skins, known)
    np.savez(os.path.join(photos, "even_light.npz"), mean=robust_mean(colours, known), people=colours, known=known, women=WOMEN,
             mottling=cov, mottling_known=sure)
    print("%d people, %.0f %% of the face seen on each" % (len(skins), 100 * known[:, p["face"]].mean()))


if __name__ == "__main__":
    if sys.argv[1] == "prepare":
        prepare(sys.argv[2], sys.argv[3])
    else:
        learn(*sys.argv[2:5])
