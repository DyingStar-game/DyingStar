#!/usr/bin/env python3
"""The network that reads a face's shape off a photo itself (face_shape.onnx: PhotoShape), and not off its landmarks alone.

    python shape_train.py <faces dir> <shape_crops.py's dir> <metric.npz> <weights to begin with> <out.pt> [--people=32 --marks=<dir> ...]

(~/datasets/ffhq/.torch/bin/python; the whole recipe is in README.md, "The shape a photo shows".)

478 landmarks of a photo from the front tell an eighth of what sets a face apart from the mean one of its sex, age and origin
(Ava-256's people, whose heads are known). The rest came out as the mean face's, and a mean face is smooth: the cheeks had a quarter of
the relief of anybody's. A photo shows more: how light falls on a cheekbone, a nose's edges, a fold.

ConvNeXt-T (torchvision's, which knows the pictures of ImageNet). It draws which way the skin faces at each place, as DAViD reads it
(--relief: shape_relief.py maps), and tells the face's place along each of the law of faces' own directions (FacePopulation: one deviation
of people each), from the middle of all people and not of those like it: whoever the player says they are, their face is the photo's.

It learns from two kinds of pictures at once. FFHQ's photos, by what their landmarks and DAViD say of the shape (--marks: shape_relief.py
tell); and our own characters' (look_views.tscn --face), whose shape is known. Of these alone it told drawings (r 0.75 over their relief)
and hardly photos (0.31). Then, from there, real people too (--people): Ava-256's, whose heads were captured, but one in [folds] of them,
the [fold]th, who tell what it is worth; none left out (--fold=-1) for the game's own. Two passes: at the third it knew those people by
heart.

MobileNetV3 (large), the other networks' kind, drew that relief 7.6 degrees from DAViD's: a face of ours laid on what it drew kept 0.36 of
what sets a relief apart, laid on DAViD's own at the same 64 px, 0.44 (2026-12-28; at 128 px, no more).
"""
import argparse
import glob
import json
import os
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np
import torch
import torch.nn.functional as F
import torchvision
from torch import nn
from torch.utils.checkpoint import checkpoint
from torchvision.models.convnext import CNBlock

import look_train
import smile_learn
from look_train import DEVICE, Reversed

SIZE = 256
VIEW = 340                       # look_views.tscn's --size: as fine as SIZE once the face is cut out of it
WIDE, TALL, DOWN = 1.5, 1.35, 0.35  # shape_crops.py's frame
UNEVEN = 8                       # the last directions are of a lopsided face: a mirrored one has them the other way
SMILES = 2                       # shape_marks.tscn's last numbers of a photo
LOOSE = 0.5                      # how far a picture is moved, over what look_train.py moves its own
KINDS = ("neutral", "smile", "laugh", "surprise", "sad", "angry")
AGE_UNIT = 50.0
look_train.SIZE = SIZE


class Relief(nn.Module):
    """Which way the skin faces at each place of the picture (4 px a side), and MORE of what is there, from what the layers see, the coarse
    ones first. A drawing and a photo are lit and coloured each their own way, but a nose that stands out turns the skin alike on both: what
    our pictures teach of a shape by its relief holds for people."""

    SEEN = {1: 96, 3: 192, 5: 384, 7: 768}  # ConvNeXt's layers that see 4, 8, 16 and 32 px at a time, and how much each says
    MORE = 8

    def __init__(self, wide=96):
        super().__init__()
        self.sides = nn.ModuleList(nn.Conv2d(count, wide, 1) for count in self.SEEN.values())
        self.mixed = nn.ModuleList(CNBlock(wide, 0.1, 0.0) for _ in self.SEEN)
        self.norm, self.told = nn.GroupNorm(1, wide), nn.Conv2d(wide, 3 + self.MORE, 1)

    def forward(self, seen):
        x = None
        for side, mixed, layer in reversed(list(zip(self.sides, self.mixed, seen))):
            x = mixed(side(layer) if x is None else side(layer) + F.interpolate(x, scale_factor=2.0, mode="bilinear", align_corners=False))
        out = self.told(self.norm(x))
        facing = out[:, :3]
        return facing, torch.cat([facing / (facing.square().sum(1, keepdim=True) + 1e-4).sqrt(), torch.tanh(out[:, 3:])], 1)


class Net(nn.Module):
    """ConvNeXt's layers, and the relief they tell; the shape, from the relief where the face's landmarks lie and from the whole picture;
    and, for the training alone, how the head is turned, its expression, who it is, and the judge.

    The relief is read at the landmarks' places for a nose's wing to be the same one on every photo. Where they lie is not told: what they
    say of the shape FaceFit has from them already, and counts this network's word as another."""

    WIDTH, POINTS = 768, 478

    def __init__(self, ways):
        super().__init__()
        self.features = torchvision.models.convnext_tiny().features
        self.norm = nn.LayerNorm(self.WIDTH)
        self.relief = Relief()
        seen = self.WIDTH + self.POINTS * (3 + Relief.MORE)
        self.shape = nn.Sequential(nn.Dropout(0.1), nn.Linear(seen, 768), nn.GELU(), nn.Dropout(0.2), nn.Linear(768, ways))
        self.stance = nn.Sequential(nn.Linear(self.WIDTH, 256), nn.GELU(), nn.Linear(256, 2 + len(KINDS) + 2))
        self.judge = nn.Sequential(nn.Linear(self.WIDTH, 256), nn.ReLU(), nn.Linear(256, 1))
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))
        self.register_buffer("mirror", torch.arange(self.POINTS))  # each landmark's on the other side of the face

    def begin(self, path):
        """Takes up what a file knows: one of this script's; or torchvision's layers, which know pictures."""
        kept = torch.load(path, map_location="cpu", weights_only=False)
        if "ways" in kept:
            self.load_state_dict(kept["net"])
        else:
            self.features.load_state_dict({name[9:]: value for name, value in kept.items() if name.startswith("features.")})

    def seen(self, x, points, relief=False):
        """x: n x 3 x SIZE x SIZE, 0..1; points: n x 478 x 2, the landmarks on it, -1 to 1 from side to side. The shape, and what is seen of
        the whole picture (n x WIDTH); with [relief], the ways the skin faces too (n x 3 x SIZE / 4 x SIZE / 4: to the picture's right, up,
        towards us)."""
        x, layers = (x - self.mean) / self.std, []
        for i, layer in enumerate(self.features):
            # (what the finest layers saw is worked out again on the way back: a graphics card of 6 GB does not hold it)
            x = checkpoint(layer, x, use_reentrant=False) if self.training and i in (1, 3) else layer(x)
            if i in Relief.SEEN:
                layers.append(x)
        whole, (facing, there) = self.norm(x.mean((2, 3))), self.relief(layers)
        there = F.grid_sample(there.float(), points[:, None].float(), padding_mode="border", align_corners=False)
        shape = self.shape(torch.cat([whole, there.flatten(1)], 1))
        return (shape, whole, facing) if relief else (shape, whole)

    def forward(self, x, points, fool=0.0):
        """The shape; how it stands, wears and is; what the judge says (None where nobody is fooled); which way the skin faces."""
        shape, whole, facing = self.seen(x, points, True)
        return shape, self.stance(whole), self.judge(Reversed.apply(whole, fool)) if fool > 0 else None, facing


def loaded(path):
    """The network of a file this script wrote."""
    kept = torch.load(path, map_location="cpu", weights_only=False)
    net = Net(kept["ways"])
    net.load_state_dict(kept["net"])
    return net.eval()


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
    """look_views.tscn --face's pictures: "frames", "points" (their landmarks, -1 to 1: shape_crops.py --drawn), "shape" and "usual" (n x
    ways: theirs, and the mean's of people like them), "stance" (yaw, pitch, the expression's kind, male, years); and which way DAViD has
    their skin face, where it read them (david.py --drawn)."""

    def __init__(self, folder, law):
        rows, points, self.files, self.at, self.reliefs = [], [], [], [], []
        for path in sorted(glob.glob(os.path.join(folder, "views_*.jsonl"))):
            lines = [line for line in open(path)]
            count = min(len(lines), os.path.getsize(path[:-6] + ".bin") // (VIEW * VIEW * 3))
            rows += [json.loads(line) for line in lines[:count]]
            self.at += [(len(self.files), k) for k in range(count)]
            self.files.append(np.memmap(path[:-6] + ".bin", np.uint8, "r", shape=(count, VIEW, VIEW, 3)))
            points.append(np.load(path[:-6] + ".points.npy")[:count])
            relief = path[:-6] + ".relief.npy"
            self.reliefs.append(np.load(relief, mmap_mode="r") if os.path.exists(relief) else None)
        self.at, self.points = np.array(self.at), np.concatenate(points)
        seeds, found = np.array([row["seed"] for row in rows]), np.isfinite(self.points[:, 0, 0])
        self.people = len(set(seeds))
        self.learn, self.held = np.flatnonzero(found & (seeds % 25 != 3)), np.flatnonzero(found & (seeds % 25 == 3))
        self.frames = frames(np.array([row["points"] for row in rows], np.float32).reshape(-1, 4, 2))
        self.shape, self.usual = (law.ways([row["set"][name] for row in rows]) for name in ("face", "usual"))
        self.stance = np.array([[row["yaw"] / 20, row["pitch"] / 10, KINDS.index(row["expression"]), not row["set"]["female"],
                                 row["set"]["years"] / AGE_UNIT] for row in rows], np.float32)

    def pictures(self, which):
        return np.stack([self.files[f][k] for f, k in self.at[which]])

    def facing(self, which):
        """relief_loss's, of these pictures; None if DAViD read none of ours."""
        side = next((relief.shape[1] for relief in self.reliefs if relief is not None), 0)
        nobody = np.zeros((side, side, 3), np.int8)
        return np.stack([nobody if self.reliefs[f] is None else self.reliefs[f][k] for f, k in self.at[which]]) if side else None


def photographed(pictures, cut=None):
    """look_train's, hardly moved (the game cuts a face by its eyes and its mouth, level), and now and then under a lamp of some colour, or
    in black and white: a shape is told by light, not by colours. With them, which are mirrored and how each was moved."""
    x, flip, held = look_train.photographed(pictures, cut, True, LOOSE)
    n = len(x)
    cast = torch.exp(torch.randn(n, 3, 1, 1, device=DEVICE) * 0.12) * (torch.rand(n, 1, 1, 1, device=DEVICE) < 0.3)
    x = torch.where(cast > 0, x * cast, x).clamp(0, 1)
    grey = (x * torch.tensor([0.299, 0.587, 0.114], device=DEVICE).view(1, 3, 1, 1)).sum(1, keepdim=True)
    return torch.where(torch.rand(n, 1, 1, 1, device=DEVICE) < 0.15, grey, x), flip, held


def placed(points, held, flip, mirror, steady=False):
    """Landmarks ([points], n x 478 x 2, on the pictures given) where they lie on what photographed made of them ([held], [flip]), as the
    detector has them: a mirrored face's left is its right; and, but for [steady], each a little off, for no photo is read twice alike."""
    p = torch.from_numpy(points).to(DEVICE) - held[:, :, 2][:, None]
    p = torch.linalg.solve(held[:, :, :2], p.transpose(1, 2)).transpose(1, 2)
    p = torch.where(flip[:, None, None], p[:, mirror], p)
    if steady:
        return p
    n = len(p)
    p = p * (1 + 0.008 * torch.randn(n, 1, 1, device=DEVICE)) + 0.006 * torch.randn(n, 1, 2, device=DEVICE)
    return p + 0.004 * torch.randn_like(p)


def turned(shape, flip):
    way = torch.ones_like(shape)
    way[:, -UNEVEN:] = torch.where(flip, -1.0, 1.0)[:, None]
    return shape * way


def shape_loss(told, true, flip, metric):
    e = told - turned(true, flip)
    return ((e @ metric) * e).sum(1).mean() / len(metric)


def moved_relief(true, held, flip):
    """[true] (n x 3 x S x S: which way the skin faces, 0 where nobody knows) moved as the pictures were ([held]: photographed's), SIZE / 4
    a side, and turned with them; and how much of it is known at each place."""
    grid = F.affine_grid(held, (len(true), 3, SIZE // 4, SIZE // 4), align_corners=False)
    true = F.grid_sample(true, grid, align_corners=False)
    size = true.square().sum(1, keepdim=True).sqrt()
    down = held[:, :, 1] / held[:, :, 1].norm(dim=1, keepdim=True)  # (where the picture's own down went: its lean)
    (a, b), way = down[:, :, None, None].unbind(1), torch.where(flip, -1.0, 1.0)[:, None, None]
    x, y = true[:, 0], -true[:, 1]
    return torch.stack([way * (b * x - a * y), -(a * x + b * y), true[:, 2]], 1) / size.clamp(min=1e-3), size[:, 0]


def relief_loss(told, true, held, flip):
    """How far the ways the skin faces are from DAViD's ([true]: n x S x S x 3 bytes, shape_relief.py's maps), and how far from place to
    place they turn otherwise: a wing of the nose, a fold are small, and count for more than a cheek there."""
    true, known = moved_relief(torch.from_numpy(true).to(DEVICE).float().permute(0, 3, 1, 2) / 127, held, flip)
    told = told / (told.square().sum(1, keepdim=True) + 1e-4).sqrt()
    count = (known > 0.6).float() * FACE.to(DEVICE)
    out = ((told - true).square().sum(1) * count).sum() / count.sum().clamp(min=1)
    for axis in (1, 2):
        beside = torch.minimum(*(count.narrow(axis, at, count.shape[axis] - 1) for at in (0, 1)))
        out = out + 2 * ((told - true).diff(dim=axis + 1).square().sum(1) * beside).sum() / beside.sum().clamp(min=1)
    return out


def _of_the_face():
    """How much each place of a picture counts for its relief: the face most, about its middle (shape_crops.py's frame)."""
    y, x = torch.meshgrid(*(2 * [(torch.arange(SIZE // 4) + 0.5) / (SIZE // 8) - 1]), indexing="ij")
    return (0.1 + torch.exp(-((x / 0.6) ** 2 + ((y - 0.02) / 0.8) ** 2) ** 2))[None]


FACE = _of_the_face()


def stance_loss(told, true, flip):
    yaw = torch.where(flip, -true[:, 0], true[:, 0])
    out = F.smooth_l1_loss(told[:, 0], yaw, beta=0.1) + F.smooth_l1_loss(told[:, 1], true[:, 1], beta=0.1)
    out = out + 0.3 * F.cross_entropy(told[:, 2:2 + len(KINDS)], true[:, 2].long(), label_smoothing=0.05)
    return out + who_loss(told, true[:, 3], true[:, 4])


def who_loss(told, male, years):
    return F.binary_cross_entropy_with_logits(told[:, -2], male * 0.96 + 0.02) + 1.5 * F.smooth_l1_loss(told[:, -1], years, beta=0.1)


def read(net, x, points, both=True):
    """The shape [net] reads on pictures (0..1, on the device) whose landmarks are at [points], and on their mirror's, brought back."""
    with torch.no_grad(), torch.autocast("cuda", torch.float16):
        out = net.seen(x, points)[0].float()
        if both:
            other = net.seen(x.flip(3), points[:, net.mirror] * torch.tensor([-1.0, 1.0], device=points.device))[0].float()
            out = (out + turned(other, torch.ones(len(x), dtype=torch.bool, device=DEVICE))) / 2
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
    level = torch.zeros(len(drawn.held), dtype=torch.bool, device=DEVICE)
    told = []
    for i in parts_of(drawn.held):
        where = placed(drawn.points[i], torch.from_numpy(drawn.frames[i]).to(DEVICE), level[:len(i)], net.mirror, True)
        told.append(read(net, look_train.framed(drawn.pictures(i), drawn.frames[i]), where, False))
    usual = drawn.usual[drawn.held]
    worth("drawn, held out", np.concatenate(told) - usual, drawn.shape[drawn.held] - usual, metric)
    out = {}
    if people is not None:
        who = np.arange(len(people["who"])) if among is None else among
        some = {name: people[name][who] for name in ("who", "camera", "smiling", "shape", "usual", "male")}
        told = [read(net, torch.from_numpy(people["pictures"][i]).to(DEVICE).float().permute(0, 3, 1, 2) / 255,
                     torch.from_numpy(people["points"][i]).to(DEVICE)) for i in parts_of(who)]
        told = np.concatenate(told)
        front = some["camera"] == "front"
        for name, k in (("front", front & ~some["smiling"]), ("aside", ~front), ("smiling", some["smiling"])):
            t, r = (over_their_sex(whose[k] - some["usual"][k], some["male"][k]) for whose in (told, some["shape"]))
            worth("Ava's people, %s" % name, t, r, metric)
        out = {"who": some["who"], "camera": some["camera"], "smiling": some["smiling"], "told": told, "true": some["shape"],
               "usual": some["usual"]}
    return out


def read_ahead(steps, read):
    """read(0), read(1)... of a pass, each done by a thread while the card learns from the one before."""
    with ThreadPoolExecutor(1) as thread:
        ahead = thread.submit(read, 0)
        for i in range(steps):
            now = ahead.result()
            ahead = thread.submit(read, i + 1) if i + 1 < steps else None
            yield now


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("faces", "crops", "metric", "weights", "out"):
        parser.add_argument(name)
    parser.add_argument("--epochs", type=int, default=6, help="passes over FFHQ's photos")
    parser.add_argument("--rate", type=float, default=2e-4)
    parser.add_argument("--batch", type=int, default=16, help="our pictures in each step")
    parser.add_argument("--photos", type=int, default=40, help="FFHQ's photos in each step")
    parser.add_argument("--people", type=int, default=0, help="Ava's pictures in each step")
    parser.add_argument("--fold", type=int, default=0)
    parser.add_argument("--folds", type=int, default=4)
    parser.add_argument("--fool", type=float, default=0.3)
    parser.add_argument("--people-count", type=float, default=0.5, help="how much what is wrong of Ava's people counts, over ours")
    parser.add_argument("--marks", help="what is known of the shape of FFHQ's people (shape_relief.py tell)")
    parser.add_argument("--marks-count", type=float, default=1.0)
    parser.add_argument("--relief", required=True, help="which way the skin faces on FFHQ's photos (shape_relief.py maps)")
    parser.add_argument("--people-relief", help="the same, on Ava's")
    parser.add_argument("--relief-count", type=float, default=1.0)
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
    people["pictures"] = np.load(os.path.join(args.crops, "people.npy"), mmap_mode="r")
    people["points"] = np.load(os.path.join(args.crops, "people.points.npy"))
    where = np.load(os.path.join(args.crops, "photos.points.npy"), mmap_mode="r")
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
    facing = np.load(args.relief, mmap_mode="r")
    of_theirs = np.load(args.people_relief, mmap_mode="r") if args.people_relief else None
    net = Net(ways)
    net.begin(args.weights)
    net.mirror = torch.from_numpy(smile_learn.mirrored())
    net.to(DEVICE, memory_format=torch.channels_last)
    mean = Net(ways).to(DEVICE).eval()
    mean.load_state_dict(net.state_dict())
    batch, steps = args.batch, args.steps or len(from_photos) // args.photos
    fresh = [p for name, p in net.named_parameters() if not name.startswith("features")]
    groups = [{"params": net.features.parameters(), "lr": 1.0}, {"params": fresh, "lr": 3.0}]
    optimiser = torch.optim.AdamW(groups, lr=1.0, weight_decay=0.03)
    rate = torch.optim.lr_scheduler.LambdaLR(
        optimiser, lambda k: 1e-6 + args.rate * min(1, k / 400) * 0.5 * (1 + np.cos(np.pi * min(1, k / (steps * args.epochs)))))
    scaler = torch.amp.GradScaler("cuda")
    done, started, dice = 0, time.time(), np.random.default_rng(2)
    for epoch in range(args.epochs):
        net.train()
        ours_now, total = np.resize(dice.permutation(drawn.learn), steps * batch), np.zeros(6)
        theirs_now = np.resize(dice.permutation(from_photos), steps * args.photos)

        def read_step(i):
            j, m = np.sort(ours_now[i * batch:(i + 1) * batch]), np.sort(theirs_now[i * args.photos:(i + 1) * args.photos])
            k = np.sort(dice.choice(ours_too, args.people, replace=False)) if args.people else None
            pictures = [drawn.pictures(j), np.asarray(photos[m])] + ([np.asarray(people["pictures"][k])] if args.people else [])
            points, faces = [drawn.points[j], np.asarray(where[m])], [drawn.facing(j), np.asarray(facing[m])]
            if args.people:
                points.append(people["points"][k])
                faces.append(None if of_theirs is None else np.asarray(of_theirs[k]))
            return j, m, k, pictures, points, faces
        for j, m, k, pictures, points, faces in read_ahead(steps, read_step):
            made = [photographed(some, drawn.frames[j] if n == 0 else None) for n, some in enumerate(pictures)]
            at = np.cumsum([0] + [len(some) for some in pictures])
            lie = torch.cat([placed(some, held, flip, net.mirror) for some, (_, flip, held) in zip(points, made)])
            with torch.autocast("cuda", torch.float16):
                x = torch.cat([some for some, _, _ in made]).contiguous(memory_format=torch.channels_last)
                shape, stance, kind, normals = net(x, lie, max(args.fool * min(1.0, done / (steps * 3)), 1e-6))
            shape, stance, kind = shape.float(), stance.float(), kind[:, 0].float()
            of_shape = shape_loss(shape[:at[1]], torch.from_numpy(drawn.shape[j]).to(DEVICE), made[0][1], q)
            of_stance = 0.15 * stance_loss(stance[:at[1]], torch.from_numpy(drawn.stance[j]).to(DEVICE), made[0][1])
            of_stance = of_stance + 0.1 * who_loss(stance[at[1]:at[2]], *who[m].to(DEVICE).T)
            of_people = of_marks = of_relief = torch.zeros((), device=DEVICE)
            if args.people:
                of_people = shape_loss(shape[at[2]:], torch.from_numpy(people["shape"][k]).to(DEVICE), made[2][1], q)
            if marks:
                of_marks = marks.loss(shape[at[1]:at[2]], m, made[1][1])
            for n, (face, count) in enumerate(zip(faces, (0.5, 1.0, 0.5))):
                if face is not None:
                    of_relief = of_relief + count * relief_loss(normals[at[n]:at[n + 1]].float(), face, made[n][2], made[n][1])
            kinds = (torch.arange(at[-1], device=DEVICE) < at[1]).float()
            of_judge = 0.3 * F.binary_cross_entropy_with_logits(kind, kinds)
            optimiser.zero_grad(set_to_none=True)
            loss = of_shape + of_stance + of_judge
            loss = loss + args.people_count * of_people + args.marks_count * of_marks + args.relief_count * of_relief
            scaler.scale(loss).backward()
            scaler.unscale_(optimiser)
            nn.utils.clip_grad_norm_(net.parameters(), 5.0)
            scaler.step(optimiser)
            scaler.update()
            rate.step()
            done += 1
            total += [of_shape.item(), of_stance.item(), of_people.item(), of_marks.item(), of_relief.item(), of_judge.item() / 0.3]
            with torch.no_grad():
                for kept_so, now in zip(mean.state_dict().values(), net.state_dict().values()):
                    if kept_so.is_floating_point():
                        kept_so.lerp_(now, 1 - min(0.998, (1 + done) / (10 + done)))
                    else:
                        kept_so.copy_(now)
        print("pass %d: shape %.3f, stance %.3f, people %.3f, landmarks %.3f, relief %.3f, judge %.3f; %.0f s" % (
            epoch + 1, *(total / steps), time.time() - started), flush=True)
        if epoch % 2 == 1 or epoch == args.epochs - 1:
            told = judged(mean, drawn, people, metric, among)
            np.savez(args.out + ".people.npz", **told)
        torch.save({"net": mean.state_dict(), "ways": ways}, args.out)


if __name__ == "__main__":
    main()
