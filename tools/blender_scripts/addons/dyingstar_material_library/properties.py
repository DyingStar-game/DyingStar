"""Per-material metadata, and the model's credit, stored in the .blend.

Single responsibility: declare the properties the artist fills in, attached to
the material datablock (and, for the model's credit, to the scene) so they
survive saving and reopening. Knows nothing about node trees, export or the
panel layout.
"""

from __future__ import annotations

import bpy

from . import credit, tag_vocabulary

# The project's materials are CC0: the one licence offered (material.schema.json still reads older ones).
LICENSE_ITEMS = (
    (credit.LICENSE, credit.LICENSE, "Public domain dedication: required for the project's materials"),
)


def _compose_author(self, context) -> None:
    """Write the author line from the fields of its kind, as the credit window of the TurnTable does."""
    if self.author_kind == credit.MEMBER:
        filled = self.author_pseudo.strip() or self.author_discord_id.strip()
        self.author = credit.member_line(self.author_pseudo, self.author_discord_id) if filled else ""
    elif self.author_kind == credit.SOURCE:
        filled = self.author_name.strip() or self.author_url.strip()
        # A material is CC0; a model's third-party source names its own licence.
        licence = getattr(self, "author_licence", credit.LICENSE_IN_LINE)
        line = credit.source_line(self.author_site, self.author_name, self.author_url, licence)
        self.author = line if filled else ""


def _sites(self, context, edit_text):
    return [site for site in credit.SITES if edit_text.lower() in site.lower()]


def _licences(self, context, edit_text):
    return [licence for licence in credit.LICENCES if edit_text.lower() in licence.lower()]

# The manifest's alpha modes, plus NONE for an opaque material. The ids are the
# manifest's values upper-cased (scissor -> SCISSOR).
ALPHA_MODE_ITEMS = (
    ("NONE", "None", "Opaque: no alpha block in the manifest"),
    ("SCISSOR", "Scissor", "Cut where the alpha falls below the threshold: hard edge, cheap (decals, grilles)"),
    ("BLEND", "Blend", "Fade by the alpha: soft edge, sorted, costlier (glass, smoke)"),
)


# The size node work is baked at. AUTO follows the textures the material reads;
# a fully procedural material reads none and needs the artist to say.
BAKE_SIZE_ITEMS = (
    ("AUTO", "Auto", "The size of the largest image the material reads, 1024 when it reads none"),
    ("512", "512", "512 x 512"),
    ("1024", "1024", "1024 x 1024"),
    ("2048", "2048", "2048 x 2048"),
    ("4096", "4096", "4096 x 4096: fine procedural grain, at the cost of a heavy map"),
)


class DYINGSTAR_MaterialTag(bpy.types.PropertyGroup):
    """One tag entry. A collection is the only way to store a list in Blender."""

    name: bpy.props.StringProperty(name="Tag")


class _AuthorFields:
    """Who made it, in the credit forms of the project: the line, made from the fields of its kind (credit.py)."""

    author: bpy.props.StringProperty(
        name="Author",
        description="Who made it, as a credit line of the project",
        default="",
    )
    author_kind: bpy.props.EnumProperty(
        name="Author", description="Who made it: a member of the DyingStar Discord, or a site it comes from",
        items=credit.KIND_ITEMS, default=credit.MEMBER, update=_compose_author,
    )
    author_pseudo: bpy.props.StringProperty(
        name="Pseudo", description="The author's name on the DyingStar Discord", update=_compose_author,
    )
    author_discord_id: bpy.props.StringProperty(
        name="Discord id",
        description="The long number: Discord > Settings > Advanced > Developer Mode, then right click the name > "
        "Copy User ID",
        update=_compose_author,
    )
    author_site: bpy.props.StringProperty(
        name="Site", description="Where it comes from", default=credit.SITES[0], search=_sites,
        update=_compose_author,
    )
    author_name: bpy.props.StringProperty(
        name="Author", description="The author's name on that site", update=_compose_author,
    )
    author_url: bpy.props.StringProperty(
        name="URL", description="The page of the work (https://…)", update=_compose_author,
    )

    def set_author_line(self, line: str) -> None:
        """Show an author line in the fields of its kind; a line in none of the forms, as it is."""
        fields = credit.parse(line)
        self.author_kind = fields["kind"]
        if fields["kind"] == credit.MEMBER:
            self.author_pseudo, self.author_discord_id = fields["pseudo"], fields["id"]
        elif fields["kind"] == credit.SOURCE:
            self.author_site, self.author_name, self.author_url = fields["site"], fields["author"], fields["url"]
            if hasattr(self, "author_licence"):
                self.author_licence = fields["licence"]
        self.author = line


class DYINGSTAR_ModelCredit(_AuthorFields, bpy.types.PropertyGroup):
    """Who made the model of this file: the credit the export writes beside it in the game (<model>.txt)."""

    author_licence: bpy.props.StringProperty(
        name="Licence", description="The licence the work is given under on that site",
        default=credit.LICENSE_IN_LINE, search=_licences, update=_compose_author,
    )


class DYINGSTAR_MaterialMetadata(_AuthorFields, bpy.types.PropertyGroup):
    """Everything the manifest needs that cannot be read from the node tree."""

    display_name: bpy.props.StringProperty(
        name="Display Name",
        description="Human-readable name shown in the Asset Browser",
        default="",
    )
    license: bpy.props.EnumProperty(
        name="License",
        items=LICENSE_ITEMS,
        default=credit.LICENSE,
    )
    notes: bpy.props.StringProperty(
        name="Notes",
        description="Deliberate deviations, art-direction choices, known limits",
        default="",
    )
    tags: bpy.props.CollectionProperty(type=DYINGSTAR_MaterialTag)
    tag_to_add: bpy.props.EnumProperty(
        name="Add Tag",
        description="Vocabulary from tools/schema/tags.json",
        items=tag_vocabulary.enum_items,
    )

    # Read from the Mapping node at export time, but overridable: an artist
    # may know the real-world size better than the node does.
    physical_size_x: bpy.props.FloatProperty(
        name="Width (m)",
        description="Real-world width covered by one UV tile",
        default=1.0,
        min=0.001,
        soft_max=20.0,
    )
    physical_size_y: bpy.props.FloatProperty(
        name="Height (m)",
        default=1.0,
        min=0.001,
        soft_max=20.0,
    )

    # Pre-filled from the Alpha input by Detect Maps (a Greater Than node is a
    # scissor and its second value the threshold), but the artist decides: the
    # node tree does not always say whether an edge should be hard or soft.
    alpha_mode: bpy.props.EnumProperty(
        name="Alpha",
        description="How Godot reads the transparency packed into the albedo's alpha",
        items=ALPHA_MODE_ITEMS,
        default="NONE",
    )
    alpha_threshold: bpy.props.FloatProperty(
        name="Threshold",
        description="Scissor only: the alpha under which the surface is cut",
        default=0.5,
        min=0.0,
        max=1.0,
    )

    bake_size: bpy.props.EnumProperty(
        name="Bake size",
        description="Size, in pixels, of the maps baked from the nodes at export",
        items=BAKE_SIZE_ITEMS,
        default="AUTO",
    )

    # Set once the handler has pre-filled this material, so the artist's own
    # edits are never overwritten on the next selection change.
    auto_loaded: bpy.props.BoolProperty(default=False)
    # The material's fingerprint when it was last added to the library or made local from it (library_state.py).
    library_fingerprint: bpy.props.StringProperty(default="", options={"HIDDEN"})

    def tag_list(self) -> list[str]:
        return [entry.name for entry in self.tags]

    def has_tag(self, tag: str) -> bool:
        return any(entry.name == tag for entry in self.tags)


CLASSES = (
    DYINGSTAR_MaterialTag,
    DYINGSTAR_MaterialMetadata,
    DYINGSTAR_ModelCredit,
)


def register() -> None:
    for cls in CLASSES:
        bpy.utils.register_class(cls)
    bpy.types.Material.dyingstar = bpy.props.PointerProperty(
        type=DYINGSTAR_MaterialMetadata
    )
    bpy.types.Scene.dyingstar_model = bpy.props.PointerProperty(type=DYINGSTAR_ModelCredit)


def unregister() -> None:
    del bpy.types.Scene.dyingstar_model
    del bpy.types.Material.dyingstar
    for cls in reversed(CLASSES):
        bpy.utils.unregister_class(cls)
