"""Where a man's beard grows on the neutral head, as 1 998 of FFHQ's men show it.

Each photo's lower face was laid on the neutral head seen from the front (its MediaPipe landmarks on the head's), its
light divided by that of the 1 000 clean-shaven men there: what is left is the beard's darkness. The means of the men
with a goatee and of those with a full beard gave the outlines below, where it is half as dark as at its darkest (mm,
the game's frame: +Y up, the face looks along +Z, x from the middle outwards). Which way its hairs lie was read on the
same photos (BeardGroom.WAY). Photos show no sideburn and no neck: those are drawn by hand on the head.
"""
import numpy as np

# The moustache: its upper edge (x, y: from the nostrils' sill, a notch under the septum, then an arch down past the
# mouth's corners), how far over the lip's red edge its lower one is, where it ends beside the mouth (x) and under what
# height (y) it is what joins it to the chin -- each with how softly.
MOUSTACHE_TOP = ((0, 1583.0), (4, 1586.0), (8, 1587.5), (12, 1587.0), (16, 1584.5), (20, 1582.0), (24, 1580.0), (28, 1578.0),
                 (32, 1575.5), (36, 1571.5), (40, 1566.0), (44, 1558.0))
MOUSTACHE_OVER_LIP = (1.2, 1.2)
MOUSTACHE_END = (38.0, 4.0)
MOUSTACHE_FOOT = (1562.0, 3.5)
# The lips' red edges (the skin texture's): their height at the middle and what x2 adds towards the corners. The lips'
# middle line, half width and half height: kept bare.
UPPER_LIP = (1572.5, -0.016)
LOWER_LIP = (1553.0, 0.0125)
LIPS = (1560.0, 31.0, 13.5)
# The chin's: from the tuft under the lower lip down, a barer patch on each side of the tuft (its middle, half sizes,
# and how much beard grows there), out to a line (y, x), the sides over JOINED_FROM being what joins it to the moustache.
CHIN_TOP = (1549.5, 1.8)
PATCH = (20.0, 1550.0, 9.5, 11.5)
PATCH_KEPT = 0.22
# The chin's ball, thinner in its middle than beside it: how much less, how wide (half), from under the tuft.
CHIN_MIDDLE = (0.35, 13.0)
CHIN_SIDE = ((1504, 27.0), (1512, 31.0), (1522, 37.0), (1532, 41.0), (1548, 41.0), (1560, 37.5), (1568, 37.0), (1576, 33.0))
JOINED_FROM = (1541.0, 3.0)
CHIN_UNDER = (1503.0, 4.0)
# The cheeks: their upper edge seen from the side (z, y), from the moustache's end up to the sideburn's front, which runs
# up into the hair; and what they stop in front of (y, z): the jaw's back, then the lobe, the tragus, the ear's top.
CHEEK_LINE = ((74, 1568.0), (60, 1566.0), (54, 1564.5), (50, 1566.0), (46, 1571.0), (42, 1578.0), (32, 1588.0), (22, 1595.0),
              (14, 1601.0), (9, 1607.0), (6, 1614.0), (5, 1626.0), (5, 1640.0), (7, 1656.0))
CHEEK_SOFT = (4.5, 2.5)  # over the cheek, up the sideburn (from SIDEBURN on)
SIDEBURN = (1596.0, 1608.0)
EAR_LINE = ((1530, -20.0), (1550, -25.0), (1571, -26.0), (1574, -23.0), (1576, -19.0), (1580, -16.0), (1586, -13.5), (1592, -14.0),
            (1600, -17.0), (1610, -20.0), (1620, -21.5), (1630, -27.0), (1637, -38.0), (1660, -38.0))
EAR_SOFT = 1.5
SIDEBURN_TOP = (1648.0, 6.0)  # it fades into the scalp's hair
# The neck: where the skin faces down under the jaw, or lies under the jaw's edge (z, y), to a line over the larynx.
NECK_FACING = (-0.45, -0.75)
JAW_EDGE = ((-40, 1556.0), (-20, 1546.0), (0, 1532.0), (30, 1517.0), (60, 1508.0))
NECK_LINE = ((-40, 1548.0), (-24, 1537.0), (-10, 1523.0), (0, 1512.0), (15, 1501.0), (30, 1492.0), (60, 1484.0))
NECK_SOFT = 5.0


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def rise(edge, soft, x):
    """0 under an edge, 1 over it, half on it."""
    return smoothstep(edge - soft, edge + soft, x)


def table(points, at):
    k, v = np.array(points, float).T
    return np.interp(at, k, v)


def left_of(line, points):
    """How far (signed) 2D points are to the left of a line drawn through [line]'s."""
    line, best, out = np.array(line, float), np.full(len(points), np.inf), np.zeros(len(points))
    for a, b in zip(line[:-1], line[1:]):
        d = b - a
        t = np.clip(((points - a) @ d) / (d @ d), 0.0, 1.0)
        off = points - (a + t[:, None] * d)
        far = np.hypot(off[:, 0], off[:, 1])
        near = far < best
        best[near] = far[near]
        out[near] = (np.sign(d[0] * off[:, 1] - d[1] * off[:, 0]) * far)[near]
    return out


def zones_at(points, normals):
    """How much of each zone of a beard (BeardCut.ZONES: moustache, chin, cheeks, neck) grows at points (n, 3; m) of the
    neutral face: (n, 4), 0..1. What joins the moustache to the chin beside the mouth is in both of theirs."""
    x, y, z = np.abs(points[:, 0]) * 1000.0, points[:, 1] * 1000.0, points[:, 2] * 1000.0
    front = smoothstep(33.0, 48.0, z)
    upper, lower = UPPER_LIP[0] + UPPER_LIP[1] * x ** 2, LOWER_LIP[0] + LOWER_LIP[1] * x ** 2
    lips = ((x / LIPS[1]) ** 2 + ((y - LIPS[0]) / LIPS[2]) ** 2 < 1.0) & (y < upper) & (y > lower) & (z > 50.0)
    foot = rise(*MOUSTACHE_FOOT, y)
    # The moustache.
    arch = (1.0 - rise(table(MOUSTACHE_TOP, x), 2.0, y)) * front
    over_lip = np.where(x > 26.0, 1.0, rise(upper + MOUSTACHE_OVER_LIP[0], MOUSTACHE_OVER_LIP[1], y))
    moustache = arch * over_lip * (1.0 - rise(*MOUSTACHE_END, x)) * foot
    # The chin.
    off = np.hypot((x - PATCH[0]) / PATCH[2], (y - PATCH[1]) / PATCH[3])
    grown = 1.0 - (1.0 - PATCH_KEPT) * smoothstep(1.35, 0.6, off)
    # (Under the lip's corners it goes on up to the lip.)
    grown = np.where((y > PATCH[1]) & (x < PATCH[0]), 1.0 - (1.0 - PATCH_KEPT) * smoothstep(9.0, 13.0, x), grown)
    side = table(CHIN_SIDE, y)
    inside = 1.0 - rise(side, 4.0, x)
    beside = smoothstep(24.5, 31.5, x) * arch
    chin = np.maximum((1.0 - rise(*CHIN_TOP, y)) * grown, beside) * inside * rise(*CHIN_UNDER, y) * smoothstep(20.0, 36.0, z)
    chin *= np.where(y > MOUSTACHE_FOOT[0], 1.0 - foot, 1.0)
    chin *= 1.0 - CHIN_MIDDLE[0] * np.exp(-(x / CHIN_MIDDLE[1]) ** 2) * smoothstep(1541.0, 1533.0, y) * smoothstep(1506.0, 1514.0, y)
    moustache = np.maximum(moustache, beside * inside * rise(*JOINED_FROM, y) * (1.0 - foot))
    # The cheeks and the neck.
    soft = CHEEK_SOFT[0] + (CHEEK_SOFT[1] - CHEEK_SOFT[0]) * smoothstep(*SIDEBURN, y)
    jaw = smoothstep(-soft, soft, left_of(CHEEK_LINE, np.stack([z, y], 1))) * rise(table(EAR_LINE, y), EAR_SOFT, z)
    jaw *= rise(table(NECK_LINE, z), NECK_SOFT, y) * (1.0 - rise(*SIDEBURN_TOP, y))
    jaw *= np.where(z > 20.0, 1.0 - inside, 1.0)
    under = np.maximum(smoothstep(*NECK_FACING, normals[:, 1]), 1.0 - rise(table(JAW_EDGE, z), 6.0, y))
    out = np.stack([moustache, chin, jaw * (1.0 - under), jaw * under], 1)
    out[lips] = 0.0
    return np.clip(out, 0.0, 1.0)
