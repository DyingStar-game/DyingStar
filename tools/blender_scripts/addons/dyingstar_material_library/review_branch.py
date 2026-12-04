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


# No console window flashing on Windows for each git call.
_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)
# Seconds a folder's git state is kept: the panel draws often, git is asked seldom.
_STATE_SECONDS = 4.0
_states: dict = {}


def _git(root: Path, *args, env=None, timeout=GIT_TIMEOUT_SECONDS) -> str:
    try:
        completed = subprocess.run(
            ["git", *args], cwd=str(root), env=env, capture_output=True, text=True, timeout=timeout, check=False,
            creationflags=_NO_WINDOW,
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


def changed_files(root: Path, folder: Path) -> list[str] | None:
    """The files of the material folder that differ from the repository's current commit (new, changed, removed),
    [] when it is shared as it is, None when git cannot say. Kept a few seconds: the panel asks at every draw."""
    import time

    key = str(folder)
    now = time.monotonic()
    kept = _states.get(key)
    if kept is not None and now - kept[0] < _STATE_SECONDS:
        return kept[1]
    try:
        relative = folder.resolve().relative_to(root.resolve()).as_posix()
        output = _git(root, "status", "--porcelain", "--untracked-files=all", "--", relative)
        # "XY path" lines; the first one's leading blank is trimmed with the output's.
        files = [line[2:].strip() for line in output.splitlines() if line.strip()]
    except (ReviewError, ValueError):
        files = None
    _states[key] = (now, files)
    return files


def unshared_materials(root: Path, library: Path) -> list[str] | None:
    """The library materials whose folder differs from the repository's commit (added and never sent, or changed),
    by name, sorted; None when git cannot say. One git call for the whole library, kept a few seconds."""
    import time

    key = "library:" + str(library)
    now = time.monotonic()
    kept = _states.get(key)
    if kept is not None and now - kept[0] < _STATE_SECONDS:
        return kept[1]
    try:
        relative = library.resolve().relative_to(root.resolve()).as_posix()
        output = _git(root, "status", "--porcelain", "--untracked-files=all", "--", relative)
        names = set()
        for line in output.splitlines():
            path = line[2:].strip().strip('"')
            if not path.startswith(relative + "/"):
                continue
            folder = path[len(relative) + 1:].split("/", 1)[0]
            if folder.startswith("mat_") and (library / folder / MANIFEST).is_file():
                names.add(folder)
        found = sorted(names)
    except (ReviewError, ValueError):
        found = None
    _states[key] = (now, found)
    return found


def forget_states() -> None:
    """Ask git again at the next draw (after a publish or a branch made)."""
    _states.clear()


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
        forget_states()
    finally:
        if os.path.exists(index):
            os.remove(index)
    return Prepared(branch=branch, commit=commit, files=files, updated=updated, fetched=fetched)


# A push of a material's maps can take a while on a slow line; a stuck one must still end.
PUSH_TIMEOUT_SECONDS = 600


def start_push(root: Path, branch: str):
    """Start sending branch to GitHub, without waiting: a poll for progress.run, True once it is sent.

    The poll raises ReviewError, in the artist's terms, when GitHub refuses (no write access, not signed in) or
    the network fails.
    """
    import tempfile
    import time

    output = tempfile.TemporaryFile(mode="w+", encoding="utf-8", errors="replace")
    # No terminal to answer a prompt in: Git Credential Manager signs in through its own window instead.
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    try:
        process = subprocess.Popen(
            ["git", "push", "--set-upstream", REMOTE, branch], cwd=str(root), env=env, stdout=output,
            stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, creationflags=_NO_WINDOW,
        )
    except FileNotFoundError as error:
        output.close()
        raise ReviewError("git is not installed or not on the PATH: install Git for Windows, then try again") \
            from error
    started = time.monotonic()

    def sent() -> bool:
        if process.poll() is None:
            if time.monotonic() - started > PUSH_TIMEOUT_SECONDS:
                process.kill()
                output.close()
                raise ReviewError(f"Sending {branch} to GitHub did not end within {PUSH_TIMEOUT_SECONDS} s")
            return False
        output.seek(0)
        text = output.read()
        output.close()
        if process.returncode != 0:
            raise ReviewError(push_failure(text))
        forget_states()
        return True

    return sent


def push_failure(output: str) -> str:
    """Why a push failed, in the artist's terms, from what git printed."""
    lowered = output.lower()
    if "permission" in lowered or "403" in lowered or "denied" in lowered:
        return ("GitHub refused: your account cannot write to the DyingStar repository yet. Ask for access on the "
                "Discord, then Send to Review again (the branch is ready)")
    if "authentication" in lowered or "could not read username" in lowered or "terminal prompts disabled" in lowered:
        return ("GitHub needs you signed in: install Git for Windows (it brings the sign-in window), then Send to "
                "Review again")
    if "could not resolve host" in lowered or "unable to access" in lowered:
        return "GitHub could not be reached: check the connection, then Send to Review again"
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    # git says why on its "fatal:" or "error:" line; what follows is advice.
    reason = next((line for line in lines if line.startswith(("fatal:", "error:"))), lines[-1] if lines else "")
    return f"Sending to GitHub failed: {reason.removeprefix('fatal: ').removeprefix('error: ') or 'no reason given'}"


def _path_exists(root: Path, revision: str, relative: str) -> bool:
    try:
        return bool(_git(root, "ls-tree", "--name-only", revision, "--", relative))
    except ReviewError:
        return False
