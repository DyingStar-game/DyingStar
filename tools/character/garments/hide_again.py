"""Hide more of the skin that garments already made cover: what lies close under the cloth, well inside its edges.

MakeHuman's own hide groups stop some 3 cm short of a collar or a cuff: a strong neck came through the shirt there. A
point of the skin is under the cloth when the cloth is right before it (a ray along its normal meets it within REACH);
it is hidden when all the skin within HEM of it is under the cloth too, so that the skin goes on under every edge.

usage: python3 -I tools/character/garments/hide_again.py build/character/human_bank.npz <file.dsgarment> ...

Adds to what each file hid. Then import them again (godot --headless --import).
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import garment_bind as gb  # noqa: E402

REACH = 0.015  # m
HEM = 0.019
BEHIND = 0.003  # m: cloth this far inside the skin still covers it


def before(points, normals, a, b, c):
    """Whether a triangle (a, b, c) stands before each point, within REACH along its normal."""
    e1, e2 = b - a, c - a
    out = np.zeros(len(points), dtype=bool)
    for i in range(0, len(points), 64):
        o, n = points[i:i + 64, None], normals[i:i + 64, None]
        h = np.cross(n, e2[None])
        det = (e1[None] * h).sum(-1)
        f = 1.0 / np.where(np.abs(det) > 1e-14, det, np.inf)
        s = o - a[None]
        u = f * (s * h).sum(-1)
        q = np.cross(s, e1[None])
        v = f * (n * q).sum(-1)
        t = f * (e2[None] * q).sum(-1)
        out[i:i + 64] = ((u >= 0) & (v >= 0) & (u + v <= 1) & (t > -BEHIND) & (t < REACH) & (f != 0)).any(1)
    return out


def under_cloth(body, points, tris, hidden):
    """The skin well under a garment (bool per body vertex), what it hides already being so."""
    skin = np.nonzero(body.skin_mask)[0]
    asked = skin[~hidden[skin]]
    asked = asked[gb.knn(body.points[asked], points[np.unique(tris)], 1)[0][:, 0] < 0.03]
    covered = hidden.copy()
    covered[asked] = before(body.points[asked], body.normals[asked], *(points[tris[:, k]] for k in range(3)))
    bare = skin[~covered[skin]]
    under = skin[covered[skin]]
    out = np.zeros(len(body.points), dtype=bool)
    if len(bare) and len(under):
        out[under[gb.knn(body.points[under], body.points[bare], 1)[0][:, 0] > HEM]] = True
    return out


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    body = gb.Body.from_bank(dict(np.load(sys.argv[1], allow_pickle=True)))
    for path in sys.argv[2:]:
        arrays, meta = gb.read_garment(path)
        hidden = np.zeros(len(body.points), dtype=bool)
        hidden[arrays["delete"]] = True
        tris = arrays["vertex"][arrays["index"]].reshape(-1, 3).astype(np.int64)
        more = under_cloth(body, gb.fit(body.points, arrays), tris, hidden)
        print(f"{os.path.basename(path)}: {hidden.sum()} -> {(hidden | more).sum()} skin vertices hidden")
        arrays["delete"] = np.nonzero(hidden | more)[0].astype(np.int32)
        gb.write_garment(path, arrays, meta)


if __name__ == "__main__":
    main()
