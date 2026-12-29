"""Which way the skin faces on photos, read by DAViD, for relief.py and the photo reader's teaching.

    python david.py <normal-model.onnx> <folder> [<list.tsv>] [--side=512]          (relief.py views' folder)
    python david.py <normal-model.onnx> <faces> --drawn=<px a picture> [--every=3]  (look_views.tscn's)

DAViD (Microsoft, "Data-efficient and Accurate Vision Models from Synthetic Data", ICCV 2025, https://github.com/microsoft/DAViD, code and
weights under the MIT licence): a network taught on drawn people alone. It stays with the tools: nothing of it goes into the game.
Its python needs onnxruntime-gpu and CUDA's libraries (torch brings them); 0.2 s a photo on an RTX 2060 with the large model, about 3 GB of
its memory.

<list.tsv>, views.tsv by default: per line name, picture, x, y and side of a square of it (px). -> <folder>/<name>.npy, 512 x 512 x 3 (or
[--side]: 256 is enough for one photo, a quarter of the room), float16: unit normals, x to the picture's right, y up, z towards us. Those
already there are not read again.

--drawn: our own pictures, one of [--every] of each views_<seed>.bin's -> views_<seed>.relief.npy, a picture DRAWN x DRAWN x 3 bytes with a sign
(127 is 1), 0 for those not read: what shape_train.py learns to tell of them as it does of photos.
"""
import os
import sys
from concurrent.futures import ThreadPoolExecutor

import cv2
import numpy as np
import torch  # noqa: F401 (before onnxruntime, which then finds CUDA's libraries loaded)
import onnxruntime as ort

SIDE = 512
AHEAD = 24  # pictures loaded ahead of the network, never all of them: they would fill the memory
DRAWN = 96  # px a side kept of what is read on a picture of ours


def load(row):
    name, path, x, y, side = row[0], row[1], *map(float, row[2:5])
    scale = SIDE / side
    way = cv2.INTER_AREA if side > SIDE else cv2.INTER_CUBIC
    square = cv2.warpAffine(cv2.imread(path), np.array([[scale, 0, -x * scale], [0, scale, -y * scale]]), (SIDE, SIDE), flags=way,
                            borderMode=cv2.BORDER_REPLICATE)
    return name, (square.astype(np.float32) / 255).transpose(2, 0, 1)[None]


def read(net, picture):
    """Which way DAViD says things face on a picture (1 x 3 x SIDE x SIDE): SIDE x SIDE x 3."""
    return net.run(None, {net.get_inputs()[0].name: picture})[0][0].transpose(1, 2, 0)


def drawn(net, path, px, every):
    """--drawn, of one views_<seed>.bin."""
    count = os.path.getsize(path) // (px * px * 3)
    pictures = np.memmap(path, np.uint8, "r", shape=(count, px, px, 3))
    out = np.lib.format.open_memmap(path[:-4] + ".relief.npy", mode="w+", dtype=np.int8, shape=(count, DRAWN, DRAWN, 3))
    for k in range(0, count, every):  # (they are RGB)
        square = cv2.resize(np.ascontiguousarray(pictures[k][..., ::-1]), (SIDE, SIDE), interpolation=cv2.INTER_CUBIC).astype(np.float32) / 255
        n = cv2.resize(read(net, square.transpose(2, 0, 1)[None]), (DRAWN, DRAWN), interpolation=cv2.INTER_AREA)
        out[k] = np.round(n / np.maximum(np.linalg.norm(n, axis=2, keepdims=True), 1e-6) * 127)
    out.flush()
    print("%s: %d pictures of %d read" % (path, len(range(0, count, every)), count))


def main():
    given = [a for a in sys.argv[1:] if not a.startswith("--")]
    options = dict(a[2:].split("=") for a in sys.argv[1:] if a.startswith("--"))
    side = int(options.get("side", SIDE))
    model, folder = given[:2]
    on_card = {"arena_extend_strategy": "kSameAsRequested", "cudnn_conv_algo_search": "HEURISTIC"}  # (as little of its memory as will do)
    net = ort.InferenceSession(model, providers=[("CUDAExecutionProvider", on_card)])
    if "CUDAExecutionProvider" not in net.get_providers():
        sys.exit("no graphics card: a photo would take a minute")
    if "drawn" in options:
        for name in sorted(os.listdir(folder)):
            if name.endswith(".bin"):
                drawn(net, os.path.join(folder, name), int(options["drawn"]), int(options.get("every", 3)))
        return
    with open(given[2] if len(given) > 2 else os.path.join(folder, "views.tsv")) as f:
        rows = [line.rstrip("\n").split("\t") for line in f if line.strip()]
    rows = [r for r in rows if not os.path.exists(os.path.join(folder, r[0] + ".npy"))]
    with ThreadPoolExecutor(3) as pool:
        for start in range(0, len(rows), AHEAD):
            for which, picture in pool.map(load, rows[start:start + AHEAD]):
                n = read(net, picture)
                if side < SIDE:
                    n = cv2.resize(n, (side, side), interpolation=cv2.INTER_AREA)
                n /= np.maximum(np.linalg.norm(n, axis=2, keepdims=True), 1e-6)
                np.save(os.path.join(folder, which + ".npy"), n.astype(np.float16))
    print("%d photos read" % len(rows))


if __name__ == "__main__":
    main()
