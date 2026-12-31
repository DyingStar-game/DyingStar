#!/usr/bin/env python3
"""Runs the GUT suite in several Godot processes at once, and judges them as one run.

One process uses about one core: the suite took 20 min of a machine that had dozens idle. Each process gets its
own share of the test scripts and its own user:// (XDG_DATA_HOME and the like), so that two of them never write the
same file. The verdict is gut_report.py's over every report together, and every script given out must be in one of
them: a process that dies, or a script nobody ran, fails the run.

Usage: tools/ci/run_gut_parallel.py --out .godot/gut [--jobs 8] [--dir test/unit | --scripts res://a.gd,res://b.gd]
  GODOT                 the Godot binary (default: godot)
  GITHUB_STEP_SUMMARY   when set, receives the Markdown summary.
On Windows user:// does not follow those variables: keep --jobs 1 there.
For one script, or to look for a test that depends on another: tools/ci/run_gut.sh.
Python 3 standard library only.
"""

import argparse
import os
import subprocess
import sys
import time
from pathlib import Path

import gut_report

REPO = Path(__file__).resolve().parents[2]
# "<seconds> <script>" lines: the longest scripts of a past run, to spread them. Only the balance depends on it: a
# script it does not list counts for DEFAULT_SECONDS, one that no longer exists is ignored.
SLOWEST = Path(__file__).with_name("gut_slowest.txt")
DEFAULT_SECONDS = 0.3


def read_weights(path):
    weights = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            seconds, script = line.split()
            weights[script] = float(seconds)
    return weights


def share_out(scripts, jobs, weights):
    """The longest first, each to the lightest share. Every script is in exactly one share; none is empty."""
    shares = [[] for _ in range(max(1, min(jobs, len(scripts))))]
    loads = [0.0] * len(shares)
    for script in sorted(scripts, key=lambda s: (-weights.get(s, DEFAULT_SECONDS), s)):
        lightest = loads.index(min(loads))
        shares[lightest].append(script)
        loads[lightest] += weights.get(script, DEFAULT_SECONDS)
    # In the order GUT runs a folder
    return [sorted(share) for share in shares]


def start(godot, out, share):
    """Starts one process on its share; its files (report, logs, user://) are all in out."""
    out.mkdir(parents=True, exist_ok=True)
    # A report left by an earlier run must not be read as this one's
    (out / "gut.xml").unlink(missing_ok=True)
    env = dict(os.environ)
    for variable, folder in (("XDG_DATA_HOME", "data"), ("XDG_CONFIG_HOME", "config"), ("XDG_CACHE_HOME", "cache")):
        (out / "home" / folder).mkdir(parents=True, exist_ok=True)
        env[variable] = str(out / "home" / folder)
    command = [godot, "--headless", "--path", ".", "--log-file", str(out / "godot_file.log"),
               "-s", "addons/gut/gut_cmdln.gd", "-gexit", f"-gjunit_xml_file={out / 'gut.xml'}",
               "-gtest=" + ",".join("res://" + script for script in share)]
    with open(out / "gut.log", "wb") as log:
        return subprocess.Popen(command, cwd=REPO, env=env, stdout=log, stderr=subprocess.STDOUT)


def named_scripts(value):
    """--scripts as paths from the project's root. One that does not exist stays: it must fail the run, not vanish."""
    return sorted({name.strip().removeprefix("res://") for name in value.split(",") if name.strip()})


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", required=True)
    parser.add_argument("--jobs", type=int, default=8)
    parser.add_argument("--dir", default="test/unit")
    parser.add_argument("--scripts", type=named_scripts, help="only these test scripts, separated by commas")
    args = parser.parse_args()

    scripts = args.scripts
    if scripts is None:
        scripts = sorted(p.relative_to(REPO).as_posix() for p in (REPO / args.dir).rglob("test_*.gd"))
    if not scripts:
        print(f"::error::no test script in {args.dir if args.scripts is None else '--scripts'}")
        return 1
    shares = share_out(scripts, args.jobs, read_weights(SLOWEST))
    out = Path(args.out).resolve()
    folders = [out / str(i + 1) for i in range(len(shares))]
    print(f"{len(scripts)} test scripts in {len(shares)} processes", flush=True)

    began = time.monotonic()
    godot = os.environ.get("GODOT", "godot")
    running = {i: start(godot, folders[i], shares[i]) for i in range(len(shares))}
    while running:
        for i in [i for i, process in running.items() if process.poll() is not None]:
            code = running.pop(i).returncode
            print(f"process {i + 1}: {len(shares[i])} scripts, {time.monotonic() - began:.0f} s, "
                  f"engine exit code {code}", flush=True)
        time.sleep(0.5)

    for i, folder in enumerate(folders):
        print(f"::group::Output of process {i + 1}")
        print((folder / "gut.log").read_text(encoding="utf-8", errors="replace"))
        print("::endgroup::", flush=True)

    report = ["--expect", *scripts]
    for folder in folders:
        report += ["--xml", str(folder / "gut.xml"), "--log", str(folder / "gut.log")]
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        report += ["--summary", os.environ["GITHUB_STEP_SUMMARY"]]
    return gut_report.main(report)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())
