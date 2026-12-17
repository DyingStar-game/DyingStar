"""
merge.py — step 6 (optional): hand-drawn shore lines into the automatic file
============================================================================

The automatic tracing (sculpt.py) also redoes the shores a hand-drawn line already covers (Tarsis 3's site 1, the
validated prototype). The hand-drawn lines win: every automatic point within CUT_M of one of their points is removed,
so the bands no longer overlap. What is left of a cut line is kept as separate lines when longer than MIN_M, with
closed ends where it was cut (the cliff fades out over end_taper_m there). The hand-drawn lines are appended with both
ends closed.

Lines farther than 60 km from the hand-drawn points' centroid are kept untouched without the point-by-point test.

    python tools/planettech/shore_cliffs/merge.py --auto <automatic.json> --hand <hand_drawn.json> [--out <file>]
"""

import argparse
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402

R = common.R
CUT_M = 6000.0
MIN_M = 2500.0
FAR_M = 60000.0


def xyz(p):
    lo, la = math.radians(p[0]), math.radians(p[1])
    return (math.cos(la) * math.cos(lo), math.cos(la) * math.sin(lo), math.sin(la))


def dist(a, b):
    """Great-circle distance in metres between two unit vectors."""
    d = math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))
    return 2.0 * R * math.asin(min(1.0, d / 2.0))


def length(pts):
    v = [xyz(p) for p in pts]
    return sum(dist(v[i], v[i + 1]) for i in range(len(v) - 1))


def merge(auto, hand, hand_name):
    """The merged document, and (lines cut, pieces kept)."""
    pv = [xyz(p) for l in hand['lines'] for p in l['points'][::4]]
    pc = [sum(c) / len(pv) for c in zip(*pv)]
    out, cut, kept_parts = [], 0, 0
    next_id = max(l['id'] for l in auto['lines']) + 1
    for l in auto['lines']:
        pts = l['points']
        # Far from the hand-drawn lines: untouched (coarse test on one point in 50 plus the last, then fine).
        if min(dist(xyz(p), pc) for p in pts[::50] + [pts[-1]]) > FAR_M:
            out.append(l)
            continue
        near = [min(dist(xyz(p), q) for q in pv) < CUT_M for p in pts]
        if not any(near):
            out.append(l)
            continue
        cut += 1
        run = []
        runs = []
        for p, n in zip(pts, near):
            if n:
                if run:
                    runs.append(run)
                run = []
            else:
                run.append(p)
        if run:
            runs.append(run)
        for k, r in enumerate(runs):
            if len(r) < 2 or length(r) < MIN_M:
                continue
            m = dict(l)
            m['points'] = r
            m['name'] = l['name'] + ' (outside the hand-drawn lines, %d)' % k
            m['id'] = next_id
            next_id += 1
            # An open end that touched a hand-drawn line is closed (the cliff fades out there).
            m['open_start'] = bool(l.get('open_start')) and r[0] is pts[0]
            m['open_end'] = bool(l.get('open_end')) and r[-1] is pts[-1]
            out.append(m)
            kept_parts += 1
    for l in hand['lines']:
        m = dict(l)
        m['open_start'] = False
        m['open_end'] = False
        out.append(m)
    res = {'comment': auto['comment'] + ' Hand-drawn lines from %s, automatic lines cut within %d m of them '
           '(tools/planettech/shore_cliffs/merge.py).' % (hand_name, CUT_M), 'version': auto['version'], 'lines': out}
    return res, cut, kept_parts


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    ap.add_argument("--auto", required=True, help="the automatic shore lines file (sculpt.py --out)")
    ap.add_argument("--hand", required=True, help="the hand-drawn shore lines file (same format)")
    ap.add_argument("--planet", default="tarsis_3", help="body name, for the default output")
    ap.add_argument("--out", help="merged file (default: <repo>/assets/qgis/export/<planet>_shores.json)")
    args = ap.parse_args(argv)
    with open(args.auto, encoding='utf-8') as f:
        auto = json.load(f)
    with open(args.hand, encoding='utf-8') as f:
        hand = json.load(f)
    res, cut, kept_parts = merge(auto, hand, os.path.basename(args.hand))
    out = args.out or os.path.join(common.export_dir(), "%s_shores.json" % args.planet)
    common.ensure_parent(out)
    with open(out, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(res, f, separators=(',', ':'))
    print('automatic lines cut: %d, pieces kept: %d, lines in all: %d -> %s'
          % (cut, kept_parts, len(res['lines']), out))


if __name__ == '__main__':
    main()
