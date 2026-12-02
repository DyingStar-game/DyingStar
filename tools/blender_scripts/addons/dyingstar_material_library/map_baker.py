"""Baking node work into images.

Single responsibility: turn what a node tree computes for one Principled input
into the image the library can carry. Knows nothing about manifests, files or
the panel.

The library carries images and a few numbers, not node trees: Godot rebuilds a
material from its maps alone. A base colour made of a wear mask blending two
paints, a roughness map passed through a contrast node, a metalness derived
from an alpha channel are all real work the artist sees in the viewport and
which exists nowhere but in the nodes. Read as plain images, such a material
comes out of the library looking like something else. Baked, it comes out as
it was authored.

The bake is an emission bake: the value entering the Principled is rendered as
light, on a flat square whose UVs cover one tile and rendered alone, so neither
the scene's lighting, its other objects nor the model's own UVs take part in the
result.

The relief is the exception: it is a normal bake of the material as it is, in
the square's tangent space, so that whatever bends the normal ends up in the
one normal map -- a normal map, a Bump node on a procedural texture, two of
them mixed. The Material Output's Displacement is not part of it: a normal bake
does not see it.
"""

from __future__ import annotations

import bpy
import numpy as np

from . import map_extractor

_IMAGE = "ShaderNodeTexImage"
_MAPPING = "ShaderNodeMapping"

# Used when the tree holds no image to take a size from (a fully procedural material).
_DEFAULT_SIZE = 1024

# Several samples per pixel: Cycles jitters them inside the pixel, and one alone
# leaves a visible grain on a detailed texture.
_SAMPLES = 4

# A bump is a slope, measured between neighbouring samples: it needs more of
# them than a value does to come out clean.
_NORMAL_SAMPLES = 16

# The role baked from the material as a whole, not from one input's value.
_NORMAL_ROLE = "normal"

# The panel's choice of a size (properties.BAKE_SIZE_ITEMS): the largest image, or a fixed one.
_AUTO_SIZE = "AUTO"

# Under this spread (one step of an 8-bit channel), a baked map says one thing
# everywhere: it is published as a number, not as an image.
_UNIFORM_SPREAD = 1.0 / 255.0

# The roles published in colour; the others are data.
_COLOUR_ROLES = frozenset({"albedo"})


class BakeError(RuntimeError):
    """Raised when the node work cannot be baked."""


def bake_size(material: bpy.types.Material) -> tuple[int, int]:
    """The size to bake at: the one chosen in the panel, else that of the largest
    image the tree reads, so the baked maps line up with the ones published as
    they are."""
    chosen = getattr(getattr(material, "dyingstar", None), "bake_size", _AUTO_SIZE)
    if chosen != _AUTO_SIZE:
        return (int(chosen), int(chosen))
    best = (0, 0)
    for node in material.node_tree.nodes:
        if node.bl_idname != _IMAGE or node.image is None:
            continue
        width, height = node.image.size
        if width * height > best[0] * best[1]:
            best = (width, height)
    return best if best[0] > 0 else (_DEFAULT_SIZE, _DEFAULT_SIZE)


def _unit_square(name: str) -> bpy.types.Object:
    """A flat square whose UVs cover exactly one tile."""
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)], [], [(0, 1, 2, 3)])
    layer = mesh.uv_layers.new(name="UVMap")
    for loop, uv in zip(layer.data, ((0, 0), (1, 0), (1, 1), (0, 1))):
        loop.uv = uv
    return bpy.data.objects.new(name, mesh)


def _output_node(tree: bpy.types.NodeTree) -> bpy.types.Node:
    output = tree.get_output_node("CYCLES") or tree.get_output_node("ALL")
    if output is None:
        raise BakeError("The material has no Material Output to bake through")
    return output


class _Stage:
    """Everything a bake borrows from the artist's file, given back on exit.

    The scene's render settings, the selection, the material's own output link
    and the Mapping node's scale are all changed for the time of the bake. The
    Mapping scale is the tile size, which the manifest carries on its own: baked
    with it, the image would hold several tiles and be tiled again in Godot.
    """

    def __init__(self, context, material: bpy.types.Material, size: tuple[int, int]):
        self.context = context
        self.material = material
        self.size = size
        self.tree = material.node_tree
        self.scene = context.scene
        self.view_layer = context.view_layer

    def __enter__(self) -> "_Stage":
        scene, tree = self.scene, self.tree
        self.output = _output_node(tree)
        surface = self.output.inputs["Surface"]
        self._surface_source = surface.links[0].from_socket if surface.is_linked else None
        self._active_node = tree.nodes.active
        self._settings = [(scene.render, "engine", scene.render.engine)]
        scene.render.engine = "CYCLES"
        for owner, name, value in (
            (scene.cycles, "samples", _SAMPLES),
            (scene.cycles, "bake_type", "EMIT"),
            (scene.render.bake, "use_clear", True),
            (scene.render.bake, "margin", 0),
            (scene.render.bake, "use_selected_to_active", False),
            (scene.render.bake, "target", "IMAGE_TEXTURES"),
            (scene.render.bake, "normal_space", "TANGENT"),
            (scene.render.bake, "normal_r", "POS_X"),
            (scene.render.bake, "normal_g", "POS_Y"),
            (scene.render.bake, "normal_b", "POS_Z"),
        ):
            self._settings.append((owner, name, getattr(owner, name)))
            setattr(owner, name, value)

        self._mapping_scales = []
        for node in tree.nodes:
            if node.bl_idname == _MAPPING:
                scale = node.inputs["Scale"]
                self._mapping_scales.append((scale, tuple(scale.default_value)))
                scale.default_value = (1.0, 1.0, 1.0)
                break

        # An image of the baked size is read texel for texel: left on Linear, the
        # samples Cycles spreads inside each pixel would blur it into its neighbours.
        self._interpolations = [
            (node, node.interpolation)
            for node in tree.nodes
            if node.bl_idname == _IMAGE and node.image is not None and tuple(node.image.size) == tuple(self.size)
        ]
        self._read_texels(True)

        # The square is rendered alone: a node that looks around the surface (Ambient
        # Occlusion, Bevel) would find the models of the scene and shade the tile with them.
        # An object linked from another file cannot be changed, and is left as it is.
        self._rendered = [obj for obj in scene.objects if not obj.hide_render and obj.library is None]
        for obj in self._rendered:
            obj.hide_render = True

        self._selected = [obj for obj in self.view_layer.objects if obj.select_get()]
        self._active_object = self.view_layer.objects.active
        for obj in self._selected:
            obj.select_set(False)
        self.square = _unit_square("ds_bake_square")
        self.square.data.materials.append(self.material)
        scene.collection.objects.link(self.square)
        self.square.select_set(True)
        self.view_layer.objects.active = self.square

        self.emission = tree.nodes.new("ShaderNodeEmission")
        self.target = tree.nodes.new(_IMAGE)
        tree.links.new(self.emission.outputs[0], surface)
        tree.nodes.active = self.target
        return self

    def __exit__(self, *_) -> None:
        tree = self.tree
        tree.nodes.remove(self.emission)
        tree.nodes.remove(self.target)
        if self._surface_source is not None:
            tree.links.new(self._surface_source, self.output.inputs["Surface"])
        tree.nodes.active = self._active_node

        mesh = self.square.data
        bpy.data.objects.remove(self.square)
        bpy.data.meshes.remove(mesh)
        for obj in self._selected:
            obj.select_set(True)
        self.view_layer.objects.active = self._active_object
        for obj in self._rendered:
            obj.hide_render = False

        for scale, value in self._mapping_scales:
            scale.default_value = value
        for node, interpolation in self._interpolations:
            node.interpolation = interpolation
        # The engine last: the Cycles settings are restored while it is still the engine.
        for owner, name, value in reversed(self._settings):
            setattr(owner, name, value)

    def _read_texels(self, exact: bool) -> None:
        """Read the images of the baked size texel for texel, or as the artist set them."""
        for node, interpolation in self._interpolations:
            node.interpolation = "Closest" if exact else interpolation

    def bake(self, source_socket, name: str, colour: bool) -> bpy.types.Image:
        """Render what leaves source_socket into a new image."""
        self.tree.links.new(source_socket, self.emission.inputs["Color"])
        return self._bake("EMIT", name, colour)

    def bake_normal(self, name: str) -> bpy.types.Image:
        """Render the relief of the material as it is shaded into a tangent-space normal map.

        The material's own surface is put back for the time of this bake: the
        normal is the one its shader ends up with, after the normal map and the
        Bump nodes have had their say. A bump is a slope between neighbouring
        texels, so the images are read smoothly here: texel for texel, a height
        map is a staircase.
        """
        if self._surface_source is None:
            raise BakeError("The Material Output has no Surface to bake the relief from")
        surface = self.output.inputs["Surface"]
        self.tree.links.new(self._surface_source, surface)
        self._read_texels(False)
        self.scene.cycles.samples = _NORMAL_SAMPLES
        try:
            return self._bake("NORMAL", name, colour=False)
        finally:
            self.scene.cycles.samples = _SAMPLES
            self._read_texels(True)
            self.tree.links.new(self.emission.outputs[0], surface)

    def _bake(self, bake_type: str, name: str, colour: bool) -> bpy.types.Image:
        image = bpy.data.images.new(name, self.size[0], self.size[1], alpha=False)
        # The colour space first: changing it afterwards regenerates the image, blank.
        image.colorspace_settings.name = "sRGB" if colour else "Non-Color"
        self.target.image = image
        self.scene.cycles.bake_type = bake_type
        try:
            outcome = bpy.ops.object.bake(type=bake_type)
        except RuntimeError as error:
            bpy.data.images.remove(image)
            raise BakeError(f"Baking {name} failed: {error}") from error
        if outcome != {"FINISHED"}:
            bpy.data.images.remove(image)
            raise BakeError(f"Baking {name} did not finish")
        return image


def _uniform_value(image: bpy.types.Image) -> tuple[float, float, float] | None:
    """The one colour of an image that holds a single one, else None."""
    pixels = np.empty(image.size[0] * image.size[1] * 4, dtype=np.float32)
    image.pixels.foreach_get(pixels)
    channels = pixels.reshape(-1, 4)[:, :3]
    low, high = channels.min(axis=0), channels.max(axis=0)
    if float((high - low).max()) > _UNIFORM_SPREAD:
        return None
    return tuple(round(float(value), 4) for value in (low + high) / 2.0)


def resolve(context, material: bpy.types.Material, result: map_extractor.ExtractionResult) -> list:
    """Bake every role the extraction left to the baker, and file each where it belongs.

    A baked map that varies joins result.images, as if the artist had wired
    that image. One that says the same thing everywhere is published as the
    number it is: albedo_color, roughness or metallic. A relief that is flat
    everywhere is no normal map at all.

    Returns the images created, for the caller to remove once they are written.

    Raises:
        BakeError: when Blender cannot bake here and now.
    """
    if not result.bake:
        return []
    if context.mode != "OBJECT":
        raise BakeError(
            "This material's node work has to be baked, which Blender only does in Object Mode: "
            "leave the current mode and export again"
        )

    created: list = []
    try:
        with _Stage(context, material, bake_size(material)) as stage:
            for role, socket in result.bake.items():
                colour = role in _COLOUR_ROLES
                if role == _NORMAL_ROLE:
                    image = stage.bake_normal(f"ds_baked_{role}")
                else:
                    image = stage.bake(socket.links[0].from_socket, f"ds_baked_{role}", colour)
                created.append(image)
                value = _uniform_value(image)
                if value is None:
                    result.images[role] = image
                elif role == _NORMAL_ROLE:
                    pass  # a flat surface: smooth, as a material with no normal map is
                elif colour:
                    # The pixels of an sRGB image are sRGB, as albedo_color is.
                    result.albedo_color = value
                else:
                    setattr(result, role, value[0])
    except BaseException:
        discard(created)
        raise
    result.bake = {}
    return created


def discard(images: list) -> None:
    """Remove the images a bake created, once they are written or given up on."""
    for image in images:
        try:
            bpy.data.images.remove(image)
        except ReferenceError:
            pass
    images.clear()
