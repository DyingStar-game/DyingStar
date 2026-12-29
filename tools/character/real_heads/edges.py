"""Where a face ends on its photo: along the jaw over a bare neck, and at the cheeks against hair or a wall, as the game's own segmenter has it.

    python edges.py <folder>          (after relief.py sculpt; before keys.py, which asks this file what hair hides)

<folder>: list.txt, the captured people's photos at rest from the front and three quarters; seen_*.jsonl and masks/, what
../face_survey/dump_landmarks.tscn --masks says of them.

-> reader/edge.npz: the part of our head that shows as a face, the same on every head (ends, shares: the points of its edge, each between two of
   the bank's vertices, so far from the first; triangles: those vertices, then those points);
   edges.npz: per photo and ray from the mouth, how far the face goes (px) and what is beside it; per view and ray, how much further that is
   than our heads' as a rule, and from one well known head to the next (mm).

A capture is a mesh pulled until photos agree, and hair that hangs beside a cheek is as good as skin to it: until 2026-12-28 ten people with
long hair had a jaw 4 to 11 mm too wide, eight of them women, which widened every woman the game draws. Their photos show where it ends.
"""
import glob
import json
import os
import sys
from multiprocessing import Pool

import cv2
import numpy as np

import ava_heads as ava
import head

VIEWS = ("front", "left", "right")
RAYS = np.arange(-30, 91, 15)       # degrees under the eyes' level, on either side of the mouth
BARE = np.tile(RAYS <= 0, 2)         # those that end over a beard (under it, the edge is the hairs')
SKIN, HAIR, NECK = 3, 1, 2          # FaceDetectNative's classes (0: what is behind)
GAP = 9.0                           # mm: a run of other classes shorter than this (the lips' corners, a strand) is crossed
BEYOND = 5.0                        # mm: how far past the edge what is beside it is looked at
LEVEL = 0.5                         # the edge runs where half of the people show face and half neck
UNLIKE = 25.0                       # mm: further than this from our head's, something else was read
COVERED = 0.9                       # an edge so far inside the landmarks' oval is a lock's, not the cheek's
TELLS = 3.5                         # mm: a ray whose edge is further from well known heads' than this tells nothing (an ear, a chin's underside)
SURE = 4.0                          # Student's law: how soon an edge over a neck is odd (it runs down where no shade ends the chin)
HAIR_SURE = 1.8                     # mm: how far an edge against hair may be from the cheek's
DOUBT = 2.0, 5.0                    # mm: a capture so far past an edge against hair is less and less skin, then hair
AROUND = 12.0                       # mm: how far about that edge
MARKS = {"right_eye": 33, "left_eye": 263, "mouth": 13}
OVAL = (10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172, 58, 132, 93,
        234, 127, 162, 21, 54, 103, 67, 109)  # the landmarks' line about the face


def crossed(ring, way):
    """How far a closed line about the middle goes along a way."""
    a, b = ring, np.roll(ring, -1, 0)
    over, under = way[0] * a[:, 1] - way[1] * a[:, 0], way[0] * b[:, 1] - way[1] * b[:, 0]
    k = (over * under <= 0) & (over != under)
    t = over[k] / (over[k] - under[k])
    return max(((a[k] @ way) * (1 - t) + (b[k] @ way) * t).max(initial=0), 0)


class Photo:
    """A captured person's photo: the camera, their head's place before it, and the segmenter's classes there."""

    def __init__(self, person, frame, view, points=None, mask=None):
        self.person, self.frame, self.view, self.mask = person, frame, view, mask
        with open(f"{ava.DATA}/{person}/meta.json") as f:
            self.meta = json.load(f)
        if points is not None:
            eyes = points[MARKS["left_eye"], :2] - points[MARKS["right_eye"], :2]
            self.look_along(points[MARKS["mouth"], :2], eyes / np.linalg.norm(eyes), RAYS)
            ring = points[list(OVAL), :2] - self.mouth
            self.oval = np.array([crossed(ring, way) for way in self.ways])

    def look_along(self, mouth, along, rays):
        """The ways from the mouth's middle: rays (degrees under the eyes' line [along]) on the photo's left, then on its right."""
        down, turn = np.array([-along[1], along[0]]), np.radians(rays)[:, None]
        self.mouth, self.ways = mouth, np.concatenate([along * side * np.cos(turn) + down * np.sin(turn) for side in (-1, 1)])

    def stand(self, laid, caught):
        """laid: how our head goes to the capture (turn, size, shift); caught: the capture's vertices, in the people's common frame."""
        r, t = head.rigid(caught[ava.OUTER], ava.load_ply(f"{ava.DATA}/{self.person}/{self.frame}.ply")[ava.OUTER])
        turn, size, shift = laid
        self.turn, self.shift = size * r @ turn, r @ shift + t
        return self

    def facing(self):
        """The turn from our head's directions to the camera's (right, down, away)."""
        turn = np.array(self.meta["cameras"][self.view]["T"])[:3, :3] @ np.array(self.meta["head_pose"][self.frame])[:, :3] @ self.turn
        return turn / np.cbrt(np.linalg.det(turn))

    def seen(self, v):
        """Where our head's points fall on it (px), and how many mm a pixel is there."""
        return ava.in_photo(self.meta, self.frame, self.view, v @ self.turn.T + self.shift)

    def edges(self, mm):
        """Per way, how far from the mouth the face's skin goes (px; 0 where it is not seen to end) and what is beside it (-1: nothing told)."""
        out = np.zeros((len(self.ways), 2))
        out[:, 1] = -1
        tall, wide = self.mask.shape
        for k, way in enumerate(self.ways):
            t = np.arange(0, int(200 / mm))
            x, y = np.floor(self.mouth[:, None] + way[:, None] * t).astype(int)
            within = (x >= 0) & (y >= 0) & (x < wide) & (y < tall)
            t = t[: len(t) if within.all() else within.argmin()]
            skin = np.flatnonzero(self.mask[y[: len(t)], x[: len(t)]] == SKIN)
            ends = np.flatnonzero(np.diff(np.r_[skin, 10 ** 6]) > GAP / mm)
            if len(skin) and skin[ends[0]] + BEYOND / mm < len(t):
                last = skin[ends[0]]
                beside = int(last + BEYOND / mm)
                out[k] = last, self.mask[y[beside], x[beside]]
        return out


class FacePart:
    """The part of our head that shows as a face: its triangles, those astride its edge cut along it."""

    def __init__(self, face, points, triangles):
        """points (k, 3): two of the face's vertices and how far from the one to the other; triangles: vertices, then those points."""
        self.n, self.points = face.n, points
        a, b, share = points[:, 0].astype(int), points[:, 1].astype(int), points[:, 2]
        ends = np.unique(np.sort(np.concatenate([triangles[:, k] for k in ([0, 1], [1, 2], [2, 0])]), 1), axis=0)
        whole = np.arange(self.n)
        self.first, self.second, self.share = np.r_[whole, a], np.r_[whole, b], np.r_[np.zeros(self.n), share]
        self.ends = ends

    def reach(self, px, centre, ways):
        """How far a head whose vertices fall at [px] goes from [centre] along each way (px), and where: four vertices and how much of each."""
        p = px[self.first] * (1 - self.share)[:, None] + px[self.second] * self.share[:, None] - centre
        a, b = p[self.ends[:, 0]], p[self.ends[:, 1]]
        far, corners, shares = np.zeros(len(ways)), np.zeros((len(ways), 4), int), np.zeros((len(ways), 4))
        for k, (x, y) in enumerate(ways):
            over, under = x * a[:, 1] - y * a[:, 0], x * b[:, 1] - y * b[:, 0]
            cut = np.flatnonzero((over * under <= 0) & (over != under))
            if not len(cut):
                continue
            t = over[cut] / (over[cut] - under[cut])
            at = (a[cut] @ [x, y]) * (1 - t) + (b[cut] @ [x, y]) * t
            most = at.argmax()
            if at[most] <= 0:
                continue
            i, j = self.ends[cut[most]]
            far[k] = at[most]
            corners[k] = self.first[i], self.second[i], self.first[j], self.second[j]
            u, s, w = t[most], self.share[i], self.share[j]
            shares[k] = (1 - u) * (1 - s), (1 - u) * s, u * (1 - w), u * w
        return far, corners, shares


class Edges:
    """What the captured people's photos say of heads being made for them."""

    def __init__(self, face, people, captured):
        """captured: the people's fields, over their plain bodies, that their captures were laid on ours with (targets_relief.npz)."""
        told = np.load(head.work("edges.npz"))
        self.part, self.usual, self.unsure = known_part(face), told["usual"], told["unsure"]
        self.photos, self.shaved = {}, ~people.male | (people.beard < 0.5)
        k = people.seen
        self.laid = [head.similarity(v[k], c[k], True) for v, c in zip(people.bases + captured, people.captured)]
        caught = np.load(head.work("heads.npz"))["heads"].astype(float)
        with open(told["folder"].item() + "/photos.json") as f:
            seen = {name: np.array(points) for name, points in json.load(f).items()}
        for name, far, beside in zip(told["names"].tolist(), told["far"], told["beside"]):
            person, frame, view = name.split("_")
            i = people.who.index(person)
            photo = Photo(person, frame, view, seen[name]).stand(self.laid[i], caught[i])
            photo.far, photo.beside = far, beside
            self.photos.setdefault(i, []).append(photo)

    def of(self, i, v):
        """Of person i's head [v]: per edge seen, four vertices and how much of each it is at; the way it goes when a photo asks for it to; how
        much further it is asked for (mm); how surely (1 / mm2, 0 where a lock covers it); and whether hair is beside it."""
        out = []
        for photo in self.photos.get(i, []):
            px, mm = photo.seen(v)
            far, corners, shares = self.part.reach(px, photo.mouth, photo.ways)
            view = VIEWS.index(photo.view)
            hair = photo.beside == HAIR
            tells = (photo.far > 0) & (far > 0) & (self.unsure[view] < TELLS) & (self.shaved[i] | BARE)
            for k in np.flatnonzero(tells):
                at = (v[corners[k]] * shares[k][:, None]).sum(0)
                near = photo.seen(at + np.r_[np.zeros((1, 3)), np.eye(3)])
                way = (near[0][1:] - near[0][0]) @ photo.ways[k] * near[1][0]
                gap = (photo.far[k] - far[k]) * near[1][0] - self.usual[view, k]
                sure = 1 / (max(self.unsure[view, k], HAIR_SURE) if hair[k] else self.unsure[view, k]) ** 2
                if photo.beside[k] == NECK:
                    sure *= (SURE + 1) / (SURE + gap ** 2 * sure)
                if hair[k] and photo.far[k] < COVERED * photo.oval[k] and gap < 0:
                    sure = 0
                if abs(gap) < UNLIKE:
                    out.append((corners[k], shares[k], way, gap, sure, hair[k]))
        return [np.array(x) for x in zip(*out)] if out else None

    def doubted(self, i, v, seen):
        """[seen] (0 to 1 per vertex) of person i's captured head [v], less what is hair there: what is far past the edge its photos show."""
        told = self.of(i, v)
        if told is None:
            return seen
        corners, shares, _, gap, _, hair = told
        out = seen.copy()
        for k in np.flatnonzero(hair & (gap < -DOUBT[0])):
            at = (v[corners[k]] * shares[k][:, None]).sum(0)
            hidden = np.exp(-((v - at) ** 2).sum(1) / (2 * AROUND ** 2)) * head.step(*DOUBT, -gap[k])
            out = np.minimum(out, seen * (1 - hidden))
        return out


def known_part(face):
    """The part of our head that shows as a face, as main() left it."""
    part = np.load(head.work("reader/edge.npz"))
    points, triangles = np.c_[face.local[part["ends"]], part["shares"]], part["triangles"]
    whole = triangles < len(face.local)
    return FacePart(face, points, np.where(whole, face.local[np.where(whole, triangles, 0)], triangles - len(face.local) + face.n))


def read(folder):
    """The photos of a folder: {name: its landmarks (px)}."""
    out = {}
    for path in sorted(glob.glob(folder + "/seen_*.jsonl")):
        with open(path) as f:
            for one in map(json.loads, f):
                if one["found"]:
                    person = os.path.basename(os.path.dirname(one["path"]))
                    name = person + "_" + os.path.splitext(os.path.basename(one["path"]))[0]
                    out[name] = np.array(one["points"]).reshape(-1, 3)
    return out


def _photo(name):
    """One photo: per triangle of our head's face, how much of it shows as skin of the face and of the neck; how far it goes, along each way."""
    person, frame, view = name.split("_")
    i = _people.who.index(person)
    mask = cv2.imread(f"{_folder}/masks/{name}.png", 0)
    photo = Photo(person, frame, view, _seen[name], mask).stand(_laid[i], _caught[i])
    px, mm = photo.seen(_heads[i])
    a_pixel = np.median(mm)
    small = 1.2 / a_pixel  # (1.2 mm a pixel, to see which triangle is before which)
    corner = np.floor(px.min(0))
    size = np.ceil((px.max(0) - corner) / small).astype(int) + 2
    ids = np.full(size[::-1], -1, np.int32)
    p = _people.head.faces
    depth = mm[p].mean(1)
    at = np.round((px - corner) / small * 16).astype(np.int32)[p]
    for t in np.argsort(-depth):
        cv2.fillConvexPoly(ids, at[t], int(t), cv2.LINE_8, 4)
    y, x = np.nonzero(ids >= 0)
    where = np.floor(np.stack([x, y], 1) * small + corner).astype(int)
    within = (where >= 0).all(1) & (where[:, 0] < mask.shape[1]) & (where[:, 1] < mask.shape[0])
    ids, what = ids[y, x][within], mask[where[within, 1], where[within, 0]]
    shows = [np.bincount(ids[what == kind], minlength=len(p)) for kind in (SKIN, NECK)]
    return np.array(shows, np.uint16), photo.edges(a_pixel)


def _reach(name):
    person, frame, view = name.split("_")
    i = _people.who.index(person)
    photo = Photo(person, frame, view, _seen[name]).stand(_laid[i], _caught[i])
    px, mm = photo.seen(_heads[i])
    far, corners, shares = _part.reach(px, photo.mouth, photo.ways)
    return far, (mm[corners] * shares).sum(1)


def face_part(face, shows, people):
    """The points and the triangles of our head that show as a face. shows (photos, 2, triangles); people (photos,)."""
    share, count = np.zeros(face.n), np.zeros(face.n)
    for person in np.unique(people):
        skin, neck = shows[people == person].astype(float).sum(0)
        told = skin + neck >= 6
        for k in range(3):
            np.add.at(share, face.faces[told, k], skin[told] / (skin + neck)[told])
            np.add.at(count, face.faces[told, k], 1)
    share = np.where(count >= 5, share / np.maximum(count, 1), np.nan)
    share = np.nanmean([share, share[face.other]], 0)  # (both sides alike)
    over, points, known, triangles = share - LEVEL, [], {}, []

    def between(a, b):
        key = (min(a, b), max(a, b))
        if key not in known:
            known[key] = face.n + len(points)
            points.append((*key, over[key[0]] / (over[key[0]] - over[key[1]])))
        return known[key]

    for t in face.faces:
        if np.isnan(over[t]).any():
            continue
        face_side = over[t] >= 0
        if face_side.all():
            triangles.append(tuple(t))
        elif face_side.any():
            alone = int(np.flatnonzero(face_side == (face_side.sum() == 1))[0])
            a, b, c = t[alone], t[(alone + 1) % 3], t[(alone + 2) % 3]
            if face_side.sum() == 1:
                triangles.append((a, between(a, b), between(a, c)))
            else:
                triangles += [(b, c, between(a, b)), (c, between(a, c), between(a, b))]
    return np.array(points), np.array(triangles)


def main():
    global _people, _folder, _seen, _heads, _laid, _caught, _part
    from people import People
    _folder = os.path.abspath(sys.argv[1])
    face = head.Face()
    _people, _seen = People(face), read(_folder)
    _caught = np.load(head.work("heads.npz"))["heads"].astype(float)
    _heads = _people.bases + np.load(head.work("targets_relief.npz"))["targets"].astype(float)
    k = _people.seen
    _laid = [head.similarity(v[k], c[k], True) for v, c in zip(_heads, _people.captured)]
    names = sorted(n for n in _seen if n.split("_")[0] in _people.who and n.split("_")[2] in VIEWS)
    with Pool(6) as pool:
        shows, told = zip(*pool.imap(_photo, names, 8))
        shows, told = np.array(shows), np.array(told)
    who = np.array([_people.who.index(n.split("_")[0]) for n in names])
    points, triangles = face_part(face, shows, who)
    _part = FacePart(face, points, triangles)
    with Pool(6) as pool:
        far, mm = (np.array(x) for x in zip(*pool.imap(_reach, names, 8)))
    gaps = np.where((told[..., 0] > 0) & (far > 0), (told[..., 0] - far) * mm, np.nan)
    gaps[abs(gaps) > UNLIKE] = np.nan
    # What is usual: on the heads nothing hides, a shaved man's with short hair.
    beside, view = told[..., 1], np.array([VIEWS.index(n.split("_")[2]) for n in names])
    bare = _people.male[who] & (_people.beard[who] < 0.5)
    usual, unsure = np.full((2, len(VIEWS), 2 * len(RAYS)), np.nan)
    for v in range(len(VIEWS)):
        for w in range(2 * len(RAYS)):
            k = bare & (view == v) & (beside[:, w] != HAIR) & np.isfinite(gaps[:, w])
            each = np.array([np.median(gaps[k & (who == i), w]) for i in np.unique(who[k])])
            if len(each) >= 20:
                usual[v, w] = np.median(each)
                unsure[v, w] = max(1.0, np.subtract(*np.percentile(each, [75, 25])) / 1.349)
        print("%-6s" % VIEWS[v], " ".join("%s%+d: %+.1f ±%.1f" % ("rl"[w >= len(RAYS)], RAYS[w % len(RAYS)], usual[v, w], unsure[v, w])
                                          for w in range(2 * len(RAYS))))
    os.makedirs(head.work("reader"), exist_ok=True)
    body = np.where(triangles < face.n, face.ids[np.where(triangles < face.n, triangles, 0)], triangles - face.n + len(face.local))
    np.savez(head.work("reader/edge.npz"), ends=face.ids[points[:, :2].astype(int)].astype("<i4"), shares=points[:, 2].astype("<f4"),
             triangles=body.astype("<i4"))
    np.savez(head.work("edges.npz"), names=names, far=told[..., 0], beside=beside, usual=usual, unsure=unsure, folder=_folder)
    with open(_folder + "/photos.json", "w") as f:
        json.dump({n: np.round(_seen[n], 2).tolist() for n in names}, f)
    print("%d photos of %d people; the face is %d of our head's %d triangles" % (len(names), len(set(who)), len(triangles), len(face.faces)))
    hair = beside == HAIR
    odd = np.where(hair & (gaps - usual[view] < -3), gaps - usual[view], np.nan)
    worst = [(np.nanmean(odd[who == i]), _people.who[i]) for i in set(who) if np.isfinite(odd[who == i]).sum() >= 4]
    print("hair taken for skin:", " ".join("%s %+.1f" % (n, x) for x, n in sorted(worst)))


if __name__ == "__main__":
    main()
