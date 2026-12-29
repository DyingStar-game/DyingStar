"""Fine features no slider moved alone, as shape keys of the character bank: the eyebrows' height, how far the
eyelids open, the nose's width, how high the eyebrows' tails are.

Random faces spread about as much as real ones in the skull's proportions and half as much in the fine features
(variety_measure.py): the bank's 50 FLAME directions do not carry those, and no creator slider moved the brows' height
(Eyes_EyebrowsDroop tilts them), the lids' opening (Eye_Size moves the whole eye) or the nose's width at its wings
(Nose_NasalBone_AnteriorNasalAperature moves the nostrils' front) without something else. The bank has the shapes:
the model's expression keys (FACS_*), that raise a brow, open a lid or flare a nostril. The first three are mixes of
those, both sides of the face together, cut down to the head (the model's expression keys also carry ~1 mm of noise
on the arms) and without the eyeballs. The last one is ours (tail()): the skin about a brow's outer half slides along
itself, hairs and all, and the face keeps its shape:

  Eyes_EyebrowsHeight   brows raised, minus brows lowered              7.0 mm at a slider's end
  Eyes_EyelidsOpening   upper lids up, minus eyes closed (a part)      2.3 mm
  Nose_Width            nostrils flared, minus pinched, sideways only  4.1 mm a side
  Eyes_EyebrowsTail     the skin of the brow's tail, up               11.5 mm where it goes the furthest

A slider's end (its gain) is set by eye on photo_pairs.tscn --mods sweeps, so that both ends stay faces one meets:
about 2.5 to 3 deviations of real faces by anthropometry's orders of magnitude. MediaPipe's landmarks read the brows'
move nearly whole on our renders but a third of the lids' and a sixth of the nose's (landmarks.py on the sweeps,
against variety_measure.py's photo spreads), so they are no gauge for the lids and the nose.

A brow's tail is the part people differ the most by, and that comes down with the years: followed hair by hair on 3 100
FFHQ photos, it is 2.5 mm lower or higher from one person to the next at 22 mm out from the pupil, and 1.5 to 3 mm
lower at 60 than at 25 (2026-12-27). Every other slider of the brows leaves it where it is, and the characters made
from photos had flat brows.

CharacterAppearance.LID_OPENING_ROOM is what the lid key is of the bank's closed-eyes key (a blink closes the rest):
measure it again after changing that key's mix or gain (test_human_bank.gd checks it).

Writes them into the bank (each in place of the one it had), appends their sliders to the catalogue (bank and
runtime, append-only) and their names to tools/localization/localisation.csv.

    python3 -I feature_keys.py build/character/human_bank.npz <project root> [the keys to make, all of them without]
    # then pack the bank (tools/character/human_bank/pack_human_bank.tscn)
"""
import csv
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "flame"))  # transfer_flame: the bank's target encoding

EYE = (0.0335, 1.6346)  # m: the middle of the left eye on the base head (x, y)
# The brow's tail (tail()). How far the skin goes at places out from the eye's middle (mm on the base head), over what it does
# where the brow has turned down: as those of FFHQ's brows that are lower or higher there than others are along the rest of them.
TAIL_AT = (4.0, 9.0, 13.0, 17.0, 19.5, 21.5, 24.0, 26.0, 28.0, 30.0, 35.0, 39.0, 43.0, 47.0, 52.0)
TAIL_MOVES = (0.0, 0.12, 0.29, 0.53, 0.67, 0.83, 1.0, 1.13, 1.2, 1.22, 1.15, 0.9, 0.55, 0.2, 0.0)
# How high the brows' middle is over the eye's there (mm), and how far over it and under it the skin goes along: all of it within
# TAIL_WHOLE of that line, less and less up to TAIL_OVER, and down to TAIL_UNDER, less by the lids than past the eye's corner.
TAIL_LINE = (19.5, 19.7, 19.1, 18.3, 17.4, 16.6, 15.3, 14.3, 13.4, 12.4, 10.0, 8.2, 6.6, 5.2, 4.0)
TAIL_WHOLE = 4.0
TAIL_OVER = 30.0
TAIL_UNDER = ((10.0, 12.0), (22.0, 30.0))  # (mm out, how far under)
HEAD_FROM = 1.50  # m: the model's expression keys are kept above this height only (the neck's base)
EYEBALLS = ("Iris", "Pupil", "Sclera_Cornea")  # zones a key never moves
# Per key: its tab, its English and French names, the expression keys it mixes (name, weight), the axes kept (x, y, z)
# and the mix's gain (weight 1, a slider's end: see above).
KEYS = {
    "Eyes_EyebrowsHeight": {
        "tab": "eyes", "en": "Eyebrows: height", "fr": "Sourcils : hauteur",
        "mix": (("FACS_Eyebrows_Raised_Left", 0.5), ("FACS_Eyebrows_Raised_Right", 0.5),
                ("FACS_Eyebrows_Lower_Left", -0.5), ("FACS_Eyebrows_Lower_Right", -0.5)),
        "axes": (1.0, 1.0, 1.0), "gain": 0.85},
    "Eyes_EyelidsOpening": {
        "tab": "eyes", "en": "Eyelids: opening", "fr": "Paupières : ouverture",
        "mix": (("FACS_Upper_Eyelid_Up", 0.5), ("FACS_Eyes_Closed_Left", -0.17), ("FACS_Eyes_Closed_Right", -0.17)),
        "axes": (1.0, 1.0, 1.0), "gain": 0.75},
    "Nose_Width": {
        "tab": "nose", "en": "Nose: width of the wings", "fr": "Nez : largeur des ailes",
        "mix": (("FACS_Nostrils_Dilated", 0.5), ("FACS_Nostrils_Compressed", -0.5)),
        "axes": (1.0, 0.0, 0.0), "gain": 1.0},
    "Eyes_EyebrowsTail": {"tab": "eyes", "en": "Eyebrows: tail", "fr": "Sourcils : queue", "slide": 0.0095},
}
CATALOGUE_REL = "assets/_universe/characters/human/human_catalogue.json"
LABELS_REL = "tools/localization/localisation.csv"


def fades(x):
    """1 down to 0 as x goes from 0 to 1, evenly at both ends."""
    x = np.clip(x, 0.0, 1.0)
    return 0.5 + 0.5 * np.cos(np.pi * x)


def tail(base, normals, far):
    """(n, 3) m: the skin of the brows' tails up along itself, by `far` (m) where TAIL_MOVES is 1."""
    out = (np.abs(base[:, 0]) - EYE[0]) * 1000.0
    over = (base[:, 1] - EYE[1]) * 1000.0 - np.interp(out, TAIL_AT, TAIL_LINE)
    under = np.interp(out, *zip(*TAIL_UNDER))
    share = np.interp(out, TAIL_AT, TAIL_MOVES) * np.where(over > 0.0, fades((over - TAIL_WHOLE) / (TAIL_OVER - TAIL_WHOLE)),
                                                          fades((-over - TAIL_WHOLE) / (under - TAIL_WHOLE)))
    share[base[:, 2] < 0.0] = 0.0  # (behind the temples)
    way = np.array([0.0, 1.0, 0.0]) - normals * normals[:, 1:2]
    way /= np.maximum(np.linalg.norm(way, axis=1, keepdims=True), 1e-9)
    return way * (share * far)[:, None]


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sys.path.insert(0, os.path.join(HERE, "..", "hair_groom"))
    from groom import Head
    from transfer_flame import encode, read_targets, write_targets
    bank_path, root = sys.argv[1], sys.argv[2]
    keys = {key: spec for key, spec in KEYS.items() if len(sys.argv) == 3 or key in sys.argv[3:]}
    bank = dict(np.load(bank_path, allow_pickle=True))
    base = bank["base"].astype(np.float64)
    zones = [str(z) for z in bank["zone_names"]]
    vptr = bank["zone_vertex_ptr"]
    still = np.zeros(len(base), dtype=bool)
    for zone in EYEBALLS:
        at = zones.index(zone)
        still[np.unique(bank["body_vertex"][vptr[at]:vptr[at + 1]])] = True
    still |= base[:, 1] < HEAD_FROM
    known = {t[0]: t for t in read_targets(bank)}
    targets = [t for t in read_targets(bank) if t[0] not in keys]
    for key, spec in keys.items():
        delta = np.zeros_like(base)
        if "slide" in spec:
            delta = tail(base, Head(bank).normals, spec["slide"])
        else:
            for name, weight in spec["mix"]:
                _name, idx, q, scale = known[name]
                delta[idx] += q.astype(np.float64) * scale * weight
            delta *= np.array(spec["axes"]) * spec["gain"]
        delta[still] = 0.0
        targets.append((key, *encode(delta)))
        size = np.linalg.norm(delta, axis=1)
        print(f"{key}: {size.max() * 1000:.2f} mm at most, {int((size > 1e-5).sum())} vertices moved")
    write_targets(bank, targets)
    catalogue = json.loads(str(bank["catalogue_json"]))
    listed = {c["key"] for c in catalogue}
    for key, spec in keys.items():
        if key not in listed:
            catalogue.append({"key": key, "tab": spec["tab"], "label": "%%CHAR_MOD_" + key.upper(), "unipolar": False,
                              "signed": True, "negative": [], "positive": [key]})
    bank["catalogue_json"] = np.array(json.dumps(catalogue))
    np.savez_compressed(bank_path, **bank)
    runtime_path = os.path.join(root, CATALOGUE_REL)
    runtime = json.load(open(runtime_path))
    listed = {m["key"] for m in runtime["modifiers"]}
    for key, spec in keys.items():
        if key not in listed:
            runtime["modifiers"].append({"key": key, "tab": spec["tab"], "label": "%%CHAR_MOD_" + key.upper(),
                                         "unipolar": False})
    with open(runtime_path, "w") as f:
        f.write(json.dumps(runtime, indent=1) + "\n")
    labels_path = os.path.join(root, LABELS_REL)
    text = open(labels_path, encoding="utf-8").read()
    columns = len(next(csv.reader([text.split("\n", 1)[0]])))
    with open(labels_path, "a", encoding="utf-8", newline="") as f:
        if not text.endswith("\n"):
            f.write("\n")
        writer = csv.writer(f, lineterminator="\n")
        for key, spec in keys.items():
            label = "%%CHAR_MOD_" + key.upper()
            if label + "," not in text:
                writer.writerow([label, spec["en"], spec["fr"]] + [""] * (columns - 3))
    print(f"{len(keys)} feature keys in {bank_path}; catalogue {len(runtime['modifiers'])} sliders")


if __name__ == "__main__":
    main()
