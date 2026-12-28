#!/usr/bin/env python3
"""Calibrate the fixed cameras on the ChArUco boards of charuco_board.py, filmed at the start of a session.

The calibration take is one video per camera, synchronised by sync.py like any take, in which:
  1. the NEAR board went in front of each camera in turn, 50-80 cm away, through the whole picture and tilted
     up to 60 deg (-> the lens of each camera: focal length, principal point, distortion). Closer and more
     tilted pins the focal length: at 1-1.6 m an A4 sheet leaves it +-20 px, at 50-80 cm +-3 px;
  2. a board (the LARGE one if made, else the near one, carried close to each pair of cameras) was seen by
     two cameras or more at once (-> where the cameras stand relative to each other);
  3. optionally, the LARGE board lay flat on the floor for a few seconds (-> the floor, Y up, the origin).

Steps:
  - ChArUco corners in every few frames of each camera (cached in <take>/<cam>_charuco.npz);
  - per camera, cv2.calibrateCamera on about 60 views chosen to cover the whole picture at several tilts;
  - the board's pose in every view (PnP), the cameras chained to the first one through the pairs that saw the
    same board at the same instant, then one bundle adjustment of the camera poses, every board pose and
    where each sheet sits on the large board; lenses are kept from step 1. Only the instants when the board
    is STILL count (corners moving < 1 px per frame): the sound syncs the cameras to about a frame, so a
    moving board would be seen at a different place by each camera. Pause the board at every position;
  - with --body, the person's joints of a few takes join the adjustment: they tie cameras that never saw a
    board together (the board alone sets the metre);
  - world: Y up, origin on the floor board (or the floor under the feet with --body), X along the first
    camera's right.

usage: calibrate_charuco.py <work>/<calib_take> --board <work>/board/board.json --square-mm 45.0
           --out <work>/calibration.json [--body <work>/<take> ...] [--height 1.86]

Writes the calibration.json that triangulate.py and overlay.py read (same format as calibrate.py's), and
prints per camera: views kept, lens fit (px), bundle error (px), position.
Run with the mocap venv (see README.md).
"""
import argparse
import json
import multiprocessing
import os
import sys
import time

import cv2
import numpy as np
from scipy import sparse
from scipy.optimize import least_squares
from scipy.optimize._numdiff import approx_derivative, group_columns
from scipy.sparse import coo_matrix
from scipy.sparse.linalg import spsolve
from scipy.spatial.transform import Rotation

from charuco_board import groups_of, load_board
from mocap_common import UNDISTORT_CRITERIA, load_session

MIN_CORNERS_LENS = 8  # a view for the lens fit needs this many corners (and not all on one line)
MIN_CORNERS_POSE = 6
LENS_MAX_MOTION_PX = 3.0  # corner travel to the next frame: more = blurred
STILL_PX = 1.0  # corner travel per frame of a board that counts as still for the extrinsics
POSE_MAX_ERROR_PX = 2.0
CELLS = (4, 3)  # picture cells the lens views must spread over
EYE_HEIGHT_RATIO = 0.936
FLOOR_CLEARANCE_M = 0.5  # a floor board has every camera on one side of it, this far at least
FLOOR_GROUP_M = 0.05  # flat board poses this close (and FLOOR_GROUP_DEG) are one resting place
FLOOR_GROUP_DEG = 5.0
FLOOR_TAKE_CLEARANCE_M = 0.05  # in a take filmed for the floor (--floor-take)
STILL_UPSCALE = 4  # a still, far board is read on its averaged picture enlarged this much
BODY_WEIGHT = 0.15  # a body joint is placed to ~5 px, a board corner to ~0.3 px


# ---------------------------------------------------------------------------------------------- detection

def detect_image(gray, sheets, aruco_detector, charuco_detectors):
    """[(sheet index, corner ids (n,), pixels (n, 2))] for every sheet found in a picture."""
    corners, ids, _ = aruco_detector.detectMarkers(gray)
    if ids is None:
        return []
    ids = ids.ravel()
    found = []
    for sheet, detector in zip(sheets, charuco_detectors):
        mask = (ids >= sheet.ids[0]) & (ids <= sheet.ids[-1])
        if mask.sum() < 2:
            continue
        marker_corners = tuple(c for c, m in zip(corners, mask) if m)
        charuco_corners, charuco_ids, _, _ = detector.detectBoard(
            gray, markerCorners=marker_corners, markerIds=ids[mask].reshape(-1, 1))
        if charuco_ids is None or len(charuco_ids) < 4:
            continue
        found.append((sheet.index, charuco_ids.ravel().astype(np.int32), charuco_corners.reshape(-1, 2)))
    return found


def make_detectors(sheets):
    params = cv2.aruco.DetectorParameters()
    # The default smallest marker is 3 % of the picture's largest side, 115 px of perimeter in 4K: the large
    # board's markers across the room are smaller. 1 % = 10 px a side, about the smallest readable 4 x 4 code.
    params.minMarkerPerimeterRate = 0.01
    aruco = cv2.aruco.ArucoDetector(sheets[0].dictionary, params)
    return aruco, [cv2.aruco.CharucoDetector(s.board) for s in sheets]


def needed_frames(camera, ref_frames, fps, step):
    """Frames of this camera around every step-th reference instant (both neighbours, to interpolate)."""
    times = np.arange(0, ref_frames, step) / fps
    lower = np.floor((times + camera["delay_s"]) * fps).astype(int)
    lower = lower[(lower >= 0) & (lower + 1 < camera["frames"])]
    return np.unique(np.r_[lower, lower + 1])


def detect_camera(job):
    """Runs in a worker: every needed frame of one camera -> flat arrays, cached in an .npz."""
    camera, board_path, wanted, cache = job
    cv2.setNumThreads(2)
    if os.path.exists(cache):
        data = np.load(cache)
        if data["wanted"].shape == wanted.shape and (data["wanted"] == wanted).all():
            return {k: data[k] for k in ("frame", "sheet", "corner", "xy")}
    sheets = load_board(board_path)
    aruco, charuco = make_detectors(sheets)
    capture = cv2.VideoCapture(camera["video"])
    wanted_set = set(int(f) for f in wanted)
    last = int(wanted.max()) if wanted.size else -1
    frames, sheet_of, corner_of, pixels = [], [], [], []
    start = time.time()
    for frame in range(last + 1):
        if frame not in wanted_set:
            if not capture.grab():
                break
            continue
        ok, image = capture.read()
        if not ok:
            break
        gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
        for sheet, ids, xy in detect_image(gray, sheets, aruco, charuco):
            frames.append(np.full(ids.size, frame, np.int32))
            sheet_of.append(np.full(ids.size, sheet, np.int16))
            corner_of.append(ids)
            pixels.append(xy.astype(np.float32))
        if frame % 300 == 0:
            print(f"  {camera['name']}: frame {frame}/{last} ({frame / max(1e-6, time.time() - start):.0f} fps)",
                  flush=True)
    capture.release()
    out = {"frame": np.concatenate(frames) if frames else np.zeros(0, np.int32),
           "sheet": np.concatenate(sheet_of) if sheet_of else np.zeros(0, np.int16),
           "corner": np.concatenate(corner_of) if corner_of else np.zeros(0, np.int32),
           "xy": np.concatenate(pixels) if pixels else np.zeros((0, 2), np.float32)}
    np.savez_compressed(cache, wanted=wanted, **out)
    print(f"  {camera['name']}: {len(np.unique(out['frame']))} frames with a board, {time.time() - start:.0f} s")
    return out


def by_frame(flat):
    """{frame: {sheet: (corner ids, pixels)}} from the flat detection arrays."""
    out = {}
    if flat["frame"].size == 0:
        return out
    key = flat["frame"].astype(np.int64) * 1000 + flat["sheet"]
    order = np.argsort(key, kind="stable")
    key = key[order]
    starts = np.r_[0, np.nonzero(np.diff(key))[0] + 1]
    ends = np.r_[starts[1:], key.size]
    for s, e in zip(starts, ends):
        idx = order[s:e]
        frame, sheet = int(flat["frame"][idx[0]]), int(flat["sheet"][idx[0]])
        out.setdefault(frame, {})[sheet] = (flat["corner"][idx], flat["xy"][idx].astype(np.float64))
    return out


def motion(a, b):
    """Median corner travel (px) between two detections of a sheet, over the corners both hold."""
    common, ia, ib = np.intersect1d(a[0], b[0], return_indices=True)
    if common.size < 4:
        return np.inf, common, ia, ib
    return float(np.median(np.linalg.norm(a[1][ia] - b[1][ib], axis=1))), common, ia, ib


# ---------------------------------------------------------------------------------------------- lens

def tilt_deg(rvec):
    """Angle between the board's normal and the camera's axis."""
    normal = cv2.Rodrigues(rvec)[0][:, 2]
    return float(np.degrees(np.arccos(min(1.0, abs(normal[2])))))


def pick_views(views, size, max_views, key):
    """Round robin over buckets (key(view)), the views with most corners first."""
    buckets = {}
    for v in sorted(views, key=lambda v: -len(v["ids"])):
        buckets.setdefault(key(v), []).append(v)
    picked = []
    while len(picked) < max_views and any(buckets.values()):
        for k in list(buckets):
            if buckets[k] and len(picked) < max_views:
                picked.append(buckets[k].pop(0))
    return picked


def cell_of(v, size):
    centre = v["xy"].mean(axis=0)
    return (min(CELLS[0] - 1, int(centre[0] / size[0] * CELLS[0])),
            min(CELLS[1] - 1, int(centre[1] / size[1] * CELLS[1])))


def run_lens_fit(views, sheets, size, flags, guess=None):
    obj = [sheets[v["sheet"]].corners_m()[v["ids"]].astype(np.float32) for v in views]
    img = [v["xy"].astype(np.float32).reshape(-1, 1, 2) for v in views]
    K0, dist0 = (None, None) if guess is None else (guess[0].copy(), guess[1].copy().reshape(1, -1))
    rms, K, dist, rvecs, _, _, _, per_view = cv2.calibrateCameraExtended(obj, img, size, K0, dist0, flags=flags)
    return rms, K, dist.ravel(), rvecs, per_view.ravel()


def lens_prior(path, size):
    """(K guess, distortion) from an earlier calibration of the same camera model: the median of its cameras'
    distortion coefficients (they are per lens model, not per resolution), the focal length scaled to `size`."""
    with open(os.path.expanduser(path)) as f:
        cameras = json.load(f)["cameras"]
    dist = np.median(np.array([c["dist"][:5] for c in cameras], np.float64), axis=0)
    focal = float(np.median([c["K"][0][0] / c["width"] for c in cameras])) * size[0]
    return np.array([[focal, 0, size[0] / 2.0], [0, focal, size[1] / 2.0], [0, 0, 1.0]]), dist


def calibrate_lens(name, size, detections, sheets, max_views, rational, prior=None):
    """Intrinsics of one camera from its sharp, non-degenerate views of any sheet. With `prior` (lens_prior), the
    distortion is the prior's and only the focal length and the centre are fitted: what a board that stayed in
    the middle of the picture can tell."""
    frames = sorted(detections)
    views = []
    for i, frame in enumerate(frames):
        for sheet, det in detections[frame].items():
            if len(det[0]) < MIN_CORNERS_LENS or sheets[sheet].board.checkCharucoCornersCollinear(det[0]):
                continue
            # Sharp when a neighbouring frame shows the corners (nearly) where they are.
            near = [detections.get(f, {}).get(sheet) for f in (frame - 1, frame + 1)]
            travel = [motion(det, n)[0] for n in near if n is not None]
            if travel and min(travel) > LENS_MAX_MOTION_PX:
                continue
            views.append({"frame": frame, "sheet": sheet, "ids": det[0], "xy": det[1]})
    if len(views) < 6:
        raise SystemExit(f"{name}: only {len(views)} sharp views of a board for the lens, film the near board "
                         "slowly in front of it")
    flags = cv2.CALIB_RATIONAL_MODEL if rational else 0
    if prior is not None:
        flags = (cv2.CALIB_USE_INTRINSIC_GUESS | cv2.CALIB_FIX_K1 | cv2.CALIB_FIX_K2 | cv2.CALIB_FIX_K3
                 | cv2.CALIB_FIX_TANGENT_DIST | cv2.CALIB_FIX_ASPECT_RATIO)
    first = pick_views(views, size, max_views, lambda v: cell_of(v, size))
    _, K, dist, _, _ = run_lens_fit(first, sheets, size, flags, prior)
    for v in views:  # tilt of every candidate, from the first fit
        obj = sheets[v["sheet"]].corners_m()[v["ids"]]
        ok, rvec, _ = cv2.solvePnP(obj, v["xy"], K, dist, flags=cv2.SOLVEPNP_IPPE)
        v["tilt"] = tilt_deg(rvec) if ok else 0.0
    picked = pick_views(views, size, max_views, lambda v: (cell_of(v, size), min(2, int(v["tilt"] // 20))))
    rms, K, dist, _, per_view = run_lens_fit(picked, sheets, size, flags, prior)
    keep = per_view <= max(3.0 * np.median(per_view), 1.0)
    if not keep.all():
        picked = [v for v, k in zip(picked, keep) if k]
        rms, K, dist, _, per_view = run_lens_fit(picked, sheets, size, flags, prior)
    # Where the picture saw corners at all (any view): a corner never seen leaves its distortion guessed.
    every = np.concatenate([v["xy"] for v in views])
    hist = np.zeros(CELLS[::-1], int)
    cx = np.minimum((every[:, 0] / size[0] * CELLS[0]).astype(int), CELLS[0] - 1)
    cy = np.minimum((every[:, 1] / size[1] * CELLS[1]).astype(int), CELLS[1] - 1)
    np.add.at(hist, (cy, cx), 1)
    tilts = np.array([v["tilt"] for v in picked])
    return {"K": K, "dist": dist, "rms": float(rms), "views": len(picked), "candidates": len(views),
            "empty_cells": int((hist == 0).sum()), "corner_cells": hist, "max_tilt": float(tilts.max()),
            "picked": picked}


# ---------------------------------------------------------------------------------------------- geometry

def compose(Ra, ta, Rb, tb):
    """(Ra, ta) o (Rb, tb): x -> Ra (Rb x + tb) + ta."""
    return Ra @ Rb, Ra @ tb + ta


def invert(R, t):
    return R.T, -R.T @ t


def robust_mean(transforms):
    """Mean of rigid transforms [(R, t)] after dropping the outliers. -> (R, t, kept)."""
    rots = Rotation.from_matrix(np.stack([R for R, _ in transforms]))
    ts = np.stack([t for _, t in transforms])
    keep = np.ones(len(transforms), bool)
    for _ in range(3):
        mean = rots[keep].mean()
        t_med = np.median(ts[keep], axis=0)
        ang = (rots * mean.inv()).magnitude()
        dist = np.linalg.norm(ts - t_med, axis=1)
        new = (ang <= max(3 * np.median(ang[keep]), np.radians(1.0))) & (dist <= max(3 * np.median(dist[keep]), 0.005))
        if new.sum() < max(1, keep.sum() // 3) or (new == keep).all():
            break
        keep = new
    mean = rots[keep].mean()
    return mean.as_matrix(), np.median(ts[keep], axis=0), int(keep.sum())


def board_pose(obj, xy, K, dist):
    """Pose (R, t) of a planar target in the camera, and its reprojection rms (px)."""
    ok, rvec, tvec = cv2.solvePnP(obj, xy, K, dist, flags=cv2.SOLVEPNP_IPPE)
    if not ok:
        return None
    rvec, tvec = cv2.solvePnPRefineLM(obj, xy, K, dist, rvec, tvec)
    uv = cv2.projectPoints(obj, rvec, tvec, K, dist)[0].reshape(-1, 2)
    return cv2.Rodrigues(rvec)[0], tvec.ravel(), float(np.sqrt(np.mean(np.sum((uv - xy) ** 2, axis=1))))


def distort_project(Xc, fx, fy, cx, cy, d):
    """OpenCV's pinhole + distortion (k1 k2 p1 p2 k3 [k4 k5 k6]) for N points, per-point parameters."""
    z = np.where(Xc[:, 2] > 1e-6, Xc[:, 2], 1e-6)
    x, y = Xc[:, 0] / z, Xc[:, 1] / z
    r2 = x * x + y * y
    radial = (1 + d[:, 0] * r2 + d[:, 1] * r2 ** 2 + d[:, 4] * r2 ** 3) / (
        1 + d[:, 5] * r2 + d[:, 6] * r2 ** 2 + d[:, 7] * r2 ** 3)
    xd = x * radial + 2 * d[:, 2] * x * y + d[:, 3] * (r2 + 2 * x * x)
    yd = y * radial + d[:, 2] * (r2 + 2 * y * y) + 2 * d[:, 3] * x * y
    return np.stack([fx * xd + cx, fy * yd + cy], axis=1)


def pad_dist(dist):
    out = np.zeros(8)
    out[:min(8, len(dist))] = dist[:8]
    return out


def undistort(pixels, K, dist):
    return cv2.undistortPoints(pixels.reshape(-1, 1, 2).astype(np.float64), K, dist, None, None, None,
                               UNDISTORT_CRITERIA).reshape(-1, 2)


def triangulate_points(point, cam, uv, weight, poses, n_points):
    """Weighted DLT of points seen by >= 2 posed cameras. uv: normalised coordinates. -> (X, ok)."""
    posed = np.array([p is not None for p in poses])
    keep = posed[cam]
    order = np.argsort(point[keep], kind="stable")
    point, cam, uv, weight = point[keep][order], cam[keep][order], uv[keep][order], weight[keep][order]
    X = np.zeros((n_points, 3))
    ok = np.zeros(n_points, bool)
    if point.size == 0:
        return X, ok
    P = {c: np.hstack([poses[c][0], poses[c][1].reshape(3, 1)]) for c in range(len(poses)) if posed[c]}
    starts = np.r_[0, np.nonzero(np.diff(point))[0] + 1]
    ends = np.r_[starts[1:], point.size]
    for s, e in zip(starts, ends):
        if e - s < 2:
            continue
        rows = []
        for i in range(s, e):
            Pi = P[cam[i]]
            rows.append(weight[i] * (uv[i, 0] * Pi[2] - Pi[0]))
            rows.append(weight[i] * (uv[i, 1] * Pi[2] - Pi[1]))
        _, _, vt = np.linalg.svd(np.array(rows))
        h = vt[-1]
        if abs(h[3]) < 1e-12:
            continue
        x = h[:3] / h[3]
        if min((P[cam[i]][:, :3] @ x + P[cam[i]][:, 3])[2] for i in range(s, e)) <= 0:
            continue
        X[point[s]] = x
        ok[point[s]] = True
    return X, ok


# ---------------------------------------------------------------------------------------------- observations

def pose_observations(session, detections, sheets, lenses, step, still_px=STILL_PX):
    """Every sheet seen STILL by a camera at a reference instant, its corners interpolated to that instant.

    Returns a list of dicts: cam, inst, sheet, ids, xy (at the instant), R, t, err.
    """
    fps = session["fps"]
    ref_frames = session["cameras"][0]["frames"]
    times = np.arange(0, ref_frames, step) / fps
    out = []
    for c, camera in enumerate(session["cameras"]):
        det = detections[c]
        K, dist = lenses[c]["K"], lenses[c]["dist"]
        for j, t in enumerate(times):
            p = (t + camera["delay_s"]) * fps
            f0 = int(np.floor(p))
            a = p - f0
            here, there = det.get(f0, {}), det.get(f0 + 1, {})
            for sheet in here.keys() & there.keys():
                travel, ids, ia, ib = motion(here[sheet], there[sheet])
                if ids.size < MIN_CORNERS_POSE or travel > still_px:
                    continue
                xy0, xy1 = here[sheet][1][ia], there[sheet][1][ib]
                xy = xy0 * (1 - a) + xy1 * a
                obj = sheets[sheet].corners_m()[ids]
                pose = board_pose(obj, xy, K, dist)
                if pose is None or pose[2] > POSE_MAX_ERROR_PX:
                    continue
                out.append({"cam": c, "inst": j, "sheet": sheet, "ids": ids, "xy": xy,
                            "R": pose[0], "t": pose[1], "err": pose[2]})
    return out, times


def sheet_offsets(observations, sheets):
    """Pose of every sheet in its group's frame (the group's first sheet), from views holding two sheets."""
    groups = groups_of(sheets)
    offsets = {}
    by_view = {}
    for o in observations:
        by_view.setdefault((o["cam"], o["inst"]), {})[o["sheet"]] = o
    for group, members in groups.items():
        offsets[members[0]] = (np.eye(3), np.zeros(3))
        if len(members) == 1:
            continue
        pairs = {}
        for seen in by_view.values():
            for a in members:
                for b in members:
                    if a != b and a in seen and b in seen:
                        # sheet b in sheet a's frame
                        pairs.setdefault((a, b), []).append(compose(*invert(seen[a]["R"], seen[a]["t"]),
                                                                    seen[b]["R"], seen[b]["t"]))
        frontier = [members[0]]
        while frontier:
            a = frontier.pop(0)
            for b in members:
                if b not in offsets and len(pairs.get((a, b), [])) >= 3:
                    R, t, kept = robust_mean(pairs[(a, b)])
                    offsets[b] = compose(*offsets[a], R, t)
                    frontier.append(b)
        missing = [s for s in members if s not in offsets]
        if missing:
            print(f"  WARNING: sheets {missing} of the {group} board were never seen beside another sheet: "
                  "dropped", file=sys.stderr)
    return offsets


def group_views(observations, sheets, offsets):
    """{(cam, inst, group): (R, t) of the group in the camera}, from the sheet with most corners."""
    group_of = {s.index: s.group for s in sheets}
    best = {}
    for o in observations:
        if o["sheet"] not in offsets:
            continue
        key = (o["cam"], o["inst"], group_of[o["sheet"]])
        if key not in best or len(o["ids"]) > len(best[key]["ids"]):
            best[key] = o
    out = {}
    for key, o in best.items():
        out[key] = compose(o["R"], o["t"], *invert(*offsets[o["sheet"]]))
    return out


def instant_poses(observations, views, poses):
    """{(instant, group): pose in camera 0's frame}, from the camera that saw the most corners of it."""
    corners_seen = {}
    for o in observations:
        corners_seen[(o["cam"], o["inst"])] = corners_seen.get((o["cam"], o["inst"]), 0) + len(o["ids"])
    out, best = {}, {}
    for (c, j, g), pose in views.items():
        n = corners_seen[(c, j)]
        if (j, g) not in out or n > best[(j, g)]:
            out[(j, g)] = compose(*invert(*poses[c]), *pose)
            best[(j, g)] = n
    return out


def thin_instants(observations, sheets, limit):
    """At most `limit` board poses: a board held still for a second gives ten near-identical ones."""
    group_of = {s.index: s.group for s in sheets}
    keys = sorted({(o["inst"], group_of[o["sheet"]]) for o in observations})
    if len(keys) <= limit:
        return observations
    kept = {keys[i] for i in np.linspace(0, len(keys) - 1, limit).round().astype(int)}
    return [o for o in observations if (o["inst"], group_of[o["sheet"]]) in kept]


def chain_cameras(n_cams, views):
    """Pose of every camera in camera 0's frame, through the pairs that saw a board at the same instant."""
    pairs = {}
    by_instant = {}
    for (c, j, g), pose in views.items():
        by_instant.setdefault((j, g), {})[c] = pose
    for seen in by_instant.values():
        for a in seen:
            for b in seen:
                if a < b:
                    # camera a in camera b's frame: T_b<-g . T_a<-g^-1
                    pairs.setdefault((a, b), []).append(compose(*seen[b], *invert(*seen[a])))
    edges = {}
    for (a, b), transforms in pairs.items():
        if len(transforms) >= 3:
            R, t, kept = robust_mean(transforms)
            edges[(a, b)] = (R, t, kept)
            edges[(b, a)] = (*invert(R, t), kept)
    poses = [None] * n_cams  # world (camera 0) -> camera
    poses[0] = (np.eye(3), np.zeros(3))
    while True:
        best = None
        for (a, b), (R, t, kept) in edges.items():
            if poses[a] is not None and poses[b] is None and (best is None or kept > best[2]):
                best = (a, b, kept)
        if best is None:
            break
        a, b, _ = best
        R, t, _ = edges[(a, b)]  # a -> b
        poses[b] = compose(R, t, *poses[a])
    shared = {f"cam{a + 1}-cam{b + 1}": kept for (a, b), (_, _, kept) in edges.items() if a < b}
    return poses, shared


# ---------------------------------------------------------------------------------------------- bundle adjustment

def huber_cost(r, k):
    a = np.abs(r)
    return float(np.sum(np.where(a <= k, 0.5 * a * a, k * a - 0.5 * k * k)))


def levenberg_marquardt(fun, x0, sparsity, f_scale, max_iter):
    """Robust (Huber) least squares by Levenberg-Marquardt on a sparse finite-difference Jacobian.

    scipy's least_squares on a sparse Jacobian solves each step iteratively (LSMR), which stalls on a bundle
    this badly conditioned (boards metres away, millimetre answers). Here every step is solved directly
    (sparse LU of the normal equations), which converges in a few tens of iterations.
    """
    groups = group_columns(sparsity)
    x = x0.copy()
    r = fun(x)
    cost = huber_cost(r, f_scale)
    lam = 1e-4
    for iteration in range(max_iter):
        J = sparse.csr_matrix(approx_derivative(fun, x, f0=r, sparsity=(sparsity, groups)))
        a = np.abs(r)
        w = np.where(a <= f_scale, 1.0, f_scale / np.maximum(a, 1e-12))  # Huber as reweighted least squares
        A = (J.T @ sparse.diags(w) @ J).tocsc()
        g = J.T @ (w * r)
        diag = A.diagonal() + 1e-12
        improved = False
        while lam < 1e10:
            step = spsolve(A + sparse.diags(lam * diag), -g)
            x_new = x + step
            r_new = fun(x_new)
            new_cost = huber_cost(r_new, f_scale)
            if np.isfinite(new_cost) and new_cost < cost:
                improved = True
                break
            lam *= 4.0
        if not improved:
            break
        gain = (cost - new_cost) / max(cost, 1e-12)
        x, r, cost = x_new, r_new, new_cost
        lam = max(lam / 3.0, 1e-9)
        if gain < 1e-8 or np.linalg.norm(step) < 1e-10 * (1 + np.linalg.norm(x)):
            break
    return x, r, iteration + 1


def bundle_adjust(problem, poses, inst_poses, offsets, body_points, f_scale, max_iter):
    """Refines camera poses (camera 0 fixed), lenses, board poses, sheet offsets and body points.

    The lenses start from each camera's own fit; boards seen by several cameras at once tie them to each
    other, which pins the focal lengths better than one camera's views can. Updates problem["intr"] and
    problem["dist"] in place.
    """
    n_cams = len(poses)
    corners, body = problem["corners"], problem["body"]
    inst_keys = sorted(set(zip(corners["inst"].tolist(), corners["group"].tolist())))
    inst_index = {k: i for i, k in enumerate(inst_keys)}
    off_keys = sorted(s for s in offsets if not problem["reference_sheet"][s])
    off_index = {s: i for i, s in enumerate(off_keys)}
    n_c = 6 * (n_cams - 1)
    n_i, n_o = 6 * len(inst_keys), 6 * len(off_keys)
    n_b = 3 * (0 if body is None else body["n_points"])
    n_dist = 0 if problem.get("fix_dist") else problem["n_dist"]  # a distortion from --lens-prior stays as it is
    # With --centre, the lens's centre is given and its pixels square: the focal length alone is refined.
    focal_only = bool(problem.get("focal_only"))
    n_intr = 1 if focal_only else 4
    per_lens = n_intr + n_dist
    base_i = n_c
    base_o, base_b = base_i + n_i, base_i + n_i + n_o
    base_l = base_b + n_b

    ci = corners["cam"]
    ii = np.array([inst_index[k] for k in zip(corners["inst"], corners["group"])])
    oi = np.array([off_index.get(s, -1) for s in corners["sheet"]])

    def rv(R):
        return Rotation.from_matrix(R).as_rotvec()

    x0 = np.r_[np.hstack([np.r_[rv(poses[c][0]), poses[c][1]] for c in range(1, n_cams)]) if n_cams > 1 else [],
               np.hstack([np.r_[rv(inst_poses[k][0]), inst_poses[k][1]] for k in inst_keys]),
               np.hstack([np.r_[rv(offsets[s][0]), offsets[s][1]] for s in off_keys]) if off_keys else [],
               body_points.ravel() if n_b else [],
               np.hstack([np.r_[problem["intr"][c, :n_intr], problem["dist"][c, :n_dist]] for c in range(n_cams)])]

    fixed_dist = np.zeros((n_cams, 8)) if n_dist else problem["dist"].copy()

    def unpack(x):
        cam = np.zeros((n_cams, 6))
        cam[1:] = x[:n_c].reshape(-1, 6)
        inst = x[base_i:base_o].reshape(-1, 6)
        off = x[base_o:base_b].reshape(-1, 6) if n_o else np.zeros((0, 6))
        pts = x[base_b:base_l].reshape(-1, 3) if n_b else np.zeros((0, 3))
        lens = x[base_l:].reshape(n_cams, per_lens)
        dist = fixed_dist.copy()
        dist[:, :n_dist] = lens[:, n_intr:]
        intr = lens[:, :4]
        if focal_only:
            intr = problem["intr"].copy()
            intr[:, 0] = intr[:, 1] = lens[:, 0]
        return cam, inst, off, pts, intr, dist

    def residuals(x):
        cam, inst, off, pts, intr, dist = unpack(x)
        X = corners["X"].copy()
        has_off = oi >= 0
        if has_off.any():
            X[has_off] = Rotation.from_rotvec(off[oi[has_off], :3]).apply(X[has_off]) + off[oi[has_off], 3:]
        Xw = Rotation.from_rotvec(inst[ii, :3]).apply(X) + inst[ii, 3:]
        Xc = Rotation.from_rotvec(cam[ci, :3]).apply(Xw) + cam[ci, 3:]
        uv = distort_project(Xc, *intr[ci].T, dist[ci])
        res = [(uv - corners["xy"]).ravel()]
        if body is not None:
            Xc = Rotation.from_rotvec(cam[body["cam"], :3]).apply(pts[body["point"]]) + cam[body["cam"], 3:]
            uv = distort_project(Xc, *intr[body["cam"]].T, dist[body["cam"]])
            res.append(((uv - body["pixel"]) * body["sw"][:, None]).ravel())
        return np.concatenate(res)

    rows, cols = [], []
    n_corner = ci.size
    for k in range(2):
        r = 2 * np.arange(n_corner) + k
        moving = ci > 0
        for j in range(6):
            rows.append(r[moving])
            cols.append(6 * (ci[moving] - 1) + j)
        for j in range(6):
            rows.append(r)
            cols.append(base_i + 6 * ii + j)
        has_offset = oi >= 0
        for j in range(6):
            rows.append(r[has_offset])
            cols.append(base_o + 6 * oi[has_offset] + j)
        for j in range(per_lens):
            rows.append(r)
            cols.append(base_l + per_lens * ci + j)
    n_res = 2 * n_corner
    if body is not None:
        bc, bp = body["cam"], body["point"]
        for k in range(2):
            r = n_res + 2 * np.arange(bc.size) + k
            moving = bc > 0
            for j in range(6):
                rows.append(r[moving])
                cols.append(6 * (bc[moving] - 1) + j)
            for j in range(3):
                rows.append(r)
                cols.append(base_b + 3 * bp + j)
            for j in range(per_lens):
                rows.append(r)
                cols.append(base_l + per_lens * bc + j)
        n_res += 2 * bc.size
    rows, cols = np.concatenate(rows), np.concatenate(cols)
    sparsity = coo_matrix((np.ones(rows.size, np.uint8), (rows, cols)), shape=(n_res, x0.size)).tocsr()
    start = time.time()
    x, res, iterations = levenberg_marquardt(residuals, x0, sparsity, f_scale, max_iter)
    cam, inst, off, pts, intr, dist = unpack(x)
    problem["intr"][:] = intr
    problem["dist"][:] = dist
    poses = [(Rotation.from_rotvec(cam[c, :3]).as_matrix(), cam[c, 3:].copy()) for c in range(n_cams)]
    inst_poses = dict(inst_poses)
    for k, i in inst_index.items():
        inst_poses[k] = (Rotation.from_rotvec(inst[i, :3]).as_matrix(), inst[i, 3:].copy())
    offsets = dict(offsets)
    for s, i in off_index.items():
        offsets[s] = (Rotation.from_rotvec(off[i, :3]).as_matrix(), off[i, 3:].copy())
    corner_err = np.linalg.norm(res[:2 * n_corner].reshape(-1, 2), axis=1)
    body_err = None
    if body is not None:
        body_err = np.linalg.norm(res[2 * n_corner:].reshape(-1, 2), axis=1) / body["sw"]
    print(f"  bundle: {n_corner} corners, {0 if body is None else body['cam'].size} joints, {len(inst_keys)} board "
          f"poses, {iterations} iterations, {time.time() - start:.0f} s, corner median "
          f"{np.median(corner_err):.2f} px")
    return poses, inst_poses, offsets, pts, corner_err, body_err


def corner_problem(observations, sheets, offsets, lenses, max_board_poses, lens_observations):
    group_of = {s.index: s.group for s in sheets}
    keep = [o for o in observations if o["sheet"] in offsets]
    # A board pose seen by one camera only, through one sheet, ties nothing: leave it out.
    cams_at, sheets_at = {}, {}
    for o in keep:
        cams_at.setdefault((o["inst"], group_of[o["sheet"]]), set()).add(o["cam"])
        sheets_at.setdefault((o["cam"], o["inst"], group_of[o["sheet"]]), set()).add(o["sheet"])
    keep = [o for o in keep if len(cams_at[(o["inst"], group_of[o["sheet"]])]) >= 2
            or len(sheets_at[(o["cam"], o["inst"], group_of[o["sheet"]])]) >= 2]
    if not keep:
        raise SystemExit("no board seen by two cameras (or two sheets) at once")
    keep = thin_instants(keep, sheets, max_board_poses) + lens_observations
    keep = [o for o in keep if o["sheet"] in offsets]
    cat = np.concatenate
    corners = {
        "cam": cat([np.full(len(o["ids"]), o["cam"]) for o in keep]),
        "inst": cat([np.full(len(o["ids"]), o["inst"]) for o in keep]),
        "group": np.array(cat([[group_of[o["sheet"]]] * len(o["ids"]) for o in keep]), dtype=object),
        "sheet": cat([np.full(len(o["ids"]), o["sheet"]) for o in keep]),
        "X": cat([sheets[o["sheet"]].corners_m()[o["ids"]] for o in keep]),
        "xy": cat([o["xy"] for o in keep]),
    }
    intr = np.array([[lens["K"][0, 0], lens["K"][1, 1], lens["K"][0, 2], lens["K"][1, 2]] for lens in lenses])
    dist = np.array([pad_dist(lens["dist"]) for lens in lenses])
    groups = groups_of(sheets)
    reference = {s.index: groups[s.group][0] == s.index for s in sheets}
    return {"corners": corners, "body": None, "intr": intr, "dist": dist, "reference_sheet": reference,
            "n_dist": len(lenses[0]["dist"])}


def select(problem, mask_corners, mask_body):
    out = dict(problem)
    out["corners"] = {k: v[mask_corners] for k, v in problem["corners"].items()}
    if problem["body"] is not None and mask_body is not None:
        body = {k: (v[mask_body] if isinstance(v, np.ndarray) and v.shape[:1] == mask_body.shape else v)
                for k, v in problem["body"].items()}
        out["body"] = body
    return out


# ---------------------------------------------------------------------------------------------- body

def body_problem(take_dirs, camera_names, step, lenses):
    """Joints of the person seen by >= 2 cameras in the given takes (calibrate.gather), undistorted."""
    from calibrate import gather
    obs = gather(take_dirs, step)
    remap = np.array([camera_names.index(n) for n in obs["cameras"]])
    cam = remap[obs["cam"]]
    uv = np.zeros_like(obs["pixel"])
    for c, lens in enumerate(lenses):
        mask = cam == c
        uv[mask] = undistort(obs["pixel"][mask], lens["K"], lens["dist"])
    return {"cam": cam, "point": obs["point"], "pixel": obs["pixel"], "uv": uv, "weight": obs["weight"],
            "sw": BODY_WEIGHT * np.sqrt(obs["weight"]), "n_points": obs["n_points"], "floor": obs["floor"],
            "eye": obs["eye"]}


def pair_by_body(poses, body, names):
    """When no board ties any camera to the first one: the camera sharing the most joints with it is placed by
    the essential matrix of those joints (one metre away: the true distance is set later, from the person)."""
    if sum(p is not None for p in poses) != 1 or poses[0] is None:
        return poses
    first = {int(p): i for i, p in zip(np.nonzero(body["cam"] == 0)[0], body["point"][body["cam"] == 0])}
    best = None
    for c in range(1, len(poses)):
        rows = np.nonzero(body["cam"] == c)[0]
        both = [(first[int(p)], i) for i, p in zip(rows, body["point"][rows]) if int(p) in first]
        if best is None or len(both) > len(best[1]):
            best = (c, both)
    c, both = best
    if len(both) < 50:
        return poses
    a = body["uv"][[i for i, _ in both]]
    b = body["uv"][[j for _, j in both]]
    E, inliers = cv2.findEssentialMat(a, b, np.eye(3), method=cv2.RANSAC, prob=0.999, threshold=0.003)
    _, R, t, inliers = cv2.recoverPose(E, a, b, np.eye(3), mask=inliers)
    poses[c] = (R, t.ravel())
    print(f"  {names[c]}: placed against {names[0]} from {int((inliers > 0).sum())} of {len(both)} shared body joints "
          "(no board shared)")
    return poses


def place_by_body(poses, body, names):
    """Cameras no board tied to the others, placed by PnP on the joints the posed cameras triangulate."""
    while any(p is None for p in poses):
        X, ok = triangulate_points(body["point"], body["cam"], body["uv"], body["weight"], poses, body["n_points"])
        progress = False
        for c, pose in enumerate(poses):
            if pose is not None:
                continue
            mask = (body["cam"] == c) & ok[body["point"]]
            if mask.sum() < 30:
                continue
            found, rvec, tvec, inliers = cv2.solvePnPRansac(X[body["point"][mask]], body["uv"][mask], np.eye(3), None,
                                                            reprojectionError=0.004, iterationsCount=1000)
            if found and inliers is not None and len(inliers) > 20:
                poses[c] = (cv2.Rodrigues(rvec)[0], tvec.ravel())
                print(f"  {names[c]}: placed from {len(inliers)} body joints (no board shared)")
                progress = True
        if not progress:
            break
    return poses


def compact_body(body, ok):
    """Keeps the observations of points triangulated, renumbered 0..n-1."""
    keep = ok[body["point"]]
    ids = np.nonzero(ok)[0]
    remap = -np.ones(body["n_points"], int)
    remap[ids] = np.arange(ids.size)
    out = {k: v[keep] for k, v in body.items() if isinstance(v, np.ndarray) and v.shape[:1] == keep.shape}
    out["point"] = remap[body["point"][keep]]
    out["n_points"] = ids.size
    out["floor"] = body["floor"][ids]
    out["eye"] = body["eye"][ids]
    return out, ids


# ---------------------------------------------------------------------------------------------- world

def camera_up(poses):
    """Mean 'up' of the cameras (minus their picture's y axis): about the room's up for cameras held level
    (only a fallback when there is no floor: it is sideways for cameras turned to portrait)."""
    up = np.mean([-R.T @ np.array([0.0, 1.0, 0.0]) for R, _ in poses], axis=0)
    return up / np.linalg.norm(up)


def fit_board_pose(R0, t0, group_obs, sheets, offsets, poses, lenses):
    """One pose (camera 0's frame) of a still board from every corner every camera saw of it: a board seen from
    far and at a grazing angle gives each camera a poor pose, all of them together a good one.
    Returns (R, t, rms px, cameras) or None."""
    obj, cam, xy = [], [], []
    for o in group_obs:
        R_s, t_s = offsets[o["sheet"]]
        obj.append(sheets[o["sheet"]].corners_m()[o["ids"]] @ R_s.T + t_s)
        cam.append(np.full(len(o["ids"]), o["cam"]))
        xy.append(o["xy"])
    obj, cam, xy = np.concatenate(obj), np.concatenate(cam), np.concatenate(xy)

    def residuals(x):
        R = Rotation.from_rotvec(x[:3]).as_matrix()
        out = np.empty_like(xy)
        for c in np.unique(cam):
            mine = cam == c
            Rc, tc = compose(*poses[c], R, x[3:])
            uv, _ = cv2.projectPoints(obj[mine], cv2.Rodrigues(Rc)[0], tc, lenses[c]["K"], lenses[c]["dist"])
            out[mine] = uv.reshape(-1, 2) - xy[mine]
        return out.ravel()

    fit = least_squares(residuals, np.r_[Rotation.from_matrix(R0).as_rotvec(), t0], loss="huber", f_scale=1.0)
    err = np.linalg.norm(fit.fun.reshape(-1, 2), axis=1)
    inliers = err < max(3 * np.median(err), 1.0)
    rms = float(np.sqrt(np.mean(err[inliers] ** 2)))
    return Rotation.from_rotvec(fit.x[:3]).as_matrix(), fit.x[3:], rms, sorted(set(cam[inliers].tolist()))


def floor_from_board(inst_poses, observations, sheets, offsets, times, step_s, poses, lenses, floor_time,
                     thickness_m):
    """A board lying still and flat for >= 2 s, the lowest one.

    Flat = every camera on the same side of it, at least FLOOR_CLEARANCE_M away: a board held up in the middle
    has cameras on both sides. That needs no idea of where "up" is, which a camera turned to portrait would get
    wrong. The normal points towards the cameras; the lowest board is the one the cameras stand highest above.

    Lying on the floor, the board is far from every camera and seen at a grazing angle: its pose per instant
    (inst_poses, one camera each) wanders by centimetres and many instants have none. So the flat poses are
    grouped (centre within FLOOR_GROUP_M, normal within FLOOR_GROUP_DEG), a group spanning >= 2 s is one
    resting place, and its pose is fitted on every corner of every camera over that span.
    Returns (normal, origin on the floor, height, group, time s, still s, rms px, cameras) or None.
    """
    centres = np.array([-R.T @ t for R, t in poses])
    best = None
    group_of = {s.index: s.group for s in sheets}
    for group, members in groups_of(sheets).items():
        pts = np.concatenate([sheets[s].corners_m() @ offsets[s][0].T + offsets[s][1]
                              for s in members if s in offsets])
        centre_g = pts.mean(axis=0)
        places = []  # [[(j, R, t), ...], ...]
        for j in sorted(j for (j, g) in inst_poses if g == group and j >= 0):
            R, t = inst_poses[(j, group)]
            centre = R @ centre_g + t
            heights = (centres - centre) @ R[:, 2]
            if not (np.all(heights > FLOOR_CLEARANCE_M) or np.all(heights < -FLOOR_CLEARANCE_M)):
                continue
            for place in places:
                _, Rp, tp = place[0]
                if (np.linalg.norm(centre - (Rp @ centre_g + tp)) < FLOOR_GROUP_M
                        and abs(R[:, 2] @ Rp[:, 2]) > np.cos(np.radians(FLOOR_GROUP_DEG))):
                    place.append((j, R, t))
                    break
            else:
                places.append([(j, R, t)])
        for place in places:
            first, last = place[0][0], place[-1][0]
            span = (last - first) * step_s
            if span < 2.0 or len(place) < 5:
                continue
            j_mid = place[len(place) // 2][0]
            if floor_time is not None and abs(times[j_mid] - floor_time) > max(1.0, span / 2):
                continue
            R0 = Rotation.from_matrix(np.stack([r for _, r, _ in place])).mean().as_matrix()
            t0 = np.median(np.stack([t for _, _, t in place]), axis=0)
            group_obs = [o for o in observations
                         if first <= o["inst"] <= last and group_of[o["sheet"]] == group and o["sheet"] in offsets]
            R, t, rms, cams = fit_board_pose(R0, t0, group_obs, sheets, offsets, poses, lenses)
            centre = R @ centre_g + t
            normal = R[:, 2] * np.sign(np.mean((centres - centre) @ R[:, 2]))
            height = -np.mean((centres - centre) @ normal)
            if best is None or height < best[2]:
                best = (normal, centre - normal * thickness_m, height, group, times[j_mid], span, rms, cams)
    return best


def mean_frame(video, every=3):
    """Grey average of one frame in `every` of a video: for a still scene, the compression noise goes and what
    does not move (the board) stays sharp."""
    capture = cv2.VideoCapture(video)
    total, count, frame = None, 0, 0
    while True:
        if frame % every:
            if not capture.grab():
                break
        else:
            ok, image = capture.read()
            if not ok:
                break
            gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY).astype(np.float32)
            total = gray if total is None else total + gray
            count += 1
        frame += 1
    capture.release()
    return None if total is None else np.clip(total / count, 0, 255).astype(np.uint8)


def still_board_corners(gray, sheets, offsets, members):
    """Chessboard corners of a board lying STILL and far, in an averaged picture: {sheet: (corner ids, pixels)}.

    Across the room and seen at a slant, a marker is 15-20 px wide, 3 px a bit: the usual detection reads two or
    three of the 48 and gives no corner. Here the markers are decoded leniently (wrong ids are expected), a
    homography from the board's plane (the sheets placed by `offsets`) to the picture is fitted on them by RANSAC,
    it says where every chessboard corner must be, and each one is refined as a saddle point on the picture
    enlarged STILL_UPSCALE times; the homography is fitted again on the refined corners, twice.
    """
    params = cv2.aruco.DetectorParameters()
    params.minMarkerPerimeterRate = 0.005
    params.adaptiveThreshWinSizeMin, params.adaptiveThreshWinSizeMax, params.adaptiveThreshWinSizeStep = 3, 53, 4
    params.errorCorrectionRate = 1.0
    params.perspectiveRemoveIgnoredMarginPerCell = 0.2
    params.maxErroneousBitsInBorderRate = 0.5
    marker_corners, ids, _ = cv2.aruco.ArucoDetector(sheets[0].dictionary, params).detectMarkers(gray)
    if ids is None:
        return {}
    marker_plane, keys, plane = {}, [], []
    for sheet in members:
        R, t = offsets[sheet]
        for marker_id, obj in zip(sheets[sheet].ids, sheets[sheet].board.getObjPoints()):
            marker_plane[int(marker_id)] = (np.asarray(obj, np.float64).reshape(-1, 3) @ R.T + t)[:, :2]
        for corner_id, point in enumerate(sheets[sheet].corners_m() @ R.T + t):
            keys.append((sheet, corner_id))
            plane.append(point[:2])
    plane = np.array(plane)
    src = [marker_plane[int(i)] for i in ids.ravel() if int(i) in marker_plane]
    dst = [c.reshape(4, 2) for c, i in zip(marker_corners, ids.ravel()) if int(i) in marker_plane]
    if len(src) < 2:
        return {}
    H, inliers = cv2.findHomography(np.concatenate(src), np.concatenate(dst).astype(np.float64), cv2.RANSAC, 3.0)
    if H is None or int(inliers.sum()) < 8:
        return {}

    def project(H, xy):
        q = np.c_[xy, np.ones(len(xy))] @ H.T
        return q[:, :2] / q[:, 2:3]

    predicted = project(H, plane)
    x0, y0 = np.maximum(np.floor(predicted.min(axis=0) - 40).astype(int), 0)
    x1, y1 = np.ceil(predicted.max(axis=0) + 40).astype(int)
    crop = gray[y0:y1, x0:x1]
    if crop.size == 0:
        return {}
    enlarged = cv2.resize(crop, None, fx=STILL_UPSCALE, fy=STILL_UPSCALE, interpolation=cv2.INTER_CUBIC)
    kept, pixels = np.zeros(len(plane), bool), predicted
    for _ in range(3):
        guess = (project(H, plane) - [x0, y0] + 0.5) * STILL_UPSCALE - 0.5
        inside = ((guess > 12).all(axis=1) & (guess[:, 0] < enlarged.shape[1] - 12)
                  & (guess[:, 1] < enlarged.shape[0] - 12))
        if inside.sum() < 8:
            return {}
        apart = np.linalg.norm(guess[:, None] - guess[None], axis=2) + np.eye(len(guess)) * 1e9
        spacing = apart.min(axis=1)
        window = int(max(2, min(11, np.percentile(spacing, 10) * 0.35)))
        refined = guess[inside].astype(np.float32).reshape(-1, 1, 2).copy()
        cv2.cornerSubPix(enlarged, refined, (window, window), (-1, -1),
                         (cv2.TERM_CRITERIA_EPS + cv2.TERM_CRITERIA_MAX_ITER, 40, 0.01))
        refined = refined.reshape(-1, 2).astype(np.float64)
        kept = np.zeros(len(plane), bool)
        kept[np.nonzero(inside)[0]] = np.linalg.norm(refined - guess[inside], axis=1) < 0.3 * spacing[inside]
        pixels = predicted.copy()
        pixels[inside] = (refined + 0.5) / STILL_UPSCALE - 0.5 + [x0, y0]
        if kept.sum() < 8:
            return {}
        H, inliers = cv2.findHomography(plane[kept], pixels[kept], cv2.RANSAC, 1.5)
        if H is None:
            return {}
        kept[np.nonzero(kept)[0][inliers.ravel() == 0]] = False
    found = {}
    for sheet in members:
        mine = np.array([k[0] == sheet for k in keys]) & kept
        if mine.sum() >= MIN_CORNERS_POSE:
            found[sheet] = (np.array([k[1] for k, m in zip(keys, mine) if m], np.int32), pixels[mine])
    return found


def floor_in_take(take_dir, sheets, offsets, poses, lenses, args):
    """The floor from the board lying still in ANOTHER take of the same camera set-up (floor_from_board's result
    or None). `poses` take any common frame to each camera; the floor comes back in that frame.

    Nothing moves in such a take, so each camera's frames are averaged into one picture and the board is read on
    it by its geometry (still_board_corners); its pose is then fitted on every corner of every camera at once.
    """
    session = load_session(take_dir)
    pictures = [mean_frame(camera["video"]) for camera in session["cameras"]]
    centres = np.array([-R.T @ t for R, t in poses])
    best = None
    for group, members in groups_of(sheets).items():
        members = [s for s in members if s in offsets]
        observations = []
        for c, gray in enumerate(pictures):
            if gray is None:
                continue
            for sheet, (ids, xy) in still_board_corners(gray, sheets, offsets, members).items():
                observations.append({"cam": c, "inst": 0, "sheet": sheet, "ids": ids, "xy": xy})
        seen = sorted(set(o["cam"] for o in observations))
        print(f"  {group} board in {os.path.basename(take_dir)}: " + (", ".join(
            f"{session['cameras'][c]['name']} {sum(len(o['ids']) for o in observations if o['cam'] == c)} corners"
            for c in seen) or "not found"))
        if len(seen) < 2:
            continue
        first = max(observations, key=lambda o: len(o["ids"]))
        pose = board_pose(sheets[first["sheet"]].corners_m()[first["ids"]], first["xy"], lenses[first["cam"]]["K"],
                          lenses[first["cam"]]["dist"])
        if pose is None:
            continue
        group_pose = compose(pose[0], pose[1], *invert(*offsets[first["sheet"]]))
        R0, t0 = compose(*invert(*poses[first["cam"]]), *group_pose)
        R, t, rms, cams = fit_board_pose(R0, t0, observations, sheets, offsets, poses, lenses)
        points = np.concatenate([sheets[s].corners_m() @ offsets[s][0].T + offsets[s][1] for s in members])
        centre = R @ points.mean(axis=0) + t
        heights = (centres - centre) @ R[:, 2]
        # A take filmed for the floor: the cameras only have to be on one side of the board (a camera standing
        # 30 cm above the floor is fine; FLOOR_CLEARANCE_M is there to tell a floor board from a held one).
        if not (np.all(heights > FLOOR_TAKE_CLEARANCE_M) or np.all(heights < -FLOOR_TAKE_CLEARANCE_M)):
            print(f"  the {group} board of {os.path.basename(take_dir)} is not lying flat under the cameras "
                  f"(cameras at {np.round(heights, 2).tolist()} m from its plane)", file=sys.stderr)
            continue
        normal = R[:, 2] * np.sign(heights.mean())
        height = -np.mean((centres - centre) @ normal)
        if best is None or height < best[2]:
            duration = session["cameras"][0]["frames"] / session["fps"]
            best = (normal, centre - normal * args.board_thickness_mm / 1000.0, height, group, 0.0, duration, rms, cams)
    return best


def floor_text(floor, names):
    return (f"floor from the {floor[3]} board at {floor[4]:.1f} s ({floor[5]:.1f} s still, seen by "
            f"{', '.join(names[c] for c in floor[7])}, fit {floor[6]:.2f} px)")


def refloor(args, sheets):
    """A calibration given another floor: the cameras stay where --refloor's calibration put them, the world is
    laid on the board lying in --floor-take (a treadmill's belt, a platform), Y up from it."""
    with open(os.path.expanduser(args.refloor)) as f:
        data = json.load(f)
    if "sheet_offsets" not in data or not args.floor_take:
        raise SystemExit("--refloor needs --floor-take, and a calibration.json written by this version (sheet_offsets)")
    names = [c["name"] for c in data["cameras"]]
    poses = [(cv2.Rodrigues(np.array(c["rvec"], np.float64))[0], np.array(c["tvec"], np.float64))
             for c in data["cameras"]]
    lenses = [{"K": np.array(c["K"], np.float64), "dist": np.array(c["dist"], np.float64)} for c in data["cameras"]]
    offsets = {int(k): (cv2.Rodrigues(np.array(v["rvec"], np.float64))[0], np.array(v["tvec"], np.float64))
               for k, v in data["sheet_offsets"].items()}
    floor_take = os.path.abspath(os.path.expanduser(args.floor_take))
    floor = floor_in_take(floor_take, sheets, offsets, poses, lenses, args)
    if floor is None:
        raise SystemExit(f"no board lying still and flat in {floor_take}")
    normal, origin = floor[0], floor[1]
    Rw = axes_from(normal, poses)
    print(f"{floor_text(floor, names)}: {1000 * float(origin[1]):+.0f} mm from the former floor, tilted "
          f"{np.degrees(np.arccos(min(1.0, abs(normal[1])))):.2f} deg from it")
    for c, (R, t) in zip(data["cameras"], poses):
        R2, t2 = R @ Rw.T, R @ origin + t
        c["rvec"], c["tvec"] = cv2.Rodrigues(R2)[0].ravel().tolist(), t2.tolist()
        print(f"{c['name']}: at {(-R2.T @ t2).round(2)} m")
    for entry, c in zip(data.get("report", []), data["cameras"]):
        R2 = cv2.Rodrigues(np.array(c["rvec"]))[0]
        entry["position_m"] = (-R2.T @ np.array(c["tvec"])).round(3).tolist()
    data["floor"] = floor_text(floor, names) + f" of {floor_take}"
    data["floor_rms_m"] = None
    data["refloored_from"] = os.path.abspath(os.path.expanduser(args.refloor))
    with open(os.path.expanduser(args.out), "w") as f:
        json.dump(data, f, indent=1)
    print(f"wrote {args.out}")


def camera_turn(reference, moved, K, dist):
    """How a camera turned on its mount between two pictures of the same still room: (R, matches kept, median
    residual px, median shift px), R taking the old camera axes to the new ones, or None.

    Features of the room are matched between the two pictures (ORB), turned into rays through the lens, and the
    rotation that carries the old rays onto the new ones is fitted (RANSAC homography on the rays, then the best
    rotation of its inliers). A bumped tripod head mostly turns; what it also slid shows in the residual, as
    near and far things then disagree.
    """
    orb = cv2.ORB_create(8000)
    keys_a, desc_a = orb.detectAndCompute(reference, None)
    keys_b, desc_b = orb.detectAndCompute(moved, None)
    if desc_a is None or desc_b is None:
        return None
    matches = cv2.BFMatcher(cv2.NORM_HAMMING, crossCheck=True).match(desc_a, desc_b)
    if len(matches) < 50:
        return None
    pixels_a = np.float64([keys_a[m.queryIdx].pt for m in matches])
    pixels_b = np.float64([keys_b[m.trainIdx].pt for m in matches])
    a, b = undistort(pixels_a, K, dist), undistort(pixels_b, K, dist)
    focal = K[0, 0]
    H, inliers = cv2.findHomography(a, b, cv2.RANSAC, 2.0 / focal)
    if H is None or int(inliers.sum()) < 30:
        return None
    keep = inliers.ravel() == 1
    rays_a = np.c_[a[keep], np.ones(keep.sum())]
    rays_b = np.c_[b[keep], np.ones(keep.sum())]
    rays_a /= np.linalg.norm(rays_a, axis=1, keepdims=True)
    rays_b /= np.linalg.norm(rays_b, axis=1, keepdims=True)
    U, _, Vt = np.linalg.svd(rays_b.T @ rays_a)
    R = U @ np.diag([1.0, 1.0, np.linalg.det(U @ Vt)]) @ Vt
    turned = rays_a @ R.T
    residual = np.linalg.norm(turned[:, :2] / turned[:, 2:3] - rays_b[:, :2] / rays_b[:, 2:3], axis=1) * focal
    shift = float(np.median(np.linalg.norm(pixels_b[keep] - pixels_a[keep], axis=1)))
    return R, int(keep.sum()), float(np.median(residual)), shift


def reaim(args):
    """A calibration for takes filmed after cameras turned on their mounts: each camera of --reaim's calibration
    is turned by what the still room shows between --from-take (filmed as calibrated) and --to-take."""
    with open(os.path.expanduser(args.reaim)) as f:
        data = json.load(f)
    if not (args.from_take and args.to_take):
        raise SystemExit("--reaim needs --from-take (filmed as calibrated) and --to-take (filmed after the cameras "
                         "moved)")
    before = load_session(os.path.abspath(os.path.expanduser(args.from_take)))
    after = load_session(os.path.abspath(os.path.expanduser(args.to_take)))
    for camera in data["cameras"]:
        K, dist = np.array(camera["K"], np.float64), np.array(camera["dist"], np.float64)
        old = next(c for c in before["cameras"] if c["name"] == camera["name"])
        new = next(c for c in after["cameras"] if c["name"] == camera["name"])
        turn = camera_turn(mean_frame(old["video"], 6), mean_frame(new["video"], 6), K, dist)
        if turn is None:
            raise SystemExit(f"{camera['name']}: the room could not be matched between the two takes")
        R_turn, kept, residual, shift = turn
        R = cv2.Rodrigues(np.array(camera["rvec"], np.float64))[0]
        t = np.array(camera["tvec"], np.float64)
        camera["rvec"] = cv2.Rodrigues(R_turn @ R)[0].ravel().tolist()
        camera["tvec"] = (R_turn @ t).tolist()
        angle = float(np.degrees(np.linalg.norm(cv2.Rodrigues(R_turn)[0])))
        note = "" if residual < 1.5 else "  WARNING: it also slid, calibrate again for precise work"
        print(f"{camera['name']}: room shifted {shift:.1f} px, camera turned {angle:.2f} deg ({kept} matches, "
              f"{residual:.2f} px left){note}")
    data["reaimed_from"] = os.path.abspath(os.path.expanduser(args.reaim))
    data["reaimed_to"] = os.path.abspath(os.path.expanduser(args.to_take))
    with open(os.path.expanduser(args.out), "w") as f:
        json.dump(data, f, indent=1)
    print(f"wrote {args.out}")


def axes_from(normal, poses):
    """World axes: Y = normal, X = the first camera's right across the floor (whatever its roll: from where it
    looks, so a camera turned to portrait gives the same X as held level)."""
    forward = poses[0][0].T @ np.array([0, 0, 1.0])
    x_axis = np.cross(forward, normal)
    x_axis -= normal * (x_axis @ normal)
    x_axis /= np.linalg.norm(x_axis)
    z_axis = np.cross(x_axis, normal)
    return np.stack([x_axis, normal, z_axis])


def aim_point(poses):
    """The point closest to every camera's optical axis."""
    A, b = np.zeros((3, 3)), np.zeros(3)
    for R, t in poses:
        centre = -R.T @ t
        axis = R.T @ np.array([0, 0, 1.0])
        P = np.eye(3) - np.outer(axis, axis)
        A += P
        b += P @ centre
    return np.linalg.solve(A, b)


# ---------------------------------------------------------------------------------------------- main

def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("take", nargs="?", help="calibration take folder (session.json from sync.py)")
    parser.add_argument("--board", required=True, help="board.json written by charuco_board.py")
    parser.add_argument("--square-mm", type=float, required=True,
                        help="a printed square as measured with a ruler (mm): it sets the metre")
    parser.add_argument("--out", required=True, help="calibration.json to write")
    parser.add_argument("--body", nargs="*", default=[], help="takes (with <cam>_kp2d.npz) whose joints join in")
    parser.add_argument("--body-step", type=int, default=6, help="body takes: one frame in N")
    parser.add_argument("--height", type=float, help="the filmed person's height (m), to check the metre")
    parser.add_argument("--eye-height", type=float,
                        help="the person's eye height (m) as an earlier board-scaled calibration printed it; sets "
                             "the metre when no board was seen by two cameras at once (else --height x 0.936)")
    parser.add_argument("--step", type=int, default=3, help="look for the board every N frames")
    parser.add_argument("--lens-views", type=int, default=60, help="views per camera in the lens fit")
    parser.add_argument("--max-board-poses", type=int, default=400, help="board poses in the bundle adjustment")
    parser.add_argument("--rational", action="store_true", help="8-coefficient distortion (strong wide angle)")
    parser.add_argument("--lens-prior", help="calibration.json of an earlier session with the same camera model "
                        "whose boards reached the picture's edges: its distortion is kept, only the focal length "
                        "and the centre are fitted here (for a take whose board stayed in the middle)")
    parser.add_argument("--centre", choices=["picture", "fit"],
                        help="keep each lens's centre (picture: the middle of the picture; fit: the one its own "
                             "board views gave) and refine the focal length alone in the bundle adjustment; for "
                             "boards that covered little of the picture, where a free centre drifts by hundreds "
                             "of pixels to absorb the joints' biases")
    parser.add_argument("--still-px", type=float, default=STILL_PX,
                        help="a board moving less than this (px per frame) counts as still for the cameras' poses; "
                             "raise it for a take filmed without pauses (the poses get noisier)")
    parser.add_argument("--floor-take", help="another take of the same camera set-up (synchronised by sync.py) in "
                        "which the board lies still on the floor: the floor comes from it")
    parser.add_argument("--refloor", help="calibration.json written by this script: keep its cameras and lay the "
                        "world on the board lying in --floor-take (same cameras, another floor: a treadmill's belt)")
    parser.add_argument("--reaim", help="calibration.json written by this script, for cameras that turned on their "
                        "mounts afterwards: each is turned by what the still room shows between --from-take and "
                        "--to-take")
    parser.add_argument("--from-take", help="--reaim: a take filmed with the cameras as calibrated")
    parser.add_argument("--to-take", help="--reaim: a take filmed after the cameras moved")
    parser.add_argument("--floor-time", type=float, help="first camera's time (s) when the board lay on the floor")
    parser.add_argument("--board-thickness-mm", type=float, default=5.0, help="floor board: paper above the floor")
    args = parser.parse_args()

    board_path = os.path.expanduser(args.board)
    sheets = load_board(board_path, args.square_mm)
    if args.refloor:
        refloor(args, sheets)
        return
    if args.reaim:
        reaim(args)
        return
    if not args.take:
        raise SystemExit("the calibration take folder is missing")
    take_dir = os.path.abspath(os.path.expanduser(args.take))
    session = load_session(take_dir)
    names = [c["name"] for c in session["cameras"]]
    fps = session["fps"]

    print("finding the boards")
    ref_frames = session["cameras"][0]["frames"]
    jobs = [(camera, board_path, needed_frames(camera, ref_frames, fps, args.step),
             os.path.join(take_dir, f"{camera['name']}_charuco.npz")) for camera in session["cameras"]]
    with multiprocessing.get_context("spawn").Pool(len(jobs)) as pool:
        flat = pool.map(detect_camera, jobs)
    # The detections are in the PRINTED size: corner ids do not depend on the scale, the object points do.
    detections = [by_frame(f) for f in flat]

    print("lenses")
    lenses = []
    for c, name in enumerate(names):
        cam_size = (session["cameras"][c]["width"], session["cameras"][c]["height"])
        prior = lens_prior(args.lens_prior, cam_size) if args.lens_prior else None
        lens = calibrate_lens(name, cam_size, detections[c], sheets, args.lens_views, args.rational, prior)
        lenses.append(lens)
        K = lens["K"]
        print(f"  {name}: {lens['views']} views of {lens['candidates']}, rms {lens['rms']:.2f} px, "
              f"f {K[0, 0]:.0f}/{K[1, 1]:.0f}, centre {K[0, 2]:.0f},{K[1, 2]:.0f}, "
              f"k {np.round(lens['dist'][:5], 4).tolist()}, tilt up to {lens['max_tilt']:.0f} deg")
        if args.centre == "picture":
            K[0, 2], K[1, 2] = cam_size[0] / 2.0, cam_size[1] / 2.0
            K[1, 1] = K[0, 0]
        if lens["empty_cells"] and prior is None:
            print(f"  WARNING {name}: {lens['empty_cells']} of {CELLS[0] * CELLS[1]} picture cells never saw a "
                  f"corner (corners per cell, top row first: {lens['corner_cells'].tolist()}): bring the near "
                  "board to the edges", file=sys.stderr)

    print("board poses")
    observations, times = pose_observations(session, detections, sheets, lenses, args.step, args.still_px)
    offsets = sheet_offsets(observations, sheets)
    views = group_views(observations, sheets, offsets)
    poses, shared = chain_cameras(len(names), views)
    print(f"  {len(observations)} sheet views; instants shared per camera pair: {shared}")

    body = None
    metre_from_body = False
    if args.body:
        print("body joints")
        body = body_problem([os.path.expanduser(t) for t in args.body], names, args.body_step, lenses)
        # Boards that tied no camera to another leave the metre to the person (see --eye-height).
        metre_from_body = any(p is None for p in poses)
        if metre_from_body and not (args.eye_height or args.height):
            raise SystemExit("no board was seen by two cameras at once: the metre must come from the person, pass "
                             "--eye-height (or --height)")
        poses = place_by_body(pair_by_body(poses, body, names), body, names)
    unplaced = [names[c] for c, p in enumerate(poses) if p is None]
    if unplaced:
        raise SystemExit(f"{unplaced} never saw a board at the same time as the others: film the board in front "
                         "of two neighbouring cameras at once, or pass --body takes")

    inst_poses = instant_poses(observations, views, poses)
    # The lens views join the bundle (each one its own board pose), so the lenses are refined there too.
    lens_observations = []
    for c, lens in enumerate(lenses):
        for v in lens["picked"]:
            if v["sheet"] not in offsets:
                continue
            pose = board_pose(sheets[v["sheet"]].corners_m()[v["ids"]], v["xy"], lens["K"], lens["dist"])
            if pose is None:
                continue
            key = -1 - len(lens_observations)
            lens_observations.append({"cam": c, "inst": key, "sheet": v["sheet"], "ids": v["ids"], "xy": v["xy"],
                                      "R": pose[0], "t": pose[1], "err": pose[2]})
            group_pose = compose(pose[0], pose[1], *invert(*offsets[v["sheet"]]))
            inst_poses[(key, sheets[v["sheet"]].group)] = compose(*invert(*poses[c]), *group_pose)
    problem = corner_problem(observations, sheets, offsets, lenses, args.max_board_poses, lens_observations)
    problem["fix_dist"] = bool(args.lens_prior)
    problem["focal_only"] = args.centre is not None
    body_points = None
    body_ids = None
    if body is not None:
        X, ok = triangulate_points(body["point"], body["cam"], body["uv"], body["weight"], poses, body["n_points"])
        body, body_ids = compact_body(body, ok)
        body_points = X[body_ids]
        problem["body"] = body

    print("bundle adjustment")
    full = problem
    corner_err = body_err = None
    mask_c = np.ones(full["corners"]["cam"].size, bool)
    mask_b = None if body is None else np.ones(body["cam"].size, bool)
    for round_ in range(2):
        sub = select(full, mask_c, mask_b)
        poses, inst_poses, offsets, pts, corner_err, body_err = bundle_adjust(
            sub, poses, inst_poses, offsets, body_points, 1.0, 50)
        if body is not None:
            body_points = pts
        if round_ == 0:
            limit = max(4 * np.median(corner_err), 1.5)
            mask_c[np.nonzero(mask_c)[0][corner_err > limit]] = False
            if body is not None:
                limit_b = max(4 * np.median(body_err), 10.0)
                mask_b[np.nonzero(mask_b)[0][body_err > limit_b]] = False
            print(f"  dropped {np.sum(corner_err > limit)} corners over {limit:.1f} px")
    sub = select(full, mask_c, mask_b)
    for c, lens in enumerate(lenses):
        fx, fy, cx, cy = full["intr"][c]
        refined = np.array([[fx, 0, cx], [0, fy, cy], [0, 0, 1.0]])
        print(f"  {names[c]}: lens refined by the other cameras: f {lens['K'][0, 0]:.0f} -> {fx:.0f}, centre "
              f"{lens['K'][0, 2]:.0f},{lens['K'][1, 2]:.0f} -> {cx:.0f},{cy:.0f}")
        lens["K"], lens["dist"] = refined, full["dist"][c, :full["n_dist"]].copy()

    # World frame. Every instant's board pose again, through the refined lenses, cameras and sheet placements.
    centres = np.array([-R.T @ t for R, t in poses])
    step_s = args.step / fps
    observations, _ = pose_observations(session, detections, sheets, lenses, args.step, args.still_px)
    all_poses = instant_poses(observations, group_views(observations, sheets, offsets), poses)
    if args.floor_take:
        floor = floor_in_take(os.path.abspath(os.path.expanduser(args.floor_take)), sheets, offsets, poses, lenses,
                              args)
        if floor is None:
            print(f"  WARNING: no board lying still and flat in {args.floor_take}", file=sys.stderr)
    else:
        floor = floor_from_board(all_poses, observations, sheets, offsets, times, step_s, poses, lenses,
                                 args.floor_time, args.board_thickness_mm / 1000.0)
    floor_note, floor_rms, feet_share = "", None, None
    if floor is not None:
        normal, origin = floor[0], floor[1]
        floor_note = floor_text(floor, names)
    elif body is not None:
        from calibrate import plane_fit
        feet = body_points[body["floor"]]
        normal, offset, inliers = plane_fit(feet)
        normal = normal * np.sign(np.mean(centres @ normal) - feet[inliers].mean(axis=0) @ normal)
        offset = feet[inliers].mean(axis=0) @ normal
        origin = feet[inliers].mean(axis=0)
        origin -= normal * (origin @ normal - offset)
        floor_rms = float(np.sqrt(np.mean((feet[inliers] @ normal - offset) ** 2)))
        feet_share = float(inliers.mean())
    else:
        normal, origin = camera_up(poses), aim_point(poses)
        floor_note = "NO FLOOR: Y = 0 is the cameras' aim point, not the floor (lay the board flat, or pass --body)"
        print(f"  WARNING: {floor_note}", file=sys.stderr)
    if metre_from_body:
        # The cameras were tied by the person alone, so the reconstruction has no unit: the eye height gives it.
        eyes = (body_points[body["eye"] > 0] - origin) @ normal
        target = args.eye_height or EYE_HEIGHT_RATIO * args.height
        metre = target / float(np.percentile(eyes, 90))
        poses = [(R, t * metre) for R, t in poses]
        origin, body_points = origin * metre, body_points * metre
        if floor_rms is not None:
            floor_rms *= metre
    if feet_share is not None:
        floor_note = f"floor from the toes and heels (rms {100 * floor_rms:.1f} cm over {100 * feet_share:.0f} %)"
    if metre_from_body:
        floor_note += f"; metre from the eye height {target:.3f} m (no board seen by two cameras at once)"
    Rw = axes_from(normal, poses)
    cameras, report = [], []
    for c, name in enumerate(names):
        R, t = poses[c]
        R2, t2 = R @ Rw.T, R @ origin + t
        lens = lenses[c]
        cameras.append({"name": name, "width": session["cameras"][c]["width"],
                        "height": session["cameras"][c]["height"], "K": lens["K"].tolist(),
                        "dist": lens["dist"].tolist(), "rvec": cv2.Rodrigues(R2)[0].ravel().tolist(),
                        "tvec": t2.tolist()})
        mine = sub["corners"]["cam"] == c
        e = corner_err[mine]
        centre = -R2.T @ t2
        entry = {"camera": name, "lens_rms_px": lens["rms"], "lens_views": lens["views"],
                 "corners": int(mine.sum()), "median_px": float(np.median(e)) if e.size else None,
                 "p90_px": float(np.percentile(e, 90)) if e.size else None, "position_m": centre.round(3).tolist()}
        line = (f"{name}: lens {lens['rms']:.2f} px ({lens['views']} views), bundle median "
                f"{entry['median_px'] or float('nan'):.2f} px / 90 % {entry['p90_px'] or float('nan'):.2f} px over "
                f"{mine.sum()} corners, at {centre.round(2)} m")
        if body is not None:
            eb = body_err[sub["body"]["cam"] == c]
            entry["body_median_px"] = float(np.median(eb)) if eb.size else None
            line += f", body {entry['body_median_px'] or float('nan'):.1f} px"
        report.append(entry)
        print(line)
    print(floor_note)
    if body is not None:
        world = (body_points - origin) @ Rw.T
        eyes = world[body["eye"] > 0, 1]
        if eyes.size:
            eye = float(np.percentile(eyes, 90))
            check = f"; expected {EYE_HEIGHT_RATIO * args.height:.2f} m for {args.height} m" if args.height else ""
            print(f"eye height measured {eye:.2f} m{check}")
    calibration = {"method": "charuco", "square_mm": args.square_mm, "take": take_dir,
                   "body_takes": [os.path.abspath(os.path.expanduser(t)) for t in args.body],
                   "height_m": args.height, "cameras": cameras, "report": report, "floor": floor_note,
                   "floor_rms_m": floor_rms,
                   "sheet_offsets_mm": {str(s): (1000 * offsets[s][1]).round(1).tolist() for s in offsets},
                   "sheet_offsets": {str(s): {"rvec": cv2.Rodrigues(offsets[s][0])[0].ravel().tolist(),
                                              "tvec": offsets[s][1].tolist()} for s in offsets}}
    with open(os.path.expanduser(args.out), "w") as f:
        json.dump(calibration, f, indent=1)
    print(f"wrote {args.out}")


if __name__ == "__main__":
    main()
