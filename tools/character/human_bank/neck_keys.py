"""The shapes of a neck, as keys of the character bank: the base body's is a smooth tube, whoever wears it.

  Neck_Tendon_Left, Neck_Tendon_Right   the sternomastoids, from behind the ear to the top of the breastbone, with the hollows
                                        on either side of each (Left: the character's, +X)
  Neck_Hollow                           the pit over the breastbone, the collarbones and the hollows behind them
  Neck_Larynx                           the Adam's apple and the ring under it

Drawn on the base body from anatomy's landmarks (below: angles round the neck from its front, heights), pushed along the
skin's normals. How much of each a person has: HumanMacros.neck_stack (sex, age, build); a head that strains also swells
its tendons (HumanBuilder.LIFE_SHAPES). None is a slider.

    python3 -I neck_keys.py build/character/human_bank.npz
    # then pack the bank (pack_human_bank.tscn)

A run replaces the previous run's keys.
"""
import os
import sys

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "flame"))  # transfer_flame: the bank's target encoding

AXIS_Z = -55.0  # mm: the neck's axis, behind its front
# A sternomastoid: (angle from the front in degrees, height mm), how high it stands (mm) and how wide it is (standard
# deviation, mm), from the bone behind the ear to the breastbone.
TENDON = ((97, 1556, 0.4, 9.0), (80, 1533, 1.6, 8.5), (60, 1510, 3.0, 7.5), (38, 1484, 4.0, 6.2), (21, 1463, 4.6, 5.2),
          (12.5, 1451, 4.2, 4.6), (10, 1443, 0.6, 4.6))
# Its second root, on the collarbone.
SECOND_ROOT = ((60, 1506, 0.2, 7.0), (52, 1484, 1.3, 6.5), (45, 1464, 1.9, 5.5), (41, 1452, 1.0, 5.0))
# The hollows beside it: how far from its crest (mm), how deep, how wide; towards the throat, then towards the nape.
BESIDE = ((-15.0, 1.8, 6.5), (16.0, 1.5, 7.0))
# A collarbone: (x, height), how high it stands and how wide.
COLLARBONE = ((15, 1440, 1.6, 6.0), (35, 1436, 3.0, 5.8), (60, 1431.5, 3.6, 5.6), (90, 1433, 3.4, 5.6), (120, 1436, 2.4, 6.0),
              (150, 1440, 0.4, 7.0))
# Pits: x, height, depth (mm, less than 0: a bump), spread sideways and up (mm).
PIT = (0.0, 1449.0, 6.0, 7.5, 8.5)
BEHIND_COLLARBONE = (62.0, 1449.0, 4.5, 17.0, 8.0)
# The larynx: how high it stands, half its width, its spread above and below its crest; then the ring under it.
LARYNX = (1483.0, 6.0, 13.0, 5.5, 13.0)
LARYNX_RING = (1463.0, 1.6, 11.0, 4.5)


def normals(points, triangles):
    a, b, c = (points[triangles[:, k]] for k in range(3))
    face = np.cross(b - a, c - a)
    out = np.zeros_like(points)
    for k in range(3):
        np.add.at(out, triangles[:, k], face)
    return out / np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-12)


def bell(x):
    return np.exp(-0.5 * x * x)


class Skin:
    """The base body's front, from the chest to the ears (mm)."""

    def __init__(self, bank):
        self.all = bank["base"].astype(np.float64) * 1000.0
        zones = [str(z) for z in bank["zone_names"]]
        first, index = bank["zone_vertex_ptr"], bank["zone_index_ptr"]
        z = [zones.index("Face"), zones.index("Torso")]
        triangles = np.concatenate([bank["body_vertex"][first[k] + bank["body_index"][index[k]:index[k + 1]]].reshape(-1, 3) for k in z])
        self.ids = np.unique(triangles)
        self.ids = self.ids[(self.all[self.ids, 1] > 1380.0) & (self.all[self.ids, 1] < 1580.0) & (np.abs(self.all[self.ids, 0]) < 190.0)]
        self.at = self.all[self.ids]
        out = normals(self.all, triangles)
        if (out[self.ids] * (self.at - [0.0, 1480.0, AXIS_Z])).sum(1).mean() < 0.0:
            out = -out
        self.out = out[self.ids]
        self.angle = np.degrees(np.arctan2(self.at[:, 0], self.at[:, 2] - AXIS_Z))
        self.round = np.hypot(self.at[:, 0], self.at[:, 2] - AXIS_Z)

    def on_neck(self, angle, height):
        """The point of the neck's skin at an angle from its front and a height."""
        far = ((self.angle - angle) * 0.96) ** 2 + (self.at[:, 1] - height) ** 2
        near = np.argsort(far)[:4]
        r = np.average(self.round[near], weights=1.0 / (far[near] + 1.0))
        a = np.radians(angle)
        return np.array([r * np.sin(a), height, AXIS_Z + r * np.cos(a)])

    def on_chest(self, x, height):
        front = self.at[:, 2] > -80.0
        far = np.where(front, (self.at[:, 0] - x) ** 2 + (self.at[:, 1] - height) ** 2, 1e9)
        near = np.argsort(far)[:4]
        return np.array([x, height, np.average(self.at[near, 2], weights=1.0 / (far[near] + 1.0))])

    def along(self, places, stations):
        """For every vertex: its distance (mm) to the smooth line through the places, and there the line's height and width."""
        places = np.array(places)
        t = np.r_[0.0, np.cumsum(np.linalg.norm(np.diff(places, axis=0), axis=1))]
        fine = np.linspace(0.0, t[-1], 400)
        line = PchipInterpolator(t, places)(fine)
        stands, wide = (PchipInterpolator(t, [s[k] for s in stations])(fine) for k in (2, 3))
        away, nearest = cKDTree(line).query(self.at)
        return away, line[nearest], stands[nearest], wide[nearest]


def tendon(skin, side):
    """One sternomastoid (side 1: the character's left)."""
    where = [skin.on_neck(side * a, h) for a, h, _, _ in TENDON]
    away, crest, stands, wide = skin.along(where, TENDON)
    out = stands * bell(away / wide)
    towards_nape = np.sign(side * (skin.angle - np.degrees(np.arctan2(crest[:, 0], crest[:, 2] - AXIS_Z))))
    for off, deep, spread in BESIDE:
        out -= deep * stands / 4.6 * bell((away * towards_nape - off) / spread) * (stands > 0.5)
    away, _, stands, wide = skin.along([skin.on_neck(side * a, h) for a, h, _, _ in SECOND_ROOT], SECOND_ROOT)
    return np.maximum(out, out * 0.4 + stands * bell(away / wide)) * (side * skin.at[:, 0] > -12.0)


def hollow(skin, tendons):
    x, y = skin.at[:, 0], skin.at[:, 1]
    front = skin.at[:, 2] > -85.0
    out = np.zeros(len(x))
    for side in (1.0, -1.0):
        away, _, stands, wide = skin.along([skin.on_chest(side * a, h) for a, h, _, _ in COLLARBONE], COLLARBONE)
        out += stands * bell(away / wide)
        cx, cy, deep, sx, sy = BEHIND_COLLARBONE
        out -= deep * bell((x - side * cx) / sx) * bell((y - cy) / sy) * (1.0 - np.clip(stands * bell(away / wide) / 2.0, 0.0, 1.0))
    cx, cy, deep, sx, sy = PIT
    out -= deep * bell((x - cx) / sx) * bell((y - cy) / sy) * (1.0 - np.clip(tendons / 4.0, 0.0, 1.0))
    return out * front


def larynx(skin):
    x, y = skin.at[:, 0], skin.at[:, 1]
    crest, stands, half, above, below = LARYNX
    keel = np.clip(1.0 - np.abs(x) / half, 0.0, 1.0) ** 1.2
    out = stands * keel * bell((y - crest) / np.where(y > crest, above, below))
    crest, stands, half, spread = LARYNX_RING
    out += stands * bell(x / half) * bell((y - crest) / spread)
    return out * (skin.at[:, 2] > -40.0)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    from transfer_flame import encode, read_targets, write_targets
    bank = dict(np.load(sys.argv[1], allow_pickle=True))
    skin = Skin(bank)
    left, right = tendon(skin, 1.0), tendon(skin, -1.0)
    keys = {"Neck_Tendon_Left": left, "Neck_Tendon_Right": right, "Neck_Hollow": hollow(skin, left + right), "Neck_Larynx": larynx(skin)}
    targets = [t for t in read_targets(bank) if t[0] not in keys]
    for name, push in keys.items():
        delta = np.zeros_like(skin.all)
        delta[skin.ids] = skin.out * np.where(np.abs(push) > 0.02, push, 0.0)[:, None] / 1000.0
        targets.append((name, *encode(delta)))
        print(f"{name}: from {push.min():.1f} to {push.max():.1f} mm, {int((np.abs(push) > 0.02).sum())} vertices")
    write_targets(bank, targets)
    np.savez_compressed(sys.argv[1], **bank)


if __name__ == "__main__":
    main()
