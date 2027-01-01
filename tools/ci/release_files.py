#!/usr/bin/env python3
"""
Prepares the files of a GitHub release of the game: GitHub refuses a file of 2 GiB or more.

Each archive is cut into parts of 1800 MiB, <archive>.part000, .part001...: put end to end, they are the
archive. manifest.json describes them, and the index of tools/ci/pack_build.py, for the launcher (its
ADR 0054). It must be uploaded last: without it, the launcher takes a release in parts for one still being
published. While an archive is under 2 GiB, it is there whole as well.

Usage: tools/ci/release_files.py --repo <owner/name> --tag v1.2.3 --out <folder> linux=<zip> windows=<zip>
  Each <zip> has its <zip>.index.json.gz beside it. Both are MOVED into <folder>, the archive cut in place:
  the disk of a GitHub runner has no room for every archive twice.
Writes <folder>/manifest.json, and <folder>/notes.md: how to put the parts together by hand.
"""
import argparse
import gzip
import hashlib
import json
import shutil
import sys
from pathlib import Path

PART_BYTES = 1800 << 20
# GitHub takes files under this size.
GITHUB_LIMIT = 2 << 30
INDEX_SUFFIX = ".index.json.gz"
COPY_BYTES = 4 << 20
PLATFORMS = ("linux", "windows", "macos")


def sha256_file(path):
    """SHA-256 of a file, in hexadecimal."""
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def split(archive, part_bytes=PART_BYTES):
    """Cuts a file into parts, from its end, the file shrinking as they are written; returns them in order."""
    size = archive.stat().st_size
    count = max(1, -(-size // part_bytes))
    parts = [archive.with_name(f"{archive.name}.part{number:03d}") for number in range(count)]
    with open(archive, "r+b") as source:
        for number in range(count - 1, 0, -1):
            source.seek(number * part_bytes)
            with open(parts[number], "wb") as part:
                shutil.copyfileobj(source, part, COPY_BYTES)
            source.truncate(number * part_bytes)
    archive.rename(parts[0])
    return parts


def release_platform(source, name, out, base_url, part_bytes=PART_BYTES, limit=GITHUB_LIMIT):
    """Moves an archive and its index into the release, and returns what the manifest says of them."""
    index_source = source.with_name(source.name + INDEX_SUFFIX)
    expected = json.loads(gzip.decompress(index_source.read_bytes()))["archive"]
    archive, index = out / name, out / (name + INDEX_SUFFIX)
    shutil.move(source, archive)
    shutil.move(index_source, index)
    if archive.stat().st_size != expected["size"] or sha256_file(archive) != expected["sha256"]:
        raise SystemExit(f"::error::{source} is not the archive its index describes")
    whole = expected["size"] < limit
    if whole:
        shutil.copyfile(archive, out / f"{name}.whole")
    parts = split(archive, part_bytes)
    if whole:
        (out / f"{name}.whole").rename(archive)

    def describe(path):
        return {"url": f"{base_url}/{path.name}", "size": path.stat().st_size, "sha256": sha256_file(path)}

    return {"archive": name, **expected, "parts": [describe(part) for part in parts], "index": describe(index)}


def notes(platforms):
    """How to install by hand, for the archives that are only there in parts."""
    lines = ["The launcher downloads and updates the game by itself (version 1.3.0 or later).", ""]
    split_ones = {system: entry for system, entry in platforms.items() if len(entry["parts"]) > 1}
    if split_ones:
        lines += ["To install by hand, download every part of your archive and put them together:", ""]
    for system, entry in split_ones.items():
        name = entry["archive"]
        names = [part["url"].rsplit("/", 1)[1] for part in entry["parts"]]
        command = (f"copy /b {' + '.join(names)} {name}" if system == "windows" else f"cat {' '.join(names)} > {name}")
        lines += [f"**{system.capitalize()}**" + (" (Command Prompt)" if system == "windows" else ""),
                  "```", command, "```", f"SHA-256: `{entry['sha256']}`", ""]
    return "\n".join(lines).rstrip() + "\n"


def main():
    """Command line."""
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0].strip())
    parser.add_argument("--repo", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("archives", nargs="+", metavar="platform=zip")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    base_url = f"https://github.com/{args.repo}/releases/download/{args.tag}"
    platforms = {}
    for argument in args.archives:
        system, _, source = argument.partition("=")
        if system not in PLATFORMS or not source:
            parser.error(f"expected linux=<zip>, windows=<zip> or macos=<zip>, not {argument}")
        platforms[system] = release_platform(Path(source), f"DyingStar-{system}-{args.tag}.zip", args.out, base_url)
    manifest = {"version": args.tag.removeprefix("v"), "platforms": platforms}
    (args.out / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (args.out / "notes.md").write_text(notes(platforms))
    for path in sorted(args.out.iterdir()):
        print(f"{path.stat().st_size:>12} {path.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
