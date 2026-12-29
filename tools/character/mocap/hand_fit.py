"""The two hands of a take as jointed hands of constant size, laid on every camera's 2D points at once.

Triangulating each of a hand's 21 points on its own leaves holes (a finger behind another, two hands that meet: only
one camera sees the point) and lets a bad view bend a finger where no finger bends. Here a hand is one model: a rigid
palm, hinges for the finger joints, bone lengths that stay the same through the take (measured on it, both hands
mirrored), and its pose on every frame is the one that lands best on the points of ALL the cameras together:
  - a point seen by a single camera still counts: the bones around it say how far it is;
  - a view whose points disagree with the others (a hand it cannot see, drawn on the elbow in front of it) loses its
    weight, point by point and as a whole;
  - the pose moves smoothly: a change of speed costs in proportion, not squared, so a still hand is still and a clap
    is still a clap, with no averaging window;
  - joints keep to what a hand can do, and the hand to what its forearm lets it do (a hand seen edge-on by one
    camera reads as well from the back as from the palm: it used to turn right over in four frames and back); what
    no camera sees is bridged by the motion before and after;
  - the two hands do not go through each other, and a point one hand hides from a camera hardly counts there: the
    detector draws the hidden hand on the one in front, with confidence, which turned the palms of a clap 45 deg
    away from each other.

Solved over the whole take by Gauss-Newton (banded in time, the bone lengths as a border): a few seconds a hand.

Hand frame (right hand; the left one is its mirror image): x towards the thumb, y along the middle finger's
metacarpal, z out of the palm. Fingers flex about x towards +z.
"""
import numpy as np
from scipy.linalg import solveh_banded

POINTS = 21
FINGER_BASES = (5, 9, 13, 17)
PALM = (0, 1, 5, 9, 13, 17)

# A relaxed adult hand (m), where the search for this person's hand starts.
PALM_TEMPLATE = np.array([
    [0.025, 0.030, 0.010],  # thumb's first joint
    [0.022, 0.100, 0.002], [0.000, 0.101, 0.000], [-0.020, 0.094, 0.002], [-0.039, 0.081, 0.006]])
LENGTH_TEMPLATE = np.array([
    [0.037, 0.030, 0.029],  # thumb: metacarpal, two phalanges
    [0.034, 0.024, 0.022], [0.035, 0.027, 0.025], [0.032, 0.025, 0.023], [0.025, 0.019, 0.019]])
FAN_DEG = np.array([5.0, 0.0, -5.0, -12.0])  # where a finger points when it is neither spread nor closed in
# The relaxed thumb: along its metacarpal, and where its pad faces.
THUMB_ALONG = np.array([0.55, 0.65, 0.52])
THUMB_PAD = np.array([-0.75, 0.10, 0.60])

# One frame's pose: wrist (3), turn (3), then the angles (rad): 4 x (knuckle flexion, spread, middle joint, end
# joint) for index..little, thumb turn (3), thumb's middle and end joints.
POSE = 27
ANGLES = 21
SHAPE = 28  # 13 palm coordinates (the middle knuckle is on y), 15 lengths

DEG = np.pi / 180.0
FLEX, SPREAD, MIDDLE, END = 0, 1, 2, 3
THUMB = 16  # first thumb angle
REST = np.array([20.0, 0.0, 25.0, 15.0] * 4 + [0.0, 0.0, 0.0, 12.0, 15.0]) * DEG
# How far (deg, one sigma) a joint is from its rest when nothing shows it, and the joints' limits.
REST_SIGMA = np.array([60.0, 9.0, 55.0, 60.0] * 4 + [28.0, 14.0, 28.0, 30.0, 35.0]) * DEG
LOW = np.array([-35.0, -20.0, -3.0, -8.0] * 4 + [-60.0, -30.0, -60.0, -15.0, -20.0]) * DEG
HIGH = np.array([92.0, 20.0, 110.0, 80.0] * 4 + [60.0, 30.0, 60.0, 65.0, 85.0]) * DEG
LIMIT_SIGMA = 3.0 * DEG
END_OF_MIDDLE = 0.6  # the end joint follows the middle one (one tendon bends both)...
END_SIGMA = 14.0 * DEG  # ...give or take this
NEIGHBOUR_SIGMA = 28.0 * DEG  # neighbouring fingers bend alike, give or take this

DATA_SIGMA = 2.0  # milliradians: how well a 2D point is read (2 mrad = 4 px in 4K, 6 mm at 3 m)
ROBUST = (40.0, 25.0, 16.0, 11.0, 8.0, 6.0)  # mrad: a point further off than this loses its weight; tightened...
PASSES = (3, 3, 3, 4, 4, 8)  # ...after this many steps each
VIEW_ROBUST = 9.0  # mrad: a view whose typical point is further off than this loses its weight as a whole
# Change of speed from one frame to the next (at 30 fps) that costs one sigma: wrist (m), turn, angles (rad).
ACCEL_WRIST = 0.0015
ACCEL_TURN = 1.0 * DEG
ACCEL_ANGLE = 2.0 * DEG
HIDDEN_WEIGHT = 0.05  # what a point behind the other hand still counts
HIDDEN_BEHIND = 0.012  # m: further from the camera than the other hand's flesh by this much, it is hidden
# m: two hands read this close to each other by a camera (fully under the first) are one hand read twice: the reading
# of the one behind says nothing, even where that hand would show.
READ_TWICE = (0.010, 0.020)
CONTACT_SIGMA = 0.003  # m: how far into each other the two hands may go, one sigma
ACCEL_ELBOW = 1.5  # beyond this many sigmas the cost grows in proportion, not squared: real gestures are abrupt
# A hand cannot start or stop turning faster than this in one frame (at 30 fps): there the cost is squared again.
TURN_WALL = 14.0 * DEG
TURN_WALL_SIGMA = 2.0 * DEG
# What a forearm lets its hand do (deg, both ways), and how far past it one sigma is: the roll about the forearm
# (supination, pronation; 0: the palm faces the middle of the body with the elbow bent), the wrist bent back / towards
# the palm, and aside (towards the little finger / the thumb).
ROLL_LIMITS = np.array([-95.0, 95.0]) * DEG
FLEX_LIMITS = np.array([-80.0, 80.0]) * DEG
ASIDE_LIMITS = np.array([-45.0, 30.0]) * DEG
WRIST_SIGMA = 5.0 * DEG
START_MARGIN = 10.0 * DEG  # a triangulated palm this far past those limits is not a start
START_TURN = 15.0 * DEG  # nor one that turns faster than this a frame (at 30 fps) from the frames around it
# The elbow's hinge gives the roll its zero: it counts from the first sine of the elbow's bend, fully at the second.
HINGE_SEEN = (0.3, 0.6)


# The flesh round the bones, to keep the two hands out of each other: balls (m) along each bone, given by the two
# points they lie between, how far along, and their radius.
_BONES = [(0, base, share, 0.014) for base in FINGER_BASES for share in (0.0, 0.35, 0.7, 1.0)]
_BONES += [(base + k, base + k + 1, share, radius) for base in FINGER_BASES
           for k, radius in enumerate((0.0095, 0.0085, 0.0075)) for share in (0.5, 1.0)]
_BONES += [(1 + k, 2 + k, share, radius) for k, radius in enumerate((0.012, 0.010, 0.009)) for share in (0.5, 1.0)]
BALL_FROM = np.array([b[0] for b in _BONES])
BALL_TO = np.array([b[1] for b in _BONES])
BALL_SHARE = np.array([b[2] for b in _BONES])
BALL_RADIUS = np.array([b[3] for b in _BONES])


def rotation(v):
    """Rotation matrices (..., 3, 3) of rotation vectors (..., 3)."""
    v = np.asarray(v, np.float64)
    angle = np.linalg.norm(v, axis=-1)[..., None, None]
    x, y, z = v[..., 0], v[..., 1], v[..., 2]
    zero = np.zeros_like(x)
    K = np.stack([np.stack([zero, -z, y], -1), np.stack([z, zero, -x], -1), np.stack([-y, x, zero], -1)], -2)
    small = angle < 1e-6
    safe = np.where(small, 1.0, angle)
    a = np.where(small, 1.0 - angle ** 2 / 6.0, np.sin(safe) / safe)
    b = np.where(small, 0.5 - angle ** 2 / 24.0, (1.0 - np.cos(safe)) / safe ** 2)
    return np.eye(3) + a * K + b * (K @ K)


def rotation_vector(R):
    """Rotation vectors (..., 3) of rotation matrices (..., 3, 3)."""
    cos = np.clip((np.trace(R, axis1=-2, axis2=-1) - 1.0) / 2.0, -1.0, 1.0)
    angle = np.arccos(cos)
    axis = np.stack([R[..., 2, 1] - R[..., 1, 2], R[..., 0, 2] - R[..., 2, 0], R[..., 1, 0] - R[..., 0, 1]], -1)
    sin = np.sin(angle)
    scale = np.where(sin > 1e-6, angle / np.where(sin > 1e-6, 2.0 * sin, 1.0), 0.5)
    return axis * scale[..., None]


def _thumb_rest():
    along = THUMB_ALONG / np.linalg.norm(THUMB_ALONG)
    pad = THUMB_PAD - along * (THUMB_PAD @ along)
    pad /= np.linalg.norm(pad)
    return np.stack([np.cross(along, pad), along, pad], axis=1)  # columns: flexion axis, along, pad


THUMB_REST = _thumb_rest()


def template_shape():
    palm = PALM_TEMPLATE
    return np.concatenate([palm[0], palm[1], palm[2, 1:2], palm[3], palm[4], LENGTH_TEMPLATE.ravel()])


def palm_of(shape):
    """The thumb's first joint and the four knuckles (5, 3)."""
    return np.array([shape[0:3], shape[3:6], [0.0, shape[6], 0.0], shape[7:10], shape[10:13]])


def hand_points(angles, shape):
    """(T, 21, 3) points of a right hand in its own frame, COCO-WholeBody order."""
    T = len(angles)
    palm, lengths = palm_of(shape), shape[13:].reshape(5, 3)
    out = np.zeros((T, POINTS, 3))
    turn = THUMB_REST @ rotation(angles[:, THUMB:THUMB + 3])
    bend = np.zeros(T)
    point = np.broadcast_to(palm[0], (T, 3))
    out[:, 1] = point
    for k in range(3):
        if k > 0:
            bend = bend + angles[:, THUMB + 2 + k]
        point = point + lengths[0, k] * (turn[:, :, 1] * np.cos(bend)[:, None] + turn[:, :, 2] * np.sin(bend)[:, None])
        out[:, 2 + k] = point
    for f in range(4):
        a = angles[:, 4 * f:4 * f + 4]
        side = FAN_DEG[f] * DEG + a[:, SPREAD]  # towards the thumb
        point = np.broadcast_to(palm[1 + f], (T, 3))
        base = FINGER_BASES[f]
        out[:, base] = point
        bend = np.zeros(T)
        for k, joint in enumerate((FLEX, MIDDLE, END)):
            bend = bend + a[:, joint]
            step = np.stack([np.sin(side) * np.cos(bend), np.cos(side) * np.cos(bend), np.sin(bend)], axis=1)
            point = point + lengths[1 + f, k] * step
            out[:, base + 1 + k] = point
    return out


def _derivatives(function, x, step):
    """d function / d x[..., i] by central differences, stacked on a last axis."""
    columns = []
    for i in range(x.shape[-1]):
        d = np.zeros(x.shape[-1])
        d[i] = step
        columns.append((function(x + d) - function(x - d)) / (2.0 * step))
    return np.stack(columns, axis=-1)


def _angle_derivatives(angles, local):
    """d hand_points / d angles (T, 21, 3, 21): each joint turns what lies beyond it about its own axis."""
    T = len(angles)
    out = np.zeros((T, POINTS, 3, ANGLES))
    for f in range(4):
        base = FINGER_BASES[f]
        side = FAN_DEG[f] * DEG + angles[:, 4 * f + SPREAD]
        flex_axis = np.stack([np.cos(side), -np.sin(side), np.zeros(T)], axis=1)
        spread_axis = np.array([0.0, 0.0, -1.0])
        for joint, first, axis in ((FLEX, 0, flex_axis), (SPREAD, 0, spread_axis), (MIDDLE, 1, flex_axis),
                                   (END, 2, flex_axis)):
            beyond = slice(base + first + 1, base + 4)
            arm = local[:, beyond] - local[:, base + first][:, None]
            out[:, beyond, :, 4 * f + joint] = np.cross(np.broadcast_to(axis, (T, 3))[:, None], arm)
    vector = angles[:, THUMB:THUMB + 3]
    turn = THUMB_REST @ rotation(vector)
    for i in range(3):  # the thumb's turn is a rotation vector: its derivative by small differences
        d = np.zeros(3)
        d[i] = 1e-5
        slope = THUMB_REST @ (rotation(vector + d) - rotation(vector - d)) / 2e-5  # (T, 3, 3)
        own = np.swapaxes(turn, 1, 2)[:, None] @ (local[:, 2:5] - local[:, 1][:, None])[..., None]
        out[:, 2:5, :, THUMB + i] = (slope[:, None] @ own)[..., 0]
    for k, joint in ((2, THUMB + 3), (3, THUMB + 4)):
        beyond = slice(k + 1, 5)
        arm = local[:, beyond] - local[:, k][:, None]
        out[:, beyond, :, joint] = np.cross(turn[:, :, 0][:, None], arm)
    return out


def _steady(turns, frames, rate):
    """The longest run of these frames in which the hand never turns faster than rate (rad a frame): their indices."""
    count = len(frames)
    length = np.ones(count, int)
    before = np.full(count, -1)
    for i in range(1, count):
        near = np.arange(max(0, i - 60), i)
        cos = (np.einsum("kij,ij->k", turns[near], turns[i]) - 1.0) / 2.0
        fits = np.arccos(np.clip(cos, -1.0, 1.0)) <= rate * (frames[i] - frames[near]) + 5.0 * DEG
        if fits.any():
            best = near[fits][length[near[fits]].argmax()]
            length[i], before[i] = length[best] + 1, best
    chain = [int(length.argmax())]
    while before[chain[-1]] >= 0:
        chain.append(int(before[chain[-1]]))
    return np.array(chain[::-1])


def _balls(points):
    """Centres (T, B, 3) of the balls round a hand's bones."""
    share = BALL_SHARE[None, :, None]
    return points[:, BALL_FROM] * (1.0 - share) + points[:, BALL_TO] * share


def _priors():
    """Rows A, b of the linear priors A angles ~ b on one frame."""
    rows, values = [], []

    def add(terms, value, sigma):
        row = np.zeros(ANGLES)
        for index, factor in terms:
            row[index] = factor / sigma
        rows.append(row)
        values.append(value / sigma)

    for i in range(ANGLES):
        add([(i, 1.0)], REST[i], REST_SIGMA[i])
    for f in range(4):
        add([(4 * f + END, 1.0), (4 * f + MIDDLE, -END_OF_MIDDLE)], 0.0, END_SIGMA)
    for f in range(3):
        for joint in (FLEX, MIDDLE):
            add([(4 * f + joint, 1.0), (4 * f + 4 + joint, -1.0)], 0.0, NEIGHBOUR_SIGMA)
    return np.array(rows), np.array(values)


PRIOR_A, PRIOR_B = _priors()


class Hand:
    """One hand's pose on every frame, and what the cameras say of it."""

    def __init__(self, side, observed, weight, wrist_observed, wrist_weight, P, shoulder=None, elbow=None):
        self.shoulder, self.elbow = shoulder, elbow  # (T, 3) world, NaN where unknown; None: no arm known
        self.mirror = np.array([-1.0, 1.0, 1.0]) if side == 0 else np.ones(3)
        # Normalised image points (C, T, 22, 2) and their confidence: the hand's 21, then the body model's wrist.
        self.observed = np.concatenate([observed, wrist_observed[:, :, None]], axis=2)
        self.weight = np.concatenate([weight, 0.5 * wrist_weight[:, :, None]], axis=2)
        self.P = P
        self.T = observed.shape[1]
        self.wrist = np.zeros((self.T, 3))
        self.turn = np.tile(np.eye(3), (self.T, 1, 1))
        self.angles = np.tile(REST, (self.T, 1))
        self.view_weight = np.ones(observed.shape[:2])
        self.read_apart = None  # (C, T): how far from the other hand's points this one's were read (normalised units)
        self.error = None

    def start_from(self, X, valid, wrist3d, shape, fps):
        """Lay the palm on the triangulated points where there are enough of them, bridge the rest. A palm its
        forearm could not hold that way, or that would have to spin to get there from the frames around it, was
        misread: starting from it, the fit keeps a full turn of the hand that nothing undoes afterwards."""
        model = hand_points(REST[None], shape)[0] * self.mirror
        good = []
        turns = np.zeros((self.T, 3, 3))
        for t in range(self.T):
            idx = [k for k in PALM if valid[t, k]]
            if len(idx) < 4 or not ({5, 17} & set(idx)):
                continue
            a, b = model[idx], X[t, idx]
            ca, cb = a.mean(axis=0), b.mean(axis=0)
            u, _, vt = np.linalg.svd((a - ca).T @ (b - cb))
            R = vt.T @ np.diag([1.0, 1.0, np.sign(np.linalg.det(vt.T @ u.T))]) @ u.T
            if np.sqrt((((a - ca) @ R.T - (b - cb)) ** 2).sum(axis=1).mean()) > 0.02:
                continue
            turns[t], self.wrist[t] = R, cb - R @ ca
            good.append(t)
        if len(good) < 2:
            return False
        good = np.array(good)
        if self.elbow is not None:
            self.turn[good] = turns[good]
            (roll, _), (flexion, _), (aside, _), known = self.wrist_angles()
            possible = np.ones(self.T, bool)
            for angle, limits, share in ((roll, ROLL_LIMITS, known), (flexion, FLEX_LIMITS, 1.0),
                                         (aside, ASIDE_LIMITS, 1.0)):
                past = np.abs(angle - np.clip(angle, limits[0], limits[1])) * share
                possible &= ~(np.nan_to_num(past) > START_MARGIN)
            good = good[possible[good]]
        good = good[_steady(turns[good], good, START_TURN * 30.0 / fps)] if len(good) > 1 else good
        if len(good) < 2:
            return False
        times = np.arange(self.T)
        # The holes: the turn between its neighbours', the wrist from the body's.
        low = np.clip(np.searchsorted(good, times, side="right") - 1, 0, len(good) - 1)
        high = np.clip(low + 1, 0, len(good) - 1)
        span = np.maximum(good[high] - good[low], 1)
        share = np.clip((times - good[low]) / span, 0.0, 1.0)
        between = rotation_vector(np.swapaxes(turns[good[low]], 1, 2) @ turns[good[high]])
        self.turn = turns[good[low]] @ rotation(between * share[:, None])
        hole = np.ones(self.T, bool)
        hole[good] = False
        for d in range(3):
            self.wrist[:, d] = np.interp(times, good, self.wrist[good, d])
        known = hole & np.isfinite(wrist3d).all(axis=1)
        self.wrist[known] = wrist3d[known]
        return True

    def world(self, local):
        return self.wrist[:, None] + (local * self.mirror) @ np.swapaxes(self.turn, 1, 2)

    def reproject(self, points):
        """Normalised image points (C, T, K, 2) and their derivative by the world point (C, T, K, 2, 3)."""
        cam = np.einsum("cij,tkj->ctki", self.P[:, :, :3], points) + self.P[:, None, None, :, 3]
        z = np.maximum(cam[..., 2], 0.05)
        uv = cam[..., :2] / z[..., None]
        R = self.P[:, None, None, :, :3]
        d = (R[..., :2, :] - uv[..., None] * R[..., 2:3, :]) / z[..., None, None]
        return uv, d

    def normal_equations(self, shape, robust, use_views, with_shape=True, other=None):
        """Gauss-Newton blocks of the frames' poses and, with_shape, their coupling with the shape and its own.
        other: the other hand's (points, palm normal), to stay out of."""
        local = hand_points(self.angles, shape)
        d_angles = _angle_derivatives(self.angles, local)  # (T, 21, 3, 21)
        T = self.T
        points = self.world(local)
        J = np.zeros((T, POINTS + 1, 3, POSE + (SHAPE if with_shape else 0)))
        J[:, :, 0, 0] = J[:, :, 1, 1] = J[:, :, 2, 2] = 1.0
        mirrored = local * self.mirror
        for i in range(3):
            J[:, :POINTS, :, 3 + i] = np.cross(np.eye(3)[i], mirrored) @ np.swapaxes(self.turn, 1, 2)
        Rm = (self.turn * self.mirror)[:, None]
        J[:, :POINTS, :, 6:POSE] = Rm @ d_angles
        if with_shape:
            J[:, :POINTS, :, POSE:] = Rm @ _derivatives(lambda s: hand_points(self.angles, s), shape, 1e-6)
        points = np.concatenate([points, points[:, :1]], axis=1)  # the body's wrist is the hand's
        uv, d_uv = self.reproject(points)
        residual = (uv - self.observed) * 1000.0
        error = np.linalg.norm(residual, axis=-1)
        self.error = error
        self._weigh_views(error, robust)
        weight = self.weight / (1.0 + (error / robust) ** 2) ** 2 / DATA_SIGMA ** 2
        # The last point is the body model's wrist: read on its own, it holds where the hand's reading is wrong.
        weight[:, :, :POINTS] *= self.view_weight[:, :, None]
        if other is not None:
            weight[:, :, :POINTS] *= self._behind(points[:, :POINTS], other[0])
        if use_views is not None:
            weight = weight * use_views[:, None, None]
        C = len(self.P)
        Jd = (d_uv @ J[None]) * 1000.0  # (C, T, 22, 2, P + S)
        root = np.sqrt(weight)[..., None]
        r = np.moveaxis(residual * root, 0, 1).reshape(T, C * (POINTS + 1) * 2)
        Jd = np.moveaxis(Jd * root[..., None], 0, 1).reshape(T, C * (POINTS + 1) * 2, J.shape[-1])
        H = np.swapaxes(Jd, 1, 2) @ Jd
        g = (np.swapaxes(Jd, 1, 2) @ r[..., None])[..., 0]
        # What a hand can do.
        a = slice(6, POSE)
        H[:, a, a] += PRIOR_A.T @ PRIOR_A
        g[:, a] += (self.angles @ PRIOR_A.T - PRIOR_B) @ PRIOR_A
        for bound, sign in ((LOW, -1.0), (HIGH, 1.0)):
            over = np.maximum(0.0, sign * (self.angles - bound))
            H[:, range(6, POSE), range(6, POSE)] += (over > 0) / LIMIT_SIGMA ** 2
            g[:, a] += sign * over / LIMIT_SIGMA ** 2
        if self.elbow is not None:
            self._hang_from_forearm(H, g)
        if other is not None:
            self._stay_out(points[:, :POINTS], J[:, :POINTS], other, H, g)
        return H, g

    def wrist_angles(self):
        """How the hand sits on its forearm (rad): roll (pronation > 0), flexion (towards the palm > 0), aside
        (towards the thumb > 0), each (T,), with its derivative by the hand's own turn (T, 3), and how much the elbow
        is bent enough to give the roll a zero (T,). NaN where the elbow is not known."""
        forearm = self.wrist - self.elbow
        forearm = forearm / np.linalg.norm(forearm, axis=1, keepdims=True)
        # The forearm seen from the hand: (0, 1, 0) for a straight wrist.
        c = (forearm[:, None] @ self.turn)[:, 0]
        dc = np.cross(c[:, None], np.eye(3))  # by each turn: (T, 3 turns, 3)
        thumb = self.mirror[0]
        flat = np.maximum(c[:, 1] ** 2 + c[:, 2] ** 2, 1e-4)
        flexion = np.arctan2(-c[:, 2], c[:, 1])
        d_flexion = (-c[:, None, 1] * dc[:, :, 2] + c[:, None, 2] * dc[:, :, 1]) / flat[:, None]
        aside = np.arctan2(-thumb * c[:, 0], np.sqrt(flat))
        d_aside = -thumb * dc[:, :, 0] / np.sqrt(flat)[:, None]
        # The roll: what is left of the hand's turn once the wrist is straightened by the shortest way.
        along, palm = self.turn[:, :, 1], self.turn[:, :, 2]
        v = np.cross(along, forearm)
        cos = np.maximum((along * forearm).sum(axis=1), -0.9)[:, None]
        palm = palm + np.cross(v, palm) + np.cross(v, np.cross(v, palm)) / (1.0 + cos)
        upper = self.elbow - self.shoulder
        hinge = np.cross(upper / np.linalg.norm(upper, axis=1, keepdims=True), forearm)
        bent = np.linalg.norm(hinge, axis=1)
        inwards = -thumb * hinge / np.maximum(bent, 1e-6)[:, None]  # towards the middle of the body
        roll = -thumb * np.arctan2((np.cross(inwards, palm) * forearm).sum(axis=1), (inwards * palm).sum(axis=1))
        d_roll = -thumb * (((along + forearm) / (1.0 + cos))[:, None] @ self.turn)[:, 0]
        known = np.clip((bent - HINGE_SEEN[0]) / (HINGE_SEEN[1] - HINGE_SEEN[0]), 0.0, 1.0)
        return (roll, d_roll), (flexion, d_flexion), (aside, d_aside), known

    def _hang_from_forearm(self, H, g):
        """Keep the hand to what its forearm and wrist can do."""
        roll, flexion, aside, known = self.wrist_angles()
        turn = slice(3, 6)
        for (angle, slope), limits, share in ((roll, ROLL_LIMITS, known), (flexion, FLEX_LIMITS, 1.0),
                                              (aside, ASIDE_LIMITS, 1.0)):
            over = angle - np.clip(angle, limits[0], limits[1])
            pull = np.where(np.isfinite(over), (over != 0.0) * share / WRIST_SIGMA ** 2, 0.0)
            slope, over = np.nan_to_num(slope), np.nan_to_num(over)
            H[:, turn, turn] += pull[:, None, None] * slope[:, :, None] * slope[:, None, :]
            g[:, turn] += (pull * over)[:, None] * slope

    def _behind(self, points, others):
        """HIDDEN_WEIGHT where the other hand stands between a camera and a point (C, T, 21), or was read in this
        one's place; 1 elsewhere."""
        out = np.ones((len(self.P), self.T, POINTS))
        close = np.nonzero(np.linalg.norm(points[:, 9] - others[:, 9], axis=1) < 0.30)[0]
        if close.size == 0:
            return out
        balls = _balls(others[close])
        for c, P in enumerate(self.P):
            eye = -P[:, :3].T @ P[:, 3]
            away, other_away = (np.linalg.norm(p[close, 9] - eye, axis=1) for p in (points, others))
            apart = (self.read_apart[c, close] * away - READ_TWICE[0]) / (READ_TWICE[1] - READ_TWICE[0])
            own = np.where(away > other_away, np.clip(apart, HIDDEN_WEIGHT, 1.0), 1.0)
            to_point = points[close] - eye
            far = np.linalg.norm(to_point, axis=-1)
            to_ball = balls - eye
            near = np.linalg.norm(to_ball, axis=-1)
            cos = np.einsum("fkd,fbd->fkb", to_point / far[..., None], to_ball / near[..., None])
            aside = near[:, None] * np.sqrt(np.maximum(0.0, 1.0 - cos ** 2))
            hidden = (aside < BALL_RADIUS) & (near[:, None] < far[:, :, None] - HIDDEN_BEHIND)
            out[c, close] = np.minimum(np.where(hidden.any(axis=2), HIDDEN_WEIGHT, 1.0), own[:, None])
        return out

    def palm_normal(self):
        """Out of the palm, world axes (T, 3)."""
        return self.turn[:, :, 2]

    def bend_axes(self):
        """What each finger's joints bend about, towards the palm by a positive turn, world axes (T, 5, 3), thumb
        first."""
        axes = np.zeros((self.T, 5, 3))
        axes[:, 0] = (THUMB_REST @ rotation(self.angles[:, THUMB:THUMB + 3]))[:, :, 0]
        for f in range(4):
            side = FAN_DEG[f] * DEG + self.angles[:, 4 * f + SPREAD]
            axes[:, 1 + f] = np.stack([np.cos(side), -np.sin(side), np.zeros(self.T)], axis=1)
        # A mirrored turn goes the other way round: the left hand's axes are the mirror images, reversed.
        return np.einsum("tij,tfj->tfi", self.turn, axes * self.mirror * np.prod(self.mirror))

    def _stay_out(self, points, J, other, H, g):
        """Push the balls of this hand out of the other's (held still: it is pushed too, half the way each)."""
        others, other_normal = other
        close = np.nonzero(np.linalg.norm(points[:, 9] - others[:, 9], axis=1) < 0.20)[0]
        if close.size == 0:
            return
        reach = BALL_RADIUS[:, None] + BALL_RADIUS[None]
        mine = _balls(points[close])
        theirs = _balls(others[close])
        apart = mine[:, :, None] - theirs[:, None]  # (F, B, B, 3)
        distance = np.linalg.norm(apart, axis=-1)
        # Which way out: palm to palm, each hand belongs on the side the other's palm faces, even where the fit
        # had them cross; otherwise straight away from the other ball.
        facing = other_normal[close] - self.palm_normal()[close]
        face_to_face = np.linalg.norm(facing, axis=1) > 1.5  # the normals more than 97 deg apart
        facing = facing / np.maximum(np.linalg.norm(facing, axis=1, keepdims=True), 1e-9)
        out = np.where(face_to_face[:, None, None, None], facing[:, None, None],
                       apart / np.maximum(distance, 1e-9)[..., None])
        along = (apart * out).sum(axis=-1)
        aside = np.maximum(distance ** 2 - along ** 2, 0.0)
        wanted = np.sqrt(np.maximum(reach ** 2 - aside, 0.0))
        depth = np.where((aside < reach ** 2) & (along > -0.04), np.maximum(wanted - along, 0.0), 0.0)
        f, i, j = np.nonzero(depth > 0)
        if f.size == 0:
            return
        # Each ball answers to the one it is deepest in, not to a dozen at once.
        deepest = depth.argmax(axis=2)
        keep = deepest[f, i] == j
        f, i, j = f[keep], i[keep], j[keep]
        t = close[f]
        share = BALL_SHARE[i][:, None, None]
        Jb = J[t, BALL_FROM[i]] * (1.0 - share) + J[t, BALL_TO[i]] * share  # (N, 3, P)
        row = -(out[f, i, j][:, None] @ Jb)[:, 0] / CONTACT_SIGMA
        value = 0.5 * depth[f, i, j] / CONTACT_SIGMA
        np.add.at(H, t, row[:, :, None] * row[:, None, :])
        np.add.at(g, t, row * value[:, None])

    def _weigh_views(self, error, robust):
        """A camera that does not see the hand puts most of its points elsewhere: weigh it as a whole."""
        if robust > 20.0:
            self.view_weight[:] = 1.0
            return
        seen = self.weight[:, :, :POINTS] > 0
        masked = np.where(seen, error[:, :, :POINTS], np.nan)
        typical = np.full(error.shape[:2], np.inf)
        some = seen.sum(axis=2) >= 5
        typical[some] = np.nanmedian(masked[some], axis=1)
        self.view_weight = np.where(np.isfinite(typical), 1.0 / (1.0 + (typical / VIEW_ROBUST) ** 2) ** 2, 0.0)

    def smoothness(self, fps):
        """Per frame and pose value: the change of speed around it (in sigmas) and its weight."""
        T = self.T
        # At another frame rate the same movement changes speed by (30 / fps)^2 as much between two frames.
        scale = (30.0 / fps) ** 2
        sigma = np.concatenate([np.full(3, ACCEL_WRIST), np.full(3, ACCEL_TURN), np.full(ANGLES, ACCEL_ANGLE)]) * scale
        change = np.zeros((T, POSE))
        change[1:-1, :3] = self.wrist[2:] - 2.0 * self.wrist[1:-1] + self.wrist[:-2]
        step = rotation_vector(np.swapaxes(self.turn[:-1], 1, 2) @ self.turn[1:])
        change[1:-1, 3:6] = step[1:] - step[:-1]
        change[1:-1, 6:] = self.angles[2:] - 2.0 * self.angles[1:-1] + self.angles[:-2]
        change /= sigma
        grouped = change.copy()
        for group in (slice(0, 3), slice(3, 6)):
            grouped[:, group] = np.linalg.norm(change[:, group], axis=1, keepdims=True)
        weight = 1.0 / np.sqrt(1.0 + (grouped / ACCEL_ELBOW) ** 2)
        past = np.maximum(0.0, 1.0 - TURN_WALL / ACCEL_TURN / np.maximum(grouped[:, 3:6], 1e-9))
        weight[:, 3:6] += past * (ACCEL_TURN / TURN_WALL_SIGMA) ** 2
        weight[0] = weight[-1] = 0.0
        return change, weight, sigma

    def step(self, delta):
        limit = np.concatenate([np.full(3, 0.10), np.full(3, 0.5), np.full(ANGLES, 0.5)])
        delta = np.clip(delta, -limit, limit)
        self.wrist += delta[:, :3]
        self.turn = self.turn @ rotation(delta[:, 3:6])
        self.angles += delta[:, 6:]


def _solve(hand, H, g, fps, damping):
    """Banded solve of one hand's poses: the step (negated) for its own terms, then for each shape value."""
    T, P = hand.T, POSE
    change, weight, sigma = hand.smoothness(fps)
    band = 2 * P
    N = T * P
    ab = np.zeros((band + 1, N))
    rows, cols = np.triu_indices(P)
    base = (np.arange(T) * P)[:, None]
    ab[(band + rows - cols)[None].repeat(T, 0), base + cols[None]] = H[:, rows, cols]
    w = weight / sigma ** 2  # (T, P); the second difference centred on t: (1, -2, 1) on t - 1, t, t + 1
    diagonal = 4.0 * w
    diagonal[:-1] += w[1:]
    diagonal[1:] += w[:-1]
    ab[band] += diagonal.ravel() + damping
    next_one = np.zeros((T, P))  # between t and t + 1
    next_one[:-1] = -2.0 * (w[:-1] + w[1:])
    ab[band - P, P:] += next_one[:-1].ravel()
    after = np.zeros((T, P))  # between t and t + 2
    after[:-2] = w[1:-1]
    ab[0, 2 * P:] += after[:-2].ravel()
    pull = weight * change / sigma
    gradient = g[:, :P].copy()
    gradient += -2.0 * pull
    gradient[:-1] += pull[1:]
    gradient[1:] += pull[:-1]
    right = np.concatenate([gradient.reshape(N, 1), H[:, :P, P:].reshape(N, H.shape[2] - P)], axis=1)
    return solveh_banded(ab, right, overwrite_ab=True, check_finite=False)


def fit(hands, fps, use_views=None, shape=None):
    """Pose of both hands on every frame and their common shape, returned. use_views (C,): 0 leaves a camera out."""
    fixed_shape = shape is not None
    template = template_shape()
    shape = template.copy() if shape is None else shape.copy()
    shape_sigma = np.concatenate([np.full(13, 0.006), 0.12 * template[13:]])
    hands = [hand for hand in hands if hand is not None]
    for level, (robust, count) in enumerate(zip(ROBUST, PASSES)):
        for turn in range(count):
            # The bones' lengths once the hands are roughly in place; they move little: once or twice a level.
            with_shape = not fixed_shape and level >= 2 and turn % 3 == 0
            S = np.diag(1.0 / shape_sigma ** 2)
            s = (shape - template) / shape_sigma ** 2
            solved = []
            where = [(hand.world(hand_points(hand.angles, shape)), hand.palm_normal()) for hand in hands]
            for k, hand in enumerate(hands):
                other = where[1 - k] if len(hands) == 2 and level >= 2 else None
                H, g = hand.normal_equations(shape, robust, use_views, with_shape, other)
                x = _solve(hand, H, g, fps, 1.0)
                if with_shape:
                    border = H[:, :POSE, POSE:].reshape(-1, SHAPE)
                    S = S + H[:, POSE:, POSE:].sum(axis=0) - border.T @ x[:, 1:]
                    s = s + g[:, POSE:].sum(axis=0) - border.T @ x[:, 0]
                solved.append(x)
            d_shape = np.zeros(SHAPE)
            if with_shape:
                d_shape = np.clip(-np.linalg.solve(S, s), -0.004, 0.004)
                shape = shape + d_shape
            for hand, x in zip(hands, solved):
                hand.step((-x[:, 0] - (x[:, 1:] @ d_shape if with_shape else 0.0)).reshape(hand.T, POSE))
    for hand in hands:
        hand.normal_equations(shape, ROBUST[-1], use_views, False)  # the errors at the end
    return shape


def _read_apart(a, b):
    """How far (C, T) from hand b's points hand a's were read, on average: from each to the nearest one."""
    gap = np.linalg.norm(a.observed[:, :, :POINTS, None] - b.observed[:, :, None, :POINTS], axis=-1)
    gap = np.where((a.weight[:, :, :POINTS, None] > 0) & (b.weight[:, :, None, :POINTS] > 0), gap, np.inf)
    nearest = gap.min(axis=3)
    read = np.isfinite(nearest)
    count = read.sum(axis=2)
    return np.where(count > 0, np.where(read, nearest, 0.0).sum(axis=2) / np.maximum(count, 1), np.inf)


def build_hands(cameras, views, X, valid, hand_points_of, wrists, min_score, score_weight, fps, arms=(None, None),
                shape=None):
    """A Hand per side (None when it is never seen well enough to start), ready to fit.

    views: per camera (points (T, 133, 2) px, scores (T, 133)); X, valid: the points triangulated one by one;
    hand_points_of: the 133-point indices of each hand; wrists: those of the body model's wrists; arms: per side
    the (shoulder, elbow) positions (T, 3), NaN where unknown.
    """
    P = np.stack([camera.projection() for camera in cameras])
    T = X.shape[0]
    out = []
    for side in (0, 1):
        idx = list(hand_points_of[side])
        observed, weight, wrist_observed, wrist_weight = [], [], [], []
        for camera, (points, scores) in zip(cameras, views):
            wanted = idx + [wrists[side]]
            norm = camera.undistort(points[:, wanted].reshape(-1, 2)).reshape(T, len(wanted), 2)
            confidence = np.where(scores[:, wanted] >= min_score, score_weight(scores[:, wanted]), 0.0)
            observed.append(norm[:, :-1])
            weight.append(confidence[:, :-1])
            wrist_observed.append(norm[:, -1])
            wrist_weight.append(confidence[:, -1])
        hand = Hand(side, np.stack(observed), np.stack(weight), np.stack(wrist_observed), np.stack(wrist_weight), P,
                    *(arms[side] or (None, None)))
        begun = hand.start_from(X[:, idx], valid[:, idx], X[:, wrists[side]],
                                template_shape() if shape is None else shape, fps)
        out.append(hand if begun else None)
    if None not in out:
        out[0].read_apart, out[1].read_apart = _read_apart(out[0], out[1]), _read_apart(out[1], out[0])
    return out
