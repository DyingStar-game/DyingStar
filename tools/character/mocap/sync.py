#!/usr/bin/env python3
"""Synchronise the views of one multi-camera take by their sound.

Every camera records the room's sound, so the same clap, step or word lands in each audio track at a different
file time. Cross-correlating each track against the first camera's gives, per camera, the delay d (seconds) such
that an event at time t in the first file is at t + d in that camera's file. The delay is kept to the sample
(1/16000 s), well under a frame, so the triangulation can interpolate the slower views between two frames.

usage: sync.py --take Idle_Loop --out ~/Videos/Cam4k/mocap cam1.MOV cam2.MOV cam3.MOV cam4.MOV
       sync.py --take Idle_Loop --out ~/Videos/Cam4k/mocap --root ~/Videos/Cam4k --index 0

With --root, the take is the index-th video (sorted by name, from 0) of every cam* folder of root: the cameras'
clocks may disagree, but each one names its files in recording order.

Writes <out>/<take>/session.json: videos, fps, frame count, size, delay per camera and how sharp each match is.
Run with the mocap venv (see README.md).
"""
import argparse
import json
import os
import subprocess
import sys

import numpy as np
from scipy import signal

RATE = 16000
MAX_LAG_S = 10.0


def probe(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-count_packets",
         "-show_entries", "stream=width,height,r_frame_rate,nb_read_packets:stream_tags=rotate:"
         "stream_side_data=rotation", "-of", "json", path],
        check=True, capture_output=True, text=True).stdout
    stream = json.loads(out)["streams"][0]
    num, den = stream["r_frame_rate"].split("/")
    width, height = int(stream["width"]), int(stream["height"])
    # A camera held upright stores landscape pixels plus a rotation; OpenCV (detect2d.py, the calibration)
    # applies it, so the picture size the other scripts work in is the rotated one.
    rotation = float(stream.get("tags", {}).get("rotate", 0) or 0)
    for side in stream.get("side_data_list", []):
        rotation = float(side.get("rotation", rotation))
    if round(rotation) % 180:
        width, height = height, width
    return {"width": width, "height": height, "rotation_deg": rotation,
            "fps": float(num) / float(den), "frames": int(stream["nb_read_packets"])}


def audio(path):
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-vn", "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-"],
        check=True, capture_output=True).stdout
    samples = np.frombuffer(raw, dtype=np.float32).astype(np.float64)
    # Drop the hum and rumble: transients (steps, claps, voice) carry the timing.
    sos = signal.butter(4, [200, 4000], btype="bandpass", fs=RATE, output="sos")
    return signal.sosfiltfilt(sos, samples)


def delay(reference, other):
    """Seconds to add to a reference time to find the same instant in `other`, and the match's sharpness."""
    corr = signal.correlate(other, reference, mode="full", method="fft")
    lags = signal.correlation_lags(other.size, reference.size, mode="full")
    keep = np.abs(lags) <= MAX_LAG_S * RATE
    corr, lags = np.abs(corr[keep]), lags[keep]
    best = int(np.argmax(corr))
    # Sharpness: the peak against the best value at least 50 ms away from it.
    far = np.abs(lags - lags[best]) > 0.05 * RATE
    sharpness = float(corr[best] / max(1e-12, corr[far].max()))
    # Parabolic interpolation around the peak for a sub-sample lag.
    lag = float(lags[best])
    if 0 < best < corr.size - 1:
        a, b, c = corr[best - 1], corr[best], corr[best + 1]
        denom = a - 2 * b + c
        if denom != 0:
            lag += 0.5 * (a - c) / denom
    return lag / RATE, sharpness


def videos_at(root, index):
    folders = sorted(d for d in os.listdir(root) if d.startswith("cam") and os.path.isdir(os.path.join(root, d)))
    videos = []
    for folder in folders:
        files = sorted(f for f in os.listdir(os.path.join(root, folder)) if f.lower().endswith((".mov", ".mp4")))
        videos.append(os.path.join(root, folder, files[index]))
    return videos


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--take", required=True, help="take name, e.g. Idle_Loop")
    parser.add_argument("--out", required=True, help="work folder; the take lands in <out>/<take>/")
    parser.add_argument("--root", help="folder holding one cam* folder per camera")
    parser.add_argument("--index", type=int, help="with --root: the take's rank in each camera folder, from 0")
    parser.add_argument("videos", nargs="*", help="one video per camera, the first is the time reference")
    args = parser.parse_args()
    if args.root:
        args.videos = videos_at(os.path.expanduser(args.root), args.index)
    if len(args.videos) < 2:
        parser.error("give at least two videos, or --root and --index")

    take_dir = os.path.join(os.path.expanduser(args.out), args.take)
    os.makedirs(take_dir, exist_ok=True)
    reference = audio(args.videos[0])
    cameras = []
    for index, path in enumerate(args.videos):
        info = probe(path)
        if index == 0:
            d, sharpness = 0.0, float("inf")
        else:
            d, sharpness = delay(reference, audio(path))
        info.update({"name": f"cam{index + 1}", "video": os.path.abspath(path), "delay_s": d,
                     "sync_sharpness": sharpness})
        cameras.append(info)
        print(f"{info['name']}: delay {d:+.4f} s ({d * info['fps']:+.2f} frames), sharpness {sharpness:.2f}, "
              f"{info['width']}x{info['height']} {info['fps']:.0f} fps {info['frames']} frames")
        if sharpness < 1.5:
            print(f"  WARNING {info['name']}: weak audio match, check the delay by eye", file=sys.stderr)
    session = {"take": args.take, "fps": cameras[0]["fps"], "cameras": cameras}
    with open(os.path.join(take_dir, "session.json"), "w") as f:
        json.dump(session, f, indent=1, default=lambda v: None if v == float("inf") else v)
    print(f"wrote {os.path.join(take_dir, 'session.json')}")


if __name__ == "__main__":
    main()
