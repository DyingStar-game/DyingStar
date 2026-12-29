#!/usr/bin/env python3
"""shape_train.py's network as the game loads it (assets/_universe/characters/human/face_models/face_shape.onnx), and how surely it
tells.

    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages ~/datasets/ffhq/.torch/bin/python
        shape_export.py <net.pt> <metric.npz> <sure.npz> <smile_seen.npz> <out.onnx>
    (PyTorch's exporter needs the onnx module, which its Python has not)

Two inputs, "face" (2 x 3 x 256 x 256, 0..1: FaceDetectNative.Shape: a photo and its mirror image) and "points" (2 x 478 x 2: where the
landmarks lie on each, -1 to 1 from side to side). Two outputs, of the weight of each of face_population.json's keys but the first, then
of each of FaceFitData's smiles: "sure" (70 x 70), how surely they are told, together, the inverse of their errors' covariance; and
"says" (70), that times the weights told: what several readers say, so written, is summed. They are of the keys' weights, not of the
law's ways: they stay right when the law is worked out again. The network's weights take a byte each (look_export.in_bytes: 33 MB and not
130). Writes <out.onnx>.check.npz beside it, two pictures and what PyTorch reads on them, for `shape_export.py --check <out.onnx>` (with
a Python that has onnxruntime).

<smile_seen.npz>: smile_seen.py's: how much the network sees a photo smile ("head", "base"; as wrong as "off").
<sure.npz>: shape_sure.py's: what makes of what it told a measure of the face, how surely, for each kind of photo (KINDS), and what a smile
adds to it. The first things told of a photo are how much it smiles and how far its head is turned, and they say how far each of the four
is to be believed (SMILING, TURNS). That smile is taken off the face here, once and for all. (Told together, so that FaceFit could find
another smile and with it another face, too much was taken off: the mouths of people who smile came out narrow, 2026-12-28.)
"""
import os
import sys

import numpy as np

# A photo is read as one at rest up to this much of an ordinary smile, as one that smiles from the second on, as both in between (FaceFit.
# SMILING, which its landmarks are read by).
SMILING = 0.2, 0.6
# And as those of heads turned so far (FaceFit.TURNS), each for its share; one that smiles tells so much less of them than one at rest
# (FaceFit.SMILE_COSTS), as from the front.
TURNS, SMILE_COSTS = (0.03, 0.295, 0.76), 2.2
KINDS = "rest", "smile", "turned", "aside"
NOSE, CHEEKS = 1, (234, 454)   # the landmarks a turn is told by (FaceFit.turn)


def export(network, metric, sure, smile, out):
    """The .onnx and its check."""
    import torch

    from look_export import in_bytes
    from shape_train import SIZE, UNEVEN, Net, loaded

    class Told(torch.nn.Module):
        """What a photo and its mirror image say, as each of the KINDS of photos it is like would, each for its share."""

        def __init__(self, net, law, told, smile):
            super().__init__()
            self.net = net
            way = np.ones(len(law["root"]))
            way[-UNEVEN:] = -1
            ways = np.linalg.inv(law["root"])
            for name, of in (("head", smile["head"]), ("base", smile["base"]), ("smile_sure", 1 / smile["off"] ** 2), ("way", way),
                             ("smile_alone", np.diag(np.r_[np.zeros(len(way)), 1 / smile["off"] ** 2])),
                             ("leaves", told["leaves"]), ("ways", ways), ("middle", ways @ law["middle"][1:])):
                self.hold(name, of)
            for kind in KINDS:
                sure = told[kind + "_sure"]
                for name, of in ((kind, sure), (kind + "_gain", sure @ told[kind + "_gain"]), (kind + "_off", sure @ told[kind + "_off"])):
                    self.hold("of_" + name, of)

        def hold(self, name, of):
            self.register_buffer(name, torch.tensor(of, dtype=torch.float32))

        def kind(self, name, shape, way=None):
            """What it says and how surely, of a photo of this kind; with [way] (1 or -1 per way), of one its mirror image is like."""
            sure, gain, off = (getattr(self, "of_" + name + part) for part in ("", "_gain", "_off"))
            if way is None:
                return gain @ shape + off, sure
            return way * (gain @ (way * shape) + off), way[:, None] * sure * way

        def forward(self, face, points):
            shape, whole = self.net.seen(face, points)
            shape = (shape[0] + shape[1] * self.way) / 2
            smile = (whole @ self.head + self.base).mean(0)
            smiling = ((smile.clamp(min=0).sum() - SMILING[0]) / (SMILING[1] - SMILING[0])).clamp(0, 1)
            across, (left, right) = points[0, :, 0], CHEEKS
            turn = (across[NOSE] - (across[left] + across[right]) / 2) / (across[right] - across[left]).abs().clamp(min=1e-6)
            little, aside = (((turn.abs() - a) / (b - a)).clamp(0, 1) for a, b in zip(TURNS, TURNS[1:]))
            way = torch.where(turn < 0, self.way, torch.ones_like(self.way))
            at_rest = shape - self.leaves @ smile
            costs = 1 + (SMILE_COSTS - 1) * smiling
            says, sure = 0, 0
            for share, (word, surely) in (
                    ((1 - little) * (1 - smiling), self.kind("rest", shape)),
                    ((1 - little) * smiling, self.kind("smile", at_rest)),
                    ((little - aside) / costs, self.kind("turned", shape + smiling * (at_rest - shape), way)),
                    (aside / costs, self.kind("aside", shape + smiling * (at_rest - shape), way))):
                says, sure = says + share * word, sure + share * surely
            # (along the law's ways, from the middle of all people, so far)
            says = torch.cat([self.ways.T @ (says + sure @ self.middle), self.smile_sure * smile])
            past = len(self.smile_sure)
            return says, torch.nn.functional.pad(self.ways.T @ sure @ self.ways, (0, past, 0, past)) + self.smile_alone

    told = Told(loaded(network), np.load(metric), np.load(sure), np.load(smile)).eval()
    dice = torch.Generator().manual_seed(1)
    given = torch.rand(2, 3, SIZE, SIZE, generator=dice), torch.rand(2, Net.POINTS, 2, generator=dice) * 1.6 - 0.8
    torch.onnx.export(told, given, out, input_names=["face", "points"], output_names=["says", "sure"], opset_version=17, dynamo=False)
    in_bytes(out)
    with torch.no_grad():
        says, sure = told(*given)
        np.savez(out + ".check.npz", face=given[0].numpy(), points=given[1].numpy(), says=says.numpy(), sure=sure.numpy())
    print(out, os.path.getsize(out) // 1024, "KB")


def check(out):
    """How far ONNX Runtime is from PyTorch."""
    import onnxruntime

    z = np.load(out + ".check.npz")
    says, sure = onnxruntime.InferenceSession(out, providers=["CPUExecutionProvider"]).run(None, {"face": z["face"], "points": z["points"]})
    weights = [np.linalg.solve(*one) for one in ((sure, says), (z["sure"], z["says"]))]
    print("furthest from PyTorch:", np.abs(weights[0] - weights[1]).max(), np.abs(sure - z["sure"]).max())


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        export(*sys.argv[1:6])
