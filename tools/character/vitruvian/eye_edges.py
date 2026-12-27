"""The skin at the edges of the eyes, put right. The painted face's lids are one orange, its eye ends in a large red corner by the nose and
in nothing by the temple; on every photo the first is small, brown and in shade, and a dark wedge goes past the second, where the lids meet:
what the eye reads as the shape of an eye, and what a face is young or old by. Hand-painted rims were wrong by a millimetre and too red (the
face's square is askew there, a millimetre of it down the lower lid being 2.5 seen).

eye_edges.npz is what FFHQ's bare-eyed women and men of 16 to 40 (900 faces: their mean, nobody's) are over our own heads drawn with
their eyes bare, in the logarithm of each colour's light over the cheeks', brought to the face's square by where on it each pixel of our
heads is: "ln" (hundredths; rows down, columns across, red green blue) over "box" (across from, to; down from, to; the other eye is its
mirror). Within 5 mm of the lids' edges only, their colour further; neither under the upper lashes nor on the eyeball, and none of what
the creator's light does. face_survey/eye_field.py makes it again; convert_textures.py paints it in the face's two colours.

And the upper lid, from its lashes to its fold (lid_hued()): painted a grey green that no photo could put right, a lid being tucked in
its fold when the eye is open, it was a slate shadow on whoever has a broad one, men too.
"""
import os

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates

DATA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "eye_edges.npz")

# The upper lid on the face's square: half an oval over the lashes' line (its middle and half its width across; that line, how high it
# goes). The other eye's is its mirror.
LID_ACROSS = (0.366, 0.074)
LID_UP = (0.365, 0.048)
# How far about it the skin its hue is taken from is looked at (mm, a bell's deviation), and its own over that skin's (ln of red and of blue
# over green). The lids of 1 500 bare faces of FFHQ's, of 18 to 45 and of every origin, are the hue of the skin over their fold, or hardly
# redder and bluer (0.03 both): drawn, ours are too, the shade they are in, which is red in the game, being taken off here.
SKIN_ABOUT = 6.0
LID_OVER_SKIN = (-0.10, 0.11)
FACE_MM = (278.0, 167.0)  # the face's square about the eyes, across and down


def lid_hued(colour):
    """The face's colours (size x size x 3, linear) with upper lids of the hue of the skin round them, as light as they are."""
    size = colour.shape[0]
    at = (np.arange(size, dtype=np.float32) + 0.5) / size
    across = (np.minimum(at, 1.0 - at) - LID_ACROSS[0]) / LID_ACROSS[1]
    half = np.sqrt(np.clip(1.0 - across * across, 1e-4, 1.0))[None, :]
    top, bottom = (int((LID_UP[0] + way * LID_UP[1] * 1.1) * size) for way in (-1.0, 1.0))
    margin = int(3.0 * SKIN_ABOUT / FACE_MM[1] * size)
    rows = slice(top - margin, bottom + margin)
    band = colour[rows]
    up = (LID_UP[0] - at[rows, None]) / (LID_UP[1] * half)  # 0 along the lashes, 1 where the lid ends
    lid = np.clip((1.05 - up) / 0.3, 0.0, 1.0) * np.clip(up / 0.05 + 1.0, 0.0, 1.0) * (np.abs(across) < 1.0)[None, :]
    lid = lid * lid * (3.0 - 2.0 * lid)
    skin = 1.0 - ((np.abs(up) < 1.1) & (np.abs(across) < 1.0)[None, :]).astype(np.float32)  # neither the eye nor its lids
    ln = np.log(np.maximum(band, 1e-4))
    hues = [ln[..., 0] - ln[..., 1], ln[..., 2] - ln[..., 1]]
    weight = np.maximum(_about(skin, size), 1e-4)
    out = band.copy()
    for channel, hue, over in zip((0, 2), hues, LID_OVER_SKIN):
        out[..., channel] = band[..., 1] * np.exp(hue + (_about(hue * skin, size) / weight + over - hue) * lid)
    light = np.array([0.2126, 0.7152, 0.0722], np.float32)
    done = colour.copy()
    done[rows] = out * ((band @ light) / np.maximum(out @ light, 1e-6))[..., None]
    return done


def _about(values, size):
    """The mean about each point of rows of the face's square, through a bell SKIN_ABOUT wide."""
    step = max(1, size // 512)
    rows, columns = (n - n % step for n in values.shape)
    small = values[:rows, :columns].reshape(rows // step, step, columns // step, step).mean((1, 3))
    small = gaussian_filter(small, [SKIN_ABOUT * size / FACE_MM[1] / step, SKIN_ABOUT * size / FACE_MM[0] / step])
    grid = np.meshgrid(*((np.arange(n, dtype=np.float32) + 0.5) / step - 0.5 for n in values.shape), indexing="ij")
    return map_coordinates(small, grid, order=1, mode="nearest")


def painted(colour):
    """The face's colours (size x size x 3, linear) with the edges of its eyes, then its upper lids."""
    if not os.path.exists(DATA):
        return lid_hued(colour)
    kept = np.load(DATA)
    left, right, top, bottom = kept["box"]
    ln = kept["ln"].astype(np.float32) / 100.0
    size = colour.shape[0]
    at = (np.arange(size, dtype=np.float32) + 0.5) / size
    rows = np.flatnonzero((at > top) & (at < bottom))
    down = (at[rows] - top) / (bottom - top) * ln.shape[0] - 0.5
    out = colour.copy()
    for columns in (np.flatnonzero((at > left) & (at < right)), np.flatnonzero((1.0 - at > left) & (1.0 - at < right))):
        across = (np.minimum(at[columns], 1.0 - at[columns]) - left) / (right - left) * ln.shape[1] - 0.5
        grid = np.meshgrid(down, across, indexing="ij")
        shift = np.stack([map_coordinates(ln[..., c], grid, order=3, mode="nearest") for c in range(3)], -1)
        out[np.ix_(rows, columns)] *= np.exp(shift)
    return lid_hued(out)
