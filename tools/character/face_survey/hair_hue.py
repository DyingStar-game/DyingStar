"""What colour hair is on photos and on our people, by its pigments (CharacterAppearance.pigment_colour, PhotoLook.EUMELANIN_WORN and
PHEOMELANIN_WORN).

    python hair_hue.py <hair.npz> <landmarks.npz> <reads.json>... --drawn <hair.npz> <landmarks.npz> <looks.json>...

<hair.npz> and <landmarks.npz>: hair_measure.py's and landmarks.py's, on photos, then on pictures of ours: photo_pairs.tscn
--random=<seed>:<count>:2 --front (origin 2 is where hair is fair), whose looks.json tells their pigments. <reads.json>: what
measure_photos.tscn reads on the same photos ("estimate": the pigments the game gives a character made from each).

A photo's light colours hair and skin alike, so hair is told by its hue over the skin's: the logarithms of its red over its green and of
its green over its blue, less the skin's. By how light it is instead, hair in the sun and grey hair are counted among the fair, which
made our blond a pink beige. Prints both, by the eumelanin worn and the red: where they are the same, a photo's hair is drawn in its
colour.

1 557 of FFHQ's photos and 210 random people (2026-12-27): both hues within 0.1 of each other at every darkness where there are both; they
were 0.3 apart in green over blue. (The game's own measure, PhotoAppearance's, keeps the edge of the hair, where what is behind shows.)
"""
import argparse
import base64
import json
import os

import numpy as np

LUMA = np.array([0.2126, 0.7152, 0.0722])
DARKS = (0.0, 0.3, 0.45, 0.58, 0.7, 0.8, 0.9, 0.97, 1.01)  # eumelanin worn
REDS = (-0.01, 0.06, 0.15, 0.35, 1.01)
GREY = 0.1          # greyer hair is left out
FEWEST = 5
HAIR, EUMELANIN, PHEOMELANIN, GREYNESS = 20, 21, 22, 23  # their bytes (CharacterAppearance.encode)


def name_of(path):
    return os.path.splitext(os.path.basename(str(path)))[0].removesuffix("_front")


def over_the_skin(hair, landmarks):
    """{ picture: [ln(r/g), ln(g/b), ln light] of its hair over its skin's }."""
    paths = np.load(landmarks, allow_pickle=True)["paths"]
    seen = np.load(hair, allow_pickle=True)
    out = {}
    for i, colours in zip(seen["index"], seen["colours"]):
        if np.isfinite(colours).all() and colours.min() > 1e-4:
            hue = np.log(colours[:3]) - np.log(colours[3:])
            out[name_of(paths[i])] = [hue[0] - hue[1], hue[1] - hue[2], np.log(colours[:3] @ LUMA / (colours[3:] @ LUMA))]
    return out


def read_pigments(paths):
    out = {}
    for path in paths:
        with open(path) as f:
            for one in json.load(f):
                told = one.get("estimate") or {}
                if "hair_eumelanin" in told and one["traits"].get("hat", 0) < 0.5 and one["traits"].get("bald", 0) < 0.5:
                    out[name_of(one["path"])] = [told["hair_eumelanin"], told["hair_pheomelanin"], told["hair_grey"]]
    return out


def worn_pigments(paths):
    out = {}
    for path in paths:
        with open(path) as f:
            for name, code in json.load(f).items():
                look = base64.urlsafe_b64decode(code + "=" * (-len(code) % 4))
                if look[HAIR]:
                    out[name] = [look[k] / 255 for k in (EUMELANIN, PHEOMELANIN, GREYNESS)]
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("photos", nargs="+")
    parser.add_argument("--drawn", nargs="+", required=True)
    given = parser.parse_args()
    sets = {}
    for name, (hair, landmarks, *told), pigments in (("photos", given.photos, read_pigments), ("drawn", given.drawn, worn_pigments)):
        hues, by = over_the_skin(hair, landmarks), pigments(told)
        sets[name] = np.array([by[k] + hues[k] for k in by if k in hues])
    print("%d photos, %d drawn. The hair over the skin: ln red/green, ln green/blue (light) and how many" % tuple(map(len, sets.values())))
    print("eumelanin          " + "".join("%-27s" % ("red to %.2f" % r) for r in REDS[1:]))
    for low, high in zip(DARKS, DARKS[1:]):
        for name, v in sets.items():
            row = []
            for less, more in zip(REDS, REDS[1:]):
                some = v[(v[:, 0] >= low) & (v[:, 0] < high) & (v[:, 1] > less) & (v[:, 1] <= more) & (v[:, 2] < GREY)]
                row.append("%+.2f %+.2f (%+.2f) %3d" % (*np.median(some[:, 3:], 0), len(some)) if len(some) >= FEWEST else "")
            print("%.2f-%.2f %-7s  " % (low, high, name) + "".join("%-27s" % cell for cell in row))


if __name__ == "__main__":
    main()
