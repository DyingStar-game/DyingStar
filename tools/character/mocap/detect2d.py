#!/usr/bin/env python3
"""2D whole-body keypoints of the filmed person, for every camera of a take.

rtmlib (Apache 2.0) runs a YOLOX person detector and RTMW (133 COCO-WholeBody keypoints: 17 body, 6 feet,
68 face, 2 x 21 hands) on the GPU through onnxruntime. One person is followed from frame to frame (the box that
overlaps the previous one most, else the largest). The pose model reads the full 4K frame inside that box, so
the resolution is not thrown away. Points the model places outside the picture (a head cut by a low camera)
get a zero score: they are guesses.

usage: detect2d.py <out>/<take>/session.json [--cameras cam1,cam3] [--every 1]

Writes <take>/<cam>_kp2d.npz: kp (T, 133, 2) pixels, score (T, 133), bbox (T, 5) x0 y0 x1 y1 score
(NaN where nobody was found). Run with the mocap venv (see README.md).
"""
import argparse
import json
import os
import time

import cv2
import numpy as np
import onnxruntime

onnxruntime.preload_dlls()  # cuDNN / cuBLAS from the nvidia-* wheels, before rtmlib opens a session

from rtmlib import RTMPose, YOLOX  # noqa: E402

DET_URL = ("https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/"
           "yolox_m_8xb8-300e_humanart-c2c7a14a.zip")
POSE_URL = ("https://download.openmmlab.com/mmpose/v1/projects/rtmw/onnx_sdk/"
            "rtmw-dw-x-l_simcc-cocktail14_270e-384x288_20231122.zip")
EDGE_PX = 4  # a keypoint closer than this to the frame border is a guess at what lies beyond it


def iou(a, b):
    x0, y0 = max(a[0], b[0]), max(a[1], b[1])
    x1, y1 = min(a[2], b[2]), min(a[3], b[3])
    inter = max(0.0, x1 - x0) * max(0.0, y1 - y0)
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / union if union > 0 else 0.0


def pick(boxes, previous):
    if len(boxes) == 0:
        return None
    if previous is not None:
        overlaps = [iou(b, previous) for b in boxes]
        best = int(np.argmax(overlaps))
        if overlaps[best] > 0.3:
            return boxes[best]
    areas = [(b[2] - b[0]) * (b[3] - b[1]) for b in boxes]
    return boxes[int(np.argmax(areas))]


def run_camera(camera, detector, pose, out_path, every):
    capture = cv2.VideoCapture(camera["video"])
    frames = camera["frames"]
    kp = np.full((frames, 133, 2), np.nan, np.float32)
    score = np.zeros((frames, 133), np.float32)
    bbox = np.full((frames, 5), np.nan, np.float32)
    previous = None
    start = time.time()
    for frame in range(frames):
        ok, image = capture.read()
        if not ok:
            print(f"  {camera['name']}: video ends at frame {frame} of {frames}")
            break
        if frame % every:
            continue
        height, width = image.shape[:2]
        boxes = detector(image)
        box = pick(list(boxes), previous)
        if box is None:
            continue
        previous = box
        points, scores = pose(image, bboxes=[box])
        points, scores = points[0], scores[0]
        outside = ((points[:, 0] < EDGE_PX) | (points[:, 1] < EDGE_PX)
                   | (points[:, 0] > width - 1 - EDGE_PX) | (points[:, 1] > height - 1 - EDGE_PX))
        scores = np.where(outside, 0.0, scores)
        kp[frame] = points
        score[frame] = scores
        bbox[frame, :4] = box[:4]
        bbox[frame, 4] = 1.0
        if frame % 100 == 0:
            rate = (frame + 1) / max(1e-6, time.time() - start)
            print(f"  {camera['name']}: frame {frame}/{frames} ({rate:.1f} fps)", flush=True)
    capture.release()
    np.savez_compressed(out_path, kp=kp, score=score, bbox=bbox)
    seen = np.isfinite(bbox[:, 0]).sum()
    print(f"  {camera['name']}: person found on {seen}/{frames} frames, {time.time() - start:.0f} s -> {out_path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("session", help="session.json written by sync.py")
    parser.add_argument("--cameras", default="", help="comma-separated camera names (default: all)")
    parser.add_argument("--every", type=int, default=1, help="keep one frame in N (calibration takes)")
    parser.add_argument("--device", default="cuda", help="cuda or cpu")
    args = parser.parse_args()

    with open(args.session) as f:
        session = json.load(f)
    wanted = [c for c in args.cameras.split(",") if c]
    detector = YOLOX(DET_URL, model_input_size=(640, 640), backend="onnxruntime", device=args.device)
    pose = RTMPose(POSE_URL, model_input_size=(288, 384), backend="onnxruntime", device=args.device)
    take_dir = os.path.dirname(os.path.abspath(args.session))
    for camera in session["cameras"]:
        if wanted and camera["name"] not in wanted:
            continue
        run_camera(camera, detector, pose, os.path.join(take_dir, f"{camera['name']}_kp2d.npz"), args.every)


if __name__ == "__main__":
    main()
