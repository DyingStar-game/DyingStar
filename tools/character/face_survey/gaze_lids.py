"""How far the lids go with the eyes: what PhotoGaze puts back of a photo whose eyes look down, squint or are shut.

    python gaze_lids.py <labels.npz>

labels.npz: FFHQ's people and their landmarks, as look_crops.py writes them ("y": a man, their years...; "groups"; "points").

Prints, over the distance between the eyes' outer corners: how open the eyes are by where the irises stand, before and after PhotoGaze's
correction; how open they are looking at the camera, at rest, by age, sex and origin, and as the mouth widens in a smile; and how far each
landmark about an eye goes with its upper lid. (RAVDESS's 24 actors, followed through their films by OpenFace, were to tell how far one
person's lid goes with their eye. They look at the camera: 1 picture in 35 has the iris 0.01 lower than usual. They tell nothing.)
"""
import sys

import numpy as np

DOWN, FOLLOWS, SHUT = (0.014, -0.012), 0.9, (0.055, 0.03)  # PhotoGaze's
USUAL, SMILE = (0.104, -0.009, -0.003), 0.021
REST_WIDE, SMILE_WIDE = 0.35, 0.48  # the mouth's width over the face's: at rest, in an ordinary smile
EYES = ((33, 133, 159, 145, 468), (263, 362, 386, 374, 473))
LIDS = (246, 161, 160, 159, 158, 157, 173, 247, 30, 29, 27, 28, 56, 190, 7, 163, 144, 145, 153, 154, 155)  # the one eye's


class Faces:
    def __init__(self, points):
        self.p = points[..., :2].astype(float)
        up = self.p[:, 10] - self.p[:, 152]
        self.up = up / np.linalg.norm(up, axis=1)[:, None]
        self.across = np.c_[-self.up[:, 1], self.up[:, 0]]
        self.unit = np.linalg.norm(self.p[:, 33] - self.p[:, 263], axis=1)

    def high(self, i):
        return (self.p[:, i] * self.up).sum(1) / self.unit

    def along(self, i):
        return (self.p[:, i] * self.across).sum(1) / self.unit

    def over(self, a, b, i):
        """How high landmark i is over the line from a to b."""
        share = (self.along(i) - self.along(a)) / (self.along(b) - self.along(a))
        return self.high(i) - self.high(a) - (self.high(b) - self.high(a)) * share

    def open(self):
        return np.mean([self.high(e[2]) - self.high(e[3]) for e in EYES], 0)

    def iris(self):
        return np.mean([self.over(e[0], e[1], e[4]) for e in EYES], 0)

    def turned(self):
        return ((self.p[:, 1] - (self.p[:, 33] + self.p[:, 263]) / 2) * self.across).sum(1) / self.unit

    def wide(self):
        return np.linalg.norm(self.p[:, 61] - self.p[:, 291], axis=1) / np.linalg.norm(self.p[:, 234] - self.p[:, 454], axis=1)


def put_back(opened, iris, man, years, smile):
    lowered = np.clip((DOWN[0] - iris) / (DOWN[0] - DOWN[1]), 0, 1)
    usual = USUAL[0] + USUAL[1] * man + USUAL[2] * (years - 35) / 15 - SMILE * smile
    narrow = np.clip((SHUT[0] - opened) / (SHUT[0] - SHUT[1]), 0, 1)
    lost = np.maximum(lowered ** 2 * (3 - 2 * lowered), narrow ** 2 * (3 - 2 * narrow))
    return (opened + FOLLOWS * np.maximum(0, DOWN[0] - iris)) * (1 - lost) + usual * lost


def photos(path):
    z = np.load(path, allow_pickle=True)
    y, groups, faces = z["y"].astype(float), z["groups"], Faces(z["points"])
    man, years, opened, iris = y[:, 0], y[:, 1], faces.open(), faces.iris()
    front = (abs(faces.turned()) < 0.12) & (y[:, 17] == 1) & (years >= 18)
    wide = faces.wide()
    print("%d adults from the front; irises under %.3f, eyes that look down: %.0f %%" % (
        front.sum(), DOWN[0], 100 * (iris[front] < DOWN[0]).mean()))
    after = put_back(opened, iris, man, years, np.clip((wide - REST_WIDE) / (SMILE_WIDE - REST_WIDE), 0, 1))
    edges = (-1, -0.012, -0.005, 0.002, 0.008, 0.014, 0.018, 0.023, 0.028, 0.034, 1)
    for a, b in zip(edges[:-1], edges[1:]):
        k = front & (iris >= a) & (iris < b)
        print("  irises %+.3f to %+.3f: %5d people, eyes open by %.3f (sd %.3f), put back %.3f (sd %.3f)" % (
            a, b, k.sum(), opened[k].mean(), opened[k].std(), after[k].mean(), after[k].std()))
    narrow = 100 * (opened[front & (iris > DOWN[0])] < SHUT[0]).mean()
    print("  open by less than %.3f: %.1f %% of those who look at the camera" % (SHUT[0], narrow))
    ahead = front & (iris > DOWN[0]) & (iris < 0.032)
    t = (years - 35) / 15
    for a, b in ((0.2, 0.37), (0.37, 0.4), (0.4, 0.43), (0.43, 0.46), (0.46, 0.49), (0.49, 0.65)):
        k = ahead & (wide >= a) & (wide < b)
        told = np.linalg.lstsq(np.c_[np.ones(k.sum()), man[k], t[k]], opened[k], rcond=None)[0]
        print("  on the camera, the mouth %.2f to %.2f of the face's width: %5d people; a woman's of 35 open by %.3f, a man's %+.3f"
              ", 15 years %+.4f" % (a, b, k.sum(), *told))
    k = ahead & (wide < 0.4)
    told = np.linalg.lstsq(np.c_[groups[k], man[k], t[k], wide[k] - REST_WIDE], opened[k], rcond=None)[0]
    print("  at rest, a woman's of 35 by FairFace's groups: " + ", ".join(
        "%.3f (%d)" % (v, (groups[k].argmax(1) == g).sum()) for g, v in enumerate(told[:7])))
    k = front & (iris < DOWN[0])
    lid = faces.over(33, 133, 159)[k]
    x = np.c_[np.ones(k.sum()), lid, groups[k][:, 1:], man[k], years[k] / 20]
    goes = [np.linalg.lstsq(x, faces.over(33, 133, i)[k], rcond=None)[0][1] for i in LIDS]
    print("with the upper lid: " + ", ".join("%d %.2f" % of for of in zip(LIDS, goes)))


if __name__ == "__main__":
    photos(sys.argv[1])
