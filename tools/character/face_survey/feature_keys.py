"""Three fine features no slider moved alone, as shape keys of the character bank: the eyebrows' height, how far the
eyelids open, the nose's width.

Random faces spread about as much as real ones in the skull's proportions and half as much in the fine features
(variety_measure.py): the bank's 50 FLAME directions do not carry those, and no creator slider moved the brows' height
(Eyes_EyebrowsDroop tilts them), the lids' opening (Eye_Size moves the whole eye) or the nose's width at its wings
(Nose_NasalBone_AnteriorNasalAperature moves the nostrils' front) without something else. The bank has the shapes:
the model's expression keys (FACS_*), that raise a brow, open a lid or flare a nostril. Each new key is a mix of
those, both sides of the face together, cut down to the head (the model's expression keys also carry ~1 mm of noise
on the arms) and without the eyeballs:

  Eyes_EyebrowsHeight   brows raised, minus brows lowered              7.0 mm at a slider's end
  Eyes_EyelidsOpening   upper lids up, minus eyes closed (a part)      2.3 mm
  Nose_Width            nostrils flared, minus pinched, sideways only  4.1 mm a side

A slider's end (its gain) is set by eye on photo_pairs.tscn --mods sweeps, so that both ends stay faces one meets:
about 2.5 to 3 deviations of real faces by anthropometry's orders of magnitude. MediaPipe's landmarks read the brows'
move nearly whole on our renders but a third of the lids' and a sixth of the nose's (landmarks.py on the sweeps,
against variety_measure.py's photo spreads), so they are no gauge for the last two.

CharacterAppearance.LID_OPENING_ROOM is what the lid key is of the bank's closed-eyes key (a blink closes the rest):
measure it again after changing that key's mix or gain (test_human_bank.gd checks it).

Writes them into the bank (a run replaces the previous run's), appends their sliders to the catalogue (bank and
runtime, append-only) and their names to tools/localization/localisation.csv.

    python3 -I feature_keys.py build/character/human_bank.npz <project root>
    # then pack the bank (tools/character/human_bank/pack_human_bank.tscn)
"""
import csv
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "flame"))  # transfer_flame: the bank's target encoding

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
}
CATALOGUE_REL = "assets/_universe/characters/human/human_catalogue.json"
LABELS_REL = "tools/localization/localisation.csv"


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    from transfer_flame import encode, read_targets, write_targets
    bank_path, root = sys.argv[1], sys.argv[2]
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
    targets = [t for t in read_targets(bank) if t[0] not in KEYS]
    for key, spec in KEYS.items():
        delta = np.zeros_like(base)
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
    for key, spec in KEYS.items():
        if key not in listed:
            catalogue.append({"key": key, "tab": spec["tab"], "label": "%%CHAR_MOD_" + key.upper(), "unipolar": False,
                              "signed": True, "negative": [], "positive": [key]})
    bank["catalogue_json"] = np.array(json.dumps(catalogue))
    np.savez_compressed(bank_path, **bank)
    runtime_path = os.path.join(root, CATALOGUE_REL)
    runtime = json.load(open(runtime_path))
    listed = {m["key"] for m in runtime["modifiers"]}
    for key, spec in KEYS.items():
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
        for key, spec in KEYS.items():
            label = "%%CHAR_MOD_" + key.upper()
            if label + "," not in text:
                writer.writerow([label, spec["en"], spec["fr"]] + [""] * (columns - 3))
    print(f"{len(KEYS)} feature keys in {bank_path}; catalogue {len(runtime['modifiers'])} sliders")


if __name__ == "__main__":
    main()
