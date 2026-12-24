#!/usr/bin/env python3
"""What FFHQ's photos say of how a skin's colour goes over a face, by age, sex, tone and origin (step 2 of README.md).

    python learn_photos.py <dir of lay_photos.py>

Writes photos_model.npz beside them: the eight traits' maps (face_layout.traits), the lips' lightness, what tired eyes do, how
mottled each part of a face is, and how much bare lips differ from one person to the next. A photo's light is never wholly
taken off, and shade reddens skin: fit_complexion.py takes from here only what an even light cannot tell.
"""
import os
import sys
import warnings

import cv2
import numpy as np

import face_layout as fl

warnings.simplefilter("ignore")

T = fl.CELLS
# The game's tone of FairFace's groups (White, Black, Latino, East Asian, Southeast Asian, Indian, Middle Eastern).
TONES = np.array([0.2, 0.76, 0.33, 0.25, 0.35, 0.5, 0.3])
# A photo is explained by the traits, and beside them by what is not the skin's: a smile, makeup. SEXED: from that column on, the
# traits a man's beard hides under it.
SEXED = 9
OWN = [0, 1, 2, 3, 4, 5, 9, 10]
RIDGE = np.array([1e-3, 0.5, 2, 1, 6, 2, 0.5, 0.5, 0.5, 0.5, 2], np.float32) * 4
LEAST_PHOTOS = 40  # a cell seen on fewer is filled from its neighbours
BANDS = (1, 2, 4, 8)  # sigmas of the mottling's bands, texels
BARE_LIPS_OWN = 0.35  # how much of the spread of bare lips is theirs, the light's share left out


def solve(x, y, weight, ridge, rounds=5):
    """Robust least squares, cell by cell: y (photos, cells, channels), weight (photos, cells) -> (cells, columns, channels)."""
    out = np.zeros((y.shape[1], x.shape[1], y.shape[2]), np.float32)
    ridge = np.diag(ridge).astype(np.float32)
    for s in range(0, y.shape[1], 400):
        yy, ww = y[:, s:s + 400], weight[:, s:s + 400]
        trust = np.ones_like(ww)
        for _ in range(rounds):
            w = ww * trust
            a = np.einsum("ni,nm,nj->mij", x, w, x, optimize=True) + ridge
            c = np.linalg.solve(a, np.einsum("ni,nm,nmc->mic", x, w, yy, optimize=True))
            off = np.sqrt(((yy - np.einsum("ni,mic->nmc", x, c, optimize=True)) ** 2).sum(-1))
            spread = np.sqrt((off ** 2 * ww).sum(0) / np.maximum(ww.sum(0), 1e-6)) * 0.8 + 1e-3
            trust = 1 / (1 + (off / (1.5 * spread)) ** 2)
        out[s:s + 400] = c
    return out


class Photos:
    """The photos worth learning from, 128 x 128: y = (ln lightness, ln r/g, ln b/g) over the person's own cheeks and forehead."""

    def __init__(self, folder):
        layout = np.load(os.path.join(folder, "layout.npz"))
        p = np.load(os.path.join(folder, "people.npz"), allow_pickle=True)
        self.places, self.keep = layout["places"], layout["keep"]
        groups = p["groups"]
        dark = (groups[:, 1] > 0.6) | (groups[:, 5] > 0.6)
        soft = (p["light"] < 1.6) & (p["off"] < 0.36) | dark & (p["light"] < 2.4) & (p["off"] < 0.5)
        self.which = np.where((p["blur"] == 0) & soft)[0]
        self.sex = np.where(p["female"], 1.0, -1.0)[self.which]
        self.age = np.clip(p["age"], 18, 80)[self.which]
        self.groups = groups[self.which]
        self.light, self.off = p["light"][self.which], p["off"][self.which]
        self.noise, self.smile = p["noise"][self.which], p["smile"][self.which]
        self.eye_makeup, self.lip_makeup = p["eye_makeup"][self.which], p["lip_makeup"][self.which]
        self.skins = np.load(os.path.join(folder, "skin256.npy"), mmap_mode="r")
        self.hidden = np.zeros((fl.SIDE, fl.SIDE), bool)  # brows and lashes: no skin to see
        for ring, grow in ((fl.BROWS, 5), (fl.EYES, 3)):
            for ids in ring:
                self.hidden |= fl.hull(self.places, ids, grow)
        beard = cv2.imread(os.path.join(fl.SKIN, "skin_detail_face_beard.webp"), cv2.IMREAD_UNCHANGED)
        beard = cv2.resize(beard, (fl.SIDE, fl.SIDE), interpolation=cv2.INTER_AREA).astype(np.float32) / 255
        self.bearded = cv2.dilate((beard.max(-1) > 0.12).astype(np.uint8), np.ones((3, 3), np.uint8)) > 0
        seen = cv2.resize((layout["mask"] & ~self.hidden).astype(np.uint8), (T, T), interpolation=cv2.INTER_AREA)
        self.face = seen > 0
        self.reference = np.zeros((T, T), bool)
        for ids in fl.REFERENCE:
            area = fl.hull(self.places, ids, 2).astype(np.uint8)
            self.reference |= cv2.resize(area, (T, T), interpolation=cv2.INTER_NEAREST) > 0
        self.y = np.zeros((len(self.which), T, T, 3), np.float32)
        self.seen = np.zeros((len(self.which), T, T), np.float32)
        for k in range(len(self.which)):
            skin, ok = self.skin(k)
            value = np.concatenate([np.log(np.maximum(np.exp(skin) @ fl.LUMA, 1e-4))[..., None], colours(skin)], -1)
            value, share = fl.shrunk(value, ok.astype(np.float32), T)
            share = np.where(share > 0.5, share, 0)
            here = self.reference & (share > 0)
            if here.sum() > 50:
                # (the 16 bits are the ones the model was learnt with)
                self.y[k] = (value - np.median(value[here], 0)).astype(np.float16)
                self.seen[k] = share.astype(np.float16)

    def skin(self, k):
        """Photo [k]'s skin (ln rgb) and where it is skin: brows, lashes and the ground of a man's beard left out."""
        out = np.full((fl.SIDE ** 2, 3), np.nan, np.float32)
        out[self.keep] = self.skins[self.which[k]]
        out = out.reshape(fl.SIDE, fl.SIDE, 3)
        ok = np.isfinite(out[..., 0]) & ~self.hidden
        if self.sex[k] < 0:
            ok &= ~self.bearded
        return np.nan_to_num(out), ok


def colours(skin):
    """ln(r/g) and ln(b/g) of a skin's ln(rgb)."""
    return np.stack([skin[..., 0] - skin[..., 1], skin[..., 2] - skin[..., 1]], -1)


def blurred(values, seen, sigma, least):
    """[values] blurred over the texels that are [seen] alone."""
    share = np.maximum(cv2.GaussianBlur(seen, (0, 0), sigma), least)
    return cv2.GaussianBlur(values * seen[..., None], (0, 0), sigma) / share[..., None]


def weights(p):
    """How much each photo counts: an even light counts more, and every age, sex and origin about as much as its square root."""
    w = np.exp(-(p.light / 1.3) ** 2) * np.exp(-(p.off / 0.33) ** 2)
    for of_sex in (p.sex > 0, p.sex < 0):
        w[of_sex] /= w[of_sex].sum()
    decade = np.digitize(p.age, [30, 42, 54, 64])
    for sex in (1, -1):
        for b in range(5):
            q = (p.sex == sex) & (decade == b)
            w[q] /= max(w[q].sum(), 1e-6) ** 0.5
    for origin in (0, 1, 3, 5):
        q = p.groups.argmax(1) == origin
        w[q] /= max(w[q].sum(), 1e-6) ** 0.35
    return w / w.mean()


def regress(p, x, w):
    """The colours' maps, column by column of [x], and where they were seen. Under a man's beard: a woman's skin there, less
    what being one changes around it."""
    n, columns = x.shape
    y = p.y[..., 1:].reshape(n, -1, 2)
    weight = p.seen.reshape(n, -1) * w[:, None]
    known = ((weight > 0).sum(0) > LEAST_PHOTOS).reshape(T, T) & p.face
    under_beard = cv2.resize(p.bearded.astype(np.uint8), (T, T), interpolation=cv2.INTER_AREA) > 0
    out = np.zeros((T * T, columns, 2), np.float32)
    bare = np.where((known & ~under_beard).reshape(-1))[0]
    out[bare] = solve(x, y[:, bare], weight[:, bare], RIDGE)
    sexed = fl.filled(out.reshape(T, T, columns, 2)[:, :, SEXED:], known & ~under_beard, 1.0).reshape(T * T, -1, 2)
    there = np.where((known & under_beard).reshape(-1))[0]
    left = y[:, there] - np.einsum("ni,mic->nmc", x[:, SEXED:], sexed[there], optimize=True)
    out[there, :SEXED] = solve(x[:, :SEXED], left, weight[:, there] * (p.sex[:, None] > 0), RIDGE[:SEXED] * 2)
    out[there, SEXED:] = sexed[there]
    return out.reshape(T, T, columns, 2), known


def tired_eyes(p, x, w, maps, known):
    """What one standard deviation of shadows under the eyes changes (r/g, b/g, lightness), told apart from redness."""
    n = len(x)
    seen = p.seen * known
    left = np.where(seen[..., None] > 0, p.y[..., 1:] - np.einsum("ni,xyic->nxyc", x, maps, optimize=True), 0)
    soft = np.stack([blurred(r, s, 1.2, 1e-2) for r, s in zip(left, seen)])
    soft = np.where(seen[..., None] > 0, soft, 0)
    light = solve(x, p.y.reshape(n, -1, 3)[..., :1], p.seen.reshape(n, -1) * w[:, None], RIDGE, 3).reshape(T, T, -1)
    light = p.y[..., 0] - np.einsum("ni,xyi->nxy", x, light, optimize=True)

    def score(values, ids, radius, but=None):
        area = fl.discs(p.places, ids, radius)
        area = area if but is None else area & ~but
        return (values * seen * area).sum((1, 2)) / np.maximum((seen * area).sum((1, 2)), 1e-3)

    def standard(v):
        return np.clip((v - np.median(v)) / (1.4826 * np.median(np.abs(v - np.median(v)))), -2.5, 2.5)

    cheeks, brow, nose = (50, 205, 118, 101, 117, 280, 425, 347, 330, 346), (151, 9, 108, 337), (4, 5, 45, 275)
    hidden = cv2.resize(p.hidden.astype(np.uint8), (T, T)) > 0
    red = score(soft[..., 0], cheeks, 4) * 0.7 + score(soft[..., 0], nose, 3) * 0.3 - score(soft[..., 0], brow, 4)
    tired = score(light, cheeks, 4) - score(light, fl.UNDER_EYES, 3, hidden)
    by = np.stack([standard(red), standard(tired)], -1).astype(np.float32)
    here = np.where(known.reshape(-1))[0]
    out = np.zeros((T * T, 2, 3), np.float32)
    whole = np.concatenate([soft, light[..., None]], -1).reshape(n, -1, 3)
    out[here] = solve(by, whole[:, here], seen.reshape(n, -1)[:, here] * w[:, None], np.array([4, 4], np.float32))
    return fl.mirrored(fl.filled(out.reshape(T, T, 6), known, 1.0)).reshape(T, T, 2, 3)[:, :, 1]


def mottling(p):
    """Per band and coarse cell, the covariance of r/g and b/g (r/g squared, b/g squared, their product), without what hairs and
    glare add; and where enough photos show it."""
    side = fl.COARSE
    fit = np.where((p.light < 1.4) & (p.off < 0.33) & (p.noise == 0) & (p.groups[:, 1] < 0.6))[0]
    fit = np.random.default_rng(0).permutation(fit)[:1500]
    value = np.zeros((3, len(fit), side, side, 3), np.float32)
    seen = np.zeros((3, len(fit), side, side), bool)
    for n, k in enumerate(fit):
        skin, ok = p.skin(k)
        colour, ok = colours(skin).astype(np.float32), ok.astype(np.float32)
        soft = [blurred(colour, ok, s, 1e-3) for s in BANDS]
        inner = cv2.erode(ok, np.ones((5, 5)))
        for b in range(3):
            d = soft[b] - soft[b + 1]
            square = np.stack([d[..., 0] ** 2, d[..., 1] ** 2, d[..., 0] * d[..., 1]], -1)
            value[b, n], share = fl.shrunk(square, inner, side)
            seen[b, n] = share > 0.4
    out = np.zeros((3, side, side, 3), np.float32)
    for b in range(3):
        v = np.where(seen[b][..., None], value[b], np.nan)
        most = np.abs(np.nanmedian(v, 0) * 4 + 1e-7) + 6e-5
        out[b] = np.nanmean(np.where(np.abs(v) <= most, v, np.nan), 0)
    return np.nan_to_num(out), seen.sum(1) > LEAST_PHOTOS


def bare_lips(p, lips):
    """The covariance of (r/g, b/g) of lips with nothing on them, from one person to the next."""
    core = lips > 0.9
    found = []
    for k in np.where((p.lip_makeup == 0) & (p.groups[:, 1] < 0.5))[0]:
        here = core & (p.seen[k] > 0)
        if here.sum() > 12:
            found.append(np.median(p.y[k][here], 0))
    off = np.array(found) - np.median(found, 0)
    off = off[(np.abs(off) < 3 * 1.4826 * np.median(np.abs(off), 0)).all(1)]
    return np.cov(off[:, 1:].T) * BARE_LIPS_OWN


def main():
    folder = sys.argv[1]
    p = Photos(folder)
    tone = (p.groups @ TONES) / p.groups.sum(1)
    own = fl.traits(p.sex, p.age, tone, (p.groups[:, 3] + p.groups[:, 4]) / p.groups.sum(1))
    beside = np.stack([p.smile, p.eye_makeup, p.lip_makeup], -1).astype(np.float32)
    x = np.concatenate([own[:, :6], beside, own[:, 6:]], 1)
    w = weights(p)
    print("%d photos: %d women, %d men" % (len(x), (p.sex > 0).sum(), (p.sex < 0).sum()))
    raw, known = regress(p, x, w)
    maps = fl.filled(raw.reshape(T, T, -1), known, 0.6).reshape(raw.shape)
    for k in (2, 4, 5, 10):  # (what few photos tell: smoother)
        maps[:, :, k] = cv2.GaussianBlur(maps[:, :, k], (0, 0), 1.6)
    here = np.where(known.reshape(-1))[0]
    light = np.zeros((T * T, x.shape[1], 1), np.float32)
    light[here] = solve(x, p.y.reshape(len(x), -1, 3)[:, here, :1], p.seen.reshape(len(x), -1)[:, here] * w[:, None], RIDGE)
    light = fl.mirrored(fl.filled(light.reshape(T, T, -1), known, 0.6))
    lips = np.zeros((fl.SIDE, fl.SIDE), np.uint8)
    cv2.fillPoly(lips, [np.round(p.places[list(fl.MOUTH_OUTLINE)] * fl.SIDE - 0.5).astype(np.int32)], 1)
    lips = cv2.resize(lips, (T, T), interpolation=cv2.INTER_AREA) > 0
    soft_lips = fl.mirrored(cv2.GaussianBlur(lips.astype(np.float32), (0, 0), 0.8))
    cov, cov_known = mottling(p)
    under = fl.discs(p.places, (*fl.UNDER_EYES, 119, 348, 118, 347), 5).astype(np.float32)
    under = cv2.GaussianBlur(under, (0, 0), 2.5)
    np.savez(os.path.join(folder, "photos_model.npz"), maps=fl.mirrored(maps)[:, :, OWN], light=light[:, :, OWN], lips=soft_lips,
             face=p.face, reference=p.reference & p.face, hidden=p.hidden, bearded=p.bearded, places=p.places,
             tired=tired_eyes(p, x, w, raw, known), under_eyes=under / under.max(), mottling=cov, mottling_known=cov_known,
             bare_lips=bare_lips(p, soft_lips))


if __name__ == "__main__":
    main()
