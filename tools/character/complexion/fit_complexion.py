#!/usr/bin/env python3
"""The faces' complexion model, put together (step 4 of README.md).

    python fit_complexion.py <dir of lay_photos.py> <complexion.npz>

The broad colours of a face come from skins under an even light (learn_even_light.py), as do the ways two people differ; what
age, sex and origin change, the lips and the shadows under the eyes from the photos (learn_photos.py), which alone hold enough
people to tell; the mottling from both. pack_complexion.tscn then writes the game's resource, whose fields ComplexionModel
documents.
"""
import os
import sys

import cv2
import numpy as np

import face_layout as fl

sys.path.insert(0, os.path.join(fl.REPO, "tools/character/skin_detail"))
from make_face_lines import zones  # noqa: E402

S, T, G = fl.SIDE, fl.CELLS, fl.COARSE
# How much of a change of the skin (ln r/g, ln b/g, ln lightness) a picture shows: the game's own tone curve and saturation.
SHOWN = np.array([0.85, 1.0, 0.8], np.float32)
# How much of each trait's map is taken from the photos (what the even light says is trait 0's; its faces tell of no age).
FROM_PHOTOS = np.array([0, 0.6, 0, 0, 0, 0.25, 0.6, 0.4], np.float32)
COMPONENTS = 8  # ways to differ, besides the lips' two
# One standard deviation of redness, where blood shows (r/g, b/g); and how much of the photos' tired eyes is no shade.
REDNESS = (0.055, 0.012)
TIRED = 0.6
AVERAGED_AWAY = 2.0  # what averaging a texture over many cameras takes off its finest mottling (variance)


def left_half(field):
    return field[:, :field.shape[1] // 2].astype("<f2").copy(order="C")


def spread_into(field, known):
    """As face_layout.filled, for the coarse maps: only from near by."""
    value = np.where(known[..., None], field, 0).astype(np.float32)
    weight = known.astype(np.float32)
    out = value.copy()
    for s in (16, 8, 4, 2):
        k = cv2.GaussianBlur(weight, (0, 0), s)
        near = cv2.GaussianBlur(value, (0, 0), s) / np.maximum(k, 1e-4)[..., None]
        out = np.where(known[..., None], value, np.where((k > 0.03)[..., None], near, out))
    return out


def far(field, known, smooth):
    return fl.filled(field, known, smooth, (32, 20, 12, 6, 3, 1.5), 4.0, 0.01)


def mean_skin(photos, even, in_lips):
    """The eight traits' maps of the colours: 128 x 128 x 8 x (r/g, b/g)."""
    skin = fl.mirrored(far(even["mean"], even["known"].sum(0) >= 2, 1.8))
    skin -= np.median(skin[photos["reference"]], 0)
    theirs = photos["maps"] / SHOWN[:2]
    out = np.zeros((T, T, 8, 2), np.float32)
    for k in range(8):
        out[:, :, k] = (skin if k == 0 else 0) + FROM_PHOTOS[k] * cv2.GaussianBlur(theirs[:, :, k], (0, 0), 2.0)
        if k > 0:
            out[:, :, k] -= np.median(out[:, :, k][photos["reference"]], 0)
    return out * (1 - in_lips[..., None]) + theirs * in_lips[..., None]


def ways_to_differ(photos, even, in_lips):
    """The principal components of what sets the even light's people apart, then the lips' own two: 128 x 128 x n x 2."""
    known, women, face = even["known"], even["women"], photos["face"]
    off = np.where(known[..., None], even["people"] - even["mean"], 0).astype(np.float32)
    own_sex = []
    for k in range(len(off)):  # (half of what is common to their sex goes to it)
        same = women == women[k]
        common = off[same].sum(0) / np.maximum(known[same].sum(0), 1)[..., None]
        own_sex.append(np.where(known[k][..., None], common, 0))
    off -= np.stack(own_sex) * 0.5
    whole = []
    for a, ok in zip(off, known.astype(np.float32)):
        soft = cv2.GaussianBlur(a * ok[..., None], (0, 0), 1.5) / np.maximum(cv2.GaussianBlur(ok, (0, 0), 1.5), 1e-2)[..., None]
        whole.append(fl.mirrored(far(soft, ok > 0, 1.5)))
    whole = np.stack(whole)
    whole -= np.median(whole[:, photos["reference"]], 1)[:, None, None]
    flat = (whole * face[None, ..., None]).reshape(len(whole), -1)
    _, size, axes = np.linalg.svd(flat - flat.mean(0), full_matrices=False)
    parts = (axes[:COMPONENTS] * (size[:COMPONENTS, None] / np.sqrt(len(whole) - 1))).T
    parts = parts.reshape(T, T, 2, -1).transpose(0, 1, 3, 2)
    held = (size[:COMPONENTS] ** 2).sum() / (size ** 2).sum()
    print("the %d components hold %.0f %% of how they differ" % (COMPONENTS, 100 * held))
    parts = np.stack([far(parts[:, :, k], face, 1.0) for k in range(COMPONENTS)], 2) * (1 - in_lips[..., None])
    spread, turn = np.linalg.eigh(photos["bare_lips"])
    lips = (turn * np.sqrt(spread))[:, ::-1] / SHOWN[:2, None]
    return np.concatenate([parts, (photos["lips"][..., None, None] * lips.T[None, None]).astype(np.float32)], 2)


def mottling(photos, even):
    """Between the even light's, which is what the skin does, and the photos', which its relief adds to: their geometric mean.
    Per band: (r/g, the b/g that goes with it, b/g alone), standard deviations."""
    out = []
    for b in range(3):
        ours = spread_into(even["mottling"][b], even["mottling_known"][b])
        theirs = spread_into(photos["mottling"][b], photos["mottling_known"][b]) / np.array([0.85 ** 2, 1, 0.85], np.float32)
        ours, theirs = (cv2.GaussianBlur(fl.mirrored(c), (0, 0), 1.0) for c in (ours, theirs))
        lift = AVERAGED_AWAY if b == 0 else 1.0
        red, blue = (np.sqrt(np.maximum(ours[..., c] * lift, 1e-8) * np.maximum(theirs[..., c], 1e-8)) for c in (0, 1))
        together = [c[..., 2] / np.sqrt(np.maximum(c[..., 0] * c[..., 1], 1e-10)) for c in (ours, theirs)]
        together = np.clip(0.5 * (together[0] + together[1]), -0.8, 0.8)
        out.append(left_half(np.stack([np.sqrt(red), together * np.sqrt(blue), np.sqrt(blue * (1 - together ** 2))], -1)))
    return np.stack(out).copy(order="C")


def painted():
    """The painted skins a complexion takes the place of: the light one, the dark one, linear."""
    out = []
    for name in ("light", "dark"):
        image = cv2.imread(os.path.join(fl.SKIN, "vitruvian_face_%s.webp" % name))[:, :, ::-1].astype(np.float32) / 255
        out.append(cv2.resize(fl.linear(image).astype(np.float32), (S, S), interpolation=cv2.INTER_AREA))
    return np.array(out)


def cover(layout, light_skin):
    """Where a complexion shows: where photos show a face, faded past its outline (sooner by the ears); not in the nostrils nor
    between the lids, which stay painted."""
    places = layout["places"]
    skin = np.zeros(S * S, bool)
    skin[layout["keep"]] = True
    outlines, _ = cv2.findContours(skin.reshape(S, S).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    solid = np.zeros((S, S), np.uint8)
    cv2.drawContours(solid, [max(outlines, key=cv2.contourArea)], -1, 1, -1)
    solid &= solid[:, ::-1]
    inside = cv2.distanceTransform(solid, cv2.DIST_L2, 5) - cv2.distanceTransform(1 - solid, cv2.DIST_L2, 5)
    v = ((np.arange(S) + 0.5) / S)[:, None]
    ear = np.clip((v - 0.27) / 0.06, 0, 1) * np.clip((0.62 - v) / 0.06, 0, 1)
    reach = 16 - 10 * ear
    x = np.clip((inside + reach) / (reach + 5), 0, 1)
    out = x * x * (3 - 2 * x) * 255
    out[:, :44] = out[:, -44:] = 0
    middle = int(round(places[2][0] * S))
    rows = [places[i][1] * S for i in (2, 97, 326, 4) if not np.isnan(places[i, 0])]
    nose = np.zeros((S, S), bool)
    nose[int(min(rows)) - 2:int(max(rows)) + 6, middle - 22:middle + 22] = True
    shade = np.log(np.maximum(light_skin @ fl.LUMA, 1e-4))
    holes = cv2.dilate((nose & (shade < np.median(shade[nose]) - 0.45)).astype(np.uint8), np.ones((3, 3), np.uint8))
    slits = np.zeros((S, S), np.uint8)
    for ids in fl.EYES:
        p = places[list(ids)]
        cv2.fillPoly(slits, [np.round(p[~np.isnan(p[:, 0])] * S - 0.5).astype(np.int32)], 1)
    holes = np.maximum(np.maximum(holes, holes[:, ::-1]), np.maximum(slits, slits[:, ::-1])).astype(np.float32)
    return (out * (1 - np.clip(cv2.GaussianBlur(holes, (0, 0), 0.9) * 1.6, 0, 1))).round().astype(np.uint8)


def main():
    folder, out = sys.argv[1:3]
    photos = np.load(os.path.join(folder, "photos_model.npz"))
    even = np.load(os.path.join(folder, "even_light.npz"))
    layout = np.load(os.path.join(folder, "layout.npz"))
    in_lips = np.clip(photos["lips"] * 1.15, 0, 1)[..., None]
    regions = cv2.imread(os.path.join(fl.SKIN, "skin_detail_face_regions.webp"), cv2.IMREAD_UNCHANGED)
    blood = cv2.resize(regions[..., 2].astype(np.float32) / 255, (T, T), interpolation=cv2.INTER_AREA)
    blood = fl.mirrored(cv2.GaussianBlur(blood, (0, 0), 2.0)) * (1 - in_lips[..., 0])
    axes = np.zeros((T, T, 2, 3), np.float32)
    axes[:, :, 0, 0], axes[:, :, 0, 1] = REDNESS[0] * blood, REDNESS[1] * blood
    axes[:, :, 1] = TIRED * photos["tired"] / SHOWN * photos["under_eyes"][..., None]
    paint = painted()
    np.savez(out, mean=left_half(mean_skin(photos, even, in_lips)),
             own_light=left_half(photos["light"] / SHOWN[2] * photos["lips"][..., None]),
             axes=left_half(axes), parts=left_half(ways_to_differ(photos, even, in_lips)),
             mottle=mottling(photos, even), cover=cover(layout, paint[0]),
             places=left_half(np.stack([photos["lips"], fl.mirrored(photos["under_eyes"]),
                                        fl.mirrored(photos["reference"].astype(np.float32))], -1)),
             painted=paint.astype("<f2").copy(order="C"),
             line_zones=(np.clip(zones(64)[:, :32], 0, 1) * 255 + 0.5).astype(np.uint8).copy(order="C"))


if __name__ == "__main__":
    main()
