#!/usr/bin/env python3
"""Whether a photo's hair is tied behind the head: the last output of the photo-to-character's network (look_train.py, PhotoLook.TIED).

    HF_HUB_OFFLINE=1 ~/datasets/clip/.venv/bin/python look_ties.py <crops dir> <by_eye.json> <net.pt> <out.pt>

From the front, a bun or a ponytail shows what short hair combed back does. Taught on our own characters alone, the network took most
women whose hair is tied for short-haired, and they came out with a man's cut. None of FFHQ's labels tells it. So:
  - CLIP (ViT-H/14 learnt on LAION-2B) describes each woman's photo (look_crops.py's), kept in <crops dir>/ties_clip.npz: 6 minutes;
  - what of its description tells tied hair is learnt on a few photos told by eye (by_eye.json: { FFHQ's number: 1 for tied, 0 };
    246 women, most of them read as short-haired);
  - and the network learns it from what that says of all the women it learns from (look_train.held_out() leaves the others out), through
    one linear output more over what its layers see. Nothing else of it moves.
Against the eye, each fifth of the 246 taught to neither (2026-12-26): CLIP right on 87 %, the network on 87 % too (area under the curve
0.95, for 0.88 of what the drawn characters had taught it). It was taught on women alone: a man's tells nothing.

Those 246 are the hard ones. Of women taken at random it takes one in eight whose hair is loose for tied: how much hair the photo shows
tells the more of them (PhotoHair.amount_of(), PhotoLook.TIED_AMOUNT).
"""
import json
import os
import sys

import numpy as np
import torch
import torch.nn.functional as F

from look_train import DEVICE, Net, framed, held_out, photographed

MODEL = ("ViT-H-14", "laion2b_s32b_b79k")
TIED = ("a photo of a woman with her hair tied back", "a photo of a woman with her hair pulled back in a ponytail",
        "a photo of a woman with her hair in a bun", "a photo of a woman with an updo hairstyle",
        "a woman whose hair is tied behind her head")
LOOSE = ("a photo of a woman with short hair", "a photo of a woman with a pixie cut", "a photo of a woman with very short cropped hair",
         "a photo of a woman with a short bob haircut", "a photo of a woman with long loose hair", "a photo of a woman with her hair down",
         "a photo of a woman with shoulder-length hair", "a photo of a woman with long hair falling on her shoulders",
         "a photo of a woman with curly hair down")
# How many of the main directions of CLIP's descriptions are looked at, and the two regressions' ridges (the best over the folds).
DIRECTIONS, RIDGE_EYE, RIDGE_NET = 64, 30.0, 300.0
FOLDS = 5
# The odds the network alone was worn from. (PhotoLook.tied() now weighs how much hair the photo shows too.)
WORN_FROM = 0.42


def described(folder, women):
    """CLIP's description of each woman's photo and how near it is to TIED's words, and to LOOSE's."""
    kept = os.path.join(folder, "ties_clip.npz")
    if os.path.exists(kept):
        z = np.load(kept)
        if len(z["ids"]) == len(women):
            words = [str(p) for p in z["prompts"]]
            return z["f"].astype(np.float64), *(z["s"][:, [words.index(p) for p in kind]] for kind in (TIED, LOOSE))
    import open_clip

    model, _, _ = open_clip.create_model_and_transforms(MODEL[0], pretrained=MODEL[1])  # (made on the processor: 6 GB hold it once halved)
    model = model.to(torch.float16).to(DEVICE).eval()
    mean, std = (torch.tensor(v, device=DEVICE).view(1, 3, 1, 1) for v in ((0.48145466, 0.4578275, 0.40821073),
                                                                        (0.26862954, 0.26130258, 0.27577711)))
    pictures, ids, out = np.load(os.path.join(folder, "crops.npy"), mmap_mode="r"), np.load(os.path.join(folder, "labels.npz"))["ids"], []
    with torch.no_grad():
        words = F.normalize(model.encode_text(open_clip.get_tokenizer(MODEL[0])(TIED + LOOSE).to(DEVICE)).float())
        for i in np.array_split(women, len(women) // 32):
            x = torch.from_numpy(np.array(pictures[i])).to(DEVICE).permute(0, 3, 1, 2).float() / 255
            x = F.interpolate(x, size=224, mode="bicubic", align_corners=False).clamp(0, 1)
            out.append(F.normalize(model.encode_image(((x - mean) / std).half()).float()).cpu())
    seen = torch.cat(out)
    near = (seen @ words.cpu().T * 100).numpy()
    np.savez(kept, ids=ids[women], f=seen.half().numpy(), s=near, prompts=np.array(TIED + LOOSE))
    return seen.double().numpy(), near[:, :len(TIED)], near[:, len(TIED):]


def regression(x, told, ridge):
    """Logistic: the weights, the last one alone, that give odds nearest told's (0..1) for x's rows."""
    x = np.c_[x, np.ones(len(x))]
    weights, held = np.zeros(x.shape[1]), np.full(x.shape[1], ridge)
    held[-1] = 1e-6
    for _ in range(25):
        odds = 1 / (1 + np.exp(-x @ weights))
        step = np.linalg.solve((x.T * (odds * (1 - odds) + 1e-6)) @ x + np.diag(held), x.T @ (odds - told) + held * weights)
        weights -= step
        if np.abs(step).max() < 1e-5:
            break
    return weights


def odds_of(x, weights):
    """What a regression()'s weights say of x's rows."""
    return 1 / (1 + np.exp(-x @ weights[:-1] - weights[-1]))


def judged(told_by, taken, learnt, eye):
    """How often both are right on the photos told by eye ([eye]: { row: tied }), each fifth of them taught to neither."""
    rows, tied = np.array(list(eye)), np.array(list(eye.values()), float)
    fifth = np.random.default_rng(0).permutation(len(rows)) % FOLDS
    clip, net = np.zeros(len(rows)), np.zeros(len(rows))
    for f in range(FOLDS):
        apart, others = rows[fifth == f], rows[(fifth != f) & learnt[rows]]
        weights = regression(told_by[others], tied[(fifth != f) & learnt[rows]], RIDGE_EYE)
        clip[fifth == f] = odds_of(told_by[apart], weights)
        left = learnt.copy()
        left[apart] = False
        weights = regression(taken[np.tile(left, 2)], np.tile(odds_of(told_by, weights), 2)[np.tile(left, 2)], RIDGE_NET)
        net[fifth == f] = odds_of(taken[apart], weights)
    for name, says in (("CLIP", clip), ("the network", net)):
        over = (says[tied > 0.5][:, None] > says[tied < 0.5][None]).mean()
        print("  %s against the eye, on those it was not taught: right on %.0f %%, area under the curve %.2f; from %.2f on: %.0f %% of the "
              "tied, %.0f %% of the others" % (name, 100 * ((says > 0.5) == (tied > 0.5)).mean(), over, WORN_FROM,
                                               100 * (says[tied > 0.5] >= WORN_FROM).mean(), 100 * (says[tied < 0.5] >= WORN_FROM).mean()),
              flush=True)


def main():
    """Learns the output, and writes the network with it."""
    folder, by_eye, before, after = sys.argv[1:5]
    labels = np.load(os.path.join(folder, "labels.npz"))
    ids, who = labels["ids"].astype(str), labels["y"]
    women = np.flatnonzero((who[:, 0] < 0.5) & (who[:, 1] >= 16))
    seen, tied, loose = described(folder, women)
    seen = seen - seen.mean(0)
    _, spread, ways = np.linalg.svd(seen[np.random.default_rng(0).choice(len(seen), 4000, replace=False)], full_matrices=False)
    words = tied.max(1) - loose.max(1)
    told_by = np.c_[seen @ ways[:DIRECTIONS].T / spread[:DIRECTIONS] * 60, (words - words.mean()) / words.std()]
    at = {number: k for k, number in enumerate(ids[women])}
    eye = {at[number]: tie for number, tie in json.load(open(by_eye)).items() if number in at}
    learnt = ~held_out(folder, ids[women])
    taught = [k for k in eye if learnt[k]]
    odds = odds_of(told_by, regression(told_by[taught], np.array([eye[k] for k in taught], float), RIDGE_EYE))
    print("%d women, %d of them to learn from; %d told by eye; tied: %.0f %%" % (
        len(women), learnt.sum(), len(eye), 100 * (odds > 0.5).mean()), flush=True)

    kept = torch.load(before, map_location="cpu", weights_only=False)
    net = Net()
    print("not in the network yet:", net.load_state_dict(kept["net"], strict=False).missing_keys)
    net = net.to(DEVICE).eval()
    torch.manual_seed(1)
    np.random.seed(1)
    pictures, taken = np.load(os.path.join(folder, "crops.npy"), mmap_mode="r"), []
    with torch.no_grad(), torch.autocast(DEVICE, torch.float16):
        for i in np.array_split(women, len(women) // 128):
            some = np.array(pictures[i])
            taken.append(torch.stack([net.seen(framed(some)), net.seen(photographed(some)[0])]).float().cpu().numpy())
    taken = np.concatenate(taken, 1).reshape(2 * len(women), -1)  # as they are, then as anybody might have taken them
    learnt_twice = np.tile(learnt, 2)
    mean, spread = taken[learnt_twice].mean(0), taken[learnt_twice].std(0) + 1e-3
    judged(told_by, (taken - mean) / spread, learnt, eye)
    weights = regression(((taken - mean) / spread)[learnt_twice], np.tile(odds, 2)[learnt_twice], RIDGE_NET)
    with torch.no_grad():
        net.tied.weight.copy_(torch.from_numpy(weights[None, :-1] / spread).float())
        net.tied.bias.fill_(float(weights[-1] - (mean / spread) @ weights[:-1]))
    says = taken @ (weights[:-1] / spread) + weights[-1] - (mean / spread) @ weights[:-1]
    for name, part in (("as they are", says[:len(women)]), ("as anybody might take them", says[len(women):])):
        same = (part > 0) == (odds > 0.5)
        print("  the photos %s: as CLIP says on %.1f %% of those learnt from, %.1f %% of those held out" % (
            name, 100 * same[learnt].mean(), 100 * same[~learnt].mean()))
    torch.save({**kept, "net": net.cpu().state_dict()}, after)


if __name__ == "__main__":
    main()
