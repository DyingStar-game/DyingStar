#!/usr/bin/env python3
"""What the relief of photos says of their faces' shapes, and how surely, beside their landmarks: for shape_train.py to learn from (--marks).

    .venv/bin/python shape_relief.py kinds <kinds.json>                          who photos show, for looks.tscn to make their plain bodies
    .venv/bin/python shape_relief.py learn <plain> <face_fit> <photos> <errors.npz>        on Ava-256's photos, whose heads are known
    .venv/bin/python shape_relief.py tell <plain> <face_fit> <photos> <errors.npz> <out> [--on]   of FFHQ's (--on: from where a run stopped)
    .venv/bin/python shape_relief.py maps <marks.f32> <relief> <maps.npy>        DAViD's pictures of them, for shape_train.py (--relief)

A photo's landmarks hardly tell a nose from another as wide, nor a full cheek from a hollow one. DAViD (../real_heads/david.py) reads on it
which way the skin faces everywhere. The face its landmarks tell is stood before the photo; where each of its vertices falls, the way DAViD
says the skin faces is compared with its own; and what of the law of faces' ways (FacePopulation) and of a smile would turn it so is looked
for, along with DAViD's errors: what it does to everybody, its main ways to err from one photo to the next, and what is left at each
vertex. Those are learnt on Ava-256's 256 people, at rest and smiling, whose heads ../real_heads/keys.py knows.

Three photos in four of FFHQ's smile, and a smile turns the skin of the cheeks more than one face differs from another there. Read as if it
were the face at rest's (errors learnt on those alone), a smiling photo told a shape further from the person's than the mean face is. So what
the errors are goes with how much the photo smiles; and past an ordinary smile the photo is believed less and less, down to hardly at all where
somebody laughs (believed), which is what it is worth on those 256 people.

<plain>: looks.tscn's <name>_shapes.json of kinds.json. <face_fit>: "<corr.npz>,<misread.npz>", how surely each landmark is read and what
is usual of its errors (../real_heads/README.md, 9. and 10.). <photos>: "<marks.f32>,<fits>,<relief>": who they show and their landmarks
(shape_crops.py), what these alone say of them (shape_marks.tscn's folder), and david.py's folder: views.tsv, the squares it read, in the
order of the photos' numbers, beside its <name>.npy. <out>/fit_0.f32: as shape_marks.tscn's, landmarks and relief together.
<maps.npy>: per photo, MAP x MAP x 3 bytes with a sign: which way the skin faces (127 is 1), cut and turned as shape_crops.py cuts the photo;
0 where DAViD saw nobody or did not read the photo.
"""
import json
import os
import sys
from multiprocessing import Pool

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "../real_heads")]
import head  # noqa: E402
import misread  # noqa: E402
import population  # noqa: E402
from look_crops import FRAMED_BY  # noqa: E402
from relief import Places, own_skin, sampled, unhidden  # noqa: E402
from shape_crops import axes  # noqa: E402

WAYS = 60, 60       # DAViD's main ways to err on any face, and those a smile adds, as much as it is one
FOLDS, CHECKED = 4, 800  # how many parts the people are cut in, each told by what the others taught, and how many of their photos it is judged on
SMILES = ("Shut", "Teeth")
MARKS, WHO = 478, 9
BLUR = 1.2          # mm: how much its picture is blurred before it is read
STRAY = 0.45        # what is further than this from the way our skin faces is not skin
AWAY = 0.25, 0.75   # how much a vertex must face us to be read, and to be read well
NEWS = 0.1          # how much of what neighbouring vertices say is news
TILT, SHIFT, SIZE = 0.07, 1.0, 0.01  # how far a head may be from where its landmarks have it: turned, moved (mm), larger
SMILING = 0.25      # how far a smile may be from what the landmarks say of it
NEAR = (0.35, 0.5, 0.7, 1.0, 1.6)  # m: how far a photo may have been taken from
STEP = 0.5          # how far a way is gone to see how it turns the skin
MAP = 64            # px a side of what is learnt of the relief itself (3 mm each)
STUDENT, LEFT, LAPS = 4, 0.45, 4  # how soon a vertex is odd; how much of DAViD's error is left on a photo of Ava-256's; how often both are asked
OWN_SMILE = 16      # the main ways one's smile is not another's (../real_heads/smile_keys.py), told of a photo as much as it smiles
WORKERS = 8         # processes that tell photos: a third of a second each (33 500 photos: half an hour)
ROUNDS = 2          # a photo is read again once the head has the shape it told
WIDEST = 1.5        # an ordinary smile is 1: past this, DAViD's errors grow no more
BY_MARKS = 0.3      # what the landmarks say counts for this much of what they claim: they tell Ava's people less well than they believe


def believed(smile):
    """How much of what a photo's landmarks and relief claim to tell counts, by how much it smiles."""
    return 1 / (1 + (max(smile.sum(), 0) / WIDEST) ** 3)


def kinds():
    """The kinds of people of marks.f32, for looks.tscn: {name: {male, years, groups}}."""
    return {kind_name(male, years, group): {"male": male, "years": years, "groups": np.eye(7)[group].tolist()}
            for male in (0, 1) for years in range(18, 85, 6) for group in range(7)}


def kind_name(male, years, group):
    return "%s_%d_%d" % ("man" if male > 0.5 else "woman", years, group)


class Heads:
    """Our heads in the law's directions: their vertices in mm, and how each way moves and turns their skin."""

    def __init__(self, plain, face_fit):
        self.face = head.Face()
        self.places = p = Places(self.face)
        corr, misread_as = (np.load(path) for path in face_fit.split(","))
        self.corner, self.bary = self.face.local[corr["vertices"]], corr["bary"].astype(float)
        self.sure = np.where(corr["valid"] & (self.corner >= 0).all(1), corr["sureness"], 0).astype(float)
        self.misread = misread_as["usual"][0].astype(float)  # (of a face from the front)
        self.keys, self.root = np.load(head.work("keys.npz"))["fields"].astype(float), population.law_root()
        with open(plain) as f:
            self.plain = {name: self.face.stack(who["weights"]) for name, who in json.load(f)["people"].items()}
        smiles = [sum(self.face.target("Smile_Real_%s_%s" % (kind, side)) for side in ("Left", "Right")) for kind in SMILES]
        own = np.load(head.work("smile_ways.npz"))["ways"][:OWN_SMILE].astype(float)
        moves = np.concatenate([np.tensordot(self.root.T, self.keys[1:], 1), smiles, own])
        usual = self.face.rest + self.keys[0]
        turns = np.stack([(self.normals(usual + STEP * u) - self.normals(usual - STEP * u)) / (2 * STEP) for u in moves], 2)
        rest = self.face.rest
        self.trust = self.face.area / self.face.area.mean() * (1 - p.lids) * (1 - 0.7 * p.brows) * (1 - self.face.still)
        self.trust *= (rest[:, 1] > 1518) & (rest[:, 2] > -20)
        self.read = np.flatnonzero(self.trust > 0.02)  # the vertices worth asking about
        self.trust, self.moves, self.turns = self.trust[self.read], moves.transpose(1, 2, 0)[self.read], turns[self.read]
        self.ways = len(self.root)
        self.back = np.full(self.face.n, -1)
        self.back[self.read] = np.arange(len(self.read))
        self.other = self.back[self.face.other[self.read]]
        self.other = np.where(self.other < 0, np.arange(len(self.read)), self.other)

    def normals(self, v):
        return head.normals(v, self.face.faces)

    def marks(self, v):
        return (v[self.corner] * self.bary[..., None]).sum(1)

    def made(self, kind, usual, way, smile):
        """The head of a kind of people: the usual face of people like them (keys' weights), then their own ways and smile."""
        moved = self.keys[0] + np.tensordot(usual + self.root @ way, self.keys[1:], 1)
        out = self.plain[kind] + moved
        for s, name in zip(smile, SMILES):
            out = out + s * sum(self.face.target("Smile_Real_%s_%s" % (name, side)) for side in ("Left", "Right"))
        return out


class Reading:
    """What is read of a photo about a head stood there. Per vertex of Heads.read: off (the way DAViD has the skin face, less the head's own,
    in the head's directions), counts, and what would turn or move what is read: rows for the ways, the smiles, how the head stands.
    before: the same photo's, read about nearly the same head: from how far it was taken and what hides what are as they were."""

    def __init__(self, heads, v, points, pictures, before=None):
        square, relief, image = self.pictures = pictures
        k, n = heads.read, heads.normals(v)
        marks, facing = heads.marks(v) / 1000, heads.marks(n)
        facing /= np.maximum(np.linalg.norm(facing, axis=1, keepdims=True), 1e-9)
        nears = [1 / far for far in NEAR] if before is None else [before.stance.near]
        stance = min((misread.Stance(marks + heads.misread, facing, heads.sure, points, near) for near in nears), key=lambda s: s.off)
        self.stance = stance
        px, depth, away = stance.before(v / 1000)
        a_pixel = 1000 / stance.scale
        self.clear = unhidden(heads.face, px, depth * 1000, max(2.2 / a_pixel, 0.7)) if before is None else before.clear
        faces = np.where(self.clear, (n * away).sum(1), 0)
        shown = np.clip((faces - AWAY[0]) / (AWAY[1] - AWAY[0]), 0, 1) ** 1.5
        x, y, side = square
        skin = own_skin(image, (px - [x, y]) * image.shape[0] / side, heads.places, shown, a_pixel * side / image.shape[0])
        self.skin = np.ones(len(k)) if skin is None else np.clip((skin[k] - 0.2) / 0.4, 0, 1)
        scale = relief.shape[0] / side
        blurred = cv2.GaussianBlur(relief, (0, 0), max(BLUR * scale / a_pixel, 0.3))
        at, n = (px[k] - [x, y]) * scale, n[k]
        told = sampled(blurred, at)
        size = np.maximum(np.linalg.norm(told, axis=1), 1e-6)[:, None]
        self.off = told / size @ stance.turn - n
        self.counts = heads.trust * shown[k] * self.skin * (size[:, 0] > 0.3)
        self.counts *= np.minimum(1, (STRAY / np.maximum(np.linalg.norm(self.off, axis=1), 1e-6)) ** 2)
        # What is read changes as a vertex moves (mm, in the head's directions).
        q = (v[k] / 1000 - stance.middle) @ stance.turn.T
        f = 1 / (1 - stance.near * q[:, 2])
        slide = np.zeros((len(k), 3, 3))
        for axis, way in ((0, (1.5, 0)), (1, (0, -1.5))):
            change = (sampled(blurred, at + way) - sampled(blurred, at - way)) / 3 / size @ stance.turn
            by = f[:, None] * stance.turn[axis] + (q[:, axis] * f * f * stance.near)[:, None] * stance.turn[2]
            slide += change[:, :, None] * (by * stance.scale * scale / 1000)[:, None]
        about = v[k] - stance.middle * 1000
        turns = np.stack([np.cross(e, n) - (slide @ np.cross(e, about)[..., None])[..., 0] for e in np.eye(3)], 2)
        self.rows = np.concatenate([heads.turns - slide @ heads.moves, turns, -slide, -slide @ about[..., None]], 2)


def main_ways(off, counts, how_many):
    """The main ways [off] (photos, vertices, 3) differ from one photo to the next, one deviation each, and what is left of it."""
    rows = (off * np.sqrt(counts)[..., None]).reshape(len(off), -1)
    size, mix = np.linalg.eigh(rows @ rows.T / len(rows))
    mix = mix[:, np.argsort(size)[::-1][:how_many]] * np.sqrt(len(rows))
    seen = np.maximum(np.sqrt(counts.sum(0) / len(rows)), 1e-2)
    ways = (mix.T @ rows / len(rows)).reshape(how_many, -1, 3) / seen[None, :, None]
    return ways, off - np.tensordot(mix, ways, 1)


class Errors:
    """How DAViD errs: usual (1 + SMILES, vertices, 3), on a face at rest and what a whole smile of each kind adds; ways (WAYS, vertices, 3),
    one deviation each, on any face, then a smile's; unsure (vertices), its error once both are told."""

    def __init__(self, usual, ways, unsure):
        self.usual, self.ways, self.unsure = usual, ways, unsure

    def of(self, smile):
        """What is usual on a photo that smiles so much, and its ways to err."""
        smile = np.clip(smile, 0, WIDEST)
        much = np.r_[np.ones(WAYS[0]), np.full(len(self.ways) - WAYS[0], min(smile.sum(), WIDEST))]
        return np.tensordot(np.r_[1, smile], self.usual, 1), self.ways * much[:, None, None]

    @classmethod
    def learnt(cls, off, counts, smiles, other):
        """off (photos, vertices, 3), counts (photos, vertices), smiles (photos, SMILES): a photo and its mirror image alike."""
        off, counts = np.concatenate([off, off[:, other] * np.float32([-1, 1, 1])]), np.concatenate([counts, counts[:, other]])
        smiles = np.clip(np.concatenate([smiles, smiles]), 0, WIDEST)
        total, by = np.maximum(counts.sum(0), 1e-6), np.c_[np.ones(len(off)), smiles]
        normal = np.einsum("ni,nj,nv->vij", by, by, counts) + 3 * np.diag([1e-6] + [1] * len(SMILES))
        usual = np.linalg.solve(normal, np.einsum("ni,nv,nvc->vic", by, counts, off)).transpose(1, 0, 2)
        left = off - np.tensordot(by, usual, 1).astype(np.float32)
        much = np.minimum(smiles.sum(1), WIDEST)
        rest, smiling = np.flatnonzero(much < 0.3), np.flatnonzero(much >= 0.3)
        ways, left[rest] = main_ways(left[rest], counts[rest], WAYS[0])
        # What a face at rest is misread by is told of a smiling one first; what a smile adds is what is left, over how much it smiles.
        flat = ways.reshape(WAYS[0], -1)
        for i in smiling:
            rows = flat * np.repeat(counts[i], 3)
            left[i] -= np.tensordot(np.linalg.solve(rows @ flat.T + np.eye(WAYS[0]) / 0.04, rows @ left[i].ravel()), ways, 1)
        more, over = main_ways(left[smiling] / much[smiling][:, None, None], counts[smiling], WAYS[1])
        left[smiling] = over * much[smiling][:, None, None]
        return cls(usual, np.concatenate([ways, more]), np.clip(np.sqrt(((left ** 2).sum(2) * counts).sum(0) / total / 2), 0.03, 0.6))


def beside(smile):
    """How far, before any photo, what is not the face's shape may be on one that smiles so much: the smile, whose it is, how the head stands."""
    return np.r_[np.full(2, SMILING), np.full(OWN_SMILE, np.clip(smile.sum(), 0.05, 2.5)), np.full(3, TILT), np.full(3, SHIFT), SIZE]


def asked(heads, reading, errors, smile, known, says):
    """What a photo's relief says of the ways, over the head stood there: how surely (ways, ways), and that times how far they are. A vertex
    that nothing explains counts less (glasses, a lock of hair, a fold: Student's law), and a photo that is explained less well than the
    photos the errors were learnt on counts less as a whole. known, says: the same, of what is known of the ways beside it."""
    usual, ways = errors.of(smile)
    seen = np.flatnonzero(reading.counts > 1e-4 * reading.counts.max())  # (half of them: what is turned away or hidden says nothing)
    rows = np.concatenate([reading.rows[seen], ways[:, seen].transpose(1, 2, 0)], 2).astype(np.float32)
    off, counted, unsure = (reading.off - usual)[seen].astype(np.float32), reading.counts[seen], errors.unsure[seen]
    likely, w = np.diag(np.r_[1 / beside(smile) ** 2, np.ones(len(ways))]), heads.ways
    odd, noise, total = np.ones(len(off)), 1.0, max(reading.counts.sum(), 1e-9)
    for lap in range(LAPS):
        counts = (np.sqrt(NEWS * counted * odd / noise) / unsure).astype(np.float32)
        x, y = (rows * counts[:, None, None]).reshape(-1, rows.shape[2]), (off * counts[:, None]).ravel()
        square, right = (x.T @ x).astype(float), (x.T @ y).astype(float)
        aside = square[w:, w:] + likely
        less = np.linalg.solve(aside, square[w:, :w]).T
        sure, told = square[:w, :w] - less @ square[w:, :w], right[:w] - less @ right[w:]
        if lap == LAPS - 1:
            return sure, told
        way = np.linalg.solve(known + sure, says + told)
        found = np.r_[way, np.linalg.solve(aside, right[w:] - square[w:, :w] @ way)]
        left = ((off - rows @ found.astype(np.float32)) ** 2).sum(1) / (2 * unsure ** 2)
        odd = (STUDENT + 2) / (STUDENT + 2 * left / noise)
        noise = max(1.0, (left * odd * counted).sum() / total / LEFT)


class Photos:
    """Photos by their number: who they show, their landmarks and what these say, the picture and its relief."""

    def __init__(self, marks, fits, relief, ways):
        self.folder = relief
        with open(os.path.join(relief, "views.tsv")) as f:
            self.squares = [line.rstrip("\n").split("\t") for line in f]
        self.rows = {int(r[0]): r[1:] for r in np.fromfile(marks, np.float32).reshape(-1, 1 + WHO + MARKS * 3).astype(float)}
        self.fits = {}
        for name in sorted(os.listdir(fits)):
            if name.startswith("fit_"):
                for r in np.fromfile(os.path.join(fits, name), np.float32).reshape(-1, 1 + ways * (ways + 2) + len(SMILES)).astype(float):
                    self.fits[int(r[0])] = (r[1:1 + ways], r[1 + ways:1 + 2 * ways], r[1 + 2 * ways:-len(SMILES)].reshape(ways, ways),
                                            r[-len(SMILES):])
        self.numbers = [n for n in sorted(self.fits) if os.path.exists(self.relief_of(n))]

    def relief_of(self, number):
        return os.path.join(self.folder, self.squares[number][0] + ".npy")

    def kind(self, number):
        who = self.rows[number]
        return kind_name(who[0], int(who[1]), int(who[2:9].argmax()))

    def points(self, number):
        return self.rows[number][WHO:].reshape(MARKS, 3)

    def pictures(self, number, side=256):
        """The square David was shown: where it lies (x, y, side), its relief, the photo in it."""
        _, path, x, y, size = self.squares[number]
        x, y, size = float(x), float(y), float(size)
        relief = np.load(self.relief_of(number)).astype(np.float32)
        if len(relief) > side:
            relief = cv2.resize(relief, (side, side), interpolation=cv2.INTER_AREA)
        k = side / size
        image = cv2.imread(path)
        image = cv2.warpAffine(image, np.array([[k, 0, -x * k], [0, k, -y * k]]), (side, side), flags=cv2.INTER_AREA if k < 0.6 else cv2.INTER_LINEAR)
        return (x, y, size), relief, image


def reading(heads, photos, number, way, smile, before=None):
    """What is read of a photo about the head of these ways."""
    v = heads.made(photos.kind(number), photos.fits[number][0], way, smile)
    return Reading(heads, v, photos.points(number), photos.pictures(number) if before is None else before.pictures, before)


def told(heads, photos, errors, number, rounds=ROUNDS):
    """The ways of a photo's face by its landmarks and its relief together, and how surely (what is likely before any photo in it)."""
    _, by_marks, sure, smile = photos.fits[number]
    likely, count = np.eye(len(sure)), believed(smile)
    marks, asks = BY_MARKS * (sure - likely), BY_MARKS * (sure @ by_marks)
    way, read = by_marks, None
    for _ in range(rounds):
        read = reading(heads, photos, number, way, smile, read)
        square, right = asked(heads, read, errors, smile, likely + marks, asks - (likely + marks) @ way)
        both = likely + count * (marks + square)
        way = np.linalg.solve(both, count * (asks + square @ way + right))
    return way, both


def wrong(heads, photos, number, true):
    """How DAViD errs on a photo whose face is known: per vertex, and what it counts."""
    _, by_marks, _, smile = photos.fits[number]
    r = reading(heads, photos, number, by_marks, smile)
    off = r.off - r.rows[:, :, :heads.ways] @ (true - by_marks)
    count = np.sqrt(NEWS * r.counts) / 0.1
    others = r.rows[:, :, heads.ways:]
    rows = (others * count[:, None, None]).reshape(-1, others.shape[2])
    stood = np.linalg.solve(rows.T @ rows + np.diag(1 / beside(smile) ** 2), rows.T @ (off * count[:, None]).ravel())
    return (off - others @ stood).astype(np.float32), r.counts.astype(np.float32)


def true_ways(heads, photos, names):
    """The ways of Ava-256's people over the usual face of their kind, as the game would have to make them."""
    from hidden import where
    from marks import OnOurHead
    from metric import Metric
    from people import People
    people = People(heads.face)
    metric = Metric(heads.face, where(people), OnOurHead(heads.face))
    amounts = np.load(head.work("keys.npz"))["amounts"].astype(float)
    cheeks = np.r_[0, population.cheeks_forward(heads.face, heads.keys[1:], heads.root)]
    by = metric.numbers(heads.keys[1:]).T @ heads.root
    out, done = {}, {}
    for number in photos.numbers:
        who, usual, kind = names[number], photos.fits[number][0], photos.kind(number)
        if who not in done:
            i = people.who.index(who)
            mine = amounts[i] + population.CHEEKS["male" if people.male[i] else "female"] * cheeks
            left = people.bases[i] + np.tensordot(mine, heads.keys, 1) - heads.plain[kind] - heads.keys[0] - np.tensordot(usual, heads.keys[1:], 1)
            done[who] = np.linalg.lstsq(by, metric.numbers(left[None])[0], rcond=None)[0]
        out[number] = done[who]
    return out


def kept(path, *arrays):
    names = ("usual", "ways", "unsure")
    if arrays:
        np.savez(path, **{name: a.astype(np.float32) for name, a in zip(names, arrays)})
        return None
    with np.load(path) as z:
        return Errors(*(z[name].astype(float) for name in names))


def _wrong(number):
    return wrong(_heads, _photos, number, _true[number])


def _told(job):
    number, of = job
    way, sure = told(_heads, _photos, _errors[of], number)
    return np.r_[number, _photos.fits[number][0], way, sure.ravel(), _photos.fits[number][3]].astype(np.float32)


def learn(names, out):
    """DAViD's errors on Ava-256's people; prints what the landmarks tell of people, then landmarks and relief, their errors told by others'."""
    global _true, _errors
    _true = true_ways(_heads, _photos, names)
    numbers = _photos.numbers
    with Pool(5) as pool:
        off, counts = (np.array(x) for x in zip(*pool.map(_wrong, numbers, chunksize=8)))
    who = np.unique([names[n] for n in numbers], return_inverse=True)[1]
    fold = np.random.default_rng(7).permutation(who.max() + 1)[who] % FOLDS
    smiles = np.array([_photos.fits[n][3] for n in numbers])
    everyone = Errors.learnt(off, counts, smiles, _heads.other)
    kept(out, everyone.usual, everyone.ways, everyone.unsure)
    _errors = [Errors.learnt(off[fold != k], counts[fold != k], smiles[fold != k], _heads.other) for k in range(FOLDS)]
    del off, counts
    some = np.sort(np.random.default_rng(1).permutation(len(numbers))[:CHECKED])
    numbers, fold, smiles = [numbers[i] for i in some], fold[some], smiles[some]
    with Pool(5) as pool:
        rows = np.array(pool.map(_told, zip(numbers, fold), chunksize=8))
    true, w = np.array([_true[n] for n in numbers]), _heads.ways
    front, much = np.array(["front" in _photos.squares[n][0] for n in numbers]), smiles.sum(1)
    for name, ways in (("landmarks alone", np.array([_photos.fits[n][1] for n in numbers])), ("and the relief", rows[:, 1 + w:1 + 2 * w])):
        for camera, k in (("front", front & (much < 0.3)), ("smiling", front & (much >= 0.3)), ("aside", ~front)):
            if not k.any():
                continue
            turned = [((np.tensordot(x, _heads.turns[:, :, :w], ([1], [2])) ** 2).sum(2) @ _heads.trust).sum() for x in ((true - ways)[k], true[k])]
            print("%-16s %-7s told of the ways %.3f, of the relief %.3f" % (
                name, camera, 1 - ((true - ways)[k] ** 2).sum() / (true[k] ** 2).sum(), 1 - turned[0] / turned[1]))


def _map(job):
    """What DAViD read of a photo, as the photo is cut for the network."""
    path, (x, y, side), points = job
    if not os.path.exists(path) or not points.any():
        return np.zeros((MAP, MAP, 3), np.int8)
    n = np.load(path).astype(np.float32)
    right, down, middle = axes(*points)
    # From the cut's px (twice as fine as it is kept) to DAViD's.
    a_px, fine = len(n) / side, 2 * MAP
    way = np.c_[np.c_[right, down] * 2 / fine, middle + (right + down) * (1 / fine - 1) - [x, y]] * a_px
    way[:, 2] -= 0.5
    out = cv2.warpAffine(cv2.GaussianBlur(n, (0, 0), 0.8), way, (fine, fine), flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP)
    out = cv2.resize(out, (MAP, MAP), interpolation=cv2.INTER_AREA)
    c, s = right / np.hypot(*right)
    out = np.stack([c * out[..., 0] - s * out[..., 1], s * out[..., 0] + c * out[..., 1], out[..., 2]], 2)
    size = np.linalg.norm(out, axis=2, keepdims=True)
    return np.where(size > 0.5, np.round(out / np.maximum(size, 1e-6) * 127), 0).astype(np.int8)


def maps(marks, relief, path):
    """DAViD's pictures of the photos, cut as the photos are."""
    rows = np.fromfile(marks, np.float32).reshape(-1, 1 + WHO + MARKS * 3)
    points = np.zeros((int(rows[:, 0].max()) + 1, len(FRAMED_BY), 2))
    points[rows[:, 0].astype(int)] = rows[:, 1 + WHO:].reshape(-1, MARKS, 3)[:, list(FRAMED_BY), :2]
    with open(os.path.join(relief, "views.tsv")) as f:
        squares = [line.rstrip("\n").split("\t") for line in f]
    jobs = [(os.path.join(relief, name + ".npy"), tuple(map(float, square)), p) for (name, _, *square), p in zip(squares, points)]
    out = np.lib.format.open_memmap(path, mode="w+", dtype=np.int8, shape=(len(jobs), MAP, MAP, 3))
    with Pool(5) as pool:
        for k, one in enumerate(pool.imap(_map, jobs, chunksize=64)):
            out[k] = one
    out.flush()
    print("%d photos, %d of them read by DAViD" % (len(out), (out[:, MAP // 2, MAP // 2] != 0).any(1).sum()))


def main():
    global _heads, _photos, _errors
    if sys.argv[1] == "kinds":
        with open(sys.argv[2], "w") as f:
            json.dump(kinds(), f)
        return
    if sys.argv[1] == "maps":
        maps(*sys.argv[2:5])
        return
    plain, face_fit, photos, errors = sys.argv[2:6]
    _heads = Heads(plain, face_fit)
    _photos = Photos(*photos.split(","), _heads.ways)
    print("%d photos" % len(_photos.numbers), flush=True)
    if sys.argv[1] == "learn":
        learn([square[0].split("_")[0] for square in _photos.squares], errors)
        return
    _errors = [kept(errors)]
    os.makedirs(sys.argv[6], exist_ok=True)
    path, row = os.path.join(sys.argv[6], "fit_0.f32"), 4 * (3 + 2 * _heads.ways + _heads.ways ** 2)
    there = os.path.getsize(path) // row if sys.argv[7:] == ["--on"] else 0
    with Pool(WORKERS) as pool, open(path, "r+b" if there else "wb") as f:
        f.truncate(there * row)
        f.seek(0, os.SEEK_END)
        for one in pool.imap(_told, [(n, 0) for n in _photos.numbers[there:]], chunksize=16):
            f.write(one.tobytes())
    print("%d told, %d of them by an earlier run" % (len(_photos.numbers), there))


if __name__ == "__main__":
    os.environ.setdefault("OMP_NUM_THREADS", "1")
    main()
