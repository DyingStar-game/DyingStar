#!/usr/bin/env python3
"""End-to-end check of the ChArUco calibration on rendered videos whose cameras are known.

Four 4K cameras (f = 2700 px, like the real ones) with distortion stand at the corners of a room (two high,
two low). The script films, as a person following the README would: the near board moved and paused all over
each camera's picture, the large board (four sheets glued slightly crooked) turned by steps in the middle with a
pause at each, then lying on the floor. The session's sync is wrong by a fraction of a frame, as the sound
leaves it. It then runs charuco_board.py and calibrate_charuco.py on those videos and compares what they found
with the truth: lenses, camera positions, floor, where each sheet sits, triangulated points.

A second run adds a made-up person (body and feet joints with 2 px of noise, feet on the floor) through --body
and takes the floor from the feet instead of the board.

usage: selftest_charuco.py --work /tmp/somewhere [--keep]

Exit code 0 when every check passes. Run with the mocap venv (see README.md); takes a few minutes.
"""
import argparse
import json
import multiprocessing
import os
import shutil
import subprocess
import sys

import cv2
import numpy as np
from scipy.spatial.transform import Rotation, Slerp

from charuco_board import PAGE_MM, load_board
from mocap_common import UNDISTORT_CRITERIA, load_calibration

FPS = 30.0
SIZE = (3840, 2160)
TRUE_DELAY_S = [0.0, 0.21, -0.13, 0.05]
SYNC_ERROR_FRAMES = [0.0, 0.4, -0.3, 0.15]  # what the "sound" got wrong
LENS_GRID = (4, 3)  # near board positions across each camera's picture
LENS_HOLD_S, LENS_MOVE_S = 0.4, 0.3
TURN_STEPS = 12  # large board headings, 30 deg apart
TURN_HOLD_S, TURN_MOVE_S = 1.0, 0.6
FLOOR_S = 3.0
LEVELS = (16.0, 8.0, 4.0, 2.0, 1.0, 0.5)  # px per mm of the sheet pictures


def look_at(centre, target):
    z = target - centre
    z /= np.linalg.norm(z)
    x = np.cross(z, [0.0, 1.0, 0.0])
    x /= np.linalg.norm(x)
    y = np.cross(z, x)
    R = np.stack([x, y, z])
    return R, -R @ centre


def cameras():
    out = []
    corners = [(-2.2, 2.1, 2.2), (2.2, 1.3, 2.3), (2.3, 2.0, -2.1), (-2.1, 1.25, -2.2)]
    for i, c in enumerate(corners):
        centre = np.array(c)
        R, t = look_at(centre, np.array([0.0, 0.95, 0.0]))
        fx = 2700.0 + 40 * i
        K = np.array([[fx, 0, 1920 + 12 * i], [0, fx, 1080 - 8 * i], [0, 0, 1]])
        dist = np.array([-0.06 + 0.01 * i, 0.012, 0.0005, -0.0003, -0.002])
        out.append({"R": R, "t": t, "K": K, "dist": dist, "centre": centre})
    return out


def large_offsets(sheets):
    """Sheet frame -> large board frame (sheet 1's frame), 2 x 2 pages, each a little off."""
    w, h = PAGE_MM
    rng = np.random.default_rng(3)
    out = {}
    ox, oy = sheets[1].offset_mm()
    for k, s in enumerate(sheets[1:]):
        col, row = k % 2, k // 2
        shift = np.array([col * w, row * h, 0.0]) + (0 if k == 0 else np.r_[rng.uniform(-3, 3, 2), 0.0])
        R = np.eye(3) if k == 0 else Rotation.from_euler("z", rng.uniform(-1.0, 1.0), degrees=True).as_matrix()
        out[s.index] = (R, shift / 1000.0)
    return out


def board_centre(sheets, members, offsets):
    pts = np.concatenate([sheets[s].corners_m() @ offsets[s][0].T + offsets[s][1] for s in members])
    return pts.mean(axis=0)


def facing(direction, roll_deg, tilt_axis, tilt_deg):
    """Board frame -> world: its z (into the print) along `direction`, then tilted and rolled."""
    z = direction / np.linalg.norm(direction)
    x = np.cross([0.0, 1.0, 0.0], z)
    if np.linalg.norm(x) < 1e-6:
        x = np.array([1.0, 0, 0])
    x /= np.linalg.norm(x)
    y = np.cross(z, x)
    base = np.stack([x, y, z], axis=1)
    turn = Rotation.from_rotvec(np.radians(tilt_deg) * tilt_axis).as_matrix() @ Rotation.from_euler(
        "z", roll_deg, degrees=True).as_matrix()
    return base @ turn


class Scene:
    """The board pose (group, R, t: board frame -> world) at any reference time."""

    def __init__(self, cams, sheets, offsets):
        rng = np.random.default_rng(7)
        self.segments = []
        self.sheets, self.offsets = sheets, offsets
        self.large = [s.index for s in sheets if s.group == "large"]
        self.centres = {"near": board_centre(sheets, [0], offsets),
                        "large": board_centre(sheets, self.large, offsets)}
        time = 0.0
        for cam in cams:
            keys = []
            for v in np.linspace(0.15, 0.85, LENS_GRID[1]):
                row = np.linspace(0.12, 0.88, LENS_GRID[0])
                for u in (row if len(keys) // LENS_GRID[0] % 2 == 0 else row[::-1]):  # a hand sweeps rows
                    pixel = np.array([u * SIZE[0], v * SIZE[1]])
                    ray = np.linalg.inv(cam["K"]) @ np.r_[pixel, 1.0]
                    point_cam = ray / ray[2] * rng.uniform(0.5, 0.8)
                    axis = Rotation.from_euler("z", rng.uniform(0, 360), degrees=True).apply([1.0, 0, 0])
                    R_cam = facing(np.array([0, 0, 1.0]), rng.uniform(-20, 20), axis, rng.uniform(10, 55))
                    keys.append((cam["R"].T @ R_cam, cam["R"].T @ (point_cam - cam["t"])))
            time = self.path("near", keys, time, LENS_HOLD_S, LENS_MOVE_S)
        self.turn_start = time
        keys = []
        for k in range(TURN_STEPS):
            yaw = 2 * np.pi * k / TURN_STEPS
            centre = np.array([0.25 * np.cos(2 * yaw), 0.8 if k % 2 else 1.3, 0.25 * np.sin(2 * yaw)])
            direction = np.array([np.sin(yaw), rng.uniform(-0.3, 0.3), np.cos(yaw)])
            keys.append((facing(direction, rng.uniform(-10, 10), np.array([1.0, 0, 0]), 0.0), centre))
        time = self.path("large", keys, time, TURN_HOLD_S, TURN_MOVE_S)
        R_floor = np.stack([[1.0, 0, 0], [0, 0, 1.0], [0, -1.0, 0]], axis=1)  # x->X, y->Z, z->-Y (print up)
        self.floor_start = time + 0.5
        self.path("large", [(R_floor, np.zeros(3))], time + 0.5, FLOOR_S, 0.0)
        self.duration = time + 0.5 + FLOOR_S + 0.3

    def path(self, group, keys, time, hold, move):
        """Board centred on each key point: held still `hold` s, then carried to the next in `move` s."""
        local = self.centres[group]

        def pose(R, centre):
            return R, centre - R @ local

        for i, (R, centre) in enumerate(keys):
            self.segments.append((time, time + hold, group, lambda s, R=R, c=centre: pose(R, c)))
            time += hold
            if i + 1 < len(keys) and move > 0:
                R1, c1 = keys[i + 1]
                turn = Rotation.from_matrix(np.stack([R, R1]))

                def moving(s, start=time, c0=centre, c1=c1, turn=turn):
                    a = (s - start) / move
                    a = a * a * (3 - 2 * a)  # a hand starts and stops softly
                    R_a = Slerp([0, 1], turn)([a]).as_matrix()[0]
                    return pose(R_a, c0 * (1 - a) + c1 * a)

                self.segments.append((time, time + move, group, moving))
                time += move
        return time

    def at(self, s):
        for start, end, group, pose in self.segments:
            if start <= s < end:
                return group, pose(s)
        return None, None


def sheet_pictures(sheets):
    return {s.index: [s.render(level) for level in LEVELS] for s in sheets}


def render(cam, rays, scene, pictures, s):
    """One grey frame: the room's grey, and the board sheets where the camera's rays hit them."""
    image = np.full((SIZE[1], SIZE[0]), 110, np.uint8)
    group, pose = scene.at(s)
    if group is None:
        return image
    R, t = pose
    members = [0] if group == "near" else scene.large
    # Only the pixels around the board: its pages' corners, projected, plus a margin.
    page = []
    for k in members:
        ox, oy = scene.sheets[k].offset_mm()
        Ro, to = scene.offsets[k]
        for x, y in [(0, 0), (PAGE_MM[0], 0), (0, PAGE_MM[1]), PAGE_MM]:
            page.append(R @ (Ro @ (np.array([x - ox, y - oy, 0.0]) / 1000.0) + to) + t)
    page = np.array(page)
    in_cam = page @ cam["R"].T + cam["t"]
    if (in_cam[:, 2] < 0.05).any():
        x0, y0, x1, y1 = 0, 0, SIZE[0], SIZE[1]
    else:
        uv = cv2.projectPoints(page, cv2.Rodrigues(cam["R"])[0], cam["t"], cam["K"], cam["dist"])[0].reshape(-1, 2)
        x0, y0 = np.clip(np.floor(uv.min(axis=0)) - 20, 0, SIZE).astype(int)
        x1, y1 = np.clip(np.ceil(uv.max(axis=0)) + 20, 0, SIZE).astype(int)
    if x1 <= x0 or y1 <= y0:
        return image
    h, w = y1 - y0, x1 - x0
    dirs = rays[y0:y1, x0:x1].reshape(-1, 3).astype(np.float64) @ cam["R"]  # world directions
    centre_w = -cam["R"].T @ cam["t"]
    cg = R.T @ (centre_w - t)
    dg = dirs @ R
    with np.errstate(divide="ignore", invalid="ignore"):
        lam = -cg[2] / dg[:, 2]
    hit = (lam > 0) & (dg[:, 2] > 0)  # the printed side faces the camera
    if not hit.any():
        return image
    pg = cg + lam[:, None] * dg
    depth = float(np.median(lam[hit]))
    needed = 2.0 * cam["K"][0, 0] / (1000.0 * depth)  # px per mm of sheet picture for little aliasing
    level = max([i for i, v in enumerate(LEVELS) if v >= needed] or [0])
    patch = image[y0:y1, x0:x1]
    for k in members:
        Ro, to = scene.offsets[k]
        ps = (pg - to) @ Ro  # in the sheet's frame, metres
        picture, (ox, oy) = pictures[k][level]
        ppm = LEVELS[level]
        # remap reads pixel i's value at coordinate i; the picture's pixel i covers [i, i + 1): its centre.
        map_x = (ps[:, 0] * 1000.0 * ppm + ox - 0.5).reshape(h, w).astype(np.float32)
        map_y = (ps[:, 1] * 1000.0 * ppm + oy - 0.5).reshape(h, w).astype(np.float32)
        inside = (hit.reshape(h, w) & (map_x >= 0) & (map_y >= 0)
                  & (map_x < picture.shape[1] - 1) & (map_y < picture.shape[0] - 1))
        sampled = cv2.remap(picture, map_x, map_y, cv2.INTER_LINEAR)
        patch[inside] = sampled[inside]
    return image


def film(job):
    index, cam, board_path, offsets, duration, path = job
    cv2.setNumThreads(1)
    sheets = load_board(board_path)
    scene = Scene(cameras(), sheets, offsets)
    pictures = sheet_pictures(sheets)
    u, v = np.meshgrid(np.arange(SIZE[0], dtype=np.float64), np.arange(SIZE[1], dtype=np.float64))
    pixels = np.stack([u.ravel(), v.ravel()], axis=1).reshape(-1, 1, 2)
    norm = cv2.undistortPoints(pixels, cam["K"], cam["dist"], None, None, None, UNDISTORT_CRITERIA).reshape(-1, 2)
    rays = np.c_[norm, np.ones(len(norm))].astype(np.float32).reshape(SIZE[1], SIZE[0], 3)
    del norm, pixels, u, v
    writer = cv2.VideoWriter(path, cv2.VideoWriter_fourcc(*"FFV1"), FPS, SIZE, isColor=False)
    frames = int(duration * FPS)
    for k in range(frames):
        s = k / FPS - TRUE_DELAY_S[index]  # what this camera's frame k shows, in reference time
        writer.write(render(cam, rays, scene, pictures, s))
    writer.release()
    return frames


def body_take(take_dir, cams, frames=240):
    """A walking stick figure filmed by the true cameras: <cam>_kp2d.npz + session.json, as detect2d.py writes."""
    rng = np.random.default_rng(5)
    os.makedirs(take_dir, exist_ok=True)
    # Rest positions (m) of the 17 body + 6 feet COCO-WholeBody points, person facing +Z, feet on the floor.
    rest = np.array([[0, 1.70, 0.08], [0.03, 1.74, 0.06], [-0.03, 1.74, 0.06], [0.07, 1.72, 0], [-0.07, 1.72, 0],
                     [0.19, 1.50, 0], [-0.19, 1.50, 0], [0.22, 1.20, 0], [-0.22, 1.20, 0], [0.24, 0.92, 0.05],
                     [-0.24, 0.92, 0.05], [0.10, 0.98, 0], [-0.10, 0.98, 0], [0.11, 0.53, 0.02],
                     [-0.11, 0.53, 0.02], [0.11, 0.08, 0], [-0.11, 0.08, 0], [0.13, 0.0, 0.17], [0.07, 0.0, 0.16],
                     [0.11, 0.0, -0.05], [-0.13, 0.0, 0.17], [-0.07, 0.0, 0.16], [-0.11, 0.0, -0.05]])
    kp = {i: np.zeros((frames, 133, 2), np.float32) for i in range(len(cams))}
    score = {i: np.zeros((frames, 133), np.float32) for i in range(len(cams))}
    for f in range(frames):
        a = 2 * np.pi * f / frames
        yaw = Rotation.from_euler("y", 2 * a)
        centre = np.array([0.6 * np.cos(a), 0.0, 0.6 * np.sin(a)])
        arms = rest.copy()
        arms[[7, 8, 9, 10], 1] += 0.4 * np.sin(3 * a) * np.array([1, -1, 1.8, -1.8])
        points = yaw.apply(arms) + centre
        for i, cam in enumerate(cams):
            uv = cv2.projectPoints(points, cv2.Rodrigues(cam["R"])[0], cam["t"], cam["K"], cam["dist"])[0]
            uv = uv.reshape(-1, 2) + rng.normal(0, 2.0, (len(points), 2))
            inside = (uv[:, 0] > 0) & (uv[:, 0] < SIZE[0]) & (uv[:, 1] > 0) & (uv[:, 1] < SIZE[1])
            kp[i][f, :23] = uv
            score[i][f, :23] = np.where(inside, 5.5, 0.0)
    for i in range(len(cams)):
        np.savez_compressed(os.path.join(take_dir, f"cam{i + 1}_kp2d.npz"), kp=kp[i], score=score[i],
                            bbox=np.zeros((frames, 5), np.float32))
    session = {"take": "body", "fps": FPS, "cameras": [
        {"name": f"cam{i + 1}", "video": "", "width": SIZE[0], "height": SIZE[1], "fps": FPS, "frames": frames,
         "delay_s": 0.0, "sync_sharpness": 9.0} for i in range(len(cams))]}
    with open(os.path.join(take_dir, "session.json"), "w") as f:
        json.dump(session, f, indent=1)


def evaluate(out, cams, offsets, floor_mm):
    """Compares a calibration.json with the true cameras; returns the failed checks."""

    with open(out) as f:
        result = json.load(f)
    failures = []

    def check(label, value, limit):
        ok = value <= limit
        print(f"{'ok  ' if ok else 'FAIL'} {label}: {value:.4g} (limit {limit:g})")
        if not ok:
            failures.append(label)

    # True world: Y up, origin at the floor board's centre. Found world: the same up to a turn about Y.
    found_centres, true_centres = [], []
    for cam, found in zip(cams, result["cameras"]):
        K = np.array(found["K"])
        # A principal point a few px off is a camera turned by a tenth of a degree: its pose takes it up.
        check(f"{found['name']} focal length error (px)", abs(K[0, 0] - cam["K"][0, 0]), 5.0)
        check(f"{found['name']} principal point error (px)", np.linalg.norm(K[:2, 2] - cam["K"][:2, 2]), 15.0)
        check(f"{found['name']} k1 error", abs(found["dist"][0] - cam["dist"][0]), 0.005)
        R = cv2.Rodrigues(np.array(found["rvec"]))[0]
        found_centres.append(-R.T @ np.array(found["tvec"]))
        true_centres.append(cam["centre"])
    found_centres, true_centres = np.array(found_centres), np.array(true_centres)
    for name, f_c, t_c in zip([c["name"] for c in result["cameras"]], found_centres, true_centres):
        check(f"{name} height error (mm)", 1000 * abs(f_c[1] - t_c[1]), floor_mm)
    # The found world is the true one up to a turn about Y and a shift along the floor (the origin is the
    # board's centre or the feet's): fit both, then the rest is error.
    shift_f, shift_t = found_centres.mean(axis=0), true_centres.mean(axis=0)
    turn, _ = Rotation.align_vectors(true_centres - shift_t, found_centres - shift_f)

    def to_true(points):
        return turn.apply(points - shift_f) + shift_t

    check("world up error (deg)", np.degrees(np.arccos(np.clip(turn.apply([0, 1.0, 0])[1], -1, 1))), 0.2)
    placed = to_true(found_centres)
    check("camera position error, worst (mm)", 1000 * np.max(np.linalg.norm(placed - true_centres, axis=1)), 10.0)
    # What the mocap needs: a point anywhere a person moves, seen by every camera, comes back where it was.
    _, found_cams = load_calibration(out)
    rng = np.random.default_rng(1)
    radius, angle = 0.75 * np.sqrt(rng.uniform(0, 1, 500)), rng.uniform(0, 2 * np.pi, 500)
    truth = np.stack([radius * np.cos(angle), rng.uniform(0.0, 2.0, 500), radius * np.sin(angle)], axis=1)
    rows = []
    for cam, found in zip(cams, found_cams):
        uv = cv2.projectPoints(truth, cv2.Rodrigues(cam["R"])[0], cam["t"], cam["K"], cam["dist"])[0].reshape(-1, 2)
        norm = found.undistort(uv)
        P = found.projection()
        rows.append(norm[:, :1] * P[2] - P[0])
        rows.append(norm[:, 1:] * P[2] - P[1])
    A = np.stack(rows, axis=1)  # (N, 2C, 4)
    h = np.linalg.svd(A)[2][:, -1]
    error_mm = 1000 * np.linalg.norm(to_true(h[:, :3] / h[:, 3:]) - truth, axis=1)
    check("triangulated point error, median (mm)", float(np.median(error_mm)), 3.0)
    check("triangulated point error, 95 % (mm)", float(np.percentile(error_mm, 95)), 6.0)
    for i, entry in enumerate(result["report"]):
        check(f"{entry['camera']} bundle median (px)", entry["median_px"], 0.5)
    for s, shift in result["sheet_offsets_mm"].items():
        true = 1000 * offsets[int(s)][1]
        check(f"sheet {s} placement error (mm)", np.linalg.norm(np.array(shift) - true), 1.5)
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--work", required=True)
    parser.add_argument("--keep", action="store_true", help="reuse the rendered videos if present")
    args = parser.parse_args()
    work = os.path.abspath(os.path.expanduser(args.work))
    here = os.path.dirname(os.path.abspath(__file__))
    py = sys.executable
    board_dir = os.path.join(work, "board")
    take = os.path.join(work, "calib")
    if not args.keep and os.path.exists(work):
        shutil.rmtree(work)
    os.makedirs(take, exist_ok=True)
    subprocess.run([py, os.path.join(here, "charuco_board.py"), "--out", board_dir], check=True)
    board_path = os.path.join(board_dir, "board.json")
    sheets = load_board(board_path)
    offsets = {0: (np.eye(3), np.zeros(3))}
    offsets.update(large_offsets(sheets))
    cams = cameras()
    scene = Scene(cams, sheets, offsets)
    videos = [os.path.join(take, f"cam{i + 1}.mkv") for i in range(len(cams))]
    if not all(os.path.exists(v) for v in videos):
        print(f"rendering {len(cams)} x {scene.duration:.0f} s")
        jobs = [(i, cam, board_path, offsets, scene.duration, videos[i]) for i, cam in enumerate(cams)]
        with multiprocessing.get_context("spawn").Pool(len(jobs)) as pool:
            frames = pool.map(film, jobs)
    else:
        frames = [int(scene.duration * FPS)] * len(cams)
    session = {"take": "calib", "fps": FPS, "cameras": [
        {"name": f"cam{i + 1}", "video": videos[i], "width": SIZE[0], "height": SIZE[1], "fps": FPS,
         "frames": frames[i], "delay_s": TRUE_DELAY_S[i] + SYNC_ERROR_FRAMES[i] / FPS, "sync_sharpness": 9.0}
        for i in range(len(cams))]}
    with open(os.path.join(take, "session.json"), "w") as f:
        json.dump(session, f, indent=1)
    failures = []
    out = os.path.join(work, "calibration.json")
    subprocess.run([py, os.path.join(here, "calibrate_charuco.py"), take, "--board", board_path, "--square-mm", "45",
                    "--out", out, "--board-thickness-mm", "0"], check=True)
    failures += evaluate(out, cams, offsets, floor_mm=5.0)
    print("\n--- with a person (--body), the floor from the feet")
    body_dir = os.path.join(work, "body")
    body_take(body_dir, cams)
    out = os.path.join(work, "calibration_body.json")
    subprocess.run([py, os.path.join(here, "calibrate_charuco.py"), take, "--board", board_path, "--square-mm", "45",
                    "--out", out, "--body", body_dir, "--body-step", "2", "--floor-time", "1.0",
                    "--height", "1.82"], check=True)
    failures += evaluate(out, cams, offsets, floor_mm=10.0)
    print("all checks pass" if not failures else f"{len(failures)} checks FAILED")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
