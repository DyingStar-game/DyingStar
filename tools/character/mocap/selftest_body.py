#!/usr/bin/env python3
"""Check of the body fit (body_fit.py) on a made-up person whose joints are known on every frame.

The person stands, bends down to a box on the floor with both feet planted, stands up again and claps, seen by four
4K cameras with a few pixels of noise. The cameras are as wrong as in a real take: the more the person bends, the
further each reads the hips from where they are, each its own way (on the belt, in the back, swapped), one draws a
knee beside itself for a while, the box hides an ankle from all of them, and once bent no two cameras see the same
part of the head. Triangulated one by one, the hips are then 10 cm off, the thighs stretch and the head is lost. The
fit must find the bones' lengths, keep them, put the hips and the head back, leave the planted feet still and the clap
sharp.

usage: selftest_body.py

Exit code 0 when every check passes. Run with the mocap venv from this folder; takes a few seconds.
"""
import sys

import cv2
import numpy as np

import body_fit
import triangulate
from mocap_common import NAMES, Camera
from selftest_charuco import SIZE, cameras

FPS, FRAMES = 30.0, 240
BENT = (70, 120)  # frames at the bottom
CLAP = 200  # the frame the hands meet
HIDDEN = (85, 97)  # frames no camera sees the left ankle
THIGH, SHIN, HIPS, TRUNK, SHOULDERS, UPPER, FORE = 0.445, 0.460, 0.235, 0.52, 0.40, 0.33, 0.29
NOISE_PX = 4.0
WRONG_M = 0.12  # how far each camera reads the hips from where they are, once bent
# The head from the middle of the ears (left, up, forward): nose, eyes, ears.
HEAD_M = np.array([[0.0, -0.01, 0.12], [0.032, 0.03, 0.10], [-0.032, 0.03, 0.10], [0.08, 0.0, 0.0], [-0.08, 0.0, 0.0]])


def unit(v):
    return v / np.linalg.norm(v, axis=-1, keepdims=True)


def ease(x):
    x = np.clip(x, 0.0, 1.0)
    return x * x * x * (x * (6.0 * x - 15.0) + 10.0)


def middle_joint(start, end, first, second, pole):
    """The knee or the elbow: `first` from start, `second` from end, on the side of `pole`."""
    way = end - start
    far = np.linalg.norm(way, axis=1)
    along = (first ** 2 - second ** 2 + far ** 2) / (2.0 * far)
    aside = unit(pole - unit(way) * (unit(way) * pole).sum(axis=1, keepdims=True))
    return start + unit(way) * along[:, None] + aside * np.sqrt(np.maximum(first ** 2 - along ** 2, 0.0))[:, None]


def person():
    """The points 0 to 22 of COCO-WholeBody on every frame (T, 23, 3), and how bent the person is (0..1)."""
    t = np.arange(FRAMES)
    bent = ease((t - BENT[0] + 40) / 40.0) * (1.0 - ease((t - BENT[1]) / 45.0))
    P = np.zeros((FRAMES, body_fit.COUNT, 3))
    middle = np.stack([0.02 * np.sin(t / 25.0), 0.955 - 0.40 * bent, -0.20 * bent], axis=1)  # facing +Z, the left is +X
    lean = np.radians(4.0 + 62.0 * bent)
    trunk = np.stack([0.0 * t, np.cos(lean), np.sin(lean)], axis=1)
    clap = np.exp(-np.abs(t - CLAP) / 6.0)  # a corner at the impact: the hands stop at once
    for side, out in enumerate((1.0, -1.0)):
        ankle = np.array([0.13 * out, 0.085, 0.05 * out])
        hip = middle + [0.5 * HIPS * out, 0.0, 0.0]
        shoulder = middle + TRUNK * trunk + [0.5 * SHOULDERS * out, 0.0, 0.0]
        rest = shoulder + np.stack([0.06 * out + 0.0 * t, -0.54 + 0.0 * t, 0.16 + 0.06 * bent], axis=1)
        wrist = rest + (np.array([0.03 * out, 1.25, 0.35]) - rest) * clap[:, None]
        foot = [ankle + d for d in ([0.02 * out, -0.06, 0.20], [0.07 * out, -0.065, 0.16], [0.0, -0.055, -0.045])]
        P[:, 5 + side], P[:, 9 + side], P[:, 11 + side], P[:, 15 + side] = shoulder, wrist, hip, ankle
        P[:, 7 + side] = middle_joint(shoulder, wrist, UPPER, FORE, np.array([0.4 * out, -0.5, -1.0]))
        P[:, 13 + side] = middle_joint(hip, P[:, 15 + side], THIGH, SHIN, np.array([0.25 * out, 0.0, 1.0]))
        P[:, 17 + 3 * side:20 + 3 * side] = foot
    nod, shake = np.radians(10.0 + 50.0 * bent), 0.4 * np.sin(t / 9.0)
    left = np.stack([np.cos(shake), 0.0 * t, -np.sin(shake)], axis=1)
    ahead = np.stack([np.sin(shake) * np.cos(nod), -np.sin(nod), np.cos(shake) * np.cos(nod)], axis=1)
    turn = np.stack([left, np.cross(ahead, left), ahead], axis=1)  # left, up and forward of the head, in rows
    P[:, :5] = (middle + TRUNK * trunk + 0.19 * unit(trunk + [0.0, 0.6, 0.3]))[:, None] + HEAD_M @ turn
    return P, bent


def film(cams, truth, bent, rng):
    """Per camera the 133 points and scores of every frame, as detect2d.py would give them."""
    views = []
    for c, camera in enumerate(cams):
        seen = truth.copy()
        for side in (0, 1):
            angle = 1.1 + 2.0 * c + 0.7 * side  # its own way: up the back, on the belt, forwards...
            wrong = np.cos(angle) * camera.R[0] + np.sin(angle) * camera.R[1] + np.array([0.0, 0.5, 0.0])
            seen[:, 11 + side] += WRONG_M * bent[:, None] * wrong
        if c == 1:
            seen[60:110, 14] += 0.10 * camera.R[0]
        points, scores = np.zeros((FRAMES, len(NAMES), 2)), np.zeros((FRAMES, len(NAMES)))
        points[:, :body_fit.COUNT] = camera.project(seen.reshape(-1, 3)).reshape(FRAMES, body_fit.COUNT, 2)
        points += rng.normal(0.0, NOISE_PX, points.shape)
        scores[:, :body_fit.COUNT] = 5.0
        scores[slice(*HIDDEN), 15] = 1.0
        for k, only in ((0, 1), (1, 1), (2, 1), (3, 0), (4, 2)):  # the face for one, an ear for each of two others
            if c != only:
                scores[bent > 0.5, k] = 3.2
        views.append((points, scores))
    return views


def main():
    rng = np.random.default_rng(5)
    cams = [Camera({"name": f"cam{i + 1}", "width": SIZE[0], "height": SIZE[1], "K": c["K"], "dist": c["dist"],
                    "rvec": cv2.Rodrigues(c["R"])[0].ravel(), "tvec": c["t"]}) for i, c in enumerate(cameras())]
    truth, bent = person()
    views = film(cams, truth, bent, rng)
    min_scores = np.full(len(NAMES), 3.0)
    min_scores[triangulate.HEAD] = 4.0
    X, valid, _, err = triangulate.triangulate(cams, views, min_scores, 35.0)
    alone, _ = triangulate.fill_and_filter(X, valid, FPS, 10, 6.0, 8.0)
    joints, known = triangulate.fit_body(cams, views, X, err, alone, FPS, min_scores, 10)
    alone = alone[:, :body_fit.COUNT]

    failures = 0

    def check(name, value, limit, unit_name, before=None):
        nonlocal failures
        ok = np.isfinite(value) and value <= limit
        failures += not ok
        print(f"{'ok  ' if ok else 'FAIL'} {name}: {value:.1f} {unit_name} (at most {limit:g}"
              + (")" if before is None else f"; {before:.1f} triangulated one by one)"))

    down, up = slice(*BENT), slice(180, FRAMES)
    hips, head = [11, 12], [0, 1, 2, 3, 4]
    off, off_alone = (100.0 * np.linalg.norm(p - truth, axis=2) for p in (joints, alone))
    assert np.nanpercentile(off_alone[down][:, hips], 95) > 7.0, "the made-up hips must be read wrong when bent"
    assert np.isnan(off_alone[down][:, head]).all(), "no two cameras must see the same part of the head when bent"
    check("frames the person is known on", 100.0 * (1.0 - known.mean()), 0.0, "% missing")
    check("hips, standing, 95 %", np.percentile(off[up][:, hips], 95), 1.5, "cm",
          np.nanpercentile(off_alone[up][:, hips], 95))
    check("hips, bent to the floor, 95 %", np.percentile(off[down][:, hips], 95), 6.0, "cm",
          np.nanpercentile(off_alone[down][:, hips], 95))
    check("head, standing, worst", off[up][:, head].max(), 1.5, "cm", np.nanmax(off_alone[up][:, head]))
    check("head, bent to the floor, worst", off[down][:, head].max(), 2.0, "cm")
    for name, a, b, length in (("thigh", 11, 13, THIGH), ("shin", 13, 15, SHIN), ("upper arm", 5, 7, UPPER),
                               ("forearm", 7, 9, FORE)):
        lengths = [np.linalg.norm(p[:, [a, a + 1]] - p[:, [b, b + 1]], axis=2) for p in (joints, alone)]
        worst, worst_alone = (100.0 * np.nanmax(np.abs(found - length)) for found in lengths)
        check(f"{name}, its length off, worst", worst, 1.0, "cm", worst_alone)
    beside = slice(60, 110)
    check("knee one camera reads 10 cm beside, worst", off[beside, 14].max(), 1.5, "cm",
          np.nanmax(off_alone[beside, 14]))
    check("ankle no camera sees for a while, worst", off[slice(*HIDDEN), 15].max(), 1.5, "cm")
    still = joints[:, 15:23] - joints[:, 15:23].mean(axis=0)
    check("planted feet, moved from their place, worst", 100.0 * np.linalg.norm(still, axis=2).max(), 1.2, "cm")
    clap = slice(CLAP - 2, CLAP + 3)
    check("wrists at the clap, worst", off[clap, 9:11].max(), 2.0, "cm", np.nanmax(off_alone[clap, 9:11]))
    print("every check passes" if failures == 0 else f"{failures} checks fail")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
