"""Faces told by their landmarks: ours, drawn or not, and photos'; and the measures they are compared by."""
import numpy as np

import head
import lay

CAMERA = 1830.0  # mm, the creator's portrait distance


class OnOurHead:
    """MediaPipe's landmarks on our head, those it reads on the eyeballs moved to the nearest skin."""

    def __init__(self, face):
        corr = np.load(lay.CORR)
        self.corner, self.bary = face.local[corr["vertices"]], corr["bary"].copy()
        for i in np.flatnonzero((self.corner < 0).any(1)):
            p = (face.body[corr["vertices"][i]] * self.bary[i][:, None]).sum(0)
            self.corner[i] = np.linalg.norm(face.rest - p, axis=1).argmin()
            self.bary[i] = 1, 0, 0

    def on(self, heads):
        """(k, 478, 3) on heads (k, n, 3)."""
        return (heads[:, self.corner] * self.bary[None, ..., None]).sum(2)

    def drawn(self, heads, camera=CAMERA):
        """As a front picture shows them, y down; the irises half way between the eyes' corners."""
        p = self.on(heads)
        for iris, (outer, inner) in {468: (33, 133), 473: (263, 362)}.items():
            p[:, iris] = (p[:, outer] + p[:, inner]) / 2
        p = p - head.MIDDLE
        k = camera / (camera - p[..., 2])
        return np.stack([p[..., 0] * k, -p[..., 1] * k], -1)


def measures(points):
    """{measure: value per face} of landmarks (k, 478, 2+), y down, in any unit: lengths over the face's size."""
    p = points[..., :2].astype(float)
    a = p[:, 473] - p[:, 468]
    turn = -np.arctan2(a[:, 1], a[:, 0])[:, None]
    x, y = p[..., 0] * np.cos(turn) - p[..., 1] * np.sin(turn), p[..., 0] * np.sin(turn) + p[..., 1] * np.cos(turn)

    def far(i, j):
        return np.hypot(x[:, i] - x[:, j], y[:, i] - y[:, j])

    def down(i, j):
        return y[:, j] - y[:, i]
    size = np.sqrt(far(234, 454) * far(10, 152))
    out = {"eyes apart": far(468, 473), "eye width": (far(33, 133) + far(362, 263)) / 2, "inner eyes": far(133, 362),
           "eye opening": (far(159, 145) + far(386, 374)) / 2, "eye slant": (down(33, 133) + down(263, 362)) / 2,
           "brow height": (down(105, 159) + down(334, 386)) / 2, "brow width": (far(70, 107) + far(300, 336)) / 2,
           "inner brows": far(107, 336), "nose length": down(168, 2), "nose width": far(129, 358), "nose tip up": down(1, 2),
           "philtrum": down(2, 0), "mouth width": far(61, 291), "upper lip": down(0, 13), "lower lip": down(14, 17),
           "lips height": down(0, 17), "chin": down(17, 152), "face width": far(234, 454), "face height": down(10, 152),
           "jaw width": far(172, 397), "chin width": far(176, 400), "cheeks": far(123, 352), "forehead": down(10, 168),
           "temples": far(54, 284)}
    return {k: v / size for k, v in out.items()}


def spread(values, told):
    """The spread of each measure once what [told] says of each face is taken off, and what is left of them."""
    left = values - told @ np.linalg.lstsq(told, values, rcond=None)[0]
    return left.std(0) * np.sqrt(len(values) / (len(values) - told.shape[1])), left


def together(a, b):
    """How far apart the correlations of two sets of measures are, rms."""
    k = np.triu_indices(a.shape[1], 1)
    return np.sqrt(((np.corrcoef(a.T) - np.corrcoef(b.T))[k] ** 2).mean())
