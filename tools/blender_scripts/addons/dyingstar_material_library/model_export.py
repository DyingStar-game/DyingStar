"""Exporting a model to the game, with the project's glTF settings.

Single responsibility: know where a .blend's model goes in the game and with
which export settings. Knows nothing about menus or about Godot.

The Blender sources are not in the repository. They live in the folder the
add-on's preferences name (3D-Assets on the team's Nextcloud), which mirrors
the game's assets/: 3D-Assets/x.blend is the source of assets/x.glb. Its
_wip/ folder holds the drafts, which have no place in the game yet, and a
file named ..._kit holds several models an artist works on together: neither
is exported.

The settings are not written here. They are the project's glTF export preset,
a file of the repository artists also load by hand from the export dialog's
Operator Presets: one definition, read from where it lives.

A model made of library materials is the one exception to the preset: it is
exported without its images. The .glb then carries the material names alone
and Godot assigns the library's own materials at import.

A model is not exported without its credit. The game's own credit of the model
counts (a .txt of its name, of its set, or a library licence above it: what
the pull request check reads); for a model the game does not credit yet, the
file says who made it (Properties > Scene > Dying Star Model) and the export
writes <model>.txt beside the .glb.
"""

from __future__ import annotations

import ast
import re
import shutil
from pathlib import Path

import bpy

from . import credit, preferences, shared_rules

PRESET_NAME = "Godot_Export_Dying"
# Where the preset lives in the repository, and where Blender looks for the presets of that operator.
PRESET_SUBPATH = ("tools", "blender_scripts", "presets", "export_scene.gltf", PRESET_NAME + ".py")
_BLENDER_PRESET_DIR = "presets/operator/export_scene.gltf"

# The game's models: <model sources>/x.blend is the source of assets/x.glb.
ASSETS_DIR = "assets"
# What belongs to every planet, the art guide's default branch of the tree.
UNIVERSE_DIR = "_universe"
# The drafts of the model sources (the art guide's "models not yet ready to export"): no place in the game.
DRAFTS_DIR = "_wip"
# Third-party packs kept as they came (the animation library's .blend files): no place in the game either.
THIRD_PARTY_DIR = "_third_party"
# The folders at the top of the model sources whose files are never exported.
NOT_FOR_GAME_DIRS = (DRAFTS_DIR, THIRD_PARTY_DIR)
# How a kit's file name ends: several models an artist works on in one file, each saved in its own file to be exported.
KIT_SUFFIX = "_kit"
# A file name of the art guide: lowercase words and numbers joined by underscores, a dot only inside a number
# (habitat_12x2.6). No space, no capital, no version suffix (crate.002).
_TIDY_NAME = re.compile(r"[a-z0-9]+(?:(?:_|(?<=\d)\.(?=\d))[a-z0-9]+)*")
NO_SOURCES = "Set the model sources in the add-on preferences first: the 3D-Assets folder of the team's Nextcloud"
# Where the artist says who made the model.
CREDIT_PANEL = "Properties > Scene > Dying Star Model"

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


def _relative(blend_path: str, sources: Path | None) -> Path | None:
    """blend_path as a path inside the model sources; None when it is not in there."""
    if not blend_path or sources is None:
        return None
    try:
        return Path(blend_path).resolve().relative_to(sources.resolve())
    except ValueError:
        return None


def is_draft(blend_path: str, sources: Path | None) -> bool:
    """Whether the .blend at blend_path is not for the game: under the _wip/ (drafts) or _third_party/ folder of the
    model sources."""
    relative = _relative(blend_path, sources)
    return relative is not None and relative.parts[0] in NOT_FOR_GAME_DIRS


def is_kit(blend_path: str) -> bool:
    """Whether the .blend at blend_path is a kit, by its name: several models in one file, not a model of the game."""
    return Path(blend_path).stem.lower().endswith(KIT_SUFFIX)


def target_path(blend_path: str, root: Path, sources: Path | None) -> Path | None:
    """Where the model of the .blend at blend_path goes in the game; None outside the model sources, for a draft
    and for a kit."""
    relative = _relative(blend_path, sources)
    if relative is None or relative.parts[0] in NOT_FOR_GAME_DIRS or is_kit(blend_path):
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
    sources = preferences.model_sources_dir()
    if sources is None:
        raise ExportError(NO_SOURCES)
    if not bpy.data.filepath:
        raise ExportError(f"Save this file under {sources} first: its place there is its place in the game")
    if is_draft(bpy.data.filepath, sources):
        raise ExportError(
            f"This file is a draft or a third-party pack, under {'/ or '.join(NOT_FOR_GAME_DIRS)}/: save it at its place "
            f"under {sources.name}/ when it is ready for the game"
        )
    if is_kit(bpy.data.filepath) and _relative(bpy.data.filepath, sources) is not None:
        raise ExportError(
            f"This file is a kit (its name ends with {KIT_SUFFIX}): save each of its models in a file of its own, "
            f"named after the model, to export it"
        )
    target = target_path(bpy.data.filepath, root, sources)
    if target is None:
        raise ExportError(
            f"This file is not under {sources}: {sources.name}/x.blend is exported to {ASSETS_DIR}/x.glb"
        )
    return target


def has_place() -> bool:
    """Whether the open file is saved where its model has a place in the game."""
    root = preferences.resolve_root()
    return root is not None and target_path(bpy.data.filepath, root, preferences.model_sources_dir()) is not None


def model_name(context) -> str:
    """The name the model goes by: the file's when it was saved, else its main object's, in snake_case."""
    if bpy.data.filepath:
        return Path(bpy.data.filepath).stem
    obj = context.active_object or next((obj for obj in context.scene.objects if obj.parent is None), None)
    if obj is None:
        return "untitled"
    name = re.sub(r"[^0-9a-z]+", "_", obj.name.lower()).strip("_")
    return name or "untitled"


def _sources_folder(path: Path, root: Path, sources: Path) -> Path | None:
    """The folder of the model sources that matches path, a model under assets/ or a source; None for a draft."""
    for top in (root / ASSETS_DIR, sources):
        try:
            relative = path.parent.relative_to(top)
        except ValueError:
            continue
        return None if relative.parts[:1] and relative.parts[0] in NOT_FOR_GAME_DIRS else sources / relative
    return None


def folder_for(name: str, root: Path, sources: Path) -> Path | None:
    """Where a model called name belongs, judged from the game's models and their sources; None when nothing tells.

    A model of that name already in the game is re-exported where it is.
    Otherwise its category prefix ([category]_[descriptor], the naming
    convention of the art guide: truck_, container_, furn_…) decides: the
    folder that holds the most models and sources with that prefix. The
    drafts (_wip/) tell nothing: they are not where a model belongs.
    """
    files = [*(root / ASSETS_DIR).rglob("*.glb"), *sources.rglob("*.blend")]
    for path in files:
        folder = _sources_folder(path, root, sources)
        if folder is not None and path.stem.lower() == name.lower():
            return folder
    prefix = name.split("_", 1)[0].lower()
    if prefix == name.lower():
        return None  # no category prefix to go by
    counts: dict[Path, int] = {}
    for path in files:
        if path.stem.lower().startswith(prefix + "_"):
            folder = _sources_folder(path, root, sources)
            if folder is not None and folder != sources:
                counts[folder] = counts.get(folder, 0) + 1
    return max(counts, key=lambda folder: (counts[folder], -len(folder.parts))) if counts else None


def tidy_name(name: str) -> str:
    """name as the art guide writes a file name: lowercase, underscores for anything else, dots kept inside numbers."""
    name = re.sub(r"(?<!\d)\.|\.(?!\d)", "_", name.lower())
    return re.sub(r"[^0-9a-z.]+", "_", name).strip("_") or "untitled"


def is_tidy(name: str) -> bool:
    """Whether name is a file name of the art guide (see tidy_name)."""
    return _TIDY_NAME.fullmatch(name) is not None


# The folder chosen at the last save, for the next model that nothing places (a session's work goes together).
_last_folder: Path | None = None


def suggested_place(context=None) -> Path | None:
    """Where to offer to save a file that has no place yet: its name, in the folder it most likely belongs to.

    The folder of a model of that name or category in the game, else the one
    chosen last time, else the sources' _universe/. None when the preferences
    name no repository or no model sources.
    """
    root, sources = preferences.resolve_root(), preferences.model_sources_dir()
    if root is None or sources is None:
        return None
    name = tidy_name(model_name(context or bpy.context))
    folder = folder_for(name, root, sources)
    if folder is None:
        still_a_place = _last_folder is not None and target_path(str(_last_folder / "x.blend"), root, sources)
        folder = _last_folder if still_a_place else sources / UNIVERSE_DIR
    return folder / (name + ".blend")


def store(filepath: str) -> Path:
    """Save the open file at filepath, which gives its model a place in the game.

    Raises:
        ExportError: when filepath is not a place of the model sources (outside them, among the drafts, or a
            name the art guide does not write), or the file cannot be saved there.
    """
    root = preferences.resolve_root()
    if root is None:
        raise ExportError("Set the repository root in the add-on preferences first")
    sources = preferences.model_sources_dir()
    if sources is None:
        raise ExportError(NO_SOURCES)
    place = Path(filepath)
    if place.suffix != ".blend":  # added, not swapped: a name may end with a number (habitat_12x2.6)
        place = place.with_name(place.name + ".blend")
    if target_path(str(place), root, sources) is None:
        raise ExportError(
            f"Choose a folder under {sources}, outside {DRAFTS_DIR}/, and a name that does not end with "
            f"{KIT_SUFFIX}: nothing was saved"
        )
    if not is_tidy(place.stem):
        raise ExportError(
            f"Name the file as the game names its models, {tidy_name(place.stem)}.blend "
            f"(lowercase, underscores, no version suffix): nothing was saved"
        )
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
    """Whether the library holds the material: its folder has a material.json (Add to Library writes it)."""
    library = library if library is not None else preferences.materials_dir()
    return library is not None and (library / material.name / "material.json").is_file()


def used_slots(obj) -> list:
    """The (index, slot) of obj's material slots that its faces use: the glTF export leaves an empty slot out.

    A mesh tells it by its faces' material_index (one past the last slot is drawn with the last, as Blender
    does); any other object (a curve, text) keeps all its slots.
    """
    slots = list(enumerate(getattr(obj, "material_slots", ())))
    polygons = getattr(getattr(obj, "data", None), "polygons", None) if getattr(obj, "type", "") == "MESH" else None
    if polygons is None:
        return slots
    last = len(slots) - 1
    used = {min(polygon.material_index, last) for polygon in polygons}
    return [(index, slot) for index, slot in slots if index in used]


def unpublished_materials(objects, library: Path | None = None) -> list:
    """The materials named mat_… that the library does not hold yet, once each: (object, slot index, material)."""
    found, seen = [], set()
    for obj in objects:
        for index, slot in used_slots(obj):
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
    its folder under library holds no material.json (Add to Library writes
    it). Godot finds neither, so their images must travel with the model.
    library defaults to the repository's material library.
    """
    library = library if library is not None else preferences.materials_dir()
    names = set()
    for obj in objects:
        for _index, slot in used_slots(obj):
            material = slot.material
            if material is None:
                continue
            if not material.name.startswith(LIBRARY_PREFIX) or not is_published(material, library):
                names.add(material.name)
    return sorted(names)


def credit_file(target: Path) -> Path:
    """The credit file of the model at target: <model>.txt beside it."""
    return target.with_suffix(".txt")


def is_credited(target: Path, root: Path) -> bool:
    """Whether the game credits the model at target already: a .txt of its name or of its set, or a library
    licence above it. The reading is the pull request check's own (generate_credits.is_credited)."""
    try:
        credits = shared_rules.load_credits()
    except shared_rules.RulesUnavailable:
        return credit_file(target).is_file()
    folders, folder = {}, target.parent
    while folder != root and root in folder.parents:
        folders[folder] = [path for path in folder.iterdir() if path.is_file()] if folder.is_dir() else []
        folder = folder.parent
    return credits.is_credited(target, folders, root)


def credit_problem(scene, target: Path, root: Path) -> str:
    """Why the model at target cannot be exported for want of a credit; "" when the game credits it already or
    the file says who made it."""
    return "" if is_credited(target, root) else credit.model_problem(scene.dyingstar_model.author)


def require_credit(scene, target: Path, root: Path) -> None:
    """Refuse a model nobody is credited for.

    Raises:
        ExportError: when neither the game nor the file says who made the model.
    """
    trouble = credit_problem(scene, target, root)
    if trouble:
        raise ExportError(
            f"Say who made the model first ({CREDIT_PANEL}): it is not exported without a credit. {trouble}"
        )


def exported_objects(objects, options: dict) -> list:
    """The objects among objects that the export with options writes: the visible ones when the preset says
    use_visible, the selected ones when it says use_selection. A hidden object (a test terrain, a palette kept
    in an excluded collection) must not decide whether the images travel with the model."""
    chosen = list(objects)
    if options.get("use_visible"):
        chosen = [obj for obj in chosen if obj.visible_get()]
    if options.get("use_selection"):
        chosen = [obj for obj in chosen if obj.select_get()]
    return chosen


def model_objects(context) -> list:
    """The objects of the open file that its export writes, with the project's glTF settings (exported_objects).

    Raises:
        ExportError: when the repository holds no preset.
    """
    return exported_objects(context.scene.objects, settings())


def activate_lone_colour_attributes(objects) -> list[str]:
    """Make a mesh's colour attribute the active one when it is its only one and none is: the export writes the
    active attribute as COLOR_0, the mask Godot's painted metal reads (scratches, dirt, paint layer, light), and
    without an active one it wrote a white COLOR_0 and the mask as COLOR_1, unread. Returns the objects changed."""
    changed = []
    for obj in objects:
        colours = getattr(getattr(obj, "data", None), "color_attributes", None)
        if colours is not None and len(colours) == 1 and not colours.active_color_name:
            colours.active_color = colours[0]
            colours.render_color_index = 0
            changed.append(obj.name)
    return changed


# Quality of the WebP images a model carries of its own (0..100): 90 shows no loss on a 2K texture, ~6x lighter than PNG.
OWN_IMAGE_QUALITY = 90

# The library materials of the export in progress (export() sets it, the glTF hook reads it): empty otherwise, so an
# export from File > Export is left as it is.
_library_in_export: frozenset[str] = frozenset()


class LibraryTexturesLeftOut:
    """glTF exporter hook (exposed as glTF2ExportUserExtension by the add-on's __init__).

    During export(), a library material leaves with its name and factors only: Godot lays the library's own
    material on it at import, so its textures (the artist's preview in Blender) would only weigh the model down.
    A model's own materials keep theirs. The exporter writes only the images a material still points at.
    """

    def gather_material_hook(self, gltf2_material, blender_material, export_settings):
        if blender_material is not None and blender_material.name in _library_in_export:
            strip_textures(gltf2_material)

    def gather_material_unlit_hook(self, gltf2_material, blender_material, export_settings):
        self.gather_material_hook(gltf2_material, blender_material, export_settings)


def strip_textures(material) -> None:
    """Drop every texture of a glTF material: its PBR maps, normal, occlusion, emission, and the extensions that
    carry one (clearcoat, transmission…). Its name and factors stay."""
    pbr = material.pbr_metallic_roughness
    if pbr is not None:
        pbr.base_color_texture = None
        pbr.metallic_roughness_texture = None
    material.normal_texture = None
    material.occlusion_texture = None
    material.emissive_texture = None
    if material.extensions:
        material.extensions = {name: extension for name, extension in material.extensions.items()
                               if not _carries_texture(extension)}


def _carries_texture(extension) -> bool:
    data = getattr(extension, "extension", extension)
    return isinstance(data, dict) and any("texture" in key.lower() and value is not None
                                          for key, value in data.items())


def library_materials(objects, foreign) -> frozenset[str]:
    """The names of the library materials the exported objects use: every used material named mat_… but those
    of foreign (foreign_materials)."""
    return frozenset(slot.material.name for obj in objects for _index, slot in used_slots(obj)
                     if slot.material is not None and slot.material.name.startswith(LIBRARY_PREFIX)
                     and slot.material.name not in foreign)


def export(context) -> tuple[Path, list[str]]:
    """Export the open file's model to its place in the game.

    Returns the file written and the materials Godot will not find in the
    library (their images were exported with the model): not named mat_…, or
    named so and never published with Add to Library.

    Raises:
        ExportError: when the file has no place in the game, nobody is credited for the model, or the export fails.
    """
    target = current_target()
    root = preferences.resolve_root()
    to_credit = not is_credited(target, root)
    require_credit(context.scene, target, root)
    options = settings()
    objects = exported_objects(context.scene.objects, options)
    foreign = foreign_materials(objects)
    if not foreign:
        options["export_image_format"] = "NONE"
    else:  # a model's own images: WebP, a fifth of the PNGs' weight, read by Godot (EXT_texture_webp)
        options["export_image_format"], options["export_image_quality"] = "WEBP", OWN_IMAGE_QUALITY
    activate_lone_colour_attributes(objects)
    target.parent.mkdir(parents=True, exist_ok=True)
    global _library_in_export
    _library_in_export = library_materials(objects, foreign)
    try:
        outcome = bpy.ops.export_scene.gltf(filepath=str(target), **options)
    except (RuntimeError, TypeError) as error:
        raise ExportError(f"glTF export failed: {error}") from error
    finally:
        _library_in_export = frozenset()
    if outcome != {"FINISHED"}:
        raise ExportError("glTF export did not finish")
    if to_credit:  # never over a credit the game has: the TurnTable's credit window edits that one
        lines = credit.lines_of(context.scene.dyingstar_model.author)
        credit_file(target).write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    return target, foreign
