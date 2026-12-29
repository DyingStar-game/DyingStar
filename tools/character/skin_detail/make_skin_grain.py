#!/usr/bin/env python3
"""The skin's grain: what a painted skin lacks to read as living skin up close -- blood showing unevenly through
it, pigment in specks, pores, a sheen that is not the same everywhere, and a shaven beard's cut hairs. Generated (filtered
noise and scattered dots, nothing photographed), tiling: human_skin.gdshader repeats it over each zone, read at two scales.

    python3 tools/character/skin_detail/make_skin_grain.py .            # writes both
    python3 tools/character/skin_detail/make_skin_grain.py . --measure  # and says what the specks do, band by band

Writes, under assets/_universe/characters/human/skin/ (credit: skin_detail.txt):

skin_detail_grain.png (RGBA, 1024 px; on a face the tile is TILE_MM wide)
  R = blood: mottling, 0.5 = the painted skin; above, more blood shows (redder), below less (paler).
      Blotches of ~8 mm and ~3.5 mm on a face. The body's only: a face's is in its complexion (ComplexionMaps).
  G = pigment: specks and blots, 0.5 = the painted skin; above darker (browner).
  B = pores: 1 = none, lower in a pore's pit (one every ~1 mm; most 0.2 mm wide, one in four 0.5 mm).
  A = sheen: 0.5 = the roughness map's; above rougher, below oilier. Patches of ~2.5 mm.
skin_detail_stubble.png (grey, 512 px, a tile of the same width)
  the hairs of a shaven beard, cut at the skin: 1 = one, 0 = the skin between them; FOLLICLES to the cm2.

The specks' size and contrast are those of skin on photos (tools/character/face_survey/skin_texture_measure.py; the
medians over 184 of FFHQ's, forehead and cheeks): the lightness of what is 0.6 to 1.3 mm wide varies by 1.5 to 2 %, and as
much for 1.3 to 2.5 mm; there are more dark dots than light ones (skewness -0.2), some 15 to the cm2 darker than the skin
around them by 3 %, 5 by 6 % and 1 or 2 by 10 %. What is finer than that is lost on a screen: the grain this one replaces
was 0.9 mm from a speck to the next, and a face showed a third of a photo's texture. The shader draws a third of it on a
face (GRAIN_DARKNESS): all of it in specks is a sponge, the rest is the pores and fine lines' (bake_face_pores.py).

Each noise is white noise band-passed in the frequency domain, each dot is wrapped at the edges: the tiles have no seam.
"""
import argparse
import os

import numpy as np
from PIL import Image

OUT_DIR = "assets/_universe/characters/human/skin"
SIZE = 1024
SEED = 20261211
# How wide a tile is on a face (the shader's grain_scale 6 over a UV square of 260 mm).
TILE_MM = 260.0 / 6.0
# Pores across the tile, their pit's radius (mm), the share of wide ones and theirs, and how dark the deepest are.
PORES_ACROSS = 44
PORE_RADIUS = (0.07, 0.14)
WIDE_PORES = 0.25
WIDE_PORE_RADIUS = (0.18, 0.30)
PORE_DEPTH = 0.9
# Specks: how many to the cm2, their radius (mm, a Gaussian's sigma), how dark (log-normal median and spread).
SPECKS = ((26.0, (0.28, 0.50), 0.066, 0.5), (5.0, (0.55, 1.0), 0.05, 0.4))
# Light ones, fewer: skin a little thinner, scars of a day.
LIGHT_SPECKS = (9.0, (0.35, 0.7), 0.045, 0.4)
# The even noise under them: periods (mm) and how strong (standard deviation of ln lightness).
MOTTLE = ((2.2, 0.026), (4.2, 0.022))
# What one standard deviation of the pigment channel is worth in ln(lightness): the shader's GRAIN_DARKNESS over it.
PIGMENT_SPREAD = 0.13
# A shaven beard: hairs to the cm2 (30 to 45 on a man's chin), their radius and length (mm).
FOLLICLES = 38.0
HAIR_RADIUS = 0.085
HAIR_LENGTH = (0.15, 0.9)
STUBBLE_SIZE = 512


def band_noise(rng, centre, width, size=SIZE):
    """Tiling noise of spatial frequency ~centre (cycles per tile), a log-normal band of that relative width; mean 0,
    standard deviation 1."""
    spectrum = np.fft.fft2(rng.standard_normal((size, size)))
    f = np.fft.fftfreq(size) * size
    radius = np.hypot(f[:, None], f[None, :])
    radius[0, 0] = 1e-6
    band = np.exp(-0.5 * (np.log(radius / centre) / width) ** 2)
    band[0, 0] = 0.0
    noise = np.fft.ifft2(spectrum * band).real
    return noise / noise.std()


def window(size, x, y, reach):
    """The texels around (x, y), wrapped at the edges: their rows, their columns, how far each is from it (dx, dy)."""
    ix, iy = int(round(x)), int(round(y))
    yy, xx = np.mgrid[-reach:reach + 1, -reach:reach + 1]
    return (yy + iy) % size, (xx + ix) % size, xx + ix - x, yy + iy - y


def scatter(rng, count, size, apart):
    """[count] points of a tile, no two nearer than [apart] texels (as far as chance allows)."""
    points = []
    for _ in range(count):
        best, far = None, -1.0
        for _ in range(6):
            p = rng.uniform(0.0, size, 2)
            if not points:
                best = p
                break
            d = np.abs(np.array(points) - p)
            d = np.minimum(d, size - d)
            near = np.sqrt((d ** 2).sum(1)).min()
            if near > far:
                best, far = p, near
            if near > apart:
                break
        points.append(best)
    return points


def specks(rng, density, radius_mm, depth, spread):
    """Blots of log-normal darkness, each stretched a little its own way."""
    px = SIZE / TILE_MM
    out = np.zeros((SIZE, SIZE), np.float32)
    count = int(round(density * (TILE_MM / 10.0) ** 2))
    for x, y in scatter(rng, count, SIZE, 0.55 * SIZE / np.sqrt(count)):
        sigma = rng.uniform(*radius_mm) * px
        angle, squeeze = rng.uniform(0.0, np.pi), rng.uniform(1.0, 1.7)
        reach = int(np.ceil(sigma * 3.2))
        rows, cols, dx, dy = window(SIZE, x, y, reach)
        u = (dx * np.cos(angle) + dy * np.sin(angle)) / sigma
        v = (dy * np.cos(angle) - dx * np.sin(angle)) * squeeze / sigma
        out[rows, cols] += depth * np.exp(rng.normal(0.0, spread)) * np.exp(-0.5 * (u * u + v * v))
    return out


def pores(rng):
    """Pits on a jittered grid, wrapped at the tile's edges: 1 away from any, lower in one."""
    px = SIZE / TILE_MM
    out = np.ones((SIZE, SIZE), np.float32)
    pitch = SIZE / PORES_ACROSS
    for row in range(PORES_ACROSS):
        for col in range(PORES_ACROSS):
            if rng.random() < 0.15:  # skin is not a grid: some cells hold none
                continue
            x = (col + 0.5 + (row % 2) * 0.5 + rng.uniform(-0.42, 0.42)) * pitch
            y = (row + 0.5 + rng.uniform(-0.42, 0.42)) * pitch
            wide = rng.random() < WIDE_PORES
            sigma = rng.uniform(*(WIDE_PORE_RADIUS if wide else PORE_RADIUS)) * px
            depth = PORE_DEPTH * rng.uniform(0.35, 1.0) * (0.75 if wide else 1.0)
            rows, cols, dx, dy = window(SIZE, x, y, int(np.ceil(sigma * 3.0)))
            out[rows, cols] = np.minimum(out[rows, cols], 1.0 - depth * np.exp(-0.5 * (dx * dx + dy * dy) / sigma ** 2))
    return out


def stubble(rng):
    """Cut hairs: a dot each, drawn out along the way it lay."""
    px = STUBBLE_SIZE / TILE_MM
    out = np.zeros((STUBBLE_SIZE, STUBBLE_SIZE), np.float32)
    count = int(round(FOLLICLES * (TILE_MM / 10.0) ** 2))
    lean = band_noise(rng, 2.0, 0.4, STUBBLE_SIZE) * 0.7  # neighbours lie the same way
    for x, y in scatter(rng, count, STUBBLE_SIZE, 0.7 * STUBBLE_SIZE / np.sqrt(count)):
        angle = np.pi / 2.0 + lean[int(y) % STUBBLE_SIZE, int(x) % STUBBLE_SIZE] + rng.normal(0.0, 0.35)
        length = rng.uniform(*HAIR_LENGTH) * px
        width = HAIR_RADIUS * rng.uniform(0.8, 1.3) * px
        rows, cols, dx, dy = window(STUBBLE_SIZE, x, y, int(np.ceil(length + width * 3.0)))
        along = dx * np.cos(angle) + dy * np.sin(angle)
        across = dy * np.cos(angle) - dx * np.sin(angle)
        past = np.maximum(np.abs(along) - length * 0.5, 0.0)
        ink = rng.uniform(0.55, 1.0) * np.exp(-0.5 * (past ** 2 + across ** 2) / width ** 2)
        out[rows, cols] = np.maximum(out[rows, cols], ink)
    return np.clip(out, 0.0, 1.0)


def centred(noise, spread):
    """A mean-0 noise as a 0..1 channel around 0.5: one standard deviation = spread."""
    return np.clip(0.5 + noise * spread, 0.0, 1.0)


def darkness(rng):
    """The specks: how much darker each texel is than the skin, in ln(lightness), mean 0."""
    dark = np.zeros((SIZE, SIZE), np.float32)
    for period, strength in MOTTLE:
        dark += band_noise(rng, TILE_MM / period, 0.35) * strength
    for kind in SPECKS:
        dark += specks(rng, *kind)
    dark -= specks(rng, *LIGHT_SPECKS)
    return dark - dark.mean()


def measure(dark):
    """What a photo's texture is told by (skin_texture_measure.py), of the specks as a camera sees them."""
    pixel = 63.0 / 240.0
    side = int(round(TILE_MM / pixel))
    small = np.asarray(Image.fromarray(-dark.astype(np.float32)).resize((side, side), Image.BOX))
    f = np.fft.fftfreq(side)
    r2 = f[:, None] ** 2 + f[None, :] ** 2
    spectrum = np.fft.fft2(small)
    blurred = [np.fft.ifft2(spectrum * np.exp(-2.0 * np.pi ** 2 * s * s * r2)).real for s in (1.2, 2.4, 4.8, 9.6)]
    for name, near, far in zip(("0.6-1.3", "1.3-2.5", "2.5-5"), blurred, blurred[1:]):
        band = near - far
        spread = band.std()
        print(f"  {name:8} mm: contrast {spread:.4f}, skewness {(band ** 3).mean() / spread ** 3:+.2f},"
                f" kurtosis {(band ** 4).mean() / spread ** 4:.1f}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root", nargs="?", default=".")
    ap.add_argument("--measure", action="store_true")
    args = ap.parse_args()
    rng = np.random.default_rng(SEED)
    blood = 0.75 * band_noise(rng, 9.0, 0.5) + 0.5 * band_noise(rng, 21.0, 0.5)
    # Blood gathers: a few stronger blotches over a quieter ground (skewed, not a symmetric noise).
    blood = blood / blood.std()
    blood = blood + 0.35 * np.clip(blood, 0.0, None) ** 2
    blood -= blood.mean()
    dark = darkness(rng)
    sheen = band_noise(rng, 28.0, 0.7)
    print(f"specks: one standard deviation = {dark.std():.4f} of ln(lightness)")
    if args.measure:
        measure(dark)
    image = np.stack([centred(blood / blood.std(), 0.17), centred(dark / dark.std(), PIGMENT_SPREAD), pores(rng),
            centred(sheen, 0.17)], axis=-1)
    path = os.path.join(args.root, OUT_DIR, "skin_detail_grain.png")
    Image.fromarray((image * 255.0 + 0.5).astype(np.uint8), "RGBA").save(path)
    print(path)
    path = os.path.join(args.root, OUT_DIR, "skin_detail_stubble.png")
    Image.fromarray((stubble(rng) * 255.0 + 0.5).astype(np.uint8), "L").save(path)
    print(path)


if __name__ == "__main__":
    main()
