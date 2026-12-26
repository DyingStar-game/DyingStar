"""The shapes learnt from real heads, into the character's bank and its catalogue.

    python write_keys.py            (then human_bank/pack_human_bank.tscn, and an --import)

base_shapes.npz (Eyes_Real_*, which take each sex's forehead from keys.npz, and Age_Face_*), Age_Body -- the model's own old age, under
the neck alone -- and keys.npz (Head_Real_*, Head_Uneven_*), written again whole each time, always last and in this order: a slider is
known by its place in the catalogue, and those after it would change places.
"""
import json
import os

import numpy as np
from scipy.spatial import cKDTree

import head
import lay
from people import OURS
from transfer_flame import encode, read_targets, write_targets

CATALOGUE = os.path.join(head.HUMAN, "human_catalogue.json")
LEAST = 0.006  # mm: what moves less does not move
OLD_BODY = "Age_Old"


class Whole:
    """Fields of the face carried to the rest of the head: the wet line of the eyes, the mouth, the eyeballs."""

    def __init__(self, face):
        self.face = face
        ids = {z: face.zone_vertices(z) for z in head.ZONES}
        self.tears, self.mouth = (np.setdiff1d(ids[z], face.ids) for z in ("Tearline", "Mouth"))
        self.eyes = np.setdiff1d(np.unique(np.concatenate([ids[z] for z in ("Iris", "Pupil", "Sclera_Cornea")])), face.ids)
        far, self.near = cKDTree(face.rest).query(face.body[self.tears], k=4)
        w = 1 / np.maximum(far, 0.05) ** 2
        self.share = w / w.sum(1, keepdims=True)
        self.lips = np.unique(np.concatenate([v for tag, _, v, _ in lay.read_anchors() if tag.startswith("in ")]))

    def of(self, u, teeth=True, eyes=None):
        """[teeth]: they follow the lips; eyes: how far the left and the right eyeball move."""
        face = self.face
        out = np.zeros_like(face.body)
        out[face.ids] = u
        out[self.tears] = (u[self.near] * self.share[..., None]).sum(1)
        if teeth:
            out[self.mouth] = u[face.local[self.lips]].mean(0) * [0, 1, 1]
        if eyes is not None:
            for move, side in zip(eyes, (1, -1)):
                out[self.eyes[face.body[self.eyes, 0] * side > 0]] = move
        out[abs(out).max(1) < LEAST] = 0
        return out


def old_body(face, targets):
    """The model's old age without its face."""
    _, ids, delta, scale = next(t for t in targets if t[0] == OLD_BODY)
    out = np.zeros_like(face.body)
    out[ids] = delta * scale * 1000
    skin = {str(z) for z in face.raw["zone_names"]} - {"Torso", "Arms", "Legs"}
    on_head = np.unique(np.concatenate([face.zone_vertices(z) for z in skin]))
    out[on_head] *= (1 - head.step(1490, 1530, face.body[on_head, 1]))[:, None]
    return out


def slider(key, more=()):
    return {"key": key, "tab": "flame", "label": "%%CHAR_MOD_" + key.upper(), "unipolar": False, **dict(more)}


def main():
    face = head.Face()
    whole, base, keys = Whole(face), np.load(head.work("base_shapes.npz")), np.load(head.work("keys.npz"))
    targets = read_targets(face.raw)
    made = {"Eyes_Real_" + s: whole.of(base["Eyes_Real_" + s] + keys["forehead_" + s], teeth=False) for s in ("Male", "Female")}
    made.update({"Age_Face_" + s: whole.of(base["Age_Face_" + s]) for s in ("Male", "Female")})
    made["Age_Body"] = old_body(face, targets)
    names = [str(n) for n in keys["names"]]
    made.update({n: whole.of(u.astype(float), eyes=e) for n, u, e in zip(names, keys["fields"], keys["eyes"])})
    targets = [t for t in targets if t[0] not in made and not t[0].startswith(OURS)]
    targets += [(n, *encode(d / 1000)) for n, d in made.items()]
    bank = face.raw
    write_targets(bank, targets)
    catalogue = [m for m in json.loads(str(bank["catalogue_json"])) if not m["key"].startswith(OURS)]
    catalogue += [slider(n, {"signed": True, "negative": [], "positive": [n]}.items()) for n in names]
    bank["catalogue_json"] = np.array(json.dumps(catalogue))
    np.savez_compressed(head.BANK, **bank)
    with open(CATALOGUE) as f:
        text = f.read()
    shipped = json.loads(text)
    shipped["modifiers"] = [m for m in shipped["modifiers"] if not m["key"].startswith(OURS)] + [slider(n) for n in names]
    with open(CATALOGUE, "w") as f:
        f.write(json.dumps(shipped, indent=1) + "\n" * text.endswith("\n"))
    print("%d shape keys in the bank, %d sliders in the catalogue" % (len(targets), len(shipped["modifiers"])))


if __name__ == "__main__":
    main()
