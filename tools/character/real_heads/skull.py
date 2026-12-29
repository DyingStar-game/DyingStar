"""What a face's shape does to the rest of its head: the captures tell faces, not skulls (hair hid them).

The scalp follows as a whole, by an affine move -- a head of hair is one rigid mesh carried by an affine fit of its roots --
fitted on the forehead, the temples and the front of the ears, and held to real skulls: how much they differ, and the mean
length and breadth of each group's (anthropometry of adults). With it goes a share of what the plain body's own scalp has that is no such
move of the neutral head: the swells of the base model's Asian forehead, 4 mm that nobody has and no hair followed. The face passes into it
over the hairline, never before: a ridge across a forehead shows.
"""
import numpy as np
import scipy.sparse as sp

import head

MIDDLE = np.array([0.0, 1665.0, -38.0])
HALF = np.array([80.0, 85.0, 95.0])  # half the skull's breadth, height and length, mm
# Length and breadth of a man's and a woman's skull (mm), per FairFace group.
REAL = (((198, 154), (188, 148)), ((199, 151), (190, 146)), ((192, 155), (183, 149)), ((188, 159), (178, 153)),
        ((184, 155), (175, 149)), ((187, 148), (179, 142)), ((190, 154), (181, 147)))
SIZE = (0.983, 0.960)  # a real head's size over ours, men, women: the scale the captures are laid on ours with
# How much skulls differ, mm at half their size: rows x, y, z and the shift; columns the way they move.
SPREAD = np.array([[2.8, 0.4, 0.4], [0.8, 2.5, 1.2], [0.8, 0.8, 3.7], [0.2, 2.5, 5.0]])
SWELLS = (0.5, 0.5)    # the share of a plain scalp's own swells taken off, before the forehead has its say, and how open that is
NOISE = 2.0
OVER = 4.0             # how far over the hairline a scalp is wholly carried, in heights of head.above (7 mm)
EVEN = 0.5             # how smooth the forehead's top is kept


class Skull:
    def __init__(self, people, region):
        """region: the vertices of the face that are told, or guessed (hidden.py)."""
        self.people, self.head = people, people.head
        h, p = self.head, self.head.rest
        self.affine = np.c_[(p - MIDDLE) / HALF, np.ones(h.n)]
        near_ear, high = head.step(54, 64, abs(p[:, 0])), head.step(1640, 1656, p[:, 1])
        # In front of the ears the cheek passes into the scalp over a finger's breadth.
        self.known = region * (1 - head.step(-4.6, -1.3, h.above) * np.maximum(near_ear, high))
        self.far = head.step(0, OVER, h.above) * (h.scalp > h.neck)
        self.rim = self._rim(region)
        cap = np.sqrt(np.clip(h.above + 5, 0, 1) * h.area * (1 - h.neck) * (p[:, 1] > 1600))
        self.as_affine = np.linalg.pinv(self.affine * cap[:, None]) * cap

    def _rim(self, believed):
        """What the scalp's move is fitted on: the forehead for the most part, the temples, a little of the ears' front."""
        x, y = abs(self.head.rest[:, 0]), self.head.rest[:, 1]
        r = believed * head.step(-3.4, -1.2, self.head.above) * self.head.area
        out = np.zeros(self.head.n)
        for part, share in (((x < 36) & (y > 1650), 0.6), ((x >= 36) & (y > 1640), 0.28), (y <= 1640, 0.12)):
            out += 12 * share * r * part / max((r * part).sum(), 1e-9)
        return out

    def swells(self, base):
        """What of a plain body's scalp is no affine move of the neutral head's."""
        apart = base - self.head.rest
        return apart - self.affine @ (self.as_affine @ apart)

    def _move(self, u, base, want):
        """The scalp's move that goes with a face's field; want: what its back (z) and its sides (x) should move by."""
        swells, k = self.swells(base), self.rim > 0
        w = np.sqrt(self.rim[k]) / NOISE
        rows, to = [np.diag(np.r_[1 / SPREAD.T.ravel(), 1 / SWELLS[1]])], [np.r_[np.zeros(12), SWELLS[0] / SWELLS[1]]]
        for c in range(3):
            row = np.zeros((k.sum(), 13))
            row[:, 4 * c:4 * c + 4], row[:, 12] = self.affine[k], -swells[k, c]
            rows.append(row * w[:, None])
            to.append(u[k, c] * w)
        if want is not None:
            row = np.zeros((2, 13))
            row[0, 10:12], row[1, 0] = (-1, 1), 1
            rows.append(row / 0.7)
            to.append(np.asarray(want) / 0.7)
        found = np.linalg.lstsq(np.concatenate(rows), np.concatenate(to), rcond=None)[0]
        return self.affine @ found[:12].reshape(3, 4).T - found[12] * swells

    def over(self, u, base, smooth, want=None):
        """The field of a face on a plain body, over the whole head: itself where the captures tell it, the scalp's move, nothing at the
        neck."""
        h, move = self.head, self._move(u, base, want)
        scalp, neck = 60 * self.far ** 2, 60 * h.neck ** 3

        def matrix():
            by = smooth + max(EVEN - smooth, 0) * head.step(-9, -5, h.above)
            return sp.diags(self.known + np.maximum(scalp, neck) + 1e-7) + h.stiff(by) + 1e-4 * h.laplacian
        r = h.solve(("skull", smooth), matrix, self.known[:, None] * u + scalp[:, None] * move)
        return r * ((1 - self.far) * (1 - h.neck))[:, None] + move * self.far[:, None]

    def size(self, v):
        """Length and breadth of a head."""
        p = self.head.rest
        front = v[(abs(p[:, 0]) < 4) & (p[:, 1] > 1640) & (p[:, 1] < 1660), 2].max()
        side = v[p[:, 1] > 1668, 0]
        return np.array([front - v[p[:, 1] > 1560, 2].min(), side.max() - side.min()])

    def to_real(self, base, mean, man, group, smooth):
        """What to add to everyone of a group and a sex for the head of their mean, [base] + [mean], to have a real one's size."""
        to = np.array(REAL[group][0 if man else 1]) / SIZE[0 if man else 1]
        plain = self.over(mean, base, smooth)
        want = np.zeros(2)
        for turn in range(4):
            s = self.over(mean, base, smooth, want)
            if turn:
                length, breadth = self.size(base + s)
                want = np.clip(want + [length - to[0], (to[1] - breadth) / 2], -14, 14)
        return s - plain, self.size(base + s), to
