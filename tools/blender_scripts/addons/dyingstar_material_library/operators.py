"""Operators: the actions the artist can trigger.

Single responsibility: bridge the UI and the logic modules, and report back
through Blender's own reporting system. No node walking, no file writing —
those live in map_extractor and exporter.
"""

from __future__ import annotations

import time

import bpy

from . import (  # noqa: E402
    bpy_loader,
    credit,
    exporter,
    godot_bridge,
    handlers,
    library_state,
    library_builder,
    map_baker,
    map_extractor,
    model_export,
    orm_packer,
    preferences,
    preview_writer,
    progress,
    properties,
    shared_rules,
    review_branch,
    tag_vocabulary,
    visual_settings,
)


# How a model is exported to Godot, in the developer documentation.
EXPORT_RULES_URL = "https://developer.dyingstar-game.com/docs/creativeConcept/3d_models/#export-to-godot"


def _active_material(context) -> bpy.types.Material | None:
    obj = context.object
    return obj.active_material if obj is not None else None


def _editable_material(context) -> bpy.types.Material | None:
    """The active material, when the add-on may write to it.

    A material linked from the library is read-only: Blender refuses every
    write to it. The buttons that would fill it in or publish it are disabled
    rather than left to fail on a click.
    """
    material = _active_material(context)
    return material if material is not None and material.library is None else None


def _unreadable_base_colour(result: map_extractor.ExtractionResult) -> str:
    """Why a material cannot be published, in the artist's terms.

    No map is required, so the one thing left to stop an export is a base
    colour the node walk could not read. The walk already said why, in its
    warnings: repeat that reason here instead of a rule the artist would have
    to guess the cause of.
    """
    reason = result.warnings[0] if result.warnings else "Base Color could not be read"
    return (
        f"{reason}. Wire an image or leave a plain colour on the Principled's "
        "Base Color: no map is required, but the colour must be readable"
    )


def _found_summary(result: map_extractor.ExtractionResult) -> str:
    """What Detect Maps found, a plain colour included."""
    found = sorted(result.images)
    if result.bake:
        found.append(f"to bake at export: {', '.join(sorted(result.bake))}")
    if result.albedo_color is not None:
        red, green, blue = result.albedo_color
        found.insert(0, f"plain colour ({red:g}, {green:g}, {blue:g})")
    return f"Found: {', '.join(found)}"


class DYINGSTAR_OT_add_tag(bpy.types.Operator):
    bl_idname = "dyingstar.add_material_tag"
    bl_label = "Add Tag"
    bl_description = "Add the selected tag to this material"
    bl_options = {"REGISTER", "UNDO"}

    @classmethod
    def poll(cls, context) -> bool:
        return _editable_material(context) is not None

    def execute(self, context):
        metadata = _active_material(context).dyingstar
        tag = metadata.tag_to_add

        if not tag:
            self.report({"WARNING"}, "No tag selected")
            return {"CANCELLED"}

        if metadata.has_tag(tag):
            self.report({"INFO"}, f"'{tag}' is already set")
            return {"CANCELLED"}

        metadata.tags.add().name = tag
        return {"FINISHED"}


class DYINGSTAR_OT_remove_tag(bpy.types.Operator):
    bl_idname = "dyingstar.remove_material_tag"
    bl_label = "Remove Tag"
    bl_description = "Remove this tag from the material"
    bl_options = {"REGISTER", "UNDO"}

    index: bpy.props.IntProperty()

    @classmethod
    def poll(cls, context) -> bool:
        return _editable_material(context) is not None

    def execute(self, context):
        _active_material(context).dyingstar.tags.remove(self.index)
        return {"FINISHED"}


class DYINGSTAR_OT_detect_maps(bpy.types.Operator):
    """Read the node tree and report what the exporter would pick up."""

    bl_idname = "dyingstar.detect_material_maps"
    bl_label = "Detect Maps"
    bl_description = "Analyse the node tree and fill in the tile size"
    bl_options = {"REGISTER", "UNDO"}

    @classmethod
    def poll(cls, context) -> bool:
        return _editable_material(context) is not None

    def execute(self, context):
        material = _active_material(context)
        result = map_extractor.extract(material)

        for warning in result.warnings:
            self.report({"WARNING"}, warning)

        if not result.is_usable():
            self.report({"ERROR"}, _unreadable_base_colour(result))
            return {"CANCELLED"}

        metadata = material.dyingstar
        metadata.physical_size_x = result.physical_size_m[0]
        metadata.physical_size_y = result.physical_size_m[1]
        if result.alpha_mode is not None:
            metadata.alpha_mode = result.alpha_mode
        if result.alpha_threshold is not None:
            metadata.alpha_threshold = result.alpha_threshold

        self.report({"INFO"}, _found_summary(result))
        return {"FINISHED"}


class DYINGSTAR_OT_export_material(bpy.types.Operator):
    """Write this material into the shared library."""

    bl_idname = "dyingstar.export_material"
    bl_label = "Add to Library"
    bl_description = "Copy the maps and write material.json into the library"
    bl_options = {"REGISTER"}

    # Off when the caller rebuilds the Asset Browser library itself, once for several materials, in the background.
    rebuild_library: bpy.props.BoolProperty(default=True, options={"HIDDEN", "SKIP_SAVE"})

    @classmethod
    def poll(cls, context) -> bool:
        return _editable_material(context) is not None

    def invoke(self, context, event):
        """Clicked: the work runs in steps with a progress bar, the library rebuilt in the background after."""
        if not progress.interactive():
            return self.execute(context)
        obj, material = context.object, _active_material(context)
        steps = [
            (f"Adding {material.name} to the library",
             _publish_step(obj.name, obj.active_material_index, material.name, "could not be added")),
            ("Rebuilding the Asset Browser library", library_builder.start_rebuild),
        ]
        return _start(self, f"Add {material.name} to Library", steps)

    def execute(self, context):
        material = _active_material(context)
        metadata = material.dyingstar

        missing = self._missing_fields(metadata)
        if missing:
            self.report({"ERROR"}, f"Fill in: {', '.join(missing)}")
            return {"CANCELLED"}

        _, family_error = tag_vocabulary.check_family(exporter.slugify(material.name))
        if family_error:
            self.report({"ERROR"}, family_error)
            return {"CANCELLED"}

        result = map_extractor.extract(material)
        for warning in result.warnings:
            self.report({"WARNING"}, warning)

        if not result.is_usable():
            self.report({"ERROR"}, _unreadable_base_colour(result))
            return {"CANCELLED"}

        # What the nodes compute and no image holds is baked into one, for the
        # time of the export: the artist's file keeps its nodes.
        baked_roles = sorted(result.bake)
        try:
            baked = map_baker.resolve(context, material, result)
        except map_baker.BakeError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        if baked_roles:
            self.report({"INFO"}, f"Baked from the nodes: {', '.join(baked_roles)}")
        try:
            return self._publish(material, metadata, result)
        finally:
            map_baker.discard(baked)

    def _publish(self, material, metadata, result):
        """Check the maps, write them and the manifest, then the preview and the Asset Browser library."""
        if not self._maps_pass_rules(
            result.images, (metadata.physical_size_x, metadata.physical_size_y)
        ):
            return {"CANCELLED"}

        alpha, alpha_warning = exporter.alpha_block(
            metadata.alpha_mode, metadata.alpha_threshold, result.alpha_linked
        )
        if alpha_warning:
            self.report({"WARNING"}, alpha_warning)

        try:
            written = exporter.export(
                material_name=material.name,
                images=result.images,
                metadata={
                    "display_name": metadata.display_name,
                    "tags": metadata.tag_list(),
                    "physical_size_m": (
                        metadata.physical_size_x,
                        metadata.physical_size_y,
                    ),
                    "license": metadata.license,
                    "author": metadata.author,
                    "notes": metadata.notes,
                    "albedo_color": result.albedo_color,
                    "alpha": alpha,
                    "roughness": result.roughness,
                    "metallic": result.metallic,
                },
            )
        except exporter.ExportError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}

        self.report({"INFO"}, written.summary())
        if written.already_in_place:
            self.report(
                {"INFO"},
                "Read straight from the library, nothing to copy: "
                + ", ".join(sorted(written.already_in_place)),
            )
        self._write_preview(material, result, written.folder)
        library_state.remember(material)
        review_branch.forget_states()  # the folder changed: Send to Review asks git again
        if self.rebuild_library:
            self._rebuild_library()
        return {"FINISHED"}

    def _write_preview(self, material, result, folder) -> None:
        """Add the review preview. Its absence would fail validate.py."""
        try:
            _, rendered = preview_writer.write(
                material, result.images, folder, result.albedo_color
            )
        except preview_writer.PreviewError as error:
            self.report({"WARNING"}, str(error))
            return

        if not rendered:
            self.report(
                {"WARNING"},
                "Preview taken from the base colour: it shows no roughness or metallic "
                "response. Replace preview.jpg by hand for a better one.",
            )

    def _rebuild_library(self) -> None:
        """Refresh the Asset Browser so the material shows up immediately.

        A failure here does not undo the export: the files are on disk and the
        library can always be rebuilt from the command line.
        """
        try:
            library_builder.rebuild()
        except library_builder.BuildError as error:
            self.report({"WARNING"}, f"Exported, but library not rebuilt: {error}")
            return

        if library_builder.refresh_asset_browsers():
            self.report({"INFO"}, "Asset Browser library rebuilt")
        else:
            self.report(
                {"WARNING"},
                "Library rebuilt on disk, but no Asset Browser could be "
                "refreshed. Press R in the Asset Browser to see it.",
            )

    def _maps_pass_rules(self, images: dict, physical_size_m: tuple) -> bool:
        """Full validation, pixels included, using the shared rules.

        This is the same code the command-line validator runs, so a material
        accepted here cannot be rejected in CI. Warnings are reported but do
        not block; errors do.
        """
        try:
            rules = shared_rules.load()
            samples, issues = bpy_loader.build_samples(images, with_pixels=True)
        except shared_rules.RulesUnavailable as error:
            self.report({"WARNING"}, f"Rules unavailable, exporting unchecked: {error}")
            return True

        issues.extend(rules.inspect(samples, None, physical_size_m))

        errors = [issue for issue in issues if issue.severity == "error"]
        for issue in issues:
            self.report(
                {"ERROR"} if issue.severity == "error" else {"WARNING"}, issue.message
            )

        return not errors

    @staticmethod
    def _missing_fields(metadata) -> list[str]:
        missing = []
        if not metadata.display_name.strip():
            missing.append("Display Name")
        trouble = credit.problem(metadata.author)
        if trouble:
            missing.append(trouble)
        if not metadata.tag_list():
            missing.append("at least one tag")
        return missing


class DYINGSTAR_OT_pack_orm(bpy.types.Operator):
    """Pack the occlusion, roughness and metalness maps into one texture."""

    bl_idname = "dyingstar.pack_orm"
    bl_label = "Pack into ORM"
    bl_description = (
        "Combine the ao, roughness and metallic maps into one ORM texture and "
        "rewire the material to read it"
    )
    bl_options = {"REGISTER", "UNDO"}

    @classmethod
    def poll(cls, context) -> bool:
        material = _editable_material(context)
        if material is None or preferences.sources_dir() is None:
            return False
        return orm_packer.can_pack(map_extractor.extract(material).images)

    def execute(self, context):
        material = _active_material(context)

        try:
            material_id = exporter.slugify(material.name)
            target = orm_packer.target_path(
                preferences.sources_dir(),
                material_id,
                exporter.descriptor_from_id(material_id),
            )
            orm_packer.pack(material, map_extractor.extract(material).images, target)
        except (orm_packer.PackError, exporter.ExportError) as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}

        self.report({"INFO"}, f"Packed ORM written to {target}")
        return {"FINISHED"}


class DYINGSTAR_OT_load_from_library(bpy.types.Operator):
    """Pre-fill the panel from a material already published in the library."""

    bl_idname = "dyingstar.load_material_from_library"
    bl_label = "Load from Library"
    bl_description = "Read this material's existing manifest into the fields"
    bl_options = {"REGISTER", "UNDO"}

    @classmethod
    def poll(cls, context) -> bool:
        material = _editable_material(context)
        if material is None:
            return False
        try:
            return exporter.find_manifest(exporter.slugify(material.name)) is not None
        except exporter.ExportError:
            return False

    def execute(self, context):
        material = _active_material(context)

        try:
            manifest = exporter.load_manifest(exporter.slugify(material.name))
        except exporter.ExportError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}

        metadata = material.dyingstar
        metadata.display_name = manifest.get("display_name", "")
        metadata.set_author_line(manifest.get("author", ""))
        metadata.notes = manifest.get("notes", "")

        license_value = manifest.get("license")
        if license_value in {item[0] for item in properties.LICENSE_ITEMS}:
            metadata.license = license_value

        size = manifest.get("physical_size_m", [1.0, 1.0])
        metadata.physical_size_x = size[0]
        metadata.physical_size_y = size[1]

        alpha = manifest.get("alpha") or {}
        alpha_mode = str(alpha.get("mode", "none")).upper()
        if alpha_mode in {item[0] for item in properties.ALPHA_MODE_ITEMS}:
            metadata.alpha_mode = alpha_mode
        metadata.alpha_threshold = float(alpha.get("threshold", 0.5))

        metadata.tags.clear()
        for tag in manifest.get("tags", []):
            metadata.tags.add().name = tag

        self.report({"INFO"}, f"Loaded metadata for '{material.name}'")
        return {"FINISHED"}


class DYINGSTAR_OT_open_asset_browser(bpy.types.Operator):
    """Show the Dying Star material library in an Asset Browser."""

    bl_idname = "dyingstar.open_asset_browser"
    bl_label = "Open the Asset Browser"
    bl_description = (
        "Show the Dying Star material library in an Asset Browser: the one open in this window, else a new "
        "window. The library is declared in the Preferences first if it is not yet"
    )
    bl_options = {"REGISTER"}

    @classmethod
    def poll(cls, context) -> bool:
        return preferences.resolve_root() is not None and context.window is not None

    def execute(self, context):
        declared = library_builder.declared_library() is not None
        try:
            outcome = library_builder.open_asset_browser(context)
        except library_builder.BuildError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        if not declared:
            outcome += f" (declared in Preferences > File Paths > Asset Libraries as {library_builder.LIBRARY_NAME})"
        self.report({"INFO"}, outcome)
        return {"FINISHED"}


class DYINGSTAR_OT_rebuild_library(bpy.types.Operator):
    """Regenerate the Asset Browser library from every published manifest."""

    bl_idname = "dyingstar.rebuild_library"
    bl_label = "Rebuild Asset Browser Library"
    bl_description = (
        "Regenerates the Asset Browser's library from every material.json (after a pull, or a material folder "
        "changed by hand). Add to Library does it on its own"
    )
    bl_options = {"REGISTER"}

    @classmethod
    def poll(cls, context) -> bool:
        return library_builder.build_script_path() is not None

    def execute(self, context):
        if progress.interactive():
            return _start(self, "Rebuild Asset Browser Library",
                          [("Rebuilding the Asset Browser library", library_builder.start_rebuild)])
        try:
            summary = library_builder.rebuild()
        except library_builder.BuildError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}

        if not library_builder.refresh_asset_browsers():
            summary += " (press R in the Asset Browser to see it)"
        self.report({"INFO"}, summary)
        return {"FINISHED"}


class _StoresFirst:
    """An action on the model of the open file, which needs that file stored in the project.

    A model's place in the game is the place of its .blend in the model
    sources (the Nextcloud's 3D-Assets, named in the preferences). From the
    menu, a file that has none, or a draft under _wip/, is not refused: the
    file browser opens there, the file is saved where the artist says, and the
    action goes on. Called from a script, with no filepath, it is refused with
    the reason.
    """

    filepath: bpy.props.StringProperty(subtype="FILE_PATH", options={"HIDDEN", "SKIP_SAVE"})
    filter_glob: bpy.props.StringProperty(default="*.blend", options={"HIDDEN"})
    check_existing: bpy.props.BoolProperty(default=True, options={"HIDDEN"})

    @classmethod
    def poll(cls, context) -> bool:
        return preferences.resolve_root() is not None

    def invoke(self, context, event):
        if model_export.has_place():
            return self.execute(context)
        place = model_export.suggested_place(context)
        if place is None:
            self.report({"ERROR"}, model_export.NO_SOURCES)
            return {"CANCELLED"}
        self.filepath = str(place)
        self.report({"INFO"}, "Save this file in the model sources first: its folder there is its folder in the game")
        context.window_manager.fileselect_add(self)
        return {"RUNNING_MODAL"}

    def _store(self) -> None:
        """Save the file where the artist chose, when it had no place and one was chosen."""
        if self.filepath and not model_export.has_place():
            stored = model_export.store(self.filepath)
            self.report({"INFO"}, f"Saved {stored}")

    def _steps(self, context, turntable: bool) -> list:
        """The steps of the export, for progress.run: each new library material added, the model exported, Godot
        asked for it, the Asset Browser library rebuilt in the background when a material was added.

        Raises:
            model_export.ExportError: when the open file has no place in the game, or nobody is credited for
                its model.
        """
        root = preferences.resolve_root()
        target = model_export.current_target()
        model_export.require_credit(context.scene, target, root)
        new = model_export.unpublished_materials(model_export.model_objects(context))
        steps = [
            (f"Adding {material.name} to the library",
             _publish_step(obj.name, index, material.name, "is not in the library and could not be added"))
            for obj, index, material in new
        ]

        def export():
            written, foreign = model_export.export(bpy.context)
            return " ".join([f"Exported {written.name}."] + _export_warnings(foreign))

        steps.append(("Exporting the model", export))
        if turntable:
            steps += godot_bridge.turntable_steps(root, model_export.resource_path(target, root), [])
        if new:
            steps.append(("Rebuilding the Asset Browser library", library_builder.start_rebuild))
        return steps

    def _publish_new_materials(self, context) -> None:
        """Publish to the library the model's mat_… materials it does not hold yet, as Add to Library does.

        The model is then exported without images, and Godot finds every one of
        its materials in the library: a texture is never shipped twice, in the
        library and in a model.

        Raises:
            model_export.ExportError: when one of them cannot be published (a field of its panel to fill in, maps
                the library's rules refuse): what Add to Library reported says why.
        """
        for obj, index, material in model_export.unpublished_materials(model_export.model_objects(context)):
            said = _publish_step(obj.name, index, material.name, "is not in the library and could not be published")()
            self.report({"INFO"}, said)


class DYINGSTAR_OT_export_model(_StoresFirst, bpy.types.Operator):
    """Export this file's model to the game, with the project's glTF settings."""

    bl_idname = "dyingstar.export_model"
    bl_label = "Export for Dying Star (Godot)"
    bl_description = (
        "Export the model to its place in the game (3D-Assets/x.blend on the Nextcloud to assets/x.glb) "
        "with the project's glTF export preset"
    )
    bl_options = {"REGISTER"}

    def execute(self, context):
        try:
            self._store()
            if progress.interactive():
                return _start(self, "Export for Dying Star", self._steps(context, turntable=False))
            self._publish_new_materials(context)
            target, foreign = model_export.export(context)
        except model_export.ExportError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        _report_export(self, target, foreign)
        return {"FINISHED"}


class DYINGSTAR_OT_open_in_turntable(_StoresFirst, bpy.types.Operator):
    """Export this file's model and show it in Godot's Asset TurnTable."""

    bl_idname = "dyingstar.open_in_turntable"
    bl_label = "Open in the TurnTable"
    bl_description = (
        "Export the model with the project's glTF settings, then show it in the TurnTable tab of the "
        "Godot editor, started if it is not open"
    )
    bl_options = {"REGISTER"}

    def execute(self, context):
        root = preferences.resolve_root()
        try:
            self._store()
            if progress.interactive():
                return _start(self, "Open in the TurnTable", self._steps(context, turntable=True))
            self._publish_new_materials(context)
            target, foreign = model_export.export(context)
            outcome = godot_bridge.show_in_turntable(root, model_export.resource_path(target, root))
        except (model_export.ExportError, godot_bridge.BridgeError) as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        _report_export(self, target, foreign)
        self.report({"INFO"}, outcome)
        return {"FINISHED"}


class DYINGSTAR_OT_export_with_preset(bpy.types.Operator):
    """Open Blender's glTF export with the project's preset loaded."""

    bl_idname = "dyingstar.export_with_preset"
    bl_label = "Export As… (Blender project preset)"
    bl_description = (
        "Open the glTF export dialog with the project's reference settings loaded, "
        "to export by hand to a place of your choice"
    )
    bl_options = {"REGISTER"}

    @classmethod
    def poll(cls, context) -> bool:
        return model_export.preset_path() is not None

    def execute(self, context):
        try:
            options = model_export.settings()
        except model_export.ExportError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        # The dialog's own Operator Presets list then shows it too, for the next export by hand.
        model_export.install_preset()
        bpy.ops.export_scene.gltf("INVOKE_DEFAULT", **options)
        return {"FINISHED"}


class DYINGSTAR_OT_toggle_visual_settings(bpy.types.Operator):
    """Show the frame as the game does, or put back your own settings."""

    bl_idname = "dyingstar.toggle_visual_settings"
    bl_label = "DyingStar Visual Settings"
    bl_description = (
        "Switch Blender to the game's look of the frame (AgX tone mapping, the game's exposure) and field of "
        "view, read from the game's files; switch off to put back your own settings"
    )
    bl_options = {"REGISTER", "UNDO"}

    @classmethod
    def poll(cls, context) -> bool:
        return context.scene is not None and (
            visual_settings.is_on(context.scene) or preferences.resolve_root() is not None
        )

    def execute(self, context):
        if visual_settings.is_on(context.scene):
            visual_settings.switch_off(context)
            self.report({"INFO"}, "DyingStar Visual Settings off: your own settings are back")
            return {"FINISHED"}
        try:
            game = visual_settings.switch_on(context)
        except visual_settings.SettingsError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        light = game.get("light")
        lit = (f", light of the TurnTable ({light.get('planet') or 'game'}, sun {light.get('elevation_deg', 0):.0f}°)"
               if light else "; no light yet: open the TurnTable in Godot on its Game lighting")
        self.report({"INFO"}, f"DyingStar Visual Settings on: AgX, exposure x{game['exposure']:g}, "
                              f"FOV {game['fov']:g}° vertical{lit}")
        return {"FINISHED"}


class DYINGSTAR_OT_set_visual_engine(bpy.types.Operator):
    """Draw the 3D views with EEVEE or Cycles under DyingStar Visual Settings."""

    bl_idname = "dyingstar.set_visual_engine"
    bl_label = "Viewport Engine"
    bl_description = (
        "The engine the 3D views are drawn with while DyingStar Visual Settings is on: EEVEE (quick, close to "
        "Godot) or Cycles (path traced, slower)"
    )
    bl_options = {"REGISTER", "UNDO"}

    engine: bpy.props.EnumProperty(
        items=(
            (visual_settings.EEVEE, "EEVEE", "Material Preview: quick, close to what Godot draws"),
            (visual_settings.CYCLES, "Cycles", "Rendered view, path traced: slower"),
        ),
    )

    @classmethod
    def poll(cls, context) -> bool:
        return context.scene is not None

    def execute(self, context):
        visual_settings.set_engine(context, self.engine)
        self.report({"INFO"}, f"DyingStar Visual Settings draw with {self.engine.capitalize()}")
        return {"FINISHED"}


class DYINGSTAR_OT_send_material_to_review(bpy.types.Operator):
    """Prepare a branch with this library material, to push as a pull request."""

    bl_idname = "dyingstar.send_material_to_review"
    bl_label = "Send to Review…"
    bl_description = (
        "Send this material to the team: a branch holding its library folder alone (materials/<name>, from the "
        "latest develop) is made without touching your working copy, sent to GitHub, and the pull request page "
        "opens in the browser"
    )
    bl_options = {"REGISTER"}

    material_name: bpy.props.StringProperty(
        name="Material", description="The library material to send; the active one when empty",
        options={"SKIP_SAVE"},
    )

    @classmethod
    def poll(cls, context) -> bool:
        return preferences.materials_dir() is not None

    def execute(self, context):
        name = self.material_name or _material_named_in(context)
        if not name:
            self.report({"ERROR"}, "Select an object with a library material, or the material in the Asset Browser")
            return {"CANCELLED"}
        root, folder = preferences.resolve_root(), preferences.materials_dir() / name
        if progress.interactive():
            return _start(self, f"Send {name} to Review", _review_steps(root, folder))
        try:
            prepared = review_branch.prepare(root, folder)
        except review_branch.ReviewError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        for level, text in _review_messages(prepared):
            self.report({level}, text)
        return {"FINISHED"}


def _review_messages(prepared) -> list:
    """What to say of a prepared review branch, and the clipboard filled with how to push it."""
    bpy.context.window_manager.clipboard = f"{prepared.push_command}\n{prepared.pull_request_url}"
    messages = []
    if not prepared.fetched:
        messages.append(("WARNING", "develop could not be fetched (offline?): the branch starts from the local one"))
    state = "updated" if prepared.updated else "ready"
    messages.append(("INFO", f"Branch {prepared.branch} {state} ({len(prepared.files)} files). Push it "
                             f"({prepared.push_command}) then open the pull request: both lines are in the clipboard"))
    return messages


# How long Send to Review waits for Godot to build a material (a Godot started for it included).
GODOT_BUILD_TIMEOUT_SECONDS = 180


def _review_steps(root, folder) -> list:
    """The steps of Send to Review, for progress.run. A material Godot has not built yet is asked of it first, through
    the TurnTable (which builds a new material before showing it; Godot is started if it is not open), and waited
    for; then the branch is prepared."""
    steps = []
    if (folder / "material.json").is_file() and review_branch.missing_from_godot(folder):
        resource = "res://" + (folder / (folder.name + ".tres")).resolve().relative_to(root.resolve()).as_posix()
        steps += godot_bridge.turntable_steps(root, resource, [])

        def built():
            deadline = time.monotonic() + GODOT_BUILD_TIMEOUT_SECONDS

            def done() -> bool:
                if not review_branch.missing_from_godot(folder):
                    return True
                if time.monotonic() > deadline:
                    raise review_branch.ReviewError(
                        f"Godot did not build {folder.name} within {GODOT_BUILD_TIMEOUT_SECONDS} s: see its console"
                    )
                return False

            return done

        steps.append((f"Godot is building {folder.name}", built))

    state = {"branch": review_branch.BRANCH_PREFIX + folder.name}

    def prepare() -> str:
        try:
            prepared = review_branch.prepare(root, folder)
        except review_branch.ReviewError as error:
            if "nothing new to send" not in str(error):
                raise
            return f"{state['branch']} was ready already"  # prepared before, perhaps never sent: sent now
        state["branch"] = prepared.branch
        return f"{prepared.branch} prepared ({len(prepared.files)} files)"

    def push():
        return review_branch.start_push(root, state["branch"])

    def open_page() -> str:
        url = review_branch.COMPARE_URL.format(branch=state["branch"])
        bpy.context.window_manager.clipboard = url
        bpy.ops.wm.url_open(url=url)
        return f"{state['branch']} sent: finish the pull request in the browser (Create pull request)"

    steps += [
        ("Preparing the review branch", prepare),
        ("Sending to GitHub", push),
        ("Opening the pull request page", open_page),
    ]
    return steps


class DYINGSTAR_OT_preview_material_in_turntable(bpy.types.Operator):
    """Show this library material in Godot's Asset TurnTable, on the preview bust."""

    bl_idname = "dyingstar.preview_material_in_turntable"
    bl_label = "Preview in TurnTable"
    bl_description = (
        "Show this material in the TurnTable tab of the Godot editor, on the commemorative bust (rounded forms and "
        "sharp edges). A material not in the library yet is added to it first"
    )
    bl_options = {"REGISTER"}

    material_name: bpy.props.StringProperty(
        name="Material", description="The library material to show; the active one when empty",
        options={"SKIP_SAVE"},
    )

    @classmethod
    def poll(cls, context) -> bool:
        return preferences.materials_dir() is not None

    def execute(self, context):
        name = self.material_name or _material_named_in(context)
        if not name:
            self.report({"ERROR"}, "Select an object with a library material, or the material in the Asset Browser")
            return {"CANCELLED"}
        library, root = preferences.materials_dir(), preferences.resolve_root()
        folder = library / name
        resource = "res://" + (folder / (name + ".tres")).resolve().relative_to(root.resolve()).as_posix()
        added = (folder / "material.json").is_file()
        material = _editable_material(context)
        if not added and (material is None or material.name != name):
            self.report({"ERROR"}, f"{name} is not in the library: Add to Library first")
            return {"CANCELLED"}
        if progress.interactive():
            steps = [] if added else [
                (f"Adding {name} to the library",
                 _publish_step(context.object.name, context.object.active_material_index, name, "could not be added")),
            ]
            steps += godot_bridge.turntable_steps(root, resource, [])
            if not added:
                steps.append(("Rebuilding the Asset Browser library", library_builder.start_rebuild))
            return _start(self, f"Preview {name}", steps)
        if not added:
            try:
                if bpy.ops.dyingstar.export_material() != {"FINISHED"}:
                    return {"CANCELLED"}
            except RuntimeError as error:
                self.report({"ERROR"}, str(error).strip().splitlines()[-1].removeprefix("Error: "))
                return {"CANCELLED"}
        try:
            outcome = godot_bridge.show_in_turntable(root, resource)
        except godot_bridge.BridgeError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        self.report({"INFO"}, outcome)
        return {"FINISHED"}


def _material_named_in(context) -> str:
    """The library material the context points at: an asset picked in the Asset Browser, else the active one."""
    asset = getattr(context, "asset", None)
    if asset is not None and getattr(asset, "id_type", "") == "MATERIAL":
        return asset.name
    material = _active_material(context)
    return material.name if material is not None else ""


class DYINGSTAR_OT_open_export_rules(bpy.types.Operator):
    """Open the project's export rules in the browser."""

    bl_idname = "dyingstar.open_export_rules"
    bl_label = "Export Rules (documentation)"
    bl_description = "Open the page of the developer documentation that says how a model is exported to Godot"
    bl_options = {"REGISTER"}

    def execute(self, context):
        bpy.ops.wm.url_open(url=EXPORT_RULES_URL)
        return {"FINISHED"}


def _start(operator, title: str, steps: list):
    """Run steps with the progress bar; the operator ends at once, the steps go on in the background."""
    try:
        progress.run(title, steps)
    except RuntimeError as error:
        operator.report({"ERROR"}, str(error))
        return {"CANCELLED"}
    return {"FINISHED"}


def _publish_step(object_name: str, index: int, material_name: str, failure: str):
    """A step adding the material in slot index of the object to the library (Add to Library), without the library
    rebuild: the caller rebuilds it once, in the background.

    The step raises model_export.ExportError, naming what to complete, when the material cannot be added.
    """
    def step() -> str:
        obj = bpy.data.objects[object_name]
        kept = obj.active_material_index
        obj.active_material_index = index
        overrides = {"object": obj, "active_object": obj}
        windows = bpy.context.window_manager.windows
        if bpy.context.window is None and windows:
            overrides["window"] = windows[0]  # a step run by a timer has no window of its own
        try:
            with bpy.context.temp_override(**overrides):
                outcome = bpy.ops.dyingstar.export_material(rebuild_library=False)
            reason = ""
        except RuntimeError as error:
            outcome, reason = {"CANCELLED"}, str(error).strip().splitlines()[-1].removeprefix("Error: ")
        finally:
            obj.active_material_index = kept
        if outcome != {"FINISHED"}:
            raise model_export.ExportError(
                f"{material_name} {failure}" + (f" ({reason})" if reason else "")
                + ": complete it in Material > Dying Star Library, then try again"
            )
        return f"{material_name} added to the library"

    return step


def _export_warnings(foreign: list[str]) -> list[str]:
    """What to say of the materials exported with their images."""
    unpublished = [name for name in foreign if name.startswith(model_export.LIBRARY_PREFIX)]
    own = [name for name in foreign if name not in unpublished]
    warnings = []
    if own:
        warnings.append("Exported with their images, not being library materials (mat_…): " + ", ".join(own) + ".")
    if unpublished:
        warnings.append("Not in the library yet, exported with their images: " + ", ".join(unpublished) + ".")
    return warnings


class DYINGSTAR_OT_make_material_local(bpy.types.Operator):
    """Make a library material editable in this file."""

    bl_idname = "dyingstar.make_material_local"
    bl_label = "Make Local"
    bl_description = (
        "Make this library material editable in this file: a linked copy becomes local (the objects using it keep "
        "it), and a material the file does not hold is appended from the library"
    )
    bl_options = {"REGISTER", "UNDO"}

    material_name: bpy.props.StringProperty(
        name="Material", description="The library material; the active one when empty", options={"SKIP_SAVE"},
    )

    def execute(self, context):
        name = self.material_name or _material_named_in(context)
        if not name:
            self.report({"ERROR"}, "Select an object with a library material, or the material in the Asset Browser")
            return {"CANCELLED"}
        try:
            material = library_builder.make_local(name)
        except library_builder.BuildError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        try:
            handlers.apply_manifest(material.dyingstar, exporter.load_manifest(exporter.slugify(material.name)))
            material.dyingstar.auto_loaded = True
        except exporter.ExportError:
            pass
        library_state.remember(material)  # as the library has it: what later edits are compared with
        self.report({"INFO"}, f"{material.name} is local: its Dying Star panel can be edited")
        return {"FINISHED"}


class DYINGSTAR_OT_revert_material_to_library(bpy.types.Operator):
    """Put back the library's version of this material, undoing the changes made since."""

    bl_idname = "dyingstar.revert_material_to_library"
    bl_label = "Revert to Library"
    bl_description = (
        "Put back the library's version of this material (its nodes, maps and metadata, as the team has it), in "
        "place of this changed copy: the objects using it keep it"
    )
    bl_options = {"REGISTER", "UNDO"}

    @classmethod
    def poll(cls, context) -> bool:
        material = _editable_material(context)
        return material is not None and library_state.in_library(material)

    def invoke(self, context, event):
        return context.window_manager.invoke_confirm(
            self, event, title="Revert to Library", message="The changes made to this material since are lost.",
        )

    def execute(self, context):
        material = _editable_material(context)
        try:
            fresh = library_builder.revert(material)
        except library_builder.BuildError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        try:
            handlers.apply_manifest(fresh.dyingstar, exporter.load_manifest(exporter.slugify(fresh.name)))
            fresh.dyingstar.auto_loaded = True
        except exporter.ExportError:
            pass
        library_state.remember(fresh)
        self.report({"INFO"}, f"{fresh.name} is the library's again")
        return {"FINISHED"}


class DYINGSTAR_OT_select_material_user(bpy.types.Operator):
    """Select an object that uses this material, with the material active, to find it in the Material tab."""

    bl_idname = "dyingstar.select_material_user"
    bl_label = "Select a User"
    bl_description = "Select an object using this material, with it as the active material, to see its panel"
    bl_options = {"REGISTER", "UNDO"}

    material_name: bpy.props.StringProperty(name="Material", options={"SKIP_SAVE"})

    def execute(self, context):
        for obj in context.view_layer.objects:
            for index, slot in enumerate(getattr(obj, "material_slots", ())):
                if slot.material is not None and slot.material.name == self.material_name:
                    for other in context.view_layer.objects:
                        other.select_set(False)
                    obj.select_set(True)
                    context.view_layer.objects.active = obj
                    obj.active_material_index = index
                    self.report({"INFO"}, f"{obj.name} uses {self.material_name}: see Material > Dying Star Library")
                    return {"FINISHED"}
        self.report({"WARNING"}, f"No object of this scene uses {self.material_name}")
        return {"CANCELLED"}


class DYINGSTAR_OT_refresh_asset_browser(bpy.types.Operator):
    """Read the material library again in every open Asset Browser."""

    bl_idname = "dyingstar.refresh_asset_browser"
    bl_label = "Refresh Asset Browser"
    bl_description = "Read the material library again in every open Asset Browser (Rebuild Asset Browser Library regenerates it)"
    bl_options = {"REGISTER"}

    def execute(self, context):
        if library_builder.refresh_asset_browsers():
            self.report({"INFO"}, "Asset Browser refreshed")
        else:
            self.report({"WARNING"}, "No Asset Browser is open: Open the Asset Browser shows the library")
        return {"FINISHED"}


def _report_export(operator, target, foreign: list[str]) -> None:
    """Say what was exported, and which materials did not come from the library."""
    operator.report({"INFO"}, f"Exported {target}")
    if foreign:
        unpublished = [name for name in foreign if name.startswith(model_export.LIBRARY_PREFIX)]
        own = [name for name in foreign if name not in unpublished]
        if own:
            operator.report(
                {"WARNING"},
                "Exported with their images, not being library materials (mat_…): " + ", ".join(own),
            )
        if unpublished:
            operator.report(
                {"WARNING"},
                "Not in the library yet, exported with their images: " + ", ".join(unpublished)
                + ". Publish them with Add to Library, then export the model again.",
            )


CLASSES = (
    DYINGSTAR_OT_export_model,
    DYINGSTAR_OT_open_in_turntable,
    DYINGSTAR_OT_export_with_preset,
    DYINGSTAR_OT_open_export_rules,
    DYINGSTAR_OT_send_material_to_review,
    DYINGSTAR_OT_preview_material_in_turntable,
    DYINGSTAR_OT_refresh_asset_browser,
    DYINGSTAR_OT_make_material_local,
    DYINGSTAR_OT_select_material_user,
    DYINGSTAR_OT_revert_material_to_library,
    DYINGSTAR_OT_toggle_visual_settings,
    DYINGSTAR_OT_set_visual_engine,
    DYINGSTAR_OT_add_tag,
    DYINGSTAR_OT_remove_tag,
    DYINGSTAR_OT_detect_maps,
    DYINGSTAR_OT_pack_orm,
    DYINGSTAR_OT_load_from_library,
    DYINGSTAR_OT_open_asset_browser,
    DYINGSTAR_OT_rebuild_library,
    DYINGSTAR_OT_export_material,
)


def register() -> None:
    for cls in CLASSES:
        bpy.utils.register_class(cls)


def unregister() -> None:
    for cls in reversed(CLASSES):
        bpy.utils.unregister_class(cls)
