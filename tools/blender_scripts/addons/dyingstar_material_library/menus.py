"""The Dying Star menu of Blender's top bar.

Single responsibility: put the add-on's actions where an artist looks for them
first, beside File, Edit, Render. It draws operators and nothing else: what
each does, and when it is available, is the operator's own business.

The panel of the Material tab stays the place where a material is described;
this menu is the place from which things are done.
"""

from __future__ import annotations

import bpy

from . import library_state, preferences, review_branch, ui, visual_settings

# Blender's own row of menus (File, Edit, Render, Window, Help). Named rather
# than imported, as in ui.py: a Blender without it must still enable the add-on.
_TOP_BAR = "TOPBAR_MT_editor_menus"

# The Asset Browser's right-click menu on an asset.
_ASSET_CONTEXT_MENU = "ASSETBROWSER_MT_context_menu"

# The star stands for the project in a row of menus Blender leaves without colour.
_ICON = "SOLO_ON"


class DYINGSTAR_MT_library_changes(bpy.types.Menu):
    """The materials of this file changed since the library: to add again, or to put back."""

    bl_idname = "DYINGSTAR_MT_library_changes"
    bl_label = "Library Changes"

    def draw(self, context) -> None:
        changed = library_state.changed_materials()
        if not changed:
            self.layout.label(text="No material changed since the library", icon="CHECKMARK")
            return
        for material in changed:
            item = self.layout.operator("dyingstar.select_material_user", text=material.name, icon="ERROR")
            item.material_name = material.name


def _unshared() -> list:
    root, library = preferences.resolve_root(), preferences.materials_dir()
    if root is None or library is None:
        return []
    return review_branch.unshared_materials(root, library) or []


class DYINGSTAR_MT_to_send(bpy.types.Menu):
    """The library materials added or changed and not shared with the team yet: to send to review."""

    bl_idname = "DYINGSTAR_MT_to_send"
    bl_label = "To Send to Review"

    def draw(self, context) -> None:
        names = _unshared()
        if not names:
            self.layout.label(text="Every library material is shared", icon="CHECKMARK")
            return
        for name in names:
            item = self.layout.operator("dyingstar.send_material_to_review", text=name, icon="URL")
            item.material_name = name


class DYINGSTAR_MT_main(bpy.types.Menu):
    bl_idname = "DYINGSTAR_MT_main"
    bl_label = "Dying Star"

    def draw(self, context) -> None:
        layout = self.layout
        layout.operator("dyingstar.open_in_turntable", icon="VIEW_CAMERA")
        layout.operator("dyingstar.export_model", icon="EXPORT")
        on = visual_settings.is_on(context.scene) if context.scene is not None else False
        layout.operator("dyingstar.toggle_visual_settings", icon="CHECKBOX_HLT" if on else "CHECKBOX_DEHLT")
        chosen = visual_settings.engine(context.scene) if context.scene is not None else visual_settings.EEVEE
        for name, label in ((visual_settings.EEVEE, "Viewport: EEVEE"), (visual_settings.CYCLES, "Viewport: Cycles")):
            item = layout.operator("dyingstar.set_visual_engine", text=label,
                                   icon="RADIOBUT_ON" if chosen == name else "RADIOBUT_OFF")
            item.engine = name

        layout.separator()
        layout.label(text="Material Library", icon="MATERIAL")
        layout.operator("dyingstar.open_asset_browser", icon="ASSET_MANAGER")
        layout.operator("dyingstar.detect_material_maps")
        layout.operator("dyingstar.pack_orm")
        obj = context.object
        material = obj.active_material if obj is not None else None
        row = layout.row()
        row.enabled = material is None or material.library is not None or             library_state.state(material) != library_state.SAME
        row.operator("dyingstar.export_material", text=ui.publish_label(material))
        layout.operator("dyingstar.preview_material_in_turntable", icon="VIEW_CAMERA")
        layout.operator("dyingstar.send_material_to_review", icon="EXPORT")
        changed = len(library_state.changed_materials())
        layout.menu(DYINGSTAR_MT_library_changes.bl_idname, text=f"Library Changes ({changed})",
                    icon="ERROR" if changed else "CHECKMARK")
        to_send = len(_unshared())
        layout.menu(DYINGSTAR_MT_to_send.bl_idname, text=f"To Send to Review ({to_send})",
                    icon="URL" if to_send else "CHECKMARK")
        layout.operator("dyingstar.refresh_asset_browser", icon="FILE_REFRESH")
        layout.operator("dyingstar.rebuild_library")

        layout.separator()
        layout.operator("dyingstar.open_export_rules", icon="URL")
        layout.operator("dyingstar.export_with_preset", icon="PRESET")

        layout.separator()
        layout.operator("preferences.addon_show", text="Preferences…", icon="PREFERENCES").module = (
            preferences.ADDON_PACKAGE
        )


def _draw_in_asset_context_menu(self, context) -> None:
    """Right click on a material of the Asset Browser: preview it in the TurnTable, send it to review."""
    asset = getattr(context, "asset", None)
    if asset is None or getattr(asset, "id_type", "") != "MATERIAL":
        return
    self.layout.separator()
    local = self.layout.operator("dyingstar.make_material_local", text="Make Local (Dying Star)", icon="LINKED")
    local.material_name = asset.name
    preview = self.layout.operator("dyingstar.preview_material_in_turntable", text="Preview in TurnTable (Dying Star)",
                                   icon="VIEW_CAMERA")
    preview.material_name = asset.name
    row = self.layout.row()
    root, library = preferences.resolve_root(), preferences.materials_dir()
    unshared = review_branch.unshared_materials(root, library) if root is not None and library is not None else None
    added = library is not None and (library / asset.name / "material.json").is_file()
    shared = unshared is not None and added and asset.name not in unshared  # git silent: the action says why
    # A material shared as it is (on develop, unchanged) has nothing to send, as the panel says too.
    row.enabled = not shared
    item = row.operator("dyingstar.send_material_to_review",
                        text="Shared with the team (Dying Star)" if shared else "Send to Review (Dying Star)…",
                        icon="EXPORT")
    item.material_name = asset.name


def _draw_in_top_bar(self, context) -> None:
    self.layout.menu(DYINGSTAR_MT_main.bl_idname, icon=_ICON)


CLASSES = (DYINGSTAR_MT_library_changes, DYINGSTAR_MT_to_send, DYINGSTAR_MT_main)


def register() -> None:
    for cls in CLASSES:
        bpy.utils.register_class(cls)

    top_bar = getattr(bpy.types, _TOP_BAR, None)
    if top_bar is not None:
        top_bar.append(_draw_in_top_bar)
    asset_menu = getattr(bpy.types, _ASSET_CONTEXT_MENU, None)
    if asset_menu is not None:
        asset_menu.append(_draw_in_asset_context_menu)


def unregister() -> None:
    asset_menu = getattr(bpy.types, _ASSET_CONTEXT_MENU, None)
    if asset_menu is not None:
        asset_menu.remove(_draw_in_asset_context_menu)
    top_bar = getattr(bpy.types, _TOP_BAR, None)
    if top_bar is not None:
        top_bar.remove(_draw_in_top_bar)

    for cls in reversed(CLASSES):
        bpy.utils.unregister_class(cls)
