"""How MediaPipe's landmarks lie on photos, off the place of our head where they are supposed to: the photo reader's errors (FaceFit).

    python misread.py <people> <photos.jsonl>,<turned.jsonl> <corr.npz> <smiling.jsonl> <smile.npz> <misread.npz>

A detector reads a whole brow, a jaw or a cheek's edge a few millimetres off, all its landmarks together, and more so on an unusual
face, which it draws back to a usual one. Taken for noise of each landmark, that went into the faces made from photos. It is learnt
on the 256 people, whose heads are known and whose photos' cameras are too. Told apart, for the photo of a face, for one turned aside, for
one of a face that smiles and for one turned a little:
  usual   what it does to everybody: where a photo's landmarks are, off those of their head as the game wears it, stood where it truly
          was before the camera. Laid on the photo's landmarks instead, it hides what looks like another stance: their heads tipped back
          by 2 degrees there, and a head stood so shows a jaw 1.5 mm wider on either side than its photo's outline (2026-12-28)
  ways    the WAYS main ways it errs from one photo to the next, one deviation each, their head laid on the photo's landmarks: FaceFit
          looks for the stance itself
  unsure  how far each landmark still is once both are told
A smile is taken off a photo as smiles are as a rule (<smile.npz>), and everyone has their own: what is left of theirs is an error of the
reading, over those of their face at rest, or it goes into the shape of their head. Told so, and the network's word too (../face_survey/
shape_sure.py), a photo of somebody who smiles tells 0.25 of what sets the relief of their face apart from that of people like them, for
0.20 (256 people, each judged by what the others taught, 2026-12-28; at rest 0.39 for 0.38).
The more a head is turned, the more its cheeks and its jaw are misread, and otherwise: a photo turned by 45 degrees read as one from the
front made a head worse than the mean face of people like it (-0.31 of what sets it apart; 0.27 as what it is), one turned by 30 told
0.15 of it, 0.28 as what it is (2026-12-29). In between, a photo errs as the two kinds it lies between do (FaceFit.TURNS).
All in metres on the head, in its own directions. No photo nor anybody's face comes out of here, only how a detector errs over all.

<people>: looks.tscn's <name> for people.json. <photos.jsonl>: dump_landmarks.tscn's on Ava-256's photos, developed
(../face_survey/ava/develop.py): *_front, *_left, *_right; <turned.jsonl>: *_left15, *_right15, *_left28, *_right28. <smiling.jsonl>: the same of the photos where they were asked for a smile.
<corr.npz>: reader_marks.py's. <smile.npz>: ../face_survey/smile_learn.py's, or smile_seen.py's, which the game has.
Then: pack_face_fit.tscn --misread=<misread.npz>.

(What a photo adds to the same head drawn by the game was learnt too, for PhotoMirror to set a whole face right by: it took the faces
further from the true ones, and is gone.)
"""
import json
import os
import sys
from multiprocessing import Pool

import numpy as np

import edges
import features
import head
from people import People

WAYS = 40
FLOOR = 0.15e-3        # m: no landmark is surer than this
TOLD = 0.5             # a landmark that shows on fewer photos of a kind, or less than this, is told by none
IRISES = [473, 476, 475, 474, 477, 468, 471, 470, 469, 472]  # each iris landmark's on the other eye
MARKS = 478
SMILES = 0.3           # a photo smiles from this much of an ordinary smile on
# Its errors count as this many times what they are here (their squares): few people taught them, each asked for the same smile. (On people
# left out, both words together tell the most at 1.5: 0.268 of their relief, for 0.262 at 1 and 0.269, with less of the whole face, at 2.5.)
OWN_SMILE = 1.5
TURNED = 0.295         # how far the heads turned a little are turned (FaceFit.turn), in the middle
EYES = (33, 133), (263, 362)  # the corners of each: smiles are told in distances between their middles


def similarity(head, seen, count):
    count = count / count.sum()
    mh, ms = count @ head, count @ seen
    u, size, vt = np.linalg.svd(((seen - ms) * count[:, None]).T @ (head - mh))
    flip = np.array([1, 1, np.sign(np.linalg.det(u @ vt))])
    turn = u @ np.diag(flip) @ vt
    scale = (size * flip).sum() / (count @ ((head - mh) ** 2).sum(1))
    return scale, turn, ms - scale * turn @ mh


def shown(normals, sure, turn):
    """What each landmark counts, as its skin faces the camera (FaceFitNative.Visible)."""
    t = np.clip((normals @ turn[2] - 0.05) / 0.3, 0, 1)
    return sure * t * t * (3 - 2 * t)


def turned(v):
    angle = np.linalg.norm(v)
    x, y, z = v / max(angle, 1e-15)
    k = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return np.eye(3) + np.sin(angle) * k + (1 - np.cos(angle)) * k @ k


class Stance:
    """A head stood before a photo as near as it was taken (FaceFitNative.Settle), its landmarks on the photo's."""

    def __init__(self, head, normals, sure, points, near):
        """head: its landmarks (m), normals: theirs; points: the photo's (px, y down); near: 1 over the distance (1/m)."""
        self.near, seen = near, points * [1, -1, -1]
        scale, turn, at = similarity(head, seen, sure)
        scale, turn, at = similarity(head, seen, shown(normals, sure, turn))
        self.middle = sure @ head / sure.sum()
        self.scale, self.turn, self.at = scale, turn, turn @ self.middle * scale + at
        for step in range(12):
            count = shown(normals, sure, self.turn)
            x, y, z = self.turn @ (head - self.middle).T
            f = 1 / (1 - near * z)
            bend, one, none = f * f * near, np.ones(len(x)), np.zeros(len(x))
            off = np.stack([(seen[:, 0] - self.at[0]) / self.scale - x * f, (seen[:, 1] - self.at[1]) / self.scale - y * f])
            if step == 11:
                break
            rows = np.stack([[x * bend * y, z * f - x * bend * x, -y * f, one, none, x * f],
                             [-z * f + y * bend * y, -y * bend * x, x * f, none, one, y * f]])  # axis, unknown, landmark
            normal = np.einsum("aui,i,avi->uv", rows, count, rows)
            d = np.linalg.solve(normal, np.einsum("aui,i,ai->u", rows, count, off))
            self.turn = turned(d[:3]) @ self.turn
            self.at = self.at + np.array([d[3], d[4], 0]) * self.scale
            self.scale *= np.exp(d[5])
        self.apart, self.count = np.c_[off.T, none], count
        self.off = np.sqrt((off ** 2 @ count).sum() / count.sum())

    def before(self, v):
        """Points of the head (m) -> where they fall on the photo (px), how far behind one another, which way each has the camera."""
        q = (v - self.middle) @ self.turn.T
        f = 1 / (1 - self.near * q[:, 2])
        to = np.array([0, 0, 1 / self.near]) - q
        return (np.stack([self.at[0] + self.scale * q[:, 0] * f, -(self.at[1] + self.scale * q[:, 1] * f)], 1), -q[:, 2],
                to / np.linalg.norm(to, axis=1, keepdims=True) @ self.turn)


def errors(head, normals, sure, points, near):
    """How far each landmark of a photo is from its own on the head stood there, in the head's directions (m), and what it counts there."""
    stance = Stance(head, normals, sure, points, near)
    return stance.apart @ stance.turn, stance.count / sure


def true_errors(marks, photo, points, stature):
    """How far each landmark of a photo is from where the camera has its own (m, in the head's directions). photo: the head stood before the
    camera (edges.Photo.stand); marks: its landmarks (m, as tall as the game has the person: stature)."""
    px, mm = photo.seen(marks * 1000 / stature)
    turn = np.diag([1, -1, -1]) @ photo.facing()
    return np.c_[(points[:, :2] - px) * [1, -1] * mm[:, None] / 1000 * stature, np.zeros(len(px))] @ turn


def _smiling_errors(job):
    """errors() on a photo that smiles, the smile looked for with the stance; and how much of each of [moves] it has."""
    marks, normals, sure, points, near, moves = job
    moves = moves * np.hypot(*(marks[list(EYES[0])].mean(0) - marks[list(EYES[1])].mean(0))[:2])
    amounts = np.zeros(len(moves))
    for step in range(9):
        stance = Stance(marks + np.tensordot(amounts, moves, 1), normals, sure, points, near)
        if step == 8:
            break
        across = (moves @ stance.turn.T)[..., :2]
        normal = np.einsum("sia,i,tia->st", across, stance.count, across)
        amounts = np.maximum(amounts + np.linalg.solve(normal, np.einsum("sia,i,ia->s", across, stance.count, stance.apart[:, :2])), 0)
    return stance.apart @ stance.turn, stance.count / sure, amounts


def _errors(job):
    marks, normals, sure, points, near, stature, laid, caught, place = job
    photo = edges.Photo(*place).stand(laid, caught)
    return (*errors(marks, normals, sure, points, near), true_errors(marks, photo, points, stature))


def read(path):
    with open(path) as f:
        return [e for e in map(json.loads, f) if e["found"]]


def distance(folder, frame, camera):
    """From the camera to the head, m."""
    with open(os.path.join(folder, "meta.json")) as f:
        meta = json.load(f)
    pose, to = np.array(meta["head_pose"][frame]), np.array(meta["cameras"][camera]["T"])
    far = np.linalg.norm(to[:3, :3] @ pose[:, 3] + to[:3, 3])
    return far / 1000 if far > 20 else far


def learn(e, count, true, both_sides, middle=None):
    """usual, ways and unsure, of the photos' errors, their head laid on them (e: photos, landmarks, 3) and where it truly was (true).
    middle: what the first are told from, their own mean by default."""
    told = count.mean(0)
    told = (told + told[MIRROR] if both_sides else 2 * told) / 2 > TOLD  # (on both sides of a face, or on none)
    e, true = (np.where(told[None, :, None], x, 0.0) for x in (e, true))
    if both_sides:
        e, true = (np.concatenate([x, x[:, MIRROR] * [-1, 1, 1]]) for x in (e, true))
    usual = true.mean(0)
    own = (e - (e.mean(0) if middle is None else np.where(told[:, None], middle, 0.0))).reshape(len(e), -1)
    size, way = np.linalg.eigh(own.T @ own / len(own))
    ways = (np.sqrt(np.maximum(size[::-1][:WAYS], 0)) * way[:, ::-1][:, :WAYS]).T
    left = np.maximum((own ** 2).mean(0) - (ways ** 2).sum(0), 0).reshape(-1, 3).sum(1) / 2  # (across the photo: two directions)
    rms = 1000 * np.sqrt((own.reshape(len(e), -1, 3)[:, told] ** 2).sum(2).mean())
    print("  %d photos, %d landmarks: usual %.2f mm, a photo's own %.2f, once its ways are told %.2f" % (
        len(e), told.sum(), 1000 * np.sqrt((usual[told] ** 2).sum(1).mean()), rms, 1000 * np.sqrt(2 * left[told].mean())))
    return usual, ways.reshape(WAYS, MARKS, 3), np.where(told, np.sqrt(left + FLOOR ** 2), 0.0)


def at_turn(e, turn):
    """The errors [e] of photos turned by [turn], as if all were by TURNED: what of them goes with it taken off."""
    over = np.c_[np.ones(len(e)), turn - TURNED]
    return e - np.tensordot(over[:, 1], np.linalg.lstsq(over, e.reshape(len(e), -1), rcond=None)[0][1].reshape(e.shape[1:]), 0)


def main():
    global MIRROR
    MIRROR = np.r_[features.mark_mirror(), IRISES]
    people, photos = sys.argv[1], [e for path in sys.argv[2].split(",") for e in read(path)]
    corr = np.load(sys.argv[3])
    sure = np.where(corr["valid"], corr["sureness"], 0).astype(float)
    with open(people + "_looks.json") as f:
        names = list(json.load(f))
    marks = np.fromfile(people + "_marks.f32", np.float32).astype(float).reshape(len(names), 2, MARKS, 3)
    with open(people + "_shapes.json") as f:
        shapes = json.load(f)["people"]
    with np.load(sys.argv[5]) as smile:
        moves = np.stack([smile[name].astype(float) for name in ("shut", "teeth")])
    known, caught = People(head.Face()), np.load(head.work("heads.npz"))["heads"].astype(float)
    k, stood = known.seen, {}
    for who, captured, own in zip(known.who, known.captured, caught):
        stood[who] = shapes[who]["stature"], head.similarity(known.head.stack(shapes[who]["weights"])[k], captured[k], True), own
    jobs, of, nears = [], [], {}
    for e in photos:
        folder, name = os.path.split(e["path"])
        frame, camera = os.path.splitext(name)[0].split("_")
        who = os.path.basename(folder)
        if camera.rstrip("0123456789") in ("front", "left", "right"):
            near = 1 / distance(folder, frame, camera)
            nears.setdefault((who, camera), []).append(near)
            jobs.append((*marks[names.index(who)], sure, np.array(e["points"]).reshape(-1, 3), near, *stood[who], (who, frame, camera)))
            of.append((camera, e["turn"]))
    smiling = []
    for e in read(sys.argv[4]):  # (all from the front, from where they were at rest)
        who = os.path.basename(os.path.dirname(e["path"]))
        smiling.append((*marks[names.index(who)], sure, np.array(e["points"]).reshape(-1, 3), np.mean(nears[who, "front"]), moves))
    with Pool(12) as pool:
        off, count, true = (np.array(x) for x in zip(*pool.map(_errors, jobs, chunksize=16)))
        worn, seen, amounts = (np.array(x) for x in zip(*pool.map(_smiling_errors, smiling, chunksize=16)))
    kind, turn = (np.array(x) for x in zip(*of))
    print("photos of a face:")
    front = kind == "front"
    readings = [learn(off[front], count[front], true[front], True)]
    side = (kind == "left") | (kind == "right")
    turned_so = []
    for name, own in (("turned aside", side), ("turned a little", ~side & ~front)):
        print(name + " (the nose to the picture's right; the others in a mirror):")
        mirrored = (turn[own] < 0)[:, None, None]
        e, right = (np.where(mirrored, x[own][:, MIRROR] * [-1, 1, 1], x[own]) for x in (off, true))
        if own is not side:
            e, right = (at_turn(x, np.abs(turn[own])) for x in (e, right))
        turned_so.append(learn(e, np.where(mirrored[..., 0], count[own][:, MIRROR], count[own]), right, False))
    readings.append(turned_so[0])
    smiles = amounts.sum(1) > SMILES
    print("%d of the %d asked for a smile do smile (%.2f of an ordinary one):" % (
        smiles.sum(), len(smiles), np.median(amounts[smiles].sum(1))))
    rest = off[front].mean(0)
    seen = np.where(readings[0][2] > 0, seen, 0.0)  # (the same landmarks are told of a face, smiling or not)
    _, ways, unsure = learn(worn[smiles], seen[smiles], worn[smiles], True, (rest + rest[MIRROR] * [-1, 1, 1]) / 2)
    readings.append((readings[0][0], np.sqrt(OWN_SMILE) * ways, np.sqrt(OWN_SMILE) * unsure))
    readings.append(turned_so[1])  # (in FaceFitData.Reading's order)
    usual, ways, unsure = (np.array(x).astype(np.float32) for x in zip(*readings))
    np.savez_compressed(sys.argv[6], usual=usual, ways=ways, unsure=unsure, mirror=MIRROR.astype(np.int32))


if __name__ == "__main__":
    main()
