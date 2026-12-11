#!/usr/bin/env python3
"""The skin's grain: what a painted skin lacks to read as living skin up close -- blood showing unevenly through
it, pigment in specks, pores, a sheen that is not the same everywhere. Generated (filtered noise, nothing
photographed), tiling: human_skin.gdshader repeats it over each zone and reads it at two scales.

    python3 tools/character/skin_detail/make_skin_grain.py .

Writes assets/_universe/characters/human/skin/skin_detail_grain.png (RGBA, 1024 px, credit: skin_detail.txt):

  R = blood: mottling, 0.5 = the painted skin; above, more blood shows (redder), below less (paler).
      Blotches of ~8 mm and ~3.5 mm on a face (the tile repeated GRAIN_REPEAT times over its UV square).
  G = pigment: specks of ~1.5 mm, 0.5 = the painted skin; above darker (melanin).
  B = pores: 1 = none, lower in a pore's pit (a dot ~0.2-0.4 mm, one every ~0.7 mm).
  A = sheen: 0.5 = the roughness map's; above rougher, below oilier. Patches of ~2.5 mm.

Each noise is white noise band-passed in the frequency domain, so the tile repeats without a seam.
"""
import os
import sys

import numpy as np
from PIL import Image

OUT_REL = "assets/_universe/characters/human/skin/skin_detail_grain.png"
SIZE = 1024
SEED = 20261211
# Pores across the tile, their pit's radius (px) and how dark the deepest are.
PORES_ACROSS = 104
PORE_RADIUS = (1.3, 2.6)
PORE_DEPTH = 0.9


def band_noise(rng, centre, width):
    """Tiling noise of spatial frequency ~centre (cycles per tile), a log-normal band of that relative width; mean 0,
    standard deviation 1."""
    spectrum = np.fft.fft2(rng.standard_normal((SIZE, SIZE)))
    f = np.fft.fftfreq(SIZE) * SIZE
    radius = np.hypot(f[:, None], f[None, :])
    radius[0, 0] = 1e-6
    band = np.exp(-0.5 * (np.log(radius / centre) / width) ** 2)
    band[0, 0] = 0.0
    noise = np.fft.ifft2(spectrum * band).real
    return noise / noise.std()


def pores(rng):
    """Pits on a jittered grid, wrapped at the tile's edges: 1 away from any, lower in one."""
    out = np.ones((SIZE, SIZE), dtype=np.float32)
    pitch = SIZE / PORES_ACROSS
    yy, xx = np.mgrid[-4:5, -4:5]
    for row in range(PORES_ACROSS):
        for col in range(PORES_ACROSS):
            if rng.random() < 0.18:  # skin is not a grid: some cells hold none
                continue
            cx = (col + 0.5 + (row % 2) * 0.5 + rng.uniform(-0.38, 0.38)) * pitch
            cy = (row + 0.5 + rng.uniform(-0.38, 0.38)) * pitch
            radius = rng.uniform(*PORE_RADIUS) * (0.7 + 0.6 * rng.random())
            depth = PORE_DEPTH * rng.uniform(0.35, 1.0)
            ix, iy = int(round(cx)), int(round(cy))
            d = np.hypot(xx + ix - cx, yy + iy - cy)
            pit = 1.0 - depth * np.exp(-0.5 * (d / (radius * 0.6)) ** 2)
            ys = (yy + iy) % SIZE
            xs = (xx + ix) % SIZE
            out[ys, xs] = np.minimum(out[ys, xs], pit)
    return out


def centred(noise, spread):
    """A mean-0 noise as a 0..1 channel around 0.5: one standard deviation = spread."""
    return np.clip(0.5 + noise * spread, 0.0, 1.0)


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "."
    rng = np.random.default_rng(SEED)
    blood = 0.75 * band_noise(rng, 9.0, 0.5) + 0.5 * band_noise(rng, 21.0, 0.5)
    # Blood gathers: a few stronger blotches over a quieter ground (skewed, not a symmetric noise).
    blood = blood / blood.std()
    blood = blood + 0.35 * np.clip(blood, 0.0, None) ** 2
    blood -= blood.mean()
    pigment = band_noise(rng, 46.0, 0.7)
    pigment = pigment + 0.5 * np.clip(pigment - 0.8, 0.0, None) ** 2  # the odd darker speck
    pigment -= pigment.mean()
    sheen = band_noise(rng, 28.0, 0.7)
    image = np.stack([centred(blood / blood.std(), 0.17), centred(pigment / pigment.std(), 0.17), pores(rng),
            centred(sheen, 0.17)], axis=-1)
    path = os.path.join(root, OUT_REL)
    Image.fromarray((image * 255.0 + 0.5).astype(np.uint8), "RGBA").save(path)
    print(path)


if __name__ == "__main__":
    main()
