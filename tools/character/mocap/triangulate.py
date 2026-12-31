#!/usr/bin/env python3
"""3D keypoints of one take from its calibrated, synchronised views.

For every frame of the first camera and every one of the 133 COCO-WholeBody points:
  - each view is read at the same instant (its sound delay, then refined: the delay that makes that view agree
    best with the others is searched within +-1.5 frames, the sound reaching each camera a few ms apart);
  - confidence-weighted linear triangulation (DLT) over the views that saw the point; the view that reprojects
    worst is dropped while it is more than --max-error off and two views remain. The limits are angles
    (milliradians = px per 1000 px of focal length), so they mean the same in 4K and in 1080p. They are loose on
    purpose for the body: RTMW places a hip or a shoulder a few centimetres differently from the front and from
    the side, and dropping the views that disagree leaves two close ones whose depth then jumps; all the views
    together average that out (hip jitter 10 mm -> 1 mm on a 1080p idle);
  - gaps up to --max-gap frames are filled, then a zero-phase Butterworth low-pass (--cutoff Hz) removes the
    jitter;
  - the body, from the head to the toes, is then laid on all the views again as bones of constant length
    (body_fit.py): bent down to the floor, the hips are read 10 cm off, each camera its own way, the thighs
    stretched, and with each ear seen by one camera only the head was lost;
  - the two hands are laid on all the views too, as jointed hands of constant size (hand_fit.py): no hole
    behind a finger or a box, no finger bent where none bends, two hands that touch without going through each
    other. Their 42 points and the body's two wrists come from that fit.
With --start / --end (seconds on the first camera), only that window is kept, and with --loop the two frames
near its ends whose poses (and speeds) match best become its first and last frames, so the clip loops.

usage: triangulate.py <take_dir> --calibration calibration.json [--start 3.2 --end 17.5 --loop]

Writes <take_dir>/<take>_kp3d.npz: keypoints (T, 133, 3) metres, world Y up, floor at Y = 0; valid (T, 133);
fps; names; source_frames (T,) the first camera's frame of each row; loop (bool); hand_model (2,) which hands
(left, right) were fitted; finger_axis (T, 2, 5, 3) what each fitted finger bends about; hand_views (T, 2) how many
cameras really saw each hand. Prints the spread of the bone lengths (a rigid bone that changes length is a bad
triangulation). Run with the mocap venv.
"""
import argparse
import json
import os
import warnings

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view
from scipy import signal

import body_fit
import hand_fit
from mocap_common import (BODY, BONES, CALIBRATION_POINTS, FACE, FEET, FLOOR_POINTS, LEFT_HAND, NAMES, RIGHT_HAND,
                          load_calibration, load_kp2d, load_session, sample_at, score_weight)

HANDS = LEFT_HAND + RIGHT_HAND
HEAD = list(range(0, 5)) + FACE


def views_at(session, take_dir, times, delays):
    """Per camera: 2D points and scores at the given first-camera times."""
    out = []
    for camera, delay in zip(session["cameras"], delays):
        kp, score = load_kp2d(take_dir, camera["name"])
        out.append(sample_at(kp, score, times + delay, session["fps"]))
    return out


def triangulate(cameras, views, min_score, max_error):
    """Batch DLT. views: per camera (points (T, K, 2), scores (T, K)). Returns X (T, K, 3), valid, used views,
    reprojection error (px).

    max_error is a number (milliradians: px per 1000 px of focal length) or an array (K,) of per-point limits;
    min_score too, a number or per point.
    """
    n_cams = len(cameras)
    T, K = views[0][1].shape
    norm = np.zeros((n_cams, T, K, 2))
    for c, (camera, (points, _)) in enumerate(zip(cameras, views)):
        norm[c] = camera.undistort(points.reshape(-1, 2)).reshape(T, K, 2)
    min_score = np.broadcast_to(np.asarray(min_score, np.float64), (K,))
    weight = np.stack([np.where(s >= min_score, score_weight(s), 0.0) for _, s in views])  # (C, T, K)
    P = np.stack([cam.projection() for cam in cameras])  # (C, 3, 4)
    focal_k = np.array([cam.K[0, 0] / 1000.0 for cam in cameras])  # px per milliradian
    use = weight > 0
    max_error = np.broadcast_to(np.asarray(max_error, np.float64), (K,))
    X = np.full((T, K, 3), np.nan)
    for _ in range(n_cams):
        rows_u = norm[..., 0, None] * P[:, None, None, 2, :] - P[:, None, None, 0, :]  # (C, T, K, 4)
        rows_v = norm[..., 1, None] * P[:, None, None, 2, :] - P[:, None, None, 1, :]
        w = (weight * use)[..., None]
        A = np.concatenate([rows_u * w, rows_v * w], axis=0)  # (2C, T, K, 4)
        A = np.moveaxis(A, 0, 2)  # (T, K, 2C, 4)
        _, _, vt = np.linalg.svd(A)
        H = vt[..., -1, :]
        with np.errstate(divide="ignore", invalid="ignore"):
            X = H[..., :3] / H[..., 3:4]
        enough = use.sum(axis=0) >= 2
        X[~enough] = np.nan
        # Reprojection error of every used view, in pixels.
        err = np.full((n_cams, T, K), np.inf)
        flat = X.reshape(-1, 3)
        finite = np.isfinite(flat).all(axis=1)
        for c, camera in enumerate(cameras):
            uv = np.full((flat.shape[0], 2), np.nan)
            uv[finite] = camera.project(flat[finite])
            e = np.linalg.norm(uv.reshape(T, K, 2) - views[c][0], axis=-1)
            depth = (flat @ camera.R.T + camera.tvec)[:, 2].reshape(T, K)
            e[depth <= 0] = np.inf
            err[c] = np.where(use[c], e, -1.0)
        angle = err / focal_k[:, None, None]
        worst = np.argmax(angle, axis=0)
        worst_err = np.take_along_axis(angle, worst[None], axis=0)[0]
        drop = (worst_err > max_error) & (use.sum(axis=0) > 2)
        if not drop.any():
            break
        t_idx, k_idx = np.nonzero(drop)
        use[worst[t_idx, k_idx], t_idx, k_idx] = False
    bad = (worst_err > max_error) | ~np.isfinite(X).all(axis=-1) | (use.sum(axis=0) < 2)
    X[bad] = np.nan
    return X, ~bad, use, np.where(use, err, np.nan)


WRIST_SURE = 4.0  # a wrist scored this much is read well enough on its own
HAND_PAST_WRIST = 0.056  # the hand's first point is this share of the forearm past the body's wrist (1.7 cm)


def wrists_from_hands(views):
    """The views with each wrist taken from the hand where a camera reads the hand better than the wrist.

    Arms folded, the fist that comes out from under the other arm is plain to see (3.4 to 4.2) while its wrist is
    hidden: that camera's guess of it, right, scored 2.8 and did not count, the camera at the back drew one where
    there is none, and the forearm swung 25 cm forward.
    """
    out = []
    for points, scores in views:
        points, scores = points.copy(), scores.copy()
        for side, hand in enumerate((LEFT_HAND, RIGHT_HAND)):
            elbow, wrist = 7 + side, 9 + side
            sure = np.median(scores[:, hand], axis=1)
            better = (scores[:, wrist] < WRIST_SURE) & (sure > scores[:, wrist])
            start = points[:, hand[0]]
            points[better, wrist] = (start + HAND_PAST_WRIST * (points[:, elbow] - start))[better]
            scores[better, wrist] = sure[better]
        out.append((points, scores))
    return out


FAINT_WRIST = 2.3  # a wrist scored between this and --min-score is heard...
FAINT_ERROR = 8.0  # ...when all the cameras that read it and this one see one point, no further than this (mrad)...
FAINT_FOREARM = 0.12  # ...at the end of a forearm of its length, give or take this share


def hear_faint_wrists(cameras, views, X, valid, use, min_score):
    """Raise to min_score the wrists a camera read a little under it where it says the same as the others. Returns the
    number of them per camera and side.

    A hand put on the back of the head is seen from the front and from behind only: along the line between these two
    cameras its place is not known, and the hand floated 8 cm behind the head. The camera on the side reads a wrist half
    hidden by the head, rightly but not surely (2.6 to 2.8, when two thirds of such readings are wrong)."""
    P = np.stack([camera.projection() for camera in cameras])
    heard = np.zeros((len(cameras), 2), int)
    for side in (0, 1):
        elbow, wrist = 7 + side, 9 + side
        known = valid[:, wrist] & valid[:, elbow]
        if not known.any():
            continue
        forearm = np.linalg.norm(X[:, wrist] - X[:, elbow], axis=1)
        length = np.median(forearm[known])
        seen = np.stack([camera.undistort(points[:, wrist]) for camera, (points, _) in zip(cameras, views)])
        rows = np.stack([seen[..., k, None] * P[:, None, 2] - P[:, None, k] for k in (0, 1)], axis=2)  # (C, T, 2, 4)
        for c, (_, scores) in enumerate(views):
            faint = known & (scores[:, wrist] >= FAINT_WRIST) & (scores[:, wrist] < min_score) & ~use[c, :, wrist]
            for t in np.nonzero(faint)[0]:
                with_it = np.nonzero(use[:, t, wrist])[0].tolist() + [c]
                point = np.linalg.svd(rows[with_it, t].reshape(-1, 4))[2][-1]
                point = point[:3] / point[3]
                at = P[with_it, :, :3] @ point + P[with_it, :, 3]
                error = 1000.0 * np.linalg.norm(at[:, :2] / at[:, 2:] - seen[with_it, t], axis=1)
                off = abs(np.linalg.norm(point - X[t, elbow]) / length - 1.0)
                if error.max() < FAINT_ERROR and off < FAINT_FOREARM:
                    scores[t, wrist] = min_score
                    heard[c, side] += 1
    return heard


TORSO_MARGIN = 1.4  # the torso quad (shoulders, hips) widened this much: the body and arms are wider than its joints


def hidden_hands(cameras, X):
    """(C, T, 2) True where the torso stands between a camera and a hand (left, right).

    RTMW draws a whole hand, with a confident score, where it expects one: seen from behind, a hand held in front
    of the belly comes back as a sure hand on the person's back, and mixed with the cameras that really see it, it
    pulls the knuckles, the forearm's twist and the fingers anywhere. The torso is well triangulated, so the
    line from each camera to each wrist is tested against it: crossing the torso (shoulders and hips, widened by
    TORSO_MARGIN) before reaching the wrist means that camera cannot see the hand.
    """
    T = X.shape[0]
    ls, rs, lh, rh = X[:, 5], X[:, 6], X[:, 11], X[:, 12]
    centre = (ls + rs + lh + rh) / 4.0
    corners = [centre + TORSO_MARGIN * (q - centre) for q in (ls, rs, rh, lh)]
    normal = np.cross(corners[1] - corners[0], corners[3] - corners[0])
    hidden = np.zeros((len(cameras), T, 2), bool)
    for c, camera in enumerate(cameras):
        eye = camera.center
        for side, wrist in enumerate((X[:, 9], X[:, 10])):
            ray = wrist - eye
            denom = (normal * ray).sum(axis=1)
            with np.errstate(divide="ignore", invalid="ignore"):
                t = (normal * (corners[0] - eye)).sum(axis=1) / denom
            hit = eye + t[:, None] * ray
            crosses = np.isfinite(t) & (t > 0.0) & (t < 0.97)
            inside = np.ones(T, bool)
            for a, b in zip(corners, corners[1:] + corners[:1]):
                inside &= (np.cross(b - a, hit - a) * normal).sum(axis=1) >= 0.0
            hidden[c, :, side] = crosses & inside & np.isfinite(wrist).all(axis=1)
    return hidden


def refine_delays(cameras, session, take_dir, times, delays, min_score, max_error):
    """Per camera (but the first), the delay within +-1.5 frames that reprojects the body best."""
    fps = session["fps"]
    delays = list(delays)
    sub = times[::2]
    for c in range(1, len(cameras)):
        best = None
        for shift in np.arange(-1.5, 1.51, 0.1):
            trial = list(delays)
            trial[c] = delays[c] + shift / fps
            views = views_at(session, take_dir, sub, trial)
            views = [(p[:, CALIBRATION_POINTS], s[:, CALIBRATION_POINTS]) for p, s in views]
            _, _, use, err = triangulate(cameras, views, min_score, max_error)
            e = err[c][use[c]]
            e = e[np.isfinite(e)]
            if e.size < 50:
                continue
            score = np.median(e)
            if best is None or score < best[0]:
                best = (score, shift)
        if best is not None:
            print(f"  {cameras[c].name}: sound delay {delays[c] * fps:+.2f} frames -> "
                  f"{(delays[c] + best[1] / fps) * fps:+.2f} frames (median {best[0]:.2f} px)")
            delays[c] += best[1] / fps
    return delays


def finger_chains():
    """Per hand and finger, the 5 point indices wrist -> tip."""
    chains = []
    for base in (LEFT_HAND[0], RIGHT_HAND[0]):
        for finger in range(5):
            chains.append([base] + [base + 1 + finger * 4 + k for k in range(4)])
    return chains


def drop_bad_phalanges(X, valid, tolerance):
    """A finger point whose segment from the previous point is more than `tolerance` (fraction) off that
    segment's median length is a bad triangulation: it is dropped (the gap filling and the filter replace it).
    The palm is rigid too: when the span between the index and little knuckles is off, both go. Spikes go
    next: a point more than 2 cm off the median of its 9-frame neighbourhood is dropped."""
    dropped = 0
    checks = []  # (a, b, points dropped when a-b is off)
    for chain in finger_chains():
        checks += [(a, b, (b,)) for a, b in zip(chain[:-1], chain[1:])]
    for base in (LEFT_HAND[0], RIGHT_HAND[0]):
        checks += [(base + 5, base + 17, (base + 5, base + 17)), (base, base + 9, (base + 9,))]
    for a, b, victims in checks:
        length = np.linalg.norm(X[:, b] - X[:, a], axis=-1)
        ok = valid[:, a] & valid[:, b]
        if ok.sum() < 10:
            continue
        median = np.median(length[ok])
        bad = ok & (np.abs(length - median) > tolerance * median)
        for victim in victims:
            valid[bad, victim] = False
        dropped += int(bad.sum()) * len(victims)
    for k in HANDS:
        if valid[:, k].sum() < 10:
            continue
        track = np.pad(np.where(valid[:, k, None], X[:, k], np.nan), ((4, 4), (0, 0)), mode="edge")
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", RuntimeWarning)  # all-NaN windows stay NaN
            smooth = np.nanmedian(sliding_window_view(track, 9, axis=0), axis=-1)
        far = valid[:, k] & (np.linalg.norm(X[:, k] - smooth, axis=-1) > 0.02)
        valid[far, k] = False
        dropped += int(far.sum())
    X[~valid] = np.nan
    return dropped


def fill_and_filter(X, valid, fps, max_gap, cutoff, hand_cutoff):
    T, K, _ = X.shape
    out = X.copy()
    ok = valid.copy()
    frames = np.arange(T)
    for k in range(K):
        good = ok[:, k]
        if good.sum() < 2:
            continue
        # Fill the short holes linearly.
        holes = ~good
        labels = np.cumsum(np.r_[0, np.diff(holes.astype(int)) != 0])
        for label in np.unique(labels[holes]):
            span = np.nonzero(labels == label)[0]
            if span[0] == 0 or span[-1] == T - 1 or span.size > max_gap:
                continue
            for d in range(3):
                out[span, k, d] = np.interp(span, frames[good], out[good, k, d])
            ok[span, k] = True
        # Low-pass every run of valid frames long enough for the filter.
        fc = hand_cutoff if k in HANDS else cutoff
        sos = signal.butter(2, fc, fs=fps, output="sos")
        runs = np.cumsum(np.r_[0, np.diff(ok[:, k].astype(int)) != 0])
        for label in np.unique(runs[ok[:, k]]):
            span = np.nonzero(runs == label)[0]
            if span.size > 15:
                out[span, k] = signal.sosfiltfilt(sos, out[span, k], axis=0)
    out[~ok] = np.nan
    return out, ok


def fit_body(cameras, views, X, err, body, fps, min_scores, max_gap):
    """The body as bones of constant length on all the views (body_fit.py). X, err: the points triangulated one by one
    and how far each view is from them (px), for the bones' lengths; body: the filtered ones, where the fit starts.
    Returns its joints (T, 23, 3), COCO-WholeBody points 0 to 22 (NaN: one no two cameras ever agreed on), and the
    frames (T,) two cameras saw the person on (or between two of them, no more than max_gap apart)."""
    joints = slice(0, body_fit.COUNT)
    focal_k = np.array([camera.K[0, 0] / 1000.0 for camera in cameras])[:, None, None]
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", RuntimeWarning)  # a joint no view is used for stays NaN
        apart = np.sqrt(np.nanmean((err[:, :, joints] / focal_k) ** 2, axis=0))
    points, lengths, error = body_fit.fit(cameras, views, X[:, joints], apart, body[:, joints], min_scores,
                                          score_weight, fps)
    print("body (cm): " + ", ".join(f"{bone[0]} {100 * length:.1f}" for bone, length in zip(body_fit.BONES, lengths)))
    parts = (("face", [0, 1, 2]), ("ears", [3, 4]), ("shoulders", [5, 6]), ("elbows", [7, 8]), ("wrists", [9, 10]),
             ("hips", [11, 12]), ("knees", [13, 14]), ("ankles", [15, 16]), ("feet", FEET))
    for c, camera in enumerate(cameras):
        print(f"  {camera.name}: median error (mrad) "
              + ", ".join(f"{name} {np.nanmedian(error[c][:, part]):.1f}" for name, part in parts
                          if np.isfinite(error[c][:, part]).any()))
    below = np.isfinite(error[:, :, 5:])  # the head left out: a person seen from behind has none
    seen = np.nonzero((below.sum(axis=2) >= below.shape[2] // 2).sum(axis=0) >= 2)[0]
    known = np.zeros(len(points), bool)
    known[seen] = True
    for before, after in zip(seen[:-1], seen[1:]):
        if after - before - 1 <= max_gap:
            known[before:after] = True
    return points, known


def fit_hands(cameras, views, X, valid, body, body_valid, fps, min_score):
    """The hands as jointed models on all the views (hand_fit.py). X, valid: the points triangulated one by one,
    where the fit starts; body, body_valid: the filtered ones, for the arms the hands hang from. Returns per hand
    (None: never seen well enough) its points (T, 21, 3), what its fingers bend about (T, 5, 3) and the number of
    cameras that saw it (T,)."""
    arms = [tuple(np.where(body_valid[:, k, None], body[:, k], np.nan) for k in (5 + side, 7 + side, 9 + side))
            for side in (0, 1)]
    hands = hand_fit.build_hands(cameras, views, X, valid, (LEFT_HAND, RIGHT_HAND), (9, 10), min_score, score_weight,
                                 fps, arms)
    if all(hand is None for hand in hands):
        return hands
    shape = hand_fit.fit(hands, fps)
    lengths = 1000.0 * shape[13:].reshape(5, 3)
    print("hands: palm " + f"{100 * np.linalg.norm(hand_fit.palm_of(shape)[2]):.1f} cm, phalanges (mm) "
          + ", ".join(f"{name} {'/'.join(f'{v:.0f}' for v in row)}"
                      for name, row in zip(("thumb", "index", "middle", "ring", "little"), lengths)))
    out = []
    for name, hand in zip(("left", "right"), hands):
        if hand is None:
            print(f"{name} hand: never seen well enough, left as triangulated")
            out.append(None)
            continue
        trusted = hand.view_weight * hand.trust > 0.3
        errors = []
        for c, camera in enumerate(cameras):
            seen = (hand.weight[c, :, :hand_fit.POINTS] > 0) & trusted[c][:, None]
            error = np.median(hand.error[c, :, :hand_fit.POINTS][seen]) if seen.any() else np.nan
            errors.append(f"{camera.name} {error:.1f} mrad ({100 * trusted[c].mean():.0f} %)")
        count = trusted.sum(axis=0)
        print(f"{name} hand: seen by two cameras or more on {100 * (count >= 2).mean():.0f} % of the frames; "
              f"median error per camera (frames where it sees the hand): " + ", ".join(errors))
        out.append((hand.world(hand_fit.hand_points(hand.angles, shape)), hand.bend_axes(), count))
    return out


def loop_points(X, fps, start, end, window_s):
    """Frames a near start and b near end whose poses (hips-relative) and speeds match best."""
    w = int(round(window_s * fps))
    keys = BODY + FEET
    hips = 0.5 * (X[:, 11] + X[:, 12])
    rel = X[:, keys] - hips[:, None] * np.array([1, 0, 1])  # keep the height, drop the place on the floor
    vel = np.gradient(rel, axis=0) * fps
    best = None
    for a in range(max(0, start - w), min(len(X), start + w + 1)):
        for b in range(max(0, end - w), min(len(X), end + w + 1)):
            if b - a < fps:
                continue
            pose = np.nanmean(np.linalg.norm(rel[a] - rel[b], axis=-1))
            speed = np.nanmean(np.linalg.norm(vel[a] - vel[b], axis=-1))
            cost = pose + 0.1 * speed
            if np.isfinite(cost) and (best is None or cost < best[0]):
                best = (cost, a, b, pose, speed)
    return best


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("take", help="take folder (session.json + <cam>_kp2d.npz)")
    parser.add_argument("--calibration", required=True)
    parser.add_argument("--start", type=float, help="first second kept (first camera's clock)")
    parser.add_argument("--end", type=float, help="last second kept (first camera's clock)")
    parser.add_argument("--loop", action="store_true", help="pick loop points within --loop-window of the ends")
    parser.add_argument("--loop-window", type=float, default=0.5, help="seconds searched around each end")
    parser.add_argument("--head-min-score", type=float, default=4.0,
                        help="RTMW score below which a view's head and face points are ignored: a camera behind the "
                             "person guesses a nose (~3.3) on the back of the head, which flips the face round")
    parser.add_argument("--min-score", type=float, default=3.0,
                        help="RTMW score below which a view is ignored (a seen point scores 4-7, a guess 0-2.5)")
    parser.add_argument("--max-error", type=float, default=35.0,
                        help="milliradians (px per 1000 px of focal: ~38 px in 1080p, ~95 px in 4K at 70 deg); a "
                             "view that reprojects worse is dropped. Body and feet")
    parser.add_argument("--head-max-error", type=float, default=55.0,
                        help="milliradians, for the head and face: front and back views place them differently")
    parser.add_argument("--hand-max-error", type=float, default=10.0,
                        help="milliradians, for the fingers: small, a loose limit would let a wrong view bend them")
    parser.add_argument("--phalanx-tolerance", type=float, default=0.4,
                        help="a finger segment this far (fraction) from its median length drops its far point")
    parser.add_argument("--max-gap", type=int, default=10, help="frames; longer holes stay holes")
    parser.add_argument("--cutoff", type=float, default=6.0, help="Hz, body low-pass")
    parser.add_argument("--hand-cutoff", type=float, default=8.0, help="Hz, finger low-pass (hands not fitted)")
    parser.add_argument("--no-body-fit", action="store_true",
                        help="keep the body's joints as triangulated one by one (to compare)")
    parser.add_argument("--no-hand-fit", action="store_true",
                        help="keep the hands' points as triangulated one by one (to compare)")
    parser.add_argument("--no-refine-sync", action="store_true", help="keep the sound delays as they are")
    args = parser.parse_args()

    take_dir = os.path.abspath(os.path.expanduser(args.take))
    session = load_session(take_dir)
    calibration, cameras = load_calibration(os.path.expanduser(args.calibration))
    by_name = {c.name: c for c in cameras}
    cameras = [by_name[c["name"]] for c in session["cameras"]]
    fps = session["fps"]
    frames = session["cameras"][0]["frames"]
    times = np.arange(frames) / fps
    delays = [c["delay_s"] for c in session["cameras"]]
    if not args.no_refine_sync:
        print("refining the synchronisation")
        delays = refine_delays(cameras, session, take_dir, times, delays, args.min_score, args.max_error)

    views = wrists_from_hands(views_at(session, take_dir, times, delays))
    limits = np.full(len(NAMES), args.max_error)
    limits[HEAD] = args.head_max_error
    limits[HANDS] = args.hand_max_error
    min_scores = np.full(len(NAMES), args.min_score)
    min_scores[HEAD] = args.head_min_score
    X, valid, use, err = triangulate(cameras, views, min_scores, limits)
    # A second pass without the hands the torso hides from a camera (see hidden_hands).
    hidden = hidden_hands(cameras, X)
    for c, (points, scores) in enumerate(views):
        scores = scores.copy()
        for side, hand in enumerate((LEFT_HAND, RIGHT_HAND)):
            for k in hand + [9 + side]:
                scores[hidden[c, :, side], k] = 0.0
        views[c] = (points, scores)
    for c, camera in enumerate(cameras):
        print(f"{camera.name}: left hand hidden by the torso on {100 * hidden[c, :, 0].mean():.0f} % of the frames, "
              f"right hand on {100 * hidden[c, :, 1].mean():.0f} %")
    X, valid, use, err = triangulate(cameras, views, min_scores, limits)
    heard = hear_faint_wrists(cameras, views, X, valid, use, args.min_score)
    if heard.any():
        print("faint wrists that agree with the others (frames, left / right): "
              + ", ".join(f"{camera.name} {a} / {b}" for camera, (a, b) in zip(cameras, heard)))
        X, valid, use, err = triangulate(cameras, views, min_scores, limits)
    for c, camera in enumerate(cameras):
        e = err[c][np.isfinite(err[c])]
        body = err[c][:, CALIBRATION_POINTS]
        body = body[np.isfinite(body)]
        print(f"{camera.name}: used for {100 * use[c].mean():.0f} % of the points, median error "
              f"{np.median(e):.2f} px (body {np.median(body):.2f} px)")
    dropped = drop_bad_phalanges(X, valid, args.phalanx_tolerance)
    print(f"fingers: {dropped} implausible finger points dropped")
    raw_valid = valid.copy()
    filtered, kept = fill_and_filter(X, valid, fps, args.max_gap, args.cutoff, args.hand_cutoff)
    if not args.no_body_fit:
        joints = slice(0, body_fit.COUNT)
        points, known = fit_body(cameras, views, X, err, filtered, fps, min_scores, args.max_gap)
        filtered[:, joints] = np.where(known[:, None, None], points, np.nan)
        kept[:, joints] = np.isfinite(filtered[:, joints]).all(axis=2)
    fitted = [None, None]
    if not args.no_hand_fit:
        fitted = fit_hands(cameras, views, X, valid, filtered, kept, fps, args.min_score)
    X, valid = filtered, kept
    finger_axis = np.zeros((frames, 2, 5, 3), np.float32)
    hand_views = np.zeros((frames, 2), np.int32)
    for side, (hand, fit) in enumerate(zip((LEFT_HAND, RIGHT_HAND), fitted)):
        if fit is None:
            continue
        X[:, hand], finger_axis[:, side], hand_views[:, side] = fit
        valid[:, hand] = True
        # The hand hangs from the forearm: one wrist for both, the fit's (it was laid on the body's wrist too).
        X[:, 9 + side], valid[:, 9 + side] = X[:, hand[0]], True

    first, last = 0, frames - 1
    if args.start is not None:
        first = int(round(args.start * fps))
    if args.end is not None:
        last = min(frames - 1, int(round(args.end * fps)))
    loop = False
    if args.loop:
        found = loop_points(X, fps, first, last, args.loop_window)
        if found is None:
            raise SystemExit("no loop point found: is the body triangulated near the ends?")
        _, first, last, pose, speed = found
        loop = True
        print(f"loop: frames {first} -> {last} ({first / fps:.2f} s -> {last / fps:.2f} s, "
              f"{(last - first) / fps:.2f} s), pose gap {100 * pose:.1f} cm, speed gap {100 * speed:.1f} cm/s")
    keep = slice(first, last + 1)
    X, valid = X[keep], valid[keep]
    finger_axis, hand_views = finger_axis[keep], hand_views[keep]

    print("bone lengths (mean / spread):")
    for name, (a, b) in BONES.items():
        length = np.linalg.norm(X[:, a] - X[:, b], axis=-1)
        length = length[np.isfinite(length)]
        if length.size:
            print(f"  {name:12s} {100 * length.mean():5.1f} cm  +-{100 * length.std():.1f} cm")
    feet = X[:, FLOOR_POINTS, 1]
    print(f"toes and heels height: median {100 * np.nanmedian(feet):.1f} cm, lowest 5 % "
          f"{100 * np.nanpercentile(feet, 5):.1f} cm")
    for part, idx in (("body", BODY), ("feet", FEET), ("left hand", LEFT_HAND), ("right hand", RIGHT_HAND)):
        print(f"{part}: {100 * valid[:, idx].mean():.0f} % triangulated "
              f"({100 * raw_valid[keep][:, idx].mean():.0f} % before filling)")

    out = os.path.join(take_dir, f"{session['take']}_kp3d.npz")
    np.savez_compressed(out, keypoints=X.astype(np.float32), valid=valid, fps=np.array([fps], np.float32),
                        names=np.array(NAMES), source_frames=np.arange(first, last + 1, dtype=np.int32),
                        loop=np.array([loop]), hand_model=np.array([fit is not None for fit in fitted]),
                        finger_axis=finger_axis, hand_views=hand_views)
    with open(os.path.join(take_dir, "sync_refined.json"), "w") as f:
        json.dump({c["name"]: d for c, d in zip(session["cameras"], delays)}, f, indent=1)
    print(f"wrote {out} ({X.shape[0]} frames)")


if __name__ == "__main__":
    main()
