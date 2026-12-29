"""What hair and beards hide of the 256 faces, guessed from the rest of each as the others have it.

Until 2026-12-28 what a capture could not tell was decided by sex: no woman's jaw was believed past its corner, because hair hides some
women's, and every woman was given nearly the same. Three quarters of them show it on their photos.
"""
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as spl

from people import GROUPS

WAYS = 60       # the main ways faces differ that a hidden part is guessed with
ROUNDS = 5
LOOSE = 25.0    # how many numbers of a face say the same thing, neighbours being alike
CARRIED = 12.0  # mm: how far what is seen of a face beside its guess is carried on into what is hidden
STUBBLE = 1.4   # a beard (0 to 3) under which the skin is still seen


def told_of(people):
    """What a face owes to who the person is: their group, sex, both together, age past what our own ageing does."""
    sex = np.where(people.male, 1.0, -1.0)
    groups = np.eye(len(GROUPS))[people.group]
    age = (people.age - 35) / 15
    return np.c_[groups, sex, groups * sex[:, None], age, age * sex]


def fairly(people):
    """Weights that keep the many White people from telling for all."""
    kind = people.group * 2 + people.male
    w = 1 / np.sqrt(np.maximum(np.bincount(kind, minlength=2 * len(GROUPS))[kind], 4))
    return w / w.mean()


def where(people):
    """The vertices of the face the captures can tell, hair or no hair."""
    p, face = people.head.rest, people.head
    return people.told & (face.scalp < 0.3) & (face.neck < 0.3) & (p[:, 2] > -5) & (p[:, 1] > 1512) & (p[:, 1] < 1682)


def known(people, region, relief, places):
    """Per person and vertex, how far the face is seen there (0 to 1). relief: targets_relief.npz's; places: relief.Places.

    Hair on a cheek is told by its colour, and it lifts the capture of the skin beside it: that is not seen either."""
    face, out = people.head, []
    beards = np.clip((people.beard * people.male - 0.5) / 1.0, 0, 1)
    middle = np.maximum(places.middle, np.clip(1.5 * places.lips, 0, 1))
    for skin, seen, beard in zip(relief["skin"].astype(float), relief["seen"], beards):
        k = np.maximum(np.clip((skin - 0.25) / 0.35, 0, 1) * (seen > 0.3), middle)
        k = np.maximum(k * np.clip((face.blur @ (face.blur @ k) - 0.5) / 0.35, 0, 1), middle)
        if beard > 0:
            k = np.where(places.under_beard > 0.5, 1 - beard, k)
        out.append((0.5 * k + 0.5 * (face.blur @ k)) * region)
    return np.array(out)


def carried(face, left, seen):
    """What is seen of a face beside its guess, carried a little way into what is hidden; where it is half seen, half of it."""
    even = face.area.mean() / np.asarray(face.weights.sum(1)).mean()
    count = seen / (1.02 - seen) * face.area
    system = sp.diags(count + face.area) + CARRIED ** 2 * even * face.laplacian
    return spl.splu(system.tocsc()).solve(count[:, None] * left)


def begun(told, ridge, targets, seen):
    """What each vertex owes to what is [told] of people, by those it is seen of."""
    square = np.einsum("nv,ni,nj->vij", seen, told, told) + ridge
    return np.linalg.solve(square, np.einsum("nv,ni,nvk->vik", seen, told, targets)).transpose(1, 0, 2).reshape(told.shape[1], -1)


def asked_by(edges, i, v, field):
    """What person i's photos ask of the edge of their face (edges.Edges), told as fields are: what it is when a field is [field] (k, n, 3)
    and, first, what it should be; and how surely. v: their head as it is guessed so far, field: what that is over the plain body."""
    told = edges.of(i, v) if edges else None
    if told is None:
        return None
    corners, shares, way, gap, sure, _ = told

    def at(fields):
        return np.einsum("...kcx,kc,kx->...k", fields[..., corners, :], shares, way)
    return at, at(field) + gap, sure, corners, way


def guessed(people, targets, seen, metric, edges=None):
    """The people's fields without their beards' thickness and their parted lips, whole. edges: edges.Edges, what their photos show of where
    their faces end."""
    n = len(targets)
    apart = np.clip(people.lips_apart, 0, 4)
    beard = np.clip(people.beard * people.male, 0, 1) * (people.beard < STUBBLE)
    told = np.c_[beard, apart - apart.min(), told_of(people)]
    ridge = np.diag(np.r_[0.5, 0.5, np.full(8, 0.02), np.full(7, 3.0), 2.0, 3.0])
    fair = np.sqrt(np.tile(fairly(people), 2))[:, None]
    face = people.head
    for turn in range(ROUNDS + 1):
        if turn == 0:  # (not from the hair itself, which the ways would then learn)
            owed = begun(told, ridge, targets, seen)
            whole = np.stack([u + carried(face, t - u, s) for u, t, s in zip((told @ owed).reshape(targets.shape), targets, seen)])
            continue
        owed = np.linalg.solve(told.T @ told + ridge, told.T @ whole.reshape(n, -1))
        extra = (told[:, :2] @ owed[:2]).reshape(whole.shape)
        usual = (told[:, 2:] @ owed[2:]).reshape(whole.shape)
        own = whole - extra - usual
        both = np.concatenate([own, own[:, face.other] * [-1, 1, 1]])  # a face and its mirror image: one side tells the other's
        rows = metric.numbers(both)
        size, u = np.linalg.eigh((rows * fair) @ (rows * fair).T)
        mix = u[:, ::-1][:, :WAYS] * fair / np.sqrt(size[::-1][:WAYS])
        amounts = rows @ (mix.T @ rows).T
        mix, amounts = mix * amounts.std(0), amounts / amounts.std(0)
        ways, by = np.tensordot(mix.T, both, 1), mix.T @ rows
        noise = LOOSE * ((rows - amounts @ by) ** 2).sum(1).mean() / rows.shape[1]
        was, moved = whole, []
        whole = np.empty_like(was)
        for i in range(n):
            trust, mine = metric.trust(seen[i]), targets[i] - extra[i]
            asked = metric.numbers((mine - usual[i])[None])[0]
            square, right = (by * trust) @ by.T / noise + np.eye(WAYS), (by * trust) @ asked / noise
            shown = asked_by(edges, i, people.bases[i] + was[i], was[i])
            if shown:
                at, edge, sure, corners, along = shown
                goes, over = at(ways), edge - at(usual[i] + extra[i])
                square, right = square + (goes * sure) @ goes.T, right + (goes * sure) @ over
            q = np.linalg.solve(square, right)
            guess = usual[i] + np.tensordot(q, ways, 1)
            left, told_so = mine - guess, seen[i]
            if shown:  # (where the capture tells nothing, the edge does: half of what is left of it)
                left, told_so, still = left.copy(), told_so.copy(), over - q @ goes
                for k in np.flatnonzero(sure > 0):
                    c = corners[k][seen[i][corners[k]] < 0.5]
                    left[c], told_so[c] = along[k] * still[k], 0.5
            whole[i] = guess + carried(face, left, told_so)
            whole[i][seen[i] > 0.98] = mine[seen[i] > 0.98]
            whole[i] += extra[i]
            moved.append(((whole[i] - was[i]) ** 2).sum(1)[(seen[i] < 0.5) & (metric.skin > 0)])
        print("what is hidden moves by %.2f mm" % np.sqrt(np.concatenate(moved).mean()))
    return whole - extra
