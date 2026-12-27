#!/usr/bin/env python3
"""The network that reads a face's shape off a photo itself (face_shape.onnx: PhotoShape), and not off its landmarks alone.

    python shape_train.py <faces dir> <shape_crops.py's dir> <metric.npz> <weights to begin with> <out.pt> [--people=32 --marks=<dir> ...]

(~/datasets/ffhq/.torch/bin/python; the whole recipe is in README.md, "The shape a photo shows".)

478 landmarks of a photo from the front tell an eighth of what sets a face apart from the mean one of its sex, age and origin
(Ava-256's people, whose heads are known). The rest came out as the mean face's, and a mean face is smooth: the cheeks had a quarter of
the relief of anybody's. A photo shows more: how light falls on a cheekbone, a nose's edges, a fold.

First, pictures of our own characters (look_views.tscn --face), whose shape is known: MobileNetV3 (large), from look_train.py's weights,
which know faces drawn and photographed; then the face's place along each of the law of faces' own directions (FacePopulation: one
deviation of people each), from the middle of all people and not of those like it: whoever the player says they are, their face is the
photo's. With them, FFHQ's photos: for who they show, and for a judge that tells drawn from photographed to be fooled (look_train.py).

What it learnt there it told of drawings (r 0.75 over their relief) and hardly of photos (0.24). So then, from there, real people too
(--people): Ava-256's, whose heads were captured, but one in [folds] of them, the [fold]th, who tell what it is worth; none left out
(--fold=-1) for the game's own. Two passes: at the third it knew those people by heart. And FFHQ's photos, of every kind where Ava's are
all lit alike, by what their landmarks say of the shape (--marks: shape_marks.tscn's).
"""
import argparse
import glob
import json
import os
import time

import numpy as np
import torch
import torch.nn.functional as F
import torchvision
from torch import nn

import look_train
from look_train import DEVICE, Reversed

SIZE = 192
VIEW = 256                       # look_views.tscn's
WIDE, TALL, DOWN = 1.5, 1.35, 0.35  # shape_crops.py's frame
UNEVEN = 8                       # the last directions are of a lopsided face: a mirrored one has them the other way
SMILES = 2                       # shape_marks.tscn's last numbers of a photo
KINDS = ("neutral", "smile", "laugh", "surprise", "sad", "angry")
AGE_UNIT = 50.0
look_train.SIZE = SIZE


class Net(nn.Module):
    """MobileNetV3's layers; what they see and where; then the shape, and, for the training alone, how the head is turned, its expression,
    who it is, and the judge."""

    WIDTH, PLACES = 960, 48

    def __init__(self, ways):
        super().__init__()
        self.features = torchvision.models.mobilenet_v3_large().features
        side = SIZE // 32
        self.where = nn.Sequential(nn.Conv2d(self.WIDTH, self.PLACES, 1), nn.Hardswish(), nn.Flatten())
        self.shape = nn.Sequential(nn.Dropout(0.1), nn.Linear(self.WIDTH + self.PLACES * side * side, 512), nn.Hardswish(), nn.Dropout(0.2),
                                   nn.Linear(512, ways))
        self.stance = nn.Sequential(nn.Linear(self.WIDTH, 256), nn.Hardswish(), nn.Linear(256, 2 + len(KINDS) + 2))
        self.judge = nn.Sequential(nn.Linear(self.WIDTH, 256), nn.ReLU(), nn.Linear(256, 1))
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))

    def begin(self, path):
        """Takes up what a file knows: one of this script's; or look_train.py's layers, which know faces; or torchvision's, pictures."""
        kept = torch.load(path, map_location="cpu", weights_only=False)
        if "ways" in kept:
            self.load_state_dict(kept["net"])
            return
        kept = kept.get("net", kept)
        self.features.load_state_dict({name[9:]: value for name, value in kept.items() if name.startswith("features.")})

    def seen(self, x):
        """x: n x 3 x SIZE x SIZE, 0..1. The shape, and what is seen of the whole picture (n x WIDTH)."""
        seen = self.features((x - self.mean) / self.std)
        whole = seen.mean((2, 3))
        return self.shape(torch.cat([whole, self.where(seen)], 1)), whole

    def forward(self, x, fool=0.0):
        """The shape; how it stands, wears and is; what the judge says (None where nobody is fooled)."""
        shape, whole = self.seen(x)
        return shape, self.stance(whole), self.judge(Reversed.apply(whole, fool)) if fool > 0 else None


def frames(p):
    """shape_crops.axes of each picture of look_views.tscn, in its -1..1."""
    eyes, across = (p[:, 0] + p[:, 1]) / 2, p[:, 1] - p[:, 0]
    down = (p[:, 2] + p[:, 3]) / 2 - eyes
    x = across - np.stack([-down[:, 1], down[:, 0]], 1)
    x /= np.linalg.norm(x, axis=1, keepdims=True)
    x *= np.maximum(np.linalg.norm(across, axis=1) * WIDE, np.linalg.norm(down, axis=1) * TALL)[:, None]
    centre = eyes + down * DOWN - VIEW / 2
    rows = np.stack([np.stack([x[:, 0], -x[:, 1], centre[:, 0]], 1), np.stack([x[:, 1], x[:, 0], centre[:, 1]], 1)], 1)
    return rows.astype(np.float32) * (2.0 / VIEW)


class Law:
    """The ways of the law of faces, from the middle of all people (face_population.json's means, an origin and a sex alike)."""

    def __init__(self, metric):
        self.root, self.middle = metric["root"].astype(float), metric["middle"].astype(float)

    def ways(self, faces):
        """Of keys' weights (n x 61, the first one everybody's)."""
        return np.linalg.solve(self.root, (np.asarray(faces, float)[:, 1:] - self.middle[1:]).T).T.astype(np.float32)


class Drawn:
    """look_views.tscn --face's pictures: "frames", "shape" and "usual" (n x ways: theirs, and the mean's of people like them), "stance"
    (yaw, pitch, the expression's kind, male, years)."""

    def __init__(self, folder, law):
        rows, self.files, self.at = [], [], []
        for path in sorted(glob.glob(os.path.join(folder, "views_*.jsonl"))):
            lines = [line for line in open(path)]
            count = min(len(lines), os.path.getsize(path[:-6] + ".bin") // (VIEW * VIEW * 3))
            rows += [json.loads(line) for line in lines[:count]]
            self.at += [(len(self.files), k) for k in range(count)]
            self.files.append(np.memmap(path[:-6] + ".bin", np.uint8, "r", shape=(count, VIEW, VIEW, 3)))
        self.at = np.array(self.at)
        seeds = np.array([row["seed"] for row in rows])
        self.people = len(set(seeds))
        self.learn, self.held = np.flatnonzero(seeds % 25 != 3), np.flatnonzero(seeds % 25 == 3)
        self.frames = frames(np.array([row["points"] for row in rows], np.float32).reshape(-1, 4, 2))
        self.shape, self.usual = (law.ways([row["set"][name] for row in rows]) for name in ("face", "usual"))
        self.stance = np.array([[row["yaw"] / 20, row["pitch"] / 10, KINDS.index(row["expression"]), not row["set"]["female"],
                                 row["set"]["years"] / AGE_UNIT] for row in rows], np.float32)

    def pictures(self, which):
        return np.stack([self.files[f][k] for f, k in self.at[which]])


def photographed(pictures, cut=None):
    """look_train's, and now and then under a lamp of some colour, or in black and white: a shape is told by light, not by colours."""
    x, flip = look_train.photographed(pictures, cut)
    n = len(x)
    cast = torch.exp(torch.randn(n, 3, 1, 1, device=DEVICE) * 0.12) * (torch.rand(n, 1, 1, 1, device=DEVICE) < 0.3)
    x = torch.where(cast > 0, x * cast, x).clamp(0, 1)
    grey = (x * torch.tensor([0.299, 0.587, 0.114], device=DEVICE).view(1, 3, 1, 1)).sum(1, keepdim=True)
    return torch.where(torch.rand(n, 1, 1, 1, device=DEVICE) < 0.15, grey, x), flip


def turned(shape, flip):
    way = torch.ones_like(shape)
    way[:, -UNEVEN:] = torch.where(flip, -1.0, 1.0)[:, None]
    return shape * way


def shape_loss(told, true, flip, metric):
    e = told - turned(true, flip)
    return ((e @ metric) * e).sum(1).mean() / len(metric)


def stance_loss(told, true, flip):
    yaw = torch.where(flip, -true[:, 0], true[:, 0])
    out = F.smooth_l1_loss(told[:, 0], yaw, beta=0.1) + F.smooth_l1_loss(told[:, 1], true[:, 1], beta=0.1)
    out = out + 0.3 * F.cross_entropy(told[:, 2:2 + len(KINDS)], true[:, 2].long(), label_smoothing=0.05)
    return out + who_loss(told, true[:, 3], true[:, 4])


def who_loss(told, male, years):
    return F.binary_cross_entropy_with_logits(told[:, -2], male * 0.96 + 0.02) + 1.5 * F.smooth_l1_loss(told[:, -1], years, beta=0.1)


def read(net, x, both=True):
    """The shape [net] reads on pictures (0..1, on the device), and on their mirror's, brought back."""
    with torch.no_grad(), torch.autocast("cuda", torch.float16):
        out = net(x)[0].float()
        if both:
            out = (out + turned(net(x.flip(3))[0].float(), torch.ones(len(x), dtype=torch.bool, device=DEVICE))) / 2
    return out.cpu().numpy()


class Landmarks:
    """What the landmarks of FFHQ's photos say of the shape (shape_marks.tscn): little, but of photos of every kind. Of each photo, how
    surely they tell its ways and what they are over the usual face, so weighed that no way counts as if this network could tell it
    better than ALIKE (the variance of what it gets wrong of the ones it tells best)."""

    ALIKE = 0.3

    def __init__(self, folder, law, count):
        ways = len(law.root)
        rows = np.concatenate([np.fromfile(path, np.float32).reshape(-1, 1 + ways * (ways + 2) + SMILES)[:, :-SMILES]
                               for path in sorted(glob.glob(os.path.join(folder, "fit_*.f32")))])
        self.known = np.zeros(count, bool)
        self.usual, self.word = np.zeros((2, count, ways), np.float32)
        self.sure = np.zeros((count, ways, ways), np.float32)
        for part in np.array_split(rows, max(1, len(rows) // 500)):
            k = part[:, 0].astype(int)
            all_sure = part[:, 1 + 2 * ways:].reshape(-1, ways, ways).astype(float)
            seen = all_sure - np.eye(ways)  # (less what is likely before any photo)
            less = np.linalg.inv(np.eye(ways) + self.ALIKE * seen)
            self.sure[k] = less @ seen
            self.word[k] = np.einsum("nij,njk,nk->ni", less, all_sure, part[:, 1 + ways:1 + 2 * ways].astype(float))
            self.usual[k] = law.ways(np.c_[np.zeros(len(part)), part[:, 1:1 + ways]])
            self.known[k] = True
        # (what the landmarks' own answer costs, for the loss to be 0 there)
        self.rest = np.array([w @ np.linalg.lstsq(a.astype(float), w, rcond=1e-3)[0] for a, w in zip(self.sure, self.word)], np.float32)

    def loss(self, told, which, flip):
        """How far what is [told] of the photos [which] is from what their landmarks say."""
        usual, word, sure, rest = (torch.from_numpy(of[which]).to(DEVICE) for of in (self.usual, self.word, self.sure, self.rest))
        e = turned(told, flip) - usual
        return (((e[:, None] @ sure)[:, 0] * e).sum(1) - 2 * (e * word).sum(1) + rest).mean() / told.shape[1]


def worth(name, told, true, metric):
    """Prints how much of what sets faces apart is told: whole, over the face (mm) and of its relief."""
    share = []
    for q in (np.eye(len(metric["whole"])), metric["whole"], metric["relief"]):
        size = lambda e: np.einsum("ni,ij,nj->", e, q, e)  # noqa: E731
        slope = np.einsum("ni,ij,nj->", told, q, true) / max(size(told), 1e-9)
        share.append("%.3f (r %.2f, slope %.2f)" % (1 - size(true - told) / size(true), slope * np.sqrt(size(told) / size(true)), slope))
    print("    %-22s told of the ways %s; of the face %s; of its relief %s" % (name, *share), flush=True)


def parts_of(which):
    return np.array_split(which, max(1, len(which) // 64))


def over_their_sex(shape, male):
    """[shape] less what those of a sex have in common."""
    return shape - np.where(male[:, None], shape[male].mean(0), shape[~male].mean(0))


def judged(net, drawn, people, metric, among=None):
    net.eval()
    told = [read(net, look_train.framed(drawn.pictures(i), drawn.frames[i]), False) for i in parts_of(drawn.held)]
    usual = drawn.usual[drawn.held]
    worth("drawn, held out", np.concatenate(told) - usual, drawn.shape[drawn.held] - usual, metric)
    out = {}
    if people is not None:
        who = np.arange(len(people["who"])) if among is None else among
        some = {name: people[name][who] for name in ("who", "camera", "shape", "usual", "male")}
        told = [read(net, torch.from_numpy(people["pictures"][i]).to(DEVICE).float().permute(0, 3, 1, 2) / 255) for i in parts_of(who)]
        told = np.concatenate(told)
        for camera in ("front", "aside"):
            k = (some["camera"] == "front") == (camera == "front")
            t, r = (over_their_sex(whose[k] - some["usual"][k], some["male"][k]) for whose in (told, some["shape"]))
            worth("Ava's people, %s" % camera, t, r, metric)
        out = {"who": some["who"], "camera": some["camera"], "told": told, "true": some["shape"], "usual": some["usual"]}
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("faces", "crops", "metric", "weights", "out"):
        parser.add_argument(name)
    parser.add_argument("--epochs", type=int, default=6)
    parser.add_argument("--rate", type=float, default=5e-4)
    parser.add_argument("--batch", type=int, default=64)
    parser.add_argument("--photos", type=int, default=32, help="FFHQ's photos in each step")
    parser.add_argument("--people", type=int, default=0, help="Ava's pictures in each step")
    parser.add_argument("--fold", type=int, default=0)
    parser.add_argument("--folds", type=int, default=4)
    parser.add_argument("--fool", type=float, default=0.3)
    parser.add_argument("--people-count", type=float, default=0.5, help="how much what is wrong of Ava's people counts, over ours")
    parser.add_argument("--marks", help="shape_marks.tscn's folder")
    parser.add_argument("--marks-count", type=float, default=0.5)
    parser.add_argument("--steps", type=int, default=0)
    args = parser.parse_args()
    torch.manual_seed(1)
    np.random.seed(1)
    metric = {k: v.astype(np.float64) for k, v in np.load(args.metric).items()}
    law = Law(metric)
    drawn = Drawn(args.faces, law)
    photos, who = np.load(os.path.join(args.crops, "photos.npy"), mmap_mode="r"), np.load(os.path.join(args.crops, "photos.npz"))
    who = torch.from_numpy(np.stack([who["male"], who["years"] / AGE_UNIT], 1).astype(np.float32))
    people = dict(np.load(os.path.join(args.crops, "people.npz")))
    people["pictures"] = np.load(os.path.join(args.crops, "people.npy"))
    people["shape"], people["usual"] = law.ways(people["face"]), law.ways(people["usual"])
    names = np.unique(people["who"])
    kept = set(np.random.default_rng(7).permutation(names)[args.fold::args.folds]) if args.fold >= 0 else set()  # (never learnt from)
    out_of = np.array([w in kept for w in people["who"]])
    ours_too, among = np.flatnonzero(~out_of), np.flatnonzero(out_of) if args.people and kept else None
    print("%d pictures of %d characters, %d photos, %d pictures of Ava's people" % (
        len(drawn.at), drawn.people, len(photos), len(people["who"])), flush=True)
    ways = len(metric["root"])
    marks = Landmarks(args.marks, law, len(photos)) if args.marks else None
    from_photos = np.flatnonzero(marks.known) if marks else np.arange(len(photos))
    q = 0.3 * np.eye(ways) + sum(share * ways * metric[k] / np.trace(metric[k]) for k, share in (("whole", 0.5), ("relief", 0.5)))
    q = torch.from_numpy(q.astype(np.float32)).to(DEVICE)
    net = Net(ways)
    net.begin(args.weights)
    net.to(DEVICE)
    mean = Net(ways).to(DEVICE).eval()
    mean.load_state_dict(net.state_dict())
    batch, steps = args.batch, args.steps or len(drawn.learn) // args.batch
    fresh = [p for name, p in net.named_parameters() if not name.startswith("features")]
    groups = [{"params": net.features.parameters(), "lr": 1.0}, {"params": fresh, "lr": 3.0}]
    optimiser = torch.optim.AdamW(groups, lr=1.0, weight_decay=0.03)
    rate = torch.optim.lr_scheduler.LambdaLR(
        optimiser, lambda k: 1e-6 + args.rate * min(1, k / 400) * 0.5 * (1 + np.cos(np.pi * min(1, k / (steps * args.epochs)))))
    scaler = torch.amp.GradScaler("cuda")
    done, started = 0, time.time()
    for epoch in range(args.epochs):
        net.train()
        order, total = np.random.permutation(drawn.learn), np.zeros(5)
        for i in range(steps):
            j = np.sort(order[i * batch:(i + 1) * batch])
            m = np.sort(np.random.choice(from_photos, args.photos, replace=False))
            a, flip = photographed(drawn.pictures(j), drawn.frames[j])
            b, turns = photographed(np.asarray(photos[m]))
            parts, kinds = [a, b], [torch.ones(len(a)), torch.zeros(len(b))]
            if args.people:
                k = np.random.choice(ours_too, args.people, replace=False)
                c, flipped = photographed(people["pictures"][k])
                parts.append(c)
                kinds.append(torch.zeros(len(c)))
            with torch.autocast("cuda", torch.float16):
                shape, stance, kind = net(torch.cat(parts), max(args.fool * min(1.0, done / (steps * 3)), 1e-6))
            shape, stance, kind = shape.float(), stance.float(), kind[:, 0].float()
            of_shape = shape_loss(shape[:len(a)], torch.from_numpy(drawn.shape[j]).to(DEVICE), flip, q)
            of_stance = 0.15 * stance_loss(stance[:len(a)], torch.from_numpy(drawn.stance[j]).to(DEVICE), flip)
            of_stance = of_stance + 0.1 * who_loss(stance[len(a):len(a) + len(b)], *who[m].to(DEVICE).T)
            of_people = torch.zeros((), device=DEVICE)
            if args.people:
                of_people = shape_loss(shape[len(a) + len(b):], torch.from_numpy(people["shape"][k]).to(DEVICE), flipped, q)
            of_marks = marks.loss(shape[len(a):len(a) + len(b)], m, turns) if marks else torch.zeros((), device=DEVICE)
            of_judge = 0.3 * F.binary_cross_entropy_with_logits(kind, torch.cat(kinds).to(DEVICE))
            optimiser.zero_grad(set_to_none=True)
            scaler.scale(of_shape + of_stance + args.people_count * of_people + args.marks_count * of_marks + of_judge).backward()
            scaler.unscale_(optimiser)
            nn.utils.clip_grad_norm_(net.parameters(), 5.0)
            scaler.step(optimiser)
            scaler.update()
            rate.step()
            done += 1
            total += [of_shape.item(), of_stance.item(), of_people.item(), of_marks.item(), of_judge.item() / 0.3]
            with torch.no_grad():
                for held, now in zip(mean.state_dict().values(), net.state_dict().values()):
                    if held.is_floating_point():
                        held.lerp_(now, 1 - min(0.998, (1 + done) / (10 + done)))
                    else:
                        held.copy_(now)
        print("pass %d: shape %.3f, stance %.3f, people %.3f, landmarks %.3f, judge %.3f; %.0f s" % (
            epoch + 1, *(total / steps), time.time() - started), flush=True)
        if epoch % 2 == 1 or epoch == args.epochs - 1:
            told = judged(mean, drawn, people, metric, among)
            np.savez(args.out + ".people.npz", **told)
        torch.save({"net": mean.state_dict(), "ways": ways}, args.out)


if __name__ == "__main__":
    main()
