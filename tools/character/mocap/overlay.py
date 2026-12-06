#!/usr/bin/env python3
"""Contact sheets that show whether a triangulation sticks to the pictures.

For a few instants of a take, every view gets its 2D detections (green, what the pose model saw) and the
triangulated skeleton projected back through the calibration (orange, what the 3D says). Where orange leaves
green, the calibration, the sync or that view's detection is wrong.

usage: overlay.py <take_dir> --calibration calibration.json [--count 6]

Writes <take_dir>/overlay_<frame>.jpg: the views 720 px high, stood upright as detect2d.py found them (portrait
views side by side, landscape ones 2 x 2). Run with the mocap venv.
"""
import argparse
import json
import os

import cv2
import numpy as np

from mocap_common import load_calibration, load_kp2d, load_session, turn

TILE_H = 720

EDGES = [(5, 7), (7, 9), (6, 8), (8, 10), (5, 6), (11, 12), (5, 11), (6, 12), (11, 13), (13, 15), (12, 14),
         (14, 16), (15, 19), (19, 17), (17, 18), (16, 22), (22, 20), (20, 21), (0, 1), (0, 2), (1, 3), (2, 4)]
HAND_EDGES = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8), (0, 9), (9, 10), (10, 11),
              (11, 12), (0, 13), (13, 14), (14, 15), (15, 16), (0, 17), (17, 18), (18, 19), (19, 20)]


def edges():
    out = list(EDGES)
    for base in (91, 112):
        out += [(base + a, base + b) for a, b in HAND_EDGES]
    return out


def draw(image, points, ok, color, thickness):
    for a, b in edges():
        if ok[a] and ok[b]:
            cv2.line(image, tuple(np.int32(points[a])), tuple(np.int32(points[b])), color, thickness, cv2.LINE_AA)
    for k in np.nonzero(ok)[0]:
        cv2.circle(image, tuple(np.int32(points[k])), thickness + 2, color, -1, cv2.LINE_AA)


def frame_at(video, index):
    capture = cv2.VideoCapture(video)
    capture.set(cv2.CAP_PROP_POS_FRAMES, index)
    ok, image = capture.read()
    capture.release()
    return image if ok else None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("take")
    parser.add_argument("--calibration", required=True)
    parser.add_argument("--count", type=int, default=6, help="instants spread over the kept frames")
    parser.add_argument("--min-score", type=float, default=3.0, help="RTMW score of a drawn detection")
    args = parser.parse_args()

    take_dir = os.path.abspath(os.path.expanduser(args.take))
    session = load_session(take_dir)
    _, cameras = load_calibration(os.path.expanduser(args.calibration))
    by_name = {c.name: c for c in cameras}
    data = np.load(os.path.join(take_dir, f"{session['take']}_kp3d.npz"))
    X, valid, source = data["keypoints"], data["valid"], data["source_frames"]
    delays_path = os.path.join(take_dir, "sync_refined.json")
    delays = json.load(open(delays_path)) if os.path.exists(delays_path) else {}
    fps = session["fps"]
    rows = np.linspace(0, len(source) - 1, args.count).round().astype(int)
    for row in rows:
        tiles = []
        for camera in session["cameras"]:
            cam = by_name[camera["name"]]
            delay = delays.get(camera["name"], camera["delay_s"])
            index = int(round(source[row] + delay * fps))
            image = frame_at(camera["video"], index)
            if image is None:
                image = np.zeros((camera["height"], camera["width"], 3), np.uint8)
            kp, score = load_kp2d(take_dir, camera["name"])
            if 0 <= index < len(kp):
                draw(image, kp[index], score[index] >= args.min_score, (60, 220, 60), 4)
            ok = valid[row] & np.isfinite(X[row]).all(axis=1)
            projected = np.zeros((X.shape[1], 2))
            projected[ok] = cam.project(X[row][ok].astype(np.float64))
            draw(image, projected, ok, (0, 140, 255), 3)
            image = turn(image, camera.get("upright_deg", 0))
            h, w = image.shape[:2]
            cv2.putText(image, f"{camera['name']} frame {index}", (h // 50, h - h // 30), cv2.FONT_HERSHEY_SIMPLEX,
                        h / 700, (255, 255, 255), max(2, h // 350), cv2.LINE_AA)
            tiles.append(cv2.resize(image, (round(w * TILE_H / h), TILE_H), interpolation=cv2.INTER_AREA))
        width = max(t.shape[1] for t in tiles)
        tiles = [np.pad(t, ((0, 0), (0, width - t.shape[1]), (0, 0))) for t in tiles]
        if width * len(tiles) <= 2 * 1920:
            sheet = np.hstack(tiles)
        else:
            while len(tiles) < 4:
                tiles.append(np.zeros_like(tiles[0]))
            sheet = np.vstack([np.hstack(tiles[:2]), np.hstack(tiles[2:4])])
        out = os.path.join(take_dir, f"overlay_{source[row]:04d}.jpg")
        cv2.imwrite(out, sheet, [cv2.IMWRITE_JPEG_QUALITY, 88])
        print(f"wrote {out}")


if __name__ == "__main__":
    main()
