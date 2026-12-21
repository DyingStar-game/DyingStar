#!/usr/bin/env python3
"""2D whole-body keypoints of the filmed person, for every camera of a take.

rtmlib (Apache 2.0) runs a YOLOX person detector and RTMW (133 COCO-WholeBody keypoints: 17 body, 6 feet,
68 face, 2 x 21 hands) on the GPU through onnxruntime. One person is followed from frame to frame (the box that
overlaps the previous one most, else the largest). The pose model reads the full 4K frame inside that box, so
the resolution is not thrown away. Points the model places outside the picture (a head cut by a low camera)
get a zero score: they are guesses.

A camera turned to portrait whose files carry no rotation stores the person lying on their side, and the
detector and RTMW read a lying person badly. Each camera is first stood upright: the quarter turn (0, 90, 180 or
270 deg clockwise) under which the person scores best with the head above the ankles (RTMW reads a person upside
down almost as well) on a few frames spread over the take, unless --upright gives it. The pictures are turned
for the models only; the points come back in the file's own pixels, those the calibration measured.

RTMW reads the whole person squeezed into 288 x 384 pixels: a hand is some 20 of them, a hand holding a box looks
like a relaxed one. So each hand is read a second time by a hand model (RTMPose-m hand5, Apache 2.0) on a crop of
the full-resolution frame around it, the hand at its filmed size; its points and scores are kept beside RTMW's
(mocap_common.load_kp2d takes them where the hand model is confident).

usage: detect2d.py <out>/<take>/session.json [--cameras cam1,cam3] [--every 1] [--upright cam1=90,cam2=270]

Writes <take>/<cam>_kp2d.npz: kp (T, 133, 2) pixels, score (T, 133), bbox (T, 5) x0 y0 x1 y1 score
(NaN where nobody was found), hand_kp (T, 42, 2) and hand_score (T, 42, 0..1) from the hand model (left then
right, COCO-WholeBody hand order). Run with the mocap venv (see README.md).
"""
import argparse
import json
import os
import time

import cv2
import numpy as np
import onnxruntime

onnxruntime.preload_dlls()  # cuDNN / cuBLAS from the nvidia-* wheels, before rtmlib opens a session

from mocap_common import TURNS, turn  # noqa: E402
from rtmlib import RTMPose, YOLOX  # noqa: E402

DET_URL = ("https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/"
           "yolox_m_8xb8-300e_humanart-c2c7a14a.zip")
POSE_URL = ("https://download.openmmlab.com/mmpose/v1/projects/rtmw/onnx_sdk/"
            "rtmw-dw-x-l_simcc-cocktail14_270e-384x288_20231122.zip")
HAND_URL = ("https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/"
            "rtmpose-m_simcc-hand5_pt-aic-coco_210e-256x256-74fb594_20230320.zip")
HAND_BASE = (91, 112)
HAND_CROP = 1.6  # the hand crop: RTMW's hand points' box this many times wider (plus HAND_CROP_PX)
HAND_CROP_PX = 24
EDGE_PX = 4  # a keypoint closer than this to the frame border is a guess at what lies beyond it
UPRIGHT_PROBES = 8  # frames tried per quarter turn
UPRIGHT_KEEP = 0.67  # the stored picture is kept when its score reaches this share of the best turn's
BODY = slice(0, 17)
NOSE, ANKLES = 0, [15, 16]


def unturn_points(points, degrees, width, height):
    """Pixels of the picture turned clockwise by degrees -> pixels of the stored picture (width x height)."""
    x, y = points[..., 0], points[..., 1]
    if degrees == 90:
        x, y = y, height - 1 - x
    elif degrees == 180:
        x, y = width - 1 - x, height - 1 - y
    elif degrees == 270:
        x, y = width - 1 - y, x
    return np.stack([x, y], axis=-1)


def unturn_box(box, degrees, width, height):
    corners = unturn_points(np.array([[box[0], box[1]], [box[2], box[3]]], np.float64), degrees, width, height)
    return np.concatenate([corners.min(axis=0), corners.max(axis=0)])


def upright_turn(camera, detector, pose):
    """The quarter turn under which the person's body keypoints score best, on a few frames of the take."""
    capture = cv2.VideoCapture(camera["video"])
    totals = {degrees: 0.0 for degrees in TURNS}
    for k in range(UPRIGHT_PROBES):
        capture.set(cv2.CAP_PROP_POS_FRAMES, int((k + 0.5) * camera["frames"] / UPRIGHT_PROBES))
        ok, image = capture.read()
        if not ok:
            continue
        for degrees in TURNS:
            turned = turn(image, degrees)
            boxes = list(detector(turned))
            box = pick(boxes, None)
            if box is None:
                continue
            points, scores = pose(turned, bboxes=[box])
            # RTMW scores a person upside down almost as well as upright; the head above the ankles decides.
            head_up = np.mean(points[0][ANKLES, 1]) - points[0][NOSE, 1] > 0.25 * (box[3] - box[1])
            totals[degrees] += float(np.mean(scores[0][BODY])) if head_up else 0.0
    capture.release()
    best = max(totals, key=totals.get)
    if totals[0] >= UPRIGHT_KEEP * totals[best]:
        best = 0  # the picture as stored unless a turn is clearly better: a turned frame can find another "person"
    shown = ", ".join(f"{d}: {totals[d] / UPRIGHT_PROBES:.2f}" for d in TURNS)
    print(f"  {camera['name']}: upright = turned {best} deg clockwise (mean body score with the head up, per "
          f"turn {shown})")
    return best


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


def hand_box(points):
    """Square crop around RTMW's points of one hand (in the picture they were found in)."""
    lo, hi = points.min(axis=0), points.max(axis=0)
    centre = (lo + hi) / 2.0
    size = float(max(hi - lo)) * HAND_CROP + HAND_CROP_PX
    return np.array([centre[0] - size / 2, centre[1] - size / 2, centre[0] + size / 2, centre[1] + size / 2])


def run_camera(camera, detector, pose, hand_pose, out_path, every, upright):
    capture = cv2.VideoCapture(camera["video"])
    frames = camera["frames"]
    kp = np.full((frames, 133, 2), np.nan, np.float32)
    score = np.zeros((frames, 133), np.float32)
    bbox = np.full((frames, 5), np.nan, np.float32)
    hand_kp = np.full((frames, 42, 2), np.nan, np.float32)
    hand_score = np.zeros((frames, 42), np.float32)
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
        turned = turn(image, upright)
        boxes = detector(turned)
        box = pick(list(boxes), previous)
        if box is None:
            continue
        previous = box
        points, scores = pose(turned, bboxes=[box])
        for side, base in enumerate(HAND_BASE):
            seen = points[0][base:base + 21]
            if np.isfinite(seen).all():
                found, confidence = hand_pose(turned, bboxes=[hand_box(seen)])
                hand_kp[frame, side * 21:(side + 1) * 21] = unturn_points(found[0].astype(np.float64), upright,
                                                                           width, height)
                hand_score[frame, side * 21:(side + 1) * 21] = confidence[0]
        points = unturn_points(points[0].astype(np.float64), upright, width, height)
        scores = scores[0]
        outside = ((points[:, 0] < EDGE_PX) | (points[:, 1] < EDGE_PX)
                   | (points[:, 0] > width - 1 - EDGE_PX) | (points[:, 1] > height - 1 - EDGE_PX))
        scores = np.where(outside, 0.0, scores)
        kp[frame] = points
        score[frame] = scores
        bbox[frame, :4] = unturn_box(box, upright, width, height)
        bbox[frame, 4] = 1.0
        if frame % 100 == 0:
            rate = (frame + 1) / max(1e-6, time.time() - start)
            print(f"  {camera['name']}: frame {frame}/{frames} ({rate:.1f} fps)", flush=True)
    capture.release()
    np.savez_compressed(out_path, kp=kp, score=score, bbox=bbox, hand_kp=hand_kp, hand_score=hand_score)
    seen = np.isfinite(bbox[:, 0]).sum()
    print(f"  {camera['name']}: person found on {seen}/{frames} frames, {time.time() - start:.0f} s -> {out_path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("session", help="session.json written by sync.py")
    parser.add_argument("--cameras", default="", help="comma-separated camera names (default: all)")
    parser.add_argument("--every", type=int, default=1, help="keep one frame in N (calibration takes)")
    parser.add_argument("--device", default="cuda", help="cuda or cpu")
    parser.add_argument("--upright", default="",
                        help="cam=degrees,... quarter turn clockwise that stands a camera's picture upright "
                             "(default: found on a few frames, kept in session.json)")
    args = parser.parse_args()

    with open(args.session) as f:
        session = json.load(f)
    wanted = [c for c in args.cameras.split(",") if c]
    detector = YOLOX(DET_URL, model_input_size=(640, 640), backend="onnxruntime", device=args.device)
    pose = RTMPose(POSE_URL, model_input_size=(288, 384), backend="onnxruntime", device=args.device)
    hand_pose = RTMPose(HAND_URL, model_input_size=(256, 256), backend="onnxruntime", device=args.device)
    given = {name: int(degrees) % 360 for name, degrees in
             (item.split("=") for item in args.upright.split(",") if item)}
    take_dir = os.path.dirname(os.path.abspath(args.session))
    for camera in session["cameras"]:
        if wanted and camera["name"] not in wanted:
            continue
        upright = given.get(camera["name"])
        if upright is None:
            upright = upright_turn(camera, detector, pose)
        elif upright not in TURNS:
            raise SystemExit(f"--upright {camera['name']}={upright}: a quarter turn (0, 90, 180, 270)")
        camera["upright_deg"] = upright
        run_camera(camera, detector, pose, hand_pose, os.path.join(take_dir, f"{camera['name']}_kp2d.npz"), args.every,
                   upright)
    with open(args.session, "w") as f:
        json.dump(session, f, indent=1)


if __name__ == "__main__":
    main()
