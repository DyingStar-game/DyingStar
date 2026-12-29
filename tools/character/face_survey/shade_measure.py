#!/usr/bin/env python3
"""What colour a face takes in its own shade: how red (ln of r/g) and how yellow (ln of g/b) its skin is by how light it is
there, both over the lit cheeks, on photos or on our renders.

    python shade_measure.py <label>=<landmarks.npz>[:<count>] ... [--segmenter selfie_multiclass_256x256.tflite]

One row per set, one column per step of lightness: medians per face, then over the faces. Skin under a light and skin in its
shade are the same skin: on photos the shade is a little redder, and on a picture whose tone curve and saturation deepen what
is dark it turns orange. What SHADE_TINT (human_skin_light.gdshaderinc) is set on. Landmarks: landmarks.py's; <count> photos at
random when there are more. Needs opencv, numpy and MediaPipe: run with the MediaPipe venv.
"""
import argparse
import os
import warnings
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

OUTLINE = (10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136,
           172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109)
NOT_SKIN = ((61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185),
            (33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246),
            (263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466),
            (70, 63, 105, 66, 107, 55, 65, 52, 53, 46), (300, 293, 334, 296, 336, 285, 295, 282, 283, 276))
CHEEKS = (205, 425)
LUMA = np.array([0.2126, 0.7152, 0.0722])
STEPS = np.array([-3.0, -2.4, -1.8, -1.4, -1.0, -0.7, -0.4, -0.2, 0.0, 0.2, 0.5])  # ln of the lightness over the cheeks'
LEAST = 150  # px of a step on a face
SEGMENTER = os.path.expanduser("~/datasets/ffhq/models_seg/selfie_multiclass_256x256.tflite")

_mediapipe = _segmenter = None


def _start(model):
    global _mediapipe, _segmenter
    import mediapipe
    from mediapipe.tasks.python import BaseOptions, vision
    cv2.setNumThreads(1)
    _mediapipe = mediapipe
    _segmenter = vision.ImageSegmenter.create_from_options(vision.ImageSegmenterOptions(
        base_options=BaseOptions(model_asset_path=model), output_category_mask=False, output_confidence_masks=True))


def by_lightness(job):
    """Per step: ln(r/g) and ln(g/b) over the cheeks'; None where the face cannot be read."""
    path, points = job
    image = cv2.imread(path)
    if image is None:
        return None
    rgb = cv2.cvtColor(image, cv2.COLOR_BGR2RGB)
    h, w = rgb.shape[:2]
    at = points[:, :2] * (w, h)
    eyes = np.linalg.norm(at[468] - at[473])
    masks = _segmenter.segment(_mediapipe.Image(image_format=_mediapipe.ImageFormat.SRGB, data=rgb)).confidence_masks
    skin = np.zeros((h, w), np.uint8)
    cv2.fillConvexPoly(skin, cv2.convexHull(at[list(OUTLINE)].astype(np.int32)), 1)
    skin[cv2.resize(np.squeeze(masks[3].numpy_view()), (w, h)) < 0.8] = 0
    for ids in NOT_SKIN:
        part = np.zeros((h, w), np.uint8)
        cv2.fillConvexPoly(part, cv2.convexHull(at[list(ids)].astype(np.int32)), 1)
        skin[cv2.dilate(part, np.ones((int(0.07 * eyes) | 1,) * 2)) > 0] = 0
    s = rgb / 255.0
    light = np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)
    share = cv2.GaussianBlur(skin.astype(np.float32), (0, 0), 0.03 * eyes) + 1e-4
    soft = cv2.GaussianBlur(light * skin[..., None], (0, 0), 0.03 * eyes) / share[..., None]
    reach = int(0.1 * eyes)
    cheek = np.mean([np.median(light[int(at[i][1]) - reach:int(at[i][1]) + reach, int(at[i][0]) - reach:int(at[i][0]) + reach]
                               .reshape(-1, 3), 0) for i in CHEEKS], 0)
    here = (skin > 0) & (share > 0.6)
    if not cheek.min() > 0 or here.sum() < 2000:
        return None
    v = np.log(np.maximum(soft[here], 1e-4) / cheek)
    lightness = np.log(np.maximum(soft[here], 1e-4) @ LUMA / (cheek @ LUMA))
    out = []
    for low, high in zip(STEPS[:-1], STEPS[1:]):
        k = (lightness >= low) & (lightness < high)
        seen = k.sum() > LEAST
        out.append((np.median(v[k, 0] - v[k, 1]), np.median(v[k, 1] - v[k, 2])) if seen else (np.nan, np.nan))
    return np.array(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("sets", nargs="+")
    ap.add_argument("--segmenter", default=SEGMENTER)
    args = ap.parse_args()
    warnings.simplefilter("ignore")
    print("%-16s" % "ln lightness", " ".join("%5.1f" % v for v in (STEPS[:-1] + STEPS[1:]) / 2))
    for label, path in (s.split("=", 1) for s in args.sets):
        path, _, count = path.partition(":")
        z = np.load(path, allow_pickle=True)
        jobs = list(zip([str(p) for p in z["paths"]], z["points"]))
        if count and int(count) < len(jobs):
            jobs = [jobs[i] for i in np.random.default_rng(0).permutation(len(jobs))[:int(count)]]
        with ProcessPoolExecutor(8, initializer=_start, initargs=(args.segmenter,)) as pool:
            faces = np.array([r for r in pool.map(by_lightness, jobs, chunksize=4) if r is not None])
        for c, name in enumerate(("r/g", "g/b")):
            middle = np.nanmedian(faces[..., c], 0)
            print("%-16s" % ("%s %s" % (label, name)), " ".join("%+5.2f" % v for v in middle), " n", len(faces))


if __name__ == "__main__":
    main()
