#!/usr/bin/env python3
"""How much a beard darkens the skin, on FFHQ's photos and on our renders: per zone of the face (moustache, chin,
cheeks), how far its median lightness goes from the skin's towards the hair's, once a shaven face's own darkening
there is taken off (the nose's shade, the cheeks turning away). What the skin's shade under a beard is checked on
(human_skin_detail.gdshaderinc: beard_shadow, BeardGroom.zone_amounts).

    # 1. The photos: dark-haired men facing the camera, by their facial hair labels (0.1 shaven, 0.4 a short beard,
    #    0.6 and more a beard), then measure_beards.gd's measures of them.
    python3 stubble_measure.py --list photos.txt --ffhq ~/datasets/ffhq
    godot --headless --path . res://tools/character/face_survey/measure_beards.tscn -- --list=photos.txt --out=photos.jsonl
    # 2. Our renders: the same faces shaven and bearded (photo_pairs.tscn --looks, the front views), names
    #    "s<face>_front.png" shaven and "<letter><face>_front.png" for each beard to compare, measured the same way.
    godot --headless --path . res://tools/character/face_survey/measure_beards.tscn -- --list=renders.txt --out=renders.jsonl
    # 3. Both, side by side.
    python3 stubble_measure.py --photos photos.jsonl --ffhq ~/datasets/ffhq --renders renders.jsonl

Photos and their measures stay beside the photos (~/datasets), never in the project.
"""
import argparse
import glob
import json
import os
import random

import numpy as np

ZONES = ("moustache", "chin", "cheeks")
GROUPS = {"shaven": (0.1, 0.1), "short beard": (0.4, 0.4), "beard": (0.6, 1.0)}
PER_GROUP = 150
MIN_SPAN = 8.0  # L* between the skin and the hair under which the share means nothing


def group_of(attributes):
    """The group of a photo from its labels, or None: a man of 20 to 60 with dark hair, facing the camera, mouth
    shut and unhidden, well exposed, whose moustache and beard labels agree."""
    pose, hair = attributes["headPose"], attributes["hair"]
    colours = {c["color"]: c["confidence"] for c in hair["hairColor"]}
    dark = colours.get("black", 0) >= 0.9 or (colours.get("brown", 0) >= 0.9 and colours.get("black", 0) >= 0.5)
    if attributes["gender"] != "male" or not 20 <= attributes["age"] <= 60 or hair["invisible"] or not dark \
            or colours.get("gray", 0) > 0.4 or colours.get("blond", 0) > 0.4 \
            or abs(pose["yaw"]) > 10 or abs(pose["pitch"]) > 12 or abs(pose["roll"]) > 10 or attributes["smile"] > 0.3 \
            or attributes["exposure"]["exposureLevel"] != "goodExposure" or attributes["blur"]["blurLevel"] != "low" \
            or attributes["occlusion"]["mouthOccluded"]:
        return None
    labels = (attributes["facialHair"]["moustache"], attributes["facialHair"]["beard"])
    for name, (low, high) in GROUPS.items():
        if low <= min(labels) and max(labels) <= high:
            return name
    return None


def photos_by_group(ffhq):
    groups = {name: [] for name in GROUPS}
    for path in sorted(glob.glob(os.path.join(ffhq, "features", "json", "*.json"))):
        number = os.path.basename(path)[:5]
        image = os.path.join(ffhq, "images1024x1024", number[:2] + "000", number + ".png")
        try:
            faces = json.load(open(path))
        except ValueError:
            continue
        if len(faces) == 1 and os.path.exists(image):
            name = group_of(faces[0]["faceAttributes"])
            if name:
                groups[name].append(image)
    return groups


def measures(path):
    names, rows = None, {}
    for line in open(path):
        row = json.loads(line)
        if "names" in row:
            names = row["names"]
        elif len(row["f"]) == len(names) and row["f"][names.index("moustache_valid")] > 0.5:
            rows[row["path"]] = np.array(row["f"], float)
    return names, rows


def shares(names, rows, shaven):
    """Per zone, each row's share of the way from the skin's lightness to the hair's, [param shaven] giving the
    zone's lightness (less the upper cheeks') with no beard: one number, or one per row."""
    span = rows[:, names.index("ref_l")] - rows[:, names.index("hair_l")]
    keep = span > MIN_SPAN
    return {z: ((np.broadcast_to(shaven[z], span.shape) - rows[:, names.index(z + "_dl50")]) / span)[keep] for z in ZONES}


def line(label, count, by_zone):
    cells = ["%s %.2f [%.2f %.2f]" % (z, np.median(v), np.percentile(v, 25), np.percentile(v, 75)) for z, v in by_zone.items()]
    print("%-22s n=%-4d %s" % (label, count, "   ".join(cells)))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ffhq", default=os.path.expanduser("~/datasets/ffhq"))
    ap.add_argument("--list", help="write the photos to measure here, and stop")
    ap.add_argument("--photos", help="measure_beards' lines of those photos")
    ap.add_argument("--renders", nargs="*", default=[], help="measure_beards' lines of our renders")
    args = ap.parse_args()
    if args.list:
        random.seed(7)
        groups = photos_by_group(args.ffhq)
        with open(args.list, "w") as out:
            for name, paths in groups.items():
                random.shuffle(paths)
                out.write("".join(p + "\n" for p in paths[:PER_GROUP]))
                print("%s: %d of %d" % (name, min(len(paths), PER_GROUP), len(paths)))
        return
    print("share of the way from the skin's lightness to the hair's: median [quartiles]")
    if args.photos:
        names, rows = measures(args.photos)
        groups = {name: np.array([rows[p] for p in paths if p in rows]) for name, paths in photos_by_group(args.ffhq).items()}
        shaven = {z: np.median(groups["shaven"][:, names.index(z + "_dl50")]) for z in ZONES}
        for name in list(GROUPS)[1:]:
            line("FFHQ " + name, len(groups[name]), shares(names, groups[name], shaven))
    for path in args.renders:
        names, rows = measures(path)
        faces = {os.path.basename(p).split("_")[0]: v for p, v in rows.items()}
        for letter in sorted({k[0] for k in faces} - {"s"}):
            pairs = [(v, faces["s" + k[1:]]) for k, v in faces.items() if k[0] == letter and "s" + k[1:] in faces]
            if not pairs:
                continue  # no shaven render of these faces in this file
            worn, bare = np.array([p[0] for p in pairs]), np.array([p[1] for p in pairs])
            shaven = {z: bare[:, names.index(z + "_dl50")] for z in ZONES}
            # Same face, same light: the bearded render is read against the shaven one's skin, not its own (a beard
            # reaches the cheeks the skin's lightness is taken on, and moved it by up to 8 L* from one run to the
            # next). The span is the shaven render's too.
            moved = worn[:, names.index("ref_l")] - bare[:, names.index("ref_l")]
            for z in ZONES:
                worn[:, names.index(z + "_dl50")] += moved
            worn[:, names.index("ref_l")], worn[:, names.index("hair_l")] = bare[:, names.index("ref_l")], bare[:, names.index("hair_l")]
            line("%s %s" % (os.path.basename(path), letter), len(pairs), shares(names, worn, shaven))


if __name__ == "__main__":
    main()
