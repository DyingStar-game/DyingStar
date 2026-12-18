"""The panels the artist sees.

Single responsibility: lay out the metadata fields and the detected maps in
the Material Properties tab. Contains no logic, every action delegates to an
operator.

The layout is split by scope. Everything in the Material Properties tab
concerns the active material and nothing else. Rebuilding the library acts on
every published material at once, so it lives in the Asset Browser's Library
menu instead: that is where the library itself is on screen, and the action
needs no material at all. The two used to be adjacent buttons of identical
weight in the same panel, which read as a pair they never were.
"""

from __future__ import annotations

import bpy

from . import (
    bpy_loader,
    credit,
    exporter,
    library_state,
    map_extractor,
    model_export,
    orm_packer,
    preferences,
    review_branch,
    shared_rules,
    tag_vocabulary,
)


def _size_label(image) -> str:
    if image is None or image.size[0] == 0:
        return "?"
    return f"{image.size[0]}x{image.size[1]}"


def _metadata_issues(images: dict, physical_size_m: tuple) -> list:
    """Run the shared rules in metadata-only mode.

    The panel redraws constantly, so pixel data is deliberately not read here.
    Rules needing it are skipped and run again, in full, at export time.
    """
    try:
        rules = shared_rules.load()
        samples, issues = bpy_loader.build_samples(images, with_pixels=False)
    except shared_rules.RulesUnavailable as error:
        return [("error", str(error))]

    issues.extend(rules.inspect(samples, None, physical_size_m))
    return [(issue.severity, issue.message) for issue in issues]


def _problem(layout, text: str, detail: str = "") -> None:
    """A blocking problem, in the only colour Blender's layout API offers."""
    row = layout.row()
    row.alert = True
    row.label(text=text, icon="ERROR")
    if detail:
        layout.label(text=detail)


def is_linked(material) -> bool:
    """Whether the material is linked from the library, and so read-only."""
    return material.library is not None


def linked_summary(material) -> list:
    """What the library says of a linked material, as (label, value) rows.

    The panel's fields are properties of the material, which the add-on fills in
    from the manifest. It cannot write to a linked material, and the generated
    library file does not hold them either, so the fields would show empty. The
    manifest is the source of truth anyway: it is read and shown as it is.

    Raises:
        exporter.ExportError: when the material is not in the library.
    """
    manifest = exporter.load_manifest(exporter.slugify(material.name))
    width, height = manifest_tile_size(manifest)
    rows = [
        ("Display Name", str(manifest.get("display_name", ""))),
        ("Author", str(manifest.get("author", ""))),
        ("License", str(manifest.get("license", ""))),
        ("Tags", ", ".join(manifest.get("tags", []))),
        ("Tile size", f"{width:g} m x {height:g} m"),
    ]
    alpha = manifest.get("alpha")
    if alpha:
        mode = str(alpha.get("mode", ""))
        rows.append(("Transparency", f"{mode} at {alpha.get('threshold', 0.5):g}" if mode == "scissor" else mode))
    if str(manifest.get("notes", "")).strip():
        rows.append(("Notes", str(manifest["notes"]).strip()))
    return rows


def manifest_tile_size(manifest: dict) -> tuple:
    """The real-world size of one UV tile a manifest declares, 1 m by 1 m when it says nothing."""
    size = manifest.get("physical_size_m", [1.0, 1.0])
    return float(size[0]), float(size[1])


def _draw_linked(layout, material) -> None:
    """The metadata of a linked material, read-only, straight from its manifest."""
    layout.label(text="Linked from the library: read-only", icon="LINKED")
    try:
        rows = linked_summary(material)
    except exporter.ExportError as error:
        _problem(layout, str(error))
        return

    box = layout.box()
    for label, value in rows:
        row = box.row()
        row.label(text=label)
        row.label(text=value)
    layout.label(text="Append it instead of linking to change it.", icon="INFO")


def _draw_author(layout, fields, trouble: str):
    """Who made it, in the credit forms of the project (the TurnTable's credit window): the fields of its kind,
    then the line they make or what is wrong with it (trouble). Returns the box, for what follows."""
    box = layout.box()
    box.prop(fields, "author_kind")
    column = box.column(align=True)
    if fields.author_kind == credit.MEMBER:
        column.prop(fields, "author_pseudo")
        column.prop(fields, "author_discord_id")
    elif fields.author_kind == credit.SOURCE:
        column.prop(fields, "author_site")
        column.prop(fields, "author_name")
        column.prop(fields, "author_url")
        if hasattr(fields, "author_licence"):
            column.prop(fields, "author_licence")
    else:
        column.prop(fields, "author", text="Line")
    if fields.author and not trouble:
        box.label(text=fields.author, icon="CHECKMARK")
    elif fields.author:
        box.label(text=trouble, icon="ERROR")
    return box


class DYINGSTAR_PT_model(bpy.types.Panel):
    """The model of this file: where it goes in the game, and who made it (asked before it is exported)."""

    bl_label = "Dying Star Model"
    bl_idname = "DYINGSTAR_PT_model"
    bl_space_type = "PROPERTIES"
    bl_region_type = "WINDOW"
    bl_context = "scene"

    @classmethod
    def poll(cls, context) -> bool:
        return preferences.resolve_root() is not None

    def draw(self, context) -> None:
        layout = self.layout
        root = preferences.resolve_root()
        try:
            target = model_export.current_target()
        except model_export.ExportError as error:
            target = None
            layout.label(text=str(error), icon="INFO")
        if target is not None:
            layout.label(text=f"Goes to {model_export.resource_path(target, root)}", icon="EXPORT")
            if model_export.is_credited(target, root):
                layout.label(text="Credited in the game: changed there, in the TurnTable's credit window",
                             icon="CHECKMARK")
                return
        fields = context.scene.dyingstar_model
        trouble = credit.model_problem(fields.author)
        box = _draw_author(layout, fields, trouble)
        if not fields.author:
            box.label(text="Asked before the model is exported", icon="ERROR")
        box.label(text="Written beside the model at its first export (<model>.txt)", icon="INFO")


class _MaterialPanel:
    """Shared placement and availability for every panel of this add-on."""

    bl_space_type = "PROPERTIES"
    bl_region_type = "WINDOW"
    bl_context = "material"

    @classmethod
    def poll(cls, context) -> bool:
        return context.object is not None and context.object.active_material is not None


class _MaterialSubPanel(_MaterialPanel):
    """A section of the material panel, hidden while the add-on is unconfigured."""

    bl_parent_id = "DYINGSTAR_PT_material_library"

    @classmethod
    def poll(cls, context) -> bool:
        return _MaterialPanel.poll(context) and preferences.materials_dir() is not None


class DYINGSTAR_PT_material_library(_MaterialPanel, bpy.types.Panel):
    """What this material is. Its publishing actions sit at the bottom, under Metadata and Maps (Publish)."""

    bl_label = "Dying Star Library"
    bl_idname = "DYINGSTAR_PT_material_library"
    bl_options = {"DEFAULT_CLOSED"}

    def draw(self, context) -> None:
        layout = self.layout
        material = context.object.active_material

        if preferences.materials_dir() is None:
            _problem(
                layout,
                "Set the repository root",
                "Preferences > Add-ons > Dying Star",
            )
            return

        self._draw_identity(layout, material)
        if is_linked(material):
            # Nothing can be written to it: no export, and its metadata is under
            # Metadata, read from the library.
            layout.separator()
            layout.label(text="Linked from the library: read-only", icon="LINKED")
            layout.operator("dyingstar.make_material_local", text="Make Local (to edit it)", icon="UNLINKED")

    @staticmethod
    def _draw_identity(layout, material) -> None:
        """The id that will be written, and whether it is already published."""
        try:
            material_id = exporter.slugify(material.name)
        except exporter.ExportError as error:
            _problem(layout, str(error))
            return

        box = layout.box()
        row = box.row()
        row.label(text="Library id")
        row.label(text=material_id)

        copy_of = _copy_of_library_material(material.name)
        if copy_of:
            _problem(
                box,
                f"A second copy of {copy_of} (Blender added the number)",
                f"Use {copy_of} itself (Make Local on it), or give this one a new name to make a new material.",
            )
        elif material_id != material.name:
            _problem(
                box,
                f"Rename the material to '{material_id}'",
                "Godot matches models to materials by this name.",
            )

        family, family_error = tag_vocabulary.check_family(material_id)
        if family_error:
            _problem(box, family_error, "The family drives footstep sounds in game.")
        elif family:
            row = box.row()
            row.label(text="Family")
            row.label(text=family)

        if exporter.find_manifest(material_id) is not None:
            now = library_state.state(material)
            if is_linked(material):
                box.label(text="Already in the library", icon="CHECKMARK")
            elif now == library_state.CHANGED:
                box.label(text="Changed since the library: Update in Library", icon="ERROR")
            elif now == library_state.SAME:
                box.label(text="In the library, unchanged", icon="CHECKMARK")
            else:
                box.label(text="In the library (not compared yet)", icon="INFO")
            if now == library_state.CHANGED:
                box.operator("dyingstar.revert_material_to_library", icon="LOOP_BACK")
        else:
            box.label(text="Not in the library yet", icon="INFO")


def _copy_of_library_material(name: str) -> str:
    """The library material name is a numbered copy of (mat_x.001 -> mat_x), "" when it is not one."""
    base, dot, number = name.rpartition(".")
    if not dot or not number.isdigit() or not base:
        return ""
    library = preferences.materials_dir()
    return base if library is not None and (library / base / "material.json").is_file() else ""


def send_pending(material):
    """Whether the material's library folder has something to send: True, False (shared as it is), or None when it
    is not in the library or git cannot say (the button stays, and says why when clicked)."""
    library, root = preferences.materials_dir(), preferences.resolve_root()
    if material is None or library is None or root is None:
        return None
    folder = library / material.name
    if not (folder / "material.json").is_file():
        return None
    files = review_branch.changed_files(root, folder)
    return None if files is None else bool(files)


def publish_label(material) -> str:
    """The publishing button's name: Add to Library for a new material, Update in Library for a changed one, Up to
    date in Library for one as the library has it."""
    if material is None or not library_state.in_library(material):
        return "Add to Library"
    return "Up to date in Library" if library_state.state(material) == library_state.SAME else "Update in Library"


class DYINGSTAR_PT_material_metadata(_MaterialSubPanel, bpy.types.Panel):
    """Filled once per material, so it starts collapsed."""

    bl_label = "Metadata"
    bl_idname = "DYINGSTAR_PT_material_metadata"
    bl_options = {"DEFAULT_CLOSED"}

    def draw(self, context) -> None:
        material = context.object.active_material
        if is_linked(material):
            _draw_linked(self.layout, material)
            return
        metadata = material.dyingstar

        column = self.layout.column(align=True)
        column.prop(metadata, "display_name")
        column.prop(metadata, "notes")
        box = _draw_author(self.layout, metadata, credit.problem(metadata.author))
        box.label(text=f"License: {credit.LICENSE} (required for the project's materials)", icon="INFO")

        self._draw_tags(self.layout, metadata)

    @staticmethod
    def _draw_tags(layout, metadata) -> None:
        box = layout.box()
        box.label(text="Tags")

        row = box.row(align=True)
        row.prop(metadata, "tag_to_add", text="")
        row.operator("dyingstar.add_material_tag", text="", icon="ADD")

        if not metadata.tags:
            box.label(text="No tag yet", icon="INFO")
            return

        for index, entry in enumerate(metadata.tags):
            row = box.row(align=True)
            row.label(text=entry.name)
            row.operator("dyingstar.remove_material_tag", text="", icon="X").index = index


class DYINGSTAR_PT_material_publish(_MaterialSubPanel, bpy.types.Panel):
    """The actions that publish the material, under its metadata and maps: filled in first, sent last."""

    bl_label = "Publish"
    bl_idname = "DYINGSTAR_PT_material_publish"
    bl_options = {"HIDE_HEADER"}
    # After Metadata and Maps, whatever the order the classes are registered in.
    bl_order = 100

    def draw(self, context) -> None:
        layout = self.layout
        # A material linked from the library cannot be changed, but it can still be sent to review and previewed:
        # neither writes to it.
        material = context.object.active_material
        if not is_linked(material):
            row = layout.row()
            # Nothing to publish while the material is as the library has it: greyed, and saying so.
            row.enabled = library_state.state(material) != library_state.SAME
            row.operator("dyingstar.export_material", text=publish_label(material), icon="EXPORT")
        row = layout.row()
        pending = send_pending(material)
        # A material shared as it is (on develop, unchanged) has nothing to send.
        row.enabled = pending is not False
        row.operator("dyingstar.send_material_to_review",
                     text="Send to Review…" if pending is not False else "Shared with the team (nothing to send)",
                     icon="URL")
        layout.operator("dyingstar.preview_material_in_turntable", icon="VIEW_CAMERA")


class DYINGSTAR_PT_material_maps(_MaterialSubPanel, bpy.types.Panel):
    """Re-read on every iteration of the shader graph, so it stays open."""

    bl_label = "Maps"
    bl_idname = "DYINGSTAR_PT_material_maps"

    def draw(self, context) -> None:
        layout = self.layout
        material = context.object.active_material
        metadata = material.dyingstar

        # One walk of the node tree per redraw. The panel redraws constantly, and
        # the button's availability and the list below both read this result.
        result = map_extractor.extract(material)

        if is_linked(material):
            # Its tile size and transparency are the library's, shown under
            # Metadata: the fields here would show a default it does not have.
            try:
                tile_size = manifest_tile_size(exporter.load_manifest(exporter.slugify(material.name)))
            except exporter.ExportError:
                tile_size = (1.0, 1.0)
            self._draw_detected(layout, result, tile_size)
            return

        row = layout.row(align=True)
        row.operator("dyingstar.detect_material_maps", icon="VIEWZOOM")
        # Only drawn when there are three separate maps to merge, so the button
        # is absent rather than greyed out on a material with nothing to pack.
        if orm_packer.can_pack(result.images):
            row.operator("dyingstar.pack_orm", icon="IMAGE_RGB")

        box = layout.box()
        box.label(text="Real-world tile size")
        row = box.row(align=True)
        row.prop(metadata, "physical_size_x")
        row.prop(metadata, "physical_size_y")

        # Only where transparency is in play: an opaque material has nothing to set.
        if result.alpha_linked or metadata.alpha_mode != "NONE":
            box = layout.box()
            box.label(text="Transparency")
            row = box.row(align=True)
            row.prop(metadata, "alpha_mode")
            if metadata.alpha_mode == "SCISSOR":
                row.prop(metadata, "alpha_threshold")

        if result.bake:
            layout.prop(metadata, "bake_size")
        self._draw_detected(layout, result, (metadata.physical_size_x, metadata.physical_size_y))

    @staticmethod
    def _draw_detected(layout, result, tile_size: tuple) -> None:
        """Show what the exporter would pick up, so surprises happen here."""
        box = layout.box()
        box.label(text="Detected maps")

        # No map is required: a plain colour is a complete material. Only a base
        # colour the node walk could not read stops the export.
        if result.albedo_color is not None:
            red, green, blue = result.albedo_color
            row = box.row()
            row.label(text="plain colour")
            row.label(text=f"{red:g}, {green:g}, {blue:g}")
            if not result.images:
                box.label(text="No map: a plain-coloured, smooth surface", icon="INFO")
        elif "albedo" not in result.images and "albedo" not in result.bake:
            _problem(box, "Base Color could not be read")

        # What the nodes compute and no image holds: baked into a map at export.
        for role in sorted(result.bake):
            row = box.row()
            row.label(text=role)
            row.label(text="baked from the nodes at export", icon="RENDER_STILL")

        # The values set by hand on the Principled, published as numbers.
        for name in ("roughness", "metallic"):
            value = getattr(result, name)
            if value is not None:
                row = box.row()
                row.label(text=name)
                row.label(text=f"{value:g}")

        for role in sorted(result.images):
            image = result.images[role]
            row = box.row()
            row.label(text=role)
            row.label(text=image.name if image is not None else "(empty)")
            row.label(text=_size_label(image))

        for severity, message in _metadata_issues(result.images, tile_size):
            if severity == "error":
                _problem(box, message)
            else:
                box.label(text=message, icon="INFO")

        for warning in result.warnings:
            _problem(box, warning)


## The Asset Browser's own Library menu. Named rather than imported, because a
## Blender that predates it must still be able to enable the add-on.
_LIBRARY_MENU = "ASSETBROWSER_MT_library"


def _draw_library_rebuild(self, context) -> None:
    """Add the rebuild action to the Asset Browser's Library menu.

    Not to the header: an appended header entry lands after the search field,
    at the far right of the editor, which is nowhere near the library it acts
    on. And not beside Blender's own refresh either, which only re-reads the
    library from disk while this regenerates it from the manifests. Two
    look-alike buttons doing different things would be a trap.
    """
    self.layout.separator()
    self.layout.operator(
        "dyingstar.rebuild_library",
        text="Rebuild Dying Star Library",
        icon="FILE_BLEND",
    )


CLASSES = (
    DYINGSTAR_PT_model,
    DYINGSTAR_PT_material_library,
    DYINGSTAR_PT_material_metadata,
    DYINGSTAR_PT_material_maps,
    DYINGSTAR_PT_material_publish,
)


def register() -> None:
    for cls in CLASSES:
        bpy.utils.register_class(cls)

    menu = getattr(bpy.types, _LIBRARY_MENU, None)
    if menu is not None:
        menu.append(_draw_library_rebuild)


def unregister() -> None:
    menu = getattr(bpy.types, _LIBRARY_MENU, None)
    if menu is not None:
        menu.remove(_draw_library_rebuild)

    for cls in reversed(CLASSES):
        bpy.utils.unregister_class(cls)
