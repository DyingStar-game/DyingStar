#!/usr/bin/env python3
"""Calibrate fixed cameras from the filmed person alone (no checkerboard).

Every body joint seen by two cameras at the same instant is a point the cameras share, and a few takes with
large movements give tens of thousands of them all over the room. From those:
  1. a guess of the focal length (several are tried: the lens is unknown), no distortion;
  2. the essential matrix of the camera pair sharing the most points gives their relative pose, the shared
     points are triangulated, the other cameras are placed on them (PnP);
  3. a bundle adjustment refines every pose, the points, and ONE focal length and radial distortion (k1, k2,
     k3) shared by all cameras (the same model filmed every view), with a robust loss; the worst
     observations are dropped and it runs again;
  4. the world is set on the floor: Y up, normal of the plane through the toes and heels, origin on it, metres
     from the person's height (eye height = 0.936 x height).

usage: calibrate.py --out calibration.json --height 1.80 <take_dir> [<take_dir> ...]

The take dirs hold session.json (sync.py) and <cam>_kp2d.npz (detect2d.py). Prints the reprojection error per
camera: a few pixels on a 4K picture is a good calibration. Run with the mocap venv (see README.md).
"""
import argparse
import json
import os
import time

import cv2
import numpy as np
from scipy.optimize import least_squares
from scipy.sparse import coo_matrix

from mocap_common import CALIBRATION_POINTS, FLOOR_POINTS, load_kp2d, load_session, sample_at, score_weight

MIN_SCORE = 3.5  # RTMW score (see mocap_common.SCORE_FULL): clearly seen points only
EYE_HEIGHT_RATIO = 0.936
N_INTRINSICS = 4  # f, k1, k2, k3


def gather(take_dirs, step):
    """Observations of the calibration points: arrays point_id, camera, pixel (N, 2), weight."""
    camera_names, size = None, None
    point_of, cams, pixels, weights = [], [], [], []
    floor_point = []  # per point: is it a toe / heel
    eye_point = []  # per point: 1 left eye, 2 right eye, 0 otherwise
    take_of_point = []
    next_point = 0
    for take_index, take_dir in enumerate(take_dirs):
        session = load_session(take_dir)
        names = [c["name"] for c in session["cameras"]]
        if camera_names is None:
            camera_names = names
            size = (session["cameras"][0]["width"], session["cameras"][0]["height"])
        assert names == camera_names, f"{take_dir}: cameras {names} differ from {camera_names}"
        fps = session["fps"]
        frames = session["cameras"][0]["frames"]
        times = np.arange(0, frames, step) / fps
        per_cam = []
        for camera in session["cameras"]:
            kp, score = load_kp2d(take_dir, camera["name"])
            points, scores = sample_at(kp, score, times + camera["delay_s"], fps)
            per_cam.append((points[:, CALIBRATION_POINTS], scores[:, CALIBRATION_POINTS]))
        seen = np.stack([s >= MIN_SCORE for _, s in per_cam])  # (cams, frames, kp)
        shared = seen.sum(axis=0) >= 2
        frame_idx, kp_idx = np.nonzero(shared)
        ids = next_point + np.arange(frame_idx.size)
        next_point += frame_idx.size
        for c, (points, scores) in enumerate(per_cam):
            mask = seen[c, frame_idx, kp_idx]
            point_of.append(ids[mask])
            cams.append(np.full(mask.sum(), c))
            pixels.append(points[frame_idx[mask], kp_idx[mask]])
            weights.append(score_weight(scores[frame_idx[mask], kp_idx[mask]]))
        keypoint = np.array(CALIBRATION_POINTS)[kp_idx]
        floor_point.append(np.isin(keypoint, FLOOR_POINTS))
        eye_point.append(np.where(keypoint == 1, 1, np.where(keypoint == 2, 2, 0)))
        take_of_point.append(np.full(ids.size, take_index))
        print(f"  {os.path.basename(take_dir)}: {ids.size} shared points")
    return {
        "cameras": camera_names, "size": size, "n_points": next_point,
        "point": np.concatenate(point_of), "cam": np.concatenate(cams),
        "pixel": np.concatenate(pixels).astype(np.float64), "weight": np.concatenate(weights).astype(np.float64),
        "floor": np.concatenate(floor_point), "eye": np.concatenate(eye_point),
        "take": np.concatenate(take_of_point),
    }


def rodrigues(rvecs):
    """(C, 3) rotation vectors -> (C, 3, 3) matrices."""
    return np.stack([cv2.Rodrigues(r)[0] for r in rvecs])


def project(points, rvecs, tvecs, intr, size, cams):
    """Pixels of points (N, 3) seen by cameras cams (N,), shared intrinsics [f, k1, k2, k3]."""
    R = rodrigues(rvecs)
    cam_points = np.einsum("nij,nj->ni", R[cams], points) + tvecs[cams]
    z = np.where(cam_points[:, 2] > 1e-3, cam_points[:, 2], 1e-3)
    x, y = cam_points[:, 0] / z, cam_points[:, 1] / z
    r2 = x * x + y * y
    radial = 1 + intr[1] * r2 + intr[2] * r2 * r2 + intr[3] * r2 * r2 * r2
    return np.stack([intr[0] * x * radial + size[0] / 2, intr[0] * y * radial + size[1] / 2], axis=1)


def camera_matrix(f, size):
    return np.array([[f, 0, size[0] / 2], [0, f, size[1] / 2], [0, 0, 1]], np.float64)


def dist_coeffs(intr):
    return np.array([intr[1], intr[2], 0, 0, intr[3]], np.float64)


def triangulate(obs, n_points, rvecs, tvecs, intr, size, known=None):
    """Linear (DLT) triangulation of every point seen by >= 2 posed cameras. Returns (points, ok)."""
    K = camera_matrix(intr[0], size)
    norm = cv2.undistortPoints(obs["pixel"].reshape(-1, 1, 2), K, dist_coeffs(intr)).reshape(-1, 2)
    posed = np.array([r is not None for r in rvecs]) if known is None else known
    R = [cv2.Rodrigues(r)[0] if p else None for r, p in zip(rvecs, posed)]
    keep = posed[obs["cam"]]
    order = np.argsort(obs["point"][keep], kind="stable")
    point = obs["point"][keep][order]
    cam = obs["cam"][keep][order]
    uv = norm[keep][order]
    w = obs["weight"][keep][order]
    points = np.zeros((n_points, 3))
    ok = np.zeros(n_points, bool)
    starts = np.r_[0, np.nonzero(np.diff(point))[0] + 1]
    ends = np.r_[starts[1:], point.size]
    for s, e in zip(starts, ends):
        if e - s < 2:
            continue
        rows = []
        for i in range(s, e):
            P = np.hstack([R[cam[i]], tvecs[cam[i]].reshape(3, 1)])
            rows.append(w[i] * (uv[i, 0] * P[2] - P[0]))
            rows.append(w[i] * (uv[i, 1] * P[2] - P[1]))
        _, _, vt = np.linalg.svd(np.array(rows))
        X = vt[-1]
        if abs(X[3]) < 1e-12:
            continue
        X = X[:3] / X[3]
        depths = [(R[cam[i]] @ X + tvecs[cam[i]])[2] for i in range(s, e)]
        if min(depths) <= 0:
            continue
        points[point[s]] = X
        ok[point[s]] = True
    return points, ok


def initialise(obs, f0):
    """Poses of every camera from essential matrices + PnP, for one focal length guess, no distortion."""
    n_cams = len(obs["cameras"])
    size = obs["size"]
    intr = np.array([f0, 0.0, 0.0, 0.0])
    K = camera_matrix(f0, size)
    norm = cv2.undistortPoints(obs["pixel"].reshape(-1, 1, 2), K, None).reshape(-1, 2)
    by_cam = []
    for c in range(n_cams):
        mask = obs["cam"] == c
        by_cam.append(dict(zip(obs["point"][mask], norm[mask])))
    best, pair = 0, None
    for a in range(n_cams):
        for b in range(a + 1, n_cams):
            n = len(by_cam[a].keys() & by_cam[b].keys())
            if n > best:
                best, pair = n, (a, b)
    a, b = pair
    common = sorted(by_cam[a].keys() & by_cam[b].keys())
    pa = np.array([by_cam[a][p] for p in common])
    pb = np.array([by_cam[b][p] for p in common])
    E, inliers = cv2.findEssentialMat(pa, pb, np.eye(3), method=cv2.RANSAC, prob=0.999, threshold=8.0 / f0)
    _, R, t, _ = cv2.recoverPose(E, pa, pb, np.eye(3), mask=inliers)
    rvecs = [None] * n_cams
    tvecs = np.zeros((n_cams, 3))
    rvecs[a] = np.zeros(3)
    rvecs[b] = cv2.Rodrigues(R)[0].reshape(3)
    tvecs[b] = t.reshape(3)
    points, ok = triangulate(obs, obs["n_points"], rvecs, tvecs, intr, size)
    for c in range(n_cams):
        if rvecs[c] is not None:
            continue
        ids = [p for p in by_cam[c] if ok[p]]
        if len(ids) < 20:
            raise RuntimeError(f"camera {obs['cameras'][c]} shares only {len(ids)} points with the base pair")
        found, rvec, tvec, inl = cv2.solvePnPRansac(points[ids], np.array([by_cam[c][p] for p in ids]),
                                                    np.eye(3), None, reprojectionError=8.0 / f0,
                                                    iterationsCount=500)
        if not found:
            raise RuntimeError(f"PnP failed for camera {obs['cameras'][c]}")
        rvecs[c] = rvec.reshape(3)
        tvecs[c] = tvec.reshape(3)
    rvecs = np.array(rvecs)
    points, ok = triangulate(obs, obs["n_points"], rvecs, tvecs, intr, size)
    return pair, rvecs, tvecs, intr, points, ok


def bundle_adjust(obs, pair, rvecs, tvecs, intr, points, active, f_scale, free_distortion=True, max_nfev=150):
    """Refines intrinsics, poses (camera pair[0] fixed, |t of pair[1]| = 1) and points."""
    n_cams = len(obs["cameras"])
    size = obs["size"]
    keep = active[obs["point"]] & obs["use"]
    point_ids = np.nonzero(active)[0]
    remap = -np.ones(obs["n_points"], int)
    remap[point_ids] = np.arange(point_ids.size)
    p_idx = remap[obs["point"][keep]]
    c_idx = obs["cam"][keep]
    pixel = obs["pixel"][keep]
    sw = np.sqrt(obs["weight"][keep])
    n_intr = N_INTRINSICS if free_distortion else 1
    fixed = pair[0]
    moving = [c for c in range(n_cams) if c != fixed]
    n_cam_params = 6 * len(moving)

    def unpack(x):
        full_intr = intr.copy()
        full_intr[:n_intr] = x[:n_intr]
        full_intr[0] *= size[0]  # the focal length travels as a fraction of the width, like the other O(1) values
        r = rvecs.copy()
        t = tvecs.copy()
        cam_params = x[n_intr:n_intr + n_cam_params].reshape(-1, 6)
        for i, c in enumerate(moving):
            r[c] = cam_params[i, :3]
            t[c] = cam_params[i, 3:]
        pts = x[n_intr + n_cam_params:].reshape(-1, 3)
        return full_intr, r, t, pts

    def residuals(x):
        full_intr, r, t, pts = unpack(x)
        uv = project(pts[p_idx], r, t, full_intr, size, c_idx)
        res = ((uv - pixel) * sw[:, None]).ravel()
        gauge = 100.0 * (np.linalg.norm(t[pair[1]]) - 1.0)
        return np.r_[res, gauge]

    x0 = np.r_[intr[:n_intr] / np.r_[size[0], np.ones(n_intr - 1)],
               np.hstack([np.r_[rvecs[c], tvecs[c]] for c in moving]), points[point_ids].ravel()]
    n_res = 2 * p_idx.size + 1
    rows, cols = [], []
    obs_rows = np.arange(p_idx.size)
    cam_slot = np.array([moving.index(c) if c in moving else -1 for c in range(n_cams)])[c_idx]
    for k in range(2):
        r = 2 * obs_rows + k
        for j in range(n_intr):
            rows.append(r)
            cols.append(np.full(r.size, j))
        has_cam = cam_slot >= 0
        for j in range(6):
            rows.append(r[has_cam])
            cols.append(n_intr + 6 * cam_slot[has_cam] + j)
        for j in range(3):
            rows.append(r)
            cols.append(n_intr + n_cam_params + 3 * p_idx + j)
    i = moving.index(pair[1])
    rows.append(np.full(3, n_res - 1))
    cols.append(n_intr + 6 * i + 3 + np.arange(3))
    rows, cols = np.concatenate(rows), np.concatenate(cols)
    sparsity = coo_matrix((np.ones(rows.size, np.uint8), (rows, cols)), shape=(n_res, x0.size))
    start = time.time()
    result = least_squares(residuals, x0, jac_sparsity=sparsity.tocsr(), method="trf", loss="huber",
                           f_scale=f_scale, max_nfev=max_nfev, verbose=0)
    full_intr, r, t, pts = unpack(result.x)
    points = points.copy()
    points[point_ids] = pts
    print(f"    BA: {p_idx.size} observations, {point_ids.size} points, {result.nfev} evaluations, "
          f"{time.time() - start:.0f} s, f={full_intr[0]:.0f} k={full_intr[1]:+.4f},{full_intr[2]:+.4f},"
          f"{full_intr[3]:+.4f}")
    return r, t, full_intr, points


def errors(obs, rvecs, tvecs, intr, points, active):
    keep = active[obs["point"]]
    uv = project(points[obs["point"]], rvecs, tvecs, intr, obs["size"], obs["cam"])
    err = np.linalg.norm(uv - obs["pixel"], axis=1)
    err[~keep] = np.inf
    return err


def calibrate_for(obs, f0, f_scale):
    pair, rvecs, tvecs, intr, points, ok = initialise(obs, f0)
    # Scale so the base pair's baseline is 1 (the bundle adjustment's gauge).
    scale = 1.0 / np.linalg.norm(tvecs[pair[1]])
    tvecs, points = tvecs * scale, points * scale
    obs["use"] = np.ones(obs["point"].size, bool)
    rvecs, tvecs, intr, points = bundle_adjust(obs, pair, rvecs, tvecs, intr, points, ok, 4 * f_scale, False)
    for round_ in range(3):
        rvecs, tvecs, intr, points = bundle_adjust(obs, pair, rvecs, tvecs, intr, points, ok, f_scale,
                                                   max_nfev=400 if round_ == 2 else 150)
        err = errors(obs, rvecs, tvecs, intr, points, ok)
        finite = err[np.isfinite(err)]
        limit = max(4 * np.median(finite), 3 * f_scale)
        obs["use"] = err < limit
        # A point needs two views left to stay in.
        counts = np.bincount(obs["point"][obs["use"]], minlength=obs["n_points"])
        ok = ok & (counts >= 2)
    err = errors(obs, rvecs, tvecs, intr, points, ok)
    return pair, rvecs, tvecs, intr, points, ok, err


def plane_fit(points):
    """RANSAC plane through most of the points: (normal, offset) with normal . p = offset."""
    rng = np.random.default_rng(0)
    best, best_count = None, -1
    spread = np.median(np.linalg.norm(points - np.median(points, axis=0), axis=1))
    threshold = 0.02 * spread
    for _ in range(2000):
        sample = points[rng.choice(len(points), 3, replace=False)]
        normal = np.cross(sample[1] - sample[0], sample[2] - sample[0])
        if np.linalg.norm(normal) < 1e-9:
            continue
        normal /= np.linalg.norm(normal)
        count = (np.abs(points @ normal - normal @ sample[0]) < threshold).sum()
        if count > best_count:
            best, best_count = (normal, normal @ sample[0]), count
    normal, offset = best
    inliers = np.abs(points @ normal - offset) < threshold
    centre = points[inliers].mean(axis=0)
    _, _, vt = np.linalg.svd(points[inliers] - centre)
    normal = vt[-1]
    return normal, normal @ centre, inliers


def to_world(obs, rvecs, tvecs, points, ok, height):
    """Floor plane -> Y up, origin on the floor under the person, metres from the eye height."""
    floor_ids = np.nonzero(ok)[0]
    floor_ids = floor_ids[obs["floor"][floor_ids]]
    normal, offset, inliers = plane_fit(points[floor_ids])
    eyes = np.nonzero(ok & (obs["eye"] > 0))[0]
    if np.median(points[eyes] @ normal - offset) < 0:
        normal, offset = -normal, -offset
    eye_height = np.percentile(points[eyes] @ normal - offset, 90)  # standing straight, not bending
    s = height * EYE_HEIGHT_RATIO / eye_height
    origin = points[floor_ids[inliers]].mean(axis=0)
    origin -= normal * (origin @ normal - offset)
    # World X: the first camera's right projected on the floor (any yaw does; the retarget faces the body).
    R0 = cv2.Rodrigues(rvecs[0])[0]
    x_axis = R0.T @ np.array([1.0, 0, 0])
    x_axis -= normal * (x_axis @ normal)
    x_axis /= np.linalg.norm(x_axis)
    z_axis = np.cross(x_axis, normal)
    Rw = np.stack([x_axis, normal, z_axis])  # rows: world axes in the old frame
    new_r, new_t = [], []
    for r, t in zip(rvecs, tvecs):
        R = cv2.Rodrigues(r)[0]
        new_r.append(cv2.Rodrigues(R @ Rw.T)[0].reshape(3))
        new_t.append(s * (R @ origin + t))
    world = s * (points - origin) @ Rw.T
    floor_rms = np.sqrt(np.mean((world[floor_ids[inliers], 1]) ** 2))
    return np.array(new_r), np.array(new_t), world, s, floor_rms, inliers.mean()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("takes", nargs="+", help="take folders (session.json + <cam>_kp2d.npz)")
    parser.add_argument("--out", required=True, help="calibration.json to write")
    parser.add_argument("--height", type=float, default=1.75, help="the filmed person's height, metres")
    parser.add_argument("--step", type=int, default=3, help="use one frame in N")
    parser.add_argument("--focal", default="0.35,0.45,0.55,0.7,0.9",
                        help="focal length guesses, as fractions of the picture width")
    args = parser.parse_args()

    print("gathering observations")
    obs = gather([os.path.expanduser(t) for t in args.takes], args.step)
    size = obs["size"]
    print(f"  {obs['n_points']} points, {obs['point'].size} observations, cameras {obs['cameras']}")
    best = None
    for fraction in [float(v) for v in args.focal.split(",")]:
        f0 = fraction * size[0]
        print(f"focal guess {f0:.0f} px ({fraction} x width)")
        try:
            result = calibrate_for(obs, f0, f_scale=3.0)
        except (RuntimeError, cv2.error, np.linalg.LinAlgError) as exc:
            print(f"  failed: {exc}")
            continue
        err = result[-1]
        median = np.median(err[obs["use"] & np.isfinite(err)])
        kept = (obs["use"] & np.isfinite(err)).mean()
        print(f"  median reprojection {median:.2f} px, {100 * kept:.0f} % of observations kept")
        if best is None or median / max(kept, 1e-3) < best[0]:
            best = (median / max(kept, 1e-3), result, obs["use"].copy())
    if best is None:
        raise SystemExit("no focal guess converged")
    pair, rvecs, tvecs, intr, points, ok, err = best[1]
    obs["use"] = best[2]
    rvecs, tvecs, world, scale, floor_rms, floor_share = to_world(obs, rvecs, tvecs, points, ok, args.height)
    K = camera_matrix(intr[0], size)
    cameras, report = [], []
    for c, name in enumerate(obs["cameras"]):
        mine = (obs["cam"] == c) & obs["use"] & np.isfinite(err)
        e = err[mine]
        cameras.append({"name": name, "width": size[0], "height": size[1], "K": K.tolist(),
                        "dist": dist_coeffs(intr).tolist(), "rvec": rvecs[c].tolist(), "tvec": tvecs[c].tolist()})
        R = cv2.Rodrigues(rvecs[c])[0]
        centre = -R.T @ tvecs[c]
        report.append({"camera": name, "observations": int(mine.sum()), "median_px": float(np.median(e)),
                       "p90_px": float(np.percentile(e, 90)), "position_m": centre.round(3).tolist()})
        print(f"{name}: median {np.median(e):.2f} px, 90 % {np.percentile(e, 90):.2f} px, "
              f"{mine.sum()} observations, at {centre.round(2)} m (floor = Y 0)")
    print(f"f = {intr[0]:.0f} px ({np.degrees(2 * np.arctan(size[0] / 2 / intr[0])):.0f} deg across), "
          f"k = {intr[1]:+.4f} {intr[2]:+.4f} {intr[3]:+.4f}; floor fit rms {100 * floor_rms:.1f} cm over "
          f"{100 * floor_share:.0f} % of the toes and heels")
    with open(args.out, "w") as f:
        json.dump({"height_m": args.height, "takes": [os.path.abspath(os.path.expanduser(t)) for t in args.takes],
                   "cameras": cameras, "report": report, "floor_rms_m": floor_rms}, f, indent=1)
    print(f"wrote {args.out}")


if __name__ == "__main__":
    main()
