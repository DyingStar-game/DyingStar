#!/usr/bin/env python3
"""shape_train.py's network as the game loads it (assets/_universe/characters/human/face_models/face_shape.onnx), and how surely it
tells.

    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages ~/datasets/ffhq/.torch/bin/python
        shape_export.py <net.pt> <metric.npz> <sure.npz> <smile_seen.npz> <out.onnx>
    (PyTorch's exporter needs the onnx module, which its Python has not)

Two inputs, "face" (n x 3 x 256 x 256, 0..1: FaceDetectNative.Shape; the pictures of one face: a photo and its mirror image) and "points"
(n x 478 x 2: where its landmarks lie on it, -1 to 1 from side to side). Two outputs: "ways" (n x 70), the weight of each of
face_population.json's keys but the first, then of each of FaceFitData's smiles; "sure" (70 x 70), the inverse of its errors' covariance,
together. The first are of the keys' weights, not of the law's ways: they stay right when the law is worked out again. Its weights take a
byte each (look_export.in_bytes: 33 MB and not 130). Writes <out.onnx>.check.npz beside it, two pictures and what PyTorch reads on them,
for `shape_export.py --check <out.onnx>` (with a Python that has onnxruntime).

<smile_seen.npz>: smile_seen.py's: how much the network sees a photo smile ("head", "base"; as wrong as "off").
<sure.npz>: shape_sure.py's: what makes of what it told a measure of the face, how surely, and what a smile adds to it, for a photo at rest
and for one that smiles. The first thing told of a photo is how much it smiles, and it says how far each of the two is to be believed
(SMILING). That smile is taken off the face here, once and for all. (Told together, so that FaceFit could find another smile and with it
another face, too much was taken off: the mouths of people who smile came out narrow, 2026-12-28.)
"""
import os
import sys

import numpy as np

# A photo is read as one at rest up to this much of an ordinary smile, as one that smiles from the second on, as both in between (FaceFit.
# SMILING, which its landmarks are read by).
SMILING = 0.2, 0.6


def export(network, metric, sure, smile, out):
    """The .onnx and its check."""
    import torch

    from look_export import in_bytes
    from shape_train import SIZE, Net, loaded

    class Told(torch.nn.Module):
        """Read as at rest and as smiling, two measures of the face: how surely each has it, the inverse of its errors' covariance, times
        what it has, are summed, each for its share."""

        def __init__(self, net, law, told, smile):
            super().__init__()
            self.net = net
            count, smiles = len(law["root"]), len(smile["off"])
            sure = {kind: told[kind + "_sure"] for kind in ("rest", "smile")}
            # Of any two shares, the sum's inverse: in the directions where both are apart from each other alone.
            half = np.linalg.inv(np.linalg.cholesky(sure["rest"]))
            size, way = np.linalg.eigh(half @ sure["smile"] @ half.T)
            back = np.linalg.inv(law["root"])
            for name, of in (("head", smile["head"]), ("base", smile["base"]), ("size", size), ("apart", half.T @ way),
                             ("keys", law["root"]), ("middle", law["middle"][1:]), ("leaves", sure["smile"] @ told["smile_leaves"])):
                self.hold(name, of)
            for kind in sure:
                self.hold(kind + "_says", sure[kind] @ told[kind + "_gain"])
                self.hold(kind + "_off", sure[kind] @ told[kind + "_off"])
                self.hold(kind + "_sure", np.pad(back.T @ sure[kind] @ back, (0, smiles)))
            self.hold("of_smile", np.diag(np.r_[np.zeros(count), 1 / smile["off"] ** 2]))

        def hold(self, name, of):
            self.register_buffer(name, torch.tensor(of, dtype=torch.float32))

        def forward(self, face, points):
            shape, whole = self.net.seen(face, points)
            smile = whole @ self.head + self.base
            smiling = ((smile.mean(0).clamp(min=0).sum() - SMILING[0]) / (SMILING[1] - SMILING[0])).clamp(0, 1)
            says = (1 - smiling) * (shape @ self.rest_says.T + self.rest_off)
            says = says + smiling * (shape @ self.smile_says.T + self.smile_off - smile @ self.leaves.T)
            found = says @ self.apart / (1 - smiling + smiling * self.size) @ self.apart.T
            return (torch.cat([found @ self.keys.T + self.middle, smile], 1),
                    (1 - smiling) * self.rest_sure + smiling * self.smile_sure + self.of_smile)

    told = Told(loaded(network), np.load(metric), np.load(sure), np.load(smile)).eval()
    dice = torch.Generator().manual_seed(1)
    given = torch.rand(2, 3, SIZE, SIZE, generator=dice), torch.rand(2, Net.POINTS, 2, generator=dice) * 1.6 - 0.8
    torch.onnx.export(told, given, out, input_names=["face", "points"], output_names=["ways", "sure"], opset_version=17, dynamo=False,
                      dynamic_axes={"face": {0: "n"}, "points": {0: "n"}, "ways": {0: "n"}})
    in_bytes(out)
    with torch.no_grad():
        ways, surely = told(*given)
        np.savez(out + ".check.npz", face=given[0].numpy(), points=given[1].numpy(), ways=ways.numpy(), sure=surely.numpy())
    print(out, os.path.getsize(out) // 1024, "KB")


def check(out):
    """How far ONNX Runtime is from PyTorch."""
    import onnxruntime

    z = np.load(out + ".check.npz")
    ways, sure = onnxruntime.InferenceSession(out, providers=["CPUExecutionProvider"]).run(None, {"face": z["face"], "points": z["points"]})
    print("furthest from PyTorch:", np.abs(ways - z["ways"]).max(), np.abs(sure - z["sure"]).max())


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        export(*sys.argv[1:6])
