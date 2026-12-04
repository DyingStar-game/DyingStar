"""Exporting a model to the game, with the project's glTF settings.

Single responsibility: know where a .blend's model goes in the game and with
which export settings. Knows nothing about menus or about Godot.

The settings are not written here. They are the project's glTF export preset,
a file of the repository artists also load by hand from the export dialog's
Operator Presets: one definition, read from where it lives.

A model made of library materials is the one exception to the preset: it is
exported without its images. The .glb then carries the material names alone
and Godot assigns the library's own materials at import.
"""

from __future__ import annotations

import ast
import re
import shutil
from pathlib import Path

import bpy

from . import preferences

PRESET_NAME = "Godot_Export_Dying"
# Where the preset lives in the repository, and where Blender looks for the presets of that operator.
PRESET_SUBPATH = ("tools", "blender_scripts", "presets", "export_scene.gltf", PRESET_NAME + ".py")
_BLENDER_PRESET_DIR = "presets/operator/export_scene.gltf"

# The Blender sources mirror the game's assets: assets_blender/x.blend is the source of assets/x.glb.
SOURCES_DIR = "assets_blender"
ASSETS_DIR = "assets"
# What belongs to every planet, the art guide's default branch of the tree.
UNIVERSE_DIR = "_universe"

# Library materials are named mat_<family>_<description>; Godot resolves them by that name.
LIBRARY_PREFIX = "mat_"

# What a preset says about one export and not about the project.
_NOT_SETTINGS = frozenset({"filepath", "ui_tab", "will_save_settings", "gltf_export_id"})


class ExportError(RuntimeError):
    """Raised when the model cannot be exported, with the reason in the artist's terms."""


def preset_path() -> Path | None:
    """The project's glTF export preset, or None when the repository has none."""
    root = preferences.resolve_root()
    if root is None:
        return None
    path = root.joinpath(*PRESET_SUBPATH)
    return path if path.is_file() else None


def read_preset(path: Path) -> dict:
    """The settings a Blender operator preset assigns: its `op.<name> = <value>` lines."""
    settings = {}
    for statement in ast.parse(path.read_text(encoding="utf-8")).body:
        if not isinstance(statement, ast.Assign) or len(statement.targets) != 1:
            continue
        target = statement.targets[0]
        if not (isinstance(target, ast.Attribute) and isinstance(target.value, ast.Name) and target.value.id == "op"):
            continue
        if target.attr in _NOT_SETTINGS:
            continue
        try:
            settings[target.attr] = ast.literal_eval(statement.value)
        except ValueError:
            continue
    return settings


def settings() -> dict:
    """The preset's settings this Blender's glTF exporter knows.

    A preset saved by another Blender version may name options this one has
    not: they are left out rather than refused by the operator.

    Raises:
        ExportError: when the repository holds no preset.
    """
    path = preset_path()
    if path is None:
        raise ExportError(f"{'/'.join(PRESET_SUBPATH)} not found. Check the repository root.")
    known = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
    return {name: value for name, value in read_preset(path).items() if name in known}


def install_preset(destination: Path | None = None) -> Path | None:
    """Copy the project's preset where Blender lists the export dialog's Operator Presets.

    Returns the installed file, or None when there is nothing to install or
    nowhere to write it.
    """
    source = preset_path()
    if source is None:
        return None
    try:
        folder = destination or Path(bpy.utils.user_resource("SCRIPTS", path=_BLENDER_PRESET_DIR, create=True))
        folder.mkdir(parents=True, exist_ok=True)
        return Path(shutil.copyfile(source, folder / source.name))
    except OSError:
        return None


def target_path(blend_path: str, root: Path) -> Path | None:
    """Where the model of the .blend at blend_path goes in the game; None outside assets_blender/."""
    if not blend_path:
        return None
    try:
        relative = Path(blend_path).resolve().relative_to(root.resolve() / SOURCES_DIR)
    except ValueError:
        return None
    return (root / ASSETS_DIR / relative).with_suffix(".glb")


def resource_path(target: Path, root: Path) -> str:
    """The res:// path Godot knows the exported file by."""
    return "res://" + target.resolve().relative_to(root.resolve()).as_posix()


def current_target() -> Path:
    """Where the model of the open file goes.

    Raises:
        ExportError: when the open file has no place in the game.
    """
    root = preferences.resolve_root()
    if root is None:
        raise ExportError("Set the repository root in the add-on preferences first")
    if not bpy.data.filepath:
        raise ExportError(f"Save this file under {SOURCES_DIR}/ first: its place there is its place in the game")
    target = target_path(bpy.data.filepath, root)
    if target is None:
        raise ExportError(
            f"This file is not under {root.name}/{SOURCES_DIR}/: "
            f"{SOURCES_DIR}/x.blend is exported to {ASSETS_DIR}/x.glb"
        )
    return target


def has_place() -> bool:
    """Whether the open file is saved where its model has a place in the game."""
    root = preferences.resolve_root()
    return root is not None and target_path(bpy.data.filepath, root) is not None


def model_name(context) -> str:
    """The name the model goes by: the file's when it was saved, else its main object's, in snake_case."""
    if bpy.data.filepath:
        return Path(bpy.data.filepath).stem
    obj = context.active_object or next((obj for obj in context.scene.objects if obj.parent is None), None)
    if obj is None:
        return "untitled"
    name = re.sub(r"[^0-9a-z]+", "_", obj.name.lower()).strip("_")
    return name or "untitled"


def _sources_folder(path: Path, root: Path) -> Path | None:
    """The folder under assets_blender/ that matches path, a model under assets/ or a source under assets_blender/."""
    for top in (ASSETS_DIR, SOURCES_DIR):
        try:
            return root / SOURCES_DIR / path.parent.relative_to(root / top)
        except ValueError:
            continue
    return None


def folder_for(name: str, root: Path) -> Path | None:
    """Where a model called name belongs, judged from the project's own files; None when nothing tells.

    A model of that name already in the game is re-exported where it is.
    Otherwise its category prefix ([category]_[descriptor], the naming
    convention of the art guide: truck_, container_, furn_…) decides: the
    folder that holds the most models and sources with that prefix.
    """
    sources = root / SOURCES_DIR
    files = [path for top, pattern in ((ASSETS_DIR, "*.glb"), (SOURCES_DIR, "*.blend"))
             for path in (root / top).rglob(pattern)]
    for path in files:
        if path.stem.lower() == name.lower():
            return _sources_folder(path, root)
    prefix = name.split("_", 1)[0].lower()
    if prefix == name.lower():
        return None  # no category prefix to go by
    counts: dict[Path, int] = {}
    for path in files:
        if path.stem.lower().startswith(prefix + "_"):
            folder = _sources_folder(path, root)
            if folder is not None and folder != sources:
                counts[folder] = counts.get(folder, 0) + 1
    return max(counts, key=lambda folder: (counts[folder], -len(folder.parts))) if counts else None


# The folder chosen at the last save, for the next model that nothing places (a session's work goes together).
_last_folder: Path | None = None


def suggested_place(context=None) -> Path | None:
    """Where to offer to save a file that has no place yet: its name, in the folder it most likely belongs to.

    The folder of a model of that name or category in the project, else the
    one chosen last time, else assets_blender/_universe/.
    """
    root = preferences.resolve_root()
    if root is None:
        return None
    name = model_name(context or bpy.context)
    folder = folder_for(name, root)
    if folder is None:
        last = _last_folder if _last_folder is not None and target_path(str(_last_folder / "x.blend"), root) else None
        folder = last or root / SOURCES_DIR / UNIVERSE_DIR
    return folder / (name + ".blend")


def store(filepath: str) -> Path:
    """Save the open file at filepath, which gives its model a place in the game.

    Raises:
        ExportError: when filepath is not under assets_blender/, or the file cannot be saved there.
    """
    root = preferences.resolve_root()
    if root is None:
        raise ExportError("Set the repository root in the add-on preferences first")
    place = Path(filepath).with_suffix(".blend")
    if target_path(str(place), root) is None:
        raise ExportError(f"Choose a folder under {root.name}/{SOURCES_DIR}/: nothing was saved")
    try:
        place.parent.mkdir(parents=True, exist_ok=True)
        outcome = bpy.ops.wm.save_as_mainfile(filepath=str(place))
    except (OSError, RuntimeError) as error:
        raise ExportError(f"Cannot save {place}: {error}") from error
    if outcome != {"FINISHED"}:
        raise ExportError(f"{place} was not saved")
    global _last_folder
    _last_folder = place.parent
    return place


def is_published(material, library: Path | None = None) -> bool:
    """Whether the library holds the material: its folder has a material.json (Export to Library writes it)."""
    library = library if library is not None else preferences.materials_dir()
    return library is not None and (library / material.name / "material.json").is_file()


def unpublished_materials(objects, library: Path | None = None) -> list:
    """The materials named mat_… that the library does not hold yet, once each: (object, slot index, material)."""
    found, seen = [], set()
    for obj in objects:
        for index, slot in enumerate(getattr(obj, "material_slots", ())):
            material = slot.material
            if material is None or material.name in seen or not material.name.startswith(LIBRARY_PREFIX):
                continue
            seen.add(material.name)
            if not is_published(material, library):
                found.append((obj, index, material))
    return found


def foreign_materials(objects, library: Path | None = None) -> list[str]:
    """The names of the materials on objects that Godot will not find in the library, sorted.

    A material not named mat_…, and one named so that was never published:
    its folder under library holds no material.json (Export to Library writes
    it). Godot finds neither, so their images must travel with the model.
    library defaults to the repository's material library.
    """
    library = library if library is not None else preferences.materials_dir()
    names = set()
    for obj in objects:
        for slot in getattr(obj, "material_slots", ()):
            material = slot.material
            if material is None:
                continue
            if not material.name.startswith(LIBRARY_PREFIX) or not is_published(material, library):
                names.add(material.name)
    return sorted(names)


def export(context) -> tuple[Path, list[str]]:
    """Export the open file's model to its place in the game.

    Returns the file written and the materials Godot will not find in the
    library (their images were exported with the model): not named mat_…, or
    named so and never published with Export to Library.

    Raises:
        ExportError: when the file has no place in the game or the export fails.
    """
    target = current_target()
    options = settings()
    foreign = foreign_materials(context.scene.objects)
    if not foreign:
        options["export_image_format"] = "NONE"
    target.parent.mkdir(parents=True, exist_ok=True)
    try:
        outcome = bpy.ops.export_scene.gltf(filepath=str(target), **options)
    except (RuntimeError, TypeError) as error:
        raise ExportError(f"glTF export failed: {error}") from error
    if outcome != {"FINISHED"}:
        raise ExportError("glTF export did not finish")
    return target, foreign
