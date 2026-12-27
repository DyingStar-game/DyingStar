"""What a face does when it feels something, beside what ours is asked to do (FaceLife.EXPRESSIONS).

    python expression_measure.py track <csv dir> <moves.npz>
    python expression_measure.py compare <moves.npz> <vitruvian_raw.npz> <human_bank.npz> <corr.npz> <project root>

track    RAVDESS' tracked faces (24 actors, 2 452 clips; https://zenodo.org/records/3255102, FacialTracking_Actors_01-24,
         CC BY-NC-SA 4.0): per clip the head's pose is taken off (a rigid fit on the bridge of the nose, the eyes' corners
         and the ears' side of the jaw) and the 68 points averaged; per actor and emotion, their move from the same actor's
         neutral clips, on our head's scale (mm). The words are the same in every clip: what the mouth does to say them
         goes with the neutral. A clip's mean is about two thirds of the emotion at its strongest.
compare  prints, up (+) and outwards (+), how far the brows, the lids, the nose's wings and the lips go: in each of
         HumanBuilder.LIFE_SHAPES, in each expression as it is weighed, and in the actors played strong. (A smile is told
         at thirty, between a woman's and a man's: what age and sex do to it is left out.)

corr.npz places MediaPipe's landmarks on our mesh (README.md, steps 1-3); the 68 points are read off it.
"""
import glob
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "flame"))
from transfer_flame import read_targets  # noqa: E402

EMOTIONS = {2: "calm", 3: "happy", 4: "sad", 5: "angry", 6: "fear", 7: "disgust", 8: "surprise"}
FIXED = [0, 1, 15, 16, 27, 28, 29, 30, 36, 39, 42, 45]  # points no expression moves much
EYES_APART_MM = 88.0  # between our eyes' outer corners
# The 68 points among MediaPipe's 478: jaw, brows, nose, eyes, lips.
AMONG_478 = [162, 234, 93, 58, 172, 136, 149, 148, 152, 377, 378, 365, 397, 288, 323, 454, 389,
             71, 63, 105, 66, 107, 336, 296, 334, 293, 301, 168, 197, 5, 4, 75, 97, 2, 326, 305,
             33, 160, 158, 133, 153, 144, 362, 385, 387, 263, 373, 380,
             61, 39, 37, 0, 267, 269, 291, 405, 314, 17, 84, 181, 78, 82, 13, 312, 308, 317, 14, 87]
LEFT = {9, 10, 11, 12, 13, 14, 15, 16, 22, 23, 24, 25, 26, 34, 35, 42, 43, 44, 45, 46, 47, 52, 53, 54, 55, 56, 63, 64, 65}
PARTS = {"inner brow": (21, 22), "mid brow": (19, 24), "outer brow": (17, 26), "upper lid": (37, 38, 43, 44),
         "lower lid": (40, 41, 46, 47), "nose wing": (31, 35), "mouth corner": (48, 54), "upper lip": (51,),
         "lower lip": (57,), "chin": (8,)}


def laid_on(points, onto):
    """The points moved as one piece onto others, by FIXED."""
    a, b = points[FIXED], onto[FIXED]
    ca, cb = a.mean(0), b.mean(0)
    u, _, vt = np.linalg.svd((a - ca).T @ (b - cb))
    turn = vt.T @ np.diag([1.0, 1.0, np.sign(np.linalg.det(vt.T @ u.T))]) @ u.T
    return (points - ca) @ turn.T + cb


def clip(path):
    """(the file name's seven numbers, the clip's mean face) or None when it was badly tracked."""
    with open(path) as f:
        column = {name.strip(): i for i, name in enumerate(f.readline().split(","))}
    rows = np.genfromtxt(path, delimiter=",", skip_header=1)
    if rows.ndim < 2 or len(rows) < 20:
        return None
    sure = rows[:, column["confidence"]] > 0.85
    if sure.mean() < 0.7:
        return None
    rows = rows[sure]
    faces = np.stack([rows[:, [column[f"{axis}_{i}"] for i in range(68)]] for axis in "XYZ"], -1)
    laid = np.array([laid_on(face, faces[len(faces) // 2]) for face in faces])
    middle = laid.mean(0)
    laid = np.array([laid_on(face, middle) for face in laid])
    n = len(laid)
    return [int(v) for v in os.path.basename(path)[:-4].split("-")], laid[int(0.2 * n):int(0.85 * n)].mean(0)


def track(folder, out):
    files = sorted(glob.glob(os.path.join(folder, "*.csv")))
    with ProcessPoolExecutor() as pool:
        clips = [c for c in pool.map(clip, files, chunksize=8) if c is not None]
    tag, face = np.array([c[0] for c in clips]), np.array([c[1] for c in clips])
    moves = {}
    for actor in range(1, 25):
        for modality in (1, 2):  # filmed with the voice, without
            own = (tag[:, 6] == actor) & (tag[:, 0] == modality) & (tag[:, 1] == 1)
            still = np.where(own & (tag[:, 2] == 1))[0]
            if len(still) == 0:
                continue
            rest = np.mean([laid_on(face[i], face[still[0]]) for i in still], 0)
            scale = EYES_APART_MM / np.linalg.norm(rest[36] - rest[45])
            for number, name in EMOTIONS.items():
                for strength in (1, 2):
                    those = np.where(own & (tag[:, 2] == number) & (tag[:, 3] == strength))[0]
                    if len(those):
                        moved = np.mean([laid_on(face[i], rest) - rest for i in those], 0) * scale
                        moves.setdefault(f"{name}_{strength}", []).append(moved * [1.0, -1.0, -1.0])  # up, to the camera
    np.savez(out, **{name: np.array(v) for name, v in moves.items()})
    print(f"{len(files)} clips, {len(clips)} kept -> {out}")


def told(name, move):
    outwards = np.array([1.0 if i in LEFT else -1.0 for i in range(68)])
    print(f"{name:18s}" + " ".join(f"{np.mean([move[i, 1] for i in p]):+5.1f} {np.mean([move[i, 0] * outwards[i] for i in p]):+5.1f} "
                                   for p in PARTS.values()))


def compare(moves, raw_path, bank_path, corr_path, root):
    raw, corr, bank = ({name: kept[name] for name in kept.files} for kept in
                       (np.load(path, allow_pickle=True) for path in (raw_path, corr_path, bank_path)))
    keys = {str(name): (index, delta * 1000.0) for name, index, delta in
            ((n, raw["key_index"][a:b], raw["key_delta"][a:b]) for n, a, b in zip(raw["key_names"], raw["key_ptr"], raw["key_ptr"][1:]))}
    for name, index, delta, scale in read_targets(bank):
        keys.setdefault(name, (index, delta * scale * 1000.0))  # learnt since (real_heads/smile_keys.py)
    rest = raw["verts"].astype(float) * 1000.0
    zone = [str(z) for z in bank["zone_names"]].index("Face")
    skin = np.unique(bank["body_vertex"][bank["zone_vertex_ptr"][zone]:bank["zone_vertex_ptr"][zone + 1]])
    ball, radius = np.array([33.5, 1634.6, 47.4]), 12.65

    def lower_lid(x):
        """The skin's vertices along the lower lid's outer edge: there, corr.npz' points lie on the eyeball."""
        off = np.linalg.norm(rest[skin] - ball * [np.sign(x), 1, 1], axis=1) - radius
        near = skin[(off > 0.6) & (off < 1.6) & (rest[skin, 1] < 1631) & (np.abs(rest[skin, 0] - x) < 2.2)]
        return near[np.argsort(np.abs(rest[near, 0] - x))[:3]]

    lids = {40: lower_lid(-29.0), 41: lower_lid(-38.0), 46: lower_lid(38.0), 47: lower_lid(29.0)}

    def moved(weights):
        """How far a sum of the model's keys moves the 68 points (mm)."""
        field = np.zeros_like(rest)
        for key, weight in weights.items():
            if not key.endswith(("_Aged", "_Male")):
                np.add.at(field, keys[key][0], keys[key][1] * weight)
        at = (field[corr["vertices"]] * corr["bary"][..., None]).sum(1)[AMONG_478]
        for point, vertices in lids.items():
            at[point] = field[vertices].mean(0)
        return at

    def read(path, start, entry, pair):
        """A GDScript constant's names and weights."""
        text = open(os.path.join(root, "scenes/_universe/characters/human", path)).read()
        text = text[text.index(start):]
        text = re.sub(r"\n\t\t\t", " ", text[:min(text.index(end) for end in ("\n]\n", "\n}\n") if end in text)])
        return {m[0]: {k: float(v) for k, v in re.findall(pair, m[1])} for m in re.findall(entry, text)}

    shapes = read("human_builder.gd", "const LIFE_SHAPES", r'\[&"(\w+)", \{(.*?)\}\]', r'"(\w+)": ([\d.]+)')
    held = read("face_life.gd", "const EXPRESSIONS", r'&"(\w+)": \{(.*?)\}', r'&"(\w+)": ([\d.]+)')
    at = {name: moved(weights) for name, weights in shapes.items()}
    print("up, outwards (mm) " + " ".join(f"{part:12s}" for part in PARTS))
    print("-- life shapes, at 1")
    for name in at:
        if not name.startswith("look"):
            told(name, at[name])
    print("-- expressions, as held")
    for name, weights in held.items():
        if weights:
            told(name, sum(weight * at[shape] for shape, weight in weights.items()))
    print("-- actors, played strong (a clip's mean)")
    for name in sorted(moves.files):
        if name.endswith("_2"):
            told(name[:-2], np.median(moves[name], 0))


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "track":
        track(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 7 and sys.argv[1] == "compare":
        compare(np.load(sys.argv[2]), *sys.argv[3:7])
    else:
        sys.exit(__doc__)
