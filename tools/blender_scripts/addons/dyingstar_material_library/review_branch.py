"""Preparing a library material for review: a branch the artist pushes as a pull request.

Single responsibility: make, from the latest develop, a branch holding one
material's folder and nothing else, without touching the artist's working
tree, index or current branch. Knows nothing about panels.

The artist then pushes the branch and opens the pull request with the tool of
their choice (GitHub Desktop, a terminal): the add-on prepares, it does not
publish anything to GitHub.

The commit is built through a temporary index, the way a partial pull request
is made by hand: git commit would take whatever else the artist has staged.
"""

from __future__ import annotations

import os
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path

# Where the branch starts, and the remote it is pushed to.
REMOTE = "origin"
BASE_BRANCH = "develop"
BRANCH_PREFIX = "materials/"
# The pull request page of a branch, once pushed.
COMPARE_URL = "https://github.com/DyingStar-game/DyingStar/compare/develop...{branch}?expand=1"
# What the repository keeps of a material, besides its maps and manifest: what Godot makes of them.
MANIFEST = "material.json"
RESOURCE_SUFFIX = ".tres"
IMPORT_SUFFIX = ".import"
# A remote that does not answer must not hang Blender.
FETCH_TIMEOUT_SECONDS = 60
GIT_TIMEOUT_SECONDS = 30


class ReviewError(RuntimeError):
    """Raised when the branch cannot be prepared, with the reason in the artist's terms."""


@dataclass
class Prepared:
    branch: str
    commit: str
    files: list
    updated: bool  # whether the branch existed and gained a commit
    fetched: bool  # whether develop was brought up to date first

    @property
    def push_command(self) -> str:
        return f"git push -u {REMOTE} {self.branch}"

    @property
    def pull_request_url(self) -> str:
        return COMPARE_URL.format(branch=self.branch)


def _git(root: Path, *args, env=None, timeout=GIT_TIMEOUT_SECONDS) -> str:
    try:
        completed = subprocess.run(
            ["git", *args], cwd=str(root), env=env, capture_output=True, text=True, timeout=timeout, check=False
        )
    except FileNotFoundError as error:
        raise ReviewError("git is not installed or not on the PATH: install Git for Windows, then try again") \
            from error
    except subprocess.TimeoutExpired as error:
        raise ReviewError(f"git {args[0]} did not answer within {timeout} s") from error
    if completed.returncode != 0:
        message = (completed.stderr or completed.stdout).strip().splitlines()
        raise ReviewError(f"git {args[0]} failed: {message[-1] if message else completed.returncode}")
    return completed.stdout.strip()


def missing_from_godot(folder: Path) -> list[str]:
    """What Godot has not made yet for the material in folder: its resource, the import of each file.

    A pull request whose library is not built fails its checks: the editor
    builds a newly published material on its own once the project is open.
    """
    missing = []
    manifest = folder / MANIFEST
    resource = folder / (folder.name + RESOURCE_SUFFIX)
    if not resource.is_file() or resource.stat().st_mtime < manifest.stat().st_mtime:
        missing.append(resource.name)
    for path in sorted(folder.iterdir()):
        if path.suffix.lower() in (".png", ".jpg", ".jpeg", ".webp", ".exr"):
            if not path.with_name(path.name + IMPORT_SUFFIX).is_file():
                missing.append(path.name + IMPORT_SUFFIX)
    return missing


def prepare(root: Path, folder: Path, fetch: bool = True) -> Prepared:
    """Commit the material folder onto its review branch, from the latest develop.

    The branch is materials/<material id>. When it already exists (sent once,
    then corrected), the folder is committed on top of it.

    Raises:
        ReviewError: when the material is not complete, git is missing, or the repository refuses.
    """
    if not (folder / MANIFEST).is_file():
        raise ReviewError(f"{folder.name} is not in the library: publish it with Add to Library first")
    missing = missing_from_godot(folder)
    if missing:
        raise ReviewError(
            f"Godot has not built {folder.name} yet ({', '.join(missing[:3])}"
            + ("…" if len(missing) > 3 else "")
            + "): Godot builds it when it sees it (Preview in TurnTable makes it do so at once), then send it again"
        )
    _git(root, "rev-parse", "--git-dir")
    fetched = False
    if fetch:
        try:
            _git(root, "fetch", "--quiet", REMOTE, BASE_BRANCH, timeout=FETCH_TIMEOUT_SECONDS)
            fetched = True
        except ReviewError:
            fetched = False  # offline: the develop known locally is used, and the report says so
    base = f"{REMOTE}/{BASE_BRANCH}"
    try:
        _git(root, "rev-parse", "--verify", "--quiet", base)
    except ReviewError as error:
        raise ReviewError(f"{base} is unknown in this repository") from error

    branch = BRANCH_PREFIX + folder.name
    try:
        parent = _git(root, "rev-parse", "--verify", "--quiet", f"refs/heads/{branch}")
        updated = True
    except ReviewError:
        parent, updated = _git(root, "rev-parse", base), False

    relative = folder.resolve().relative_to(root.resolve()).as_posix()
    handle, index = tempfile.mkstemp(prefix="ds_review_index_")
    os.close(handle)
    os.remove(index)  # git makes its own index file at that path
    env = dict(os.environ, GIT_INDEX_FILE=index)
    try:
        _git(root, "read-tree", parent, env=env)
        _git(root, "add", "--all", "--", relative, env=env)
        files = [line for line in _git(root, "diff", "--cached", "--name-only", parent, env=env).splitlines() if line]
        if not files:
            raise ReviewError(f"{branch} already holds {folder.name} as it is: nothing new to send")
        tree = _git(root, "write-tree", env=env)
        on_develop = _path_exists(root, base, relative)
        verb = "update" if on_develop or updated else "add"
        message = f"feat(materials): {verb} {folder.name}\n\nPrepared from Blender (Dying Star > Send to Review).\n"
        commit = _git(root, "commit-tree", tree, "-p", parent, "-m", message)
        _git(root, "update-ref", f"refs/heads/{branch}", commit)
    finally:
        if os.path.exists(index):
            os.remove(index)
    return Prepared(branch=branch, commit=commit, files=files, updated=updated, fetched=fetched)


def _path_exists(root: Path, revision: str, relative: str) -> bool:
    try:
        return bool(_git(root, "ls-tree", "--name-only", revision, "--", relative))
    except ReviewError:
        return False
