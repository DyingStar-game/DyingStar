#!/usr/bin/env python3
"""Makes Godot's import cache usable by the next checkout. To run after an import, before saving the cache.

Godot reimports a file when the MD5 of its .import is not the one in .godot/editor/filesystem_cache10. An import rewrites
the .import files that an older Godot wrote (it adds the options that are new since), and the cache then holds the
MD5 of the rewritten file. The next checkout brings the committed file back: nearly every texture and 3D scene was
reimported at each build, 5 to 10 min, with a cache that was there.

For every .import the import rewrote, this puts the MD5 of the committed file in the cache. A .import changed by a later
commit still has another MD5, and is still reimported.

Usage: tools/ci/import_cache_md5.py [project folder]
Python 3 standard library only.
"""

import hashlib
import subprocess
import sys
from pathlib import Path

CACHE = ".godot/editor/filesystem_cache10"
MD5_FIELD = 5  # in the "<>" list of the 8th "::" field (EditorFileSystem::_save_filesystem_cache)


def committed_md5s(project):
    """{file: MD5 of its committed .import}, for the tracked .import files the import rewrote."""
    listed = subprocess.run(["git", "diff", "--name-only", "--diff-filter=M", "-z", "HEAD", "--", "*.import"],
                            cwd=project, check=True, capture_output=True).stdout
    paths = [path for path in listed.decode().split("\0") if path]
    if not paths:
        return {}
    # One git process for all of them: "<id> blob <size>\n<content>\n" each
    contents = subprocess.run(["git", "cat-file", "--batch"], cwd=project, check=True, capture_output=True,
                              input="".join(f"HEAD:{path}\n" for path in paths).encode()).stdout
    md5s = {}
    at = 0
    for path in paths:
        end = contents.index(b"\n", at)
        size = int(contents[at:end].split()[2])
        md5s[path.removesuffix(".import")] = hashlib.md5(contents[end + 1:end + 1 + size]).hexdigest()
        at = end + 1 + size + 1
    return md5s


def with_md5s(cache, md5s):
    """The cache's text with these MD5s, and how many files were changed."""
    lines = cache.split("\n")
    folder = ""
    changed = 0
    for i, line in enumerate(lines):
        if line.startswith("::"):
            folder = line.split("::")[1].removeprefix("res://")
            folder += "/" if folder and not folder.endswith("/") else ""
            continue
        fields = line.split("::", 8)
        if len(fields) < 9:
            continue
        md5 = md5s.get(folder + fields[0])
        info = fields[7].split("<>")
        if md5 is None or len(info) <= MD5_FIELD or not info[MD5_FIELD]:
            continue
        info[MD5_FIELD] = md5
        fields[7] = "<>".join(info)
        lines[i] = "::".join(fields)
        changed += 1
    return "\n".join(lines), changed


def main():
    project = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    path = project / CACHE
    md5s = committed_md5s(project)
    text, changed = with_md5s(path.read_bytes().decode("utf-8"), md5s)
    path.write_bytes(text.encode("utf-8"))
    print(f"{len(md5s)} .import files rewritten by the import, {changed} put back to their committed MD5 in the cache")
    if md5s and not changed:
        print("::warning::the import cache was not adapted: its format may have changed, the next build will reimport")
    return 0


if __name__ == "__main__":
    sys.exit(main())
