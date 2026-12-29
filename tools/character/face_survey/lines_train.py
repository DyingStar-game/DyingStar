#!/usr/bin/env python3
"""The tracer: a network that draws the lines of a face where people did, on photos and on our own heads alike.

    python lines_stats.py crops <FFHQ-Wrinkle masks dir> <labels.npz> <FFHQ dir> <traced.npz>
    ~/datasets/ffhq/.torch/bin/python lines_train.py learn <traced.npz> <mobilenet_v3_large_v2.pth> <tracer.pt>
    ~/datasets/ffhq/.torch/bin/python lines_train.py trace <tracer.pt> <crops.npz>...     # puts the lines it sees in them (lines_stats.py count)
    ~/datasets/ffhq/.torch/bin/python lines_train.py people <tracer.pt> <labels.npz> <FFHQ dir> <people.npz> [--count N]

What our lines are judged by, and what teaches the game to read them on a photo: how many a face has in each zone and how long they are.
A judge of ages says older or younger, not which line is wrong, and misreads our pictures.

Learnt on the 601 photos of FFHQ whose lines were traced by hand (FFHQ-Wrinkle, Moon et al. 2024, CC BY-NC-SA 4.0), each spoilt as
photos are: mirrored, tilted, soft, noisy, of any light. A U-Net on MobileNetV3 (large, its ImageNet weights to begin with).
One photo in ten is held out; told of them at the end: how the length it draws in each zone goes with the one people drew.
"""
import argparse
import os
import time
from concurrent.futures import ProcessPoolExecutor

import cv2
import lines_stats
import numpy as np
import torch
import torch.nn.functional as F
import torchvision
from torch import nn

DEVICE = "cuda"
MEAN, SPREAD = (0.485, 0.456, 0.406), (0.229, 0.224, 0.225)
# Where MobileNetV3's features have been halved (which layers, how many channels they give).
STAGES = ((0, 2, 16), (2, 4, 24), (4, 7, 40), (7, 13, 112), (13, 17, 960))
WIDE = (24, 32, 48, 96, 160)


def block(come, go):
    return nn.Sequential(nn.Conv2d(come, go, 3, padding=1, bias=False), nn.BatchNorm2d(go), nn.Hardswish(),
                         nn.Conv2d(go, go, 3, padding=1, bias=False), nn.BatchNorm2d(go), nn.Hardswish())


class Tracer(nn.Module):
    """Pictures (n x 3 x h x w, 0..1, sides a multiple of 32) -> how much of a line each pixel is in (before the sigmoid)."""

    def __init__(self, weights=None):
        super().__init__()
        net = torchvision.models.mobilenet_v3_large()
        if weights:
            net.load_state_dict(torch.load(weights, map_location="cpu", weights_only=True))
        self.down = nn.ModuleList([net.features[a:b] for a, b, _ in STAGES])
        self.deepest = block(STAGES[-1][2], WIDE[-1])
        self.up = nn.ModuleList([block(WIDE[k + 1] + STAGES[k][2], WIDE[k]) for k in range(4)])
        self.last = nn.Sequential(block(WIDE[0] + 3, WIDE[0]), nn.Conv2d(WIDE[0], 1, 1))
        nn.init.constant_(self.last[1].bias, -4.0)

    def forward(self, x):
        x = (x - x.new_tensor(MEAN)[:, None, None]) / x.new_tensor(SPREAD)[:, None, None]
        seen, now = [], x
        for stage in self.down:
            now = stage(now)
            seen.append(now)
        now = self.deepest(now)
        for k in (3, 2, 1, 0):
            now = self.up[k](torch.cat([F.interpolate(now, seen[k].shape[2:], mode="bilinear", align_corners=False), seen[k]], 1))
        return self.last(torch.cat([F.interpolate(now, x.shape[2:], mode="bilinear", align_corners=False), x], 1))[:, 0]


def spoilt(x, traces):
    """Pictures and their traces (n x h x w, 0..1) as anybody might have taken them."""
    n, _, high, wide = x.shape

    def some(low, high_, *shape):
        return torch.empty(n, *shape, device=x.device).uniform_(low, high_)

    lean, size = some(-0.17, 0.17), torch.exp(some(-0.16, 0.16))
    way = 1 - 2 * (torch.rand(n, device=x.device) < 0.5).float()
    tall = high / wide
    cut = torch.stack([torch.stack([torch.cos(lean) * size * way, -torch.sin(lean) * size * tall, some(-0.08, 0.08)], 1),
                       torch.stack([torch.sin(lean) * size * way / tall, torch.cos(lean) * size, some(-0.06, 0.06)], 1)], 1)
    grid = F.affine_grid(cut, (n, 3, high, wide), align_corners=False)
    x = F.grid_sample(x, grid, align_corners=False, padding_mode="border")
    traces = F.grid_sample(traces[:, None], grid, align_corners=False)[:, 0]
    # Far away or badly filmed: made small, then large again.
    for i in torch.nonzero(torch.rand(n) < 0.35).flatten().tolist():
        small = float(np.random.uniform(0.35, 0.9))
        x[i:i + 1] = F.interpolate(F.interpolate(x[i:i + 1], scale_factor=small, mode="bilinear", antialias=True), (high, wide),
                                   mode="bicubic").clamp(0, 1)
    x = x.clamp(1e-4, 1) ** torch.exp(some(-0.4, 0.5, 1, 1, 1))
    x = x * torch.exp(some(-0.6, 0.3, 1, 1, 1)) * torch.exp(torch.randn(n, 3, 1, 1, device=x.device) * 0.08)
    # A light from one side.
    across = torch.linspace(-1, 1, wide, device=x.device)[None, None, None] * some(-0.4, 0.4, 1, 1, 1)
    x = x * torch.exp(across + torch.linspace(-1, 1, high, device=x.device)[None, None, :, None] * some(-0.3, 0.3, 1, 1, 1))
    grey = x.mean(1, keepdim=True)
    x = grey + (x - grey) * some(0.3, 1.4, 1, 1, 1)
    grain = torch.randn_like(x) * some(0, 0.045, 1, 1, 1)
    return (x + grain).clamp(0, 1), traces.clamp(0, 1)


def lost(told, traces):
    odds = F.binary_cross_entropy_with_logits(told, traces, pos_weight=told.new_tensor(3.0))
    p = torch.sigmoid(told)
    return odds + 1.0 - ((2 * (p * traces).sum((1, 2)) + 40) / ((p + traces).sum((1, 2)) + 40)).mean()


def traced(net, pictures, batch=8):
    """What the network draws on pictures (n x h x w x 3 bytes, RGB), 0..1, each looked at both ways round."""
    out = []
    with torch.no_grad(), torch.autocast("cuda", torch.float16):
        for i in range(0, len(pictures), batch):
            x = torch.from_numpy(pictures[i:i + batch]).to(DEVICE).permute(0, 3, 1, 2).float() / 255.0
            both = (torch.sigmoid(net(x).float()) + torch.sigmoid(net(x.flip(3)).float()).flip(2)) / 2
            out.append(both.cpu().numpy())
    return np.concatenate(out)


def trace(args):
    net = Tracer().to(DEVICE).eval()
    net.load_state_dict(torch.load(args.tracer, map_location=DEVICE, weights_only=True)["net"])
    for path in args.crops:
        kept = dict(np.load(path))
        kept["mask"] = np.uint8(np.round(traced(net, kept["img"][:, :, :, ::-1].copy()) * 255))
        np.savez_compressed(path, **kept)
        print(path, len(kept["mask"]), "faces traced")


def opened(job):
    """A photo's face, laid upright, and its landmarks there."""
    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    face, there, _ = lines_stats.laid(picture, points * (picture.shape[1], picture.shape[0]))
    return face, there


def measured(job):
    """What lines_stats.inked() tells of a face, and how much of its forehead shows."""
    face, points, lines = job
    return lines_stats.inked(face, lines.astype(np.float32) / 255.0, points), lines_stats.bare(face, points)


def people(args):
    """The lines of FFHQ's adults facing the camera, alone and without glasses: per face its place in labels.npz, lines_stats.inked()'s
    table and how much of its forehead shows. As many of each age as there are, up to a point: most are in their twenties."""
    data = np.load(args.labels, allow_pickle=True)
    told, points, ids = data["y"], data["points"][:, :, :2], data["ids"]
    turned = np.abs((points[:, 1, 0] - points[:, 234, 0]) / np.maximum(points[:, 454, 0] - points[:, 234, 0], 1e-3) - 0.5)
    usable = np.nonzero((told[:, 1] >= 17) & (told[:, 16] < 0.3) & (told[:, 17] < 1.5) & (turned < 0.14))[0]
    band = np.digitize(told[usable, 1], (25, 32, 40, 48, 56, 66)) * 2 + (told[usable, 0] > 0.5)
    share = 1.0 / np.sqrt(np.bincount(band)[band])
    chosen = np.random.default_rng(3).choice(usable, min(args.count, len(usable)), replace=False, p=share / share.sum())
    jobs = [(os.path.join(args.photos, "%05d" % (int(ids[i]) // 1000 * 1000), "%s.png" % ids[i]), points[i]) for i in chosen]
    index, tables, shown, begun = [], [], [], time.time()
    with ProcessPoolExecutor(args.jobs) as pool:
        net = Tracer().to(DEVICE).eval()
        net.load_state_dict(torch.load(args.tracer, map_location=DEVICE, weights_only=True)["net"])
        ahead, after = {}, {}
        rows = range(0, len(jobs), 16)
        for n, at in enumerate(rows):
            for later in rows[n:n + 4]:
                if later not in ahead:
                    ahead[later] = [pool.submit(opened, job) for job in jobs[later:later + 16]]
            faces = [f.result() for f in ahead.pop(at)]
            there = [k for k, one in enumerate(faces) if one is not None]
            if there:
                lines = np.uint8(np.round(traced(net, np.stack([faces[k][0] for k in there])[:, :, :, ::-1].copy()) * 255))
                after[at] = (chosen[at + np.array(there)], [pool.submit(measured, (*faces[k], m)) for k, m in zip(there, lines)])
            for old in [k for k in after if k <= at - 48 or at == rows[-1]]:
                who, got = after.pop(old)
                index.extend(who)
                for one in got:
                    table, seen = one.result()
                    tables.append(table)
                    shown.append(seen)
            if n % 40 == 39 or at == rows[-1]:
                np.savez(args.out, index=np.array(index), v=np.array(tables), bare=np.array(shown))
                print("%d of %d, %.0f s" % (len(index), len(jobs), time.time() - begun), flush=True)


def learn(args):
    torch.manual_seed(1)
    rng = np.random.default_rng(1)
    data = np.load(args.traced)
    pictures, masks = data["img"][:, :, :, ::-1].copy(), data["mask"]
    held = np.arange(len(pictures)) % 10 == 7
    taught, kept = np.where(~held)[0], np.where(held)[0]
    net = Tracer(args.weights).to(DEVICE)
    mean = Tracer().to(DEVICE).eval()
    mean.load_state_dict(net.state_dict())
    new = [p for name, p in net.named_parameters() if not name.startswith("down")]
    steps = len(taught) // args.batch
    optimiser = torch.optim.AdamW([{"params": net.down.parameters(), "lr": 1.0}, {"params": new, "lr": 3.0}], lr=1.0, weight_decay=0.03)
    rate = torch.optim.lr_scheduler.LambdaLR(optimiser, lambda k: 1e-6 + 4e-4 * min(1, k / 200) * 0.5 * (
        1 + np.cos(np.pi * min(1, k / (steps * args.passes)))))
    scaler = torch.amp.GradScaler("cuda")
    done, started = 0, time.time()
    for turn in range(args.passes):
        net.train()
        order, total = rng.permutation(taught), 0.0
        for i in range(steps):
            j = np.sort(order[i * args.batch:(i + 1) * args.batch])
            x = torch.from_numpy(pictures[j]).to(DEVICE).permute(0, 3, 1, 2).float() / 255.0
            x, y = spoilt(x, torch.from_numpy(masks[j]).to(DEVICE).float() / 255.0)
            with torch.autocast("cuda", torch.float16):
                told = net(x)
            loss = lost(told.float(), y)
            optimiser.zero_grad(set_to_none=True)
            scaler.scale(loss).backward()
            scaler.unscale_(optimiser)
            nn.utils.clip_grad_norm_(net.parameters(), 5.0)
            scaler.step(optimiser)
            scaler.update()
            rate.step()
            done += 1
            total += loss.item()
            with torch.no_grad():
                for old, now in zip(mean.state_dict().values(), net.state_dict().values()):
                    if old.is_floating_point():
                        old.lerp_(now, 1 - min(0.995, (1 + done) / (10 + done)))
                    else:
                        old.copy_(now)
        if turn % 5 == 4 or turn == args.passes - 1:
            drawn = traced(mean, pictures[kept])
            there = masks[kept] / 255.0
            near = np.array([F.max_pool2d(torch.from_numpy(m[None, None].astype(np.float32)), 7, 1, 3)[0, 0].numpy() for m in there])
            wide = np.array([F.max_pool2d(torch.from_numpy(m[None, None].astype(np.float32)), 7, 1, 3)[0, 0].numpy() for m in drawn])
            right, found = (drawn * (near > 0.4)).sum() / drawn.sum(), (there * (wide > 0.4)).sum() / there.sum()
            whole = np.corrcoef(np.sqrt(drawn.sum((1, 2))), np.sqrt(there.sum((1, 2))))[0, 1]
            print("pass %d: %.3f; held out: %.0f %% of what it draws is there, %.0f %% of what is there is drawn, the amounts go together "
                  "by %.2f; %.0f s" % (turn + 1, total / steps, 100 * right, 100 * found, whole, time.time() - started), flush=True)
            torch.save({"net": mean.state_dict()}, args.out)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    todo = parser.add_subparsers(required=True)
    one = todo.add_parser("learn")
    one.add_argument("traced")
    one.add_argument("weights")
    one.add_argument("out")
    one.add_argument("--passes", type=int, default=50)
    one.add_argument("--batch", type=int, default=8)
    one.set_defaults(run=learn)
    one = todo.add_parser("trace")
    one.add_argument("tracer")
    one.add_argument("crops", nargs="+")
    one.set_defaults(run=trace)
    one = todo.add_parser("people")
    one.add_argument("tracer")
    one.add_argument("labels")
    one.add_argument("photos")
    one.add_argument("out")
    one.add_argument("--count", type=int, default=20000)
    one.add_argument("--jobs", type=int, default=5)
    one.set_defaults(run=people)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
