"""The body of a take as bones of constant length, laid on every camera's 2D points at once.

Triangulated one by one, the joints ignore that a bone does not change length. It shows where the detector is wrong:
on a person bent down to the floor it draws the hips on the belt or in the middle of the back, each camera its own way,
and the thighs came out 40 to 56 cm long (44 standing), one hip missing for ten frames. The character's thighs do keep
their length: its planted feet slid by 15 cm. And a point takes two cameras to be triangulated: with one ear seen by
one camera, the other by another, that person had no head for three seconds. Here the points from the head to the toes
are found together:
  - each lands as near as it can to where every camera reads it, the hips and shoulders (which no camera reads the same
    way twice) with much less say than the knees and ankles, a view far from the others with less and less;
  - bones keep the length measured on the take, left and right alike, and the head its shape; the trunk, the neck and
    the shoulders' width give a little (a back rounds, shoulders reach forward);
  - the motion is smooth, but a sudden change of speed (a clap, a heel that strikes) costs no more than a mild one and
    stays sharp. Where a joint is not seen, its bones and the frames around it say where it is.

Solved over the whole take by Gauss-Newton, banded in time: a few seconds.
"""
import numpy as np
from scipy.linalg import solveh_banded

COUNT = 23  # COCO-WholeBody points 0 (nose) to 22 (right heel)
SIZE = 3 * COUNT

# What keeps its length, with its mirror image (one length for both), and how well (m, one sigma).
BONES = (
    ("upper arm", (5, 7), (6, 8), 0.004), ("forearm", (7, 9), (8, 10), 0.004),
    ("thigh", (11, 13), (12, 14), 0.004), ("shin", (13, 15), (14, 16), 0.004), ("hips", (11, 12), None, 0.005),
    ("ankle to heel", (15, 19), (16, 22), 0.005), ("ankle to big toe", (15, 17), (16, 20), 0.008),
    ("ankle to small toe", (15, 18), (16, 21), 0.008), ("heel to big toe", (19, 17), (22, 20), 0.008),
    ("heel to small toe", (19, 18), (22, 21), 0.008), ("toes", (17, 18), (20, 21), 0.005),
    ("shoulders", (5, 6), None, 0.020), ("trunk, side", (5, 11), (6, 12), 0.020),
    ("trunk, across", (5, 12), (6, 11), 0.020),
    ("nose to eye", (0, 1), (0, 2), 0.003), ("eyes", (1, 2), None, 0.003), ("nose to ear", (0, 3), (0, 4), 0.004),
    ("eye to ear", (1, 3), (2, 4), 0.004), ("eye to other ear", (1, 4), (2, 3), 0.004), ("ears", (3, 4), None, 0.004),
    ("ear to shoulder", (3, 5), (4, 6), 0.040), ("ear to other shoulder", (3, 6), (4, 5), 0.040),
)
# How well a camera reads each joint (milliradians: 1 mrad = 2 px in 4K, 3 mm at 3 m). The hips and shoulders are
# guessed under the flesh: standing up already, two cameras put a hip 5 to 10 cm apart.
DATA_SIGMA = np.array([5.0, 5.0, 5.0, 8.0, 8.0]  # nose, eyes, ears
                      + [8.0, 8.0, 4.0, 4.0, 4.0, 4.0]  # shoulders, elbows, wrists
                      + [20.0, 20.0, 4.0, 4.0, 4.0, 4.0] + [5.0] * 6)  # hips, knees, ankles, feet
ROBUST = 2.0  # beyond this many sigmas a reading loses its weight
# Change of speed from one frame to the next (m, at 30 fps) that costs one sigma; past SUDDEN sigmas it is a real one
# and costs hardly more.
ACCEL_SIGMA = np.array([0.004] * 7 + [0.006] * 4 + [0.003] * 2 + [0.006] * 10)
SUDDEN = 2.0
STEPS = 15


def _filled(points):
    """Every joint on every frame: holes bridged in a straight line, the ends held, zero for one never triangulated."""
    out = np.nan_to_num(points)
    frames = np.arange(len(points))
    for joint in range(points.shape[1]):
        good = np.isfinite(points[:, joint]).all(axis=1)
        for axis in range(3 if good.any() else 0):
            out[:, joint, axis] = np.interp(frames, frames[good], points[good, joint, axis])
    return out


def _weighted_median(values, weights):
    order = np.argsort(values)
    share = np.cumsum(weights[order])
    return float(values[order][np.searchsorted(share, 0.5 * share[-1])])


def measure(points, trust):
    """The bones' lengths: over the take, the median that trusts a frame as its views agree (trust (T, COUNT)). NaN: an
    end of it is never triangulated."""
    lengths = []
    for _, left, right, _ in BONES:
        values, weights = [], []
        for pair in (left, right):
            if pair is not None:
                a, b = pair
                length = np.linalg.norm(points[:, a] - points[:, b], axis=1)
                ok = np.isfinite(length)
                values.append(length[ok])
                weights.append(np.minimum(trust[ok, a], trust[ok, b]))
        values, weights = np.concatenate(values), np.concatenate(weights) + 1e-9
        lengths.append(_weighted_median(values, weights) if len(values) else np.nan)
    return np.array(lengths)


def fit(cameras, views, points, errors, start, min_score, score_weight, fps):
    """views: per camera (2D points (T, 133, 2), scores (T, 133)), not read under min_score (one per point); points
    (T, COUNT, 3), errors (T, COUNT): the joints triangulated one by one and how far (mrad) their views are from them,
    for the bones' lengths; start (T, COUNT, 3): where to search from (NaN: a hole). Returns the joints (T, COUNT, 3;
    NaN: one never triangulated), the lengths (one per BONES) and how far (mrad) each camera reads each joint from there
    (C, T, COUNT; NaN: not seen)."""
    lengths = measure(points, 1.0 / (4.0 + np.nan_to_num(errors, nan=1e3) ** 2))
    found = np.isfinite(start).all(axis=2).any(axis=0)
    X = _filled(start)
    T = len(X)
    pick = slice(0, COUNT)
    seen, read = [], []
    for camera, (pixels, scores) in zip(cameras, views):
        read.append(camera.undistort(pixels[:, pick].reshape(-1, 2)).reshape(T, COUNT, 2))
        seen.append(np.where(found & (scores[:, pick] >= min_score[pick]), score_weight(scores[:, pick]), 0.0))
    read, seen = np.array(read), np.array(seen)
    R = np.array([c.R for c in cameras])
    t = np.array([c.tvec for c in cameras])
    links = [(*pair, length, 1.0 / sigma ** 2) for (_, left, right, sigma), length in zip(BONES, lengths)
             for pair in (left, right) if pair is not None and found[list(pair)].all()]
    accel_sigma = ACCEL_SIGMA * (30.0 / fps) ** 2
    band = 2 * SIZE  # the change of speed ties a frame to the two before it
    for step in range(STEPS):
        A = np.zeros((T, SIZE, SIZE))
        g = np.zeros((T, SIZE))
        # Where every camera reads the joints.
        local = np.einsum("cij,tkj->ctki", R, X) + t[:, None, None]
        z = np.maximum(local[..., 2], 0.1)
        off = 1000.0 * (local[..., :2] / z[..., None] - read)
        error = np.linalg.norm(off, axis=-1)
        weight = seen / DATA_SIGMA ** 2 / (1.0 + (error / (ROBUST * DATA_SIGMA)) ** 2)
        J = np.zeros(local.shape[:3] + (2, 3))
        J[..., 0, 0] = J[..., 1, 1] = 1000.0 / z
        J[..., 0, 2] = -1000.0 * local[..., 0] / z ** 2
        J[..., 1, 2] = -1000.0 * local[..., 1] / z ** 2
        J = np.einsum("ctkim,cmj->ctkij", J, R)
        blocks = np.einsum("ctk,ctkmi,ctkmj->tkij", weight, J, J)
        pull = np.einsum("ctk,ctkmi,ctkm->tki", weight, J, off)
        for k in range(COUNT):
            s = slice(3 * k, 3 * k + 3)
            A[:, s, s] += blocks[:, k] + 1e-3 * np.eye(3)
            g[:, s] -= pull[:, k]
        # The bones' lengths.
        for a, b, length, stiff in links:
            way = X[:, a] - X[:, b]
            now = np.linalg.norm(way, axis=1)
            way /= np.maximum(now, 1e-6)[:, None]
            outer = stiff * way[:, :, None] * way[:, None, :]
            force = stiff * (now - length)[:, None] * way
            sa, sb = slice(3 * a, 3 * a + 3), slice(3 * b, 3 * b + 3)
            A[:, sa, sa] += outer
            A[:, sb, sb] += outer
            A[:, sa, sb] -= outer
            A[:, sb, sa] -= outer
            g[:, sa] -= force
            g[:, sb] += force
        # Into bands (upper form: band[u + i - j, j] = A[i, j]), then the changes of speed.
        ab = np.zeros((band + 1, T * SIZE))
        for i in range(SIZE):
            for j in range(i, SIZE):
                ab[band + i - j, j::SIZE] = A[:, i, j]
        rhs = g.reshape(-1).copy()
        course = X[2:] - 2.0 * X[1:-1] + X[:-2]
        size = np.linalg.norm(course, axis=2) / accel_sigma
        w = np.repeat(1.0 / (1.0 + (size / SUDDEN) ** 2) / accel_sigma ** 2, 3, axis=1)  # (T - 2, SIZE)
        # What ties a frame to itself, to the one before it, to the one before that.
        by_frame = [ab[band - shift * SIZE].reshape(T, SIZE) for shift in (0, 1, 2)]
        for i, a in enumerate((1.0, -2.0, 1.0)):
            rhs.reshape(T, SIZE)[i:T - 2 + i] -= a * w * course.reshape(T - 2, SIZE)
            for j, b in enumerate((1.0, -2.0, 1.0)[:i + 1]):
                by_frame[i - j][i:T - 2 + i] += a * b * w
        move = solveh_banded(ab, rhs, check_finite=False).reshape(T, COUNT, 3)
        X += move
        if np.abs(move).max() < 1e-4:
            break
    local = np.einsum("cij,tkj->ctki", R, X) + t[:, None, None]
    with np.errstate(divide="ignore", invalid="ignore"):
        error = 1000.0 * np.linalg.norm(local[..., :2] / local[..., 2:3] - read, axis=-1)
    X[:, ~found] = np.nan
    return X, lengths, np.where(seen > 0, error, np.nan)
