"""Where the hairs of each style of eyebrows run, and what the creator's sliders do to that: PhotoBrows' STYLE_LINES and SLIDER_MOVES,
which PhotoBrows.laid lays a photo's brows by. From our own renders, to run again after a change of the brows' assets:

    godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --looks=<looks.json> --bare --size=1024 --view=0.40 --lift=-0.03 \\
        --sweep=eyebrows:0,1,2,3,4,5,6,7,8,9,10,11 --out=<styles>
    godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --looks=<looks.json> --bare --size=1024 --view=0.40 --lift=-0.03 \\
        "--mods=height-=Eyes_EyebrowsHeight:-0.5;height+=Eyes_EyebrowsHeight:0.5;angle-=Eyes_EyebrowsAngle:-0.5;angle+=Eyes_EyebrowsAngle:0.5;\\
droop-=Eyes_EyebrowsDroop:-1;droop+=Eyes_EyebrowsDroop:1;tail-=Eyes_EyebrowsTail:-0.5;tail+=Eyes_EyebrowsTail:0.5" --out=<moves>
    godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --only=brows --list=<fronts.txt> --out=<m.json>
    python brow_lines.py --styles <styles.json> --moves <moves.json>

Eight women and eight men with dark hair, their brows' sliders at 0 and no fringe, are enough: from one face to the next what is left of
a line is 0.25 to 0.4 mm, a quarter of that on their mean. (The tail of a style that fades away before it is read on few faces: 0.)
"""
import argparse
import collections
import json
import os
import re

import numpy as np

PUPILS_MM = 62.0
READ_ON = 0.25  # the share of the faces a place of a style must be read on
WEIGHTS = {"height": 0.5, "angle": 0.5, "droop": 1.0, "tail": 0.5}  # of the pictures --mods names: `height-` and `height+`...


def lines(path):
    """{ picture's name: where its brows' hairs run, from the tail to the head (NAN where they are not read) }"""
    out = {}
    for entry in json.load(open(path)):
        name = os.path.basename(entry["path"]).replace("_front.png", "")
        out[name] = np.array([np.nan if v is None else v for v in entry["line"]], float)
    return out


def row(values):
    return "[" + ", ".join(f"{0.0 if np.isnan(v) else v + 0.0:.4f}" for v in values) + "]"


def styles(path):
    """The line of each style over their mean, each face's own being taken off."""
    faces = collections.defaultdict(dict)
    for name, line in lines(path).items():
        face, style = re.fullmatch(r"(.+)_eyebrows(\d+)", name).groups()
        faces[face][int(style)] = line
    count = 1 + max(max(own) for own in faces.values())
    blank = np.full(5, np.nan)
    table = np.array([[own.get(style, blank) for style in range(count)] for own in faces.values()])
    over = table - np.nanmean(table, 1, keepdims=True)
    mean = np.nanmean(over, 0)
    mean -= np.nanmean(mean, 0)
    mean[np.isfinite(over).mean(0) < READ_ON] = 0.0
    print(f"{len(faces)} faces; STYLE_LINES (what is left of a face's line once its style's is off: "
          f"{np.round(PUPILS_MM * np.nanstd(over - mean, axis=(0, 1)), 2)} mm)")
    print("\n".join("\t" + row(line) + "," for line in mean))


def moves(path):
    """What a weight of 1 of each slider adds to a brow's line."""
    read = lines(path)
    print("SLIDER_MOVES")
    for slider, weight in WEIGHTS.items():
        pairs = [(read[name[:-1] + "-"], line) for name, line in read.items() if name.endswith(f"_{slider}+") and name[:-1] + "-" in read]
        each = np.array([(up - down) / (2.0 * weight) for down, up in pairs])
        print("\t" + row(np.nanmedian(each, 0)) + f",  # {slider}: {len(each)} faces, spread {np.round(PUPILS_MM * np.nanstd(each, 0), 2)} mm")


def main():
    args = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    args.add_argument("--styles", help="measure_photos --only=brows, on the styles' pictures")
    args.add_argument("--moves", help="the same on the sliders'")
    args = args.parse_args()
    np.seterr(all="ignore")
    if args.styles:
        styles(args.styles)
    if args.moves:
        moves(args.moves)


if __name__ == "__main__":
    main()
