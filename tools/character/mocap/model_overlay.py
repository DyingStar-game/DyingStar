#!/usr/bin/env python3
"""The animated character laid over every camera's video: where it leaves the person, the animation is wrong.

Godot films the converted take from each calibrated camera (flowhmr_preview.tscn --views: same pose, focal length
and principal point, magenta background), one picture a frame of the take; this script undistorts the real videos
with the calibration (Godot's camera has no lens distortion), keys the magenta out and lays the character over the
person, half transparent. Two videos come out:
  <take>_model_overlay.mp4   the cameras side by side, whole pictures, upright
  <take>_hands_overlay.mp4   each hand close up in every camera, followed: a column per camera, left hand above

The character has the filmed person's arm lengths here (its own are a quarter shorter: its hands could not be
where the person's are, and nothing could be read off the comparison); --game-arms keeps its own, as in the game.

usage: model_overlay.py <take_dir> --calibration calibration.json --godot <binary> [--project <dir>]
           [--game-arms] [--alpha 0.55] [--start 2.0 --end 6.0] [--suffix _try] [--keep-renders]

Run with the mocap venv from this folder. A window opens while Godot films.
"""
import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

import cv2
import numpy as np

from mocap_common import LEFT_HAND, RIGHT_HAND, load_calibration, load_session, turn

TILE_H = 720  # a whole picture, upright, in the first video
HAND_TILE = 480  # a hand, in the second
HAND_REACH_M = 0.15  # what is shown around a palm, each way
FOLLOW_FRAMES = 4  # the close-ups follow the hand smoothed over this many frames each side
LABEL = (255, 255, 255)


def scaled(K, sx, sy, dx=0.0, dy=0.0):
    """Camera matrix of the picture cut at (dx, dy) then resized by (sx, sy), pixel centres kept."""
    out = K.copy()
    out[0, 0] *= sx
    out[1, 1] *= sy
    out[0, 2] = (K[0, 2] - dx + 0.5) * sx - 0.5
    out[1, 2] = (K[1, 2] - dy + 0.5) * sy - 0.5
    return out


class View:
    """One camera: its video, and what of it goes on the two sheets."""

    def __init__(self, entry, camera, delay, fps, points):
        self.name = entry["name"]
        self.camera = camera
        self.video = cv2.VideoCapture(entry["video"])
        self.position = 0
        self.shift = delay * fps
        self.upright = entry.get("upright_deg", 0)
        self.size = (entry["width"], entry["height"])
        stored_h = TILE_H if self.upright in (0, 180) else round(TILE_H * entry["height"] / entry["width"])
        self.scale = stored_h / entry["height"]
        self.tile = (int(round(entry["width"] * self.scale / 2)) * 2, int(stored_h / 2) * 2)
        sx, sy = self.tile[0] / self.size[0], self.tile[1] / self.size[1]
        small = scaled(camera.K, sx, sy)
        self.map = cv2.initUndistortRectifyMap(small, camera.dist, None, small, self.tile, cv2.CV_16SC2)
        self.crops = [self.follow(points[:, hand]) for hand in (LEFT_HAND, RIGHT_HAND)]
        self.last = None

    def follow(self, hand):
        """Per frame, the middle and half height (px of the undistorted picture) of the close-up of a hand."""
        palm = 0.4 * hand[:, 0] + 0.6 * hand[:, 9]
        seen = np.isfinite(palm).all(axis=1)
        if not seen.any():
            return None
        frames = np.arange(len(palm))
        palm = np.stack([np.interp(frames, frames[seen], palm[seen, d]) for d in range(3)], axis=1)
        inside = palm @ self.camera.R.T + self.camera.tvec
        K = self.camera.K
        depth = np.maximum(inside[:, 2], 0.3)
        out = np.stack([K[0, 0] * inside[:, 0] / depth + K[0, 2], K[1, 1] * inside[:, 1] / depth + K[1, 2],
                        HAND_REACH_M * K[1, 1] / depth], axis=1)
        width = 2 * FOLLOW_FRAMES + 1
        padded = np.pad(out, ((FOLLOW_FRAMES, FOLLOW_FRAMES), (0, 0)), mode="edge")
        return np.stack([np.convolve(padded[:, d], np.ones(width) / width, mode="valid") for d in range(3)], axis=1)

    def pictures(self, source_frame, frame):
        """The undistorted whole picture and the close-ups at this frame of the take (stored orientation)."""
        wanted = int(round(source_frame + self.shift))
        if wanted - self.position > 60:
            self.video.set(cv2.CAP_PROP_POS_FRAMES, wanted)
            self.position = wanted
        while self.position <= wanted:
            ok = self.video.grab()
            self.position += 1
            if not ok:
                break
            if self.position > wanted:
                self.last = self.video.retrieve()[1]
        image = self.last if self.last is not None else np.zeros((self.size[1], self.size[0], 3), np.uint8)
        small = cv2.resize(image, self.tile, interpolation=cv2.INTER_AREA)
        whole = cv2.remap(small, self.map[0], self.map[1], cv2.INTER_LINEAR)
        hands = []
        for crop in self.crops:
            if crop is None:
                hands.append(np.zeros((HAND_TILE, HAND_TILE, 3), np.uint8))
                continue
            x, y, half = crop[frame]
            s = HAND_TILE / (2.0 * half)
            K = self.camera.K
            part = scaled(K, s, s, x - half, y - half)
            maps = cv2.initUndistortRectifyMap(K, self.camera.dist, None, part, (HAND_TILE, HAND_TILE), cv2.CV_16SC2)
            hands.append(cv2.remap(image, maps[0], maps[1], cv2.INTER_LINEAR))
        return whole, hands


def lay_over(real, model, alpha):
    """The render's character over the real picture; its background is pure magenta, give or take the JPEG blur."""
    mixed = cv2.addWeighted(model, alpha, real, 1.0 - alpha, 0.0)
    return cv2.copyTo(real, cv2.inRange(model, (171, 0, 171), (255, 99, 255)), mixed)


def label(image, text):
    at = (12, image.shape[0] - 14)
    for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):  # an outline: a thicker text would also be a wider one
        cv2.putText(image, text, (at[0] + dx, at[1] + dy), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (0, 0, 0), 1, cv2.LINE_AA)
    cv2.putText(image, text, at, cv2.FONT_HERSHEY_SIMPLEX, 0.6, LABEL, 1, cv2.LINE_AA)


ON_CARD = ["-c:v", "h264_nvenc", "-preset", "p4", "-cq", "21"]
# Godot and the two encoders; a game running leaves less, and an encoder without room dies on its first picture.
ROOM_TO_ENCODE_MB = 2000


def card_encodes():
    """Whether the graphics card can encode, and has the room for it."""
    try:
        free = subprocess.run(["nvidia-smi", "--query-gpu=memory.free", "--format=csv,noheader,nounits"],
                              capture_output=True, text=True, check=True).stdout.split()
    except (OSError, subprocess.CalledProcessError):
        return False
    trial = subprocess.run(["ffmpeg", "-loglevel", "quiet", "-f", "lavfi", "-i", "color=size=320x240:duration=0.1",
                            *ON_CARD, "-f", "null", "-"])
    return trial.returncode == 0 and int(free[0]) >= ROOM_TO_ENCODE_MB


def encoder(path, size, fps, on_card):
    """ffmpeg waiting for raw pictures."""
    codec = ON_CARD if on_card else ["-c:v", "libx264", "-preset", "veryfast", "-crf", "19"]
    return subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgr24",
                             "-s", f"{size[0]}x{size[1]}", "-r", f"{fps:g}", "-i", "-", *codec, "-pix_fmt", "yuv420p",
                             "-movflags", "+faststart", path], stdin=subprocess.PIPE)


def film(args, keypoints, calibration, views, folder):
    """Start Godot filming the character: a sheet a frame, the whole views in a row, the close-ups below."""
    spec = {"calibration": calibration, "out": folder, "views": []}
    x = 0
    for view in views:
        spec["views"].append({"camera": view.name, "at": [x, 0], "size": list(view.tile)})
        view.at = (x, 0)
        x += view.tile[0]
    top = max(view.tile[1] for view in views)
    for c, view in enumerate(views):
        view.hands_at = []
        for side, crop in enumerate(view.crops):
            at = (c * HAND_TILE, top + side * HAND_TILE)
            view.hands_at.append(at)
            if crop is not None:
                spec["views"].append({"camera": view.name, "at": list(at), "size": [HAND_TILE, HAND_TILE],
                                      "crop": np.round(crop, 2).tolist()})
    spec["sheet"] = [max(x, len(views) * HAND_TILE), top + 2 * HAND_TILE]
    path = os.path.join(folder, "views.json")
    with open(path, "w") as f:
        json.dump(spec, f)
    command = [args.godot, "--path", args.project, "--resolution", "320x180",
               "res://test/animation/flowhmr_preview.tscn", "--", f"--keypoints={keypoints}", f"--views={path}"]
    if not args.game_arms:
        command.append("--person-arms")
    log = open(os.path.join(folder, "godot.log"), "w+")
    return subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT), log


def sheet_of(godot, log, folder, frame):
    """Godot's sheet for this frame, as soon as it is written."""
    path = os.path.join(folder, f"{frame:05d}.jpg")
    limit = time.time() + 120
    while not os.path.exists(path):
        if (godot.poll() is not None and not os.path.exists(path)) or time.time() > limit:
            log.seek(0)
            sys.exit(f"Godot did not film frame {frame}:\n" + log.read()[-3000:])
        time.sleep(0.02)
    return cv2.imread(path)


def cut(keypoints, start, end, fps, folder):
    """The take's keypoints between two instants (s), as a file of their own; returns its path and first frame."""
    data = dict(np.load(keypoints))
    count = len(data["keypoints"])
    first = 0 if start is None else int(np.clip(round(start * fps), 0, count - 2))
    last = count - 1 if end is None else int(np.clip(round(end * fps), first + 1, count - 1))
    if first == 0 and last == count - 1:
        return keypoints, data
    for key, value in data.items():
        if value.ndim and len(value) == count:
            data[key] = value[first:last + 1]
    path = os.path.join(folder, "part_kp3d.npz")
    np.savez(path, **data)
    return path, data


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("take")
    parser.add_argument("--calibration", required=True)
    parser.add_argument("--godot", required=True, help="Godot binary of the project's version")
    parser.add_argument("--project", default=os.path.normpath(os.path.join(os.path.dirname(__file__), "../../..")),
                        help="Godot project folder")
    parser.add_argument("--alpha", type=float, default=0.55, help="opacity of the character over the video")
    parser.add_argument("--game-arms", action="store_true", help="the character's own arm lengths, as in the game")
    parser.add_argument("--start", type=float, help="first second shown")
    parser.add_argument("--end", type=float, help="last second shown")
    parser.add_argument("--suffix", default="", help="added to the two videos' names")
    parser.add_argument("--keep-renders", action="store_true", help="leave Godot's pictures in <take_dir>/renders")
    args = parser.parse_args()

    began = time.time()
    take_dir = os.path.abspath(os.path.expanduser(args.take))
    calibration_path = os.path.abspath(os.path.expanduser(args.calibration))
    session = load_session(take_dir)
    _, cameras = load_calibration(calibration_path)
    by_name = {c.name: c for c in cameras}
    delays_path = os.path.join(take_dir, "sync_refined.json")
    delays = json.load(open(delays_path)) if os.path.exists(delays_path) else {}
    fps = session["fps"]
    folder = tempfile.mkdtemp(prefix="renders_", dir=take_dir)
    godot = None
    try:
        keypoints, data = cut(os.path.join(take_dir, f"{session['take']}_kp3d.npz"), args.start, args.end, fps, folder)
        points = np.where(data["valid"][..., None], data["keypoints"], np.nan).astype(np.float64)
        sources = data["source_frames"]
        views = [View(entry, by_name[entry["name"]], delays.get(entry["name"], entry["delay_s"]), fps, points)
                 for entry in session["cameras"]]
        godot, log = film(args, keypoints, calibration_path, views, folder)

        columns = math.ceil(math.sqrt(len(views)))
        rows = math.ceil(len(views) / columns)
        shapes = [turn(np.zeros((v.tile[1], v.tile[0]), np.uint8), v.upright).shape for v in views]
        cell = (max(s[1] for s in shapes), max(s[0] for s in shapes))
        whole_path, hands_path = (os.path.join(take_dir, f"{session['take']}_{kind}_overlay{args.suffix}.mp4")
                                  for kind in ("model", "hands"))
        on_card = card_encodes()
        whole_out = encoder(whole_path, (columns * cell[0], rows * cell[1]), fps, on_card)
        hands_out = encoder(hands_path, (len(views) * HAND_TILE, 2 * HAND_TILE), fps, on_card)
        with ThreadPoolExecutor(len(views) + 1) as pool:
            for frame, source in enumerate(sources):
                sheet_read = pool.submit(sheet_of, godot, log, folder, frame)
                pictures = list(pool.map(lambda view: view.pictures(int(source), frame), views))
                sheet = sheet_read.result()
                whole_sheet = np.zeros((rows * cell[1], columns * cell[0], 3), np.uint8)
                hand_sheet = np.zeros((2 * HAND_TILE, len(views) * HAND_TILE, 3), np.uint8)
                for c, (view, (whole, hands)) in enumerate(zip(views, pictures)):
                    x, y = view.at
                    model = sheet[y:y + view.tile[1], x:x + view.tile[0]]
                    tile = np.ascontiguousarray(turn(lay_over(whole, model, args.alpha), view.upright))
                    label(tile, f"{view.name}   {source / fps:.2f} s")
                    top, left = (c // columns) * cell[1], (c % columns) * cell[0]
                    whole_sheet[top:top + tile.shape[0], left:left + tile.shape[1]] = tile
                    for side, (hand, (hx, hy)) in enumerate(zip(hands, view.hands_at)):
                        model = sheet[hy:hy + HAND_TILE, hx:hx + HAND_TILE]
                        tile = lay_over(hand, model, args.alpha) if view.crops[side] is not None else hand
                        tile = np.ascontiguousarray(turn(tile, view.upright))
                        label(tile, f"{view.name} {('left', 'right')[side]} hand   {source / fps:.2f} s")
                        hand_sheet[side * HAND_TILE:(side + 1) * HAND_TILE, c * HAND_TILE:(c + 1) * HAND_TILE] = tile
                whole_out.stdin.write(whole_sheet.tobytes())
                hands_out.stdin.write(hand_sheet.tobytes())
        for process in (whole_out, hands_out):
            process.stdin.close()
            if process.wait() != 0:
                sys.exit("ffmpeg could not write the videos")
        godot.wait()
        log.seek(0)
        print("".join(line for line in log if line.startswith("MOCAP")), end="")
        if args.keep_renders:
            kept = os.path.join(take_dir, "renders")
            shutil.rmtree(kept, ignore_errors=True)
            shutil.move(folder, kept)
        print(f"wrote {whole_path}\nwrote {hands_path}\n({len(sources)} frames, {time.time() - began:.0f} s in all)")
    finally:
        if godot is not None and godot.poll() is None:
            godot.terminate()
            godot.wait()
        shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    main()
