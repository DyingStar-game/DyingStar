#!/usr/bin/env python3
"""The animated character laid over every camera's video: where it leaves the person, the animation is wrong.

Godot films the converted take from each calibrated camera (flowhmr_preview.tscn --view-camera, same pose, focal
length and principal point, magenta background); this script undistorts each real video with the calibration
(Godot's camera has no lens distortion), keys the magenta out of the render and lays the character over the
person, half transparent, the views side by side and upright.

usage: model_overlay.py <take_dir> --calibration calibration.json [--godot <binary>] [--project <dir>]
           [--alpha 0.55] [--out <take_dir>/<take>_model_overlay.mp4] [--preview-args="--grip=45"]

Renders <take_dir>/model_<cam>.avi with Godot first when missing (--godot: the editor binary of the project; a
window opens while it records). Run with the mocap venv from this folder.
"""
import argparse
import json
import os
import subprocess

import cv2
import numpy as np

from mocap_common import load_calibration, load_session, turn

TILE_H = 720


def render(godot, project, take_dir, take, calibration, camera, out, extra, fps):
    """One render frame per frame of the take: Godot's Movie Maker writes 60 a second unless told the take's rate."""
    keypoints = os.path.join(take_dir, f"{take}_kp3d.npz")
    subprocess.run([godot, "--path", project, "--write-movie", out, "--fixed-fps", str(int(round(fps))),
                    "res://test/animation/flowhmr_preview.tscn",
                    "--", f"--keypoints={keypoints}", f"--view-calibration={calibration}",
                    f"--view-camera={camera}", "--quit-at-end"] + extra, check=True, capture_output=True,
                   timeout=1800)


def magenta_mask(image):
    """Background of the render: pure magenta, give or take the MJPEG blur."""
    b, g, r = (image[..., i].astype(np.int16) for i in range(3))
    return (b > 180) & (r > 180) & (g < 90)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("take")
    parser.add_argument("--calibration", required=True)
    parser.add_argument("--godot", help="Godot binary, to render the missing model_<cam>.avi")
    parser.add_argument("--project", default=os.path.normpath(os.path.join(os.path.dirname(__file__), "../../..")),
                        help="Godot project folder")
    parser.add_argument("--alpha", type=float, default=0.55, help="opacity of the character over the video")
    parser.add_argument("--out", help="video to write (default <take_dir>/<take>_model_overlay.mp4)")
    parser.add_argument("--preview-args", default="", help="more flowhmr_preview arguments, e.g. \"--grip=45\"")
    args = parser.parse_args()

    take_dir = os.path.abspath(os.path.expanduser(args.take))
    calibration_path = os.path.abspath(os.path.expanduser(args.calibration))
    session = load_session(take_dir)
    _, cameras = load_calibration(calibration_path)
    by_name = {c.name: c for c in cameras}
    delays_path = os.path.join(take_dir, "sync_refined.json")
    delays = json.load(open(delays_path)) if os.path.exists(delays_path) else {}
    fps = session["fps"]

    renders, videos, maps = [], [], []
    for camera in session["cameras"]:
        name = camera["name"]
        path = os.path.join(take_dir, f"model_{name}.avi")
        if not os.path.exists(path):
            if not args.godot:
                raise SystemExit(f"{path} is missing: pass --godot to render it")
            print(f"rendering {name} with Godot...", flush=True)
            render(args.godot, args.project, take_dir, session["take"], calibration_path, name, path,
                   args.preview_args.split(), fps)
        renders.append(cv2.VideoCapture(path))
        videos.append(cv2.VideoCapture(camera["video"]))
        cam = by_name[name]
        size = (camera["width"], camera["height"])
        maps.append(cv2.initUndistortRectifyMap(cam.K, cam.dist, None, cam.K, size, cv2.CV_32FC1))

    out_path = args.out or os.path.join(take_dir, f"{session['take']}_model_overlay.mp4")
    writer = None
    frame = 0
    position = [0] * len(videos)
    while True:
        tiles = []
        for c, camera in enumerate(session["cameras"]):
            ok, model = renders[c].read()
            if not ok:
                break
            wanted = int(round(frame + delays.get(camera["name"], camera["delay_s"]) * fps))
            image = None
            while position[c] <= wanted:
                ok, image = videos[c].read()
                position[c] += 1
                if not ok:
                    image = None
                    break
            if image is None:
                image = np.zeros_like(model)
            real = cv2.remap(image, maps[c][0], maps[c][1], cv2.INTER_LINEAR)
            if model.shape[:2] != real.shape[:2]:
                model = cv2.resize(model, (real.shape[1], real.shape[0]))
            body = ~magenta_mask(model)
            mixed = real.copy()
            mixed[body] = (args.alpha * model[body] + (1 - args.alpha) * real[body]).astype(np.uint8)
            mixed = turn(mixed, camera.get("upright_deg", 0))
            h, w = mixed.shape[:2]
            cv2.putText(mixed, f"{camera['name']}  {frame / fps:5.2f} s", (h // 50, h - h // 30),
                        cv2.FONT_HERSHEY_SIMPLEX, h / 700, (255, 255, 255), max(2, h // 350), cv2.LINE_AA)
            tiles.append(cv2.resize(mixed, (round(w * TILE_H / h), TILE_H), interpolation=cv2.INTER_AREA))
        if len(tiles) < len(session["cameras"]):
            break
        sheet = np.hstack(tiles)
        if writer is None:
            writer = subprocess.Popen(
                ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgr24", "-s",
                 f"{sheet.shape[1]}x{sheet.shape[0]}", "-r", str(fps), "-i", "-", "-c:v", "libx264", "-crf", "20",
                 "-pix_fmt", "yuv420p", "-movflags", "+faststart", out_path], stdin=subprocess.PIPE)
        writer.stdin.write(sheet.tobytes())
        frame += 1
    if writer is not None:
        writer.stdin.close()
        writer.wait()
    print(f"wrote {out_path} ({frame} frames)")


if __name__ == "__main__":
    main()
