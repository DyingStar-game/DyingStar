#!/usr/bin/env python3
"""What a pair of glasses does to what the game reads of a photo, and the constants that put it right.

    python glasses_law.py photos <numbers.txt>                                            # (then fetch_adults.py --keep, landmarks.py)
    ONNX glasses_law.py read <glasses_lm.npz> <features/json> <labels.npz> <FFHQ dir> <read.npz>
    python glasses_law.py law <read.npz> [<measures.json>...]                             # measure_photos.tscn's, of the same photos

Every other reading of this survey leaves people with glasses out (keep.txt), and so does what the game's networks learnt from: nobody had
been tried with a pair on until 2026-12-29. Through the glass hardly a line about the eyes is found, so that people of 50 to 60 were given
the wrinkles usual at 30; what the lenses send back made the eyes of one Black or Indian person in three blue; half the made-up eyes were
read as bare, and the skin as a little darker.

photos: 500 of FFHQ's people with glasses and 60 with sunglasses, women and men, of all ages (glasses_told.json's "photos"). read: what the
networks give of them and of as many people without glasses, each of the sex, the age and the smile of one of them.
law: prints PhotoLines' GLASSES_LAW and GLASSES_FOREHEAD, PhotoMakeup's GLASSES_TAKE, PhotoLook's TONE_BEHIND_GLASSES, and how the eyes'
families come out for PhotoAppearance's EYE_FAMILY_SURE and EYE_BEHIND_GLASSES. FFHQ's features are wrong about glasses for one person in
fifty: glasses_told.json has those put right by eye ("worn", "bare"), the make-up of 65 women seen through theirs ("eyes": made up, a line,
a full one, one under the eye, a shadow; ? where it cannot be told) and the irises of 54 White people ("irises": n brown, h hazel or green,
b blue or grey; two letters where either would do).

Not put right, for it does not show: glasses move the shape read by 0.5 mm on the whole (the nose's tip by 1.1) and the landmarks by 0.2.
"""
import json
import os
import re
import sys
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.join(HERE, "../../../scenes/_universe/characters/human")
MODELS = os.path.join(HERE, "../../../assets/_universe/characters/human/face_models")
AGES = (18, 30, 40, 50, 60, 90)
ZONES = ("forehead", "between the brows", "crow's feet", "under the eyes", "nose to mouth", "cheeks", "lips and chin", "mouth to jaw")
ZONE_OF = (0, 1, 2, 3, 4, 5, 6, 8)  # PhotoLines.ZONES
HIDDEN = (1, 2, 3)  # PhotoLines.GLASSES_HIDE
OUTPUTS, COLOURS_AT, TONE = 22, 22, 3  # PhotoTraits', PhotoLook's, the skin's tone among its COLOURS
# The odds from which PhotoMakeup draws: made up, the three steps of the line, the two under the eye.
DRAWN_FROM = (0.5, 0.75, 0.5, 0.35, 0.45, 0.4)


def odds(x):
    return 1 / (1 + np.exp(-x))


def logit(p):
    return np.log(p / (1 - p))


def constant(name, script):
    """The numbers of a constant of one of the game's scripts, in a row."""
    code = open(os.path.join(GAME, script), encoding="utf-8").read()
    value = re.search(r"const %s\b[^=]*= (.*?)\n(?:[a-z#]|\n)" % name, code, re.S).group(1)
    return np.array([float(x) for x in re.findall(r"(?<![\w.])-?\d+\.\d+", value)])


def features(folder, n):
    """The years, whether a woman, how much of a smile and which glasses (1, sunglasses: 2) FFHQ's features give the photo [n]."""
    a = json.load(open(os.path.join(folder, "%05d.json" % n)))[0]["faceAttributes"]
    return a["age"], a["gender"] == "female", a["smile"], 1 if a["glasses"] == "ReadingGlasses" else 2


def told_by_eye():
    return json.load(open(os.path.join(HERE, "glasses_told.json")))


def photos(out):
    numbers = [n for row in told_by_eye()["photos"] for n in row.split()]
    open(out, "w").write("\n".join(numbers) + "\n")
    print(len(numbers), "photos")


def shown(job):
    """What the networks see of a photo: the face laid upright, its pair of eyes, the photo's own network's crop."""
    import cv2

    import lines_stats
    import look_crops
    import makeup_read

    cv2.setNumThreads(1)
    path, points = job
    picture = cv2.imread(path)[:, :, ::-1].copy()
    at = (points[:, :2] * (picture.shape[1], picture.shape[0])).astype(np.float32)
    whole = look_crops.crop((0, path, np.array(points, np.float64)))[1]
    return [x.astype(np.float32).transpose(2, 0, 1) / 255 for x in (lines_stats.laid(picture, at)[0], makeup_read.eyes(picture, at), whole)]


def beside(people, points, labels):
    """For each of [people] one of labels.npz of their sex and age, whose mouth is as wide: rows of it."""
    y, marks = labels["y"], labels["points"]
    apart = np.abs(marks[:, 468, 0] - marks[:, 473, 0])
    turned = np.abs((marks[:, 468, 0] + marks[:, 473, 0]) / 2 - marks[:, 1, 0]) / np.maximum(apart, 1e-6)
    free = (turned < 0.25) & (y[:, 17] < 1.5) & (y[:, 15] < 0.5)
    rng, out = np.random.default_rng(5), []
    for one, at in zip(people, points):
        near = np.nonzero(free & ((y[:, 0] < 0.5) == one[2]) & (np.abs(y[:, 1] - one[1]) <= 2))[0]
        if len(near):
            some = rng.choice(near, min(20, len(near)), replace=False)
            wide = np.abs(marks[some, 61, 0] - marks[some, 291, 0]) / apart[some]
            row = some[np.argmin(np.abs(wide - abs(at[61, 0] - at[291, 0]) / abs(at[468, 0] - at[473, 0])))]
            free[row] = False
            out.append(row)
    return out


def read(glasses, folder, labels, pictures, out):
    import onnxruntime

    seen, rows, jobs = np.load(glasses, allow_pickle=True), [], []
    for path, points in zip(seen["paths"], seen["points"]):
        n = int(os.path.basename(str(path))[:5])
        rows.append((n, *features(folder, n)))
        jobs.append((str(path), points))
    labels = {k: v for k, v in np.load(labels, allow_pickle=True).items()}
    worn = [k for k, row in enumerate(rows) if row[4] == 1]
    for row in beside([rows[k] for k in worn], [jobs[k][1] for k in worn], labels):
        n = int(labels["ids"][row])
        rows.append((n, labels["y"][row, 1], labels["y"][row, 0] < 0.5, 0.0, 0))
        jobs.append((os.path.join(pictures, "%05d/%05d.png" % (n // 1000 * 1000, n)), labels["points"][row]))
    limit = onnxruntime.SessionOptions()
    limit.intra_op_num_threads = 6
    lines, traits = (onnxruntime.InferenceSession(os.path.join(MODELS, name), limit, providers=["CPUExecutionProvider"])
                     for name in ("face_lines.onnx", "face_traits.onnx"))
    chin = np.zeros((2, *lines.get_inputs()[1].shape[1:]), np.float32) if lines.get_inputs()[1].name == "chin" else None
    told, begun = {"traits": [], "lines": [], "eyes": []}, time.time()
    with ProcessPoolExecutor(3) as pool:
        for face, eyes, whole in pool.map(shown, jobs, chunksize=8):
            # (each photo, and its mirror image, as the game reads it)
            face, eyes, whole = (np.stack([x, x[:, :, ::-1]]) for x in (face, eyes, whole))
            deep, made_up = lines.run(["lines", "eyes_told"], {"face": face, "chin": chin, "eyes": eyes})
            for name, one in (("traits", traits.run(None, {"face": whole})[0]), ("lines", deep), ("eyes", made_up)):
                told[name].append(one.mean(0))
    np.savez(out, who=np.array(rows, float), **{k: np.array(v) for k, v in told.items()})
    print("%d photos, %.0f s" % (len(jobs), time.time() - begun))


def fitted(x, y, weight=0.5):
    """A logistic regression: the weights, then what is added."""
    from scipy.optimize import minimize

    def off(p):
        t = x @ p[:-1] + p[-1]
        wrong = odds(t) - y
        return np.logaddexp(0, -t * (2 * y - 1)).sum() + weight * (p[:-1] ** 2).sum(), np.r_[x.T @ wrong + 2 * weight * p[:-1], wrong.sum()]

    return minimize(off, np.zeros(x.shape[1] + 1), jac=True, method="L-BFGS-B", options={"maxiter": 800}).x


def of_glasses(lines, kind):
    """GLASSES_LAW, and how many it finds of people it was not made with."""
    some = kind < 2
    x, y = lines[:, [2, 3, 10, 11]], (kind == 1) * 1.0
    fifth, held = np.random.default_rng(1).integers(0, 5, len(y)), np.zeros(len(y))
    for k in range(5):
        p = fitted(x[some & (fifth != k)], y[some & (fifth != k)])
        held[fifth == k] = x[fifth == k] @ p[:-1] + p[-1]
    p = fitted(x[some], y[some])
    print("GLASSES_LAW", p.round(3))
    print("  held out: %.1f %% of %d pairs found, %.1f %% of %d bare faces taken for one; sunglasses %.0f %%" % (
        100 * (held[kind == 1] > 0).mean(), (kind == 1).sum(), 100 * (held[kind == 0] > 0).mean(), (kind == 0).sum(),
        100 * (held[kind == 2] > 0).mean()))


def of_wrinkles(lines, kind, woman, years):
    """How far each zone's lines are off, and the wrinkles (PhotoLines.wrinkles_of) that come of them."""
    at = lambda name: constant("LINES_" + name, "complexion_maps.gd")[list(ZONE_OF)]
    worn = np.linspace(0, 1, 101)
    usual = {sex: np.log(at("YOUNG_" + sex)[:, None] + (at(sex) - at("YOUNG_" + sex))[:, None] * worn ** at("LATE_" + sex)[:, None])
             for sex in ("MAN", "WOMAN")}
    ages = list(zip(AGES[:-1], AGES[1:]))
    of = lambda values, who: " ".join("%5.2f" % values[who & (years >= low) & (years < high)].mean() for low, high in ages)
    over = np.array([np.mean([[lines[s & a & (kind == 1), k].mean() - lines[s & a & (kind == 0), k].mean() for s in (woman, ~woman)]
                              for a in ((years >= low) & (years < high) for low, high in ages)]) for k in range(8)])
    print("lines behind glasses, over others' of that sex and age (logarithms): " + ", ".join("%s %+.2f" % x for x in zip(ZONES, over)))
    print("GLASSES_FOREHEAD %.2f" % -over[0])

    def wrinkles(use, deeper):
        out = np.zeros(len(lines))
        for k in range(len(lines)):
            told = lines[k, :8] + deeper * (np.arange(8) == 0)
            off = ((told[:, None] - usual["WOMAN" if woman[k] else "MAN"]) / at("SPREAD")[:, None]) ** 2
            out[k] = worn[np.argmin(off[use].sum(0))]
        return out

    every, left = np.ones(8, bool), ~np.isin(np.arange(8), HIDDEN)
    print("wrinkles at " + ", ".join("%d-%d" % x for x in ages))
    for name, use, deeper, who in (("without glasses", every, 0, kind == 0), ("with, as they are told", every, 0, kind == 1),
                                   ("with, the hidden zones left out", left, 0, kind == 1), ("and the forehead put right", left, -over[0], kind == 1)):
        print("  %-34s %s" % (name, of(wrinkles(use, deeper), who)))


def of_makeup(eyes, numbers, told):
    """GLASSES_TAKE: what brings the steps drawn to as many women as wear them; and how many are then right."""
    seen = dict(one.split() for one in told)
    rows = np.array([list(numbers).index(int(n)) for n in seen])
    word = np.array(list(seen.values())).view("U1").reshape(len(seen), -1)
    for name, column, k in (("made up", 0, 0), ("a line", 1, 1), ("a full line", 2, 2), ("under the eye", 3, 4), ("a shadow", 4, 6)):
        sure = word[:, column] != "?"
        wears, given = word[sure, column] == "1", eyes[rows[sure], k]
        start = logit(DRAWN_FROM[k] if k < 6 else 0.5)
        line = "  %-14s %2d of %2d wear it; told right" % (name, wears.sum(), len(wears))
        for take in (0, 0.5, 1.0, 1.4, 1.7, 2.0):
            drawn = given + take >= start
            line += "  +%.1f: %.2f (found %.2f, false %.2f)" % (take, (drawn == wears).mean(), drawn[wears].mean(), drawn[~wears].mean())
        print(line)


def of_tone(traits, kind, woman, years):
    """TONE_BEHIND_GLASSES: the tone the photo's network reads, over that of people of the same sex, age and origins without."""
    some = kind < 2
    groups = np.exp(traits[:, 2:9] - traits[:, 2:9].max(1, keepdims=True))
    groups /= groups.sum(1, keepdims=True)
    t = (years - 35) / 15
    x = np.c_[woman, ~woman, woman * t, ~woman * t, groups[:, 1:], kind == 1][some].astype(float)
    y = traits[some, OUTPUTS + COLOURS_AT + TONE].clip(0, 1)
    b = np.linalg.lstsq(x, y, rcond=None)[0]
    print("TONE_BEHIND_GLASSES %.3f (give or take %.3f)" % (b[-1], np.sqrt((y - x @ b).var() * np.linalg.inv(x.T @ x)[-1, -1])))


def of_irises(paths, kind_of, told):
    """The families of the eyes' colours (PhotoAppearance.eye_family) as far as one iris is believed, and as likelier brown is behind glasses."""
    law = constant("EYE_FAMILY_LAW", "photo/photo_appearance.gd").reshape(3, 9)
    usual = constant("EYE_FAMILY_ODDS", "photo/photo_appearance.gd").reshape(-1, 3)
    white = constant("EYE_WHITE_LEAST", "photo/photo_appearance.gd"), constant("EYE_WHITE_MOST", "photo/photo_appearance.gd")
    light = lambda c: c @ np.array([0.2126, 0.7152, 0.0722])
    hue = lambda c: np.log(np.maximum(c[[0, 2]], 1e-4) / max(c[1], 1e-4))
    people = {}
    for one in (e for path in paths for e in json.load(open(path))):
        iris, sclera, skin = (np.array(one.get(k) or [0, 0, 0], float) for k in ("iris", "sclera", "skin"))
        groups, n = np.array(one["traits"]["groups"]), int(os.path.basename(one["path"])[:5])
        says = np.array([0.0, -99, -99])  # (too dark to have a hue, or none read: brown)
        if n in kind_of and iris.any() and sclera.any() and skin.any() and light(iris) >= 0.01:
            own = hue(skin)
            says = law @ np.r_[1, np.log(light(iris) / light(skin)), np.log(light(iris) / light(sclera)), hue(iris),
                               own + np.clip(hue(sclera) - own, *white), own]
        if n in kind_of:
            people[n] = kind_of[n], groups, np.log(usual.T @ groups), says
    family = lambda one, sure, brown: int(np.argmax(one[2] + np.maximum(one[3], one[3].max() - sure) + np.array([brown, 0, 0])))
    for name, kind, sure, brown in (("without glasses", 0, 99, 0), ("without, believed to 3", 0, 3, 0), ("with", 1, 99, 0),
                                    ("with, believed to 3", 1, 3, 0), ("and brown likelier by 1", 1, 3, 1)):
        line = "  %-26s brown / hazel / blue %%:" % name
        for title, groups in (("White", (0,)), ("Black, Indian", (1, 5)), ("East and South-East Asian", (3, 4))):
            of = [family(p, sure, brown) for p in people.values() if p[0] == kind and p[1].max() > 0.55 and p[1].argmax() in groups]
            line += "   %s %s" % (title, "/".join("%.0f" % (100 * (np.array(of) == k).mean()) for k in range(3)))
        right = [("nhb"[family(people[int(n)], sure, brown)] in letters) for n, letters in (x.split() for x in told)]
        print(line + ("   told by eye: right %d of %d" % (sum(right), len(right)) if kind else ""))


def law(path, *measures):
    z, told = np.load(path), told_by_eye()
    who, lines = z["who"], z["lines"]
    numbers, years, woman, kind = who[:, 0].astype(int), who[:, 1], who[:, 2] > 0.5, who[:, 4].astype(int)
    kind[np.isin(numbers, [int(n) for n in told["worn"]])] = 1
    kind[np.isin(numbers, [int(n) for n in told["bare"]])] = 0
    of_glasses(lines, kind)
    of_wrinkles(lines, kind, woman, years)
    print("GLASSES_TAKE, from the make-up of %d women told by eye" % len(told["eyes"]))
    of_makeup(z["eyes"], numbers, told["eyes"])
    of_tone(z["traits"], kind, woman, years)
    if measures:
        of_irises(measures, dict(zip(numbers, kind)), told["irises"])


if __name__ == "__main__":
    {"photos": photos, "read": read, "law": law}[sys.argv[1]](*sys.argv[2:])
