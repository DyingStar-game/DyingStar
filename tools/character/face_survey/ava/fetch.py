"""Fetch from Ava-256 (CC BY-NC 4.0) only what the photo-to-character's learning needs, by HTTP range reads of
its zips: per identity two neutral frames (EXP_neutral_peak), seen by the camera most in front of the face and
the two nearest +-45 degrees at eye level, as PNG, with the frames' registered meshes (PLY, head frame, mm), head
poses and the cameras' calibration (K scaled to the images).

    python3 -I fetch.py ~/datasets/ava256/data --ids <ava-256 clone>/256_ids.csv [--count N] [--threads 8] [--profiles | --between]
About 2.4 MB and 10 s an identity (626 MB for the 256), not the 4 TB package.

--smiles: instead, and in a folder of their own (~/datasets/ava256/smiles), the front photos alone of the same people as they smile, for
what a smile does to a reading of the face (../smile_seen.py): eight of the end of EXP_cheek002, where they suck their cheeks in, puff them
out, smile, then smile with all their teeth.
--smile-meshes=<chosen.json>: the registered meshes (PLY) of some of those photos' frames, beside them; chosen.json, written by
../../real_heads/smile_keys.py choose, says which: {"shut": {identity: frame}, "teeth": {...}}. 90 KB each.
"""
import argparse, csv, io, json, math, os, subprocess, sys, tempfile, threading
from concurrent.futures import ThreadPoolExecutor
import urllib.request
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from remote_zip import open_zip

BASE = "https://fb-baas-f32eacb9-8abb-11eb-b2b8-4857dd089e15.s3.amazonaws.com/ava-256/4TB/"
SCALE = 0.25  # the 4TB package's images are a quarter of the calibration's resolution
TARGETS = {"front": 0.0, "left": -45.0, "right": 45.0}
# --profiles: the views a profile photo is taken from, 75 (a phone's "profile", NoW's) to 90 degrees.
PROFILES = {"left75": -75.0, "left90": -92.0, "right75": 75.0, "right90": 92.0}
# --between: a head turned a little, as on many photos: two views of the first frame, by turns to either side from one identity to the next.
BETWEEN = ({"left15": -15.0, "right28": 28.0}, {"right15": 15.0, "left28": -28.0})
# --smiles: the segment, the share of it where people smile, how many frames of that.
SMILES = ("EXP_cheek002", 0.55, 0.98, 8)


def get(url):
    with urllib.request.urlopen(url) as r:
        return r.read()


def angles(cam, pose):
    """The camera's yaw and pitch (degrees) seen from the head: 0, 0 straight in front of the face (+z, head frame)."""
    T = np.array(cam["T"]).T
    centre = -T[:3, :3].T @ T[:3, 3]
    d = pose[:, :3].T @ (centre - pose[:, 3])
    yaw = math.degrees(math.atan2(d[0], d[2]))
    pitch = math.degrees(math.atan2(d[1], math.hypot(d[0], d[2])))
    return yaw, pitch


def add_views(dest, targets, count=2):
    """Fetch more views of an identity already fetched (the first [count] of its frames), added to its meta.json."""
    meta = json.load(open(os.path.join(dest, "meta.json")))
    want = {n: a for n, a in targets.items() if n not in meta["cameras"]}
    if not want:
        return "done"
    base = BASE + meta["capture"] + "/decoder/"
    cal = json.loads(get(base + "camera_calibration.json"))["KRT"]
    pose = np.array(meta["head_pose"][meta["frames"][0]])
    taken = {c["id"] for c in meta["cameras"].values()}
    views = {}
    for name, a in want.items():
        best = None
        for cam in cal:
            yaw, pitch = angles(cam, pose)
            score = (yaw - a) ** 2 + 2.0 * pitch ** 2
            if cam["cameraId"] not in taken and (best is None or score < best[0]):
                best = (score, cam["cameraId"], yaw, pitch)
        taken.add(best[1])
        views[name] = best
    meta["cameras"].update(_images(base, cal, views, meta["frames"][:count], dest))
    json.dump(meta, open(os.path.join(dest, "meta.json"), "w"), indent=1)
    return " ".join(f"{n} {v[2]:+.0f}/{v[3]:+.0f}" for n, v in views.items())


def _images(base, cal, views, chosen, dest):
    cams = {}
    for name, (_, cid, yaw, pitch) in views.items():
        z = open_zip(base + f"image/cam{cid}.zip")
        for f in chosen:
            with tempfile.NamedTemporaryFile(suffix=".avif") as t:
                t.write(z.read(f"cam{cid}/{f}.avif"))
                t.flush()
                subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", t.name,
                                os.path.join(dest, f"{f}_{name}.png")], check=True)
        cam = [c for c in cal if c["cameraId"] == cid][0]
        k = np.array(cam["K"]).T
        k[:2] *= SCALE
        cams[name] = {"id": cid, "yaw": yaw, "pitch": pitch, "K": k.tolist(), "T": np.array(cam["T"]).T.tolist(),
                      "distortion": cam["distortion"]}
    return cams


def fetch_smiles(row, out):
    folder = f"{row['mcd']}--{row['mct']}--{row['sid']}"
    dest = os.path.join(out, row["sid"])
    if os.path.exists(os.path.join(dest, "meta.json")):
        return row["sid"], "done"
    base = BASE + folder + "/decoder/"
    segment, begins, ends, count = SMILES
    frames = [line.split(",")[1].zfill(6) for line in get(base + "frame_list.csv").decode().splitlines() if line.startswith(segment + ",")]
    if not frames:
        return row["sid"], "no smile"
    chosen = [frames[int(len(frames) * (begins + (ends - begins) * (i + 0.5) / count))] for i in range(count)]
    cal = json.loads(get(base + "camera_calibration.json"))["KRT"]
    pose = np.loadtxt(io.StringIO(open_zip(base + "head_pose/head_pose.zip").read(chosen[count // 2] + ".txt").decode()))
    view = min((yaw ** 2 + 2.0 * pitch ** 2, cam["cameraId"], yaw, pitch) for cam in cal for yaw, pitch in [angles(cam, pose)])
    os.makedirs(dest, exist_ok=True)
    cams = _images(base, cal, {"front": view}, chosen, dest)
    json.dump({"identity": row["sid"], "capture": folder, "frames": chosen, "cameras": cams,
               "licence": "Ava-256, Meta Platforms, CC BY-NC 4.0 (github.com/facebookresearch/ava-256)"},
              open(os.path.join(dest, "meta.json"), "w"), indent=1)
    return row["sid"], f"front {view[2]:+.0f}/{view[3]:+.0f}"


def fetch_smile_meshes(sid, frames, out):
    dest = os.path.join(out, sid)
    missing = [f for f in frames if not os.path.exists(os.path.join(dest, f + ".ply"))]
    if missing:
        base = BASE + json.load(open(os.path.join(dest, "meta.json")))["capture"] + "/decoder/"
        meshes = open_zip(base + "kinematic_tracking/registration_vertices.zip")
        for f in missing:
            data = meshes.read(f + ".ply")
            with open(os.path.join(dest, f + ".ply"), "wb") as file:
                file.write(data)
    return sid, f"{len(missing)} meshes"


def fetch(row, out, more=None):
    """[more]: the views to add to an identity already fetched, and on how many of its frames."""
    folder = f"{row['mcd']}--{row['mct']}--{row['sid']}"
    dest = os.path.join(out, row["sid"])
    if os.path.exists(os.path.join(dest, "meta.json")):
        return row["sid"], add_views(dest, *more) if more else "done"
    base = BASE + folder + "/decoder/"
    frames = [l.split(",") for l in get(base + "frame_list.csv").decode().splitlines()[1:]]
    neutral = [f for s, f in frames if s == "EXP_neutral_peak"] or [f for s, f in frames if s == "EXP_eye_neutral"]
    if not neutral:
        return row["sid"], "no neutral frames"
    chosen = sorted({neutral[len(neutral) // 3], neutral[(2 * len(neutral)) // 3]})
    chosen = [f.zfill(6) for f in chosen]
    cal = json.loads(get(base + "camera_calibration.json"))["KRT"]
    poses_zip = open_zip(base + "head_pose/head_pose.zip")
    poses = {f: np.loadtxt(io.StringIO(poses_zip.read(f + ".txt").decode())) for f in chosen}
    pose = poses[chosen[0]]
    views = {}
    for cam in cal:
        yaw, pitch = angles(cam, pose)
        for name, want in TARGETS.items():
            score = (yaw - want) ** 2 + 2.0 * pitch ** 2
            if name not in views or score < views[name][0]:
                views[name] = (score, cam["cameraId"], yaw, pitch)
    os.makedirs(dest, exist_ok=True)
    mesh_zip = open_zip(base + "kinematic_tracking/registration_vertices.zip")
    for f in chosen:
        open(os.path.join(dest, f + ".ply"), "wb").write(mesh_zip.read(f + ".ply"))
    cams = _images(base, cal, views, chosen, dest)
    meta = {"identity": row["sid"], "capture": folder, "frames": chosen, "head_pose": {f: poses[f].tolist() for f in chosen},
            "cameras": cams, "licence": "Ava-256, Meta Platforms, CC BY-NC 4.0 (github.com/facebookresearch/ava-256)"}
    json.dump(meta, open(os.path.join(dest, "meta.json"), "w"), indent=1)
    return row["sid"], " ".join(f"{n} {v[2]:+.0f}/{v[3]:+.0f}" for n, v in views.items())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--count", type=int, default=256)
    ap.add_argument("--threads", type=int, default=8)
    ap.add_argument("--profiles", action="store_true", help="also fetch the profile views (PROFILES), adding them to identities already fetched")
    ap.add_argument("--between", action="store_true", help="also fetch heads turned a little (BETWEEN), adding them to identities already fetched")
    ap.add_argument("--smiles", action="store_true", help="fetch the front photos of the same people smiling (SMILES), alone")
    ap.add_argument("--smile-meshes", help="fetch the registered meshes of the smiles that this file names")
    ap.add_argument("--ids", required=True, help="256_ids.csv of github.com/facebookresearch/ava-256")
    args = ap.parse_args()
    rows = list(csv.DictReader(open(args.ids)))[: args.count]
    lock = threading.Lock()
    named = {}
    if args.smile_meshes:
        chosen = json.load(open(args.smile_meshes))
        for frames in (chosen["shut"], chosen["teeth"]):
            for sid, frame in frames.items():
                named.setdefault(sid, set()).add(frame)
        rows = [row for row in rows if row["sid"] in named]

    def run(row):
        try:
            if args.smile_meshes:
                sid, note = fetch_smile_meshes(row["sid"], sorted(named[row["sid"]]), args.out)
            else:
                more = (PROFILES, 2) if args.profiles else (BETWEEN[rows.index(row) % 2], 1) if args.between else None
                sid, note = fetch_smiles(row, args.out) if args.smiles else fetch(row, args.out, more)
        except Exception as e:  # one identity's failure must not stop the rest
            sid, note = row["sid"], f"FAILED {e!r}"
        with lock:
            print(sid, note, flush=True)

    with ThreadPoolExecutor(args.threads) as pool:
        list(pool.map(run, rows))


if __name__ == "__main__":
    main()
