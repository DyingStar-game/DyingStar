#!/usr/bin/env python3
"""What hair real people wear, as the game's settings: assets/_universe/characters/human/hair_stats.json, which
CharacterAppearance.random() draws heads of hair and beards from. Aggregates only -- no photo, no person.

    python3 hair_stats.py <cuts.json> <photos.tsv> <ffhq hair.npz> <project root> [--seen=<seen.json>]

cuts.json: the cut the game's own reader gives each photo (PhotoHair.match_cut, as the creator's "From photos": a
woman's "cut", a man's "cut_man"), written by measure_photos.tscn --only=hair on FFHQ adults facing the camera, then --only=cuts on its output.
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
          "Brno University of Technology (DCGM) - FFHQ features - https://github.com/DCGM/ffhq-features-dataset - CC BY-NC-SA 4.0\n")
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
        out["beard"][f"{lo}-{hi}"] = {"beard": round(float(np.nanmean(b > 0.5)), 3), "moustache_only": round(float(np.nanmean((mo > 0.5) & (b <= 0.5))), 3),
                                      "stubble": round(float(np.nanmean((b > 0.2) & (b <= 0.5))), 3),
                                      "sideburns": round(float(np.nanmean(sb > 0.5)), 3), "bald": round(float(np.nanmean(bald > 0.5)), 3),
                                      "balding": round(float(np.nanmean((bald > 0.2) & (bald <= 0.5))), 3)}
        print(f"men {lo}-{hi}: {out['beard'][f'{lo}-{hi}']}")
    json.dump(out, open(os.path.join(root, OUT_REL), "w"), indent=1)
    open(os.path.join(root, os.path.splitext(OUT_REL)[0] + ".txt"), "w").write(CREDIT)
    print(f"-> {OUT_REL}")


if __name__ == "__main__":
    sys.exit(main())
