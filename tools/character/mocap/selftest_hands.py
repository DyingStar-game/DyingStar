#!/usr/bin/env python3
"""Check of the hand fit (hand_fit.py) on made-up hands whose pose is known on every frame.

Two hands of a size of their own hang from a person's arms, open and close, turn about the forearms, then clap, seen
by four 4K cameras with a few pixels of noise. While the hands are together each camera is as wrong as in a real take:
it reads the hand in front and draws the one behind on it, the camera at the person's back sees neither, and another
reads the right hand back to front (its thumb where the little finger is) as they part: only one camera is right about
that hand. All the triangulation gives of it then is a few palms turned about the forearm, as when two cameras are
wrong together: followed, they take the hand through a full turn. The fit must find the hands' size, and every palm
and fingertip where they are, the hidden part included.

usage: selftest_hands.py

Exit code 0 when every check passes. Run with the mocap venv from this folder; takes about ten seconds.
"""
import sys

import cv2
import numpy as np

import hand_fit
import triangulate
from mocap_common import LEFT_HAND, NAMES, RIGHT_HAND, Camera
from selftest_charuco import SIZE, cameras

FPS, FRAMES = 30.0, 150
CLAP = (80, 100)  # frames the hands stay together
HIDDEN = (76, 104)  # frames one hand hides the other
FLIPPED = (98, 108)  # frames camera 3 reads the right hand back to front
# The right hand triangulated on these frames only (of LOST), turned by this much (deg) about the forearm.
LOST = (96, 108)
TURNED = {98: 90.0, 101: 180.0, 104: 270.0}
UPPER, FORE = 0.31, 0.29
NOISE_PX = 3.0


def unit(v):
    return v / np.linalg.norm(v, axis=-1, keepdims=True)


def ease(x):
    x = np.clip(x, 0.0, 1.0)
    return x * x * x * (x * (6.0 * x - 15.0) + 10.0)


def arm(side, t):
    """Shoulder, elbow, wrist (T, 3) and the hand's turn (T, 3, 3, mirrored for the left like the fit's)."""
    out = 1.0 if side == 0 else -1.0  # the person faces +Z: the left is +X
    shoulder = np.tile([0.19 * out, 1.45, 0.0], (len(t), 1))
    hanging = np.stack([0.27 * out + 0 * t, 0.95 + 0.02 * np.sin(5 * t), 0.18 + 0.10 * np.sin(4 * t + side)], axis=1)
    clapping = np.tile([0.0245 * out, 1.27, 0.33], (len(t), 1))
    frames = t * FPS
    together = ease((frames - CLAP[0] + 14) / 14) * (1.0 - ease((frames - CLAP[1]) / 14))
    wrist = hanging + (clapping - hanging) * together[:, None]
    way = wrist - shoulder
    far = np.linalg.norm(way, axis=1)
    along = (UPPER ** 2 - FORE ** 2 + far ** 2) / (2 * far)
    pole = np.array([0.35 * out, -1.0, -0.35])
    aside = unit(pole - unit(way) * (unit(way) @ pole)[:, None])
    elbow = shoulder + unit(way) * along[:, None] + aside * np.sqrt(np.maximum(UPPER ** 2 - along ** 2, 0.0))[:, None]
    fore = unit(wrist - elbow)
    # Together, the fingers point the same way, up and forward: aimed along the forearms they would cross.
    fingers = unit(fore * (1.0 - together[:, None]) + together[:, None] * np.array([0.0, 0.8, 0.6]))
    inwards = np.array([-out, 0.0, 0.0])
    palm = unit(inwards - fingers * (fingers @ inwards)[:, None])
    roll = 0.9 * np.sin(2.5 * t + side) * (1.0 - together)
    palm = palm * np.cos(roll)[:, None] + np.cross(fingers, palm) * np.sin(roll)[:, None]
    return shoulder, elbow, wrist, np.stack([np.cross(fingers, palm), fingers, palm], axis=-1)


def hands(t, shape):
    """Per side: (shoulder, elbow, wrist, points (T, 21, 3), the same read back to front)."""
    out = []
    for side in (0, 1):
        shoulder, elbow, wrist, turn = arm(side, t)
        apart = 1.0 - np.exp(-((t * FPS - np.mean(CLAP)) / 26.0) ** 8)  # 0: flat, while they clap
        close = apart * (0.5 + 0.5 * np.sin(3.0 * t + 0.7 * side))
        angles = np.zeros((len(t), hand_fit.ANGLES))
        for f in range(4):
            angles[:, 4 * f:4 * f + 4] = np.stack([0.15 * apart + 0.9 * close, 0.05 * np.sin(4 * t + f),
                                                   0.1 * apart + 1.2 * close, 0.1 * apart + 0.6 * close], axis=1)
        angles[:, hand_fit.THUMB + 2] = 0.3 * apart * np.sin(2 * t)
        # A relaxed thumb stands out of the palm: beside the hand while they clap, or it would go through the other.
        along = unit(hand_fit.THUMB_ALONG)
        beside = unit(along * [1.0, 1.0, 0.0])
        across = np.cross(along, beside)
        lay_down = across / np.linalg.norm(across) * np.arcsin(np.linalg.norm(across))
        angles[:, hand_fit.THUMB:hand_fit.THUMB + 3] += (1.0 - apart)[:, None] * (hand_fit.THUMB_REST.T @ lay_down)
        angles[:, hand_fit.THUMB + 3:] = np.stack([0.1 * apart + 0.5 * close, 0.1 * apart + 0.7 * close], axis=1)
        mirror = np.array([-1.0 if side == 0 else 1.0, 1.0, 1.0])
        local = hand_fit.hand_points(angles, shape) * mirror
        world = wrist[:, None] + local @ np.swapaxes(turn, 1, 2)
        flipped = wrist[:, None] + (local * [-1.0, 1.0, -1.0]) @ np.swapaxes(turn, 1, 2)
        out.append((shoulder, elbow, wrist, world, flipped))
    return out


def film(cams, truth, rng):
    """Per camera the 133 points and scores of every frame, as detect2d.py would give them."""
    views = []
    T = len(truth[0][2])
    hidden = np.zeros(T, bool)
    hidden[slice(*HIDDEN)] = True
    flipped = np.zeros(T, bool)
    flipped[slice(*FLIPPED)] = True
    for c, camera in enumerate(cams):
        points, scores = np.zeros((T, len(NAMES), 2)), np.zeros((T, len(NAMES)))
        away = [np.linalg.norm(hand[3][:, 9] - camera.center, axis=1) for hand in truth]
        for side, idx in enumerate((LEFT_HAND, RIGHT_HAND)):
            shoulder, elbow, wrist, world, back_to_front = truth[side]
            seen = world.copy()
            behind = hidden & (away[side] > away[1 - side])
            seen[behind] = truth[1 - side][3][behind]
            if c == 2 and side == 1:
                seen[flipped] = back_to_front[flipped]
            points[:, idx] = camera.project(seen.reshape(-1, 3)).reshape(T, 21, 2)
            scores[:, idx] = np.where(hidden & (c == 3), 1.0, 5.0)[:, None]
            for k, joint in ((5, shoulder), (7, elbow), (9, wrist)):
                points[:, k + side] = camera.project(joint)
                scores[:, k + side] = 5.0
        views.append((points + rng.normal(0.0, NOISE_PX, points.shape), scores))
    return views


def palm_axes(points, side):
    along = unit(points[:, 9] - points[:, 0])
    out = np.cross(points[:, 5] - points[:, 0], points[:, 17] - points[:, 0]) * (-1.0 if side == 0 else 1.0)
    out = unit(out - along * (out * along).sum(axis=1, keepdims=True))
    return np.stack([np.cross(along, out), along, out], axis=-1)


def degrees_between(a, b):
    return np.degrees(np.arccos(np.clip((np.einsum("tij,tij->t", a, b) - 1.0) / 2.0, -1.0, 1.0)))


def main():
    rng = np.random.default_rng(11)
    cams = [Camera({"name": f"cam{i + 1}", "width": SIZE[0], "height": SIZE[1], "K": c["K"], "dist": c["dist"],
                    "rvec": cv2.Rodrigues(c["R"])[0].ravel(), "tvec": c["t"]}) for i, c in enumerate(cameras())]
    shape = hand_fit.template_shape() * 1.07
    shape[13:16] *= 1.06  # a longer thumb than the template's
    t = np.arange(FRAMES) / FPS
    truth = hands(t, shape)
    views = film(cams, truth, rng)
    limits = np.full(len(NAMES), 35.0)
    limits[triangulate.HANDS] = 10.0
    X, valid, _, _ = triangulate.triangulate(cams, views, np.full(len(NAMES), 3.0), limits)
    triangulate.drop_bad_phalanges(X, valid, 0.4)
    body, kept = triangulate.fill_and_filter(X, valid, FPS, 10, 6.0, 8.0)
    valid[slice(*LOST), RIGHT_HAND[0]:RIGHT_HAND[-1] + 1] = False
    for frame, angle in TURNED.items():
        hand = truth[1][3][frame]
        axis = np.radians(angle) * unit(hand[9] - hand[0])
        X[frame, RIGHT_HAND], valid[frame, RIGHT_HAND] = (hand - hand[0]) @ hand_fit.rotation(axis).T + hand[0], True
    fitted = triangulate.fit_hands(cams, views, X, valid, body, kept, FPS, 3.0)

    failures = 0
    balls = [hand_fit._balls(hand[3]) for hand in truth]
    gap = np.linalg.norm(balls[0][:, :, None] - balls[1][:, None], axis=3)
    gap = (gap - hand_fit.BALL_RADIUS[:, None] - hand_fit.BALL_RADIUS).min()
    assert -0.002 < gap < 0.02, f"the made-up hands must touch without crossing: {1000 * gap:.0f} mm"

    def check(name, value, limit, unit_name):
        nonlocal failures
        ok = np.isfinite(value) and value <= limit
        failures += not ok
        print(f"{'ok  ' if ok else 'FAIL'} {name}: {value:.1f} {unit_name} (at most {limit:g})")

    hidden = np.zeros(FRAMES, bool)
    hidden[HIDDEN[0]:FLIPPED[1]] = True
    for side, name in enumerate(("left", "right")):
        world, (points, _, _) = truth[side][3], fitted[side]
        off = 1000.0 * np.linalg.norm(points - world, axis=2)
        check(f"{name} hand, its 21 points off, 95 %", np.percentile(off[~hidden], 95), 6.0, "mm")
        turned = degrees_between(palm_axes(points, side), palm_axes(world, side))
        check(f"{name} palm turned away, worst", turned[~hidden].max(), 8.0, "deg")
        check(f"{name} hand while they are together, points off, 95 %", np.percentile(off[hidden], 95), 20.0, "mm")
        check(f"{name} palm while they are together, worst", turned[hidden].max(), 20.0, "deg")
        bones = [k for k in range(1, 20) if k % 4]  # each phalanx, the thumb's metacarpal
        length = [np.linalg.norm(np.diff(p, axis=1), axis=2)[:, bones] for p in (points, world)]
        wrong = np.abs(np.median(length[0] - length[1], axis=0)).max()
        check(f"{name} hand, worst bone length", 1000.0 * wrong, 2.5, "mm")
    print("every check passes" if failures == 0 else f"{failures} checks fail")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
