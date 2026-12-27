#!/usr/bin/env python3
"""shape_train.py's network as the game loads it (assets/_universe/characters/human/face_models/face_shape.onnx), and how surely it
tells.

    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages ~/datasets/ffhq/.torch/bin/python
        shape_export.py <net.pt> <metric.npz> <sure.npz> <smile_seen.npz> <out.onnx>
    (PyTorch's exporter needs the onnx module, which its Python has not)

One input, "face" (n x 3 x 192 x 192, 0..1: FaceDetectNative.Shape). Two outputs: "ways" (n x 62), the weight of each of
face_population.json's keys but the first, then of each of FaceFitData's smiles; "sure" (62 x 62), the inverse of its errors' covariance,
together. The first are of the keys' weights, not of the law's ways: they stay right when the law is worked out again. Writes
<out.onnx>.check.npz beside it, two pictures and what PyTorch reads on them, for `shape_export.py --check <out.onnx>` (with a Python that
has onnxruntime).

<sure.npz>: shape_sure.py's: "gain" and "off", what makes of what it told a measure of the face, and "sure", in the law's ways.
<smile_seen.npz>: smile_seen.py's: how much a photo smiles, and what the network takes of it for the face. Taken off it here, as much as
the photo smiles; and where a photo's landmarks tell another smile, the face is told with that one ("sure": FaceFit weighs both).
"""
import os
import sys

import numpy as np


def export(network, metric, sure, smile, out):
    """The .onnx and its check."""
    import torch

    from shape_train import SIZE, Net

    class Told(torch.nn.Module):
        def __init__(self, net, law, told, smile):
            super().__init__()
            self.net = net
            root = law["root"].astype(float)
            count, smiles = len(root), len(smile["leaves"])
            back = np.linalg.inv(root)
            taken = root @ smile["leaves"].T  # (what each smile adds to the keys' weights told)
            # What is told is face + taken @ smile, and the smile: this, of the face and the smile.
            shown = np.eye(count + smiles)
            shown[:count, count:] = taken
            known = np.zeros_like(shown)
            known[:count, :count] = back.T @ told["sure"] @ back
            known[count:, count:] = np.diag(1 / smile["off"] ** 2)
            for name, of in (("ways", root @ told["gain"]), ("middle", root @ told["off"] + law["middle"][1:]), ("taken", taken),
                             ("head", smile["head"]), ("base", smile["base"]), ("sure", shown.T @ known @ shown)):
                self.register_buffer(name, torch.tensor(of, dtype=torch.float32))

        def forward(self, face):
            shape, whole = self.net.seen(face)
            smile = whole @ self.head + self.base
            return torch.cat([shape @ self.ways.T + self.middle - smile @ self.taken.T, smile], 1), self.sure + 0.0 * face.sum()

    kept = torch.load(network, map_location="cpu", weights_only=False)
    net = Net(kept["ways"])
    net.load_state_dict(kept["net"])
    told = Told(net, np.load(metric), np.load(sure), np.load(smile)).eval()
    faces = torch.rand(2, 3, SIZE, SIZE, generator=torch.Generator().manual_seed(1))
    torch.onnx.export(told, faces, out, input_names=["face"], output_names=["ways", "sure"], opset_version=17, dynamo=False,
                      dynamic_axes={"face": {0: "n"}, "ways": {0: "n"}})
    with torch.no_grad():
        ways, surely = told(faces)
        np.savez(out + ".check.npz", face=faces.numpy(), ways=ways.numpy(), sure=surely.numpy())
    print(out, os.path.getsize(out) // 1024, "KB")


def check(out):
    """How far ONNX Runtime is from PyTorch."""
    import onnxruntime

    z = np.load(out + ".check.npz")
    ways, sure = onnxruntime.InferenceSession(out, providers=["CPUExecutionProvider"]).run(None, {"face": z["face"]})
    print("furthest from PyTorch:", np.abs(ways - z["ways"]).max(), np.abs(sure - z["sure"]).max())


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        export(*sys.argv[1:6])
