#!/usr/bin/env python3
"""The photo-to-character's faces against the NoW benchmark's scans (eval_now.tscn's model and heads), following
its evaluation (github.com/soubhiksanyal/now_evaluation) without its MPI libraries: the scan cropped about the face's
centre from its 7 landmarks, our face aligned on them, then rigidly onto the scan (ICP), and every scan vertex's
distance to our surface. "metrical": rotation and translation only, so the face's size counts (ours is the body's
true size); "nonmetrical": a scale too (the benchmark's first protocol).

Also the sliders' own limit ("sliders"): the creator's shape sliders fitted straight to each scan -- what no photo
reading can beat; if it is far from 0, the sliders lack what real faces have.

    python3 eval_now.py --now ~/datasets/now --heads <dir>   (dir: what eval_now.tscn's --model and --heads write)
"""
import argparse
import glob
import json
import os
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from scipy.optimize import lsq_linear
from scipy.spatial import cKDTree

BASES = ("default_male", "default_female")
KINDS = ("mean", "front", "sides")
# nearest_face(): how far a scan's points are from the skin (mm), how many of them say something of their own, how much each says of where
# along the skin it is, and a landmark placed by hand (1/mm).
NOISE, SAYS, ALONG, BY_LANDMARKS = 0.35, 400.0, 0.12, 0.6


def load_model(stem):
    info = json.load(open(stem + ".json"))
    v = info["vertices"]
    blob = np.fromfile(stem + ".f32", dtype=np.float32).reshape(-1, v, 3).astype(np.float64) * 1000.0  # mm
    return {"base": blob[0], "deltas": blob[1:], "tri": np.array(info["triangles"]).reshape(-1, 3), "keys": info["keys"],
            "lmk": info["landmarks"], "ranges": np.array(info["ranges"])}


def mesh_of(model, weights):
    w = np.array([weights.get(k, 0.0) for k in model["keys"]])
    return model["base"] + np.einsum("k,kvc->vc", w, model["deltas"])


def landmarks_of(model, v):
    return np.array([sum(v[i] * b for i, b in corner) for corner in model["lmk"]])


def load_obj(path):
    vs, fs = [], []
    for line in open(path):
        if line.startswith("v "):
            vs.append([float(x) for x in line.split()[1:4]])
        elif line.startswith("f "):
            fs.append([int(x.split("/")[0]) - 1 for x in line.split()[1:4]])
    return np.array(vs), np.array(fs)


def normals_of(v, tri):
    """The way the skin faces at each vertex."""
    out, area = np.zeros_like(v), np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]])
    for corner in range(3):
        np.add.at(out, tri[:, corner], area)
    return out / np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-12)


def load_pp(path):
    out = []
    for line in open(path):
        if "<point" in line:
            attrs = dict(part.split("=", 1) for part in line.replace("/>", "").split() if "=" in part)
            out.append([float(attrs[c].strip('"')) for c in "xyz"])
    return np.array(out[:7])


def crop(scan_v, lmk):
    nose_bottom = lmk[4]
    bridge = 0.5 * (lmk[1] + lmk[2])
    centre = nose_bottom + 0.3 * (bridge - nose_bottom)
    radius = 1.4 * (np.linalg.norm(lmk[0] - lmk[3]) + np.linalg.norm(bridge - nose_bottom)) / 2
    return scan_v[np.linalg.norm(scan_v - centre, axis=1) <= radius]


def similarity(src, dst, scale):
    """R, s, t taking src onto dst (least squares; Umeyama), s = 1 without scale."""
    ms, md = src.mean(0), dst.mean(0)
    a, b = src - ms, dst - md
    u, sig, vt = np.linalg.svd(b.T @ a)
    d = np.sign(np.linalg.det(u @ vt))
    fix = np.diag([1.0, 1.0, d])
    r = u @ fix @ vt
    s = (sig * np.diag(fix)).sum() / (a ** 2).sum() if scale else 1.0
    return r, s, md - s * r @ ms


def closest_on_mesh(points, v, tri, tree=None, k=12):
    """Per point: its nearest point on the mesh, the triangle and barycentrics (searching the k nearest triangles)."""
    centroids = v[tri].mean(1)
    tree = cKDTree(centroids)
    _, cand = tree.query(points, k=k)
    a, b, c = v[tri[cand, 0]], v[tri[cand, 1]], v[tri[cand, 2]]
    p = points[:, None, :]
    q, bary = _closest_on_triangles(p, a, b, c)
    d = np.linalg.norm(q - p, axis=2)
    best = d.argmin(1)
    rows = np.arange(len(points))
    return q[rows, best], cand[rows, best], bary[rows, best], d[rows, best]


def _closest_on_triangles(p, a, b, c):
    """Ericson's closest point on triangle, vectorised; returns the points and their barycentrics (u, v, w)."""
    ab, ac, ap = b - a, c - a, p - a
    d1, d2 = (ab * ap).sum(-1), (ac * ap).sum(-1)
    bp = p - b
    d3, d4 = (ab * bp).sum(-1), (ac * bp).sum(-1)
    cp = p - c
    d5, d6 = (ab * cp).sum(-1), (ac * cp).sum(-1)
    va = d3 * d6 - d5 * d4
    vb = d5 * d2 - d1 * d6
    vc = d1 * d4 - d3 * d2
    eps = 1e-12
    denom = 1.0 / np.maximum(va + vb + vc, eps)
    v = vb * denom
    w = vc * denom
    u = 1 - v - w
    bary = np.stack([u, v, w], -1)
    # regions
    def setb(mask, uu, vv, ww):
        bary[mask] = np.stack([uu[mask], vv[mask], ww[mask]], -1)
    one, zero = np.ones_like(d1), np.zeros_like(d1)
    vab = d1 / np.where(np.abs(d1 - d3) > eps, d1 - d3, eps)
    vac = d2 / np.where(np.abs(d2 - d6) > eps, d2 - d6, eps)
    wbc = (d4 - d3) / np.where(np.abs((d4 - d3) + (d5 - d6)) > eps, (d4 - d3) + (d5 - d6), eps)
    m_bc = (va <= 0) & ((d4 - d3) >= 0) & ((d5 - d6) >= 0)
    setb(m_bc, zero, 1 - wbc, wbc)
    m_ac = (vb <= 0) & (d2 >= 0) & (d6 <= 0)
    setb(m_ac, 1 - vac, zero, vac)
    m_ab = (vc <= 0) & (d1 >= 0) & (d3 <= 0)
    setb(m_ab, 1 - vab, vab, zero)
    m_c = (d6 >= 0) & (d5 <= d6)
    setb(m_c, zero, zero, one)
    m_b = (d3 >= 0) & (d4 <= d3)
    setb(m_b, zero, one, zero)
    m_a = (d1 <= 0) & (d2 <= 0)
    setb(m_a, one, zero, zero)
    q = bary[..., 0:1] * a + bary[..., 1:2] * b + bary[..., 2:3] * c
    return q, bary


def by_landmarks(ours, theirs, scale):
    """Our 7 landmarks moved onto a scan's, whose two sides may be the other way round: their order, and similarity()'s."""
    found = []
    for order in ([0, 1, 2, 3, 4, 5, 6], [3, 2, 1, 0, 4, 6, 5]):
        r, s, t = similarity(ours[order], theirs, scale)
        found.append((np.linalg.norm((s * (r @ ours[order].T)).T + t - theirs, axis=1).mean(), order, r, s, t))
    return min(found, key=lambda one: one[0])[1:]


def align(scan, scan_lmk, v, model, scale, iterations=15):
    """Our mesh's vertices v moved onto the scan: by the 7 landmarks (either side order), then rigid ICP (on a third
    of the scan's points: as good, three times quicker)."""
    scan = scan[::3]
    _, r, s, t = by_landmarks(landmarks_of(model, v), scan_lmk, scale)
    v = (s * (r @ v.T)).T + t
    for _ in range(iterations):
        q, _, _, _ = closest_on_mesh(scan, v, model["tri"])
        r, s, t = similarity(q, scan, scale)  # move the mesh's matched points onto the scan
        v = (s * (r @ v.T)).T + t
    return v


def scan_error(scan, v, model):
    return closest_on_mesh(scan, v, model["tri"])[3]


def nearest_face(scan, facing, scan_lmk, model, rounds=25):
    """The head nearest to a scan that the sliders can make, pose and sliders looked for together: laid on it, and the sliders' values.

    A scan's point tells how far it is from our skin, hardly where along it. Told from point to point (oracle()), each round kept most of
    the face it started from, and the sliders seemed to hold less of real faces than they do.
    """
    scan, facing, k = scan[::3], facing[::3], len(model["keys"])
    order, turn, _, shift = by_landmarks(landmarks_of(model, model["base"]), scan_lmk, False)
    w, corners = np.zeros(k), [model["lmk"][i] for i in order]
    marked = np.array([sum(model["deltas"][:, i] * b for i, b in corner) for corner in corners])  # (7, k, 3)
    for lap in range(rounds):
        v = (model["base"] + np.tensordot(w, model["deltas"], 1)) @ turn.T + shift
        q, tri, bary, far = closest_on_mesh(scan, v, model["tri"])
        idx = model["tri"][tri]
        ours = (normals_of(v, model["tri"])[idx] * bary[..., None]).sum(1)
        ours /= np.maximum(np.linalg.norm(ours, axis=1, keepdims=True), 1e-9)
        count = np.clip(((ours * facing).sum(1) - 0.3) / 0.4, 0, 1) / (1 + (far / 2) ** 2)  # (eyes, nostrils, hair)
        count = np.sqrt(count * SAYS / len(scan)) / NOISE
        moves = np.einsum("nj,knjc->nkc", bary, model["deltas"][:, idx]) @ turn.T
        square, right = np.zeros((k + 6, k + 6)), np.zeros(k + 6)

        def ask(at, move, way, off, weight):
            rows = np.c_[np.einsum("nkc,nc->nk", move, way), np.cross(at - shift, way), way] * weight[:, None]
            return rows.T @ rows, rows.T @ ((off * way).sum(1) * weight)
        aside = np.cross(facing, [0, 1, 0])
        aside /= np.maximum(np.linalg.norm(aside, axis=1, keepdims=True), 1e-6)
        on = np.array([sum(v[i] * b for i, b in corner) for corner in corners])
        for told in ([ask(q, moves, facing, scan - q, count)]
                     + [ask(q, moves, way, scan - q, count * ALONG) for way in (aside, np.cross(facing, aside))]
                     + [ask(on, marked @ turn.T, np.tile(axis, (7, 1)), scan_lmk - on, np.full(7, BY_LANDMARKS)) for axis in np.eye(3)]):
            square, right = square + told[0], right + told[1]
        square[np.diag_indices(k)] += 1.0  # (a slider's usual reach, 1)
        right[:k] -= w
        x = np.linalg.solve(square + 1e-9 * np.eye(k + 6), right) * (0.8 if lap < rounds - 3 else 1.0)
        w = np.clip(w + x[:k], -model["ranges"], model["ranges"])
        angle = np.linalg.norm(x[k:k + 3])
        a, b, c = x[k:k + 3] / max(angle, 1e-12)
        cross = np.array([[0, -c, b], [c, 0, -a], [-b, a, 0]])
        turn = (np.eye(3) + np.sin(angle) * cross + (1 - np.cos(angle)) * cross @ cross) @ turn
        shift = shift + x[k + 3:]
    return (model["base"] + np.tensordot(w, model["deltas"], 1)) @ turn.T + shift, dict(zip(model["keys"], w))


def oracle(scan, scan_lmk, model, scale, rounds=8, ridge=1e-3):
    """The shape sliders fitted to a tracked mesh, point to point (bounded by their ranges), and the alignment in turn (ava_targets.py)."""
    weights = {}
    lo, hi = -model["ranges"], model["ranges"]
    full = scan
    scan = scan[::3]
    v = align(scan, scan_lmk, mesh_of(model, weights), model, scale)
    k = len(model["keys"])
    for _ in range(rounds):
        # Pose of the current mesh relative to the model frame: refit it from the aligned mesh.
        raw = mesh_of(model, weights)
        r, s, t = similarity(raw, v, True if scale else False)
        q, tri_i, bary, _ = closest_on_mesh(scan, v, model["tri"])
        idx = model["tri"][tri_i]  # (n, 3)
        # Each scan point p ~ s R (sum_b b (base + D w)) + t: linear in w.
        base_pts = np.einsum("nj,njc->nc", bary, model["base"][idx])
        d = np.einsum("nj,knjc->nkc", bary, model["deltas"][:, idx])  # (n, k, 3)
        a = s * np.einsum("cd,nkd->nck", r, d).reshape(-1, k)
        b = (scan - (s * (r @ base_pts.T)).T - t).reshape(-1)
        a = np.vstack([a, np.sqrt(ridge * len(scan)) * np.eye(k)])
        b = np.concatenate([b, np.zeros(k)])
        sol = lsq_linear(a, b, bounds=(lo, hi), lsmr_tol="auto", max_iter=200).x
        weights = dict(zip(model["keys"], sol))
        v = align(full, scan_lmk, mesh_of(model, weights), model, scale, iterations=8)
    return v, weights


def summary(name, distances):
    d = np.concatenate(distances) if distances else np.array([np.nan])
    return f"{name:34s} median {np.median(d):.3f} mean {np.mean(d):.3f} std {np.std(d):.3f} mm"


def scan_of(now, person):
    """A person's scan, cropped, the way it faces at each point (over a millimetre or so), and its 7 landmarks."""
    folder = os.path.join(now, "scans", person)
    obj = [f for f in os.listdir(folder) if f.endswith(".obj")][0]
    marks = load_pp(os.path.join(now, "scans_lmks_onlypp", person, obj.replace(".obj", "_picked_points.pp")))
    v, tri = load_obj(os.path.join(folder, obj))
    scan, normals = crop(v, marks), normals_of(v, tri)
    facing = np.array([normals[near].sum(0) for near in cKDTree(v).query_ball_point(scan, 1.2)])
    return scan, facing / np.maximum(np.linalg.norm(facing, axis=1, keepdims=True), 1e-9), marks


def errors_of(job):
    """One person's distances to their scan: per head made of their photos, and the sliders' own limit."""
    person, female, args = job
    model = load_model(os.path.join(args.heads, "model_" + BASES[int(female)]))
    scale = args.protocol == "nonmetrical"
    scan, facing, marks = scan_of(args.now, person)
    out = {"sliders": scan_error(scan, nearest_face(scan, facing, marks, model)[0], model)}
    for kind in KINDS:
        path = os.path.join(args.heads, f"{person}_{kind}.f32")
        if os.path.exists(path):
            face = model["base"].copy()  # (the model holds a few vertices more: its landmarks' beside the face)
            made = np.fromfile(path, dtype=np.float32).reshape(-1, 3)
            face[:len(made)] = made
            out[kind] = scan_error(scan, align(scan, marks, face, model, scale), model)
    return person, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--now", default=os.path.expanduser("~/datasets/now"))
    ap.add_argument("--heads", required=True)
    ap.add_argument("--protocol", default="metrical", choices=("metrical", "nonmetrical"))
    args = ap.parse_args()
    people = {}
    for path in sorted(glob.glob(os.path.join(args.heads, "heads_*.json"))):
        people.update(json.load(open(path)))
    with ProcessPoolExecutor(max(os.cpu_count() // 2, 1)) as pool:
        done = list(pool.map(errors_of, [(person, read["female"], args) for person, read in sorted(people.items())]))
    for person, found in done:
        print(person[-8:], " | ".join(f"{kind} {np.mean(d):.2f}" for kind, d in found.items()))
    print(f"\n{args.protocol}, {len(people)} people:")
    for kind in ("sliders", *KINDS):
        errors = [found[kind] for _, found in done if kind in found]
        print(summary(f"{kind} ({len(errors)})", errors), f"a person's mean {np.mean([d.mean() for d in errors]):.3f}")


if __name__ == "__main__":
    sys.exit(main())
