#!/usr/bin/env python3
"""shape_train.py's network as the game loads it (assets/_universe/characters/human/face_models/face_shape.onnx), and how surely it
tells.

    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages ~/datasets/ffhq/.torch/bin/python
        shape_export.py <net.pt> <metric.npz> <sure.npz> <out.onnx>  (PyTorch's exporter needs the onnx module, which its Python has not)

One input, "face" (n x 3 x 192 x 192, 0..1: FaceDetectNative.Shape). Two outputs: "ways" (n x 60), the weight of each of
face_population.json's keys but the first; "sure" (60 x 60), the inverse of its errors' covariance, together. Both are of the keys'
weights, not of the law's ways: they stay right when the law is worked out again. Writes <out.onnx>.check.npz beside it, two pictures
and what PyTorch reads on them, for `shape_export.py --check <out.onnx>` (with a Python that has onnxruntime).

<sure.npz>: shape_sure.py's: "gain" and "off", what makes of what it told a measure of the face, and "sure", in the law's ways.
"""
import os
import sys

import numpy as np


def export(network, metric, sure, out):
    """The .onnx and its check."""
    import torch

    from shape_train import SIZE, Net

    class Told(torch.nn.Module):
        def __init__(self, net, law, told):
            super().__init__()
            self.net = net
            root = law["root"].astype(float)
            back = np.linalg.inv(root)
            self.register_buffer("ways", torch.tensor(root @ told["gain"], dtype=torch.float32))
            self.register_buffer("middle", torch.tensor(root @ told["off"] + law["middle"][1:], dtype=torch.float32))
            self.register_buffer("sure", torch.tensor(back.T @ told["sure"] @ back, dtype=torch.float32))

        def forward(self, face):
            return self.net(face)[0] @ self.ways.T + self.middle, self.sure + 0.0 * face.sum()

    kept = torch.load(network, map_location="cpu", weights_only=False)
    net = Net(kept["ways"])
    net.load_state_dict(kept["net"])
    told = Told(net, np.load(metric), np.load(sure)).eval()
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
        export(*sys.argv[1:5])
