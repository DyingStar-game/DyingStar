#!/usr/bin/env python3
"""The network that reads a photo for the photo-to-character (face_traits.onnx: PhotoTraits, PhotoLook): who it shows, and what
settings of ours would draw them.

    ~/datasets/ffhq/.torch/bin/python look_train.py <crops dir> <views dir> <out.pt> [--epochs 14]
    python look_ties.py <crops dir> <by_eye.json> <out.pt> <out with ties.pt>
    ~/datasets/ffhq/.torch/bin/python look_export.py <out with ties.pt> face_traits.onnx

One MobileNetV3 (large, its ImageNet weights to begin with) learns two things at once:
  - who people are, on FFHQ's photos (look_crops.py) by ffhq-features' labels and the origins FairFace reads: sex, age, origins, the
    hair's colour, bald, bearded, made up, under a hat;
  - what settings draw a head -- the cut, the parting, the beard, the brows, the colours -- on pictures of our own characters, whose
    settings are known (look_views.tscn).
Both kinds go through the same layers, and a judge that tries to tell one from the other is fooled (Ganin 2016, "gradient reversal"), so
that what is learnt on the drawn holds on the photographed. What FFHQ's labels say of the settings on the photos themselves (a beard or none,
between what bounds the hair's colours are) is asked too (--weak). The last output, whether the hair is tied behind the head, is not
learnt here but after, on the photos alone (look_ties.py).

Both are taken as anybody might photograph them: tilted, small, soft, dim or bright, of any cast, noisy, cut by the frame.

Held out: one photo in twenty (its number, modulo 20, is 7) and the 184 of the realism study (held.txt), one character in 25. On them,
2026-12-25 (33 606 photos, 30 000 pictures of 10 000 characters, 22 minutes on an RTX 2060): the sex right on 99.7 %, the age 2.9 years
off, the origin right on 88 %; of the drawn ones, how much of each setting's spread is told: length 0.93, curl 0.89, fringe 0.68, sides
0.49, volume 0.31, density 0.07, eumelanin 0.90, pheomelanin 0.72, grey 0.91, skin's tone 0.89, a beard's length 0.88; the parting
right on 87 %. What it tells nothing of (a hair's density, the skin's warmth and redness, the brows' style) the game reads
otherwise (PhotoAppearance, PhotoBrows) or leaves alone. What an eye finds of it on photos: PhotoLook's comment.
"""
import argparse
import glob
import json
import os
import sys
import time

import numpy as np
import torch
import torch.nn.functional as F
import torchvision
from torch import nn

SIZE = 176  # the network's picture (px a side)
VIEW = 256  # look_views.tscn's
DEVICE = "cuda"
# --- who: the outputs told on photos, in PhotoTraits' order --------------------------------------------------------------------------
WHO = 22
AGE_UNIT = 50.0
# --- the settings: look_views.gd's names, and how much each counts --------------------------------------------------------------------
CUT = {"cut_length": 3.0, "cut_sides": 1.5, "cut_volume": 1.5, "cut_curl": 2.0, "cut_density": 0.7, "cut_fringe": 1.5,
       "cut_recession": 1.0, "cut_crown_bald": 0.4, "cut_low_line": 1.0, "cut_flyaways": 0.4}
COLOURS = {"hair_eumelanin": 2.0, "hair_pheomelanin": 1.5, "hair_grey": 1.5, "skin_tone": 2.0, "skin_warmth": 0.7, "redness": 0.7,
           "brow_density": 0.7, "freckles": 0.4, "wrinkles": 0.7, "eye_bags": 0.4, "unevenness": 0.3}
BEARD = {"beard_moustache": 1.0, "beard_chin": 1.0, "beard_cheeks": 1.0, "beard_neck": 0.6, "beard_length": 2.5,
         "beard_density": 1.0, "beard_connect": 0.6}
PARTS, TIES, STYLES = 7, 4, 16
# A mirrored head is parted on its other side (HairCut.Part: LEFT 2, RIGHT 3).
MIRRORED = [0, 1, 3, 2, 4, 5, 6]


def slices():
    """Where each kind of setting is among the outputs past WHO, in PhotoLook's order, and how many outputs there are."""
    out, at = {}, 0
    for name, count in (("hair", 1), ("cut", len(CUT)), ("part", PARTS), ("tie", TIES), ("colour", len(COLOURS)), ("beard", 1),
                        ("beard_cut", len(BEARD)), ("brows", STYLES), ("shade", 1), ("tied", 1)):
        out[name] = slice(at, at + count)
        at += count
    return out, at


SLICES, SETTINGS = slices()


# --- the network ----------------------------------------------------------------------------------------------------------------------
class Reversed(torch.autograd.Function):
    """What the judge learns, taken the other way round by the layers under it."""

    @staticmethod
    def forward(ctx, x, weight):
        ctx.weight = weight
        return x.view_as(x)

    @staticmethod
    def backward(ctx, gradient):
        return -ctx.weight * gradient, None


class Net(nn.Module):
    """MobileNetV3's layers, then a head for who and one for the settings; the judge serves the training alone."""

    WIDTH = 960

    def __init__(self, weights=None):
        super().__init__()
        whole = torchvision.models.mobilenet_v3_large()
        if weights:
            whole.load_state_dict(torch.load(weights, weights_only=True))
        self.features = whole.features
        self.head = nn.Sequential(nn.Linear(self.WIDTH, 256), nn.Hardswish(), nn.Dropout(0.2), nn.Linear(256, WHO))
        self.look = nn.Sequential(nn.Linear(self.WIDTH, 512), nn.Hardswish(), nn.Dropout(0.2), nn.Linear(512, SETTINGS - 1))
        self.tied = nn.Linear(self.WIDTH, 1)  # (look_ties.py's to teach)
        self.judge = nn.Sequential(nn.Linear(self.WIDTH, 256), nn.ReLU(), nn.Linear(256, 1))
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))

    def forward(self, x, fool=0.0):
        """x: n x 3 x SIZE x SIZE, 0..1. Who, the settings, and what the judge says (None where nobody is fooled)."""
        seen = self.seen(x)
        look = torch.cat([self.look(seen), self.tied(seen)], 1)
        return self.head(seen), look, self.judge(Reversed.apply(seen, fool)) if fool > 0 else None

    def seen(self, x):
        """What the layers make of pictures: n x WIDTH."""
        return self.features((x - self.mean) / self.std).mean((2, 3))


# --- the photos -----------------------------------------------------------------------------------------------------------------------
def held_out(folder, ids):
    """Which of the photos [ids] nothing is learnt from: one in twenty, and the realism study's (held.txt)."""
    listed = os.path.join(folder, "held.txt")
    if not os.path.exists(listed):
        sys.exit("%s is missing: the FFHQ numbers of the photos kept to judge by, or an empty file" % listed)
    study = set(open(listed).read().split())
    return np.array([int(i) % 20 == 7 or i in study for i in ids])


class Photos:
    """look_crops.py's: pictures, and "who" (n x 24: WHO's targets, whether the sex is sure, whether the hair shows)."""

    def __init__(self, folder):
        z = np.load(os.path.join(folder, "labels.npz"))
        y = z["y"]
        self.pictures = np.array(np.load(os.path.join(folder, "crops.npy"), mmap_mode="r"))
        held = held_out(folder, z["ids"])
        self.learn, self.held = np.flatnonzero(~held), np.flatnonzero(held)
        # A sex the two labellers disagree on teaches nothing; FairFace's first is a man's.
        sure = (z["sexes"][:, 0] > 0.5) == (y[:, 0] > 0.5)
        self.who = np.concatenate([y[:, 0:1], y[:, 1:2] / AGE_UNIT, z["groups"], y[:, 4:10], y[:, 2:3], y[:, 10:13], y[:, 13:15],
                                   y[:, 15:16], sure[:, None], 1.0 - y[:, 3:4]], 1).astype(np.float32)


# --- our own pictures -----------------------------------------------------------------------------------------------------------------
# Where each target is in Drawn.settings.
AT = {"hair": 0, "cut": slice(1, 11), "part": 11, "tie": 12, "colour": slice(13, 24), "beard": 24, "beard_cut": slice(25, 32), "brows": 32,
      "shade": 33, "own shade": 34, "male": 35, "years": 36}


class Drawn:
    """look_views.tscn's: pictures, "settings" (n x 37: AT) and "frames" (each one's crop, as torch's affine_grid takes it)."""

    def __init__(self, folder):
        rows, files = [], []
        for path in sorted(glob.glob(os.path.join(folder, "views_*.jsonl"))):
            lines = [json.loads(line) for line in open(path) if line.strip()]
            pictures = path[:-6] + ".bin"
            count = min(len(lines), os.path.getsize(pictures) // (VIEW * VIEW * 3))
            rows += lines[:count]
            files.append(np.memmap(pictures, np.uint8, "r", shape=(count, VIEW, VIEW, 3)))
        self.pictures = np.concatenate(files) if len(files) > 1 else np.array(files[0])
        seeds = np.array([row["seed"] for row in rows])
        self.people = len(set(seeds))
        self.learn, self.held = np.flatnonzero(seeds % 25 != 3), np.flatnonzero(seeds % 25 == 3)
        self.frames = self._frames(np.array([row["points"] for row in rows], np.float32).reshape(-1, 4, 2))
        told = [row["set"] for row in rows]

        def of(names):
            return np.array([[one[name] for name in names] for one in told], np.float32)

        beard = of(BEARD)
        beard[:, 4] = np.sqrt(beard[:, 4])  # a beard's length: finer steps where it is short
        shade = of(["brow_shade"])
        self.shades = max(1.0, float(shade.max()))
        self.settings = np.concatenate([of(["hair"]), of(CUT), of(["part", "tie"]), of(COLOURS), of(["beard"]), beard, of(["eyebrows"]),
                                        shade / self.shades, shade > 0, 1.0 - of(["female"]), of(["years"]) / AGE_UNIT], 1).astype(np.float32)

    @staticmethod
    def _frames(p):
        """look_crops.axes of each picture, in its -1..1."""
        eyes, across = (p[:, 0] + p[:, 1]) / 2, p[:, 1] - p[:, 0]
        down = (p[:, 2] + p[:, 3]) / 2 - eyes
        x = across - np.stack([-down[:, 1], down[:, 0]], 1)
        x /= np.linalg.norm(x, axis=1, keepdims=True)
        x *= np.maximum(np.linalg.norm(across, axis=1) * 2.0, np.linalg.norm(down, axis=1) * 1.8)[:, None]
        centre = eyes + down * 0.1 - VIEW / 2
        return np.stack([np.stack([x[:, 0], -x[:, 1], centre[:, 0]], 1), np.stack([x[:, 1], x[:, 0], centre[:, 1]], 1)],
                        1).astype(np.float32) * (2.0 / VIEW)


# --- how they are photographed --------------------------------------------------------------------------------------------------------
def framed(pictures, frames=None):
    """Pictures (n x h x w x 3 bytes) as the game cuts them, 0..1."""
    x = torch.from_numpy(pictures).to(DEVICE, non_blocking=True).float().permute(0, 3, 1, 2) / 255.0
    cut = torch.eye(2, 3).expand(len(x), 2, 3) if frames is None else torch.from_numpy(frames)
    return resampled(x, cut.to(DEVICE))


def resampled(x, cut):
    """x's cuts, SIZE px a side."""
    return F.grid_sample(x, F.affine_grid(cut, (len(x), 3, SIZE, SIZE), align_corners=False), align_corners=False, padding_mode="zeros")


def photographed(pictures, frames=None, moved=False, loose=1.0):
    """The same as anybody might have taken them, leant, sized and moved [loose] times as much as a face is badly cut out, and which are
    mirrored; with [moved], where each place of them (-1..1) was on the picture given, too: n x 2 x 3."""
    x = torch.from_numpy(pictures).to(DEVICE, non_blocking=True).float().permute(0, 3, 1, 2) / 255.0
    n = len(x)

    def some(low, high, *shape):
        return torch.empty(n, *shape, device=DEVICE).uniform_(low, high)

    cut = (torch.eye(2, 3).expand(n, 2, 3) if frames is None else torch.from_numpy(frames)).to(DEVICE)
    lean, wide = some(-0.2, 0.2) * loose, torch.exp(some(-0.2, 0.2) * loose)
    flip = torch.rand(n, device=DEVICE) < 0.5
    way = 1 - 2 * flip.float()
    held = torch.stack([torch.stack([torch.cos(lean) * wide * way, -torch.sin(lean) * wide, some(-0.1, 0.1) * loose], 1),
                        torch.stack([torch.sin(lean) * wide * way, torch.cos(lean) * wide, some(-0.1, 0.1) * loose], 1)], 1)
    held = torch.cat([cut[:, :, :2] @ held[:, :, :2], cut[:, :, :2] @ held[:, :, 2:] + cut[:, :, 2:]], 2)
    x = resampled(x, held)
    # A face far away or badly filmed: made small, then large again.
    for i in torch.nonzero(torch.rand(n) < 0.5).flatten().split(16):
        if not len(i):
            continue  # (none, of a handful: the card refuses an empty one)
        small = int(np.random.uniform(44, 0.8 * SIZE))
        x[i] = F.interpolate(F.interpolate(x[i], (small, small), mode="bilinear", antialias=True), (SIZE, SIZE), mode="bicubic").clamp(0, 1)
    # The light: gamma, exposure, a cast on the whole and another in the shades, colour and contrast lost or pushed, noise.
    x = x.clamp(1e-4, 1) ** torch.exp(some(-0.45, 0.6, 1, 1, 1))
    x = x * torch.exp(some(-0.8, 0.35, 1, 1, 1)) * torch.exp(torch.randn(n, 3, 1, 1, device=DEVICE) * 0.08)
    x = x + (1 - x.mean(1, keepdim=True)).clamp(0, 1) ** 2 * torch.randn(n, 3, 1, 1, device=DEVICE) * 0.03
    grey = x.mean(1, keepdim=True)
    x = grey + (x - grey) * some(0.5, 1.4, 1, 1, 1)
    middle = x.mean((1, 2, 3), keepdim=True)
    x = middle + (x - middle) * some(0.7, 1.25, 1, 1, 1)
    x = (x + torch.randn_like(x) * some(0, 0.05, 1, 1, 1)).clamp(0, 1)
    # The photo's edge across the frame, or something before the face.
    for i in torch.nonzero(torch.rand(n) < 0.35).flatten().tolist():
        side, w = np.random.randint(5), int(SIZE * np.random.uniform(0.04, 0.24))
        edge = slice(None, w) if side % 2 == 0 else slice(-w, None)
        if side < 2:
            x[i, :, edge] = 0
        elif side < 4:
            x[i, :, :, edge] = 0
        else:
            u, v = np.random.randint(SIZE - w, size=2)
            x[i, :, u:u + w, v:v + w] = torch.rand(3, 1, 1, device=DEVICE)
    return (x, flip, held) if moved else (x, flip)


# --- what is asked ------------------------------------------------------------------------------------------------------------------
def odds(a, b):
    return F.binary_cross_entropy_with_logits(a, b, reduction="none")


def near(a, b):
    return F.smooth_l1_loss(a, b, beta=0.05, reduction="none")


def who_loss(o, t):
    """Of the photos, by their labels (Photos.who); the hair's only where it shows."""
    shows = t[:, 23:24]
    out = 1.5 * (odds(o[:, 0], t[:, 0] * 0.98 + 0.01) * t[:, 22]).mean() + 2.5 * near(o[:, 1], t[:, 1]).mean()
    out = out - 0.7 * (t[:, 2:9] * F.log_softmax(o[:, 2:9], 1)).sum(1).mean() + 1.2 * (odds(o[:, 9:15], t[:, 9:15]) * shows).mean()
    out = out + 0.5 * (odds(o[:, 15:16], t[:, 15:16]) * shows).mean() + 0.8 * odds(o[:, 16:19], t[:, 16:19]).mean()
    return out + 0.4 * odds(o[:, 19:21], t[:, 19:21]).mean() + 0.3 * odds(o[:, 21:22], t[:, 21:22]).mean()


def settings_loss(o, who, t, flip):
    """Of the drawn ones, whose settings are known (Drawn.settings)."""
    worn, bearded = t[:, AT["hair"]], t[:, AT["beard"]]
    part = t[:, AT["part"]].long()
    part = torch.where(flip, torch.tensor(MIRRORED, device=part.device)[part], part)

    def of(name):
        return o[:, SLICES[name]]

    def weighed(name, weights):
        return (near(of(name), t[:, AT[name]]) * torch.tensor(list(weights.values()), device=t.device)).sum(1)

    out = 0.5 * odds(of("hair")[:, 0], worn).mean() + (weighed("cut", CUT) * worn).mean() + weighed("colour", COLOURS).mean()
    out = out + 0.35 * (F.cross_entropy(of("part"), part, reduction="none", label_smoothing=0.05) * worn).mean()
    out = out + 0.35 * (F.cross_entropy(of("tie"), t[:, AT["tie"]].long(), reduction="none") * worn).mean()
    out = out + 0.6 * odds(of("beard")[:, 0], bearded).mean() + (weighed("beard_cut", BEARD) * bearded).mean()
    out = out + 0.15 * F.cross_entropy(of("brows"), t[:, AT["brows"]].long(), label_smoothing=0.1)
    out = out + (near(of("shade")[:, 0], t[:, AT["shade"]]) * t[:, AT["own shade"]]).mean()
    return out + 0.3 * odds(who[:, 0], t[:, AT["male"]] * 0.98 + 0.01).mean() + 0.3 * near(who[:, 1], t[:, AT["years"]]).mean()


def weak_loss(o, t):
    """What the photos' labels say of their settings: a beard or none, and between what bounds the hair's colours and a beard's length are;
    nothing within them."""

    def of(name):
        return o[:, SLICES[name]]

    def where(mask, value):
        return (value * mask.float()).mean()

    def outside(value, low, high):
        return F.relu(low - value) + F.relu(value - high)

    colour, length, man = of("colour"), of("beard_cut")[:, 4], t[:, 0] > 0.5
    shows = (t[:, 23] > 0.5) & (t[:, 15] < 0.5)
    facial, beard = t[:, 16:19].amax(1), t[:, 17]
    none, some = torch.zeros_like(beard), torch.ones_like(beard)
    out = where((facial < 0.06) | ~man, odds(of("beard")[:, 0], none)) + where((beard >= 0.35) & man, odds(of("beard")[:, 0], some))
    out = out + 0.3 * where(shows, odds(of("hair")[:, 0], some))
    hair = t[:, 9:15]
    first, second = hair.topk(2, 1).values.unbind(1)
    sure, kind = shows & (first > 0.9) & (second < 0.75), hair.argmax(1)
    for i, (low, high) in enumerate(((0.88, 1.0), (0.5, 0.88), (0.02, 0.42))):  # black, brown, blond
        out = out + 3.0 * where(sure & (kind == i), outside(colour[:, 0], low, high))
    out = out + 3.0 * where(sure & (kind == 3), outside(colour[:, 2], 0.5, 1.0))
    out = out + 3.0 * where(shows & (hair[:, 3] < 0.1), outside(colour[:, 2], -0.1, 0.06))
    out = out + 2.0 * where(sure & (kind == 4), outside(colour[:, 1], 0.6, 1.0))
    out = out + 2.0 * where(shows & (hair[:, 4] < 0.1), outside(colour[:, 1], -0.1, 0.35))
    out = out + 1.5 * where(man & (beard >= 0.35) & (beard < 0.5), outside(length, 0.1, 0.42))
    return out + 1.5 * where(man & (beard >= 0.55), outside(length, 0.3, 1.0))


# --- what it is worth ---------------------------------------------------------------------------------------------------------------
def judged(net, photos, drawn):
    """Prints how well the held-out ones are read."""
    who, looks = [], []
    with torch.no_grad():
        for i in np.array_split(photos.held, max(1, len(photos.held) // 128)):
            who.append(net(framed(photos.pictures[i]))[0].float().cpu().numpy())
        for i in np.array_split(drawn.held, max(1, len(drawn.held) // 128)):
            looks.append(net(framed(drawn.pictures[i], drawn.frames[i]))[1].float().cpu().numpy())
    o, t = np.concatenate(who), photos.who[photos.held]
    sure, shows, man = t[:, 22] > 0, t[:, 23] > 0, t[:, 0] > 0.5
    print("  photos: sex %.2f %%, age %.1f years off, origin %.1f %%, hair's colour %.1f %%, beard off %.3f" % (
        100 * ((o[:, 0] > 0) == man)[sure].mean(), AGE_UNIT * np.abs(o[:, 1] - t[:, 1]).mean(),
        100 * (o[:, 2:9].argmax(1) == t[:, 2:9].argmax(1)).mean(), 100 * (o[:, 9:15].argmax(1) == t[:, 9:15].argmax(1))[shows].mean(),
        np.abs(1 / (1 + np.exp(-o[:, 17])) - t[:, 17])[man].mean()))
    u, s = np.concatenate(looks), drawn.settings[drawn.held]
    worn, bearded = s[:, AT["hair"]] > 0, s[:, AT["beard"]] > 0
    print("  drawn, how much of each setting's spread is told:")
    for name, names, among in (("cut", CUT, worn), ("colour", COLOURS, worn | ~worn), ("beard_cut", BEARD, bearded)):
        got, want = u[among][:, SLICES[name]], s[among][:, AT[name]]
        share = 1 - ((got - want) ** 2).mean(0) / want.var(0)
        print("    " + " ".join("%s %.2f" % pair for pair in zip(names, share)))
    print("    right: hair %.1f %%, parting %.1f, tie %.1f, beard %.1f, brows %.1f" % (
        100 * ((u[:, 0] > 0) == worn).mean(), *(100 * (u[among][:, SLICES[name]].argmax(1) == s[among][:, AT[name]]).mean()
                                               for name, among in (("part", worn), ("tie", worn))),
        100 * ((u[:, SLICES["beard"]][:, 0] > 0) == bearded).mean(),
        100 * (u[:, SLICES["brows"]].argmax(1) == s[:, AT["brows"]]).mean()), flush=True)


def main():
    """Learns, and writes the network after every pass (its weights averaged over the last steps)."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("photos", help="look_crops.py's folder, with weights/mobilenet_v3_large_v2.pth (torchvision's) in it")
    parser.add_argument("views", help="look_views.tscn's folder")
    parser.add_argument("out", help="the network's file")
    parser.add_argument("--epochs", type=int, default=14)
    parser.add_argument("--batch", type=int, default=64, help="of each kind: 6 GB of graphics memory take 64")
    parser.add_argument("--fool", type=float, default=0.3, help="how hard the judge is fooled")
    parser.add_argument("--weak", type=float, default=1.0, help="how much the photos' labels count for their settings")
    parser.add_argument("--steps", type=int, default=0, help="stop each pass there (to try the script)")
    args = parser.parse_args()
    torch.manual_seed(1)
    np.random.seed(1)
    photos, drawn = Photos(args.photos), Drawn(args.views)
    print("%d photos to learn from, %d held out; %d pictures of %d characters" % (
        len(photos.learn), len(photos.held), len(drawn.pictures), drawn.people), flush=True)
    net = Net(os.path.join(args.photos, "weights", "mobilenet_v3_large_v2.pth")).to(DEVICE)
    mean = Net().to(DEVICE).eval()
    mean.load_state_dict(net.state_dict())
    batch, steps = args.batch, args.steps or len(drawn.learn) // args.batch
    heads = [p for name, p in net.named_parameters() if not name.startswith("features")]
    optimiser = torch.optim.AdamW([{"params": net.features.parameters(), "lr": 1.0}, {"params": heads, "lr": 3.0}], lr=1.0, weight_decay=0.03)
    rate = torch.optim.lr_scheduler.LambdaLR(optimiser, lambda k: 1e-6 + 5e-4 * min(1, k / 400) * 0.5 * (
        1 + np.cos(np.pi * min(1, k / (steps * args.epochs)))))
    scaler = torch.amp.GradScaler("cuda")
    who, settings = torch.from_numpy(photos.who), torch.from_numpy(drawn.settings)
    kinds = torch.cat([torch.ones(batch), torch.zeros(batch)]).to(DEVICE)
    done, started = 0, time.time()
    for epoch in range(args.epochs):
        net.train()
        ours, theirs, total = np.random.permutation(drawn.learn), np.random.permutation(photos.learn), np.zeros(3)
        while len(theirs) < steps * batch:
            theirs = np.concatenate([theirs, np.random.permutation(photos.learn)])
        for i in range(steps):
            j, m = np.sort(ours[i * batch:(i + 1) * batch]), np.sort(theirs[i * batch:(i + 1) * batch])
            a, flip = photographed(drawn.pictures[j], drawn.frames[j])
            b, _ = photographed(photos.pictures[m])
            with torch.autocast("cuda", torch.float16):
                told, look, kind = net(torch.cat([a, b]), max(args.fool * min(1.0, done / (steps * 3)), 1e-6))
            told, look, kind = told.float(), look.float(), kind[:, 0].float()
            of_ours = settings_loss(look[:batch], told[:batch], settings[j].to(DEVICE), flip)
            of_theirs = who_loss(told[batch:], who[m].to(DEVICE)) + args.weak * weak_loss(look[batch:], who[m].to(DEVICE))
            of_judge = F.binary_cross_entropy_with_logits(kind, kinds)
            optimiser.zero_grad(set_to_none=True)
            scaler.scale(of_ours + of_theirs + of_judge).backward()
            scaler.unscale_(optimiser)
            nn.utils.clip_grad_norm_(net.parameters(), 5.0)
            scaler.step(optimiser)
            scaler.update()
            rate.step()
            done += 1
            total += [of_ours.item(), of_theirs.item(), of_judge.item()]
            with torch.no_grad():
                for kept, now in zip(mean.state_dict().values(), net.state_dict().values()):
                    if kept.is_floating_point():
                        kept.lerp_(now, 1 - min(0.998, (1 + done) / (10 + done)))
                    else:
                        kept.copy_(now)
        print("pass %d: drawn %.3f, photos %.3f, judge %.3f; %.0f s" % (epoch + 1, *(total / steps), time.time() - started), flush=True)
        if epoch % 2 == 1 or epoch == args.epochs - 1:
            judged(mean, photos, drawn)
        torch.save({"net": mean.state_dict(), "shades": drawn.shades}, args.out)


if __name__ == "__main__":
    main()
