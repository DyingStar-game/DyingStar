#!/usr/bin/env python3
"""The network that reads the make-up of a woman's eyes: the third of face_lines.onnx (lines_read.py exports them; PhotoMakeup wears it).

    python makeup_read.py crops <labels.npz> <FFHQ dir> <eyes.npz>
    python makeup_read.py sheet <eyes.npz> <read.npz> <out dir>                                # (those to tell by eye next)
    T=~/datasets/ffhq/.torch/bin/python
    $T makeup_read.py learn <eyes.npz> <mobilenet_v3_large_v2.pth> <eyes.pt> [--told eyes_told.json]
    python makeup_read.py law <eyes_read.npz> <labels.npz> <FFHQ dir>                          # PhotoMakeup's constants, printed

A line drawn along the lashes is told from bare lashes by neither how dark they are nor how wide: on photos a bare eye's are as black, and
two millimetres of them. So the pair of eyes is shown to a network. It learns first what made-up eyes look like, on thousands of women
of whom FFHQ's features only say whether they are; then how, on those told by eye (eyes_told.json: the line along the upper lashes, that
under the eye, how much shadow, of which colour).

FFHQ is CC BY-NC-SA 4.0; so is what is learnt on it.
"""
import argparse
import json
import os
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

# The pair of eyes, upright: so many pixels a millimetre (of a face whose eyes are APART mm apart), so far up and down from their line.
PX, APART, SIDE, UP, DOWN = 3.0, 64.0, 64.0, 27.0, 17.0
WIDE, HIGH = round(2 * SIDE * PX), round((UP + DOWN) * PX)
IRIS = (468, 473)
MADE_UP, BARE, MEN = 6000, 4000, 1500
# The colours a shadow is told by, in the order of CharacterAppearance.SHADOW_TINTS where there is one: taupe, brown, charcoal, plum, copper
# or gold, rose, blue, green, and a light one (w), which only shines.
COLOURS = "tnkvgrbew"
# What the network gives: the odds of make-up; the line along the upper lashes (0 none, 1 thin, 2 full, 3 going on past the eye), that under
# the eye (0 .. 2) and the shadow (0 .. 3), each by its steps' odds; the colour's.
STEPS = (3, 2, 3)
TOLD = 1 + sum(STEPS) + len(COLOURS)


def eyes(picture, points):
    """The pair of eyes of [picture] at [points] (landmarks, pixels), upright: HIGH x WIDE x 3."""
    import cv2

    a, b = points[IRIS[0]], points[IRIS[1]]
    across, scale = b - a, PX * APART / max(np.linalg.norm(b - a), 1.0)
    c, s = across / np.linalg.norm(across)
    turn = scale * np.array([[c, s], [-s, c]])
    middle = (a + b) / 2
    at = np.c_[turn, np.array([SIDE, UP]) * PX - turn @ middle]
    if scale < 1.0:  # (smaller: each pixel the mean of those it stands for)
        wide = 0.5 / scale
        picture = cv2.GaussianBlur(picture, (0, 0), wide * 0.7)
    return cv2.warpAffine(picture, at, (WIDE, HIGH), flags=cv2.INTER_LINEAR if scale < 1.0 else cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)


def of_photo(job):
    import cv2

    path, points = job
    picture = cv2.imread(path)
    return None if picture is None else eyes(picture, points * (picture.shape[1], picture.shape[0]))


def crops(args):
    labels = np.load(args.labels, allow_pickle=True)
    ids, y, points = labels["ids"], labels["y"], labels["points"][:, :, :2]
    turned = np.abs((points[:, 1, 0] - points[:, 234, 0]) / np.maximum(points[:, 454, 0] - points[:, 234, 0], 1e-3) - 0.5)
    fine = (y[:, 1] >= 17) & (y[:, 17] < 1.5) & (turned < 0.16) & (y[:, 16] < 0.5)
    rng = np.random.default_rng(3)
    told = told_by_eye(args.told)
    first = [k for k, one in enumerate(ids) if str(one) in told]
    pools = ((fine & (y[:, 0] < 0.5) & (y[:, 14] > 0.5), MADE_UP), (fine & (y[:, 0] < 0.5) & (y[:, 14] < 0.5), BARE),
             (fine & (y[:, 0] > 0.5) & (y[:, 14] < 0.5), MEN))
    who = np.unique(np.concatenate([first] + [rng.permutation(np.nonzero(some)[0])[:many] for some, many in pools]).astype(int))
    jobs = [(os.path.join(args.photos, "%05d" % (int(ids[k]) // 1000 * 1000), "%s.png" % ids[k]), points[k].copy()) for k in who]
    male, worn, years = y[who, 0], y[who, 14], y[who, 1]
    names = np.array([str(ids[k]) for k in who])
    del labels, points
    out, begun = np.zeros((len(jobs), HIGH, WIDE, 3), np.uint8), time.time()
    there = np.zeros(len(jobs), bool)
    with ProcessPoolExecutor(args.jobs) as pool:
        for k, one in enumerate(pool.map(of_photo, jobs, chunksize=16)):
            if one is not None:
                out[k], there[k] = one, True
    np.savez(args.out, img=out[there], id=names[there], male=male[there], worn=worn[there], years=years[there])
    print("%d pairs of eyes, %.0f s" % (there.sum(), time.time() - begun))


def told_by_eye(path):
    """{photo: (line, under, shadow, colour)} of eyes_told.json, whose lines are "<photo> <line><under><shadow><colour>"."""
    if not path or not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as file:
        return {one.split()[0]: one.split()[1] for one in json.load(file)["told"]}


def network(weights=None):
    """Pairs of eyes (n x 3 x HIGH x WIDE, 0..1) -> TOLD numbers each, all of them odds' logarithms but the colour's shares."""
    import torch
    import torch.nn.functional as F
    import torchvision
    from torch import nn

    class Eyes(nn.Module):
        def __init__(self):
            super().__init__()
            net = torchvision.models.mobilenet_v3_large()
            if weights:
                net.load_state_dict(torch.load(weights, map_location="cpu", weights_only=True))
            self.seen = net.features
            self.each = nn.Linear(960, 256)
            self.told = nn.Sequential(nn.Hardswish(), nn.Dropout(0.3), nn.Linear(512, TOLD))

        def forward(self, x):
            light = x.mean((1, 2, 3), keepdim=True).clamp(min=0.04)
            x = F.interpolate((x * 0.5 / light).clamp(0, 1.3), size=(224, 640), mode="bilinear", align_corners=False)
            x = (x - x.new_tensor((0.485, 0.456, 0.406))[:, None, None]) / x.new_tensor((0.229, 0.224, 0.225))[:, None, None]
            seen = self.each(self.seen(x).flatten(2).transpose(1, 2))  # n x places x 256
            return self.told(torch.cat([seen.mean(1), seen.amax(1)], 1))

    return Eyes()


def spoilt(x):
    """Pairs of eyes as other cameras would have them, a little askew."""
    import torch
    import torch.nn.functional as F

    n, high, wide = len(x), x.shape[2], x.shape[3]
    some = lambda: torch.rand(n, device=x.device)  # noqa: E731
    turn, larger = (some() - 0.5) * 0.16, 1 + (some() - 0.5) * 0.24
    way, tall = torch.where(some() < 0.5, -1.0, 1.0), high / wide
    c, s = turn.cos() / larger, turn.sin() / larger
    at = torch.stack([torch.stack([way * c, -s * tall, (some() - 0.5) * 0.08], 1), torch.stack([way * s / tall, c, (some() - 0.5) * 0.16], 1)], 1)
    x = F.grid_sample(x, F.affine_grid(at, x.shape, align_corners=False), padding_mode="reflection", align_corners=False)
    x = x ** (1 + (torch.rand(n, 1, 1, 1, device=x.device) - 0.5) * 0.6) * (1 + (torch.rand(n, 3, 1, 1, device=x.device) - 0.5) * 0.2)
    for k in range(n):
        luck = torch.rand(1).item()
        if luck < 0.35:  # small, or out of focus
            small = F.interpolate(x[k:k + 1], scale_factor=1 / (1.2 + 2.3 * torch.rand(1).item()), mode="area")
            x[k:k + 1] = F.interpolate(small, size=(high, wide), mode="bilinear", align_corners=False)
        if 0.25 < luck < 0.55:
            x[k] += torch.randn_like(x[k]) * (0.01 + 0.05 * torch.rand(1).item())
    return x.clamp(0, 1)


def steps_of(values):
    """How far each of several scales is climbed, as so many yes or no: at least 1, at least 2..."""
    return np.concatenate([[float(value >= at) for at in range(1, many + 1)] for value, many in zip(values, STEPS)])


def climbed(odds):
    """The steps (0 .. many, a fraction where it hesitates) each scale of a reading [odds] (n x TOLD, logarithms) is at."""
    share, at, out = 1 / (1 + np.exp(-odds)), 1, []
    for many in STEPS:
        out.append(share[:, at:at + many].sum(1))
        at += many
    return np.stack(out, 1)


def learn(args):
    import torch
    import torch.nn.functional as F

    torch.backends.cudnn.benchmark = True
    z = np.load(args.eyes)
    pictures, ids, worn = torch.from_numpy(z["img"][:, :, :, ::-1].copy()), z["id"].astype(str), z["worn"] > 0.5
    told = told_by_eye(args.told)
    mine = np.array([one in told for one in ids])
    marks = np.array([steps_of([int(v) for v in told[one][:3]]) if one in told else np.zeros(sum(STEPS)) for one in ids], np.float32)
    colour = np.array([COLOURS.find(told[one][3]) if one in told else -1 for one in ids])
    any_worn = marks.max(1) > 0

    def shown(rows, askew):
        x = pictures[torch.from_numpy(rows)].cuda(non_blocking=True).permute(0, 3, 1, 2).float() / 255.0
        return spoilt(x) if askew else x

    def reading(net, rows):
        with torch.no_grad(), torch.autocast("cuda", torch.float16):
            out = [(net(shown(rows[i:i + 64], False)).float() + net(shown(rows[i:i + 64], False).flip(3)).float()) / 2 for i in range(0, len(rows), 64)]
        return torch.cat(out).cpu().numpy()

    def taught(net, steps, weak, plain, rate, seed):
        """[net] taught on [weak] (whether they are made up) and, if any, on [plain] (what I told of them)."""
        rng = np.random.default_rng(seed)
        torch.manual_seed(seed)
        optimiser = torch.optim.AdamW(net.parameters(), rate / 3, weight_decay=0.02)
        turn = torch.optim.lr_scheduler.OneCycleLR(optimiser, rate, total_steps=steps, pct_start=0.2)
        scaler = torch.amp.GradScaler("cuda")
        pools = [weak[worn[weak]], weak[~worn[weak]]]
        # Those told: as many of each line as there are of the others, the rare ones no more than eight times their share.
        if len(plain):
            line = marks[plain, :3].sum(1).astype(int) * 4 + marks[plain, 5:].sum(1).astype(int)
            odds = 1.0 / np.maximum(np.bincount(line, minlength=16)[line], len(plain) / 60.0)
            odds /= odds.sum()
        net.train()
        for _ in range(steps):
            few = 8 if len(plain) else 20
            k = np.concatenate([rng.choice(some, few) for some in pools] + ([rng.choice(plain, 24, p=odds)] if len(plain) else []))
            with torch.autocast("cuda", torch.float16):
                out = net(shown(k, True))
            out = out.float()
            is_worn = np.where(mine[k], any_worn[k], worn[k]).astype(np.float32)
            loss = (F.binary_cross_entropy_with_logits(out[:, 0], torch.from_numpy(0.04 + 0.92 * is_worn).cuda(), reduction="none")
                    * torch.from_numpy(np.where(mine[k], 1.0, 0.6)).float().cuda()).mean()
            if len(plain):
                has = torch.from_numpy(mine[k]).cuda()
                loss = loss + F.binary_cross_entropy_with_logits(out[has, 1:1 + sum(STEPS)], torch.from_numpy(marks[k][mine[k]]).cuda() * 0.94 + 0.03)
                hue = colour[k] >= 0
                if hue.any():
                    loss = loss + 0.3 * F.cross_entropy(out[torch.from_numpy(hue).cuda(), 1 + sum(STEPS):], torch.from_numpy(colour[k][hue]).cuda(),
                                                        label_smoothing=0.1)
            optimiser.zero_grad(set_to_none=True)
            scaler.scale(loss).backward()
            scaler.step(optimiser)
            scaler.update()
            turn.step()
        return net.eval()

    begun = time.time()
    all_weak = np.nonzero(~mine)[0]
    held = all_weak[all_weak % 10 == 3]
    if args.start and os.path.exists(args.start):
        start = torch.load(args.start, map_location="cuda", weights_only=True)
    else:
        first = taught(network(args.weights).cuda(), args.first, all_weak[all_weak % 10 != 3], np.zeros(0, int), 1e-3, 1)
        odds = reading(first, held)[:, 0]
        right = 100 * ((odds > 0) == worn[held]).mean()
        print("made up or not, of %d never shown: right %.0f %%; %.0f s" % (len(held), right, time.time() - begun), flush=True)
        start = {name: value.clone() for name, value in first.state_dict().items()}
        if args.start:
            torch.save(start, args.start)

    def second(plain, seed):
        net = network().cuda()
        net.load_state_dict(start)
        return taught(net, args.second, all_weak, plain, 6e-4, seed)

    plain = np.nonzero(mine)[0]
    fold, out = np.random.default_rng(1).permutation(len(plain)) % 5, np.zeros((len(plain), TOLD), np.float32)
    for f in range(5 if len(plain) >= 40 else 0):
        out[fold == f] = reading(second(plain[fold != f], f), plain[fold == f])
    got, want = climbed(out), np.stack([marks[plain][:, :3].sum(1), marks[plain][:, 3:5].sum(1), marks[plain][:, 5:].sum(1)], 1)
    for k, name in enumerate(("line", "under", "shadow")):
        a, b = got[:, k], want[:, k]
        print("%-7s goes with what I told by %.2f, off by %.2f; none or some right %.0f %%, much or little %.0f %%; %s" % (
            name, np.corrcoef(a, b)[0, 1], np.abs(a - b).mean(), 100 * ((a > 0.5) == (b > 0.5)).mean(), 100 * ((a > 1.5) == (b > 1.5)).mean(),
            " ".join("%d:%.2f(%d)" % (at, a[b == at].mean(), (b == at).sum()) for at in range(4) if (b == at).any())))
    hue = colour[plain] >= 0
    if hue.any():
        print("colour right %.0f %% of %d" % (100 * (out[hue, 1 + sum(STEPS):].argmax(1) == colour[plain][hue]).mean(), hue.sum()))
    print("%.0f s" % (time.time() - begun), flush=True)
    net = second(plain, 9)
    torch.save({"net": net.state_dict()}, args.out)
    every = np.arange(len(ids))
    np.savez(os.path.splitext(args.out)[0] + "_read.npz", id=ids, out=reading(net, every), held=out, plain=plain)
    print("done, %.0f s" % (time.time() - begun), flush=True)


def sheet(args):
    """Those to tell by eye next: of every kind of reading as many, the doubtful ones first."""
    import cv2

    z, read = dict(np.load(args.eyes)), np.load(args.read)
    told, ids = told_by_eye(args.told), z["id"].astype(str)
    of = {one: k for k, one in enumerate(read["id"].astype(str))}
    free = np.array([k for k, one in enumerate(ids) if one not in told and z["male"][k] < 0.5 and one in of])
    out = read["out"][[of[ids[k]] for k in free]]
    line, under, shadow = climbed(out).T
    rng = np.random.default_rng(args.seed)
    kinds = [line < 0.4, (line >= 0.4) & (line < 1.2), (line >= 1.2) & (line < 2.2), line >= 2.2, under > 0.8, shadow > 1.8, (shadow > 0.8) & (line < 0.8)]
    shares = [0.24, 0.24, 0.16, 0.12, 0.1, 0.08, 0.06]
    some = []
    for one, share in zip(kinds, shares):
        left = [k for k in np.nonzero(one)[0] if k not in some]
        some += list(rng.permutation(left)[:round(share * args.many)])
    some = rng.permutation(some)
    names = []
    for page in range(0, len(some), args.rows * 4):
        cells = []
        for n, k in enumerate(some[page:page + args.rows * 4]):
            cell = cv2.resize(z["img"][free[k]], (480, 165), interpolation=cv2.INTER_CUBIC)
            cv2.rectangle(cell, (0, 0), (44, 20), (0, 0, 0), -1)
            cv2.putText(cell, "%d" % (page + n), (3, 15), 0, 0.5, (0, 255, 255), 1)
            cells.append(cell)
            names.append(ids[free[k]])
        while len(cells) % 4:
            cells.append(np.zeros_like(cells[0]))
        cv2.imwrite(os.path.join(args.out, "eyes%d_%d.jpg" % (args.seed, page // (args.rows * 4))),
                    np.vstack([np.hstack(cells[i:i + 4]) for i in range(0, len(cells), 4)]), [cv2.IMWRITE_JPEG_QUALITY, 90])
    with open(os.path.join(args.out, "eyes%d.txt" % args.seed), "w", encoding="utf-8") as file:
        file.write("\n".join(names) + "\n")
    print(len(names), "pairs")


def odds_of(out):
    """The steps' odds of the network's `out`, a step never likelier than the one before it: line, under, shadow."""
    odds = 1.0 / (1.0 + np.exp(-np.asarray(out, np.float64)[:, 1:1 + sum(STEPS)]))
    first = 0
    for many in STEPS:
        odds[:, first:first + many] = np.minimum.accumulate(odds[:, first:first + many], 1)
        first += many
    return np.split(odds, np.cumsum(STEPS)[:-1], 1)


# What drawing one step (across) for another (down) costs, by how it shows: a line on bare lashes the most, a thin one missed little.
LINE_COSTS = np.array([[0, 0.8, 3, 4], [0.6, 0, 1, 1.8], [2, 1, 0, 0.7], [2.5, 1.5, 0.6, 0]])
UNDER_COSTS = np.array([[0, 0.8, 2], [0.7, 0, 0.8], [1.6, 0.8, 0]])
# The steps of CharacterAppearance.eye_shadow that are as dark over bare lids as a light, a medium and a heavy shadow of the photos (0.49, 0.98 and
# 1.3 of the logarithm; ours by place, 2026-12-28).
SHADES = np.array([0, 2.2, 5.1, 7.0])


def law(args):
    """What PhotoMakeup goes by, from how the women told by eye were read by a network that was not shown them (`held`)."""
    import itertools

    import lids_measure

    read, told, z = np.load(args.read), told_by_eye(args.told), np.load(args.labels)
    names = read["id"].astype(str)[read["plain"]]
    line, under, shadow = odds_of(read["held"])
    eye = np.array([[int(step) for step in told[one][:3]] for one in names])
    drawn = lambda odds, over: np.cumprod(odds >= np.asarray(over), 1).sum(1)
    for what, odds, true, costs in (("LINE_FROM", line, eye[:, 0], LINE_COSTS), ("UNDER_FROM", under, eye[:, 1], UNDER_COSTS)):
        tries = itertools.product(np.arange(0.3, 0.8, 0.05), repeat=odds.shape[1])
        over = min(tries, key=lambda over: costs[true, drawn(odds, over)].mean())
        table = np.zeros_like(costs, int)
        np.add.at(table, (true, drawn(odds, over)), 1)
        print(what, np.round(over, 2), "told by eye (down), drawn (across):", table.tolist())
    much = shadow @ np.diff(SHADES)
    true = SHADES[eye[:, 2]]
    over = min(np.arange(0.3, 0.8, 0.05), key=lambda over: np.abs(np.where(shadow[:, 0] < over, 0, much) - true).mean())
    print("SHADOW_FROM %.2f" % over, "SHADOW_ADDS", np.diff(SHADES).round(1))
    # The colour: the lids' hue over bare ones', by lids_measure.py's law on those of these women who wear none.
    row = {one: k for k, one in enumerate(z["ids"].astype(str))}
    row = np.array([row[one] for one in names])
    points, groups = z["points"][row], z["groups"][row]  # (once: an .npz is read whole each time)
    jobs = [(os.path.join(args.photos, "%05d" % (int(one) // 1000 * 1000), one + ".png"), points[k]) for k, one in enumerate(names)]
    with ProcessPoolExecutor(args.jobs) as pool:
        seen = list(pool.map(lids_measure.of_photo, jobs, chunksize=8))
    lid, skin, white = (np.stack([one[k] for one in seen]) for k in range(3))
    light = np.log(np.maximum(skin @ [0.2126, 0.7152, 0.0722], 1e-4))
    lamp = np.nan_to_num(lids_measure.hues(white / skin) - np.nanmean(lids_measure.hues(white / skin), 0))
    by = np.c_[np.ones(len(light)), light - light.mean(), groups[:, list(lids_measure.EAST_ASIAN)].sum(1), groups[:, lids_measure.AFRICAN], lamp]
    hue, bare = lids_measure.hues(lid).mean(1), eye.sum(1) == 0
    ridge = np.diag([0, 1, 1, 1, 2, 2.0])
    off = hue - by @ np.linalg.solve(by[bare].T @ by[bare] + ridge, by[bare].T @ hue[bare])
    colour = np.array([COLOURS.find(told[one][3]) for one in names])
    of = [(colour == k) & (eye[:, 2] > 0) for k in range(len(COLOURS))]
    middles = np.stack([np.median(off[who], 0) if who.sum() > 1 else np.full(2, np.nan) for who in of])
    print("SHADOW_HUES", {COLOURS[k]: (middles[k].round(2).tolist(), int(of[k].sum())) for k in range(len(COLOURS))})
    spread = np.cov(np.concatenate([off[who] - middles[k] for k, who in enumerate(of[:-1]) if who.sum() > 1]).T)
    sure = np.linalg.inv(1.5 * spread)
    print("HUE_SURE = Vector3(%.1f, %.1f, %.1f)" % (sure[0, 0], sure[0, 1], sure[1, 1]))


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    todo = parser.add_subparsers(required=True)
    one = todo.add_parser("crops")
    for name in ("labels", "photos", "out"):
        one.add_argument(name)
    one.add_argument("--jobs", type=int, default=5)
    one.add_argument("--told", default=os.path.join(here, "eyes_told.json"))
    one.set_defaults(run=crops)
    one = todo.add_parser("learn")
    for name in ("eyes", "weights", "out"):
        one.add_argument(name)
    one.add_argument("--told", default=os.path.join(here, "eyes_told.json"))
    one.add_argument("--start", help="where what is learnt of FFHQ's features alone is kept, to begin from the next time")
    one.add_argument("--first", type=int, default=700)
    one.add_argument("--second", type=int, default=260)
    one.set_defaults(run=learn)
    one = todo.add_parser("sheet")
    for name in ("eyes", "read", "out"):
        one.add_argument(name)
    one.add_argument("--told", default=os.path.join(here, "eyes_told.json"))
    one.add_argument("--many", type=int, default=160)
    one.add_argument("--rows", type=int, default=10)
    one.add_argument("--seed", type=int, default=1)
    one.set_defaults(run=sheet)
    one = todo.add_parser("law")
    for name in ("read", "labels", "photos"):
        one.add_argument(name)
    one.add_argument("--told", default=os.path.join(here, "eyes_told.json"))
    one.add_argument("--jobs", type=int, default=5)
    one.set_defaults(run=law)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
