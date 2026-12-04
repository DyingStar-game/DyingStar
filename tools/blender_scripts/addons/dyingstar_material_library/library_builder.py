"""Regenerating the Asset Browser library.

Single responsibility: run build_asset_library.py in a separate Blender
process and report what happened. Knows nothing about panels or materials.

Why a subprocess rather than doing it in-session: the build script starts from
an empty file and reconstructs the whole library, which would wipe the artist's
open scene. Running it separately keeps one single code path producing the
.blend, so the library is always the output of the same script whether it was
triggered from the addon or from the command line.
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import time
from pathlib import Path

import bpy

from . import preferences

BUILD_SCRIPT_RELATIVE_PATH = ("tools", "build_asset_library.py")
# The folder the build writes the library .blend into, declared in Blender as an asset library.
LIBRARY_DIR_RELATIVE_PATH = ("assets_blender", "_universe", "_shared", "materials")
# The .blend build_asset_library.py writes in that folder.
LIBRARY_FILE = "materials_library.blend"
# The name the documentation gives that library: a second clone would otherwise show a second "materials".
LIBRARY_NAME = "DyingStar Materials"

# The build is short, but a broken script must not hang Blender for ever.
BUILD_TIMEOUT_SECONDS = 300


class BuildError(RuntimeError):
    """Raised when the library could not be regenerated."""


def build_script_path() -> Path | None:
    root = preferences.resolve_root()
    if root is None:
        return None

    path = root.joinpath(*BUILD_SCRIPT_RELATIVE_PATH)
    return path if path.is_file() else None


def start_rebuild():
    """Start regenerating the library .blend in another Blender, without waiting for it.

    Returns a poll for progress.run: True once that Blender has ended.

    Raises:
        BuildError: when the script is missing or Blender cannot be started.
    """
    script = build_script_path()
    if script is None:
        raise BuildError("build_asset_library.py not found. Check the repository root.")
    command = [bpy.app.binary_path, "--background", "--factory-startup", "--python", str(script)]
    # What that Blender prints goes to a file, read once it ends: its last line says how it went.
    output = tempfile.TemporaryFile(mode="w+", encoding="utf-8", errors="replace")
    try:
        process = subprocess.Popen(
            command, stdout=output, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    except OSError as error:
        output.close()
        raise BuildError(f"Cannot run Blender: {error}") from error
    started = time.monotonic()

    def finished() -> bool:
        if process.poll() is None:
            if time.monotonic() - started > BUILD_TIMEOUT_SECONDS:
                process.kill()
                output.close()
                raise BuildError(f"The Asset Browser library rebuild timed out after {BUILD_TIMEOUT_SECONDS}s")
            return False
        output.seek(0)
        last = _last_meaningful_line(output.read())
        output.close()
        if process.returncode != 0:
            raise BuildError(f"The Asset Browser library rebuild failed: {last}")
        refresh_asset_browsers()
        return True

    return finished


def rebuild() -> str:
    """Regenerate the library .blend.

    Returns:
        The last meaningful line the script printed, for reporting.

    Raises:
        BuildError: when the script is missing, fails or times out.
    """
    script = build_script_path()
    if script is None:
        raise BuildError(
            "build_asset_library.py not found. Check the repository root."
        )

    command = [
        bpy.app.binary_path,
        "--background",
        "--factory-startup",  # ignore the artist's startup file and addons
        "--python",
        str(script),
    ]

    try:
        completed = subprocess.run(
            command,
            capture_output=True,
            text=True,
            timeout=BUILD_TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired as error:
        raise BuildError(f"Timed out after {BUILD_TIMEOUT_SECONDS}s") from error
    except OSError as error:
        raise BuildError(f"Cannot run Blender: {error}") from error

    if completed.returncode != 0:
        raise BuildError(_last_meaningful_line(completed.stderr or completed.stdout))

    return _last_meaningful_line(completed.stdout)


def _last_meaningful_line(output: str) -> str:
    """The last non-empty line, which is where the script reports its outcome."""
    lines = [line.strip() for line in (output or "").splitlines() if line.strip()]
    return lines[-1] if lines else "no output"


def library_blend() -> Path | None:
    """The library .blend the Asset Browser shows, or None when it was never built."""
    folder = library_dir()
    path = folder / LIBRARY_FILE if folder is not None else None
    return path if path is not None and path.is_file() else None


def make_local(name: str) -> bpy.types.Material:
    """The library material called name, made editable in the open file.

    A copy linked from the library becomes local, and everything that used the
    linked one uses it; when the file already holds a local copy under that
    name, that copy is used instead (never a second one, name.001). A material
    the file does not hold yet is appended from the library .blend.

    Raises:
        BuildError: when the material is neither in the file nor in the library .blend.
    """
    linked = next((m for m in bpy.data.materials if m.name == name and m.library is not None), None)
    local = next((m for m in bpy.data.materials if m.name == name and m.library is None), None)
    if linked is not None and local is not None:
        # The file already holds its own copy under the library's name: it takes the linked one's place. Made local
        # again, the linked one would come out as name.001, a name the library and Godot know nothing of.
        linked.user_remap(local)
        if linked.users == 0:
            bpy.data.materials.remove(linked)
        return local
    if linked is not None:
        made = linked.make_local()
        if made is not linked:
            linked.user_remap(made)
            if linked.users == 0:
                bpy.data.materials.remove(linked)
        if made.name != name and bpy.data.materials.get(name) is None:
            made.name = name
        return made
    if local is not None:
        return local
    blend = library_blend()
    if blend is None:
        raise BuildError("The library .blend was never built: Rebuild Asset Browser Library first")
    with bpy.data.libraries.load(str(blend), link=False) as (source, target):
        if name not in source.materials:
            raise BuildError(f"{name} is not in {blend.name}: Rebuild Asset Browser Library, or Add to Library first")
        target.materials = [name]
    return target.materials[0]


def revert(material: bpy.types.Material) -> bpy.types.Material:
    """Put the library's version of a local material in its place: nodes, maps and all, under the same name, used by
    the same objects. The local one is removed.

    Raises:
        BuildError: when the library .blend does not hold it.
    """
    name = material.name
    blend = library_blend()
    if blend is None:
        raise BuildError("The library .blend was never built: Rebuild Asset Browser Library first")
    with bpy.data.libraries.load(str(blend), link=False) as (source, target):
        if name not in source.materials:
            raise BuildError(f"{name} is not in {blend.name}: Rebuild Asset Browser Library first")
        target.materials = [name]
    fresh = target.materials[0]  # named name.001 while the local one still holds the name
    material.user_remap(fresh)
    bpy.data.materials.remove(material)
    fresh.name = name
    return fresh


def library_dir() -> Path | None:
    root = preferences.resolve_root()
    return root.joinpath(*LIBRARY_DIR_RELATIVE_PATH) if root else None


def _same_folder(first: str, second: Path) -> bool:
    try:
        return Path(bpy.path.abspath(first)).resolve() == second.resolve()
    except OSError:
        return False


def declared_library() -> str | None:
    """The name under which Blender knows this repository's library, None when it is not declared.

    Found by its folder, not its name: the artist may have named it otherwise,
    and another clone may hold a library of the same name.
    """
    folder = library_dir()
    if folder is None:
        return None
    for library in bpy.context.preferences.filepaths.asset_libraries:
        if _same_folder(library.path, folder):
            return library.name
    return None


def declare_library() -> str:
    """Declare this repository's library in Blender when it is not, and return its name.

    This is step 4 of the setup the documentation describes, done for the
    artist: the Preferences, File Paths, Asset Libraries entry.

    Raises:
        BuildError: when the repository is not set or the library cannot be declared.
    """
    known = declared_library()
    if known is not None:
        return known
    folder = library_dir()
    if folder is None:
        raise BuildError("Set the repository root in the add-on preferences first")
    folder.mkdir(parents=True, exist_ok=True)
    libraries = bpy.context.preferences.filepaths.asset_libraries
    try:
        bpy.ops.preferences.asset_library_add(directory=str(folder))
    except RuntimeError as error:
        raise BuildError(f"Cannot declare the asset library: {error}") from error
    added = next((library for library in libraries if _same_folder(library.path, folder)), None)
    if added is None:
        raise BuildError(f"Cannot declare the asset library at {folder}")
    added.name = LIBRARY_NAME
    bpy.context.preferences.is_dirty = True  # saved with the preferences, like an entry added by hand
    return added.name


def _show_library(area, name: str, tries: int = 10):
    """Point the Asset Browser in area at the library called name.

    A browser opened a moment ago has no file parameters until it has been
    drawn once: tried again on the next ticks (a bpy.app.timers callback).
    """
    space = area.spaces.active
    params = getattr(space, "params", None)
    if params is None:
        return 0.05 if tries > 0 else None
    params.asset_library_reference = name
    area.tag_redraw()
    return None


def open_asset_browser(context) -> str:
    """Show the library in an Asset Browser: the one open in this window, else a new window.

    Returns what was done, for reporting.

    Raises:
        BuildError: when the library cannot be declared.
    """
    name = declare_library()
    area = next((area for area in context.window.screen.areas if area.ui_type == "ASSETS"), None)
    if area is None:
        windows = set(context.window_manager.windows)
        bpy.ops.wm.window_new()
        window = next((window for window in context.window_manager.windows if window not in windows), None)
        if window is None:
            raise BuildError("Blender opened no window for the Asset Browser")
        area = max(window.screen.areas, key=lambda candidate: candidate.width * candidate.height)
        area.ui_type = "ASSETS"
    tries = iter(range(10, -1, -1))
    bpy.app.timers.register(lambda: _show_library(area, name, next(tries, 0)), first_interval=0.0)
    return f"Asset Browser on {name}"


def refresh_asset_browsers() -> bool:
    """Ask any open Asset Browser to re-read the library from disk.

    The operator only runs with an Asset Browser as the active area, so each
    one is refreshed under a temporary context override, region included: the
    poll rejects an override that names the area alone.

    Returns:
        True when at least one browser was refreshed. False means the artist is
        looking at a stale listing and has to press R, which is worth telling
        them rather than swallowing.
    """
    refreshed = False

    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.ui_type != "ASSETS":
                continue

            region = next(
                (r for r in area.regions if r.type == "WINDOW"), None
            )
            override = {"window": window, "area": area}
            if region is not None:
                override["region"] = region

            try:
                with bpy.context.temp_override(**override):
                    bpy.ops.asset.library_refresh()
                refreshed = True
            except (RuntimeError, TypeError, AttributeError):
                # An unusable area, or an API that moved. The caller reports it.
                pass

            area.tag_redraw()

    return refreshed
