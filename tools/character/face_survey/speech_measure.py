"""What a mouth does with a voice, and what a face does while it speaks or keeps silent (MouthSpeech, FaceLife).

    python speech_measure.py track <audio dir> <csv dir> <speech.npz>
    python speech_measure.py lips  <speech.npz>
    python speech_measure.py rest  <speech.npz>

track  RAVDESS' voices beside their tracked faces (24 actors, 1 440 takes; https://zenodo.org/records/1188976 for
       Audio_Speech_Actors_01-24, https://zenodo.org/records/3255102 for FacialTracking_Actors_01-24; CC BY-NC-SA 4.0): per
       video frame the level of VoiceMeter's bands and, the head's pose taken off, the lips, the brows and the blinks, on our
       head's scale (mm).
lips   lays the takes of each of the two sentences on one clock (by the voice alone), prints the mean lips, frame by frame,
       and how well MouthSpeech.of_bands follows them, sooner or later than the sound.
rest   how far, and how fast, brows and lip corners drift, silent and speaking; blinks; the head's own motion.
"""
import glob
import os
import sys
import wave
from concurrent.futures import ProcessPoolExecutor

import numpy as np

FIXED = [0, 1, 15, 16, 27, 28, 29, 30, 36, 39, 42, 45]  # of the 68 points, those no expression moves much
EYES_APART_MM = 88.0  # between our eyes' outer corners
FRAME_S = 1001.0 / 30000.0
BAND_EDGES = [100, 250, 450, 700, 1100, 1700, 2500, 3500, 5000, 8000]  # VoiceMeter.BAND_EDGES (Hz)
WINDOW = 1024
MEASURES = ("gap", "width", "brow", "inner brow", "between brows", "corners")
# What MouthSpeech.SHAPES do to our lips at full weight (mm): jaw_open, mouth_round, mouth_wide, mouth_closed, teeth_shown.
SHAPE_GAP = np.array([18.7, 0.9, 5.9, -2.2, 8.2])
SHAPE_WIDTH = np.array([-3.0, -9.7, -0.6, -0.1, 3.4])
CALM = (1, 2, 3)  # neutral, calm, happy: ordinary speech


def laid_on(points, onto):
    """The points moved as one piece onto others, by FIXED."""
    a, b = points[FIXED], onto[FIXED]
    ca, cb = a.mean(0), b.mean(0)
    u, _, vt = np.linalg.svd((a - ca).T @ (b - cb))
    turn = vt.T @ np.diag([1.0, 1.0, np.sign(np.linalg.det(vt.T @ u.T))]) @ u.T
    return (points - ca) @ turn.T + cb


def bands_at(sound, rate, seconds):
    """The bands' levels (linear) of the sound heard up to a moment, as VoiceMeter reads them."""
    end = int(seconds * rate)
    heard = sound[max(0, end - WINDOW):end]
    heard = np.pad(heard, (WINDOW - len(heard), 0))
    level = np.abs(np.fft.rfft(heard * np.hanning(WINDOW))) / (WINDOW / 4)
    pitch = np.fft.rfftfreq(WINDOW, 1.0 / rate)
    return [np.sqrt((level[(pitch >= low) & (pitch < high)] ** 2).mean()) for low, high in zip(BAND_EDGES, BAND_EDGES[1:])]


def take(job):
    """(the file name's seven numbers, bands, measures, blinking, head's pose) of one take, or None when badly tracked."""
    path, audio = job
    name = os.path.basename(path)[:-4]
    tag = [int(v) for v in name.split("-")]
    voice = os.path.join(audio, f"Actor_{tag[6]:02d}", f"03{name[2:]}.wav")
    if not os.path.exists(voice):
        return None
    with open(path) as f:
        column = {title.strip(): i for i, title in enumerate(f.readline().split(","))}
    rows = np.genfromtxt(path, delimiter=",", skip_header=1)
    if rows.ndim < 2 or (rows[:, column["confidence"]] > 0.85).mean() < 1.0:
        return None
    faces = np.stack([rows[:, [column[f"{axis}_{i}"] for i in range(68)]] for axis in "XYZ"], -1)
    laid = np.array([laid_on(face, faces[len(faces) // 2]) for face in faces])
    laid *= EYES_APART_MM / np.linalg.norm(laid[:, 36] - laid[:, 45], axis=1).mean()

    def apart(a, b):
        return np.linalg.norm(laid[:, a].mean(1) - laid[:, b].mean(1), axis=1)

    measures = np.stack([apart([61, 62, 63], [65, 66, 67]), apart([48], [54]), -laid[:, [19, 24], 1].mean(1),
                         -laid[:, [21, 22], 1].mean(1), apart([21], [22]), -laid[:, [48, 54], 1].mean(1)], 1)
    with wave.open(voice) as f:
        rate, channels = f.getframerate(), f.getnchannels()
        sound = np.frombuffer(f.readframes(f.getnframes()), np.int16).reshape(-1, channels).mean(1) / 32768.0
    bands = np.array([bands_at(sound, rate, t) for t in rows[:, column["timestamp"]]])
    pose = np.degrees(rows[:, [column["pose_Rx"], column["pose_Ry"], column["pose_Rz"]]])
    return tag, bands, measures, rows[:, column["AU45_r"]], pose


def track(audio, csv, out):
    files = sorted(glob.glob(os.path.join(csv, "**", "01-01-*.csv"), recursive=True))
    with ProcessPoolExecutor() as pool:
        takes = [t for t in pool.map(take, [(path, audio) for path in files], chunksize=8) if t is not None]
    np.savez_compressed(out, tag=np.array([t[0] for t in takes]), start=np.cumsum([0] + [len(t[1]) for t in takes]),
                        bands=np.concatenate([t[1] for t in takes]), measures=np.concatenate([t[2] for t in takes]),
                        blink=np.concatenate([t[3] for t in takes]), pose=np.concatenate([t[4] for t in takes]))
    print(f"{len(files)} takes, {len(takes)} kept -> {out}")


def loudness(bands):
    level = 20.0 * np.log10(np.maximum(np.sqrt((bands ** 2).sum(1)), 1e-6))
    return level - np.percentile(level, 97)


def spoken(data, k):
    """(the bands in dB under the take's loudest, the lips' gap and width from their rest) of what take k says."""
    a, b = data["start"][k], data["start"][k + 1]
    bands, lips = np.maximum(data["bands"][a:b], 1e-6), data["measures"][a:b, :2]
    level = loudness(bands)
    said = np.where(level > -28.0)[0]
    first, last = max(said[0] - 9, 0), min(said[-1] + 10, b - a)
    silent = level < -35.0
    rest = np.median(lips[silent], 0) if silent.sum() > 5 else lips[0]
    loudest = np.percentile(20.0 * np.log10(np.sqrt((bands ** 2).sum(1))), 97)
    return np.clip(20.0 * np.log10(bands) - loudest, -55.0, 5.0)[first:last], (lips - rest)[first:last]


def matched(a, b):
    """The pairs (frame of a, frame of b) of two voices saying the same thing."""
    a, b = (a - a.mean(0)) / a.std(0), (b - b.mean(0)) / b.std(0)
    far = ((a[:, None] - b[None]) ** 2).sum(-1)
    n, m = far.shape
    cost = np.full((n + 1, m + 1), 1e18)
    cost[0, 0] = 0.0
    for i in range(n):
        for j in range(m):
            cost[i + 1, j + 1] = far[i, j] + min(cost[i, j], cost[i, j + 1] + 1.5, cost[i + 1, j] + 1.5)
    pairs, i, j = [], n, m
    while i > 0 and j > 0:
        pairs.append((i - 1, j - 1))
        step = int(np.argmin([cost[i - 1, j - 1], cost[i - 1, j], cost[i, j - 1]]))
        i, j = i - (step != 2), j - (step != 1)
    return pairs[::-1]


def of_bands(b):
    """MouthSpeech.of_bands, its twin: frames x 9 bands (dB under the loudest) -> the weights of the first five shapes."""
    def rises(low, high, x):
        t = np.clip((x - low) / (high - low), 0.0, 1.0)
        return t * t * (3.0 - 2.0 * t)

    def together(*those):
        return 10.0 * np.log10((10.0 ** (b[:, list(those)] / 10.0)).sum(1))

    voiced, hiss = together(0, 1, 2, 3), together(7, 8)
    is_open = rises(-18.0, 3.0, b[:, 3] - together(0, 1))
    hum = rises(6.0, 13.0, b[:, 0] - b[:, 2]) * rises(-30.0, -14.0, b[:, 0]) * rises(22.0, 31.0, -b[:, 3])
    hissed = rises(-6.0, 8.0, hiss - voiced) * rises(-46.0, -30.0, hiss)
    bright = rises(2.0, 10.0, together(5, 6) - b[:, 4]) * (1.0 - is_open)
    vowel = rises(-34.0, -13.0, together(*range(9))) * (1.0 - hum) * (1.0 - hissed)
    return np.stack([vowel * (0.05 + 0.33 * is_open), vowel * rises(14.0, 26.0, b[:, 2] - b[:, 5]) * (0.45 + 0.25 * is_open),
                     vowel * bright * 0.4, hum, 0.35 * hissed], 1)


def eased(weights, up=0.6, down=0.35):
    """As FaceLife eases them (LIPS_IN_S, LIPS_OUT_S), at the video's rate."""
    now, out = np.zeros(weights.shape[1]), []
    for wanted in weights:
        now = now + (wanted - now) * np.where(wanted > now, up, down)
        out.append(now)
    return np.array(out)


def on_the_clock(job):
    """A take's lips, the actor's then ours, laid on the clock of the reference."""
    said, lips, reference = job
    ours = eased(of_bands(said))
    both = np.c_[lips, ours @ SHAPE_GAP, ours @ SHAPE_WIDTH]
    out, count = np.zeros((len(reference), 4)), np.zeros(len(reference))
    for i, j in matched(reference, said):
        out[i] += both[j]
        count[i] += 1
    return out / count[:, None]


def lips(data):
    tag = data["tag"]
    for sentence, words in ((1, "Kids are talking by the door"), (2, "Dogs are sitting by the door")):
        takes = [spoken(data, k) for k in np.where((tag[:, 4] == sentence) & np.isin(tag[:, 2], CALM) & (tag[:, 3] == 1))[0]]
        reference = sorted(takes, key=lambda t: len(t[0]))[len(takes) // 2][0]
        with ProcessPoolExecutor() as pool:
            mean = np.mean(list(pool.map(on_the_clock, [(*t, reference) for t in takes], chunksize=4)), 0)
        print(f'"{words}": {len(takes)} takes\n    s    gap (actors, ours)   width (actors, ours)')
        for i in range(0, len(mean), 2):
            print(f"  {i * FRAME_S:4.2f}   {mean[i, 0]:5.1f} {mean[i, 2]:5.1f}          {mean[i, 1]:5.1f} {mean[i, 3]:5.1f}")
        for late in range(4):
            theirs, ours = mean[:len(mean) - late], mean[late:]
            print(f"  lips {late * FRAME_S * 1000:3.0f} ms ahead of the sound: correlation gap "
                  f"{np.corrcoef(theirs[:, 0], ours[:, 2])[0, 1]:.2f}, width {np.corrcoef(theirs[:, 1], ours[:, 3])[0, 1]:.2f}")
        print("  spread (mm): gap %.1f, ours %.1f; width %.1f, ours %.1f" % tuple(mean[:, k].std() for k in (0, 2, 1, 3)))


def rest(data):
    tag, start = data["tag"], data["start"]
    print("standard deviation within a take (mm), median and 90th percentile of the takes")
    kernel = np.ones(3) / 3.0
    for label, emotions in (("ordinary speech", CALM), ("emotions", (4, 5, 6, 7, 8))):
        silent, speaking, alike, blinks, seconds = [], [], {0.1: [], 0.2: [], 0.33: [], 0.5: [], 1.0: []}, 0, 0.0
        for k in np.where(np.isin(tag[:, 2], emotions))[0]:
            a, b = start[k], start[k + 1]
            face = np.stack([np.convolve(np.pad(m, 1, "edge"), kernel, "valid") for m in data["measures"][a:b].T], 1)
            said = np.where(loudness(data["bands"][a:b]) > -28.0)[0]
            before, during = face[:max(said[0] - 6, 6)], face[said[0]:said[-1]]
            during = during - during.mean(0)
            silent.append(before.std(0))
            speaking.append(during.std(0))
            for lag, those in alike.items():
                n = round(lag / FRAME_S)
                if len(during) > n + 15:
                    those.append((during[n:] * during[:-n]).mean(0) / (during ** 2).mean(0))
            shut = data["blink"][a:b] > 1.0
            blinks, seconds = blinks + int((shut[1:] & ~shut[:-1]).sum()), seconds + (b - a) * FRAME_S
        print(f"-- {label}: {len(speaking)} takes, {blinks / seconds * 60.0:.0f} blinks a minute")
        for k, name in list(enumerate(MEASURES))[2:]:
            print(f"  {name:14s} silent {np.median(silent, 0)[k]:.2f} {np.percentile(silent, 90, 0)[k]:.2f}  speaking "
                  f"{np.median(speaking, 0)[k]:.2f} {np.percentile(speaking, 90, 0)[k]:.2f}  like itself after "
                  + ", ".join(f"{lag} s {np.mean(those, 0)[k]:.2f}" for lag, those in alike.items()))
    calm = np.where(np.isin(tag[:, 2], CALM))[0]
    opening = {actor: np.mean([np.percentile(m, 95) - np.percentile(m, 10) for k in calm if tag[k, 6] == actor
                               for m in [data["measures"][start[k]:start[k + 1], 0]]]) for actor in np.unique(tag[calm, 6])}
    each = np.array(list(opening.values()))
    print(f"-- widest opening (95th percentile), by actor: {each.min():.1f} to {each.max():.1f} mm, spread {each.std() / each.mean():.2f}")
    turns = [data["pose"][start[k]:start[k + 1]].std(0) for k in calm]
    print("-- the head, speaking (deg, pitch yaw roll): median", np.median(turns, 0).round(1), "90th", np.percentile(turns, 90, 0).round(1))


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "track":
        track(*sys.argv[2:5])
    elif len(sys.argv) == 3 and sys.argv[1] in ("lips", "rest"):
        (lips if sys.argv[1] == "lips" else rest)(dict(np.load(sys.argv[2])))  # (all read once, not at each access)
    else:
        sys.exit(__doc__)
