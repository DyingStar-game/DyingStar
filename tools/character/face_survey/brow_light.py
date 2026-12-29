"""How a photo's light changes how dark its brows look: what PhotoBrows.lit() takes off a photo.

    python brow_light.py <brows.json,...> <labels.npz>

brows.json: measure_photos.tscn's (--only=brows) of FFHQ's photos, "brows" and "hollows"; labels.npz: whose they are, as look_crops.py
writes them ("ids"; "y": a man, their years, how likely their hair is each colour...; "groups").

Brows look darker on a photo whose hollows -- the pupils, the nostrils -- are darker over its skin, and lighter where the light comes from
all sides. Prints the usual hollows (LIGHT_USUAL), the power of each (LIGHT_TELLS) that leaves the light a brow takes, as a logarithm, with
nothing to do with them any more, the sex, the age, the hair's colour and the origins held, and how deep brows then read by how dark the
hollows are, before and after.
"""
import json
import os
import sys

import numpy as np

LEAST = 2e-3  # the darkest a hollow is taken for, as PhotoBrows.lit() does
TURNS = 30


def main(paths, labels):
    who = np.load(labels, allow_pickle=True)
    place = {str(name): k for k, name in enumerate(who["ids"])}
    rows = [m for path in paths.split(",") for m in json.load(open(path))]
    rows = [m for m in rows if m["brows"] and m["brows"]["depth"] > 0.05 and m["hollows"]]
    at = [place[os.path.splitext(os.path.basename(m["path"]))[0]] for m in rows]
    y, groups = who["y"][at], who["groups"][at]
    taken = -np.log(1 - np.clip([m["brows"]["depth"] for m in rows], 0, 0.985))
    dark = np.log(np.clip([m["hollows"] for m in rows], LEAST, None))
    usual = np.median(dark, 0)
    dark -= usual
    person = np.c_[np.ones(len(y)), y[:, 0], y[:, 1] / 30, (y[:, 1] / 60) ** 2, y[:, 4:10], groups[:, 1:]]
    known = np.linalg.pinv(np.c_[person, dark])
    powers = np.zeros(2)
    for _ in range(TURNS):
        lit = taken * np.exp(dark @ powers)
        powers -= (known @ lit)[-2:] / lit.mean()
    lit = taken * np.exp(dark @ powers)
    print(f"{len(rows)} people\nLIGHT_USUAL {np.exp(usual).round(4)}\nLIGHT_TELLS {powers.round(3)}")
    how = dark.mean(1)
    for name, v in (("as read", taken), ("under an ordinary light", lit)):
        fifths = [np.median(1 - np.exp(-v[(how >= np.quantile(how, k / 5)) & (how <= np.quantile(how, (k + 1) / 5))])) for k in range(5)]
        print(f"{name:24s} how deep, from the darkest hollows to the lightest: " + " ".join(f"{d:.2f}" for d in fifths)
              + f"; women {np.median(1 - np.exp(-v[y[:, 0] < 0.5])):.2f}, men {np.median(1 - np.exp(-v[y[:, 0] > 0.5])):.2f}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
