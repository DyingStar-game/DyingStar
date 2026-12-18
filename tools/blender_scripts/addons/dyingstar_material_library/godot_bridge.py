"""Asking the Godot editor to show an asset.

Single responsibility: hand a request to the editor's Dying Star plugin, and
start the editor when none is there to take it. Knows nothing about exports or
menus.

The request is a small file in the project's .godot folder (never committed).
The plugin looks for it once a second and at start-up, removes it and shows the
asset in its TurnTable tab (addons/dyingstar/turntable/external_request.gd). A
request nobody removed means no editor is open on the project: one is started,
and finds the request waiting.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import time
from pathlib import Path

from . import preferences

# Shared with addons/dyingstar/turntable/external_request.gd.
REQUEST_SUBPATH = (".godot", "dyingstar", "turntable_request.json")

# How long an open editor is given to take the request before one is started.
TAKEN_TIMEOUT_SECONDS = 2.5
_POLL_SECONDS = 0.1

GODOT_ENVIRONMENT = "GODOT_BIN"
# The project needs the .NET build of the editor.
_EDITOR_PATTERN = "Godot_v*mono*"
_EDITOR_SUFFIXES = ("", ".exe", ".x86_64", ".arm64")


class BridgeError(RuntimeError):
    """Raised when the request cannot be handed to Godot."""


def request_path(root: Path) -> Path:
    return root.joinpath(*REQUEST_SUBPATH)


def write_request(root: Path, resource_path: str) -> Path:
    path = request_path(root)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"path": resource_path}), encoding="utf-8")
    except OSError as error:
        raise BridgeError(f"Cannot write the request for Godot: {error}") from error
    return path


def wait_taken(path: Path, timeout: float = TAKEN_TIMEOUT_SECONDS) -> bool:
    """Whether an open editor removed the request within timeout seconds."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not path.exists():
            return True
        time.sleep(_POLL_SECONDS)
    return not path.exists()


def _version_key(path: Path) -> list:
    return [int(part) if part.isdigit() else part for part in re.split(r"(\d+)", path.name.lower())]


def detect_editor(root: Path) -> Path | None:
    """The newest .NET Godot editor in a "Godot*" folder beside the repository, None when there is none.

    The windowed build is preferred to the console one, which opens a terminal.
    """
    found = []
    for folder in sorted(root.parent.glob("[Gg]odot*")):
        if not folder.is_dir():
            continue
        for pattern in (_EDITOR_PATTERN, "*/" + _EDITOR_PATTERN):
            found += [
                path for path in folder.glob(pattern)
                if path.is_file() and path.suffix.lower() in _EDITOR_SUFFIXES
            ]
    if not found:
        return None
    return max(found, key=lambda path: ("console" not in path.name.lower(), _version_key(path)))


def editor_path(root: Path) -> Path:
    """The Godot editor to start: the preference, else $GODOT_BIN, else one found beside the repository.

    Raises:
        BridgeError: when none is found.
    """
    for candidate in (preferences.godot_executable(), os.environ.get(GODOT_ENVIRONMENT, "")):
        if candidate and Path(candidate).is_file():
            return Path(candidate)
    detected = detect_editor(root)
    if detected is None:
        raise BridgeError(
            "Godot is not open on the project and its editor was not found: "
            "set Godot Editor in the add-on preferences"
        )
    return detected


def launch_editor(root: Path) -> Path:
    """Start the Godot editor on the project, detached from Blender.

    Raises:
        BridgeError: when the editor is not found or does not start.
    """
    editor = editor_path(root)
    try:
        subprocess.Popen(  # noqa: S603  (the artist's own editor, on their own project)
            [str(editor), "--editor", "--path", str(root)],
            cwd=str(root),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except OSError as error:
        raise BridgeError(f"Cannot start Godot ({editor}): {error}") from error
    return editor


def turntable_steps(root: Path, resource_path: str, said: list) -> list:
    """The steps of asking Godot for resource_path, for progress.run: write the request, wait for an open editor
    to take it (Blender stays usable meanwhile), else start one. said receives what happened."""
    state = {}

    def ask():
        state["request"] = write_request(root, resource_path)
        state["deadline"] = time.monotonic() + TAKEN_TIMEOUT_SECONDS

        def taken() -> bool:
            if not state["request"].exists():
                state["taken"] = True
                return True
            return time.monotonic() >= state["deadline"]

        return taken

    def open_or_start():
        if state.get("taken"):
            said.append(f"Godot shows {resource_path.rsplit('/', 1)[-1]} in the TurnTable")
        else:
            editor = launch_editor(root)
            said.append(f"Starting {editor.name}: it will open {resource_path.rsplit('/', 1)[-1]} in the TurnTable")
        return said[-1]

    return [("Waiting for Godot", ask), ("Opening the TurnTable", open_or_start)]


def show_in_turntable(root: Path, resource_path: str) -> str:
    """Ask Godot to show resource_path in its TurnTable; what happened, for reporting.

    Raises:
        BridgeError: when the request cannot be written, or no editor took it and none could be started.
    """
    request = write_request(root, resource_path)
    if wait_taken(request):
        return f"Godot shows {resource_path} in the TurnTable"
    editor = launch_editor(root)
    return f"Starting {editor.name}: it will open {resource_path} in the TurnTable"
