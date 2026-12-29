"""How bright and of what colour the inside of a mouth is, photos beside renders (human_mouth.gdshader's settings); and how the corners
of a mouth shut at rest are held, and how dark (FaceLife.HELD, ../vitruvian/hollows.py).

    python mouth_measure.py photos <adults_lm.npz> <photos folder> <out.npz>
    python mouth_measure.py renders <lm.npz> <out.npz>
    python mouth_measure.py show <photos.npz> [<renders.npz>...]
    python mouth_measure.py corners <lm.npz> [<people.tsv>]

The mouth's opening is unrolled between the inner edges of the lips -- ROWS from the upper lip down, COLUMNS from corner to
corner -- in linear light, and told over the skin of the cheeks beside it. photos picks frontal faces by their landmarks'
scores (landmarks.py): smiles that show their teeth, laughs, mouths open otherwise, PER_CLASS of each. renders takes
photo_pairs.tscn's pictures (--express=smile,laugh, whose names it reads the class off).

corners: over the faces seen from the front, mouths shut and unsmiling (by their scores, where the landmarks have them), of the women
under YOUNG when who is who is told (people.tsv: "<path>\t<female 0|1>\t<years>"): how much lower the lips' line is 8 and 4 mm inside a
corner than at it; from there outwards, which way the darkest lies (degrees, down) and what is left of the cheek's light; and how much
redder and bluer than the cheek the corner's darkest is (ln, over green).
"""
import os
import sys
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

UPPER = [78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308]
LOWER = [78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308]
CHEEKS = [50, 280, 205, 425]
LUMINANCE = np.array([0.2126, 0.7152, 0.0722])
ROWS, COLUMNS = 24, 48
PER_CLASS = 260
CLASSES = ("smile", "laugh", "open")
YOUNG = 26.0  # years
PX_MM = 6.0  # px a mm, of the pictures brought to one size
APART_MM = 62.0  # between the irises
ANGLES = np.arange(-60, 61, 5)  # degrees
OUTWARDS = (2.0, 3.0, 4.0, 5.0, 6.0, 8.0)  # mm


def linear(srgb):
    s = srgb.astype(np.float32) / 255.0
    return np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)


def unroll(job):
    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    picture = linear(picture[:, :, ::-1])
    h, w = picture.shape[:2]
    p = points[:, :2] * [w, h] if points[:, :2].max() <= 2.0 else points[:, :2]
    r = int(np.linalg.norm(p[468] - p[473]) * 0.05)
    skin = np.mean([np.median(picture[int(p[k][1]) - r:int(p[k][1]) + r, int(p[k][0]) - r:int(p[k][0]) + r].reshape(-1, 3), 0)
                    for k in CHEEKS], 0)
    t = np.linspace(0.0, 1.0, COLUMNS)

    def edge(ids):
        x = (p[ids][:, 0] - p[ids[0]][0]) / (p[ids[-1]][0] - p[ids[0]][0])
        order = np.argsort(x)
        return np.stack([np.interp(t, x[order], p[ids][order, axis]) for axis in (0, 1)], 1)

    upper, lower = edge(UPPER), edge(LOWER)
    grid = np.array([upper * (1.0 - s) + lower * s for s in (np.arange(ROWS) + 0.5) / ROWS], np.float32)
    return cv2.remap(picture, grid[..., 0], grid[..., 1], cv2.INTER_LINEAR), skin


def measure(jobs, classes, out):
    with ProcessPoolExecutor() as pool:
        read = list(pool.map(unroll, jobs, chunksize=8))
    kept = [i for i, r in enumerate(read) if r is not None]
    np.savez_compressed(out, mouth=np.array([read[i][0] for i in kept]), skin=np.array([read[i][1] for i in kept]),
                        kind=np.array([classes[i] for i in kept]))
    print(f"{len(kept)} mouths of {len(jobs)} -> {out}")


def photos(landmarks, folder, out):
    z = np.load(landmarks, allow_pickle=True)
    p, names = z["points"], [str(n) for n in z["blendshape_names"]]
    width = np.linalg.norm(p[:, 234, :2] - p[:, 454, :2], axis=1)
    frontal = np.abs(p[:, 234, 2] - p[:, 454, 2]) / width < 0.15
    smile = (z["scores"][:, names.index("mouthSmileLeft")] + z["scores"][:, names.index("mouthSmileRight")]) / 2.0
    gap = np.linalg.norm(p[:, 13, :2] - p[:, 14, :2], axis=1) / np.linalg.norm(p[:, 78, :2] - p[:, 308, :2], axis=1)
    those = {"smile": (smile > 0.7) & (gap > 0.08) & (gap < 0.2), "laugh": (smile > 0.6) & (gap > 0.3),
             "open": (smile < 0.15) & (gap > 0.2)}
    rng, jobs, classes = np.random.default_rng(3), [], []
    for name in CLASSES:
        for i in rng.permutation(np.where(frontal & those[name])[0])[:PER_CLASS]:
            jobs.append((os.path.join(folder, str(z["paths"][i])), p[i]))
            classes.append(name)
    measure(jobs, classes, out)


def renders(landmarks, out):
    z = np.load(landmarks, allow_pickle=True)
    jobs = [(str(path), p) for path, p in zip(z["paths"], z["points"])]
    measure(jobs, [next((c for c in CLASSES if f"_{c}_" in os.path.basename(path)), "open") for path, _ in jobs], out)


def show(paths):
    """Per class and part: brightness over the skin's, red over green, blue over green (medians); light skins, then dark."""
    middle = slice(19, 29)
    parts = (("teeth", "smile", slice(8, 16)), ("teeth", "laugh", slice(4, 8)), ("gap", "laugh", slice(12, 15)),
             ("tongue", "laugh", slice(17, 20)))
    for skins, low, high in (("light skins", 0.18, 1.0), ("dark skins", 0.0, 0.14)):
        print(skins)
        for part, kind, rows in parts:
            for path in paths:
                z = np.load(path)
                cheeks = z["skin"] @ LUMINANCE
                those = (z["kind"] == kind) & (cheeks > low) & (cheeks < high)
                if not those.any():
                    continue
                colour = np.median(z["mouth"][those][:, rows, middle].reshape(those.sum(), -1, 3), 1)
                across = np.median((z["mouth"][those][:, rows] @ LUMINANCE) / cheeks[those][:, None, None], (0, 1))
                across = (across + across[::-1]) / 2.0
                print(f"  {part:7s}{kind:6s}{os.path.basename(path):24s} n={those.sum():3d} over skin "
                      f"{np.median((colour @ LUMINANCE) / cheeks[those]):.2f} r/g {np.median(colour[:, 0] / colour[:, 1]):.2f} "
                      f"b/g {np.median(colour[:, 2] / colour[:, 1]):.2f}  corner to middle " +
                      " ".join(f"{v:.2f}" for v in across[:COLUMNS // 2:3]))


def corner(job):
    """The two corners of a mouth: [lower 8 and 4 mm inside, (angle, light left) at each of OUTWARDS, ln r/g, ln b/g] each."""
    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    h, w = picture.shape[:2]
    p = points[:, :2] * [w, h] if points[:, :2].max() <= 2.0 else points[:, :2]
    apart = np.linalg.norm(p[468] - p[473])
    across = (p[473] - p[468]) / apart
    if abs((p[1] - (p[468] + p[473]) / 2.0) @ across) / apart > 0.08:
        return None
    down = np.array([-across[1], across[0]])
    picture = linear(picture[:, :, ::-1]).astype(np.float32)
    n, mm, out = int(14 * PX_MM), PX_MM, []
    for mark, way in ((61, -1.0), (291, 1.0)):
        turn = np.stack([across * way, down], 1) * apart / APART_MM / mm
        lay = np.hstack([turn, (p[mark] - turn @ [n, n])[:, None]]).astype(np.float32)
        near = cv2.warpAffine(picture, lay, (2 * n, 2 * n), flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_REPLICATE)
        near = cv2.GaussianBlur(near, (0, 0), 1.6)
        light = near @ LUMINANCE
        cheek = np.median(near[n - int(9 * mm):n - int(5 * mm), n + int(5 * mm):n + int(11 * mm)].reshape(-1, 3), 0)

        def line(inside):
            return int(np.argmin(light[n - int(4 * mm):n + int(4 * mm), n - int(inside * mm)])) + n - int(4 * mm)

        at = line(0.0)
        row = [(line(8.0) - at) / mm, (line(4.0) - at) / mm]
        for far in OUTWARDS:
            ways = [light[int(at + far * mm * np.sin(np.radians(a))), int(n + far * mm * np.cos(np.radians(a)))] for a in ANGLES]
            row += [ANGLES[int(np.argmin(ways))], min(ways) / max(cheek @ LUMINANCE, 0.01)]
        r = int(1.6 * mm)
        pit = near[n - r:n + r, n - r:n + r].reshape(-1, 3)
        pit = np.maximum(pit[np.argsort(pit @ LUMINANCE)[:len(pit) // 25]].mean(0), 8e-4) / np.maximum(cheek, 4e-3)
        out.append(row + [np.log(pit[0] / pit[1]), np.log(pit[2] / pit[1])])
    return out


def corners(landmarks, people=""):
    z = np.load(landmarks, allow_pickle=True)
    those = np.ones(len(z["paths"]), bool)
    if "scores" in z:
        names = [str(n) for n in z["blendshape_names"]]
        smile = np.maximum(z["scores"][:, names.index("mouthSmileLeft")], z["scores"][:, names.index("mouthSmileRight")])
        those &= (smile < 0.2) & (z["scores"][:, names.index("jawOpen")] < 0.03)
    if people:
        young = set()
        for told in open(people):
            path, female, years = told.rstrip("\n").split("\t")[:3]
            if female == "1" and float(years) < YOUNG:
                young.add(os.path.basename(path))
        those &= np.array([os.path.basename(str(path)) in young for path in z["paths"]])
    with ProcessPoolExecutor() as pool:
        read = pool.map(corner, [(str(z["paths"][i]), z["points"][i]) for i in np.where(those)[0]], chunksize=8)
        rows = np.array([row for face in read if face for row in face])
    m = np.median(rows, 0)
    print(f"{len(rows)} corners; the lips' line lower than there by {m[0]:+.2f} mm 8 mm inside, {m[1]:+.2f} 4 mm inside")
    for k, far in enumerate(OUTWARDS):
        print(f"  {far:.0f} mm out: {m[2 + 2 * k]:+.0f} deg, {m[3 + 2 * k]:.2f} of the cheek's light")
    print(f"  at its darkest, over the cheek: ln r/g {m[-2]:+.2f}, ln b/g {m[-1]:+.2f}")


if __name__ == "__main__":
    if len(sys.argv) in (3, 4) and sys.argv[1] == "corners":
        corners(*sys.argv[2:])
    elif len(sys.argv) == 5 and sys.argv[1] == "photos":
        photos(*sys.argv[2:5])
    elif len(sys.argv) == 4 and sys.argv[1] == "renders":
        renders(*sys.argv[2:4])
    elif len(sys.argv) > 2 and sys.argv[1] == "show":
        show(sys.argv[2:])
    else:
        sys.exit(__doc__)
