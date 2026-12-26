"""The skin at the edges of the eyes, put right. The painted face's lids are one orange, its eye ends in a large red corner by the nose and
in nothing by the temple; on every photo the first is small, brown and in shade, and a dark wedge goes past the second, where the lids meet:
what the eye reads as the shape of an eye, and what a face is young or old by. Hand-painted rims were wrong by a millimetre and too red (the
face's square is askew there, a millimetre of it down the lower lid being 2.5 seen).

eye_edges.npz is what FFHQ's bare-eyed women and men of 16 to 40 (900 faces: their mean, nobody's) are over our own heads drawn with
their eyes bare, in the logarithm of each colour's light over the cheeks', brought to the face's square by where on it each pixel of our
heads is: "ln" (hundredths; rows down, columns across, red green blue) over "box" (across from, to; down from, to; the other eye is its
mirror). Within 5 mm of the lids' edges only, their colour further; neither under the upper lashes nor on the eyeball, and none of what
the creator's light does. face_survey/eye_field.py makes it again; convert_textures.py paints it in the face's two colours.
"""
import os

import numpy as np
from scipy.ndimage import map_coordinates

DATA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "eye_edges.npz")


def painted(colour):
    """The face's colours (size x size x 3, linear) with the edges of its eyes."""
    if not os.path.exists(DATA):
        return colour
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
    return out
