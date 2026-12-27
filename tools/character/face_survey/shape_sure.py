#!/usr/bin/env python3
"""How far shape_train.py's network is to be believed on photos of people it never saw (shape_export.py's <sure.npz>).

    .venv/bin/python shape_sure.py <metric.npz> <sure.npz> <net.pt.people.npz>...

Each .people.npz is one of its runs on the people of Ava-256's it was not taught (--fold): what it told of their photos, and what their
captured heads are. It tells less of a face than there is, and more of some ways than of others:

    told = seen @ face + middle + error                (told along the law's ways, from the middle of all people)

so what it says of a face is told as a measure of it: "gain" @ told + "off", as wrong as the inverse of "sure" says, together. Nothing
here is of who the person is or of what is usual: that is the law of faces', which FaceFit puts beside it.

Few people for so many ways: "seen" is drawn towards the same share of each (RIDGE), the errors' covariance towards errors that do not
go together (APART), both as they told most of people left out when put with the landmarks, as FaceFit does (256 people, 2026-12-26: the
face 3.31 mm off for the landmarks' own 3.42, and 0.52 of its relief for 0.43). Its errors and the landmarks' are of one photo; counted
at three quarters for it, its word told no more.
"""
import sys

import numpy as np

RIDGE, APART = 300.0, 0.6


def seen_as(face, told):
    """"seen", "middle" and the errors' covariance of what was [told] (n x ways) of people of these [face]s."""
    ways = face.shape[1]
    x, y = face - face.mean(0), told - told.mean(0)
    same = (x * y).sum() / (x ** 2).sum()
    seen = np.linalg.solve(x.T @ x + RIDGE * np.eye(ways), x.T @ y + RIDGE * same * np.eye(ways)).T
    middle = told.mean(0) - seen @ face.mean(0)
    error = told - face @ seen.T - middle
    error = error.T @ error / len(face)
    alone = (np.diag(np.diag(error)) + np.eye(ways) * np.trace(error) / ways) / 2
    return seen, middle, (1 - APART) * error + APART * alone


def main():
    metric = np.load(sys.argv[1])
    runs = [np.load(path) for path in sys.argv[3:]]
    told, face, who, camera = (np.concatenate([run[name] for run in runs]) for name in ("told", "true", "who", "camera"))
    front = camera == "front"
    told, face, who = told[front].astype(float), face[front].astype(float), who[front]
    seen, middle, error = seen_as(face, told)
    apart = seen.T @ np.linalg.inv(error)
    sure = apart @ seen
    gain = np.linalg.solve(sure, apart)
    np.savez(sys.argv[2], gain=gain, off=-gain @ middle, sure=sure)
    worth = np.linalg.eigvalsh(sure)
    print("%d people: a way is told of at %.2f of what it is (%.2f to %.2f); as much as %.1f ways known for sure" % (
        len(np.unique(who)), np.trace(seen) / len(seen), np.diag(seen).min(), np.diag(seen).max(), (worth / (1 + worth)).sum()))
    left = np.linalg.inv(np.eye(len(sure)) + sure)
    for name in ("whole", "relief"):
        print("    of the %s, %.0f %% told" % (name, 100 * (1 - np.trace(metric[name] @ left) / np.trace(metric[name]))))


if __name__ == "__main__":
    main()
