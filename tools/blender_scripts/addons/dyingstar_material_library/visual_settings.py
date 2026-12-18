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

The light comes from the Asset TurnTable, which runs the game's sky shader:
each time its game lighting changes it leaves the sky as an HDR panorama and
its sun in the project's .godot folder (addons/dyingstar/turntable/
light_export.gd). Blender puts them in as a world and a sun lamp, and follows
while the switch is on: move the sun or pick another planet in the TurnTable,
the scene follows within a second. Before the TurnTable has been opened once
on its game lighting there is no light to take, and the scene keeps its own.

What does not cross over: the contrast and saturation the game adds after AgX
(Blender's view settings have no such pair).
"""

from __future__ import annotations

import json
import math
import re
from pathlib import Path

import blf
import bpy
from mathutils import Vector

from . import preferences

GAME_LOOK_SUBPATH = ("scenes", "common", "game_look.gd")
SETTINGS_SUBPATH = ("scenes", "globals", "settings_manager.gd")
PLAYER_SUBPATH = ("scenes", "player", "player.tscn")
# Where the TurnTable leaves its game lighting (light_export.gd DIR, LIGHT_FILE).
LIGHT_SUBPATH = (".godot", "dyingstar", "game_light")
LIGHT_FILE = "light.json"

# What this switch adds to the scene, removed when it is switched off.
_WORLD_NAME = "DyingStar Sky"
_SUN_NAME = "DyingStar Sun"
# Godot's panorama (RenderingServer.sky_bake_panorama) runs the other way round from Blender's equirectangular
# mapping: the direction is turned into Godot's reading before the lookup. Its sky is at the top, as Blender's
# (checked on a real export: blue above, the ground's brown below, the glow where the sun stands).
_PANORAMA_FLIP_VERTICAL = False
# The engines the 3D views can be drawn with while the switch is on, as the menu names them.
EEVEE = "EEVEE"
CYCLES = "CYCLES"
ENGINES = (EEVEE, CYCLES)
# EEVEE's name across Blender versions.
_EEVEE = ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT")
# Where the engine chosen is kept: a scene property, saved with the file.
_ENGINE_KEY = "dyingstar_visual_engine"
# Seconds between two looks at the TurnTable's light while the switch is on.
_WATCH_SECONDS = 1.0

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


def read_light(root: Path) -> dict | None:
    """The TurnTable's last game lighting, with "sky_path" and "stamp"; None when it never left one."""
    folder = root.joinpath(*LIGHT_SUBPATH)
    path = folder / LIGHT_FILE
    try:
        light = json.loads(path.read_text(encoding="utf-8"))
        sky = folder / light["sky"]["file"]
        light["sky_path"] = str(sky)
        light["stamp"] = path.stat().st_mtime
        if not sky.is_file():
            return None
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return light


def blender_axes(godot: list) -> Vector:
    """A direction in Godot's axes (Y up, -Z forward) in Blender's (Z up, Y forward)."""
    x, y, z = godot
    return Vector((x, -z, y))


def sun_strength(energy: float) -> float:
    """Blender's sun strength (W/m²) for a Godot DirectionalLight3D energy.

    Godot multiplies a light's energy by pi before its diffuse term divides by
    pi: energy 1 lights a white surface to 1. Blender's sun of strength S lights
    it to S / pi.
    """
    return math.pi * energy


def _sky_world(light: dict) -> bpy.types.World:
    """The world that shows the TurnTable's sky panorama, made or updated."""
    world = bpy.data.worlds.get(_WORLD_NAME) or bpy.data.worlds.new(_WORLD_NAME)
    world.use_nodes = True
    tree = world.node_tree
    tree.nodes.clear()
    coords = tree.nodes.new("ShaderNodeTexCoord")
    split = tree.nodes.new("ShaderNodeSeparateXYZ")
    join = tree.nodes.new("ShaderNodeCombineXYZ")
    texture = tree.nodes.new("ShaderNodeTexEnvironment")
    background = tree.nodes.new("ShaderNodeBackground")
    output = tree.nodes.new("ShaderNodeOutputWorld")
    tree.links.new(coords.outputs["Generated"], split.inputs[0])
    # Godot's panorama is read at (-y, -x, z) of Blender's direction: the two run opposite ways round and
    # start half a turn apart. Checked by rendering the world toward the sun lamp and away from it.
    for source, target in (("Y", "X"), ("X", "Y")):
        negate = tree.nodes.new("ShaderNodeMath")
        negate.operation = "MULTIPLY"
        negate.inputs[1].default_value = -1.0
        tree.links.new(split.outputs[source], negate.inputs[0])
        tree.links.new(negate.outputs[0], join.inputs[target])
    if _PANORAMA_FLIP_VERTICAL:
        flip = tree.nodes.new("ShaderNodeMath")
        flip.operation = "MULTIPLY"
        flip.inputs[1].default_value = -1.0
        tree.links.new(split.outputs["Z"], flip.inputs[0])
        tree.links.new(flip.outputs[0], join.inputs["Z"])
    else:
        tree.links.new(split.outputs["Z"], join.inputs["Z"])
    tree.links.new(join.outputs[0], texture.inputs["Vector"])
    image = bpy.data.images.load(light["sky_path"], check_existing=True)
    image.reload()
    image.colorspace_settings.name = "Linear Rec.709" if "Linear Rec.709" in _colour_spaces(image) else "Non-Color"
    texture.image = image
    tree.links.new(texture.outputs["Color"], background.inputs["Color"])
    background.inputs["Strength"].default_value = float(light["sky"].get("energy", 1.0))
    tree.links.new(background.outputs[0], output.inputs["Surface"])
    return world


def _colour_spaces(image) -> list:
    return [item.identifier for item in image.colorspace_settings.bl_rna.properties["name"].enum_items]


def _sun(scene, light: dict) -> bpy.types.Object:
    """The sun lamp of the TurnTable's star, made or updated."""
    obj = bpy.data.objects.get(_SUN_NAME)
    if obj is None or obj.type != "LIGHT":
        obj = bpy.data.objects.new(_SUN_NAME, bpy.data.lights.new(_SUN_NAME, "SUN"))
    if scene.collection.objects.get(obj.name) is None:
        scene.collection.objects.link(obj)
    sun = light["sun"]
    obj.data.energy = sun_strength(float(sun["energy"]))
    obj.data.color = sun["color_linear"]
    obj.data.angle = math.radians(float(sun.get("angular_diameter_deg", 0.5)))
    # A sun lamp shines along its -Z: its +Z points at the star.
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = blender_axes(sun["to_star"]).normalized().to_track_quat("Z", "Y")
    obj.hide_select = True
    return obj


def apply_light(scene, light: dict) -> None:
    scene.world = _sky_world(light)
    _sun(scene, light)
    scene["dyingstar_visual_light"] = json.dumps(
        {"planet": light.get("planet", ""), "elevation": light.get("elevation_deg", 0.0), "stamp": light["stamp"]}
    )


def _remove_light(scene) -> None:
    obj = bpy.data.objects.get(_SUN_NAME)
    if obj is not None:
        data = obj.data
        bpy.data.objects.remove(obj)
        if data is not None and data.users == 0:
            bpy.data.lights.remove(data)
    if "dyingstar_visual_light" in scene:
        del scene["dyingstar_visual_light"]


def _watch():
    """While the switch is on, take the TurnTable's light again whenever it changes."""
    scene = getattr(bpy.context, "scene", None)
    if scene is None or not is_on(scene):
        return None
    root = preferences.resolve_root()
    light = read_light(root) if root is not None else None
    shown = json.loads(scene.get("dyingstar_visual_light", "{}")).get("stamp")
    if light is not None and light["stamp"] != shown:
        apply_light(scene, light)
        for window in bpy.context.window_manager.windows:
            for area in window.screen.areas:
                if area.type == "VIEW_3D":
                    area.tag_redraw()
    return _WATCH_SECONDS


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
            shading = space.shading
            backup["views"][str(area.as_pointer())] = {
                "lens": space.lens, "shading": shading.type,
                "scene_lights": shading.use_scene_lights, "scene_world": shading.use_scene_world,
                "scene_lights_render": shading.use_scene_lights_render,
                "scene_world_render": shading.use_scene_world_render,
            }
        backup["world"] = scene.world.name if scene.world is not None else None
        backup["engine"] = scene.render.engine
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
    light = read_light(root)
    if light is not None:
        apply_light(scene, light)
    for area, space in _views(context):
        space.lens = view_lens(game["fov"], area.width, area.height)
    scene["dyingstar_visual_fov"] = game["fov"]
    _apply_engine(context)
    if not bpy.app.timers.is_registered(_watch):
        bpy.app.timers.register(_watch, first_interval=_WATCH_SECONDS, persistent=True)
    game["light"] = light
    return game


def engine(scene) -> str:
    """The engine the 3D views are drawn with while the switch is on: EEVEE or CYCLES."""
    chosen = scene.get(_ENGINE_KEY, EEVEE)
    return chosen if chosen in ENGINES else EEVEE


def set_engine(context, chosen: str) -> None:
    """Draw the 3D views with EEVEE or CYCLES while the switch is on; kept with the scene for the next time."""
    if chosen not in ENGINES:
        raise SettingsError(f"Unknown engine {chosen}: {', '.join(ENGINES)}")
    context.scene[_ENGINE_KEY] = chosen
    if is_on(context.scene):
        _apply_engine(context)


def _apply_engine(context) -> None:
    """Put the scene on the chosen engine and its 3D views in the mode that draws with it, lit by the scene.

    EEVEE: Material Preview, quick, close to what Godot draws. Cycles: Rendered, path traced, slower; Blender has
    no Material Preview for it.
    """
    scene = context.scene
    if engine(scene) == CYCLES and _set_engine_name(scene, CYCLES):
        for area, space in _views(context):
            space.shading.type = "RENDERED"
            space.shading.use_scene_lights_render = True
            space.shading.use_scene_world_render = True
            area.tag_redraw()
        return
    if scene.render.engine not in _EEVEE:
        any(_set_engine_name(scene, name) for name in _EEVEE)
    for area, space in _views(context):
        space.shading.type = "MATERIAL"
        space.shading.use_scene_lights = True
        space.shading.use_scene_world = True
        area.tag_redraw()


def _set_engine_name(scene, name: str) -> bool:
    """Put the scene on the engine called name; whether this Blender has it.

    Tried rather than looked up: the engine list Python reads holds the
    engines built in, not those an add-on brings (Cycles is one).
    """
    try:
        scene.render.engine = name
    except TypeError:
        return False
    return True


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
        kept_view = backup["views"].get(str(area.as_pointer()))
        if isinstance(kept_view, dict):
            space.lens = kept_view["lens"]
            space.shading.type = kept_view["shading"]
            space.shading.use_scene_lights = kept_view["scene_lights"]
            space.shading.use_scene_world = kept_view["scene_world"]
            space.shading.use_scene_lights_render = kept_view.get("scene_lights_render", True)
            space.shading.use_scene_world_render = kept_view.get("scene_world_render", True)
        area.tag_redraw()
    _remove_light(scene)
    if backup.get("engine") and scene.render.engine != backup["engine"]:
        scene.render.engine = backup["engine"]
    if "world" in backup:
        scene.world = bpy.data.worlds.get(backup["world"]) if backup["world"] else None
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
    detail = f"{'Cycles' if engine(scene) == CYCLES else 'EEVEE'}  ·  AgX  ·  exposure {scene.view_settings.exposure:+.2f}  ·  FOV {scene.get('dyingstar_visual_fov', 0):g}° vertical"
    light = json.loads(scene.get("dyingstar_visual_light", "{}"))
    if light:
        detail += f"  ·  light: {light.get('planet') or 'game'}, sun {light.get('elevation', 0):.0f}°"
    else:
        detail += "  ·  no light yet: open the TurnTable in Godot (lighting: Game)"
    blf.size(font, 15 * scale)
    width, _ = blf.dimensions(font, TITLE)
    # Below the view's header and tool settings, which overlap the top of the region when transparent.
    covered = sum(other.height for other in context.area.regions
                  if other.type in ("HEADER", "TOOL_HEADER") and other.alignment == "TOP") if context.area else 0
    top = region.height - covered - 26 * scale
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
    if bpy.app.timers.is_registered(_watch):
        bpy.app.timers.unregister(_watch)
    if _draw_handle is not None:
        bpy.types.SpaceView3D.draw_handler_remove(_draw_handle, "WINDOW")
        _draw_handle = None
