#!/usr/bin/env python3
"""FFHQ's bare faces laid on our face's texture square, their light taken off (step 1 of README.md).

    python lay_photos.py <landmarks.npz> <out dir> [--workers 12] [--limit N]

The adults seen from the front with no glasses: women the labels say wear no makeup, shaven men. Writes
    layout.npz   which texels are skin, where the landmarks lie
    skin256.npy  per photo and texel, ln(rgb) over the person's own middle (NaN where unseen)
    people.npz   sex, age, origins, smile, makeup, noise, and how far the light's fit was off
Everything stays on the machine: these are people's faces (CC BY-NC-SA 4.0).
"""
import argparse
import json
import os
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

import face_layout as fl

LAID = 512  # px of the square a photo is laid at, then halved
LEVELS = {"low": 0, "medium": 1, "high": 2}

_layout = _segmenter = None


def labels(path):
    """FFHQ's labels of a photo (ffhq-features-dataset), as this survey uses them; None without a face."""
    try:
        with open(os.path.join(fl.FFHQ, "features/json", os.path.basename(path)[:5] + ".json")) as f:
            a = json.load(f)[0]["faceAttributes"]
    except (OSError, IndexError, KeyError, TypeError):
        return None
    beard = a["facialHair"]
    return {"female": a["gender"] == "female", "age": a["age"], "smile": a["smile"], "glasses": a["glasses"] != "NoGlasses",
            "beard": max(beard["moustache"], beard["beard"]),
            "eye_makeup": a["makeup"]["eyeMakeup"], "lip_makeup": a["makeup"]["lipMakeup"],
            "blur": LEVELS[a["blur"]["blurLevel"]], "noise": LEVELS[a["noise"]["noiseLevel"]]}


def _start():
    global _layout, _segmenter
    from mediapipe.tasks.python import BaseOptions, vision
    cv2.setNumThreads(1)
    _layout = fl.Layout(LAID)
    _segmenter = vision.ImageSegmenter.create_from_options(vision.ImageSegmenterOptions(
        base_options=BaseOptions(model_asset_path=fl.SEGMENTER), output_category_mask=False, output_confidence_masks=True))


def _one(job):
    laid = fl.lay(*job, _layout, _segmenter)
    if laid is None:
        return None
    skin = laid[0].astype(np.float32)
    seen = np.isfinite(skin[..., 0]).astype(np.float32)
    small, share = fl.shrunk(np.nan_to_num(skin), seen, fl.SIDE)
    small[share < 0.5] = np.nan
    return small.astype(np.float16), laid[1], laid[2]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("landmarks")
    ap.add_argument("out")
    ap.add_argument("--workers", type=int, default=12)
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()
    z = np.load(args.landmarks, allow_pickle=True)
    paths, points, matrices = [str(p) for p in z["paths"]], z["points"], z["matrices"]
    origins = np.load(os.path.join(fl.FFHQ, "survey/ethnicity.npz"), allow_pickle=True)["groups"]  # of the same faces, in order
    turned = np.abs(points[:, 234, 2] - points[:, 454, 2]) / np.maximum(np.abs(points[:, 234, 0] - points[:, 454, 0]), 1e-3)
    chosen = []
    for i in np.where(turned < 0.2)[0]:
        d = labels(paths[i])
        if d is None or d["glasses"] or d["blur"] > 1 or d["age"] < 18:
            continue
        if (d["eye_makeup"] or d["lip_makeup"]) if d["female"] else d["beard"] > 0.1:
            continue
        chosen.append((i, d))
    chosen = [chosen[k] for k in np.random.default_rng(1).permutation(len(chosen))]
    if args.limit:
        chosen = chosen[:args.limit]
    laid = write(args.out, [(paths[i], points[i], matrices[i]) for i, _ in chosen],
                 [{**d, "path": paths[i], "groups": origins[i]} for i, d in chosen], args.workers)
    print("%d photos chosen, %d laid" % (len(chosen), laid))


def write(folder, jobs, people, workers):
    """Lay pictures ([jobs]: path, landmarks, matrix each) of [people] (what is known of each) and write them down; how many could be."""
    os.makedirs(folder, exist_ok=True)
    layout = fl.Layout(fl.SIDE)
    keep = np.where(layout.mask.reshape(-1))[0]
    np.savez(os.path.join(folder, "layout.npz"), keep=keep, mask=layout.mask, places=layout.places)
    skins, kept = [], []
    with ProcessPoolExecutor(workers, initializer=_start) as pool:
        for one, laid in zip(people, pool.map(_one, jobs, chunksize=8)):
            if laid is None:
                continue
            skins.append(laid[0].reshape(-1, 3)[keep])
            kept.append({**one, "off": laid[1], "light": laid[2]})
    np.save(os.path.join(folder, "skin256.npy"), np.array(skins))
    np.savez(os.path.join(folder, "people.npz"), **{k: np.array([p[k] for p in kept]) for k in kept[0]})
    return len(kept)


if __name__ == "__main__":
    main()
