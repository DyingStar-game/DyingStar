"""What every face of the game shares and real ones correct: the eyes' surroundings, and what age does, a woman's and a man's.

    python base_shapes.py

-> base_shapes.npz: Eyes_Real_Male, Eyes_Real_Female, Age_Face_Male, Age_Face_Female, one field each.

The base model's eyes were set too shallow, their inner corner too far from the nose. Ageing is read as a slope over the 256
people's own ages, origins, beards and parted lips told apart, over the 55 years from 30 to 85.
"""
import numpy as np

import ava_heads as ava
import head
import lay
from people import GROUPS, People

EYES = "Eyes_Real_"
YOUNG = 40            # the bases the eyes are set on: before what age adds
OLD_AGE_DECADES = 5.5
OWN_SHARE = 0.6       # what of the difference between men's ageing and women's is believed: few people, much noise


def inner_corner(face, anchors, x, side):
    name = "left" if side > 0 else "right"
    p = np.array([(x[face.local[v]] * b[:, None]).sum(0) for t, _, v, b in anchors if t.startswith(name)])
    return p[np.abs(p[:, 0]).argmin()]


def eyes_of(people, anchors, skin, sex):
    """What takes the plain face of a sex to the mean of its people, around the eyes alone."""
    face = people.head
    base = people.bases[sex & (people.age < YOUNG)].mean(0)
    heads = np.load(head.work("heads.npz"))["heads"][sex].astype(float).mean(0)
    mean = people.captured[sex].mean(0)
    u, known = np.zeros_like(base), np.zeros(face.n)
    for side in (1, -1):
        x, up = base[:, 0] * side - head.EYE[0], base[:, 1] - head.EYE[1]
        on = people.told & people.seen & (base[:, 0] * side > 0)
        # The real mean is laid by the eye's opening, the brow and the cheek: what stays right on the base.
        ring = on & (((x > -8) & (x < 13.5) & (abs(up) < 7.5)) | ((up > 17) & (up < 27) & (x > -12) & (x < 18))
                     | ((up < -11) & (up > -27) & (x > -9) & (x < 18)))
        weight = face.area * np.where(abs(up) < 7.5, 8.0, 1.0)
        r, t = head.rigid(mean[ring], base[ring], weight[ring])
        for _ in range(2):
            near = head.closest_on_mesh(base[ring], heads @ r.T + t, skin)[0]
            r2, t2 = head.rigid(np.where((abs(up[ring]) < 7.5)[:, None], mean[ring] @ r.T + t, near), base[ring], weight[ring])
            r, t = r2 @ r, r2 @ t + t2
        around = on & (x > -30) & (x < 16) & (up > -30) & (up < 30)
        to = np.zeros_like(base)
        to[around] = head.closest_on_mesh(base[around], heads @ r.T + t, skin)[0] - base[around]
        # The inner corner 2 mm nearer the nose and forward (the iris at 55 % of the opening, as on 9 110 photos), its small
        # pink mound carried along.
        corner = inner_corner(face, anchors, base, side)
        cx = corner[0] * side
        ox, oy = base[:, 0] * side, base[:, 1]
        px = np.clip(ox, cx, 28.0)
        py = corner[1] + (1634.2 - corner[1]) * np.clip((px - cx) / 12, 0, 1)
        carried = (1 - head.step(2.0, 9.0, np.hypot((ox - px) * 0.55, oy - py))) * (1 - head.step(-7, -4, x))
        away = head.step(0, 9, cx - ox)
        by = np.stack([-2.0 * side * (1 - away), 0.3 * (1 - away), 1.7 * (1 - 0.35 * away)], 1) * (1 - head.step(-13.8, -5.0, x))[:, None]
        d = carried[:, None] * by + (1 - carried[:, None]) * to
        inside = head.step(-28, -18, x)
        share = np.where(up > 0, inside * (1 - head.step(8, 19, x)) * (1 - head.step(13, 23, up)),
                         inside * (1 - head.step(-6, 7, x)) * head.step(-24, -13, up))
        share = np.maximum(share, carried)
        k = (around | (carried > 0.5)) & (base[:, 0] * side > 0) & (base[:, 2] > 40)
        u[k], known[k] = (d * share[:, None])[k], 1
    far = np.hypot(np.minimum(abs(base[:, 0] - head.EYE[0]), abs(base[:, 0] + head.EYE[0])), base[:, 1] - head.EYE[1]) > 34
    return face.on_eyes(base, face.even(face.extend(u, np.where(far, 0.3, known), 1.5)))


def slope(people, sex):
    """What ten years do to a face of this sex: a field."""
    i = np.flatnonzero(sex)
    laid = people.captured[i]
    mean = laid.mean(0)
    for _ in range(3):
        out = []
        for p in people.captured[i]:
            r, _, t = head.similarity(p[people.seen], mean[people.seen], False)
            out.append((r @ p.T).T + t)
        laid = np.array(out)
        mean = laid.mean(0)
    groups = np.eye(len(GROUPS))[people.group[i]]
    apart = np.clip(people.lips_apart[i], 0, 4)
    told = np.c_[(people.age[i] - 35) / 10, apart - apart.mean(), groups[:, groups.sum(0) > 0]]
    if people.beard[i].any():
        told = np.c_[told, people.beard[i], people.beard[i] ** 2]
    y = laid.reshape(len(i), -1)
    left = y - told @ np.linalg.lstsq(told, y, rcond=None)[0]
    odd = (left ** 2).mean(1)
    weighed = told * (1 / (1 + odd / np.median(odd)))[:, None]  # whom the fit follows badly counts less
    return np.linalg.solve(told.T @ weighed, weighed.T @ y)[0].reshape(-1, 3)


def ageing(people):
    face = people.head
    known = people.sure.astype(float)
    men, women = (face.even(face.extend(slope(people, sex), known, 6.0)) for sex in (people.male, ~people.male))
    out = {}
    for name, way in (("Male", 1), ("Female", -1)):
        u = ((men + women) / 2 + way * OWN_SHARE * (men - women) / 2) * OLD_AGE_DECADES
        # The head keeps its place: what the eyes do as a whole is taken off.
        p = face.rest
        near = np.exp(-((abs(p[:, 0]) - head.EYE[0]) ** 2 + (p[:, 1] - head.EYE[1]) ** 2) / (2 * 14.0 ** 2)) * face.area * known
        whole = (u * near[:, None]).sum(0) / near.sum()
        whole[0] = 0
        u = (u - whole * (1 - face.still)[:, None]) * (1 - face.still)[:, None]
        out["Age_Face_" + name] = face.on_eyes(p, u, 9.0)
        print("Age_Face_%s: %.1f mm rms over the face" % (name, people.rms(out["Age_Face_" + name][None])))
    return out


def main():
    face = head.Face()
    skin = ava.mesh_faces(skin=True)
    people = People(face, but=(EYES,))
    out = {}
    for name, sex in (("Male", people.male), ("Female", ~people.male)):
        out[EYES + name] = eyes_of(people, lay.read_anchors(), skin, sex)
        print("%s%s: %.1f mm at most" % (EYES, name, np.linalg.norm(out[EYES + name], axis=1).max()))
    out.update(ageing(people))
    np.savez(head.work("base_shapes.npz"), **out)


if __name__ == "__main__":
    main()
