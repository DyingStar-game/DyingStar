"""Ava's 256 people beside the bodies the game gives them: who they are, their faces in our vertices, and the plain body of
their sex, age and origins (looks.tscn on plain.json, which `python people.py` writes)."""
import json
import os

import numpy as np

import head

GROUPS = ("White", "Black", "Latino", "East Asian", "Southeast Asian", "Indian", "Middle Eastern")  # FairFace's
# Our origin (the catalogue's position) of each; the South Asian ones, 5 to 11, in equal parts for the Indian group.
ORIGINS = ((2,), (0,), (3,), (1,), (1,), tuple(range(5, 12)), (4,))
OURS = ("Head_Real_", "Head_Uneven_")  # the sliders this folder makes


class People:
    def __init__(self, face, but=()):
        """[but]: shape keys (by the start of their name) left out of the plain bodies."""
        told, heads = np.load(head.work("people.npz")), np.load(head.work("heads.npz"))
        self.head = face
        self.captured = told["people"].astype(np.float64)
        self.told = told["good"]                        # the vertices the captures tell well
        self.who = [str(w) for w in heads["who"]]
        self.count = len(self.who)
        self.male, self.age, self.beard, self.lips_apart = heads["male"] > 0.5, heads["age"], heads["beard"], heads["lips_apart"]
        self.group = heads["groups"].argmax(1)
        with open(head.work("plain_shapes.json")) as f:
            shapes = json.load(f)
        self.sliders = [s for s in shapes["sliders"] if not s["key"].startswith(OURS)]
        # The eyes and the ageing that base_shapes.py last made, not the bank's: it holds the run before's, and each sex's forehead over them.
        if os.path.exists(head.work("base_shapes.npz")):
            with np.load(head.work("base_shapes.npz")) as base:
                face.hold({k: base[k].astype(np.float64) for k in base.files})
        self.bases = np.stack([face.stack(shapes["people"][w]["weights"], but) for w in self.who])
        p = face.rest
        # What faces are compared on: no hair, no neck; each vertex by the skin it stands for.
        self.seen = self.told & (p[:, 1] > 1518) & (p[:, 1] < 1690) & (p[:, 2] > -5)
        self.weight = np.minimum(np.sqrt(face.area / face.area[self.seen].mean()) * self.seen, 2.5)
        self.sure = self.seen & (face.still < 0.3) & ~((abs(p[:, 0]) > 56) & (p[:, 1] > 1638))

    def rms(self, u):
        """The size of fields (k, n, 3) over the face, mm, their mean."""
        return np.sqrt((((u ** 2).sum(2) * self.weight ** 2)[:, self.seen]).sum(1) / (self.weight[self.seen] ** 2).sum()).mean()


def main():
    heads = np.load(head.work("heads.npz"))
    out = {}
    for i, person in enumerate(heads["who"]):
        origins = np.zeros(12)
        mine = ORIGINS[heads["groups"][i].argmax()]
        origins[list(mine)] = 1 / len(mine)
        out[str(person)] = {"male": float(heads["male"][i] > 0.5), "years": float(np.clip(heads["age"][i], 18, 85)),
                            "origins": origins.tolist()}
    with open(head.work("plain.json"), "w") as f:
        json.dump(out, f)


if __name__ == "__main__":
    main()
