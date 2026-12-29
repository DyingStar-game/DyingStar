#!/usr/bin/env python3
"""How deep people's lines are at each age, zone by zone, in our own drawing's units: ComplexionMaps.LINES_*.

    python lines_law.py <people.npz> <labels.npz> <ours.npz> [--scores adults_lm.npz] [--out depths.npz]

people.npz: lines_train.py people, the ink (lines_stats.inked) of the lines a network traced on FFHQ's adults. ours.npz: the same of our own
heads, drawn with lines of known depths ("d", 1 = as drawn: one a zone, log-uniform). Between them the ink is the common coin: a photo's
says how deep ours would have to be to look as marked there, whatever the photo's light. No judge of ages has a say.

Of a face whose forehead is half under its hair, half the ink is counted; one under a beard has no say about the folds beside the mouth, nor
one that smiles about those and the eyes' corners. Printed: most people's depth by age, women then men, and the law fitted to it, young +
(old - young) x wrinkles ^ late, wrinkles going from 0 at 22 to 1 at 70; how far one person's is from another's (the standard deviation of
the logarithm), what the tracer's own errors add to it taken out; and how two zones go together. FFHQ: a few dozen numbers leave this machine.

--scores (landmarks.py's blend shapes of the same photos): how much deeper (ln) than the law each zone is on the faces at rest, and on those of
each origin. People smile a little and narrow their eyes at a camera, which digs lines our drawing gives them when they do (skin_details_lines):
the game's law is that of the faces at rest, this much under the one printed, and ComplexionMaps.LINES_OF_KIN is the second table.
"""
import argparse
import os

import numpy as np
from scipy.optimize import least_squares, minimize, minimize_scalar
from scipy.stats import norm

NAMES = ("forehead", "frown", "crow's feet", "under the eyes", "nose to mouth", "cheeks", "lips and chin", "mouth to jaw")
# Of each of the game's zones: lines_stats' zone, and whether the shade beside the line counts as well as the line (a fold's does).
READ = ((0, False), (1, False), (2, False), (3, False), (4, True), (6, True), (7, True), (5, True))
# Which of ComplexionMaps' depths each is drawn by (the neck, 7, is not told by a face).
DRAWN = (0, 1, 2, 3, 4, 5, 6, 8)
FROM, FULL = 22.0, 70.0
BANDS = ((17, 22), (22, 26), (26, 30), (30, 34), (34, 38), (38, 43), (43, 48), (48, 54), (54, 62), (62, 90))
DEPTHS = np.linspace(np.log(0.05), np.log(2.5), 60)
WIDE_BANDS = ((17, 26), (26, 34), (34, 42), (42, 52), (52, 90))  # where few are compared with all
LEAST_BARE = 0.45
# A face at rest: the most its blend shapes may be, and the shapes each is the mean of (or the highest of, for the brows).
AT_REST = {"smile": 0.1, "squint": 0.5, "brows up": 0.12, "brows down": 0.2}
SHAPES = {"smile": ("mouthSmileLeft", "mouthSmileRight"), "squint": ("eyeSquintLeft", "eyeSquintRight"),
          "brows up": ("browInnerUp", "browOuterUpLeft", "browOuterUpRight"), "brows down": ("browDownLeft", "browDownRight")}
OF_ORIGIN = 0.6  # the least odds of the origin a face is told of


def ink(table, zone, wide):
    """The ink of a zone, of tables (n x zones x 4)."""
    fine, around = table[:, zone, 2], np.maximum(table[:, zone, 3], 0.0)
    return np.maximum((fine + around) / 2 if wide else fine, 0.0)


def curve(depth, inked):
    """Our own ink by depth (ln), growing: the median of the drawings about each."""
    near = np.array([np.median(inked[np.abs(depth - at) < 0.4]) for at in DEPTHS])
    return np.maximum.accumulate(near) + np.linspace(0.0, 1e-3, len(DEPTHS))


def told(inked, ours):
    """Depths (ln) of so much ink, which are no more than the first one that shows, and which no less than the deepest we draw."""
    shows = ours > max(ours[0], 0.25) + 0.05
    first = DEPTHS[np.argmax(shows)] if shows.any() else DEPTHS[-1]
    depth = np.interp(inked, ours, DEPTHS)
    below = inked <= np.interp(first, DEPTHS, ours)
    return np.where(below, first, depth), below, depth >= DEPTHS[-1] - 1e-6, first


def likely(depth, below, above):
    """The mean and the deviation of depths (ln) of which some are only known to be under or over what they are given as."""
    def off(p):
        z = (depth - p[0]) / np.exp(p[1])
        each = np.where(below, norm.logcdf(z), np.where(above, norm.logsf(z), norm.logpdf(z) - p[1]))
        return -each.sum() + 0.5 * ((p[1] - np.log(0.9)) / 0.4) ** 2

    best = min((minimize(off, (start, np.log(0.9)), method="Nelder-Mead") for start in (-3.0, -1.2, 0.0)), key=lambda r: r.fun)
    return best.x[0], np.exp(best.x[1])


def law(ages, medians, counts):
    """(young, old, late) of depths by age."""
    lines = np.clip((np.array(ages) - FROM) / (FULL - FROM), 0.0, 1.0)

    def off(p):
        young, old, late = np.exp(p[0]), np.exp(p[1]), np.exp(p[2])
        now = np.log(np.maximum(young + (old - young) * lines ** late, 1e-3))
        return np.r_[(now - np.maximum(medians, np.log(0.01))) * np.sqrt(counts / 100.0), 0.3 * p[2]]

    p = least_squares(off, (np.log(0.05), np.log(0.8), 0.3), bounds=((-5.0, -4.0, -0.7), (1.0, 1.1, 1.4))).x
    return np.exp(p)


def at_rest(path, ids):
    """Which photos show a face at rest, by their blend shapes (those without them do not)."""
    scores = np.load(path, allow_pickle=True)
    row = {os.path.splitext(os.path.basename(str(one)))[0]: k for k, one in enumerate(scores["paths"])}
    names = [str(one) for one in scores["blendshape_names"]]
    at = np.array([row.get(str(one), -1) for one in ids])
    rest = at >= 0
    for what, most in AT_REST.items():
        shapes = scores["scores"][:, [names.index(one) for one in SHAPES[what]]]
        rest &= (shapes.max(1) if what == "brows up" else shapes.mean(1))[at] < most
    return rest


def deeper(depths, known, man, years, groups):
    """How much deeper (ln) than everybody of their age and sex the lines of each of [groups] are, spread as everybody's; the error of that."""
    every = np.isfinite(depths)
    most = depths[every].max() - 1e-6
    bands = [every & (man == one) & (years >= a) & (years < b) for one in (False, True) for a, b in WIDE_BANDS]
    usual = [likely(depths[band], ~known[band], depths[band] >= most) for band in bands]
    out = []
    for some in groups:
        total = weights = 0.0
        for band, (middle, deviation) in zip(bands, usual):
            of = band & some
            if of.sum() < 15:
                continue
            depth, below, above = depths[of], ~known[of], depths[of] >= most

            def off(by):
                z = (depth - middle - by) / deviation
                return -np.where(below, norm.logcdf(z), np.where(above, norm.logsf(z), norm.logpdf(z))).sum()

            weight = of.sum() / deviation ** 2
            total += weight * minimize_scalar(off, bounds=(-3.0, 3.0), method="bounded").x
            weights += weight
        out.append((total / weights, weights ** -0.5) if weights else (np.nan, np.nan))
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("people")
    parser.add_argument("labels")
    parser.add_argument("ours")
    parser.add_argument("--scores")
    parser.add_argument("--out")
    args = parser.parse_args()
    people, labels, ours = np.load(args.people), np.load(args.labels, allow_pickle=True), np.load(args.ours)
    index, table, bare = people["index"], people["v"], people["bare"]
    y, points = labels["y"][index], labels["points"][index][:, :, :2]
    apart = np.linalg.norm(points[:, 468] - points[:, 473], axis=1)
    smiles = (np.linalg.norm(points[:, 61] - points[:, 291], axis=1) / apart > 0.93) | (
        np.linalg.norm(points[:, 13] - points[:, 14], axis=1) / apart > 0.06)
    years, man, bearded = y[:, 1], y[:, 0] > 0.5, np.maximum(y[:, 10], y[:, 11]) > 0.35
    every, known = np.full((len(index), len(NAMES)), np.nan), np.zeros((len(index), len(NAMES)), dtype=bool)
    fitted = []
    for k, name in enumerate(NAMES):
        zone, wide = READ[k]
        mine = ink(ours["v"], zone, wide)
        depth = np.log(ours["d"][:, DRAWN[k]])
        by_depth = curve(depth, mine)
        # What the tracer and the layouts add of their own: ours told back against what they were drawn at.
        back, below, above, _ = told(mine, by_depth)
        sure = ~below & ~above
        own = np.std((back - depth)[sure]) if sure.sum() > 10 else 0.5
        seen = ink(table, zone, wide)
        use = np.ones(len(index), dtype=bool)
        if k == 0:
            use = bare > LEAST_BARE
            seen = seen / np.maximum(bare, LEAST_BARE)
        if k in (4, 5, 6, 7):
            use = ~bearded
        if k in (2, 3, 4, 5, 7):
            use = use & ~smiles
        depths, below, above, first = told(seen, by_depth)
        every[use, k], known[use, k] = depths[use], ~below[use]
        rows, spreads = [], []
        for one in (False, True):
            medians, counts, ages = [], [], []
            for a, b in BANDS:
                m = use & (man == one) & (years >= a) & (years < b)
                if m.sum() < 25:
                    continue
                middle, deviation = likely(depths[m], below[m], above[m])
                medians.append(middle)
                counts.append(m.sum())
                ages.append(np.median(years[m]))
                spreads.append((deviation, m.sum(), below[m].mean()))
            rows.append((ages, np.array(medians), np.array(counts), law(ages, np.array(medians), np.array(counts))))
        shown = [s for s in spreads if s[2] < 0.6]
        deviation = np.sqrt(np.average([s[0] ** 2 for s in shown or spreads], weights=[s[1] for s in shown or spreads]))
        fitted.append((rows[0][3], rows[1][3], deviation, own))
        print("%s (first shows at %.2f; one person's from another's %.2f, of which our own reading %.2f)" % (name, np.exp(first), deviation, own))
        for who, (ages, medians, counts, p) in zip(("women", "men"), rows):
            lines = np.clip((np.array(ages) - FROM) / (FULL - FROM), 0.0, 1.0)
            print("   %-6s" % who + " ".join("%2.0f:%.2f/%.2f" % (a, np.exp(m), p[0] + (p[1] - p[0]) * x ** p[2])
                                              for a, m, x in zip(ages, medians, lines)) + "   -> %.2f %.2f ^%.2f" % tuple(p))
    print("two zones together (men and women, age out; of those that show both):")
    left = every.copy()
    for k in range(len(NAMES)):
        for one in (False, True):
            m = known[:, k] & (man == one)
            fit = np.polyfit(years[m], every[m, k], 2)
            left[m, k] -= np.polyval(fit, years[m])
    for k in range(len(NAMES)):
        print("   %-15s" % NAMES[k] + " ".join("%+.2f" % np.corrcoef(left[known[:, k] & known[:, j]][:, [k, j]].T)[0, 1] for j in range(k)))
    if args.scores:
        rest = at_rest(args.scores, labels["ids"][index])
        groups = labels["groups"][index] / labels["groups"][index].sum(1, keepdims=True)
        print("deeper (ln) than all of that age and sex: %d faces at rest | %s" % (rest.sum(), ", ".join(
            "%d %s" % ((groups[:, g] > OF_ORIGIN).sum(), one) for g, one in enumerate(labels["group_names"]))))
        for k, name in enumerate(NAMES):
            print("   %-15s" % name + " | ".join("%+.2f (%.2f)" % one for one in deeper(
                every[:, k], known[:, k], man, years, [rest] + [groups[:, g] > OF_ORIGIN for g in range(groups.shape[1])])))
    if args.out:
        np.savez(args.out, index=index, depths=every, known=known, smiles=smiles, bearded=bearded, bare=bare,
                 law=np.array([[f[0], f[1]] for f in fitted]), spread=np.array([f[2] for f in fitted]), own=np.array([f[3] for f in fitted]))


if __name__ == "__main__":
    main()
