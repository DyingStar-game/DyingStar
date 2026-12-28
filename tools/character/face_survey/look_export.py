#!/usr/bin/env python3
"""look_train.py's network as the game loads it (assets/_universe/characters/human/face_models/face_traits.onnx).

    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages ~/datasets/ffhq/.torch/bin/python look_export.py <net.pt> <out.onnx>
                                                                     (PyTorch's exporter needs the onnx module, which its own Python has not)

One input, "face" (n x 3 x 176 x 176, 0..1), one output, "read": the 22 traits (PhotoTraits), then the 59 settings (PhotoLook). Writes
<out.onnx>.check.npz beside it, two pictures and what PyTorch reads on them, for `look_export.py --check <out.onnx>` (with a Python that has
onnxruntime): the two agreed within 2e-6 on 2026-12-25.
"""
import os
import sys

import numpy as np


def export(network, out):
    """The .onnx and its check."""
    import torch

    from look_train import SIZE, Net

    class Told(torch.nn.Module):
        """Both heads end to end."""

        def __init__(self, net):
            super().__init__()
            self.net = net

        def forward(self, face):
            return torch.cat(self.net(face)[:2], 1)

    net = Net()
    net.load_state_dict(torch.load(network, map_location="cpu", weights_only=False)["net"])
    told = Told(net).eval()
    faces = torch.rand(2, 3, SIZE, SIZE, generator=torch.Generator().manual_seed(1))
    torch.onnx.export(told, faces, out, input_names=["face"], output_names=["read"], opset_version=17, dynamo=False,
                      dynamic_axes={"face": {0: "n"}, "read": {0: "n"}})
    with torch.no_grad():
        np.savez(out + ".check.npz", face=faces.numpy(), read=told(faces).numpy())
    print(out, os.path.getsize(out) // 1024, "KB")


def halved(path):
    """The .onnx with its weights in half precision, half the size: the network itself still counts in single, as ONNX Runtime makes them again
    when it loads it (lines_read.py's: what it reads moves by less than 0.002)."""
    import onnx
    from onnx import TensorProto, helper, numpy_helper

    model = onnx.load(path)
    graph, casts = model.graph, []
    for one in list(graph.initializer):
        if one.data_type != TensorProto.FLOAT or np.prod(one.dims) < 64:
            continue
        half = numpy_helper.from_array(numpy_helper.to_array(one).astype(np.float16), one.name + "_half")
        casts.append(helper.make_node("Cast", [half.name], [one.name], to=TensorProto.FLOAT))
        graph.initializer.remove(one)
        graph.initializer.append(half)
    nodes = casts + list(graph.node)
    del graph.node[:]
    graph.node.extend(nodes)
    onnx.save(model, path)


def check(out):
    """How far ONNX Runtime is from PyTorch."""
    import onnxruntime

    z = np.load(out + ".check.npz")
    read = onnxruntime.InferenceSession(out, providers=["CPUExecutionProvider"]).run(None, {"face": z["face"]})[0]
    print("furthest from PyTorch:", np.abs(read - z["read"]).max())


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        export(*sys.argv[1:3])
