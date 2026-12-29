#!/usr/bin/env python3
"""The network that reads a photo's lines, its chin's dimple and its eyes' make-up: face_models/face_lines.onnx (PhotoLines, PhotoMakeup).

    python lines_read.py targets <people.npz> <labels.npz> <ours.npz> <adults_lm.npz> <targets.npz>
    python lines_read.py crops <labels.npz> <FFHQ dir> <targets.npz> <faces.npy>
    python lines_read.py chins <labels.npz> <FFHQ dir> <chins.npz>
    T=~/datasets/ffhq/.torch/bin/python
    $T lines_read.py learn-lines <targets.npz> <faces.npy> <mobilenet_v3_large_v2.pth> <lines.pt>
    $T lines_read.py learn-chins <chins.npz> <mobilenet_v3_large_v2.pth> <chin.pt>
    PYTHONPATH=~/datasets/ffhq/.onnx/lib/python3.12/site-packages $T lines_read.py export <lines.pt> <chin.pt> <eyes.pt> \
        <out.onnx>
    python lines_read.py check <out.onnx>                                                       # (a Python that has onnxruntime)

What a photo's lines are told by is what lines_law.py told of 16,000 photos: how deep each zone's would have to be drawn on our heads to
look as marked. Two things are asked of the network that the measure cannot give. What the lines would be AT REST: a smile digs crow's feet
and the folds beside the mouth twice as deep, raised brows the forehead's, and our drawing deepens them again when our people smile; so what
each expression adds, told by all the photos together, is taken off what it learns (targets). And a reading of any photo: it is taught on
photos spoilt as people's are -- small, soft, noisy, lit from a side -- where, seeing nothing, it falls back on who the face looks to be.

The dimple is told by eye on the chins of 1 450 of those photos (chins_told.json: p a pit, y a forked groove, g a groove, l a notch low down,
? a faint one, 0 none); how deep and how high it is, by what it darkens there (cleft_measure.py), on theirs as on ours. The make-up of the eyes is makeup_read.py's.

FFHQ is CC BY-NC-SA 4.0; so is what is learnt on it.
"""
import argparse
import json
import os
import sys
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

ZONES = 8
SHAPES = {"smile": ("mouthSmileLeft", "mouthSmileRight"), "squint": ("eyeSquintLeft", "eyeSquintRight"), "up": ("browInnerUp",),
          "outer up": ("browOuterUpLeft", "browOuterUpRight"), "down": ("browDownLeft", "browDownRight"), "open": ("jawOpen",),
          "stretch": ("mouthStretchLeft", "mouthStretchRight")}
# A face at rest: how high those are on the faces that smile the least (their median).
AT_REST = (0.02, 0.36, 0.03, 0.02, 0.05, 0.01, 0.01)
LEAST_BARE, BEARDED = 0.45, 0.35
OTHERS = 4000
# What the chin's network gives: whether there is a dimple, which of three kinds, how low, how deep.
CHIN_TOLD = 6
ODDS = (0.35, 0.5, 0.65)


def expressions(scores, ids):
    """How much of each of SHAPES a photo's face shows, and whether that is known."""
    row = {os.path.splitext(os.path.basename(str(one)))[0]: k for k, one in enumerate(scores["paths"])}
    names = [str(one) for one in scores["blendshape_names"]]
    at = np.array([row.get(str(one), -1) for one in ids])
    seen = np.stack([scores["scores"][:, [names.index(one) for one in of]].mean(1) for of in SHAPES.values()], 1)[at]
    seen[at < 0] = np.nan
    return seen, at >= 0


def bent(shown):
    """What the depth of a line may go by: each expression, and the square of it (the first smile digs more than the last)."""
    off = shown - np.array(AT_REST)
    return np.c_[off, np.sign(off) * off ** 2]


def targets(args):
    from scipy.optimize import minimize
    from scipy.stats import norm

    import lines_law as law

    people, labels, ours = np.load(args.people), np.load(args.labels, allow_pickle=True), np.load(args.ours)
    index, table, bare = people["index"], people["v"], people["bare"]
    y = labels["y"][index]
    groups = labels["groups"][index] / labels["groups"][index].sum(1, keepdims=True)
    shown, known = expressions(np.load(args.scores, allow_pickle=True), labels["ids"][index])
    years, man, bearded = y[:, 1], (y[:, 0] > 0.5).astype(float), np.maximum(y[:, 10], y[:, 11]) > BEARDED
    old = np.clip((years - 22.0) / 48.0, 0.0, 1.0)
    who = np.c_[np.ones(len(index)), old, old ** 2, np.sqrt(old), man, man * old, man * old ** 2, groups[:, 1:]]
    moved = bent(np.where(known[:, None], shown, np.array(AT_REST)))
    depth, least, most = (np.full((len(index), ZONES), np.nan) for _ in range(3))
    print("what each expression adds (ln) at its highest tenth: " + ", ".join(SHAPES))
    tops = np.nanquantile(shown[known], 0.9, axis=0)
    for k, name in enumerate(law.NAMES):
        zone, wide = law.READ[k]
        by_depth = law.curve(np.log(ours["d"][:, law.DRAWN[k]]), law.ink(ours["v"], zone, wide))
        seen = law.ink(table, zone, wide)
        use = known.copy()
        if k == 0:
            use &= bare > LEAST_BARE
            seen = seen / np.maximum(bare, LEAST_BARE)
        if k >= 4:
            use &= ~bearded
        told, below, above, _ = law.told(seen, by_depth)
        x = np.c_[who, moved][use]
        t, lo, hi = told[use], below[use], above[use]
        ridge = np.r_[np.full(who.shape[1], 1e-3), np.full(moved.shape[1], 3.0)]

        def off(p):
            deviation = np.exp(p[-1])
            z = (t - x @ p[:-1]) / deviation
            low, high = np.exp(norm.logpdf(z) - norm.logcdf(z)), np.exp(norm.logpdf(z) - norm.logsf(z))
            value = -np.where(lo, norm.logcdf(z), np.where(hi, norm.logsf(z), norm.logpdf(z) - p[-1])).sum()
            slope = np.where(lo, low, np.where(hi, -high, -z)) / deviation  # (of the value, by the mean)
            by_spread = np.where(lo, low * z, np.where(hi, -high * z, 1.0 - z * z)).sum()
            return value + (ridge * p[:-1] ** 2).sum(), np.r_[x.T @ slope + 2.0 * ridge * p[:-1], by_spread]

        fit = minimize(off, np.r_[-2.0, np.zeros(x.shape[1] - 1), 0.0], jac=True, method="L-BFGS-B", options={"maxiter": 400}).x
        adds = moved @ fit[who.shape[1]:-1]
        clear = told - adds
        depth[use, k] = clear[use]
        least[use & below, k] = clear[use & below]  # no deeper than that
        most[use & above, k] = clear[use & above]  # no less deep
        each = [bent(np.where(np.arange(len(tops)) == j, tops, np.array(AT_REST))[None])[0] @ fit[who.shape[1]:-1] for j in range(len(tops))]
        print("   %-15s" % name + " ".join("%+.2f" % one for one in each) + "   seen on %.0f %%, spread %.2f" % (100 * (~lo).mean(), np.exp(fit[-1])))
    np.savez(args.out, index=index, depth=depth, no_more=least, no_less=most, who=who, bare=bare, bearded=bearded, shown=shown)


def upright(job):
    """A photo's face laid upright (lines_stats.laid), bytes, RGB."""
    import cv2

    import lines_stats

    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return np.zeros((lines_stats.HIGH, lines_stats.CROP_WIDE, 3), np.uint8)
    return lines_stats.laid(picture, points * (picture.shape[1], picture.shape[0]))[0][:, :, ::-1]


def crops(args):
    labels, index = np.load(args.labels, allow_pickle=True), np.load(args.targets)["index"]
    names, points = labels["ids"][index], labels["points"][index][:, :, :2].copy()
    jobs = [(os.path.join(args.photos, "%05d" % (int(name) // 1000 * 1000), "%s.png" % name), at) for name, at in zip(names, points)]
    del labels
    faces, begun = None, time.time()
    with ProcessPoolExecutor(args.jobs) as pool:
        for at in range(0, len(jobs), 256):
            some = np.stack(list(pool.map(upright, jobs[at:at + 256], chunksize=8)))
            if faces is None:
                faces = np.lib.format.open_memmap(args.out, "w+", np.uint8, (len(jobs), *some.shape[1:]))
            faces[at:at + len(some)] = some
            if at // 256 % 8 == 7 or at + len(some) == len(jobs):
                faces.flush()
                print("%d of %d, %.0f s" % (at + len(some), len(jobs), time.time() - begun), flush=True)


def chin(job):
    """The chin of a photo, upright, and how dark a dimple is there (cleft_measure.dip), of its kind told by eye."""
    import cv2

    import cleft_measure

    path, points = job
    picture = cv2.imread(path)
    if picture is None:
        return None
    crop = cleft_measure.chin(picture, points * (picture.shape[1], picture.shape[0]))
    return crop, cleft_measure.dip(crop)


def chins(args):
    """The chins told by eye, and as many again as OTHERS that nobody looked at: one in fifty of those has a dimple."""
    labels = np.load(args.labels, allow_pickle=True)
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "chins_told.json"), encoding="utf-8") as told:
        kinds = {one: kind for kind, some in json.load(told).items() for one in some.split()}
    ids, y, p = labels["ids"], labels["y"], labels["points"][:, :, :2]
    turned = np.abs((p[:, 1, 0] - p[:, 234, 0]) / np.maximum(p[:, 454, 0] - p[:, 234, 0], 1e-3) - 0.5)
    free = [k for k in np.nonzero((y[:, 1] >= 17) & (y[:, 17] < 1.5) & (turned < 0.13) & (y[:, 11] < BEARDED))[0] if str(ids[k]) not in kinds]
    some = np.random.default_rng(5).choice(free, OTHERS, replace=False)
    who = [(k, kinds[str(one)]) for k, one in enumerate(ids) if str(one) in kinds] + [(k, "-") for k in some]
    jobs = [(os.path.join(args.photos, "%05d" % (int(ids[k]) // 1000 * 1000), "%s.png" % ids[k]), p[k].copy()) for k, _ in who]
    with ProcessPoolExecutor(args.jobs) as pool:
        got = list(pool.map(chin, jobs, chunksize=16))
    kept = [k for k, one in enumerate(got) if one is not None]
    np.savez(args.out, img=np.stack([got[k][0] for k in kept]), dip=np.array([got[k][1] for k in kept]), kind=np.array([who[k][1] for k in kept]),
             index=np.array([who[k][0] for k in kept]))
    print(len(kept), "chins")


def lines_network(weights=None):
    """Upright faces (n x 3 x 608 x 480, 0..1) -> how deep each zone's lines are (ln), at rest, then how far off that may be (ln of the
    deviation): of a blurred or a dim photo, further."""
    import torch
    import torch.nn.functional as F
    import torchvision
    from torch import nn

    class Lines(nn.Module):
        def __init__(self):
            super().__init__()
            net = torchvision.models.mobilenet_v3_large()
            if weights:
                net.load_state_dict(torch.load(weights, map_location="cpu", weights_only=True))
            self.near, self.far = net.features[:13], net.features[13:]
            self.join = nn.Sequential(nn.Conv2d(112 + 960, 224, 1, bias=False), nn.BatchNorm2d(224), nn.Hardswish(),
                                      nn.Conv2d(224, 224, 3, padding=1, groups=224, bias=False), nn.BatchNorm2d(224), nn.Hardswish())
            self.where = nn.Conv2d(224, ZONES, 1)  # which part of the face each zone is read on
            self.who = nn.Sequential(nn.Linear(960, 96), nn.Hardswish(), nn.Dropout(0.2))
            self.told = nn.Parameter(torch.zeros(ZONES, 224 + 96))
            self.doubt = nn.Parameter(torch.zeros(ZONES, 224 + 96))
            self.usual = nn.Parameter(torch.zeros(ZONES))
            self.spread = nn.Parameter(torch.zeros(ZONES))

        def forward(self, x):
            light = x[:, :, 160:480, 120:360].mean((1, 2, 3), keepdim=True).clamp(min=0.03)
            x = (x * 0.45 / light).clamp(0, 1.4)
            x = (x - x.new_tensor((0.485, 0.456, 0.406))[:, None, None]) / x.new_tensor((0.229, 0.224, 0.225))[:, None, None]
            near = self.near(x)
            far = self.far(near)
            seen = self.join(torch.cat([near, F.interpolate(far, size=(38, 30), mode="bilinear", align_corners=False)], 1))
            place = self.where(seen).flatten(2).softmax(2)
            each = torch.matmul(place, seen.flatten(2).transpose(1, 2))  # n x zones x 224
            each = torch.cat([each, self.who(far.mean((2, 3)))[:, None].expand(-1, ZONES, -1)], 2)
            return torch.cat([self.usual + (each * self.told).sum(2), self.spread + 1.2 * torch.tanh((each * self.doubt).sum(2))], 1)

    return Lines()


def unlikely(told, spread, depth, no_more, no_less):
    """How unlikely a depth is (its -ln, a face's mean), where it is only known to be no more or no less than so much as well."""
    import torch

    use = torch.isfinite(depth)
    z = (torch.where(use, depth, told.detach()) - told) / spread.exp()
    value = torch.where(no_more, torch.special.log_ndtr(z), torch.where(no_less, torch.special.log_ndtr(-z), -0.5 * z * z - spread))
    return -((value * use).sum(0) / use.sum(0).clamp(min=1)).mean()


def learn_lines(args):
    import torch
    from torch import nn

    from lines_train import spoilt

    torch.manual_seed(1)
    rng = np.random.default_rng(1)
    told, faces = np.load(args.targets), np.load(args.faces, mmap_mode="r")
    depth, no_more, no_less, who = told["depth"], np.isfinite(told["no_more"]), np.isfinite(told["no_less"]), told["who"]
    some = np.isfinite(depth).any(1)
    held = np.arange(len(depth)) % 12 == 5
    taught, kept = np.nonzero(some & ~held)[0], np.nonzero(some & held)[0]
    usual = np.nanmedian(depth, 0)
    # What who somebody is tells by itself, for what the photo adds to it.
    law = np.stack([who @ np.linalg.lstsq(who[u], depth[u, k], rcond=None)[0] for k in range(ZONES)
                    for u in (np.isfinite(depth[:, k]) & ~held,)], 1)
    net = lines_network(args.weights).cuda()
    with torch.no_grad():
        net.usual.copy_(torch.from_numpy(usual).float())
    mean = lines_network().cuda().eval()
    mean.load_state_dict(net.state_dict())
    old = [p for name, p in net.named_parameters() if name.startswith(("near", "far"))]
    new = [p for name, p in net.named_parameters() if not name.startswith(("near", "far"))]
    steps = len(taught) // args.batch
    optimiser = torch.optim.AdamW([{"params": old, "lr": 1.0}, {"params": new, "lr": 4.0}], lr=1.0, weight_decay=0.02)
    rate = torch.optim.lr_scheduler.LambdaLR(optimiser, lambda k: 1e-6 + 3e-4 * min(1, k / 400) * 0.5 * (
        1 + np.cos(np.pi * min(1, k / (steps * args.passes)))))
    scaler, done, begun = torch.amp.GradScaler("cuda"), 0, time.time()
    pool = __import__("concurrent.futures", fromlist=["ThreadPoolExecutor"]).ThreadPoolExecutor(4)

    def pictures(rows):
        return torch.from_numpy(np.stack([faces[k] for k in rows])).pin_memory()

    def judged(name, spoil):
        torch.manual_seed(9)
        read = []
        with torch.no_grad(), torch.autocast("cuda", torch.float16):
            for i in range(0, len(kept), args.batch):
                x = pictures(kept[i:i + args.batch]).cuda().permute(0, 3, 1, 2).float() / 255.0
                if spoil:
                    x = spoilt(x, x[:, 0])[0]
                read.append(((mean(x).float() + mean(x.flip(3)).float()) / 2).cpu().numpy())
        read, doubt = np.split(np.concatenate(read), 2, 1)
        rows, off = [], []
        for k in range(ZONES):
            u = np.isfinite(depth[kept, k]) & ~no_more[kept, k] & ~no_less[kept, k]
            a, b, c = read[u, k], depth[kept][u, k], law[kept][u, k]
            rows.append("%.2f/%.2f" % (np.corrcoef(a, b)[0, 1], np.corrcoef(a - c, b - c)[0, 1]))
            off.append("%.2f(%.2f)" % (np.std(a - b), np.exp(doubt[u, k]).mean()))
        print("   %-8s goes with what was measured by (and with who it is taken out): %s; off by, and says it is: %s" % (
            name, " ".join(rows), " ".join(off)), flush=True)

    for turn in range(args.passes):
        net.train()
        order, total = rng.permutation(taught), 0.0
        batches = [np.sort(order[i * args.batch:(i + 1) * args.batch]) for i in range(steps)]
        ahead = [pool.submit(pictures, rows) for rows in batches[:6]]
        for i, rows in enumerate(batches):
            if i + 6 < steps:
                ahead.append(pool.submit(pictures, batches[i + 6]))
            x = ahead.pop(0).result().cuda(non_blocking=True).permute(0, 3, 1, 2).float() / 255.0
            x = spoilt(x, x[:, 0])[0]
            with torch.autocast("cuda", torch.float16):
                out = net(x)
            told_now, doubt_now = out.float().chunk(2, 1)
            if done < steps * args.passes * 0.15:  # (first what it sees, then how surely)
                doubt_now = net.spread.expand_as(doubt_now)
            loss = unlikely(told_now, doubt_now, torch.from_numpy(depth[rows]).float().cuda(), torch.from_numpy(no_more[rows]).cuda(),
                            torch.from_numpy(no_less[rows]).cuda())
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
                for was, now in zip(mean.state_dict().values(), net.state_dict().values()):
                    if was.is_floating_point():
                        was.lerp_(now, 1 - min(0.998, (1 + done) / (10 + done)))
                    else:
                        was.copy_(now)
        print("pass %d: %.3f, %.0f s" % (turn + 1, total / steps, time.time() - begun), flush=True)
        if turn % 2 == 1 or turn == args.passes - 1:
            judged("as taken", False)
            judged("spoilt", True)
            torch.save({"net": mean.state_dict()}, args.out)


def chin_network(weights=None):
    """Upright chins (n x 3 x 144 x 160, 0..1) -> whether each has a dimple and which of cleft_measure.KINDS (logits), how far under the
    middle of its landmarks (cm), and how deep Chin_ChinCleft would have to be to show as much."""
    import torch
    import torch.nn.functional as F
    import torchvision
    from torch import nn

    class Chin(nn.Module):
        def __init__(self):
            super().__init__()
            net = torchvision.models.mobilenet_v3_large()
            if weights:
                net.load_state_dict(torch.load(weights, map_location="cpu", weights_only=True))
            self.seen = net.features
            self.told = nn.Sequential(nn.Linear(960, 256), nn.Hardswish(), nn.Dropout(0.3), nn.Linear(256, CHIN_TOLD))

        def forward(self, x):
            light = x[:, :, 20:120, 30:130].mean((1, 2, 3), keepdim=True).clamp(min=0.05)
            x = F.interpolate((x * 0.55 / light).clamp(0, 1), size=(256, 288), mode="bilinear", align_corners=False)
            x = (x - x.new_tensor((0.485, 0.456, 0.406))[:, None, None]) / x.new_tensor((0.229, 0.224, 0.225))[:, None, None]
            return self.told(self.seen(x).mean((2, 3)))

    return Chin()


def moved(x, down):
    """Chins (n x 3 x h x w, 0..1) as other cameras would have them and a little askew, and how far down their dimples then are (cm)."""
    import torch
    import torch.nn.functional as F

    from cleft_measure import MIDDLE, PX

    n, high, wide = len(x), x.shape[2], x.shape[3]
    some = lambda: torch.rand(n, device=x.device)  # noqa: E731
    turn, larger, right, under = (some() - 0.5) * 0.28, 1 + (some() - 0.5) * 0.3, (some() - 0.5) * 0.16, (some() - 0.5) * 0.16
    way, tall = torch.where(some() < 0.5, -1.0, 1.0), high / wide
    c, s = turn.cos() / larger, turn.sin() / larger
    at = torch.stack([torch.stack([way * c, -s * tall, right], 1), torch.stack([way * s / tall, c, under], 1)], 1)
    x = F.grid_sample(x, F.affine_grid(at, x.shape, align_corners=False), padding_mode="reflection", align_corners=False)
    # A dimple is in the middle, across, and so far under MIDDLE: where the turned picture has that place.
    was = torch.stack([-right, 2.0 * (MIDDLE + down * 10.0 * PX / high) - 1.0 - under], 1)
    told = torch.linalg.solve(at[:, :, :2], was[:, :, None])[:, 1, 0]
    x = x ** (1 + (torch.rand(n, 1, 1, 1, device=x.device) - 0.5) * 0.6) * (1 + (torch.rand(n, 3, 1, 1, device=x.device) - 0.5) * 0.3)
    for k in range(n):
        luck = torch.rand(1).item()
        if luck < 0.3:  # small, or out of focus
            small = F.interpolate(x[k:k + 1], scale_factor=1 / (1.3 + 2.2 * torch.rand(1).item()), mode="area")
            x[k:k + 1] = F.interpolate(small, size=(high, wide), mode="bilinear", align_corners=False)
        if 0.2 < luck < 0.55:
            x[k] += torch.randn_like(x[k]) * (0.01 + 0.06 * torch.rand(1).item())
    return x.clamp(0, 1), ((told + 1.0) / 2.0 - MIDDLE) * high / (10.0 * PX)


def learn_chins(args):
    import torch
    import torch.nn.functional as F

    import cleft_measure

    torch.backends.cudnn.benchmark = True
    told = np.load(args.chins)
    x, kinds, dips = torch.from_numpy(told["img"][:, :, :, ::-1].copy()), told["kind"].astype(str), told["dip"]
    kind = np.array([cleft_measure.OF_LETTER.get(k, -1) for k in kinds])
    # A plain dimple, none, and between the two the faint ones, which count little; one in fifty of those nobody looked at has one.
    there = np.select([kind >= 0, kinds == "?"], [1.0, 0.5], 0.0)
    counts = np.select([kinds == "?", kinds == "-"], [0.35, 0.5], 1.0)
    deep = np.where(kind >= 0, cleft_measure.depth(dips[:, 0], np.maximum(kind, 0)), 0.0)
    down = np.where(kind >= 0, dips[:, 1] / 10.0, 0.0)
    pools = [np.nonzero(kind >= 0)[0], np.nonzero(kinds == "0")[0], np.nonzero(kinds == "?")[0], np.nonzero(kinds == "-")[0]]

    def learnt(rows, seed):
        """The network, taught on the chins [rows] (True for each that may be shown)."""
        torch.manual_seed(seed)
        rng, net = np.random.default_rng(seed), chin_network(args.weights).cuda()
        optimiser = torch.optim.AdamW(net.parameters(), 3e-4, weight_decay=0.02)
        rate = torch.optim.lr_scheduler.OneCycleLR(optimiser, 1e-3, total_steps=args.steps, pct_start=0.2)
        scaler, mine = torch.amp.GradScaler("cuda"), [some[rows[some]] for some in pools]
        for _ in range(args.steps):
            k = np.concatenate([rng.choice(some, many) for some, many in zip(mine, (16, 18, 6, 12))])
            at = lambda values, kind_of=torch.float32: torch.from_numpy(values[k]).to("cuda", kind_of)  # noqa: E731
            shown, low = moved(x[k].cuda().permute(0, 3, 1, 2).float() / 255.0, at(down))
            with torch.autocast("cuda", torch.float16):
                out = net(shown)
            out, plain = out.float(), at(kind, torch.int64)
            has = plain >= 0
            loss = (F.binary_cross_entropy_with_logits(out[:, 0], at(there), reduction="none") * at(counts)).mean()
            loss = loss + 0.15 * F.cross_entropy(out[has, 1:4], plain[has], label_smoothing=0.1)
            loss = loss + 0.4 * F.smooth_l1_loss(out[has, 4], low[has], beta=0.2) + 0.3 * F.smooth_l1_loss(out[has, 5], at(deep)[has], beta=0.2)
            optimiser.zero_grad(set_to_none=True)
            scaler.scale(loss).backward()
            scaler.step(optimiser)
            scaler.update()
            rate.step()
        return net.eval()

    def reading(net, pictures):
        with torch.no_grad(), torch.autocast("cuda", torch.float16):
            both = [torch.cat([net(way(pictures[i:i + 96].cuda().permute(0, 3, 1, 2).float() / 255.0)).float() for i in range(0, len(pictures), 96)])
                    for way in (lambda v: v, lambda v: v.flip(3))]
        return ((both[0] + both[1]) / 2).cpu().numpy()

    looked = np.isin(kinds, ("0", "?")) | (kind >= 0)
    fold = np.random.default_rng(1).permutation(len(kinds)) % 4
    out = np.zeros((len(kinds), CHIN_TOLD), np.float32)
    for f in range(4):
        held = looked & (fold == f)
        out[held] = reading(learnt(~held, f), x[torch.from_numpy(np.nonzero(held)[0])])
    odds, plain, none = 1.0 / (1.0 + np.exp(-out[:, 0])), kind >= 0, kinds == "0"
    ranks = np.argsort(np.argsort(odds[plain | none]))[plain[plain | none]]
    clear = (ranks.sum() - plain.sum() * (plain.sum() - 1) / 2) / (plain.sum() * none.sum())
    print("%d plain dimples, %d chins with none, never shown: told apart %.3f; over %s: found %s, of those with none %s, of the faint %s" % (
        plain.sum(), none.sum(), clear, " ".join("%.2f" % at for at in ODDS), *(" ".join("%3.0f %%" % (100 * (odds[some] > at).mean()) for at in ODDS)
                                                                             for some in (plain, none, kinds == "?"))))
    print("their kind right %.0f %%; how low, off by %.1f mm of %.1f, goes with it by %.2f; how deep, off by %.2f of %.2f, by %.2f" % (
        100 * (out[plain, 1:4].argmax(1) == kind[plain]).mean(), 10 * np.std(out[plain, 4] - down[plain]), 10 * np.std(down[plain]),
        np.corrcoef(out[plain, 4], down[plain])[0, 1], np.std(out[plain, 5] - deep[plain]), np.std(deep[plain]),
        np.corrcoef(out[plain, 5], deep[plain])[0, 1]), flush=True)
    np.savez(os.path.splitext(args.out)[0] + "_held.npz", out=out, looked=looked, kinds=kinds, index=told["index"])
    net = learnt(np.ones(len(kinds), bool), 9)
    torch.save({"net": net.state_dict()}, args.out)


def export(args):
    """The networks in one file, as FaceDetectNative.Lines takes it, and what PyTorch reads on two pictures beside it, for check()."""
    import torch

    import makeup_read
    from cleft_measure import HIGH, WIDE
    from look_export import in_bytes
    from lines_stats import CROP_WIDE
    from lines_stats import HIGH as FACE_HIGH

    class All(torch.nn.Module):
        def __init__(self, face, chin, eyes):
            super().__init__()
            self.of_face, self.of_chin, self.of_eyes = face, chin, eyes

        def forward(self, face, chin, eyes):
            return self.of_face(face), self.of_chin(chin), self.of_eyes(eyes)

    nets = lines_network(), chin_network(), makeup_read.network()
    for net, path in zip(nets, (args.lines, args.chin, args.eyes)):
        net.load_state_dict(torch.load(path, map_location="cpu", weights_only=True)["net"])
    whole, luck = All(*nets).eval(), torch.Generator().manual_seed(1)
    shown = [torch.rand(2, 3, high, wide, generator=luck)
             for high, wide in ((FACE_HIGH, CROP_WIDE), (HIGH, WIDE), (makeup_read.HIGH, makeup_read.WIDE))]
    takes, gives = ["face", "chin", "eyes"], ["lines", "chin_told", "eyes_told"]
    torch.onnx.export(whole, tuple(shown), args.out, input_names=takes, output_names=gives, opset_version=17, dynamo=False)
    in_bytes(args.out)
    with torch.no_grad():
        read = whole(*shown)
    np.savez(args.out + ".check.npz", **{name: one.numpy() for name, one in zip(takes + gives, [*shown, *read])})
    print(args.out, os.path.getsize(args.out) // 1024, "KB")


def check(args):
    """How far ONNX Runtime is from PyTorch."""
    import onnxruntime

    z = np.load(args.out + ".check.npz")
    net, begun = onnxruntime.InferenceSession(args.out, providers=["CPUExecutionProvider"]), time.time()
    read = dict(zip([one.name for one in net.get_outputs()], net.run(None, {one.name: z[one.name] for one in net.get_inputs()})))
    print({name: "furthest from PyTorch %.4f" % np.abs(read[name] - z[name]).max() for name in read}, "%.2f s" % (time.time() - begun))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    todo = parser.add_subparsers(required=True)
    one = todo.add_parser("targets")
    for name in ("people", "labels", "ours", "scores", "out"):
        one.add_argument(name)
    one.set_defaults(run=targets)
    one = todo.add_parser("crops")
    for name in ("labels", "photos", "targets", "out"):
        one.add_argument(name)
    one.add_argument("--jobs", type=int, default=5)
    one.set_defaults(run=crops)
    one = todo.add_parser("chins")
    for name in ("labels", "photos", "out"):
        one.add_argument(name)
    one.add_argument("--jobs", type=int, default=5)
    one.set_defaults(run=chins)
    one = todo.add_parser("learn-lines")
    for name in ("targets", "faces", "weights", "out"):
        one.add_argument(name)
    one.add_argument("--passes", type=int, default=10)
    one.add_argument("--batch", type=int, default=12)
    one.set_defaults(run=learn_lines)
    one = todo.add_parser("learn-chins")
    for name in ("chins", "weights", "out"):
        one.add_argument(name)
    one.add_argument("--steps", type=int, default=480)
    one.set_defaults(run=learn_chins)
    one = todo.add_parser("export")
    for name in ("lines", "chin", "eyes", "out"):
        one.add_argument(name)
    one.set_defaults(run=export)
    one = todo.add_parser("check")
    one.add_argument("out")
    one.set_defaults(run=check)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    main()
