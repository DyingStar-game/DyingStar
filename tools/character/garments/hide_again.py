"""What of the skin garments already made take away, seen again: more where it lies close under the cloth, less where one could
look at it under an edge.

A triangle of the body goes as soon as one of its corners is hidden. Two faults of MakeHuman's own hide groups:
- they stop some 3 cm short of a collar or a cuff: a strong neck came through the shirt there. A point of the skin is under the
  cloth when the cloth is right before it (a ray along its normal meets it within REACH); it is hidden too when all the skin
  within HEM of it is under the cloth;
- a large triangle hidden by its far corner left a hole right at the edge, black beside the neck. A triangle is drawn all the
  same (a garment's "shown") when some of it has no cloth before it, or can be seen under the edge from aside.

usage: python3 -I tools/character/garments/hide_again.py build/character/human_bank.npz <file.dsgarment> ...

Sets what each file hides and shows; run again, it changes nothing. Then import them again (godot --headless --import).
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import garment_bind as gb  # noqa: E402

REACH = 0.015  # m
HEM = 0.019
BEHIND = 0.003  # m: cloth this far inside the skin still covers it
# Skin is open to the eye when no cloth stands LOOSE before it (m), nor THROUGH behind: skin that came through its cloth.
LOOSE = 0.05
THROUGH = 0.02
ASIDE = np.radians(55)  # how far from its normal a point of the skin is looked at from, all round
AROUND = 8
FAR = 0.15  # m: cloth farther than this along such a look is not in its way
TIGHT = 0.004  # m: under a cloth this near, what one sees from aside is a hem's thickness, and a stronger body comes through
# Where a triangle is looked at: 21 points over it, its corners included (barycentric).
SPOTS = np.array([[5 - i - j, i, j] for i in range(6) for j in range(6 - i)]) / 5.0


def before(points, normals, cloth, reach=REACH, behind=BEHIND):
    """Whether a triangle of the cloth (its corners a, b, c) stands before each point, within reach along its normal, or that
    far behind. Neighbours in the list should be neighbours in space: each block of points only looks at the triangles round
    it."""
    a, b, c = cloth
    low, high = np.minimum(np.minimum(a, b), c), np.maximum(np.maximum(a, b), c)
    e1, e2 = b - a, c - a
    out = np.zeros(len(points), dtype=bool)
    for i in range(0, len(points), 64):
        ends = np.concatenate([points[i:i + 64] - behind * normals[i:i + 64], points[i:i + 64] + reach * normals[i:i + 64]])
        near = ((high >= ends.min(0)) & (low <= ends.max(0))).all(1)
        if not near.any():
            continue
        o, n = points[i:i + 64, None], normals[i:i + 64, None]
        h = np.cross(n, e2[None, near])
        det = (e1[None, near] * h).sum(-1)
        f = 1.0 / np.where(np.abs(det) > 1e-14, det, np.inf)
        s = o - a[None, near]
        u = f * (s * h).sum(-1)
        q = np.cross(s, e1[None, near])
        v = f * (n * q).sum(-1)
        t = f * (e2[None, near] * q).sum(-1)
        out[i:i + 64] = ((u >= 0) & (v >= 0) & (u + v <= 1) & (t > -behind) & (t < reach) & (f != 0)).any(1)
    return out


def under_cloth(body, points, cloth, hidden):
    """The skin well under a garment (bool per body vertex), what it hides already being so."""
    skin = np.nonzero(body.skin_mask)[0]
    asked = skin[~hidden[skin]]
    asked = asked[gb.knn(body.points[asked], points, 1)[0][:, 0] < 0.03]
    covered = hidden.copy()
    covered[asked] = before(body.points[asked], body.normals[asked], cloth)
    bare = skin[~covered[skin]]
    under = skin[covered[skin]]
    out = np.zeros(len(body.points), dtype=bool)
    if len(bare) and len(under):
        out[under[gb.knn(body.points[under], body.points[bare], 1)[0][:, 0] > HEM]] = True
    return out


def shown_at_edges(body, cloth, hidden):
    """The triangles (numbers in body.tris) with a hidden corner that one can look at all the same."""
    skin = body.skin_mask[body.tris].all(1)
    gone = hidden[body.tris].any(1) & skin
    drawn_near = gb.dilate(body.skin_mask & ~hidden, body.skin_tris, 8)[body.tris].any(1)
    asked = np.nonzero(skin & drawn_near & gb.dilate(hidden, body.skin_tris, 3)[body.tris].any(1))[0]
    corners = body.tris[asked]
    spots = np.einsum("sk,tkd->tsd", SPOTS, body.points[corners])
    normals = np.einsum("sk,tkd->tsd", SPOTS, body.normals[corners])
    normals /= np.maximum(np.linalg.norm(normals, axis=2, keepdims=True), 1e-12)
    bare = ~before(spots.reshape(-1, 3), normals.reshape(-1, 3), cloth, LOOSE, THROUGH).reshape(len(asked), -1)
    if not bare.any():
        return np.zeros(0, dtype=np.int32)
    wanted = bare.any(1)
    near = gb.knn(spots.reshape(-1, 3), spots[bare], 1)[0].reshape(len(asked), -1).min(1) < HEM
    left = np.nonzero(near & ~wanted & gone[asked])[0]
    p, n = spots[left].reshape(-1, 3), normals[left].reshape(-1, 3)
    # Not skin that came through its cloth, nor right under it.
    out_of_it = ~before(p, n, cloth, LOOSE, 0.0) & before(p, n, cloth, 0.0, THROUGH) | before(p, n, cloth, TIGHT)
    across = np.cross(n, np.eye(3)[np.abs(n).argmin(1)])
    across /= np.maximum(np.linalg.norm(across, axis=1, keepdims=True), 1e-12)
    along = np.cross(n, across)
    seen = np.zeros(len(p), dtype=bool)
    for turn in np.arange(AROUND) * 2 * np.pi / AROUND:
        look = np.cos(ASIDE) * n + np.sin(ASIDE) * (np.cos(turn) * across + np.sin(turn) * along)
        seen |= ~before(p, look, cloth, FAR)
    wanted[left] = (seen & ~out_of_it).reshape(len(left), -1).any(1)
    # What is open to the eye from outside: from the skin that is drawn, spreading over what is wanted (not a fold where the
    # cloth is missing under an arm).
    drawn = np.zeros(len(body.points), dtype=bool)
    drawn[body.tris[skin & ~gone]] = True
    out = np.zeros(len(asked), dtype=bool)
    while True:
        more = wanted & ~out & gone[asked] & (drawn[corners].sum(1) >= 2)  # by an edge
        if not more.any():
            return asked[out].astype(np.int32)
        out |= more
        drawn[corners[more]] = True


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    body = gb.Body.from_bank(dict(np.load(sys.argv[1], allow_pickle=True)))
    for path in sys.argv[2:]:
        arrays, meta = gb.read_garment(path)
        hidden = np.zeros(len(body.points), dtype=bool)
        hidden[arrays["delete"]] = True
        points = gb.fit(body.points, arrays)
        tris = arrays["vertex"][arrays["index"]].reshape(-1, 3).astype(np.int64)
        cloth = [points[tris[:, k]] for k in range(3)]
        now = hidden | under_cloth(body, points[np.unique(tris)], cloth, hidden)
        shown = shown_at_edges(body, cloth, now)
        print(f"{os.path.basename(path)}: {hidden.sum()} -> {now.sum()} skin vertices hidden,"
              f" {len(arrays['shown'])} -> {len(shown)} triangles shown all the same")
        if (now != hidden).any() or not np.array_equal(shown, arrays["shown"]):
            arrays["delete"] = np.nonzero(now)[0].astype(np.int32)
            arrays["shown"] = shown
            gb.write_garment(path, arrays, meta)


if __name__ == "__main__":
    main()
