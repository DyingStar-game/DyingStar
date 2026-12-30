"""The tileable micro-grain texture of Nova's ground: one RGBA image, made from nothing but a seed.

    python tools/nova/make_grain_texture.py [out_dir]

Writes tex_nova_grain.png and tex_nova_grain.txt into out_dir (default
assets/_universe/_shared/materials/mat_nova_grain). Every channel is data, not colour:
    R, G  the grains' normal (x, y, OpenGL convention, 0.5 = flat),
    B     the grains' brightness around 0.5 (a few dark and light mineral grains, darker gaps),
    A     the height (0 = the gaps between grains, 1 = the top of the tallest).
The image wraps on both axes. Its scale is set in game ("ground/grain_tile_cm", 20 cm by default): fine
grains of about 1.2 mm, scattered coarse grains and shell bits of 4 to 6 mm, and a lumpy surface of about
1 and 3 cm, which is what still reads at eye height when the single grains are below a pixel.
"""
import os
import sys

import numpy as np
from PIL import Image

SIZE = 1024
SEED = 7
# Grains across the tile, and the part of the coarse cells that hold a coarse grain.
FINE_CELLS = 170
COARSE_CELLS = 40
COARSE_SHARE = 0.1
# Lumps of the surface: cells across the tile, and their height against a fine grain's.
LUMP_CELLS = (18, 7)
LUMP_HEIGHT = (0.9, 1.6)
# Slope of the normal map: tilt of one unit of height per pixel.
NORMAL_GAIN = 2.2


def grains(rng, cells, radius_share, keep, rough=None):
    """Jittered-grid grains on the torus: (dome height, grain id, kept) per pixel. [param rough], a field
    of 0..1 per pixel, bends the grains' outlines (no perfect discs)."""
    jitter = rng.random((cells, cells, 2))
    rand = rng.random((cells, cells, 3))
    present = rng.random((cells, cells)) < keep
    px = (np.arange(SIZE) + 0.5) * cells / SIZE
    gx, gy = np.meshgrid(px, px, indexing='xy')
    cx = np.floor(gx).astype(int)
    cy = np.floor(gy).astype(int)
    best = np.full((SIZE, SIZE), 1e9)
    bid = np.zeros((SIZE, SIZE, 2), dtype=int)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            ix = (cx + dx) % cells
            iy = (cy + dy) % cells
            ok = present[iy, ix]
            centre_x = cx + dx + jitter[iy, ix, 0]
            centre_y = cy + dy + jitter[iy, ix, 1]
            d = np.hypot(gx - centre_x, gy - centre_y) / (0.5 + 0.5 * rand[iy, ix, 0])
            d = np.where(ok, d, 1e9)
            closer = d < best
            best = np.where(closer, d, best)
            bid[..., 0] = np.where(closer, ix, bid[..., 0])
            bid[..., 1] = np.where(closer, iy, bid[..., 1])
    r = radius_share
    if rough is not None:
        best = best * (0.75 + 0.5 * rough)
    # A flattened dome: sand grains are worn, a sphere reads as a bead.
    dome = np.clip(1.0 - (best / r) ** 2, 0.0, 1.0) ** 0.8
    own = rand[bid[..., 1], bid[..., 0]]
    return dome * (0.6 + 0.4 * own[..., 1]), own[..., 2], best < r


def lumps(rng, cells):
    """Smooth periodic value noise of [param cells] cells across the tile, in 0..1."""
    lattice = rng.random((cells, cells))
    t = (np.arange(SIZE) + 0.5) * cells / SIZE
    i = np.floor(t).astype(int)
    f = t - i
    f = f * f * (3.0 - 2.0 * f)
    i0 = i % cells
    i1 = (i + 1) % cells
    rows = lattice[i0][:, i0] * (1 - f)[None, :] + lattice[i0][:, i1] * f[None, :]
    rows1 = lattice[i1][:, i0] * (1 - f)[None, :] + lattice[i1][:, i1] * f[None, :]
    return rows * (1 - f)[:, None] + rows1 * f[:, None]


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(__file__), '..', '..', 'assets', '_universe', '_shared', 'materials', 'mat_nova_grain')
    os.makedirs(out_dir, exist_ok=True)
    rng = np.random.default_rng(SEED)
    fine_h, fine_id, fine_in = grains(rng, FINE_CELLS, 0.85, 1.0)
    bend = lumps(rng, 160)
    coarse_h, coarse_id, coarse_in = grains(rng, COARSE_CELLS, 0.5, COARSE_SHARE, bend)
    height = fine_h * 0.35
    height = np.maximum(height, coarse_h * 0.6 + fine_h * 0.1)
    for cells, amp in zip(LUMP_CELLS, LUMP_HEIGHT):
        height += (lumps(rng, cells) - 0.5) * amp
    # Brightness: most grains near the mean, a few dark (heavy minerals) and light (quartz, shell) ones;
    # the gaps between grains a little darker.
    tone = np.where(fine_id < 0.06, 0.22, np.where(fine_id > 0.95, 0.78, 0.47 + (fine_id - 0.5) * 0.12))
    tone = np.where(coarse_in, np.where(coarse_id < 0.3, 0.38, 0.5 + coarse_id * 0.1), tone)
    tone = np.where(fine_in | coarse_in, tone, 0.40)
    tone += 0.5 - tone.mean()
    # Normal from the height, central differences on the torus.
    hx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5 * NORMAL_GAIN
    hy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5 * NORMAL_GAIN
    n = np.stack([-hx, hy, np.ones_like(height)], axis=2)  # image rows go down: y up is minus the row step
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    h01 = (height - height.min()) / max(height.max() - height.min(), 1e-6)
    rgba = np.stack([n[..., 0] * 0.5 + 0.5, n[..., 1] * 0.5 + 0.5, np.clip(tone, 0.0, 1.0), h01], axis=2)
    Image.fromarray((rgba * 255.0 + 0.5).astype(np.uint8), 'RGBA').save(os.path.join(out_dir, 'tex_nova_grain.png'))
    with open(os.path.join(out_dir, 'tex_nova_grain.txt'), 'w', encoding='utf-8', newline='\n') as f:
        f.write('DyingStar - generated by tools/nova/make_grain_texture.py (procedural, seed %d, no source image) '
                '- CC0 1.0\n' % SEED)
    print('ok %s: brightness mean %.3f, coarse grains %.1f %% of the area' % (
        out_dir, tone.mean(), coarse_in.mean() * 100.0))


main()
