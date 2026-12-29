#!/usr/bin/env python3
"""What hair real people wear, as the game's settings: assets/_universe/characters/human/hair_stats.json, which
CharacterAppearance.random() draws heads of hair and beards from. Aggregates only -- no photo, no person.

    python3 hair_stats.py <cuts.json> <photos.tsv> <ffhq hair.npz> <project root> [--seen=<seen.json>]
        [--brows=<brows.json,...> --who=<ethnicity.npz>]

cuts.json: the cut of our library that measures nearest each photo's hair (PhotoHair.match_cut: a woman's "cut", a man's
"cut_man"), written by measure_photos.tscn --only=hair on FFHQ adults facing the camera, then --only=cuts on its output.
(The photo-to-character reads a cut better since its network, 2026-12-25: PhotoLook. Not learnt again through it yet.)
photos.tsv: "<path>\t<female 0|1>\t<years>..." a line (ffhq-features' gender and age), as many photos per sex and
age band as wanted, heads under a hat or a scarf left out (ffhq-features' headwear and invisible hair: the reader
takes a cap for a shaven head). Heads turned past PhotoHair.SIDE_TURN are left out too: the reader matches those
against its renders turned 45 degrees, tied hair among them, which a slight turn is far from (three balding men of
twelve wore a bun). The cuts are then gathered, per sex and age band, into a few families -- a typical cut and how
often it is worn.

A photo from the front cannot tell hair tied back from a short cut, and the reader gives it the short one. seen.json
names the photos looked at by eye ({"<photo's base name>": "ponytail" | "bun" | "covered"}): one seen to wear its hair
tied takes the cut of the library's render of that tie whose front measures nearest its own (hair_library.json), its
long hair with it; one seen covered (a hat the labels missed) is left out. Without the file nobody's hair is tied.

Shaven heads (the reader's "shaven") are left out: baldness comes with the beards, from ffhq-features' facialHair and
bald scores, read as before from hair_measure.py's hair.npz of FFHQ's adults. For the same reason a cut's receding
hairline and bald crown are kept no further than MILD_BALDNESS: CharacterAppearance draws the balding heads from
those rates on top of the cut, and with the reader's own (a hairline past 0.3 for 4, 17, 26 and 39 % of the men by
age band, about what the rates say) they were counted twice -- 57 % of random men of 45 to 60 receded past 0.5.
"""
import json
import os
import sys

import numpy as np
from scipy.cluster.vq import kmeans2

OUT_REL = "assets/_universe/characters/human/hair_stats.json"
LIBRARY_REL = "assets/_universe/characters/human/hair_library.json"
CREDIT = ("NVIDIA - Flickr-Faces-HQ (FFHQ) - https://github.com/NVlabs/ffhq-dataset - CC BY-NC-SA 4.0\n"
          "Brno University of Technology (DCGM) - FFHQ features - https://github.com/DCGM/ffhq-features-dataset - CC BY-NC-SA 4.0\n"
          "Kärkkäinen & Joo - FairFace - https://github.com/joojs/fairface - CC BY 4.0\n")
CUT_FIELDS = ("length", "sides", "volume", "curl", "density", "fringe", "recession", "crown_bald", "low_line")
CUT_BYTES = (0, 1, 2, 3, 4, 5, 6, 7, 10)  # each field's byte in HairCut.to_bytes
PART_BYTE, TIE_BYTE = 8, 9
PARTS, TIES = 7, 3  # HairCut.Part, HairCut.Tie (no top bun: nothing tells one)
TIE_NAMES = {"ponytail": 1, "bun": 2}
AGE_BANDS = ((18, 30), (30, 45), (45, 60), (60, 120))
FAMILIES = 8
SIDE_TURN = 0.2  # PhotoHair.SIDE_TURN
MILD_BALDNESS = 0.25  # under what CharacterAppearance._draw_beard gives a balding head (0.3)
BALDNESS_FIELDS = (CUT_FIELDS.index("recession"), CUT_FIELDS.index("crown_bald"))
BROW_STYLES = 12  # the catalogue's eyebrows
# FacePopulation's groups of origins, by FairFace's (White, Black, Latino, East Asian, Southeast Asian, Indian, Middle Eastern).
BROW_ORIGINS = {"African": [1], "East Asian": [3, 4], "European": [0], "Hispanic": [2], "Middle Eastern": [6], "South Asian": [5]}
BROWS_SURE = (0.6, 0.9)  # how sure FairFace is of the origin and of the sex
BROWS_AGES = np.array([1.5, 6, 15, 25, 35, 45, 55, 65, 75])  # the middles of its age bands
BROWS_YOUNG = 45
BROWS_HELD = 30
# PhotoHair.FEATURES: the measures a match compares, and how much each counts.
FEATURES = {"amount": 1.0, "crown": 1.0, "forehead": 1.5, "fringe": 1.5, "temples": 1.0, "below_chin": 1.5, "width": 1.0}


def columns(npz):
    names = [str(c) for c in npz["columns"]]
    rows = npz["rows"]
    return {n: rows[:, k] for k, n in enumerate(names)}


def settings(raw):
    """A cut's bytes as the statistics' fields, its part and its tie."""
    values = [raw[b] / 255.0 for b in CUT_BYTES]
    for k in BALDNESS_FIELDS:
        values[k] = min(values[k], MILD_BALDNESS)
    return values + [raw[PART_BYTE], min(raw[TIE_BYTE], TIES - 1)]


def nearest_tied(library, shape, tie):
    """The cut of the library's render tied as [tie] whose front view measures nearest [shape] (PhotoHair's distance)."""
    best, best_d = None, np.inf
    for entry in library["cuts"]:
        raw = bytes.fromhex(entry["cut"])
        view = entry["views"].get("0")
        if raw[TIE_BYTE] != tie or not view:
            continue
        d = sum(w * ((float(shape.get(k, -1.0)) - float(view.get(k, -1.0))) / max(float(library["spread"].get(k, 1.0)), 1e-3)) ** 2
                for k, w in FEATURES.items())
        if d < best_d:
            best, best_d = raw, d
    return best


def brows(measures, who):
    """How often each eyebrow style of the catalogue is worn (measure_photos.tscn --only=brows on FFHQ's neutral front photos: each
    counts for all the styles it may be, "styles"): per sex, by age, and how many times more or less often by origin than by all under
    BROWS_YOUNG -- held to 1 where few photos tell (as if BROWS_HELD more were like everybody's). Origins, sexes and ages
    are FairFace's (ethnicity.py), sure ones only."""
    told = np.load(who, allow_pickle=True)
    at = {str(p): k for k, p in enumerate(told["paths"])}
    groups, sexes, ages = told["groups"], told["sexes"], told["ages"]
    rows = []
    for m in measures:
        k = at.get(m["path"], -1)
        if k < 0 or not m["brows"] or min(m["brows"].get(s, -1.0) for s in ("head", "body", "tail")) < 0:
            continue
        years = float(ages[k] @ BROWS_AGES / ages[k].sum())
        if groups[k].max() >= BROWS_SURE[0] and sexes[k].max() >= BROWS_SURE[1] and years >= AGE_BANDS[0][0]:
            female = bool(sexes[k].argmax() == 1)
            rows.append((female, years, int(groups[k].argmax()), m["female" if female else "male"]["styles"]))
    female, years, group, styles = (np.array(c) for c in zip(*rows))
    out = {}
    for name, sex in (("female", True), ("male", False)):
        def count(sel):
            return styles[(female == sex) & sel].reshape(-1, BROW_STYLES).sum(0)
        by_age = [count((years >= lo) & (years < hi)) + 0.5 for lo, hi in AGE_BANDS]
        young = years < BROWS_YOUNG
        everybody = (count(young) + 0.5) / (count(young) + 0.5).sum()
        by_origin = {}
        for origin, of in BROW_ORIGINS.items():
            n = count(young & np.isin(group, of))
            by_origin[origin] = [round(float(v), 2) for v in (n + BROWS_HELD * everybody) / (n.sum() + BROWS_HELD) / everybody]
            print(f"brows, {name}, {origin}: {int(n.sum())} photos, {by_origin[origin]}")
        out[name] = {"by_age": [[round(float(v), 3) for v in n / n.sum()] for n in by_age], "by_origin": by_origin}
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    options = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--") and "=" in a)
    heads = json.load(open(args[0]))
    root = args[3]
    library = json.load(open(os.path.join(root, LIBRARY_REL)))
    seen = json.load(open(options["seen"])) if "seen" in options else {}
    who = {}
    for line in open(args[1]):
        cells = line.rstrip("\n").split("\t")
        if len(cells) >= 3:
            who[os.path.basename(cells[0]).split(".")[0]] = (int(cells[1]), float(cells[2]))
    est, female, age = [], [], []
    shaven = seen_tied = covered = turned = 0
    for head in heads:
        name = os.path.basename(head["path"]).split(".")[0]
        if name not in who:
            continue
        key = "cut" if who[name][0] == 1 else "cut_man"
        raw = bytes.fromhex(head[key]) if key in head else None
        if seen.get(name) == "covered":
            covered += 1
            continue
        if abs(float(head["hair_shape"].get("turn", 0.0))) >= SIDE_TURN:
            turned += 1
            continue
        if name in seen:
            raw = nearest_tied(library, head["hair_shape"], TIE_NAMES[seen[name]]) or raw
            seen_tied += 1
        elif head.get("shaven") or raw is None:
            shaven += 1
            continue
        est.append(settings(raw))
        female.append(who[name][0])
        age.append(who[name][1])
    est, female, age = np.array(est), np.array(female), np.array(age)
    nf = len(CUT_FIELDS)
    print(f"{len(est)} heads of hair ({seen_tied} seen tied by eye), {shaven} shaven heads left to the baldness rates, "
          f"{covered} covered and {turned} turned ones left out")
    out = {"_doc": "Generated by tools/character/face_survey/hair_stats.py from FFHQ's adults (aggregates only): per "
                   "sex and age band, families of heads of hair (HairCut settings) and how often each is worn; beard "
                   "and baldness rates. Never edit by hand.",
           "fields": list(CUT_FIELDS), "age_bands": [list(b) for b in AGE_BANDS], "hair": {}, "beard": {}}
    rng = np.random.default_rng(5)
    for sex, name in ((0, "male"), (1, "female")):
        out["hair"][name] = []
        for lo, hi in AGE_BANDS:
            sel = (female == sex) & (age >= lo) & (age < hi)
            if sel.sum() < FAMILIES * 4:
                out["hair"][name].append([])
                continue
            centres, label = kmeans2(est[sel][:, :nf], FAMILIES, seed=int(rng.integers(1 << 30)), minit="++")
            families = []
            for k in range(FAMILIES):
                m = label == k
                if m.sum() == 0:
                    continue
                parts = np.bincount(est[sel][m][:, nf].astype(int), minlength=PARTS)
                ties = np.bincount(est[sel][m][:, nf + 1].astype(int), minlength=TIES)
                families.append({"weight": round(float(m.mean()), 3),
                                 "cut": [round(float(v), 3) for v in centres[k]],
                                 "spread": [round(float(v), 3) for v in est[sel][m][:, :nf].std(0)],
                                 "part": [round(float(v), 3) for v in parts / parts.sum()],
                                 "tie": [round(float(v), 3) for v in ties / ties.sum()]})
            out["hair"][name].append(families)
            print(f"{name} {lo}-{hi}: {sel.sum()} photos, families "
                  + ", ".join(f"{f['weight']:.2f} L{f['cut'][0]:.2f} C{f['cut'][3]:.2f} T{1.0 - f['tie'][0]:.2f}" for f in families))
    # Beards (men) and baldness by age, from ffhq-features over all the men (any pose).
    real = columns(np.load(args[2]))
    m_all = real["male"] == 1.0
    for lo, hi in AGE_BANDS:
        sel = m_all & (real["age"] >= lo) & (real["age"] < hi)
        b, mo, sb, bald = real["beard"][sel], real["moustache"][sel], real["sideburns"][sel], real["bald"][sel]
        out["beard"][f"{lo}-{hi}"] = {"beard": round(float(np.nanmean(b > 0.5)), 3),
                                      "moustache_only": round(float(np.nanmean((mo > 0.5) & (b <= 0.5))), 3),
                                      "stubble": round(float(np.nanmean((b > 0.2) & (b <= 0.5))), 3),
                                      "sideburns": round(float(np.nanmean(sb > 0.5)), 3), "bald": round(float(np.nanmean(bald > 0.5)), 3),
                                      "balding": round(float(np.nanmean((bald > 0.2) & (bald <= 0.5))), 3)}
        print(f"men {lo}-{hi}: {out['beard'][f'{lo}-{hi}']}")
    if "brows" in options:
        out["brows"] = brows([m for path in options["brows"].split(",") for m in json.load(open(path))], options["who"])
    else:  # as they were
        kept = os.path.join(root, OUT_REL)
        out["brows"] = json.load(open(kept)).get("brows", {}) if os.path.exists(kept) else {}
    json.dump(out, open(os.path.join(root, OUT_REL), "w"), indent=1)
    open(os.path.join(root, os.path.splitext(OUT_REL)[0] + ".txt"), "w").write(CREDIT)
    print(f"-> {OUT_REL}")


if __name__ == "__main__":
    sys.exit(main())
