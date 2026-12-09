#!/usr/bin/env python3
"""Fail when the repository tracks a Blender file other than the material library.

The models' Blender sources live on the team's Nextcloud, in 3D-Assets, which mirrors assets/:
3D-Assets/x/crate.blend is the source of assets/x/crate.glb, exported from Blender or from the
Asset TurnTable's "To import (Nextcloud)" list. A .blend in the repository is a second copy that
drifts from the artists' one. The material library (assets_blender/_universe/_shared/materials/
materials_library.blend) is the one exception: the add-on builds it from the repository's
materials, and the sources on the Nextcloud link their materials from it.

Usage:
    python3 tools/check_no_blend.py

Dependencies: none -- Python 3 standard library only.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
# The one .blend kept in the repository.
ALLOWED = {"assets_blender/_universe/_shared/materials/materials_library.blend"}
# Blender's own files: the scene and its backups (.blend1, .blend2...).
SUFFIX = ".blend"


def is_blend(path: str) -> bool:
    """Whether path is a Blender file or one of Blender's backups of it."""
    suffix = Path(path).suffix.lower()
    return suffix == SUFFIX or (suffix.startswith(SUFFIX) and suffix[len(SUFFIX):].isdigit())


def offenders(paths: list[str]) -> list[str]:
    """The Blender files among paths (relative, forward slashes) that may not be in the repository."""
    return sorted(path for path in paths if is_blend(path) and path not in ALLOWED)


def tracked(root: Path = REPO_ROOT) -> list[str]:
    """The files git tracks, relative to the repository's root."""
    listed = subprocess.run(["git", "ls-files", "-z"], cwd=root, capture_output=True, check=True).stdout
    return [name for name in listed.decode("utf-8").split("\0") if name]


def main() -> int:
    found = offenders(tracked())
    if not found:
        print("No .blend in the repository but the material library.")
        return 0
    print("These Blender files may not be in the repository:", file=sys.stderr)
    for path in found:
        print("  " + path, file=sys.stderr)
    print("\nPut the source on the team's Nextcloud, at the model's own path under 3D-Assets/ "
          "(3D-Assets/x/crate.blend for assets/x/crate.glb; drafts under 3D-Assets/_wip/), "
          "and commit only the exported .glb with its credit .txt.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
