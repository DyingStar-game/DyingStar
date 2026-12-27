#!/usr/bin/env python3
"""What a smile leaves in the shape read off a photo, and how much shape_train.py's network sees a face smile, for it to be taken off.

    python smile_seen.py learn <net.pt> <metric.npz> <sure.npz> <shape_crops.py's dir> <fits> <smile_seen.npz>     (PyTorch's Python)
    python smile_seen.py told <face_shape.onnx> <shape_crops.py's dir> <out dir>                                   (onnxruntime's)
    python smile_seen.py left <metric.npz> <shape_crops.py's dir> <fits>

<fits>: shape_marks.tscn's, those of FFHQ's photos in photos/ and of Ava-256's people in people/. The recipe is in README.md, "The shape a
photo shows".

A photo's face is read by its landmarks and by the network (FaceFit), and neither has seen one smile apart from the face that wears it.
smile_learn.py's moves take off what a smile does to the landmarks of people in general, and leave some of it; the network, taught on
faces drawn smiling and on people captured at rest, takes a photo's smile for the face itself. Together, a whole smile widened the mouth and
the nose by one deviation of people each, thinned the lips and shortened the chin (2026-12-27).

So, per unit of the smiles the landmarks' fit finds ("shut", then "teeth": FaceFitData.SMILES), two numbers for each of the ways of
the law of faces: what it leaves in the landmarks' face, which goes to the smile's own moves ("shut", "teeth": pack_face_fit.tscn
--smiles), and what it leaves in what the network tells ("leaves": shape_export.py takes it off). Each from two sources, their mean kept:

- 15 000 people of FFHQ's, one photo each, sex, age and origins being equal. A wide mouth is easily taken for a smile, by the same fit that
  finds it wide: what others say of the smile stands for it, the photo's label and how far apart its lips are.
- Ava-256's 256 people, each at rest and smiling. They all wear the same smile, told to; but it is the same face under it.

They agree, and what one of them teaches takes off the other's (0.28 and 0.10 left of 0.56 and 0.48, in deviations of people, over twelve
measures of a face). How much a photo smiles is told by a line drawn through what the network sees of it ("head", "base", as wrong as
"off"), learnt on the detector's own score of a smile, whose units are smile_learn.py's.
"""
import glob
import json
import os
import sys

import numpy as np

import smile_learn
from look_crops import FFHQ

MARKS, WHO, WAYS, SMILES = 478, 9, 60, 2
RIDGE = 1000.0
FOLDS = 5
WIDE_OPEN = 0.3                # lips this far apart (over the eyes' distance) and more tell no more of a smile
SMILES_WELL = 0.35             # Ava's people are asked for a smile: a photo counts from this much of one
# Of a face's measures, between landmarks, in distances between its eyes: what a smile could be taken for.
IRISES = (468, 473)
MEASURES = {
    "eyes' opening": ((159, 145), (158, 153), (160, 144), (386, 374), (385, 380), (387, 373)), "mouth, wide": ((61, 291),),
    "nose, wide": ((129, 358),), "cheeks, wide": ((116, 345),), "face, wide": ((234, 454),), "jaw, wide": ((172, 397),),
    "brow over the eye": ((105, 33), (334, 263)), "upper lip": ((0, 13),), "lower lip": ((14, 17),), "nose to lip": ((2, 0),),
    "lip to chin": ((17, 152),), "eyes to chin": ((168, 152),)}


class Photos:
    """The photos of a rows' file of shape_crops.py's, by their numbers: who they show, how far apart their lips are; and their fits."""

    def __init__(self, crops, rows, fits):
        rows = np.fromfile(os.path.join(crops, rows), np.float32).reshape(-1, 1 + WHO + MARKS * 3).astype(float)
        rows = rows[np.argsort(rows[:, 0])]
        self.numbers, who, points = rows[:, 0].astype(int), rows[:, 1:1 + WHO], rows[:, 1 + WHO:].reshape(-1, MARKS, 3)[..., :2]
        apart = [points[:, a] - points[:, b] for a, b in (smile_learn.LIPS_INSIDE, IRISES)]
        self.lips = np.hypot(*apart[0].T) / np.hypot(*apart[1].T)
        male, years = who[:, 0], who[:, 1] / 50
        self.alike = np.c_[np.ones(len(who)), male, years, years ** 2, male * years, who[:, 3:]]
        width = 1 + WAYS * (WAYS + 2) + SMILES
        kept = np.r_[0, 1 + WAYS:1 + 2 * WAYS, width - SMILES:width]
        fit = np.concatenate([np.fromfile(path, np.float32).reshape(-1, width)[:, kept]
                              for path in sorted(glob.glob(os.path.join(fits, "fit_*.f32")))]).astype(float)
        fit = fit[np.argsort(fit[:, 0])]
        assert (fit[:, 0].astype(int) == self.numbers).all(), "not the fits of these photos: " + fits
        self.shape, self.smiles = fit[:, 1:1 + WAYS], fit[:, 1 + WAYS:]


def labels(ids):
    """How much FFHQ's photos smile, as ffhq-features' label says (0..1; NaN without one)."""
    out = np.full(len(ids), np.nan)
    for k, number in enumerate(ids):
        faces = json.load(open(os.path.join(FFHQ, "features/json", "%s.json" % number)))
        out[k] = faces[0]["faceAttributes"]["smile"] if faces else np.nan
    return out


def scores(ids):
    """The detector's own score of a smile, per photo of FFHQ's (NaN where the survey has none), and its mean among those who smile."""
    survey = np.load(smile_learn.SURVEY, allow_pickle=True)
    names = [str(name) for name in survey["blendshape_names"]]
    all_scores = survey["scores"][:, [names.index("mouthSmileLeft"), names.index("mouthSmileRight")]].mean(1)
    at = {os.path.basename(str(path))[:5]: score for path, score in zip(survey["paths"], all_scores)}
    return np.array([at.get(str(number), np.nan) for number in ids]), all_scores[all_scores > smile_learn.SMILING].mean()


def by_others(of, smiles, words, alike):
    """What each unit of [smiles] adds to [of], people being [alike]; the smiles as others' [words] tell them (two-stage least squares)."""
    first = np.c_[words, alike]
    told = first @ np.linalg.lstsq(first, smiles, rcond=None)[0]
    return np.linalg.lstsq(np.c_[told, alike], of, rcond=None)[0][:SMILES]


def over_rest(of, who, smiling):
    """[of] each photo, less the same person's at rest."""
    rest = {name: of[(who == name) & ~smiling].mean(0) for name in np.unique(who)}
    return of - np.stack([rest[name] for name in who])


def seen(net, pictures):
    """What the network has of each picture and of its mirror's, together: its last layer (n x 960), and the shape it tells."""
    import torch

    from shape_train import DEVICE, turned

    whole, shape = [], []
    with torch.no_grad(), torch.autocast(DEVICE, torch.float16):
        for part in np.array_split(np.arange(len(pictures)), max(1, len(pictures) // 128)):
            x = torch.from_numpy(np.asarray(pictures[part])).to(DEVICE).permute(0, 3, 1, 2).float() / 255
            both = []
            for flipped in (False, True):
                told_of, pooled = net.seen(x.flip(3) if flipped else x)
                both.append((pooled.float(), turned(told_of.float(), torch.full((len(x),), flipped, device=DEVICE))))
            whole.append((both[0][0] + both[1][0]).cpu().numpy() / 2)
            shape.append((both[0][1] + both[1][1]).cpu().numpy() / 2)
    return np.concatenate(whole).astype(float), np.concatenate(shape).astype(float)


def line(seen_of, smiles):
    """The straight line from what the network sees to the [smiles]: its slopes and its base; what it tells of photos it was not drawn
    through."""
    middle, spread = seen_of.mean(0), seen_of.std(0) + 1e-6
    x = np.c_[(seen_of - middle) / spread, np.ones(len(seen_of))]
    ridge = RIDGE * np.diag(np.r_[np.ones(x.shape[1] - 1), 0])
    drawn = lambda k: np.linalg.solve(x[k].T @ x[k] + ridge, x[k].T @ smiles[k])  # noqa: E731
    held, told = np.arange(len(x)) % FOLDS, np.zeros_like(smiles)
    for fold in range(FOLDS):
        told[held == fold] = x[held == fold] @ drawn(held != fold)
    slopes = drawn(np.arange(len(x)))
    head = slopes[:-1] / spread[:, None]
    return head, slopes[-1] - middle @ head, told


def learn(net, metric, sure, crops, fits, out):
    """Learns both and writes them."""
    import torch

    from shape_train import DEVICE, Net

    kept = torch.load(net, map_location="cpu", weights_only=False)
    net = Net(kept["ways"])
    net.load_state_dict(kept["net"])
    net = net.to(DEVICE).eval()
    sure = np.load(sure)
    photos, people = Photos(crops, "marks.f32", fits + "/photos"), Photos(crops, "people.f32", fits + "/people")
    ids, of_people = np.load(crops + "/photos.npz")["ids"][photos.numbers], np.load(crops + "/people.npz")
    who, smiling = of_people["who"][people.numbers], of_people["smiling"][people.numbers]
    # (the crops of FFHQ's are read whole, in their order: that is their numbers'.)
    seen_photos, told_photos = seen(net, np.load(crops + "/photos.npy", mmap_mode="r"))
    _, told_people = seen(net, np.load(crops + "/people.npy")[people.numbers])
    word, (score, ordinary) = labels(ids), scores(ids)
    known = np.isfinite(word) & np.isfinite(score)
    lips = np.minimum(photos.lips, WIDE_OPEN)
    left, agree = [], []
    for name, of, theirs in (("landmarks", photos.shape, people.shape),
                             ("network", told_photos[photos.numbers] @ sure["gain"].T, told_people @ sure["gain"].T)):
        a = by_others(of[known], photos.smiles[known], np.c_[word, lips][known], photos.alike[known])
        b = np.linalg.lstsq(over_rest(people.smiles, who, smiling)[smiling], over_rest(theirs, who, smiling)[smiling], rcond=None)[0]
        left.append((a + b) / 2)
        agree = [np.linalg.norm(x) for x in (*a, *b)] + [x @ y / np.linalg.norm(x) / np.linalg.norm(y) for x, y in zip(a, b)]
        print("left in what the %s tell, in deviations: FFHQ's people %.1f (shut) %.1f (teeth), Ava's %.1f %.1f; alike %.2f %.2f" % (
            name, *agree))
    shows = np.maximum(photos.lips - smile_learn.SHUT, 0)
    smiles = np.c_[score / ordinary, shows / shows[score > smile_learn.SMILING].mean()][known]
    head, base, told = line(seen_photos[photos.numbers][known], smiles)
    off = (told - smiles).std(0)
    print("%d photos; a smile is seen %.2f off (r %.2f), the teeth's %.2f (r %.2f)" % (
        known.sum(), off[0], np.corrcoef(told[:, 0], smiles[:, 0])[0, 1], off[1], np.corrcoef(told[:, 1], smiles[:, 1])[0, 1]))
    moves = np.fromfile(fits + "/photos/moves.f32", np.float32).reshape(1 + WAYS + SMILES, MARKS, 3).astype(float)
    eyes = [moves[0][list(corners)].mean(0) for corners in smile_learn.EYES]
    worn = (moves[1 + WAYS:] + np.einsum("sj,jic->sic", left[0], moves[1:1 + WAYS])) / np.hypot(*(eyes[0] - eyes[1])[:2])
    np.savez(out, shut=worn[0].astype("<f4"), teeth=worn[1].astype("<f4"), leaves=left[1], head=head, base=base, off=off)


def told(network, crops, out):
    """What the game's network reads on each picture and on its mirror's, for shape_marks.tscn --told: told_photos.f32, told_people.f32."""
    import onnxruntime

    session = onnxruntime.InferenceSession(network, providers=["CPUExecutionProvider"])
    for name in ("photos", "people"):
        pictures = np.load("%s/%s.npy" % (crops, name), mmap_mode="r")
        ways, sure = [], None
        for part in np.array_split(np.arange(len(pictures)), max(1, len(pictures) // 64)):
            x = np.asarray(pictures[part]).transpose(0, 3, 1, 2).astype(np.float32) / 255
            both = [session.run(None, {"face": np.ascontiguousarray(way)}) for way in (x, x[..., ::-1])]
            sure = both[0][1]
            ways.append(np.c_[both[0][0], both[1][0]])
        np.concatenate([sure.ravel(), np.concatenate(ways).ravel()]).astype(np.float32).tofile("%s/told_%s.f32" % (out, name))
        print(name, len(pictures))


def measures(shapes, moves):
    """MEASURES of the faces these [shapes] give a head."""
    heads = moves[0] + np.einsum("nj,jic->nic", shapes, moves[1:1 + WAYS])
    apart = lambda a, b: np.linalg.norm(heads[:, a] - heads[:, b], axis=1)  # noqa: E731
    return np.stack([np.mean([apart(*pair) for pair in pairs], 0) for pairs in MEASURES.values()], 1) / apart(*IRISES)[:, None]


def left(metric, crops, fits):
    """Prints what a smile leaves in the faces fitted, and how far those of people whose heads are known are from them."""
    metric, ids, of = np.load(metric), np.load(crops + "/photos.npz")["ids"], np.load(crops + "/people.npz")
    photos, people = Photos(crops, "marks.f32", fits + "/photos"), Photos(crops, "people.f32", fits + "/people")
    moves = np.fromfile(fits + "/photos/moves.f32", np.float32).reshape(1 + WAYS + SMILES, MARKS, 3).astype(float)
    who, smiling = of["who"][people.numbers], of["smiling"][people.numbers]
    root = np.linalg.inv(metric["root"].astype(float))
    true = (of["face"] - of["usual"])[people.numbers][:, 1:].astype(float) @ root.T
    size = lambda e: np.sqrt(np.einsum("ni,ij,nj->n", e, metric["whole"].astype(float), e)).mean()  # noqa: E731
    smiles_well = smiling & (over_rest(people.smiles, who, smiling)[:, 0] > SMILES_WELL)
    names = np.unique(who)
    rest = np.stack([people.shape[(who == name) & ~smiling].mean(0) for name in names])
    print("Ava's people: %.2f mm off their heads at rest, %.2f smiling; one's two faces %.2f mm apart, two people's %.2f" % (
        size((people.shape - true)[~smiling]), size((people.shape - true)[smiles_well]),
        size(over_rest(people.shape, who, smiling)[smiles_well]), size(rest - np.roll(rest, 37, 0))))
    word = labels(ids[photos.numbers])
    known = np.isfinite(word)
    ours = measures(photos.shape, moves)
    spread = ours.std(0)
    a = np.linalg.lstsq(np.c_[word, photos.alike][known], ours[known], rcond=None)[0][0] / spread
    b = over_rest(measures(people.shape, moves), who, smiling)[smiles_well].mean(0) / spread
    print("What a whole smile leaves, in deviations of people: over FFHQ's, and from the rest of the same person's (Ava-256)")
    for name, x, y in zip(MEASURES, a, b):
        print("  %-18s %+.2f  %+.2f" % (name, x, y))
    print("  %-18s  %.2f   %.2f" % ("in the middle", np.abs(a).mean(), np.abs(b).mean()))


if __name__ == "__main__":
    {"learn": learn, "told": told, "left": left}[sys.argv[1]](*sys.argv[2:])
