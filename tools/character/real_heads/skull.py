"""What a face's shape does to the rest of its head: the captures tell faces, not skulls (hair hid them).

The scalp follows as a whole, by an affine move -- a head of hair is one rigid mesh carried by an affine fit of its roots --
fitted on the forehead, the temples and the front of the ears, and held to real skulls: how much they differ, and the mean
length and breadth of each group's (anthropometry of adults).
"""
import numpy as np
import scipy.sparse as sp

import head
from people import GROUPS

MIDDLE = np.array([0.0, 1665.0, -38.0])
HALF = np.array([80.0, 85.0, 95.0])  # half the skull's breadth, height and length, mm
# Length and breadth of a man's and a woman's skull (mm), per FairFace group.
REAL = (((198, 154), (188, 148)), ((199, 151), (190, 146)), ((192, 155), (183, 149)), ((188, 159), (178, 153)),
        ((184, 155), (175, 149)), ((187, 148), (179, 142)), ((190, 154), (181, 147)))
SIZE = (0.983, 0.960)  # a real head's size over ours, men, women: the scale the captures are laid on ours with
# How much skulls differ, mm at half their size: rows x, y, z and the shift; columns the way they move.
SPREAD = np.array([[2.8, 0.4, 0.4], [0.8, 2.5, 1.2], [0.8, 0.8, 3.7], [0.2, 2.5, 5.0]])
NOISE = 2.0
FLAT = GROUPS.index("East Asian")  # their foreheads: the base's bulges, past what a scalp that moves as a whole can follow


class Skull:
    def __init__(self, people, targets):
        """targets: per person, what separates them from their plain body (targets.py)."""
        self.people, self.head = people, people.head
        p = self.head.rest
        self.affine = np.c_[(p - MIDDLE) / HALF, np.ones(self.head.n)]
        near_ear = head.step(54, 64, abs(p[:, 0]))
        high = head.step(1640, 1656, p[:, 1])
        self.believed = self._believed(targets)
        self.known = {}
        for sex, k in self.believed.items():
            # In front of the ears the cheek passes into the scalp over a finger's breadth.
            k = k * (1 - head.step(-4.6, -1.3, self.head.above) * np.maximum(near_ear, high))
            self.known[sex, False] = k
            self.known[sex, True] = k * (1 - head.step(1646, 1660, p[:, 1])) \
                * (1 - head.step(1634, 1652, p[:, 1]) * head.step(28, 48, abs(p[:, 0])))
        self.rims = {key: self._rim(self.believed[key[0]]) for key in self.known}

    def _believed(self, targets):
        """Per sex, how far each vertex of the captures is believed: where people differ no more than faces do."""
        people, h = self.people, self.head
        told = np.c_[np.eye(len(GROUPS))[people.group], people.male, people.age]
        y = targets.reshape(len(targets), -1)
        left = (y - told @ np.linalg.lstsq(told, y, rcond=None)[0]).reshape(targets.shape)
        outwards = (left * head.normals(h.rest, h.faces)).sum(2)
        p, out = h.rest, {}
        for man in (True, False):
            s = outwards[people.male == man].std(0)
            for _ in range(4):
                s = 0.5 * s + 0.5 * (h.blur @ s)
            k = 1 - head.step(3.7, 5.0, s)
            k = np.minimum(k, k[h.other])
            if man:
                k = np.maximum(k, 1 - head.step(1640, 1656, p[:, 1]))
            on = people.told & (h.scalp < 0.3) & (h.neck < 0.3) & (p[:, 2] > -5) & (k > 0.05) & (p[:, 1] > 1512) & (p[:, 1] < 1682)
            out[man] = np.where(on, k, 0.0)
        return out

    def _rim(self, believed):
        """What the scalp's move is fitted on: the forehead for the most part, the temples, a little of the ears' front."""
        x, y = abs(self.head.rest[:, 0]), self.head.rest[:, 1]
        r = believed * head.step(-3.4, -1.2, self.head.above) * self.head.area
        out = np.zeros(self.head.n)
        for part, share in (((x < 36) & (y > 1650), 0.6), ((x >= 36) & (y > 1640), 0.28), (y <= 1640, 0.12)):
            out += 12 * share * r * part / max((r * part).sum(), 1e-9)
        return out

    def _move(self, u, rim, want):
        """The scalp's affine move that goes with a face's field; want: what its back (z) and its sides (x) should move by."""
        out = np.zeros((4, 3))
        for k in range(3):
            a = [self.affine * np.sqrt(rim)[:, None] / NOISE, np.diag(1 / SPREAD[:, k])]
            b = [u[:, k] * np.sqrt(rim) / NOISE, np.zeros(4)]
            if want is not None and k != 1:
                a.append(np.array([[0.0, 0, -1, 1] if k == 2 else [1.0, 0, 0, 0]]) / 0.7)
                b.append([want[0 if k == 2 else 1] / 0.7])
            out[:, k] = np.linalg.lstsq(np.concatenate(a), np.concatenate(b), rcond=None)[0]
        return out

    def over(self, u, man, group, smooth, want=None):
        """A face's field over the whole head: itself where the captures tell it, the scalp's move, nothing at the neck."""
        key = (bool(man), group == FLAT)
        known, h = self.known[key], self.head
        pinned = 60 * h.still ** 3

        def matrix():
            return sp.diags(known + pinned + 1e-7) + smooth * h.bending + 1e-4 * h.laplacian
        scalp = self.affine @ self._move(u, self.rims[key], want)
        to = scalp * (h.scalp > h.neck)[:, None]
        r = h.solve(("skull", key, smooth), matrix, known[:, None] * u + pinned[:, None] * to)
        return r * ((1 - h.scalp) * (1 - h.neck))[:, None] + scalp * h.scalp[:, None]

    def size(self, v):
        """Length and breadth of a head."""
        p = self.head.rest
        front = v[(abs(p[:, 0]) < 4) & (p[:, 1] > 1640) & (p[:, 1] < 1660), 2].max()
        side = v[p[:, 1] > 1668, 0]
        return np.array([front - v[p[:, 1] > 1560, 2].min(), side.max() - side.min()])

    def to_real(self, base, mean, man, group, smooth):
        """What to add to everyone of a group and a sex for the head of their mean, [base] + [mean], to have a real one's size."""
        to = np.array(REAL[group][0 if man else 1]) / SIZE[0 if man else 1]
        plain = self.over(mean, man, group, smooth)
        want = np.zeros(2)
        for turn in range(4):
            s = self.over(mean, man, group, smooth, want)
            if turn:
                length, breadth = self.size(base + s)
                want = np.clip(want + [length - to[0], (to[1] - breadth) / 2], -14, 14)
        return s - plain, self.size(base + s), to
