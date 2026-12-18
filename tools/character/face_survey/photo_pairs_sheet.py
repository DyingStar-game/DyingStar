#!/usr/bin/env python3
"""Each photo beside the renders photo_pairs.tscn made of it: one image per photo, photo | front | three-quarter.

    python photo_pairs_sheet.py <photos.tsv> <renders dir> <out dir> [--size 768] [--crop 0.62]

--crop: the share of the photo kept around its centre (FFHQ's aligned photos show the head and its surroundings;
the renders show the head alone). A dev tool: photos and sheets stay out of the repository.
"""
import argparse
import os

from PIL import Image


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("list")
    parser.add_argument("renders")
    parser.add_argument("out")
    parser.add_argument("--size", type=int, default=768)
    parser.add_argument("--crop", type=float, default=0.62)
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    for line in open(args.list):
        path = line.split("\t")[0].strip()
        name = os.path.splitext(os.path.basename(path))[0]
        front = os.path.join(args.renders, name + "_front.png")
        if not path or not os.path.exists(front):
            continue
        photo = Image.open(path).convert("RGB")
        w, h = photo.size
        side = int(min(w, h) * args.crop)
        # FFHQ centres the eyes-mouth middle a little above the image's: the head's middle is near 0.47 of the height.
        left, top = (w - side) // 2, int(h * 0.47 - side * 0.5)
        tiles = [photo.crop((left, top, left + side, top + side))]
        for view in ("front", "three_quarter"):
            tiles.append(Image.open(os.path.join(args.renders, "%s_%s.png" % (name, view))).convert("RGB"))
        sheet = Image.new("RGB", (args.size * len(tiles), args.size))
        for i, tile in enumerate(tiles):
            sheet.paste(tile.resize((args.size, args.size), Image.LANCZOS), (i * args.size, 0))
        sheet.save(os.path.join(args.out, name + ".jpg"), quality=92)
        print(name)


if __name__ == "__main__":
    main()
