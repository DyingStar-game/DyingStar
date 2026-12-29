"""How far apart two faces are as they show: how far the skin is, which way it faces, and where the features are.

Millimetres alone tell a wide jaw from a narrow one and forget the fold beside the mouth, half a millimetre deep, which a light shows
first: keys chosen by them kept 58 % of the relief of the 256 heads.
"""
import numpy as np
import scipy.sparse as sp

from features import EYES_AND_MOUTH

SKIN_MARKS = 468
SURFACE, SLOPE = 4.8, 0.155  # mm, and slopes: how far two people of one group and one sex are apart over the face
FEATURES = 1.3               # what the landmarks count for, beside the whole surface
FINE = 3                     # steps of a blur, some 4 mm: what is finer is no sliders' affair


class Metric:
    def __init__(self, face, region, places):
        """region: the vertices that count; places: marks.OnOurHead."""
        self.face, self.places = face, places
        f, n = face.faces, face.n
        edges = np.unique(np.sort(np.concatenate([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]]), 1), axis=0)
        self.edges = edges[region[edges].all(1)]
        a, b = self.edges.T
        k = np.arange(len(a))
        long = np.maximum(np.linalg.norm(face.rest[a] - face.rest[b], axis=1), 0.5)
        slope = sp.csr_matrix((np.r_[-1 / long, 1 / long], (np.r_[k, k], np.r_[a, b])), (len(a), n))
        blur = 0.5 * (sp.eye(n) + face.blur)
        for _ in range(FINE):
            slope = slope @ blur
        self.slope = slope.tocsr()
        area = face.area * region
        self.skin = np.sqrt(area / area.sum()) / SURFACE
        area = face.area[self.edges].mean(1)
        self.sides = np.sqrt(area / area.sum()) / SLOPE
        count = np.full(SKIN_MARKS, 0.3)
        count[list(EYES_AND_MOUTH)] = 1
        self.marks = FEATURES * np.sqrt(count / count.sum()) / SURFACE

    def numbers(self, fields):
        """Fields (k, n, 3) as rows of numbers: the squares of two rows' differences add up to how far they are apart."""
        k, n = len(fields), self.face.n
        slopes = (self.slope @ fields.transpose(1, 0, 2).reshape(n, -1)).reshape(-1, k, 3).transpose(1, 0, 2)
        marks = self.places.on(fields)[:, :SKIN_MARKS]
        return np.concatenate([(part * share[None, :, None]).reshape(k, -1)
                               for part, share in ((fields, self.skin), (slopes, self.sides), (marks, self.marks))], 1)

    def trust(self, known):
        """The same numbers' weights, for a face known in places (n,)."""
        marks = (known[self.places.corner[:SKIN_MARKS]] * self.places.bary[:SKIN_MARKS]).sum(1)
        return np.repeat(np.concatenate([known, known[self.edges].min(1), marks]), 3)
