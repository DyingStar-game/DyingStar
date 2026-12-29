"""The holes of a face, which the model has none of: its nostrils end a few millimetres in, as light as the skin round them, and the
corners of its mouth, where lips are tucked in, stood out with a light spot beside each. On photos of young women at rest, their mouths
shut (2026-12-26, 120 corners), a corner is a dark pit that runs out nearly level, at 0.44 of the cheek's light 2 mm out of it, 0.62 at 4
and 0.75 at 6, its colour redder than the skin by 0.78 (ln red over green); nostrils are the darkest of a nose, 0.11 of the cheek's light,
where ours were lighter than their rim, and a nose read as one heavy block.

convert_textures.py paints them in the face's colours, bake_face_ao.py in its shade: both ask here where they are, on the face's square.
"""
import numpy as np

# Where (across: the left one, the other is its mirror; down), and how far.
NOSTRIL_AT = (0.4665, 0.5150)
NOSTRIL_SIZE = (0.0115, 0.0098)
CORNER_AT = (0.384, 0.632)
CORNER_SIZE = (0.007, 0.019, 0.009, 0.010)  # inwards, outwards, up, down
CORNER_CLIMBS = 0.95  # the map is askew there: what goes out of the mouth, a little up, goes up it by so much
# What is left of the skin's colour at the darkest, and of the light that reaches it.
NOSTRIL_TINT = (0.38, 0.32, 0.36)
NOSTRIL_SHADE = 0.25
CORNER_TINT = (0.28, 0.35, 0.46)
CORNER_SHADE = 0.2


def _square(size):
    at = (np.arange(size, dtype=np.float32) + 0.5) / size
    return np.minimum(at, 1.0 - at)[None, :], at[:, None]


def nostrils(size):
    """How much each point of the face's square (size x size) is in a nostril, 0..1."""
    across, down = _square(size)
    away = np.hypot((across - NOSTRIL_AT[0]) / NOSTRIL_SIZE[0], (down - NOSTRIL_AT[1]) / NOSTRIL_SIZE[1])
    inside = 1.0 - np.clip((away - 0.55) / 0.75, 0.0, 1.0)
    return inside * inside * (3.0 - 2.0 * inside)


def mouth_corners(size):
    """The same of a corner of the mouth."""
    across, down = _square(size)
    out = across - CORNER_AT[0]
    low = down - CORNER_AT[1] + CORNER_CLIMBS * np.maximum(-out, 0.0)
    out = out / np.where(out > 0.0, CORNER_SIZE[0], CORNER_SIZE[1])
    low = low / np.where(low < 0.0, CORNER_SIZE[2], CORNER_SIZE[3])
    return np.exp(-(out * out + low * low))


def painted(colour):
    """The face's colours (size x size x 3, linear) with its holes."""
    size = colour.shape[0]
    for mask, tint in ((nostrils(size), NOSTRIL_TINT), (mouth_corners(size), CORNER_TINT)):
        colour = colour * (1.0 - mask[..., None] * (1.0 - np.asarray(tint, np.float32)))
    return colour


def shaded(open_sky):
    """The face's shade (size x size, 1 = open to the sky) with its holes."""
    size = open_sky.shape[0]
    return open_sky * (1.0 - (1.0 - NOSTRIL_SHADE) * nostrils(size)) * (1.0 - (1.0 - CORNER_SHADE) * mouth_corners(size))
