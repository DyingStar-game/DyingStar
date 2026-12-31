"""Shared helpers of the multi-camera mocap scripts: COCO-WholeBody names, loading a take, camera model."""
import json
import os

import cv2
import numpy as np

# COCO-WholeBody: 17 body, 6 feet, 68 face, 21 left hand, 21 right hand.
BODY_NAMES = [
    "nose", "left_eye", "right_eye", "left_ear", "right_ear", "left_shoulder", "right_shoulder",
    "left_elbow", "right_elbow", "left_wrist", "right_wrist", "left_hip", "right_hip",
    "left_knee", "right_knee", "left_ankle", "right_ankle",
]
FEET_NAMES = ["left_big_toe", "left_small_toe", "left_heel", "right_big_toe", "right_small_toe", "right_heel"]
HAND_NAMES = ["wrist"] + [f"{finger}{segment}" for finger in ("thumb", "index", "middle", "ring", "pinky")
                          for segment in (1, 2, 3, 4)]
NAMES = (BODY_NAMES + FEET_NAMES + [f"face_{i}" for i in range(68)]
         + [f"left_hand_{n}" for n in HAND_NAMES] + [f"right_hand_{n}" for n in HAND_NAMES])
assert len(NAMES) == 133

BODY = list(range(0, 17))
FEET = list(range(17, 23))
FACE = list(range(23, 91))
LEFT_HAND = list(range(91, 112))
RIGHT_HAND = list(range(112, 133))
FLOOR_POINTS = [17, 18, 19, 20, 21, 22]  # toes and heels
# Points sharp enough to calibrate on: body joints and feet (faces and fingers are too small and too noisy).
CALIBRATION_POINTS = BODY + FEET

# RTMW's scores are not probabilities: a point the model sees scores 4 to 7, a guess (a joint out of the picture,
# hidden behind the body) 0 to 2.5. A score becomes a triangulation weight by this scale.
SCORE_FULL = 6.0


# cv2.undistortPoints runs 5 iterations by default, not to convergence: a visible error in the picture corners.
UNDISTORT_CRITERIA = (cv2.TERM_CRITERIA_COUNT | cv2.TERM_CRITERIA_EPS, 30, 1e-10)


# Quarter turns clockwise that stand a camera's stored picture upright (session.json "upright_deg", detect2d.py).
TURNS = {0: None, 90: cv2.ROTATE_90_CLOCKWISE, 180: cv2.ROTATE_180, 270: cv2.ROTATE_90_COUNTERCLOCKWISE}


def turn(image, degrees):
    return image if TURNS[degrees] is None else cv2.rotate(image, TURNS[degrees])


def score_weight(score):
    return np.clip(np.asarray(score) / SCORE_FULL, 0.0, 1.0)


# Bones whose length must not change, to check a triangulation (index pairs into NAMES).
BONES = {
    "upper_arm_l": (5, 7), "upper_arm_r": (6, 8), "forearm_l": (7, 9), "forearm_r": (8, 10),
    "thigh_l": (11, 13), "thigh_r": (12, 14), "shin_l": (13, 15), "shin_r": (14, 16),
    "hips": (11, 12), "shoulders": (5, 6), "foot_l": (19, 17), "foot_r": (22, 20),
}


def load_session(take_dir):
    with open(os.path.join(take_dir, "session.json")) as f:
        return json.load(f)


HAND_MODEL_MIN = 0.2  # hand-model confidence (0..1) above which its hand points replace RTMW's
SAME_HAND = 0.25  # the two hands' points this close to each other (share of a hand's size): one hand read as both...
SAME_HAND_GAP = 1.0  # ...the one RTMW scores lower than the other by this much is the one not there


def load_kp2d(take_dir, camera_name):
    """2D keypoints and RTMW-scale scores of one view. Where detect2d.py's hand model (read on a full-resolution
    crop of the hand) is confident, its hand points replace RTMW's, their score mapped onto RTMW's scale
    (HAND_MODEL_MIN -> 3, 0.5 -> 6): measured on a box-carrying take, the views then agree to 4.9 px instead of 6.4
    and a hand's grip is read on half the frames instead of a third."""
    data = np.load(os.path.join(take_dir, f"{camera_name}_kp2d.npz"))
    kp, score = data["kp"], data["score"]
    if "hand_kp" in data.files:
        kp, score = kp.copy(), score.copy()
        hand_kp, hand_score = data["hand_kp"], data["hand_score"]
        confident = hand_score >= HAND_MODEL_MIN
        hands = kp[:, 91:133]
        hands[confident] = hand_kp[confident]
        mapped = np.clip(3.0 + 10.0 * (hand_score - HAND_MODEL_MIN), 3.0, 7.0)
        score[:, 91:133] = np.where(confident, mapped, score[:, 91:133])
    forget_hands_read_twice(kp, score, data["score"])
    return kp, score


def forget_hands_read_twice(kp, score, rtmw_score):
    """Put to 0 the scores of a hand read where the other one is. The hand model reads the hand it finds in the crop:
    a hand out of the picture, or behind the body, is guessed near the other one, which is then read as both, as
    surely (a third of a box-carrying take from one camera). RTMW knows which of the two it sees."""
    left, right = kp[:, LEFT_HAND], kp[:, RIGHT_HAND]
    size = np.maximum(np.ptp(left, axis=1), np.ptp(right, axis=1)).max(axis=1)
    same = np.linalg.norm(left - right, axis=2).mean(axis=1) < SAME_HAND * size
    sure = [np.median(rtmw_score[:, hand], axis=1) for hand in (LEFT_HAND, RIGHT_HAND)]
    for hand, own, other in ((LEFT_HAND, sure[0], sure[1]), (RIGHT_HAND, sure[1], sure[0])):
        score[np.ix_(same & (other - own > SAME_HAND_GAP), hand)] = 0.0


def sample_at(kp, score, times, fps):
    """2D keypoints at fractional file times (s), interpolated between the two neighbouring frames.

    A point is kept only where both neighbours saw it; its score is the lower of the two.
    """
    position = np.asarray(times) * fps
    lower = np.floor(position).astype(int)
    alpha = (position - lower)[:, None, None]
    valid = (lower >= 0) & (lower + 1 < kp.shape[0])
    lower = np.clip(lower, 0, kp.shape[0] - 2)
    a, b = kp[lower], kp[lower + 1]
    points = a * (1 - alpha) + b * alpha
    scores = np.minimum(score[lower], score[lower + 1])
    scores[~valid] = 0.0
    scores[~np.isfinite(points).all(axis=2)] = 0.0
    return np.nan_to_num(points), scores


class Camera:
    """Pinhole + radial distortion (OpenCV k1, k2), world -> camera by rvec / tvec."""

    def __init__(self, data):
        self.name = data["name"]
        self.width, self.height = data["width"], data["height"]
        self.K = np.array(data["K"], np.float64)
        self.dist = np.array(data["dist"], np.float64)
        self.rvec = np.array(data["rvec"], np.float64).reshape(3)
        self.tvec = np.array(data["tvec"], np.float64).reshape(3)
        self.R = cv2.Rodrigues(self.rvec)[0]

    @property
    def center(self):
        return -self.R.T @ self.tvec

    def undistort(self, pixels):
        """Pixels (N, 2) -> normalised image coordinates (N, 2) on the z = 1 plane."""
        if len(pixels) == 0:
            return np.zeros((0, 2))
        return cv2.undistortPoints(pixels.reshape(-1, 1, 2).astype(np.float64), self.K, self.dist, None, None, None,
                                   UNDISTORT_CRITERIA).reshape(-1, 2)

    def project(self, points):
        """World points (N, 3) -> pixels (N, 2)."""
        if len(points) == 0:
            return np.zeros((0, 2))
        return cv2.projectPoints(points.reshape(-1, 1, 3).astype(np.float64), self.rvec, self.tvec, self.K,
                                 self.dist)[0].reshape(-1, 2)

    def projection(self):
        """3x4 matrix taking world points to NORMALISED (undistorted) image coordinates."""
        return np.hstack([self.R, self.tvec.reshape(3, 1)])


def load_calibration(path):
    with open(path) as f:
        data = json.load(f)
    return data, [Camera(c) for c in data["cameras"]]
