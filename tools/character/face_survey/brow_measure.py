#!/usr/bin/env python3
"""A few numbers about the eyebrows, measured on photos (or on our renders, to compare): how high the band of
hairs is, how dark against the skin around it, at its head, its body and its tail. Never per person: the
summary is the spread over many faces.

    python brow_measure.py <landmarks.npz> <out.npz> [--count 1500] [--yaw 0.06]

MediaPipe's brow landmarks only say where a brow is: the band is found again on the pixels. At three stations
along each brow (0.2, 0.5 and 0.8 of the way from its head, by the nose, to its tail), the light is read down a
line across it, from the forehead to the lid. The skin's light under the hairs is taken as the line between
the forehead's and the lid's; the brow is how far the light falls under it:
  contrast   the deepest fall, 0..1 (0 = no brow, 1 = black hairs hiding the skin)
  height     the height over which the fall is more than half its deepest, over the distance between the pupils
  mass       the whole fall, summed down the line, over the distance between the pupils: what the eye reads as
             how heavy a brow is, whether it is a dark line or a pale band
Faces turned by more than --yaw (the nose's tip off the eyes' middle, over the distance between the pupils) are
left out, and stations whose forehead end is darker than their lid end by half (a fringe over the brow).

Needs opencv (cv2) and numpy: run with the MediaPipe venv.
"""
import argparse
import sys

import cv2
import numpy as np

# Upper and lower edge of each brow, from its tail to its head (MediaPipe face mesh).
BROWS = (
    ((70, 63, 105, 66, 107), (46, 53, 52, 65, 55)),
    ((300, 293, 334, 296, 336), (276, 283, 282, 295, 285)),
)
STATIONS = (0.2, 0.5, 0.8)  # from the head to the tail
REACH = 0.15  # half length of the line read across the brow, in distances between the pupils
HALF_WIDTH = 0.02  # half width of the strip averaged along the brow, same unit


def linear(srgb):
    s = srgb.astype(np.float64) / 255.0
    return np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)


def along(line, share):
    """The point at [share] of a polyline's length."""
    seg = np.linalg.norm(np.diff(line, axis=0), axis=1)
    at = share * seg.sum()
    for i, s in enumerate(seg):
        if at <= s or i == len(seg) - 1:
            return line[i] + (line[i + 1] - line[i]) * min(at / max(s, 1e-9), 1.0)
        at -= s
    return line[-1]


def measure(lum, pts):
    """Rows (contrast, height, mass) of one face's stations, NaN where not read."""
    ipd = np.linalg.norm(pts[468] - pts[473])
    h, w = lum.shape
    rows = []
    for upper, lower in BROWS:
        # Head to tail: the landmark lists run from the tail.
        middle = ((pts[list(upper)] + pts[list(lower)]) * 0.5)[::-1]
        for share in STATIONS:
            c = along(middle, share)
            n = max(int(REACH * ipd * 2), 8)
            half = max(int(HALF_WIDTH * ipd), 1)
            ys = np.round(c[1] + np.linspace(-REACH, REACH, n) * ipd).astype(int)
            x0, x1 = int(round(c[0])) - half, int(round(c[0])) + half + 1
            if ys[0] < 0 or ys[-1] >= h or x0 < 0 or x1 > w:
                rows.append((np.nan, np.nan, np.nan))
                continue
            profile = lum[ys, x0:x1].mean(axis=1)
            profile = np.convolve(np.pad(profile, 1, mode="edge"), np.ones(3) / 3.0, mode="valid")
            k = max(n // 7, 1)
            top, bottom = np.median(profile[:k]), np.median(profile[-k:])
            if top < 0.5 * bottom or min(top, bottom) < 1e-3:
                rows.append((np.nan, np.nan, np.nan))  # a fringe over the brow, or no light
                continue
            skin = np.linspace(top, bottom, n)
            fall = np.clip(1.0 - profile / skin, 0.0, 1.0)
            fall[:k] = 0.0
            fall[-k:] = 0.0
            peak = int(np.argmax(fall))
            deepest = fall[peak]
            lo = hi = peak
            while lo > 0 and fall[lo - 1] > 0.5 * deepest:
                lo -= 1
            while hi < n - 1 and fall[hi + 1] > 0.5 * deepest:
                hi += 1
            step = 2.0 * REACH / (n - 1)
            rows.append((deepest, (hi - lo + 1) * step, fall.sum() * step))
    return np.array(rows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("landmarks")
    ap.add_argument("out")
    ap.add_argument("--count", type=int, default=1500)
    ap.add_argument("--yaw", type=float, default=0.06)
    args = ap.parse_args()
    data = np.load(args.landmarks, allow_pickle=True)
    paths, points = data["paths"], data["points"]
    order = np.random.default_rng(0).permutation(len(paths))
    rows, kept = [], []
    for i in order:
        if len(rows) >= args.count:
            break
        image = cv2.imread(str(paths[i]))
        if image is None:
            continue
        h, w = image.shape[:2]
        pts = points[i][:, :2].astype(np.float64) * np.array([w, h])
        ipd = np.linalg.norm(pts[468] - pts[473])
        if ipd < 40 or abs(pts[1][0] - 0.5 * (pts[468][0] + pts[473][0])) > args.yaw * ipd:
            continue
        lum = linear(image[:, :, ::-1]) @ np.array([0.2126, 0.7152, 0.0722])
        rows.append(measure(lum, pts))
        kept.append(i)
        if len(rows) % 200 == 0:
            print(f"{len(rows)}/{args.count}", file=sys.stderr)
    rows = np.array(rows)  # faces x 6 stations (2 brows x head, body, tail) x 3
    np.savez(args.out, rows=rows, index=np.array(kept), stations=np.array(STATIONS))
    summarise(rows)


def summarise(rows):
    def q(v):
        v = v[np.isfinite(v)]
        return " / ".join(f"{x:.3f}" for x in np.percentile(v, [10, 50, 90])) if len(v) else "-"

    print(f"{len(rows)} faces (10th / median / 90th percentile)")
    for s, name in enumerate(("head", "body", "tail")):
        both = rows[:, [s, s + len(STATIONS)], :].reshape(-1, 3)
        print(f"  {name:5s} contrast {q(both[:, 0])}   height {q(both[:, 1])}   mass {q(both[:, 2])}")


if __name__ == "__main__":
    main()
