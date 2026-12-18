"""Dying Star material library addon.

Single responsibility: register and unregister the submodules in the right
order. All behaviour lives in the modules it imports.

Install: Edit > Preferences > Add-ons > Install from Disk, pointing at a zip of
this folder. Or drop the folder in Blender's addons directory.
"""

bl_info = {
    "name": "Dying Star Material Library",
    "author": "Dying Star contributors",
    "version": (0, 6, 1),
    "blender": (4, 0, 0),
    "location": "Top bar > Dying Star, and Properties > Material > Dying Star Library",
    "description": "Publish materials into the shared PBR library, export models to the game",
    "category": "Material",
}

from . import handlers, menus, model_export, operators, preferences, progress, properties, ui, visual_settings  # noqa: E402

# Order matters: preferences hold the repository path everything else reads,
# properties declare what the panel draws and the handler fills, operators are
# looked up by name at draw time.
_MODULES = (preferences, properties, operators, ui, menus, visual_settings, progress, handlers)

# Blender's glTF exporter looks for this name in every enabled add-on: during an Export for Dying Star, a library
# material leaves without its textures (model_export.LibraryTexturesLeftOut).
glTF2ExportUserExtension = model_export.LibraryTexturesLeftOut


def register() -> None:
    for module in _MODULES:
        module.register()
    # The project's glTF preset joins the export dialog's own list, when the repository is known.
    model_export.install_preset()


def unregister() -> None:
    for module in reversed(_MODULES):
        module.unregister()


if __name__ == "__main__":
    register()
