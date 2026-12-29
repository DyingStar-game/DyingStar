#!/usr/bin/env python3
"""look_train.py's network as the game loads it (assets/_universe/characters/human/face_models/face_traits.onnx).

    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages ~/datasets/ffhq/.torch/bin/python look_export.py <net.pt> <out.onnx>
                                                                     (PyTorch's exporter needs the onnx module, which its own Python has not)

One input, "face" (n x 3 x 176 x 176, 0..1), one output, "read": the 22 traits (PhotoTraits), then the 59 settings (PhotoLook). Writes
<out.onnx>.check.npz beside it, two pictures and what PyTorch reads on them, for `look_export.py --check <out.onnx>` (with a Python that has
onnxruntime). Its weights take a byte each (in_bytes): what it reads of 600 photos moves by 0.03 of what sets people apart, 0.07 at most.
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
    in_bytes(out)
    with torch.no_grad():
        np.savez(out + ".check.npz", face=faces.numpy(), read=told(faces).numpy())
    print(out, os.path.getsize(out) // 1024, "KB")


def in_bytes(path):
    """The .onnx with its weights a byte each, a quarter of the size: whole numbers of a step of their own per channel, on whichever side of
    the table tells them best. The network itself still counts in single precision, as ONNX Runtime makes them again when it loads it. Only
    the large tables: the small ones weigh nothing, and those that no network learnt (shape_export.py's: how surely it tells) count on their
    small numbers too."""
    import onnx
    from onnx import TensorProto, helper, numpy_helper

    model = onnx.load(path)
    graph, made = model.graph, []
    for one in list(graph.initializer):
        if one.data_type != TensorProto.FLOAT or len(one.dims) < 2 or np.prod(one.dims) < 8192:
            continue
        weights, best = numpy_helper.to_array(one), None
        for axis in range(min(2, weights.ndim)):
            others = tuple(k for k in range(weights.ndim) if k != axis)
            step = np.maximum(np.abs(weights).max(others, keepdims=True), 1e-12) / 127
            whole = np.round(weights / step)
            wrong = np.square(whole * step - weights).sum()
            if best is None or wrong < best[0]:
                best = wrong, whole.astype(np.int8), step.astype(np.float32)
        names = [one.name + part for part in ("_bytes", "_step", "_single")]
        made += [helper.make_node("Cast", [names[0]], [names[2]], to=TensorProto.FLOAT),
                 helper.make_node("Mul", [names[2], names[1]], [one.name])]
        graph.initializer.remove(one)
        graph.initializer.extend([numpy_helper.from_array(best[1], names[0]), numpy_helper.from_array(best[2], names[1])])
    nodes = made + list(graph.node)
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
