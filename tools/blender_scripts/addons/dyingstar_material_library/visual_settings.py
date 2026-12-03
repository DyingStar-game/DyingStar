"""Dying Star Visual Settings: Blender shows the frame as the game does.

Single responsibility: switch the scene's colour management and the views'
field of view to the game's, put back what the artist had when switched off,
and say in every 3D view that it is on. Knows nothing about materials or
exports.

The numbers are not written here. They are read from the game itself, in the
repository, so a tuning of the game's look is Blender's at the next switch:

- the look of the frame, scenes/common/game_look.gd (GameLook.apply_look): the
  AgX tone mapper, lifted by LOOK_EXPOSURE;
- the field of view, SettingsManager.DEFAULT_FOV, else the player camera's
  (scenes/player/player.tscn). Vertical, as Godot's cameras read it.

What does not cross over: the contrast and saturation the game adds after AgX
(Blender's view settings have no such pair), the sky and the sun.
"""

from __future__ import annotations

import json
import math
import re
from pathlib import Path

import blf
import bpy

from . import preferences

GAME_LOOK_SUBPATH = ("scenes", "common", "game_look.gd")
SETTINGS_SUBPATH = ("scenes", "globals", "settings_manager.gd")
PLAYER_SUBPATH = ("scenes", "player", "player.tscn")

# Godot's own default for a Camera3D, when the project says nothing.
_GODOT_DEFAULT_FOV = 75.0
# A 3D view frames as a camera with a 72 mm sensor fitted to its larger side.
_VIEW_SENSOR_MM = 72.0

# Where the artist's own settings wait while the game's are on: a scene property, saved with the file.
_BACKUP_KEY = "dyingstar_visual_settings"

TITLE = "DyingStar Visual Settings"
# The yellow of the project's brand (ARES Hauling), easy to read over any viewport.
_TITLE_COLOUR = (1.0, 0.8, 0.0, 1.0)
_DETAIL_COLOUR = (1.0, 0.8, 0.0, 0.75)

_draw_handle = None


class SettingsError(RuntimeError):
    """Raised when the game's settings cannot be read."""


def _const(text: str, name: str) -> float | None:
    found = re.search(rf"^const\s+{name}\s*(?::\s*\w+\s*)?:?=\s*([0-9.]+)", text, re.MULTILINE)
    return float(found.group(1)) if found else None


def read_game(root: Path) -> dict:
    """The game's look of the frame and field of view, read from the repository.

    Raises:
        SettingsError: when game_look.gd is missing or holds no exposure.
    """
    look = root.joinpath(*GAME_LOOK_SUBPATH)
    if not look.is_file():
        raise SettingsError(f"{'/'.join(GAME_LOOK_SUBPATH)} not found. Check the repository root.")
    exposure = _const(look.read_text(encoding="utf-8"), "LOOK_EXPOSURE")
    if exposure is None or exposure <= 0.0:
        raise SettingsError(f"No LOOK_EXPOSURE in {'/'.join(GAME_LOOK_SUBPATH)}")

    fov = None
    settings = root.joinpath(*SETTINGS_SUBPATH)
    if settings.is_file():
        fov = _const(settings.read_text(encoding="utf-8"), "DEFAULT_FOV")
    player = root.joinpath(*PLAYER_SUBPATH)
    if fov is None and player.is_file():
        found = re.search(r"^fov = ([0-9.]+)", player.read_text(encoding="utf-8"), re.MULTILINE)
        fov = float(found.group(1)) if found else None
    return {"exposure": exposure, "fov": fov or _GODOT_DEFAULT_FOV}


def view_lens(vertical_fov: float, width: int, height: int) -> float:
    """The lens (mm) a 3D view of width x height pixels needs to show vertical_fov degrees vertically."""
    half = math.tan(math.radians(vertical_fov) / 2.0)
    if width > height:
        half *= width / max(height, 1)  # the view fits its sensor to its larger side, here the width
    return (_VIEW_SENSOR_MM / 2.0) / half


def is_on(scene) -> bool:
    return _BACKUP_KEY in scene


def _views(context):
    for window in context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == "VIEW_3D":
                yield area, area.spaces.active


def switch_on(context) -> dict:
    """Show the frame as the game does; the artist's settings are kept to be put back.

    Returns the game's numbers, for reporting.

    Raises:
        SettingsError: when the repository is not set or the game's settings cannot be read.
    """
    root = preferences.resolve_root()
    if root is None:
        raise SettingsError("Set the repository root in the add-on preferences first")
    game = read_game(root)
    scene = context.scene
    view = scene.view_settings
    if not is_on(scene):
        backup = {"view_transform": view.view_transform, "look": view.look, "exposure": view.exposure, "views": {}}
        camera = scene.camera.data if scene.camera is not None and scene.camera.type == "CAMERA" else None
        if camera is not None:
            backup["camera"] = {"name": camera.name, "sensor_fit": camera.sensor_fit,
                                "lens_unit": camera.lens_unit, "lens": camera.lens}
        for area, space in _views(context):
            backup["views"][str(area.as_pointer())] = space.lens
        scene[_BACKUP_KEY] = json.dumps(backup)

    view.view_transform = "AgX"
    view.look = "None"
    # Godot multiplies the light by its exposure; Blender counts its exposure in stops.
    view.exposure = math.log2(game["exposure"])
    camera = scene.camera.data if scene.camera is not None and scene.camera.type == "CAMERA" else None
    if camera is not None:
        camera.sensor_fit = "VERTICAL"
        camera.lens_unit = "FOV"
        camera.angle_y = math.radians(game["fov"])
    for area, space in _views(context):
        space.lens = view_lens(game["fov"], area.width, area.height)
        area.tag_redraw()
    scene["dyingstar_visual_fov"] = game["fov"]
    return game


def switch_off(context) -> None:
    """Put back what the artist had before the game's settings."""
    scene = context.scene
    if not is_on(scene):
        return
    backup = json.loads(scene[_BACKUP_KEY])
    view = scene.view_settings
    view.view_transform = backup["view_transform"]
    view.look = backup["look"]
    view.exposure = backup["exposure"]
    kept = backup.get("camera")
    camera = bpy.data.cameras.get(kept["name"]) if kept else None
    if camera is not None:
        camera.sensor_fit = kept["sensor_fit"]
        camera.lens_unit = kept["lens_unit"]
        camera.lens = kept["lens"]
    for area, space in _views(context):
        lens = backup["views"].get(str(area.as_pointer()))
        if lens is not None:
            space.lens = lens
        area.tag_redraw()
    del scene[_BACKUP_KEY]
    if "dyingstar_visual_fov" in scene:
        del scene["dyingstar_visual_fov"]


def _draw_banner() -> None:
    """The banner at the top of each 3D view while the game's settings are on."""
    context = bpy.context
    scene = getattr(context, "scene", None)
    region = getattr(context, "region", None)
    if scene is None or region is None or not is_on(scene):
        return
    scale = context.preferences.system.ui_scale
    font = 0
    detail = f"AgX  ·  exposure {scene.view_settings.exposure:+.2f}  ·  FOV {scene.get('dyingstar_visual_fov', 0):g}° vertical"
    blf.size(font, 15 * scale)
    width, _ = blf.dimensions(font, TITLE)
    top = region.height - 34 * scale
    blf.position(font, (region.width - width) / 2.0, top, 0)
    blf.color(font, *_TITLE_COLOUR)
    blf.enable(font, blf.SHADOW)
    blf.shadow(font, 3, 0.0, 0.0, 0.0, 0.8)
    blf.draw(font, TITLE)
    blf.size(font, 11 * scale)
    width, _ = blf.dimensions(font, detail)
    blf.position(font, (region.width - width) / 2.0, top - 18 * scale, 0)
    blf.color(font, *_DETAIL_COLOUR)
    blf.draw(font, detail)
    blf.disable(font, blf.SHADOW)


def register() -> None:
    global _draw_handle
    _draw_handle = bpy.types.SpaceView3D.draw_handler_add(_draw_banner, (), "WINDOW", "POST_PIXEL")


def unregister() -> None:
    global _draw_handle
    if _draw_handle is not None:
        bpy.types.SpaceView3D.draw_handler_remove(_draw_handle, "WINDOW")
        _draw_handle = None
