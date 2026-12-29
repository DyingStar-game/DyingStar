"""Ava-256's photos as ordinary pictures, for whatever reads photos of them: they come in proportion to light and in their sensor's colours,
dark and greenish (../skin_hue.py, developed()).

    python develop.py ~/datasets/ava256/data ~/datasets/ava256/developed
    python develop.py ~/datasets/ava256/smiles ~/datasets/ava256/developed_smiles

Every <identity>/<frame>_<view>.png of the first folder, the profiles' left out, as a .jpg of the second one, its meta.json beside it.
"""
import glob
import os
import shutil
import sys
from multiprocessing import Pool

import cv2

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from skin_hue import developed  # noqa: E402

VIEWS = ("front", "left", "right", "left15", "right15", "left28", "right28")


def develop(job):
    photo, out = job
    if not os.path.exists(out):
        front = "_".join(photo.split("_")[:-1]) + "_front.png"
        cv2.imwrite(out, developed(photo, front if os.path.exists(front) else None), [cv2.IMWRITE_JPEG_QUALITY, 95])


def main():
    taken, to = (os.path.expanduser(a) for a in sys.argv[1:3])
    jobs = []
    for folder in sorted(glob.glob(os.path.join(taken, "*", ""))):
        mine = os.path.join(to, os.path.basename(folder[:-1]))
        os.makedirs(mine, exist_ok=True)
        if os.path.exists(folder + "meta.json"):
            shutil.copy(folder + "meta.json", mine)
        for photo in sorted(glob.glob(folder + "*.png")):
            name = os.path.splitext(os.path.basename(photo))[0]
            if name.split("_")[-1] in VIEWS:
                jobs.append((photo, os.path.join(mine, name + ".jpg")))
    with Pool(5) as pool:
        pool.map(develop, jobs, chunksize=8)
    print("%d photos -> %s" % (len(jobs), to))


if __name__ == "__main__":
    main()
