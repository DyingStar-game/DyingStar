"""Whether a material of the open file still matches what was added to the library.

Single responsibility: fingerprint a material (its nodes, their settings, the
images they read, its Dying Star metadata) and compare it with the fingerprint
kept when it was last added to the library or made local. Knows nothing about
panels or exports.

A material made local and then changed is no longer the library's until it is
added again: the panel and the Dying Star menu say so, the Asset Browser
cannot (its tiles show the library, not the open file).
"""

from __future__ import annotations

import hashlib
from pathlib import Path

import bpy

from . import preferences

SAME = "SAME"
CHANGED = "CHANGED"
NOT_ADDED = "NOT_ADDED"
UNKNOWN = "UNKNOWN"  # in the library, but this file never added it nor made it local here

# Node properties that say what a node does; its place on the canvas and its look say nothing.
_SKIPPED = {
    "rna_type", "name", "label", "location", "width", "height", "dimensions", "select", "show_options",
    "show_preview", "hide", "mute", "show_texture", "use_custom_color", "color", "parent", "inputs", "outputs",
    "internal_links", "type", "bl_idname", "bl_label", "bl_description", "bl_icon", "bl_static_type",
    "bl_width_default", "bl_width_min", "bl_width_max", "bl_height_default", "bl_height_min", "bl_height_max",
    "location_absolute", "warning_propagation", "color_tag",
}


def _value(value) -> str:
    if hasattr(value, "__len__") and not isinstance(value, str):
        try:
            return "(" + ",".join(f"{float(v):.5g}" for v in value) + ")"
        except (TypeError, ValueError):
            return repr(tuple(value))
    if isinstance(value, float):
        return f"{value:.5g}"
    if isinstance(value, bpy.types.Image):
        return f"image:{value.filepath_raw or value.name}"
    if isinstance(value, bpy.types.ID):
        return f"id:{value.name}"
    return repr(value)


def fingerprint(material: bpy.types.Material) -> str:
    """A digest of what the material renders and says: equal for two states the library would publish alike."""
    parts = []
    meta = material.dyingstar
    parts.append("|".join([
        meta.display_name, meta.author, meta.license, meta.notes, ",".join(meta.tag_list()),
        f"{meta.physical_size_x:.5g}x{meta.physical_size_y:.5g}", meta.alpha_mode, f"{meta.alpha_threshold:.5g}",
    ]))
    tree = material.node_tree
    if tree is not None:
        for node in sorted(tree.nodes, key=lambda n: n.name):
            fields = [node.bl_idname]
            for prop in node.bl_rna.properties:
                if prop.identifier in _SKIPPED or prop.type == "COLLECTION":
                    continue
                try:
                    fields.append(f"{prop.identifier}={_value(getattr(node, prop.identifier))}")
                except (AttributeError, TypeError):
                    continue
            for socket in node.inputs:
                if not socket.is_linked and hasattr(socket, "default_value"):
                    fields.append(f"in:{socket.identifier}={_value(socket.default_value)}")
            parts.append(node.name + ":" + ";".join(fields))
        for link in sorted(tree.links, key=lambda l: (l.from_node.name, l.from_socket.identifier,
                                                     l.to_node.name, l.to_socket.identifier)):
            parts.append(f"link:{link.from_node.name}.{link.from_socket.identifier}>"
                         f"{link.to_node.name}.{link.to_socket.identifier}")
    return hashlib.sha1("\n".join(parts).encode("utf-8")).hexdigest()


def remember(material: bpy.types.Material) -> None:
    """Keep the material's fingerprint as the library's: it was just added, or made local from the library."""
    material.dyingstar.library_fingerprint = fingerprint(material)


def in_library(material: bpy.types.Material) -> bool:
    library = preferences.materials_dir()
    return library is not None and Path(library, material.name, "material.json").is_file()


def state(material: bpy.types.Material) -> str:
    """SAME, CHANGED, NOT_ADDED, or UNKNOWN (in the library, never added nor made local in this file)."""
    if material.library is not None:
        return SAME  # linked: it is the library's, as it is
    if not in_library(material):
        return NOT_ADDED
    kept = material.dyingstar.library_fingerprint
    if not kept:
        return UNKNOWN
    return SAME if kept == fingerprint(material) else CHANGED


def changed_materials() -> list:
    """The materials of the open file changed since they were added to the library or made local from it."""
    return [m for m in bpy.data.materials if m.library is None and m.name.startswith("mat_") and state(m) == CHANGED]
