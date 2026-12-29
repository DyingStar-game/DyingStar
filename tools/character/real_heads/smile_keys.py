"""What a smile does to a face, from people who smile: shape keys of the character's bank, played by FaceLife (HumanBuilder.LIFE_SHAPES).

    python smile_keys.py choose          -> smiles.json: which of the photos of ../face_survey/ava/fetch.py --smiles show a smile with the
                                            lips shut, and which one with the teeth showing (one of each a person, where there is one)
    (../face_survey/ava/fetch.py --smile-meshes smiles.json: those people's heads as they smile)
    python smile_keys.py learn [out dir] -> the keys, in build/character/human_bank.npz; pictures in [out dir]
    (then human_bank/pack_human_bank.tscn, and an --import)
    python smile_keys.py ways            -> smile_ways.npz: how one's smile is not another's (for ../face_survey/shape_relief.py)

For a smile with the lips shut (Smile_Real_Shut) and for one with the teeth showing (Smile_Real_Teeth), four keys: _Left and _Right, each
half of the smile of somebody of thirty; _Aged, what YEARS more add to it; _Male, what a man's has over the mean of both sexes (a woman's
has as much less). An old smile goes up more, a young one out and back.

Each head is laid on the same person's at rest by what a smile leaves where it is (the forehead, the bridge of the nose); a key is what is
common to those who smile, both sides alike: nobody's smile, and no fold (everybody's is elsewhere: skin_detail's map draws it). A smile
drawn by hand before pulled the mouth's corners up and out, and left them on the front of the face, where people's go 7 mm back round
their teeth: seen from the front it was a mouth too wide, its line longer than its lips.

Once told how strong it is, somebody's smile is still 3.1 mm (rms over the front of the face) from the usual one's: nearly as far as two
people's faces are. The WAYS main ways it is hold 0.86 of that.
"""
import collections
import json
import os
import sys

import cv2
import numpy as np
import scipy.sparse as sp
import scipy.sparse.csgraph as csgraph
from scipy.ndimage import gaussian_filter1d

import ava_heads as ava
import head
import lay
from ava_common import load_ply
from smile_learn import STILL, lay as lay_marks, sized
from transfer_flame import encode, read_targets, write_targets
from write_keys import Whole

SMILES = os.path.expanduser("~/datasets/ava256/smiles")
MARKS = os.path.expanduser("~/datasets/ava256/landmarks%s.jsonl")
KEYS = {"shut": "Smile_Real_Shut", "teeth": "Smile_Real_Teeth"}
# The age the smile is told at, by how many years "_Aged" adds to it, and between which ages there were people to tell.
YEARS = (30.0, 30.0)
YEARS_TOLD = (18.0, 60.0)
SHUFFLES = 40  # how many times the ages and the sexes are dealt again, for what chance alone would make of them
MOVED = 1.5   # mm: what a smile moves less than this does not tell how ages and sexes differ (the neck, the back of the head)
MIDDLE = 12.0  # mm either side of the middle of the face over which its two halves share a smile
EYES_APART = 63.0  # mm between the eyes' centres: the photos' scale
# A smile on a photo: how far the mouth's corners are out and up from rest (mm), at least; how uneven, at most; the lips' gap.
SHUT = {"out": 1.5, "up": 3.0, "uneven": 3.0, "gap": (-1.0, 1.3), "best": lambda out, up, gap: -min(out / 5.7, up / 8.2)}
TEETH = {"out": 2.0, "up": 3.0, "uneven": 3.5, "gap": (4.0, 14.0), "best": lambda out, up, gap: abs(gap - 8.0)}
TRIMMED = 0.7  # the share of the still places a head is laid by: those that fit best (brows go up in some smiles)
SMOOTH = 0.3   # how smoothly a key goes on where the captures do not tell (inside the lips and the nostrils)
# Up to the lids a smile is told whole; the brows, over them, move by themselves (mm over the eyes' middle).
BROWS = (4.0, 16.0)
# The lining of the mouth, what the model's own keys of the lips move by more than this (mm), follows the lips it hangs on, less and less
# inwards (mm along it); the teeth, the gums and the tongue stay.
LINED = 0.3
LINING = (5.0, 16.0)
# Shut lips go together up to so far from where they end, inside, and each by itself from so far on (mm along the skin).
TOGETHER = (8.0, 16.0)
# Lips that go back over the teeth are drawn thin, not through them: their front stays at least this far before the teeth (mm), and what is
# behind it as much nearer to them as at rest.
THINNEST = 5.0
WAYS = 24
ROUND_THE_MOUTH = (12.0, 24.0)  # mm above and under the line between the lips: the skin that may meet the teeth, and none of it
TEETH = 12.0                    # and the teeth and the gums it may meet


def read_marks(path):
    """Each person's landmarks on their front photos: {person: {frame: (478, 3), y up}}."""
    out = collections.defaultdict(dict)
    with open(path) as f:
        for line in f:
            told = json.loads(line)
            if told.get("found") and told["path"].endswith("_front.png"):
                points = np.array(told["points"]).reshape(-1, 3) * [1, -1, -1]
                out[os.path.basename(os.path.dirname(told["path"]))][os.path.basename(told["path"])[:6]] = points
    return out


def choose():
    rest, smiling = read_marks(MARKS % ""), read_marks(MARKS % "_smiles")
    chosen = {"shut": {}, "teeth": {}}
    moved = {"shut": [], "teeth": []}
    for person, frames in sorted(smiling.items()):
        if person not in rest:
            continue
        still = sized(np.mean([sized(p) for p in rest[person].values()], 0)) * EYES_APART
        told = {}
        for frame, p in zip(frames, lay_marks(np.array(list(frames.values())), still, STILL)):
            d = p - still
            told[frame] = ((d[291, 0] - d[61, 0]) / 2, (d[61, 1] + d[291, 1]) / 2, np.hypot(*(p[13] - p[14])[:2]), abs(d[61, 1] - d[291, 1]))
        for kind, want in (("shut", SHUT), ("teeth", TEETH)):
            fit = [(want["best"](out, up, gap), frame) for frame, (out, up, gap, uneven) in told.items()
                   if out > want["out"] and up > want["up"] and uneven < want["uneven"] and want["gap"][0] < gap < want["gap"][1]]
            if fit:
                chosen[kind][person] = min(fit)[1]
                moved[kind].append(told[min(fit)[1]][:3])
    with open(head.work("smiles.json"), "w") as f:
        json.dump(chosen, f, indent=1)
    for kind, m in moved.items():
        print("%s: %d people; on their photos the corners go %.1f mm out and %.1f up, the lips are %.1f apart (medians)"
              % (kind, len(m), *np.median(m, 0)))


def still_places():
    """The vertices of the captures that a smile leaves where they are: the forehead and the bridge of the nose."""
    at = ava.MEAN[ava.OUTER]
    eyes = ava.MEAN[ava.CORNERS[:4], 1].mean()
    over = at[:, 1] - eyes
    forehead = (over > 22) & (over < 60) & (at[:, 2] > -20)
    bridge = (abs(at[:, 0]) < 9) & (over > -12) & (over < 22) & (at[:, 2] > 30)
    return ava.OUTER[forehead | bridge]


def laid_by(v, on, places):
    """A head laid on another by those of the places that fit it best."""
    kept = places
    for _ in range(4):
        r, t = head.rigid(v[kept], on[kept])
        x = v @ r.T + t
        off = np.linalg.norm(x[places] - on[places], axis=1)
        kept = places[off <= np.quantile(off, TRIMMED)]
    return x


def each_moves(kind, chosen, z):
    """The people who smile so (their rows of [z]), and by how much each vertex of their captures moves in it."""
    who = [str(w) for w in z["who"]]
    places, moves, people = still_places(), [], []
    for person, frame in chosen[kind].items():
        path = f"{SMILES}/{person}/{frame}.ply"
        if person in who and os.path.exists(path):
            people.append(who.index(person))
            rest = z["opened"][people[-1]].astype(float)
            moves.append(laid_by(load_ply(path).astype(float), rest, places) - rest)
    return people, np.array(moves)


def told_moves(kind, z, people, moves):
    """By how much each vertex of the captures moves in a smile (each_moves'): that of somebody of thirty, what age adds, what a man's has
    more."""
    told = np.c_[np.ones(len(people)), (np.clip(z["age"][people], *YEARS_TOLD) - YEARS[0]) / YEARS[1], np.where(z["male"][people] > 0.5, 1, -1)]

    def fitted(rows):
        return np.linalg.lstsq(told[rows], moves.reshape(len(moves), -1), rcond=None)[0].reshape(3, -1, 3)

    fields = fitted(np.arange(len(people)))
    moved = ava.OUTER[np.linalg.norm(fields[0][ava.OUTER], axis=1) > MOVED]
    moved = moved[ava.MEAN[moved, 2] > 0]

    def size(u):
        return np.sqrt((u[moved] ** 2).sum(1).mean())
    dice = np.random.default_rng(1)
    chance = np.mean([[size(u) for u in fitted(dice.permutation(len(people)))] for _ in range(SHUFFLES)], 0)
    corners = fields[:, ava.CORNERS[4:]]
    print("%s: %d heads" % (kind, len(moves)))
    for k, name in enumerate(("at thirty", "aged", "a man's")):
        # (what is learnt of the age and the sex, less what as many people would have made of them by chance)
        sure = 1.0 if k == 0 else max(1 - (chance[k] / size(fields[k])) ** 2, 0)
        fields[k] *= sure
        c = corners[k] * sure
        print("  %-9s the mouth's corners %+.1f mm out, %+.1f up, %+.1f back; %.2f mm over what moves, %.2f by chance"
              % (name, (c[1, 0] - c[0, 0]) / 2, c[:, 1].mean(), -c[:, 2].mean(), size(fields[k]), chance[k] if k else 0))
    return fields


class Lips:
    """Which of our face's vertices are of the upper lip or over it, and which of the lower or under it: they part where the skin does, not at
    a height (the lower lip goes up behind the upper one)."""

    ABOVE, UNDER = (0.0, 1580.0), (0.0, 1545.0)  # mm: the skin over the lips and the skin under them

    def __init__(self, face):
        self.face, self.at = face, None
        long = face.weights.copy()
        long.data = 1 / long.data
        nearest = [np.argmin(((face.rest[:, :2] - at) ** 2).sum(1) - face.rest[:, 2]) for at in (self.ABOVE, self.UNDER)]
        above, under = csgraph.dijkstra(long, directed=False, indices=nearest)
        self.upper = above <= under
        inner = np.flatnonzero(np.isin(face.ids, face.zone_vertices("Mouth")))
        self.edges = [inner[self.upper[inner]], inner[~self.upper[inner]]]  # where each lip ends, inside
        self.inward = csgraph.dijkstra(long, directed=False, indices=inner).min(0)

    def places(self, laid, mean, skin):
        """Where each of our vertices lies on the captures' mesh: three of its vertices, and their shares."""
        lips = np.array([mean[line].mean(0) for line in (ava.LIP_UP, ava.LIP_DOWN)]).mean(0)
        centre = mean[skin].mean(1)
        near = (abs(centre[:, 0]) < abs(mean[ava.CORNERS[4:], 0]).max() - 1) & (centre[:, 2] > 20)
        corners, shares = np.zeros((self.face.n, 3), int), np.zeros((self.face.n, 3))
        for ours, theirs in ((self.upper, ~(near & (centre[:, 1] < lips[1]))), (~self.upper, ~(near & (centre[:, 1] > lips[1])))):
            _, tri, shares[ours], _ = head.closest_on_mesh(laid[ours], mean, skin[theirs])
            corners[ours] = skin[theirs][tri]
        return corners, shares

    def on_ours(self, move, laid, good, mean, skin, even=True):
        """The move of the captures' mesh told at our vertices, in our head's frame and size; both sides alike, or not."""
        face = self.face
        if self.at is None:
            self.at = self.places(laid, mean, skin), head.similarity(face.rest, laid, True)
        (corners, shares), (r, s, _) = self.at
        out = (move[corners] * shares[..., None]).sum(1) @ r / s
        return face.extend(face.even(out) if even else out, (good & good[face.other]).astype(float), SMOOTH)

    def shut(self, u):
        """A move with both lips going together where they meet: a shut mouth stays shut."""
        x = np.linspace(-22, 22, 23)
        up, down = (np.array([[np.interp(at, self.face.rest[edge][order, 0], u[edge][order, k]) for k in range(3)] for at in x])
                    for edge in self.edges for order in [np.argsort(self.face.rest[edge, 0])])
        p = self.face.rest
        half = np.stack([np.interp(p[:, 0], x, (up - down)[:, k] / 2) for k in range(3)], 1)
        share = (1 - head.step(*TOGETHER, self.inward)) * (1 - head.step(20, 24, abs(p[:, 0])))
        return u + share[:, None] * np.where(self.upper[:, None], -half, half)


class Mouth:
    """The inside of our head's mouth: its lining, which hangs on the lips, and the teeth, the gums and the tongue, which stay."""

    def __init__(self, face):
        self.face = face
        triangles = face.triangles["Mouth"][0]
        self.ids = np.unique(triangles)
        place = np.full(len(face.body), -1)
        place[self.ids] = np.arange(len(self.ids))
        edges = place[np.concatenate([triangles[:, [0, 1]], triangles[:, [1, 2]], triangles[:, [2, 0]]])]
        long = np.linalg.norm(face.body[self.ids[edges[:, 0]]] - face.body[self.ids[edges[:, 1]]], axis=1)
        graph = sp.csr_matrix((np.maximum(long, 1e-4), (edges[:, 0], edges[:, 1])), (len(self.ids), len(self.ids)))
        self.shared = np.flatnonzero(np.isin(self.ids, face.ids))
        self.far = csgraph.dijkstra(graph, directed=False, indices=self.shared)
        self.lining = np.zeros(len(self.ids), bool)
        for name in map(str, face.raw["target_names"]):
            if name.startswith(("FACS_Lips_", "FACS_Smile_Lips_")):
                moved = np.linalg.norm(face.bank.target(name)[self.ids], axis=1) * 1000 > LINED
                if moved.mean() < 0.2:  # (some take the teeth with them)
                    self.lining |= moved
        self.rest = face.body[self.ids]
        self.teeth = self._front(self.rest[~self.lining])
        self.lips = self._front(face.rest)

    @staticmethod
    def _front(points):
        """How far forward points about the line of the lips are, by how far aside (mm, one by one from the middle)."""
        points = points[abs(points[:, 1] - head.LIP_LINE) < TEETH]
        aside = abs(points[:, 0])
        out = np.array([points[abs(aside - x) < 1.5, 2].max(initial=-np.inf) for x in range(45)])
        known = np.flatnonzero(np.isfinite(out))
        return gaussian_filter1d(np.interp(np.arange(45), known, out[known]), 1.5, mode="nearest")

    def drawn_thin(self, u):
        """A move of the face that does not take the lips into the teeth."""
        rest = self.face.rest
        aside, then = abs(rest[:, 0]), abs(rest[:, 0] + u[:, 0])
        teeth, lips, teeth_there = (np.interp(x, np.arange(45), front) for x, front in
                                    ((aside, self.teeth), (aside, self.lips), (then, self.teeth)))
        share = np.clip((rest[:, 2] - teeth) / np.maximum(lips - teeth, 1.0), 0, 1)
        least = teeth_there + share * THINNEST
        out = u.copy()
        about = (1 - head.step(*ROUND_THE_MOUTH, abs(rest[:, 1] - head.LIP_LINE))) * (1 - head.step(30, 40, aside)) * (rest[:, 2] > 40)
        # (a soft maximum: no crease where the teeth begin to hold the lip)
        out[:, 2] += about * np.logaddexp(0, 2 * (least - rest[:, 2] - u[:, 2])) / 2
        return out

    def with_lining(self, whole, u):
        """The field over the whole head: the eyes' wet line and the mouth's lining follow the skin they hang on."""
        out = whole.of(u, teeth=False)
        share = 1 / np.maximum(self.far, 0.05) ** 3
        follow = (share / share.sum(0)).T @ u[self.face.local[self.ids[self.shared]]]
        follow *= (self.lining * (1 - head.step(*LINING, self.far.min(0))))[:, None]
        inside = np.setdiff1d(np.arange(len(self.ids)), self.shared)
        out[self.ids[inside]] = follow[inside]
        return out


def learn(pictures):
    face = head.Face()
    whole, mouth, lips, anchors = Whole(face), Mouth(face), Lips(face), lay.read_anchors()
    with open(head.work("smiles.json")) as f:
        chosen = json.load(f)
    z, people = np.load(head.work("heads.npz")), np.load(head.work("people.npz"))
    mean, skin = z["mean"].astype(float), ava.mesh_faces(skin=True)
    laid, good = people["laid"].astype(float), people["good"]
    made = {}
    for kind, name in KEYS.items():
        below = (1 - head.step(*BROWS, face.rest[:, 1] - head.EYE[1]))[:, None]

        def whole_smile(field):
            u = below * lips.on_ours(field, laid, good, mean, skin)
            return face.on_eyes(face.rest, mouth.drawn_thin(lips.shut(u) if kind == "shut" else u))
        thirty, aged, male = told_moves(kind, z, *each_moves(kind, chosen, z))
        smile = whole_smile(thirty)
        left = head.step(-MIDDLE, MIDDLE, face.rest[:, 0])[:, None]
        made.update({name + "_Left": smile * left, name + "_Right": smile * (1 - left),
                     name + "_Aged": whole_smile(thirty + aged) - smile, name + "_Male": whole_smile(thirty + male) - smile})
        corner = [(smile[face.local[v]] * b[:, None]).sum(0) for tag, f, v, b in anchors if tag == "in up" and f in (0.0, 1.0)]
        print("  on our head the mouth's corners go %s mm" % np.array(corner).round(1).tolist())
        if pictures:
            os.makedirs(pictures, exist_ok=True)
            shown = [0 * smile, smile + made[name + "_Aged"] * (20 - YEARS[0]) / YEARS[1], smile + made[name + "_Aged"] * (55 - YEARS[0]) / YEARS[1]]
            row = [head.clay(face.rest + u, face.faces, yaw) for yaw in (0, 40) for u in shown]
            cv2.imwrite(os.path.join(pictures, name + ".png"), np.hstack(row))
    bank = face.raw
    targets = [t for t in read_targets(bank) if not t[0].startswith(tuple(KEYS.values()))]
    targets += [(name, *encode(mouth.with_lining(whole, u) / 1000)) for name, u in made.items()]
    write_targets(bank, targets)
    np.savez_compressed(head.BANK, **bank)
    print("%d shape keys in the bank" % len(targets))


def ways():
    """The main ways somebody's smile is not the usual one of their age and sex, once as strong: smile_ways.npz's "ways" (WAYS, vertices, 3; mm on
    our face), one deviation each for a smile of 1, those of one side and of the other alike."""
    face = head.Face()
    lips = Lips(face)
    with open(head.work("smiles.json")) as f:
        chosen = json.load(f)
    z, laid = np.load(head.work("heads.npz")), np.load(head.work("people.npz"))
    good, laid = laid["good"], laid["laid"].astype(float)
    mean, skin = z["mean"].astype(float), ava.mesh_faces(skin=True)
    below = 1 - head.step(*BROWS, face.rest[:, 1] - head.EYE[1])
    own = []
    for kind in KEYS:
        people, moves = each_moves(kind, chosen, z)
        thirty, aged, male = told_moves(kind, z, people, moves)
        for i, move in zip(people, moves):
            usual = thirty + aged * (np.clip(z["age"][i], *YEARS_TOLD) - YEARS[0]) / YEARS[1] + male * (1 if z["male"][i] > 0.5 else -1)
            usual, move = (lips.on_ours(u, laid, good, mean, skin, False) for u in (usual, move))
            strong = (face.area * below) @ (usual * move).sum(1) / ((face.area * below) @ (usual ** 2).sum(1))
            own.append((move - strong * usual) / max(strong, 0.5))
    own = np.array(own, np.float32)
    own = np.concatenate([own, own[:, face.other] * np.float32([-1, 1, 1])])
    share = np.sqrt(face.area / face.area.mean() * (1 - face.still) * (face.rest[:, 2] > -20) * (face.rest[:, 1] > 1480))
    rows = (own * share[:, None]).reshape(len(own), -1)
    size, mix = np.linalg.eigh(rows @ rows.T / len(rows))
    order = np.argsort(size)[::-1]
    mix = mix[:, order[:WAYS]] * np.sqrt(len(rows))
    np.savez(head.work("smile_ways.npz"), ways=(np.tensordot(mix.T, own, 1) / len(own)).astype(np.float32))
    print("%d smiles, each %.2f mm from the usual one (rms); %d ways hold %.2f of it" % (
        len(own) // 2, np.sqrt((rows ** 2).sum() / len(rows) / (share ** 2).sum()), WAYS, size[order[:WAYS]].sum() / size.sum()))


if __name__ == "__main__":
    if sys.argv[1:2] == ["choose"]:
        choose()
    elif sys.argv[1:2] == ["ways"]:
        ways()
    elif sys.argv[1:2] == ["learn"]:
        learn(sys.argv[2] if len(sys.argv) > 2 else None)
    else:
        sys.exit(__doc__)
