#!/usr/bin/env python3
"""What a smile leaves in the shape read off a photo by its landmarks, and how much shape_train.py's network sees a face smile, for it to be
taken off.

    python smile_seen.py learn <net.pt> <shape_crops.py's dir> <fits> <smile_seen.npz>                               (PyTorch's Python)
    python smile_seen.py told <face_shape.onnx> <shape_crops.py's dir> <photos or people> <out dir> [<one in so many>]   (onnxruntime's)
    python smile_seen.py left <metric.npz> <shape_crops.py's dir> <out dir> <fits>

<fits>: shape_marks.tscn's, those of FFHQ's photos (all, or as many as were fitted) in photos/ and of Ava-256's people in people/. The
recipe is in README.md, "The shape a photo shows".

A photo's face is read by its landmarks and by the network (FaceFit), and neither has seen one smile apart from the face that wears it.
smile_learn.py's moves take off what a smile does to the landmarks of people in general, and leave some of it; the network, taught on
faces drawn smiling and on people captured at rest, takes a photo's smile for the face itself. Together, a whole smile widened the mouth and
the nose by one deviation of people each, thinned the lips and shortened the chin (2026-12-27).

So how much a photo smiles is told before anything else, by a line drawn through what the network sees of it ("head", "base", as wrong as
"off"), learnt on the detector's own score of a smile, whose units are smile_learn.py's (FaceFitData.SMILES: "shut", then "teeth"). By it
the photo is read as one of a face at rest or as one that smiles: what its landmarks tell of its shape is then less sure (FaceFit.SMILING,
../real_heads/misread.py), and so is the network's word (shape_sure.py, which also learns what a smile leaves in it). Written for all the
photos, beside <smile_seen.npz>: smiles_photos.f32 and smiles_people.f32, for shape_marks.tscn --smiles, how far off each smile is told
("off"), then by the photos' numbers how much of each they have; told_photos.npy, what the network tells of FFHQ's (shape_sure.py's too).

And per unit of each smile, one number for each of the ways of the law of faces: what it leaves in the landmarks' face, which goes to
the smile's own moves ("shut", "teeth": pack_face_fit.tscn --smiles). To be learnt over fits that were told the smile, as the game's are:
left to find it by itself, a fit takes some of it for the face, and what it then leaves is not what is left in the game. From two sources,
their mean kept:

- 15 000 people of FFHQ's, one photo each, sex, age and origins being equal. A wide mouth is easily taken for a smile, by the same fit that
  finds it wide: what others say of the smile stands for it, the photo's label and how far apart its lips are.
- Ava-256's 256 people, each at rest and smiling. They all wear the same smile, told to; but it is the same face under it.

Neither alone: what Ava's people teach leaves twice as much on FFHQ's faces, and the other way round (2026-12-28, in the faces made: 0.20
and 0.06 of a deviation of people, over twelve measures of a face; 0.12 and 0.10; by both, 0.14 and 0.07).

told and left tell what a smile still leaves once all is done: what the game's network reads on each photo (or on one in so many) and on
its mirror image, for shape_marks.tscn --told; then the faces fitted.
"""
import glob
import json
import os
import sys

import numpy as np

import smile_learn
from look_crops import FFHQ

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "../../../assets/_universe/characters/human/face_population.json")) as law:
    WAYS = len(json.load(law)["spread"])  # the law of faces' own directions
MARKS, WHO, SMILES = 478, 9, 2
ROWS = {"photos": "marks", "people": "people"}   # shape_crops.py's rows of each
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
    """The photos of a rows' file of shape_crops.py's, by their numbers: who they show, how far apart their lips are; and their fits, if
    they are asked for: those that have none are left out."""

    def __init__(self, crops, rows, fits=None):
        rows = np.fromfile(os.path.join(crops, rows), np.float32).reshape(-1, 1 + WHO + MARKS * 3).astype(float)
        rows = rows[np.argsort(rows[:, 0])]
        if fits:
            width = 1 + WAYS * (WAYS + 2) + SMILES
            kept = np.r_[0, 1 + WAYS:1 + 2 * WAYS, width - SMILES:width]
            fit = np.concatenate([np.fromfile(path, np.float32).reshape(-1, width)[:, kept]
                                  for path in sorted(glob.glob(os.path.join(fits, "fit_*.f32")))]).astype(float)
            fit = fit[np.argsort(fit[:, 0])]
            rows = rows[np.isin(rows[:, 0], fit[:, 0])]
            assert len(fit) == len(rows), "not the fits of these photos: " + fits
            self.shape, self.smiles = fit[:, 1:1 + WAYS], fit[:, 1 + WAYS:]
        self.numbers, who, points = rows[:, 0].astype(int), rows[:, 1:1 + WHO], rows[:, 1 + WHO:].reshape(-1, MARKS, 3)[..., :2]
        apart = [points[:, a] - points[:, b] for a, b in (smile_learn.LIPS_INSIDE, IRISES)]
        self.lips = np.hypot(*apart[0].T) / np.hypot(*apart[1].T)
        male, years = who[:, 0], who[:, 1] / 50
        self.alike = np.c_[np.ones(len(who)), male, years, years ** 2, male * years, who[:, 3:]]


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


def said(photos, ids):
    """What others say of how much each of FFHQ's [photos] smiles: its label, how far apart its lips are."""
    return np.c_[labels(ids[photos.numbers]), np.minimum(photos.lips, WIDE_OPEN)]


def by_others(of, smiles, words, alike):
    """What each unit of [smiles] adds to [of], people being [alike]; the smiles as others' [words] tell them (two-stage least squares)."""
    first = np.c_[words, alike]
    told = first @ np.linalg.lstsq(first, smiles, rcond=None)[0]
    return np.linalg.lstsq(np.c_[told, alike], of, rcond=None)[0][:SMILES]


def over_rest(of, who, smiling):
    """[of] each photo, less the same person's at rest."""
    rest = {name: of[(who == name) & ~smiling].mean(0) for name in np.unique(who)}
    return of - np.stack([rest[name] for name in who])


def in_a_mirror(points, mirror):
    """Landmarks (n x 478 x 2, -1 to 1 from side to side) where a mirrored picture has them; [mirror]: each one's on the other side."""
    return points[:, mirror] * np.array([-1, 1], points.dtype)


def seen(net, pictures, points):
    """What the network has of each picture ([points]: where its landmarks lie) and of its mirror's, together: what it sees of the whole of
    it (n x 768), and the shape it tells."""
    import torch

    from shape_train import DEVICE, turned

    whole, shape, mirror = [], [], net.mirror.cpu().numpy()
    with torch.no_grad(), torch.autocast(DEVICE, torch.float16):
        for part in np.array_split(np.arange(len(pictures)), max(1, len(pictures) // 128)):
            x = torch.from_numpy(np.asarray(pictures[part])).to(DEVICE).permute(0, 3, 1, 2).float() / 255
            both, lie = [], np.asarray(points[part])
            for flipped in (False, True):
                there = torch.from_numpy(in_a_mirror(lie, mirror) if flipped else lie).to(DEVICE)
                told_of, pooled = net.seen(x.flip(3) if flipped else x, there)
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


def learn(net, crops, fits, out):
    """Learns both and writes them."""
    from shape_train import DEVICE, loaded

    net = loaded(net).to(DEVICE)
    photos, people = Photos(crops, "marks.f32", fits + "/photos"), Photos(crops, "people.f32", fits + "/people")
    ids, of_people = np.load(crops + "/photos.npz")["ids"], np.load(crops + "/people.npz")
    who, smiling = of_people["who"][people.numbers], of_people["smiling"][people.numbers]
    words = said(photos, ids)
    known = np.isfinite(words).all(1)
    a = by_others(photos.shape[known], photos.smiles[known], words[known], photos.alike[known])
    b = np.linalg.lstsq(over_rest(people.smiles, who, smiling)[smiling], over_rest(people.shape, who, smiling)[smiling], rcond=None)[0]
    left = (a + b) / 2
    print("left in what the landmarks tell, in deviations: FFHQ's people %.1f (shut) %.1f (teeth), Ava's %.1f %.1f; alike %.2f %.2f" % (
        *(np.linalg.norm(x) for x in (*a, *b)), *(x @ y / np.linalg.norm(x) / np.linalg.norm(y) for x, y in zip(a, b))))
    (seen_photos, told_photos), (seen_people, _) = (
        seen(net, np.load("%s/%s.npy" % (crops, name), mmap_mode="r"), np.load("%s/%s.points.npy" % (crops, name)))
        for name in ("photos", "people"))
    photos = Photos(crops, "marks.f32")
    score, ordinary = scores(ids[photos.numbers])
    known, shows = np.isfinite(score), np.maximum(photos.lips - smile_learn.SHUT, 0)
    smiles = np.c_[score / ordinary, shows / shows[score > smile_learn.SMILING].mean()][known]
    head, base, told = line(seen_photos[photos.numbers][known], smiles)
    off = (told - smiles).std(0)
    print("%d photos; a smile is seen %.2f off (r %.2f), the teeth's %.2f (r %.2f)" % (
        known.sum(), off[0], np.corrcoef(told[:, 0], smiles[:, 0])[0, 1], off[1], np.corrcoef(told[:, 1], smiles[:, 1])[0, 1]))
    moves = np.fromfile(fits + "/people/moves.f32", np.float32).reshape(1 + WAYS + SMILES, MARKS, 3).astype(float)
    eyes = [moves[0][list(corners)].mean(0) for corners in smile_learn.EYES]
    worn = (moves[1 + WAYS:] + np.einsum("sj,jic->sic", left, moves[1:1 + WAYS])) / np.hypot(*(eyes[0] - eyes[1])[:2])
    np.savez(out, shut=worn[0].astype("<f4"), teeth=worn[1].astype("<f4"), head=head, base=base, off=off)
    np.save(os.path.join(os.path.dirname(out), "told_photos.npy"), told_photos.astype("<f4"))
    for name, of in (("photos", seen_photos), ("people", seen_people)):
        np.r_[[off], of @ head + base].astype("<f4").tofile(os.path.join(os.path.dirname(out), "smiles_%s.f32" % name))


def told(network, crops, name, out, every="1"):
    """What the game's network reads on one in [every] of these photos and on its mirror image: told_<name>.f32, per photo its number, how
    surely it is told, and both; beside it, these photos' own rows of shape_crops.py's."""
    import onnxruntime

    session = onnxruntime.InferenceSession(network, providers=["CPUExecutionProvider"])
    mirror = smile_learn.mirrored()
    rows = np.fromfile("%s/%s.f32" % (crops, ROWS[name]), np.float32).reshape(-1, 1 + WHO + MARKS * 3)[::int(every)]
    rows.tofile("%s/%s.f32" % (out, ROWS[name]))
    pictures, points = np.load("%s/%s.npy" % (crops, name), mmap_mode="r"), np.load("%s/%s.points.npy" % (crops, name))
    with open("%s/told_%s.f32" % (out, name), "wb") as file:
        for number in rows[:, 0].astype(int):
            face, there = pictures[number].transpose(2, 0, 1).astype(np.float32) / 255, points[number][None]
            ways, sure = session.run(None, {"face": np.stack([face, face[..., ::-1]]), "points": np.r_[there, in_a_mirror(there, mirror)]})
            np.concatenate([[number], sure.ravel(), ways.ravel()]).astype(np.float32).tofile(file)
    print(name, len(rows))


def measures(shapes, moves):
    """MEASURES of the faces these [shapes] give a head."""
    heads = moves[0] + np.einsum("nj,jic->nic", shapes, moves[1:1 + WAYS])
    apart = lambda a, b: np.linalg.norm(heads[:, a] - heads[:, b], axis=1)  # noqa: E731
    return np.stack([np.mean([apart(*pair) for pair in pairs], 0) for pairs in MEASURES.values()], 1) / apart(*IRISES)[:, None]


def left(metric, crops, rows, fits):
    """Prints what a smile leaves in the faces fitted, and how far those of people whose heads are known are from them."""
    metric, ids, of = np.load(metric), np.load(crops + "/photos.npz")["ids"], np.load(crops + "/people.npz")
    photos, people = Photos(rows, "marks.f32", fits + "/photos"), Photos(rows, "people.f32", fits + "/people")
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
