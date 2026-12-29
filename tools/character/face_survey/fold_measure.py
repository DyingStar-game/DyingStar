"""The fold a smile makes from the nose's wing to the mouth's corner: how dark it is, how wide, of what colour and where, on photos and on ours.

    python fold_measure.py <adults_lm.npz> <labels.npz> <face_landmarker.task> [<name>=<glob of our pictures>[,<glob>...]]...

Prints, for FFHQ's women and men of 18 to 27 and of 48 to 62, at rest, smiling with the lips shut and on the teeth (60 of each, facing the
camera, of one origin so that a skin's own darkness does not count), then for each set of our pictures:

  the light (ln) across the fold, over what is within 8 mm of it, from 6 mm on the mouth's side of its darkest line to 6 on the cheek's:
  over the top, the middle and the bottom third of its way down, the darkest line found within 6 mm of where the landmarks have the fold;
  how far from there that line lies (mm, + = on the cheek's side); and what the fold takes of the red and of the blue over what it takes
  of the green.

Each side of the face counts as one. skin_detail/make_skin_detail.py draws the fold as wide (FOLD_WIDTH), human_skin.gdshader as dark and of
that colour (fold_occlusion, fold_hue). A face with no fold at all still has a darkest line: what a smile adds is over the face at rest.

adults_lm.npz: photo_landmarks.py's, labels.npz: photo_traits' (sex, age, origin of each photo).
"""
import glob
import os
import sys
from multiprocessing import Pool

import cv2
import numpy as np

PATHS = {"left": (129, 203, 206, 216, 212), "right": (358, 423, 426, 436, 432)}  # MediaPipe's landmarks down each fold
EYES_APART_MM = 88.0  # between the outer corners of our head's eyes
PER_MM = 4.0  # pixels
ACROSS = (-6.0, -4.0, -3.0, -2.0, -1.25, -0.5, 0.0, 0.5, 1.25, 2.0, 3.0, 4.0, 6.0)
THIRDS = ("top", "middle", "bottom")
STEPS = 36  # places down the fold
ASKED = 60  # photos of a group


def linear(picture):
    """A BGR picture's red, green, blue, linear."""
    c = picture[:, :, ::-1].astype(np.float32) / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def folds(job):
    """Per side and third: the light over the fold (ACROSS), where its darkest line is (mm), and the ln of each colour in it over what lies
    5 to 7 mm beside it; None for a picture that cannot be read. job: (its path, its landmarks in pixels)."""
    path, marks = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    mm = np.hypot(*(marks[263] - marks[33])) / EYES_APART_MM
    low, high = marks.min(0) - 25.0 * mm, marks.max(0) + 25.0 * mm
    x0, y0 = max(int(low[0]), 0), max(int(low[1]), 0)
    picture = picture[y0:int(high[1]), x0:int(high[0])]
    scale = PER_MM / mm
    picture = cv2.resize(picture, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA if scale < 1.0 else cv2.INTER_CUBIC)
    at = (marks - [x0, y0]) * scale
    colours = linear(picture)
    light = np.log(cv2.GaussianBlur(colours @ np.array([0.2126, 0.7152, 0.0722], np.float32), (0, 0), 1.3) + 0.004)
    colours = np.log(cv2.GaussianBlur(colours, (0, 0), 1.5) + 0.003)
    middle = at[[1, 2, 164]].mean(0)
    reach = np.arange(-12.0 * PER_MM, 12.0 * PER_MM + 1.0)
    out = []
    for path_down in PATHS.values():
        way = at[list(path_down)]
        along = np.r_[0.0, np.cumsum(np.hypot(*np.diff(way, axis=0).T))]
        steps = np.linspace(0.0, along[-1], STEPS)
        points = np.stack([np.interp(steps, along, way[:, k]) for k in range(2)], 1)
        down = np.gradient(points, axis=0)
        down /= np.hypot(*down.T)[:, None] + 1e-6
        outwards = np.stack([-down[:, 1], down[:, 0]], 1)
        if ((points.mean(0) + outwards.mean(0) * 10.0 - middle) ** 2).sum() < ((points.mean(0) - middle) ** 2).sum():
            outwards = -outwards
        grid = (points[:, None] + outwards[:, None] * reach[None, :, None]).astype(np.float32)
        read = [cv2.remap(field, grid[..., 0], grid[..., 1], cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE) for field in (light, colours)]
        over = read[0] - cv2.blur(read[0], (int(16.0 * PER_MM) + 1, 1))
        for third in range(3):
            rows = slice(third * STEPS // 3, (third + 1) * STEPS // 3)
            line = over[rows].mean(0)
            near = np.abs(reach) <= 6.0 * PER_MM
            darkest = reach[near][np.argmin(cv2.blur(line[None, near], (5, 1))[0])]
            colour = read[1][rows].mean(0)
            told = [np.array([np.interp(darkest + d * PER_MM, reach, colour[:, c]) for c in range(3)]) for d in (0.0, -6.0, -5.0, 5.0, 6.0, 7.0)]
            out.append(np.r_[np.interp(darkest + np.array(ACROSS) * PER_MM, reach, line), darkest / PER_MM, told[0] - np.mean(told[1:], 0)])
    return np.array(out).reshape(2, 3, -1)


def told(name, jobs):
    with Pool(min(6, os.cpu_count())) as pool:
        read = np.array([r for r in pool.map(folds, jobs, chunksize=4) if r is not None])
    if len(read) == 0:
        print(f"{name:26s} none")
        return
    for third, where in enumerate(THIRDS):
        rows = read[:, :, third].reshape(-1, read.shape[-1])
        mean = rows.mean(0)
        red, green, blue = mean[-3:]
        print(f"{name if third == 0 else '':26s} {str(len(read)) if third == 0 else '':>4s} {where:7s}" + " ".join(f"{v:+.2f}" for v in mean[:len(ACROSS)])
              + f"   {np.median(rows[:, len(ACROSS)]):+4.1f}   {red / green:4.2f} {blue / green:4.2f}")


def photos(landmarks, labels):
    """(name, jobs) of each group of FFHQ's."""
    kept, traits = ({name: file[name] for name in file.files} for file in (np.load(path) for path in (landmarks, labels)))
    points, scores, names = kept["points"], kept["scores"], [str(n) for n in kept["blendshape_names"]]
    if points[:, :, 0].max() < 3.0:
        points = points * [1024.0, 1024.0, 1.0]
    place = {name: k for k, name in enumerate(traits["ids"])}
    row = np.array([place.get(os.path.splitext(os.path.basename(str(path)))[0], -1) for path in kept["paths"]])
    turned = np.degrees(np.arctan2(kept["matrices"][:, 0, 2], kept["matrices"][:, 2, 2]))
    nods = np.degrees(np.arcsin(np.clip(-kept["matrices"][:, 1, 2], -1.0, 1.0)))
    usable = (row >= 0) & (np.abs(turned) < 10.0) & (np.abs(nods) < 12.0) & (traits["groups"][row, 0] > 0.5)
    male, years = traits["y"][row, 0] > 0.5, traits["y"][row, 1]
    smile = (scores[:, names.index("mouthSmileLeft")] + scores[:, names.index("mouthSmileRight")]) / 2.0
    gap = (points[:, 14, 1] - points[:, 13, 1]) * EYES_APART_MM / np.hypot(*(points[:, 263, :2] - points[:, 33, :2]).T)
    how = {"at rest": (smile < 0.12) & (gap < 1.0), "lips shut": (smile >= 0.4) & (smile < 0.8) & (gap < 1.0), "on the teeth": (smile >= 0.8) & (gap > 4.0)}
    for youngest, oldest in ((18, 27), (48, 62)):
        for sex, those in (("women", ~male), ("men", male)):
            for name, smiling in how.items():
                found = np.where(usable & those & (years >= youngest) & (years < oldest) & smiling)[0]
                found = np.random.default_rng(6).permutation(found)[:ASKED]
                yield f"{sex} {youngest}-{oldest}, {name}", [(str(kept["paths"][k]), points[k, :, :2].astype(np.float64)) for k in found]


def pictures(pattern, model):
    import mediapipe as mp
    from mediapipe.tasks import python as tasks
    from mediapipe.tasks.python import vision

    reader = vision.FaceLandmarker.create_from_options(vision.FaceLandmarkerOptions(base_options=tasks.BaseOptions(model_asset_path=model)))
    jobs = []
    for path in sorted(p for one in pattern.split(",") for p in glob.glob(os.path.expanduser(one))):
        picture = cv2.imread(path)
        seen = reader.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=picture[:, :, ::-1].copy()))
        if seen.face_landmarks:
            jobs.append((path, np.array([[p.x * picture.shape[1], p.y * picture.shape[0]] for p in seen.face_landmarks[0]])))
    return jobs


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    cv2.setNumThreads(1)
    print(f"{'mm from the darkest line, from the mouth out':39s}" + " ".join(f"{d:+5.1f}" for d in ACROSS).replace(".25", ".2") + "   lies   red  blue (/ green)")
    for name, jobs in photos(sys.argv[1], sys.argv[2]):
        told(name, jobs)
    for one in sys.argv[4:]:
        name, pattern = one.split("=", 1)
        told(name, pictures(pattern, sys.argv[3]))


if __name__ == "__main__":
    main()
