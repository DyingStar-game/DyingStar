"""The dyingstar_material_library addon end to end, in Blender without a window: enable it from this repository,
publish materials an artist could have made -- a plain colour with no map at all, an albedo alone, a normal map
alone, a colour picked in an RGB node, a colour under an occlusion map, a tinted texture, a colour made by nodes
(baked), an occlusion map on the glTF Occlusion socket or on the other side of its multiply -- and read every
export back; then link one of them, as a model does, and read what the panel says of it.

usage: blender -b --factory-startup --python tools/blender_scripts/test_material_library_addon.py -- \
           [<scratch folder>]
Prints "ADDON TEST OK" and exits 0, or the failure and exits 1. The project is only read: the add-on is pointed at
a copy of the few files it needs, in the scratch folder, and nothing is installed into Blender's own folders.
"""
import json
import os
import pathlib
import shutil
import sys
import tempfile
import traceback

import bmesh
import bpy
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.abspath(os.path.join(HERE, "..", ".."))
ADDON = "dyingstar_material_library"
MATERIALS = ("assets", "_universe", "_shared", "materials")
SIZE = 64  # a multiple of 4, as the library's rules ask
# The author of every material made here, as a credit line of the project (Discord member).
TESTER = "Discord - tester - 123456789012345678"


def _scratch_project(scratch):
    """A copy of what the add-on reads from the project: the shared rules and the tag vocabulary."""
    root = os.path.join(scratch, "project")
    shutil.rmtree(root, ignore_errors=True)
    os.makedirs(os.path.join(root, *MATERIALS))
    os.makedirs(os.path.join(root, "tools", "schema"))
    shutil.copy(os.path.join(PROJECT, "tools", "map_rules.py"), os.path.join(root, "tools"))
    shutil.copy(os.path.join(PROJECT, "tools", "generate_credits.py"), os.path.join(root, "tools"))
    shutil.copy(os.path.join(PROJECT, "tools", "schema", "tags.json"), os.path.join(root, "tools", "schema"))
    preset = os.path.join("tools", "blender_scripts", "presets", "export_scene.gltf")
    os.makedirs(os.path.join(root, preset))
    shutil.copy(os.path.join(PROJECT, preset, "Godot_Export_Dying.py"), os.path.join(root, preset))
    return root


def _glb_json(path):
    """The JSON chunk of a .glb: what the file declares (materials, images), without its buffers."""
    with open(path, "rb") as file:
        assert file.read(4) == b"glTF", "%s is not a .glb" % path
        file.read(8)
        length = int.from_bytes(file.read(4), "little")
        assert file.read(4) == b"JSON"
        return json.loads(file.read(length))


def _image(name, colour):
    """A map with something in it (a uniform one is reported as carrying nothing), with no file behind it."""
    image = bpy.data.images.new(name, SIZE, SIZE, alpha=False)
    # The colour space first: changing it afterwards regenerates the image, blank.
    image.colorspace_settings.name = "sRGB" if colour else "Non-Color"
    pixels = np.ones((SIZE * SIZE, 4), dtype=np.float32)
    pixels[:, :3] = np.random.default_rng(len(name)).random((SIZE * SIZE, 3), dtype=np.float32)
    image.pixels.foreach_set(pixels.ravel())
    return image


def _material(obj, name):
    """A new material on the object, with its Principled BSDF; the fields an export asks for are filled in."""
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    obj.active_material = material
    material.dyingstar.display_name = name
    material.dyingstar.author = TESTER
    material.dyingstar.tags.add().name = "metal"
    principled = next(n for n in material.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfPrincipled")
    return material, material.node_tree, principled


def _texture(tree, image):
    node = tree.nodes.new("ShaderNodeTexImage")
    node.image = image
    return node


def _multiply(tree):
    """A Mix node that multiplies its two colours in full."""
    node = tree.nodes.new("ShaderNodeMix")
    node.data_type = "RGBA"
    node.blend_type = "MULTIPLY"
    node.inputs["Factor"].default_value = 1.0
    return node


def _gltf_occlusion(tree):
    """The Occlusion socket of a new "glTF Material Output" group node, as the glTF exporter's panel creates it."""
    group = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
    group.interface.new_socket("Occlusion", in_out="INPUT", socket_type="NodeSocketFloat")
    node = tree.nodes.new("ShaderNodeGroup")
    node.node_tree = group
    return node.inputs["Occlusion"]


def _export(name):
    """Publish the active material and return (its manifest, its folder's file names)."""
    assert bpy.ops.dyingstar.export_material() == {"FINISHED"}, "export %s" % name
    folder = os.path.join(_export.materials_dir, name)
    with open(os.path.join(folder, "material.json"), encoding="utf-8") as handle:
        return json.load(handle), sorted(os.listdir(folder))


def _srgb_to_linear(values):
    return np.where(values <= 0.04045, values / 12.92, ((values + 0.055) / 1.055) ** 2.4)


def _linear_to_srgb(values):
    return np.where(values <= 0.0031308, values * 12.92, 1.055 * values ** (1.0 / 2.4) - 0.055)


def _pixels(image):
    """The image's stored values, one row per pixel, RGB."""
    values = np.empty(image.size[0] * image.size[1] * 4, dtype=np.float32)
    image.pixels.foreach_get(values)
    return values.reshape(-1, 4)[:, :3]


def _published(name, role):
    """The pixels of a map as it sits in the library."""
    image = bpy.data.images.load(os.path.join(_export.materials_dir, name, "tex_%s_%s.png" % (name[4:], role)))
    values = _pixels(image)
    bpy.data.images.remove(image)
    return values


def _borrowed_nothing(tree, node_count):
    """A bake gives back all it took: the nodes, the scene's engine, its own images and square."""
    assert len(tree.nodes) == node_count, "the bake left nodes in the artist's tree"
    assert bpy.context.scene.render.engine != "CYCLES", "the bake left the scene on Cycles"
    assert not [image.name for image in bpy.data.images if image.name.startswith("ds_")], "baked images left"
    assert not [found.name for found in bpy.data.objects if found.name.startswith("ds_")], "bake square left"


def _round_trip(manifest, extractor, builder):
    """The published material, rebuilt as the Asset Browser library builds it, reads back the same."""
    folder = pathlib.Path(_export.materials_dir, manifest["id"])
    rebuilt = builder.build_material(manifest, folder)
    result = extractor.extract(rebuilt)
    assert sorted(result.images) == sorted(manifest["maps"]), "%s: maps read back %s" % (
        manifest["id"], sorted(result.images))
    for value in ("roughness", "metallic"):
        if value in manifest:
            assert abs(getattr(result, value) - manifest[value]) < 1e-3, "%s: %s read back %s, published %s" % (
                manifest["id"], value, getattr(result, value), manifest[value])
    expected = manifest.get("albedo_color")
    if expected is not None:
        assert result.albedo_color is not None and np.allclose(result.albedo_color, expected, atol=1e-3), \
            "%s: colour read back %s, published %s" % (manifest["id"], result.albedo_color, expected)
    bpy.data.materials.remove(rebuilt)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    scratch = os.path.abspath(argv[0]) if argv else tempfile.mkdtemp(prefix="ds_material_library_")
    root = _scratch_project(scratch)
    _export.materials_dir = os.path.join(root, *MATERIALS)

    # The repository's copy, first on the path: an older one installed in Blender must not be the one tested.
    sys.path.insert(0, os.path.join(HERE, "addons"))
    sys.path.insert(0, os.path.join(PROJECT, "tools"))
    import addon_utils
    assert addon_utils.enable(ADDON, default_set=True) is not None, "enable the add-on"
    bpy.context.preferences.addons[ADDON].preferences.repository_root = root
    import dyingstar_material_library.map_extractor as extractor  # noqa: E402
    import material_builder as builder  # noqa: E402  (tools/material_builder.py: the library's own builder)
    assert os.path.normcase(extractor.__file__).startswith(os.path.normcase(HERE)), extractor.__file__

    obj = bpy.data.objects.new("probe", bpy.data.meshes.new("probe"))
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    bpy.context.scene.render.engine = "BLENDER_WORKBENCH"  # not the one a bake borrows

    # 1. A plain colour and nothing else: no map at all.
    name = "mat_metal_plain_grey"
    material, tree, principled = _material(obj, name)
    principled.inputs["Base Color"].default_value = (0.2, 0.2, 0.2, 1.0)
    assert bpy.ops.dyingstar.detect_material_maps() == {"FINISHED"}, "a material with no map is detected"
    manifest, files = _export(name)
    assert manifest["maps"] == {}, manifest["maps"]
    assert np.allclose(manifest["albedo_color"], [0.4845, 0.4845, 0.4845], atol=1e-3), manifest["albedo_color"]
    assert "alpha" not in manifest
    assert files == ["material.json", "preview.jpg"], files
    _round_trip(manifest, extractor, builder)

    # 2. An albedo and nothing else: no normal map.
    name = "mat_metal_albedo_only"
    material, tree, principled = _material(obj, name)
    tree.links.new(_texture(tree, _image("albedo", True)).outputs["Color"], principled.inputs["Base Color"])
    manifest, files = _export(name)
    assert manifest["maps"] == {"albedo": "tex_metal_albedo_only_albedo.png"}, manifest["maps"]
    assert "albedo_color" not in manifest
    assert files == ["material.json", "preview.jpg", "tex_metal_albedo_only_albedo.png"], files
    _round_trip(manifest, extractor, builder)

    # 3. A normal map and a plain colour: no albedo.
    name = "mat_metal_normal_only"
    material, tree, principled = _material(obj, name)
    principled.inputs["Base Color"].default_value = (1.0, 0.0, 0.0, 1.0)
    normal_map = tree.nodes.new("ShaderNodeNormalMap")
    tree.links.new(_texture(tree, _image("normal", False)).outputs["Color"], normal_map.inputs["Color"])
    tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    manifest, files = _export(name)
    assert manifest["maps"] == {"normal": "tex_metal_normal_only_normal.png"}, manifest["maps"]
    assert manifest["albedo_color"] == [1.0, 0.0, 0.0], manifest["albedo_color"]
    assert "preview.jpg" in files, "a plain colour has its swatch for a preview"
    _round_trip(manifest, extractor, builder)

    # 4. The colour picked in an RGB node: still a plain colour.
    name = "mat_metal_rgb_node"
    material, tree, principled = _material(obj, name)
    rgb = tree.nodes.new("ShaderNodeRGB")
    rgb.outputs[0].default_value = (0.0, 1.0, 0.0, 1.0)
    tree.links.new(rgb.outputs[0], principled.inputs["Base Color"])
    manifest, files = _export(name)
    assert manifest["maps"] == {} and manifest["albedo_color"] == [0.0, 1.0, 0.0], manifest
    _round_trip(manifest, extractor, builder)

    # 5. A plain colour under an occlusion map.
    name = "mat_metal_colour_ao"
    material, tree, principled = _material(obj, name)
    mix = tree.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["A"].default_value = (0.0, 0.0, 1.0, 1.0)
    tree.links.new(_texture(tree, _image("occlusion", False)).outputs["Color"], mix.inputs["B"])
    tree.links.new(mix.outputs["Result"], principled.inputs["Base Color"])
    manifest, files = _export(name)
    assert manifest["maps"] == {"ao": "tex_metal_colour_ao_ao.png"}, manifest["maps"]
    assert manifest["albedo_color"] == [0.0, 0.0, 1.0], manifest["albedo_color"]
    _round_trip(manifest, extractor, builder)

    # 6. A base colour made by a node the manifest cannot say (a Color Ramp) is baked; this one gives the same
    # colour everywhere, so it is published as the plain colour it is, with no map.
    name = "mat_metal_colour_ramp"
    material, tree, principled = _material(obj, name)
    ramp = tree.nodes.new("ShaderNodeValToRGB")
    tree.links.new(ramp.outputs["Color"], principled.inputs["Base Color"])
    assert "albedo" in extractor.extract(material).bake, "the ramp is left to the baker"
    node_count = len(tree.nodes)
    manifest, files = _export(name)
    assert manifest["maps"] == {}, manifest["maps"]
    assert np.allclose(manifest["albedo_color"], [0.7354] * 3, atol=5e-3), manifest["albedo_color"]
    _borrowed_nothing(tree, node_count)
    _round_trip(manifest, extractor, builder)

    # 7. A texture multiplied by a flat colour is a tint: the albedo and albedo_color.
    name = "mat_metal_tinted"
    material, tree, principled = _material(obj, name)
    tint = _multiply(tree)
    tree.links.new(_texture(tree, _image("grey_albedo", True)).outputs["Color"], tint.inputs["A"])
    tint.inputs["B"].default_value = (1.0, 0.5, 0.25, 1.0)
    tree.links.new(tint.outputs["Result"], principled.inputs["Base Color"])
    manifest, files = _export(name)
    assert manifest["maps"] == {"albedo": "tex_metal_tinted_albedo.png"}, manifest["maps"]
    assert np.allclose(manifest["albedo_color"], [1.0, 0.7354, 0.5371], atol=2e-3), manifest["albedo_color"]
    _round_trip(manifest, extractor, builder)

    # 8. The same tinted texture under an occlusion map.
    name = "mat_metal_tinted_ao"
    material, tree, principled = _material(obj, name)
    tint = _multiply(tree)
    tree.links.new(_texture(tree, _image("grey_albedo_2", True)).outputs["Color"], tint.inputs["A"])
    tint.inputs["B"].default_value = (0.25, 0.5, 1.0, 1.0)
    shade = _multiply(tree)
    tree.links.new(tint.outputs["Result"], shade.inputs["A"])
    tree.links.new(_texture(tree, _image("occlusion_2", False)).outputs["Color"], shade.inputs["B"])
    tree.links.new(shade.outputs["Result"], principled.inputs["Base Color"])
    manifest, files = _export(name)
    assert sorted(manifest["maps"]) == ["albedo", "ao"], manifest["maps"]
    assert np.allclose(manifest["albedo_color"], [0.5371, 0.7354, 1.0], atol=2e-3), manifest["albedo_color"]
    _round_trip(manifest, extractor, builder)

    # 9. A colour laid over the texture any other way is not a tint the manifest can say: the result is baked
    # into the albedo, which then holds what the artist saw.
    name = "mat_metal_half_mixed"
    material, tree, principled = _material(obj, name)
    blend = _multiply(tree)
    blend.inputs["Factor"].default_value = 0.5
    tree.links.new(_texture(tree, _image("grey_albedo_3", True)).outputs["Color"], blend.inputs["A"])
    blend.inputs["B"].default_value = (1.0, 0.0, 0.0, 1.0)
    tree.links.new(blend.outputs["Result"], principled.inputs["Base Color"])
    source = _pixels(bpy.data.images["grey_albedo_3"])
    manifest, files = _export(name)
    assert "albedo_color" not in manifest and sorted(manifest["maps"]) == ["albedo"], manifest
    # Multiply at Factor 0.5 by pure red: red untouched, green and blue halved, in linear light.
    expected = _linear_to_srgb(_srgb_to_linear(source) * np.array([1.0, 0.5, 0.5])).mean(axis=0)
    baked = _published(name, "albedo").mean(axis=0)
    assert np.allclose(baked, expected, atol=0.02), "baked %s, expected %s" % (baked, expected)
    _round_trip(manifest, extractor, builder)

    # 9a. Two images blended by a factor are a layered colour, not an albedo and its occlusion: baked into one.
    name = "mat_metal_layered"
    material, tree, principled = _material(obj, name)
    layers = _multiply(tree)
    layers.blend_type = "MIX"
    layers.inputs["Factor"].default_value = 0.5
    tree.links.new(_texture(tree, _image("paint", True)).outputs["Color"], layers.inputs["A"])
    tree.links.new(_texture(tree, _image("bare_metal", True)).outputs["Color"], layers.inputs["B"])
    tree.links.new(layers.outputs["Result"], principled.inputs["Base Color"])
    assert "albedo" in extractor.extract(material).bake, "the blend is left to the baker"
    manifest, files = _export(name)
    assert sorted(manifest["maps"]) == ["albedo"], "the second image is not taken for an occlusion map"
    expected = (0.5 * (_srgb_to_linear(_pixels(bpy.data.images["paint"]))
                       + _srgb_to_linear(_pixels(bpy.data.images["bare_metal"])))).mean(axis=0)
    baked = _srgb_to_linear(_published(name, "albedo")).mean(axis=0)
    assert np.allclose(baked, expected, atol=0.02), "baked %s, expected %s" % (baked, expected)

    # 9c. Worn paint as an artist wires it: a mask picks between two paints, an occlusion map is multiplied over
    # the result, the roughness map goes through a contrast node and the metalness comes from a channel. None of
    # it is an image the tree holds: each is baked, and what is the same everywhere comes out as a number.
    name = "mat_metal_painted_worn"
    material, tree, principled = _material(obj, name)
    mapping = tree.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (0.5, 0.5, 1.0)  # a 2 m tile: must not end up in the baked image
    mask = _texture(tree, _image("wear_mask", False))
    tree.links.new(mapping.outputs["Vector"], mask.inputs["Vector"])
    paints = _multiply(tree)
    paints.blend_type = "MIX"
    paints.inputs["A"].default_value = (0.8, 0.4, 0.0, 1.0)
    paints.inputs["B"].default_value = (0.2, 0.2, 0.2, 1.0)
    tree.links.new(mask.outputs["Color"], paints.inputs["Factor"])
    shade = _multiply(tree)
    tree.links.new(_texture(tree, _image("occlusion_3", False)).outputs["Color"], shade.inputs["A"])
    tree.links.new(paints.outputs["Result"], shade.inputs["B"])
    tree.links.new(shade.outputs["Result"], principled.inputs["Base Color"])
    contrast = tree.nodes.new("ShaderNodeBrightContrast")
    contrast.inputs["Bright"].default_value = 0.1
    tree.links.new(_texture(tree, _image("roughness_2", False)).outputs["Color"], contrast.inputs["Color"])
    tree.links.new(contrast.outputs["Color"], principled.inputs["Roughness"])
    ranged = tree.nodes.new("ShaderNodeMapRange")
    tree.links.new(mask.outputs["Alpha"], ranged.inputs["Value"])  # the mask is opaque: 1 everywhere
    tree.links.new(ranged.outputs["Result"], principled.inputs["Metallic"])
    found = extractor.extract(material)
    assert sorted(found.bake) == ["albedo", "metallic", "roughness"] and not found.images, (found.bake, found.images)
    node_count = len(tree.nodes)
    manifest, files = _export(name)
    assert sorted(manifest["maps"]) == ["albedo", "roughness"], manifest["maps"]
    assert abs(manifest["metallic"] - 1.0) < 1e-3, "a metalness that is the same everywhere is a number"
    assert tuple(mapping.inputs["Scale"].default_value) == (0.5, 0.5, 1.0), "the tile size is given back"
    _borrowed_nothing(tree, node_count)
    baked = _srgb_to_linear(_published(name, "albedo")).mean(axis=0)
    assert baked[0] > baked[2] + 0.02, "the orange paint shows in the baked albedo: %s" % baked
    assert abs(_published(name, "roughness").mean() - (_pixels(bpy.data.images["roughness_2"]).mean() + 0.1)) < 0.05
    _round_trip(manifest, extractor, builder)

    # 9i. Relief made by nodes is baked into the normal map: here a Bump node on a procedural texture, with no
    # image anywhere, at the size chosen in the panel.
    name = "mat_metal_grainy_paint"
    material, tree, principled = _material(obj, name)
    principled.inputs["Base Color"].default_value = (0.5, 0.0, 0.0, 1.0)
    grain = tree.nodes.new("ShaderNodeTexNoise")
    grain.inputs["Scale"].default_value = 40.0
    bump = tree.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.5
    bump.inputs["Distance"].default_value = 0.005
    tree.links.new(grain.outputs[0], bump.inputs["Height"])
    tree.links.new(bump.outputs["Normal"], principled.inputs["Normal"])
    found = extractor.extract(material)
    assert sorted(found.bake) == ["normal"] and not found.images, (found.bake, found.images)
    material.dyingstar.bake_size = "512"
    node_count = len(tree.nodes)
    manifest, files = _export(name)
    assert manifest["maps"] == {"normal": "tex_metal_grainy_paint_normal.png"}, manifest["maps"]
    _borrowed_nothing(tree, node_count)
    relief = _published(name, "normal")
    assert len(relief) == 512 * 512, "baked at the size chosen in the panel, not %d pixels" % len(relief)
    assert relief[:, 2].min() > 0.5, "a tangent-space normal map points out of the surface"
    assert abs(relief[:, 0].mean() - 0.5) < 0.02 and relief[:, 0].std() > 0.01, "and holds the grain"
    _round_trip(manifest, extractor, builder)

    # 9j. A height map bumped the way the library's own builder wires it (a Bump node left as it comes) is still a
    # height map; with a strength set by hand it is relief only a bake can say. The Material Output's
    # Displacement is not read: a normal bake does not see it.
    name = "mat_metal_height_mapped"
    material, tree, principled = _material(obj, name)
    principled.inputs["Base Color"].default_value = (0.5, 0.5, 0.5, 1.0)
    bump = tree.nodes.new("ShaderNodeBump")
    tree.links.new(_texture(tree, _image("height_map", False)).outputs["Color"], bump.inputs["Height"])
    tree.links.new(bump.outputs["Normal"], principled.inputs["Normal"])
    found = extractor.extract(material)
    assert sorted(found.images) == ["height"] and not found.bake, (found.images, found.bake)
    displacement = tree.nodes.new("ShaderNodeDisplacement")
    tree.links.new(_texture(tree, _image("emboss_height", False)).outputs["Color"], displacement.inputs["Height"])
    output = next(node for node in tree.nodes if node.bl_idname == "ShaderNodeOutputMaterial")
    tree.links.new(displacement.outputs["Displacement"], output.inputs["Displacement"])
    assert not extractor.extract(material).bake, "the Displacement output asks for no bake"
    bump.inputs["Strength"].default_value = 0.3
    assert sorted(extractor.extract(material).bake) == ["normal"], "a strength set by hand is node work"

    # 9k. A node that looks around the surface (Ambient Occlusion, Bevel) finds the bake's square alone: a wall of
    # the artist's scene standing across the tile leaves no shadow in the published map.
    name = "mat_metal_occluded_paint"
    material, tree, principled = _material(obj, name)
    principled.inputs["Base Color"].default_value = (0.5, 0.5, 0.5, 1.0)
    occlusion = tree.nodes.new("ShaderNodeAmbientOcclusion")
    tree.links.new(occlusion.outputs["AO"], principled.inputs["Roughness"])
    mesh = bpy.data.meshes.new("wall")
    mesh.from_pydata([(0.5, 0, 0), (0.5, 1, 0), (0.5, 1, 1), (0.5, 0, 1)], [], [(0, 1, 2, 3)])
    wall = bpy.data.objects.new("wall", mesh)
    bpy.context.scene.collection.objects.link(wall)
    hidden = bpy.data.objects.new("hidden_wall", mesh)
    hidden.hide_render = True
    bpy.context.scene.collection.objects.link(hidden)
    manifest, files = _export(name)
    if "roughness" in manifest["maps"]:
        # A ray may still graze the square's own diagonal here and there: the wall is what must not show.
        rough = _published(name, "roughness")
        side = int(round(len(rough) ** 0.5))
        band = rough[:, 0].reshape(side, side)[:, int(side * 0.4):int(side * 0.6)]
        assert band.mean() > 0.99, "the wall of the scene shaded the baked map: %.3f" % band.mean()
    else:
        assert abs(manifest["roughness"] - 1.0) < 0.01, manifest["roughness"]
    assert not wall.hide_render and hidden.hide_render, "the scene's objects are rendered as they were"
    bpy.data.objects.remove(wall)
    bpy.data.objects.remove(hidden)
    bpy.data.meshes.remove(mesh)

    # 9b. The roughness and metallic set by hand travel as numbers; under a map, the map does.
    name = "mat_glass_screen_off"
    material, tree, principled = _material(obj, name)
    principled.inputs["Base Color"].default_value = (0.01, 0.01, 0.012, 1.0)
    principled.inputs["Roughness"].default_value = 0.077
    principled.inputs["Metallic"].default_value = 0.25
    manifest, files = _export(name)
    assert abs(manifest["roughness"] - 0.077) < 1e-4 and abs(manifest["metallic"] - 0.25) < 1e-4, manifest
    assert manifest["maps"] == {}, manifest["maps"]
    _round_trip(manifest, extractor, builder)
    name = "mat_metal_rough_mapped"
    material, tree, principled = _material(obj, name)
    tree.links.new(_texture(tree, _image("roughness_map", False)).outputs["Color"], principled.inputs["Roughness"])
    manifest, files = _export(name)
    assert "roughness" not in manifest and "roughness" in manifest["maps"], manifest
    assert manifest["metallic"] == 0.0, "the other one is still a value"
    _round_trip(manifest, extractor, builder)

    # 9d. The Principled BSDF has no occlusion input: the map is also read from the Occlusion socket of the glTF
    # exporter's group node, which is where Blender has artists plug it.
    name = "mat_metal_gltf_ao"
    material, tree, principled = _material(obj, name)
    tree.links.new(_texture(tree, _image("panel_albedo", True)).outputs["Color"], principled.inputs["Base Color"])
    shading = _image("panel_shading", False)
    tree.links.new(_texture(tree, shading).outputs["Color"], _gltf_occlusion(tree))
    found = extractor.extract(material)
    assert found.images.get("ao") == shading and not found.warnings, (found.images, found.warnings)
    manifest, files = _export(name)
    assert manifest["maps"] == {"albedo": "tex_metal_gltf_ao_albedo.png", "ao": "tex_metal_gltf_ao_ao.png"}, \
        manifest["maps"]
    assert np.allclose(_published(name, "ao"), _pixels(shading), atol=0.01), "the ao map is the image plugged in"
    _round_trip(manifest, extractor, builder)

    # 9e. A packed ORM usually feeds that socket from its red channel: one orm map, not an ao beside it. The group
    # is a second copy, named as an appended material brings it.
    name = "mat_metal_gltf_orm"
    material, tree, principled = _material(obj, name)
    packed = _image("panel_packed", False)
    split = tree.nodes.new("ShaderNodeSeparateColor")
    tree.links.new(_texture(tree, packed).outputs["Color"], split.inputs["Color"])
    tree.links.new(split.outputs["Green"], principled.inputs["Roughness"])
    tree.links.new(split.outputs["Blue"], principled.inputs["Metallic"])
    occlusion_socket = _gltf_occlusion(tree)
    assert occlusion_socket.node.node_tree.name != "glTF Material Output", "a copy of the group, with a suffix"
    tree.links.new(split.outputs["Red"], occlusion_socket)
    found = extractor.extract(material)
    assert found.images == {"orm": packed} and not found.warnings, (found.images, found.warnings)
    manifest, files = _export(name)
    assert manifest["maps"] == {"orm": "tex_metal_gltf_orm_orm.png"}, manifest["maps"]
    _round_trip(manifest, extractor, builder)
    # Godot reads the occlusion from red: another channel is not published as an ao map, and said.
    tree.links.new(split.outputs["Green"], occlusion_socket)
    found = extractor.extract(material)
    assert "ao" not in found.images and any("Green channel" in warning for warning in found.warnings), found.warnings

    # 9f. A multiply shows the same whichever side the occlusion is on: with it in A and the albedo in B, the
    # image read as data is the occlusion, not the albedo.
    name = "mat_metal_swapped_ao"
    material, tree, principled = _material(obj, name)
    colour, shading = _image("hull_albedo", True), _image("hull_shading", False)
    shade = _multiply(tree)
    shading_node = _texture(tree, shading)
    tree.links.new(shading_node.outputs["Color"], shade.inputs["A"])
    tree.links.new(_texture(tree, colour).outputs["Color"], shade.inputs["B"])
    tree.links.new(shade.outputs["Result"], principled.inputs["Base Color"])
    found = extractor.extract(material)
    assert found.images == {"albedo": colour, "ao": shading} and not found.bake, (found.images, found.bake)
    manifest, files = _export(name)
    assert sorted(manifest["maps"]) == ["albedo", "ao"], manifest["maps"]
    assert np.allclose(_published(name, "ao"), _pixels(shading), atol=0.01), "the occlusion is not the albedo"
    _round_trip(manifest, extractor, builder)
    # Both left as colour, as images come when dropped into Blender: the node's name tells them apart.
    shading.colorspace_settings.name = "sRGB"
    assert extractor.extract(material).images == {"albedo": shading, "ao": colour}, "nothing says: A is the colour"
    shading_node.label = "Hull_AmbientOcclusion"
    assert extractor.extract(material).images == {"albedo": colour, "ao": shading}, "named, it is the occlusion"
    # The same occlusion in A over a flat colour in B is not a tinted albedo.
    tree.links.remove(shade.inputs["B"].links[0])
    shade.inputs["B"].default_value = (0.0, 0.0, 1.0, 1.0)
    found = extractor.extract(material)
    assert found.images == {"ao": shading} and found.albedo_color == (0.0, 0.0, 1.0), (found.images, found.albedo_color)

    # 9g. Packing into an ORM puts the red channel where the occlusion was, on whichever side: the albedo stays.
    name = "mat_metal_swapped_packed"
    material, tree, principled = _material(obj, name)
    colour, shading = _image("deck_albedo", True), _image("deck_shading", False)
    shade = _multiply(tree)
    tree.links.new(_texture(tree, shading).outputs["Color"], shade.inputs["A"])
    tree.links.new(_texture(tree, colour).outputs["Color"], shade.inputs["B"])
    tree.links.new(shade.outputs["Result"], principled.inputs["Base Color"])
    for role, input_name in (("roughness", "Roughness"), ("metallic", "Metallic")):
        tree.links.new(_texture(tree, _image("deck_" + role, False)).outputs["Color"], principled.inputs[input_name])
    import dyingstar_material_library.orm_packer as packer  # noqa: E402
    packed = packer.pack(material, extractor.extract(material).images,
                         pathlib.Path(scratch, "sources", name, "tex_metal_swapped_packed_orm.png"))
    found = extractor.extract(material)
    assert found.images == {"albedo": colour, "orm": packed} and not found.warnings, (found.images, found.warnings)

    # 9h. An image called an occlusion map that feeds nothing the export reads is named, not dropped in silence;
    # so is one caught in node work that is baked into the albedo (9c).
    name = "mat_metal_stray_ao"
    material, tree, principled = _material(obj, name)
    tree.links.new(_texture(tree, _image("crate_albedo", True)).outputs["Color"], principled.inputs["Base Color"])
    _texture(tree, _image("Crate_AO", False))
    _texture(tree, _image("chaos", False))  # "ao" inside a word: not an occlusion map
    warnings = extractor.extract(material).warnings
    assert len(warnings) == 1 and "'Crate_AO' found but not wired" in warnings[0], warnings
    manifest, files = _export(name)
    assert sorted(manifest["maps"]) == ["albedo"], manifest["maps"]
    warnings = extractor.extract(bpy.data.materials["mat_metal_painted_worn"]).warnings
    assert len(warnings) == 1 and "'occlusion_3'" in warnings[0] and "goes into the albedo" in warnings[0], warnings

    # 10. A material linked from the library is read-only: the panel shows what the library says of it,
    # and the buttons that would write to it are off.
    import dyingstar_material_library.ui as panel  # noqa: E402
    library_file = os.path.join(scratch, "library.blend")
    # The library file is generated without the add-on: its materials hold none of the panel's fields.
    published = bpy.data.materials["mat_metal_plain_grey"]
    published.dyingstar.display_name = ""
    published.dyingstar.author = ""
    published.dyingstar.tags.clear()
    bpy.data.libraries.write(library_file, {published})
    with bpy.data.libraries.load(library_file, link=True) as (source, target):
        target.materials = ["mat_metal_plain_grey"]
    linked = target.materials[0]
    assert linked.library is not None, "linked, not appended"
    obj.active_material = linked
    rows = dict(panel.linked_summary(linked))
    assert rows["Display Name"] == "mat_metal_plain_grey" and rows["Author"] == TESTER, rows
    assert rows["Tags"] == "metal" and rows["License"] == "CC0-1.0" and rows["Tile size"] == "1 m x 1 m", rows
    assert linked.dyingstar.display_name == "", "its own fields are empty, and cannot be filled"
    for operator in (bpy.ops.dyingstar.export_material, bpy.ops.dyingstar.detect_material_maps,
                     bpy.ops.dyingstar.load_material_from_library, bpy.ops.dyingstar.add_material_tag):
        assert not operator.poll(), "%s is off on a linked material" % operator.idname()
    for operator in (bpy.ops.dyingstar.send_material_to_review, bpy.ops.dyingstar.preview_material_in_turntable):
        assert operator.poll(), "%s writes nothing to it: on for a linked material" % operator.idname()
    import dyingstar_material_library.operators as linked_ops  # noqa: E402
    assert linked_ops._material_named_in(bpy.context) == "mat_metal_plain_grey", "it is sent by its name"
    # Make Local: the linked copy becomes editable, and the object keeps using it.
    assert bpy.ops.dyingstar.make_material_local() == {"FINISHED"}
    made = obj.active_material
    # This file also holds the original it was published from: that local copy takes the linked one's place, never
    # a second copy named .001 that the library and Godot know nothing of.
    assert made.name == "mat_metal_plain_grey" and made.library is None, (made.name, made.library)
    assert not [m for m in bpy.data.materials if m.name.startswith("mat_metal_plain_grey.")], "no .001"
    assert bpy.ops.dyingstar.export_material.poll(), "editable again"
    # It is the library's as long as it is not changed; a change shows in the panel and the Library Changes menu.
    import dyingstar_material_library.library_state as library_state  # noqa: E402
    assert made.dyingstar.library_fingerprint == library_state.fingerprint(made), "remembered as the library's"
    principled_made = next(n for n in made.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfPrincipled")
    principled_made.inputs["Roughness"].default_value = 0.123
    assert made.dyingstar.library_fingerprint != library_state.fingerprint(made), "a change shows"
    obj.active_material = bpy.data.materials.new("mat_metal_local")
    assert bpy.ops.dyingstar.detect_material_maps.poll(), "and on again on a material of this file"

    # 11. The Dying Star menu sits in the top bar, and draws without a material or a repository.
    import dyingstar_material_library.godot_bridge as bridge  # noqa: E402
    import dyingstar_material_library.menus as menus  # noqa: E402
    import dyingstar_material_library.model_export as model_export  # noqa: E402
    import dyingstar_material_library.preferences as preferences  # noqa: E402
    import dyingstar_material_library.credit as credit  # noqa: E402
    assert hasattr(bpy.types, "DYINGSTAR_MT_main"), "the menu is registered"
    top_bar = getattr(bpy.types, "TOPBAR_MT_editor_menus", None)
    if top_bar is not None:
        assert menus._draw_in_top_bar in top_bar.draw._draw_funcs, "and drawn in the top bar"

    # 12. The project's glTF preset is the one definition of the export settings: read from the repository,
    # without what belongs to one export, and installed where Blender lists the export dialog's presets.
    project = pathlib.Path(root)
    options = model_export.settings()
    assert options["export_yup"] is True and options["export_format"] == "GLB", options
    assert options["export_draco_mesh_compression_enable"] is False and "filepath" not in options, options
    installed = model_export.install_preset(pathlib.Path(scratch, "blender_presets"))
    assert installed is not None and installed.name == "Godot_Export_Dying.py" and installed.is_file(), installed
    assert "filepath" not in installed.read_text(encoding="utf-8"), "no path of one machine in the preset"

    # 13. No .blend is kept in the repository: the sources live in the folder the preferences name (3D-Assets on
    # the team's Nextcloud), which mirrors assets/. <sources>/x.blend is the source of assets/x.glb; a file
    # anywhere else has no place in the game, and neither has a draft, under the sources' _wip/.
    sources = pathlib.Path(scratch, "nextcloud", "3D-Assets")
    source = sources / "props" / "crate" / "crate.blend"
    target = model_export.target_path(str(source), project, sources)
    assert target == project / "assets" / "props" / "crate" / "crate.glb", target
    assert model_export.resource_path(target, project) == "res://assets/props/crate/crate.glb"
    assert model_export.target_path(str(pathlib.Path(scratch, "elsewhere.blend")), project, sources) is None
    assert model_export.target_path(str(project / "assets_blender" / "crate.blend"), project, sources) is None
    assert model_export.target_path("", project, sources) is None
    assert model_export.target_path(str(source), project, None) is None, "no sources named: no place"
    draft = sources / "_wip" / "crate" / "crate.blend"
    assert model_export.is_draft(str(draft), sources) and not model_export.is_draft(str(source), sources)
    assert model_export.target_path(str(draft), project, sources) is None, "a draft is not exported"
    pack = sources / "_third_party" / "universal_animation_library" / "UAL1.blend"
    assert model_export.target_path(str(pack), project, sources) is None, "a third-party pack is not exported"
    kit = sources / "props" / "crate" / "crates_kit.blend"
    assert model_export.is_kit(str(kit)) and model_export.is_kit("Chamber_KIT.blend") and not model_export.is_kit(str(source))
    assert model_export.target_path(str(kit), project, sources) is None, "a kit holds several models: not exported"
    assert bpy.ops.dyingstar.export_model.poll(), "available without a material"
    try:
        model_export.current_target()
        raise AssertionError("with no model sources named, nothing has a place in the game")
    except model_export.ExportError as error:
        assert "Set the model sources" in str(error), error
    assert model_export.suggested_place() is None, "nowhere to offer either"
    sources.mkdir(parents=True)
    bpy.context.preferences.addons[ADDON].preferences.model_sources = str(sources)
    assert preferences.model_sources_dir() == sources
    try:
        model_export.current_target()
        raise AssertionError("a file never saved has no place in the game")
    except model_export.ExportError as error:
        assert "Save this file" in str(error), error
    # The game's file names: lowercase, underscores, a dot only inside a number, no version suffix.
    for name in ("crate", "habitat_12x2.6", "iron_plate_0.5x0.3", "outdoor_lamppost_2.2m_001"):
        assert model_export.is_tidy(name) and model_export.tidy_name(name) == name, name
    for name, tidy in (("Astronaut.02", "astronaut_02"), ("hab 12.20m.Frame", "hab_12.20m_frame"),
                       ("hammerdrill-v2", "hammerdrill_v2"), ("garage.002", "garage_002"), ("...", "untitled")):
        assert not model_export.is_tidy(name) and model_export.tidy_name(name) == tidy, model_export.tidy_name(name)
        assert model_export.is_tidy(tidy), tidy

    # 14. A model made of library materials is exported without its images: the .glb names the materials and
    # Godot assigns the library's own. One material from elsewhere, and the images travel with the model.
    for other in list(bpy.context.scene.objects):
        bpy.data.objects.remove(other)
    mesh = bpy.data.meshes.new("crate")
    mesh.from_pydata([(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)], [], [(0, 1, 2, 3)])
    mesh.uv_layers.new(name="UVMap")
    crate = bpy.data.objects.new("crate", mesh)
    bpy.context.scene.collection.objects.link(crate)
    painted = bpy.data.materials["mat_metal_tinted"]
    assert any(node.bl_idname == "ShaderNodeTexImage" for node in painted.node_tree.nodes), "a material with an image"
    mesh.materials.append(painted)
    # The file has no place yet. From the menu, the file browser opens in the model sources and the export goes
    # on from the place chosen there; a place outside them, among the drafts, or a name that is not the game's
    # saves nothing.
    assert not model_export.has_place()
    assert model_export.model_name(bpy.context) == "crate", "named after its object while the file has no name"
    assert model_export.suggested_place() == sources / "_universe" / "crate.blend"
    for refused, reason in ((pathlib.Path(scratch, "elsewhere.blend"), "Choose a folder under"),
                            (project / "assets_blender" / "props" / "crate.blend", "Choose a folder under"),
                            (draft, "Choose a folder under"), (kit, "Choose a folder under"),
                            (source.with_name("Crate.002.blend"), "crate_002.blend")):
        try:
            bpy.ops.dyingstar.export_model(filepath=str(refused))
            raise AssertionError("%s is refused" % refused)
        except RuntimeError as error:
            assert reason in str(error), error
        assert not bpy.data.filepath and not refused.exists(), "nothing was saved"
    # A model is not exported without its credit: the file is stored at its place, and the export waits for
    # the artist to say who made it (Properties > Scene > Dying Star Model). The credit is then written beside
    # the model, in the forms of the project's credit files.
    model_credit, credit_txt = bpy.context.scene.dyingstar_model, target.with_suffix(".txt")
    try:
        bpy.ops.dyingstar.export_model(filepath=str(source))
        raise AssertionError("a model nobody is credited for is not exported")
    except RuntimeError as error:
        assert "Say who made the model" in str(error) and "Dying Star Model" in str(error), error
    assert pathlib.Path(bpy.data.filepath) == source and source.is_file(), "stored where the artist chose"
    assert model_export.has_place()
    assert not target.exists() and not credit_txt.exists(), "nothing went to the game"
    model_credit.author_pseudo = "tester"
    try:
        bpy.ops.dyingstar.export_model()
        raise AssertionError("half a credit is not one")
    except RuntimeError as error:
        assert "none of the credit forms" in str(error), error
    model_credit.author_discord_id = "123456789012345678"
    assert model_credit.author == TESTER and model_export.credit_problem(bpy.context.scene, target, project) == ""
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert credit_txt.read_text(encoding="utf-8") == TESTER + "\n", "the credit, beside the model"
    assert model_export.is_credited(target, project)
    # The game's credit is the one that counts from then on (the TurnTable's credit window edits it): a later
    # export never writes over it, and a model the game credits is exported whatever the file says.
    credit_txt.write_text(TESTER + "\nSketchfab - Rob - https://sketchfab.com/x - CC BY 4.0\n", encoding="utf-8")
    model_credit.author_kind = "SOURCE"
    model_credit.author_name, model_credit.author_url = "Rob", "https://sketchfab.com/x"
    model_credit.author_licence = "CC BY 4.0"
    assert model_credit.author == "ambientCG - Rob - https://sketchfab.com/x - CC BY 4.0", model_credit.author
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert credit_txt.read_text(encoding="utf-8").count("\n") == 2, "the game's credit is left as it is"
    model_credit.author_kind, model_credit.author_pseudo, model_credit.author_discord_id = "MEMBER", "", ""
    assert model_credit.author == "" and bpy.ops.dyingstar.export_model() == {"FINISHED"}
    # A third-party model names its own licence (a material is CC0 only); several authors, one line each.
    assert credit.model_problem("Sketchfab - Rob - https://sketchfab.com/x - CC BY 4.0\n" + TESTER) == ""
    assert "who made the model" in credit.model_problem("  \n")
    assert "none of the credit forms" in credit.model_problem(TESTER + "\nRob")
    assert not list(project.rglob("*.blend")), "no .blend in the repository"
    declared = _glb_json(target)
    assert [material["name"] for material in declared["materials"]] == ["mat_metal_tinted"], declared["materials"]
    assert not declared.get("images"), "library materials travel by name: %s" % declared.get("images")
    own, own_tree, own_principled = _material(crate, "crate_label")
    own_tree.links.new(_texture(own_tree, _image("crate_label", True)).outputs["Color"],
                       own_principled.inputs["Base Color"])
    mesh.polygons[0].material_index = 1
    assert model_export.foreign_materials(bpy.context.scene.objects) == ["crate_label"]
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert _glb_json(target).get("images"), "a material of the model's own keeps its images"
    assert {image.get("mimeType") for image in _glb_json(target)["images"]} == {"image/webp"}, "as WebP"
    # A model wearing both: only its own material's images travel. The library material (its texture is the
    # artist's preview) goes by name alone, Godot lays the library's own on it.
    mixed = bmesh.new()
    mixed.from_mesh(mesh)
    mixed.faces.new([mixed.verts.new(co) for co in ((0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1))])
    mixed.to_mesh(mesh)
    mixed.free()
    mesh.materials.append(painted)
    mesh.polygons[0].material_index, mesh.polygons[1].material_index = 0, len(mesh.materials) - 1
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    declared = _glb_json(target)
    assert sorted(material["name"] for material in declared["materials"]) == ["crate_label", "mat_metal_tinted"], (
        declared["materials"], [s.material.name for s in crate.material_slots], [p.material_index for p in mesh.polygons])
    assert [image.get("name") for image in declared["images"]] == ["crate_label"], declared["images"]
    tinted = next(material for material in declared["materials"] if material["name"] == "mat_metal_tinted")
    assert "baseColorTexture" not in tinted.get("pbrMetallicRoughness", {}), tinted
    # A library material never published (no material.json in the library) is not there for Godot either. The
    # export publishes it first, as Add to Library does, and the model leaves without images: a texture is
    # never shipped twice. One that cannot be published (a field of its panel empty) stops the export.
    own.name = "mat_metal_never_published"
    assert model_export.foreign_materials(bpy.context.scene.objects) == ["mat_metal_never_published"]
    assert [m.name for _, _, m in model_export.unpublished_materials(bpy.context.scene.objects)] == [own.name]
    own.dyingstar.author = ""
    try:
        bpy.ops.dyingstar.export_model()
        raise AssertionError("a material that cannot be published stops the export")
    except RuntimeError as error:
        assert "could not be published" in str(error), error
    own.dyingstar.author = TESTER
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert pathlib.Path(_export.materials_dir, own.name, "material.json").is_file(), "published by the export"
    assert not _glb_json(target).get("images"), "and the model leaves without images"
    assert model_export.foreign_materials(bpy.context.scene.objects) == []
    # A hidden object (a test terrain, a palette kept in an excluded collection) is not exported: its own material
    # neither makes the library's images travel with the model nor is published.
    palette = bpy.data.objects.new("palette", mesh.copy())
    bpy.context.scene.collection.objects.link(palette)
    palette.data.materials.clear()
    _, palette_tree, palette_principled = _material(palette, "palette_paint")
    palette_tree.links.new(_texture(palette_tree, _image("palette_paint", True)).outputs["Color"],
                           palette_principled.inputs["Base Color"])
    palette.hide_set(True)
    assert palette not in model_export.model_objects(bpy.context) and crate in model_export.model_objects(bpy.context)
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert not _glb_json(target).get("images"), "a hidden object's material ships no image"
    bpy.data.objects.remove(palette)
    # A slot no face uses (left over after a material was swapped) is not exported either: same.
    mesh.polygons[0].material_index = 0
    crate.data.materials.append(None)
    crate.active_material_index = len(crate.material_slots) - 1
    _, spare_tree, spare_principled = _material(crate, "crate_spare")
    spare_tree.links.new(_texture(spare_tree, _image("crate_spare", True)).outputs["Color"],
                         spare_principled.inputs["Base Color"])
    assert model_export.foreign_materials(bpy.context.scene.objects) == []
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert not _glb_json(target).get("images"), "an unused slot's material ships no image"
    crate.data.materials.pop()
    # A material made by hand in Godot (a shader the library does not build in Blender) is in the library with its
    # manifest ("godot": "handmade") beside its .tres: the export neither publishes it again nor ships it as the
    # model's own, and leaves its manifest as it is.
    painted = pathlib.Path(_export.materials_dir, "mat_metal_painted_green")
    painted.mkdir(parents=True, exist_ok=True)
    (painted / "mat_metal_painted_green.tres").write_text("[gd_resource type=\"ShaderMaterial\" format=3]\n")
    handmade_manifest = json.dumps({"id": "mat_metal_painted_green", "godot": "handmade"})
    (painted / "material.json").write_text(handmade_manifest)
    own.name = "mat_metal_painted_green"
    assert model_export.unpublished_materials(bpy.context.scene.objects) == [], "in the library: nothing to publish"
    assert model_export.foreign_materials(bpy.context.scene.objects) == []
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    assert (painted / "material.json").read_text() == handmade_manifest, "its manifest left as it is"
    assert "mat_metal_painted_green" in [m["name"] for m in _glb_json(target)["materials"]]
    # Vertex colours are data for Godot's shaders (the painted metal's scratches, dirt, paint layer and light): the
    # model's colour attribute goes out as COLOR_0, alone, even when nobody marked it active (as in the props'
    # sources) and whatever the material reads. Otherwise the exporter wrote a white COLOR_0 and the mask as COLOR_1.
    colours = mesh.color_attributes.new("Color", "FLOAT_COLOR", "CORNER")
    for item in colours.data:
        item.color = (0.25, 0.0, 0.0, 0.0)
    mesh.color_attributes.active_color_name = ""
    assert not mesh.color_attributes.active_color_name, "the case of the sources: no active attribute"
    assert bpy.ops.dyingstar.export_model() == {"FINISHED"}
    attributes = _glb_json(target)["meshes"][0]["primitives"][0]["attributes"]
    assert "COLOR_0" in attributes and "COLOR_1" not in attributes, "the mask is COLOR_0, alone: %s" % attributes
    assert mesh.color_attributes.active_color_name == "Color", "made active for the export"
    # A material made by hand in Godot (godot: handmade: a shader, triplanar mapping...) is only previewed in
    # Blender: publishing it from here is refused, its manifest left alone, and Godot keeps the real one.
    import dyingstar_material_library.exporter as material_exporter  # noqa: E402
    handmade = pathlib.Path(_export.materials_dir, "mat_metal_handmade")
    handmade.mkdir(parents=True, exist_ok=True)
    (handmade / "material.json").write_text(json.dumps({"id": "mat_metal_handmade", "godot": "handmade"}))
    try:
        material_exporter.export("mat_metal_handmade", {}, {"albedo_color": (0.5, 0.5, 0.5)},
                                 pathlib.Path(_export.materials_dir))
        raise AssertionError("a material made in Godot is never published from Blender")
    except material_exporter.ExportError as error:
        assert "made in Godot" in str(error), error
    assert json.loads((handmade / "material.json").read_text())["godot"] == "handmade", "its manifest is left alone"

    # 14a. The folder offered is guessed from the game's models and their sources: a model of that name is where
    # it is, a new one goes with the models and sources of its category prefix; nothing to go by, the last folder
    # chosen. The drafts tell nothing: _wip/ is not where a model belongs.
    tree, drawers = pathlib.Path(scratch, "tree"), pathlib.Path(scratch, "tree_sources")
    for top, relative in ((tree, "assets/_universe/vehicles/ground/truck_flatbed.glb"),
                          (tree, "assets/_universe/vehicles/ground/truck_cab.glb"),
                          (drawers, "_universe/vehicles/ground/truck_cab.blend"),
                          (drawers, "_universe/structures/buildings/silo_a.blend"),
                          (drawers, "_wip/trucks/truck_test.blend"), (drawers, "_wip/trucks/truck_idea.blend"),
                          (drawers, "_wip/trucks/truck_other.blend"),
                          (tree, "assets/_universe/props/containers/container_lg.glb")):
        (top / relative).parent.mkdir(parents=True, exist_ok=True)
        (top / relative).write_bytes(b"")
    ground = drawers / "_universe" / "vehicles" / "ground"
    assert model_export.folder_for("truck_tanker", tree, drawers) == ground, "with the trucks, not with the drafts"
    assert model_export.folder_for("truck_test", tree, drawers) == ground, "a draft of that name places nothing"
    assert model_export.folder_for("truck_cab", tree, drawers) == ground, "a model already there"
    assert model_export.folder_for("silo_b", tree, drawers) == drawers / "_universe" / "structures" / "buildings"
    assert model_export.folder_for("container_sm", tree, drawers) == drawers / "_universe" / "props" / "containers"
    assert model_export.folder_for("cube", tree, drawers) is None and model_export.folder_for("ship_a", tree, drawers) is None
    assert model_export._last_folder == source.parent, "the next model nothing places is offered beside this one"

    # 15. Open in the TurnTable leaves a request for the Godot editor, and starts one when nobody took it.
    started = []
    bridge.launch_editor = lambda at: started.append(at) or pathlib.Path("Godot_fake")
    bridge.wait_taken = lambda request: False
    assert bpy.ops.dyingstar.open_in_turntable() == {"FINISHED"}
    request = bridge.request_path(project)
    assert json.loads(request.read_text(encoding="utf-8")) == {"path": "res://assets/props/crate/crate.glb"}
    assert started == [project], "no editor took the request: one is started on the project"
    bridge.wait_taken = lambda request: request.unlink() is None
    assert bpy.ops.dyingstar.open_in_turntable() == {"FINISHED"}
    assert started == [project] and not request.exists(), "an open editor took it: none is started"

    # 16. The editor that is started: the newest .NET build in a Godot folder beside the repository, windowed.
    names = ("Godot_v4.6.1-stable_mono_win64", "Godot_v4.7.2-stable_mono_win64")
    for folder in names:
        os.makedirs(os.path.join(scratch, "Godot", folder))
        for suffix in (".exe", "_console.exe"):
            pathlib.Path(scratch, "Godot", folder, folder + suffix).write_bytes(b"")
    assert bridge.detect_editor(project).name == "Godot_v4.7.2-stable_mono_win64.exe", bridge.detect_editor(project)
    assert bridge.detect_editor(project / "assets") is None, "and none where no Godot folder is"

    # 18. DyingStar Visual Settings: the game's look and field of view, read from its files, and the artist's own
    # settings back when switched off.
    import math  # noqa: E402
    import dyingstar_material_library.visual_settings as visual  # noqa: E402
    look = project / "scenes" / "common" / "game_look.gd"
    look.parent.mkdir(parents=True)
    look.write_text("@tool\nextends RefCounted\nconst LOOK_EXPOSURE := 1.45\n", encoding="utf-8")
    player = project / "scenes" / "player" / "player.tscn"
    player.parent.mkdir(parents=True)
    player.write_text('[node name="Camera3D" type="Camera3D"]\nfov = 100.0\n', encoding="utf-8")
    assert visual.read_game(project) == {"exposure": 1.45, "fov": 100.0}, "the player camera's, with no default"
    settings = project / "scenes" / "globals" / "settings_manager.gd"
    settings.parent.mkdir(parents=True)
    settings.write_text("const DEFAULT_FOV : float = 75.0\n", encoding="utf-8")
    assert visual.read_game(project)["fov"] == 75.0, "the settings' default first"
    assert abs(visual.view_lens(75.0, 100, 100) - 36.0 / math.tan(math.radians(37.5))) < 1e-6
    assert visual.view_lens(75.0, 200, 100) < visual.view_lens(75.0, 100, 100), "a wide view, a shorter lens"
    scene = bpy.context.scene
    camera_data = bpy.data.cameras.new("cam")
    scene.camera = bpy.data.objects.new("cam", camera_data)
    scene.collection.objects.link(scene.camera)
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.3
    camera_data.lens = 35.0
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"} and visual.is_on(scene)
    assert scene.view_settings.view_transform == "AgX"
    assert abs(scene.view_settings.exposure - math.log2(1.45)) < 1e-4, scene.view_settings.exposure
    assert camera_data.sensor_fit == "VERTICAL" and abs(math.degrees(camera_data.angle_y) - 75.0) < 1e-3
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"} and not visual.is_on(scene)
    assert scene.view_settings.view_transform == "Standard" and abs(scene.view_settings.exposure - 0.3) < 1e-6
    assert abs(camera_data.lens - 35.0) < 1e-4 and camera_data.sensor_fit == "AUTO", "the artist's camera is back"

    # 18a. With the TurnTable's light left in .godot/, the scene is lit by its sky and its sun, and gets its own
    # world back when switched off.
    folder = project.joinpath(*visual.LIGHT_SUBPATH)
    folder.mkdir(parents=True)
    panorama = bpy.data.images.new("sky", 64, 32, float_buffer=True)
    panorama.filepath_raw = str(folder / "sky.exr")
    panorama.file_format = "OPEN_EXR"
    panorama.save()
    (folder / "light.json").write_text(json.dumps({
        "planet": "tarsis_3", "elevation_deg": 35.0, "azimuth_deg": 130.0,
        "sun": {"to_star": [0.0, 0.6, -0.8], "color_linear": [1.0, 0.9, 0.8], "energy": 1.8,
                "angular_diameter_deg": 0.5},
        "sky": {"file": "sky.exr", "energy": 1.0, "axes": "godot_panorama"}}), encoding="utf-8")
    own_world = bpy.data.worlds.new("own")
    scene.world = own_world
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"}
    assert scene.world.name == "DyingStar Sky", scene.world.name
    sun = bpy.data.objects["DyingStar Sun"]
    assert abs(sun.data.energy - math.pi * 1.8) < 1e-4, sun.data.energy
    bpy.context.view_layer.update()
    pointing = sun.matrix_world.to_quaternion() @ visual.Vector((0.0, 0.0, 1.0))
    assert (pointing - visual.Vector((0.0, 0.8, 0.6))).length < 1e-4, "its +Z at the star, in Blender's axes"
    assert visual.blender_axes([0.0, 1.0, 0.0]) == visual.Vector((0.0, 0.0, 1.0)), "Godot's up is Blender's"
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"}
    assert scene.world == own_world and "DyingStar Sun" not in bpy.data.objects, "the scene's own light is back"

    # 18b. The views can be drawn with Cycles: applied at once when on, the artist's engine back when off, the
    # choice kept with the scene.
    scene.render.engine = "BLENDER_WORKBENCH"
    assert visual.engine(scene) == visual.EEVEE, "EEVEE unless chosen otherwise"
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"}
    assert scene.render.engine in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"), scene.render.engine
    assert bpy.ops.dyingstar.set_visual_engine(engine="CYCLES") == {"FINISHED"}
    assert scene.render.engine == "CYCLES" and visual.engine(scene) == visual.CYCLES
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"}
    assert scene.render.engine == "BLENDER_WORKBENCH", "the artist's engine is back"
    assert visual.engine(scene) == visual.CYCLES, "and the choice is kept for the next time"
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"} and scene.render.engine == "CYCLES"
    assert bpy.ops.dyingstar.toggle_visual_settings() == {"FINISHED"}

    # 17. Open the Asset Browser declares the repository's library when it is not, once, found by its folder.
    import dyingstar_material_library.library_builder as library_builder  # noqa: E402
    libraries = bpy.context.preferences.filepaths.asset_libraries
    count = len(libraries)
    assert library_builder.declared_library() is None, "not declared yet in a factory Blender"
    assert library_builder.declare_library() == "DyingStar Materials"
    assert len(libraries) == count + 1 and library_builder.declared_library() == "DyingStar Materials"
    libraries[-1].name = "my materials"
    assert library_builder.declare_library() == "my materials", "found by its folder, whatever its name"
    assert len(libraries) == count + 1, "and declared once"

    # 20. The author is a credit line of the project, made from the fields of its kind (as the TurnTable's credit
    # window writes it), read back from a manifest; the licence is CC0 and nothing else.
    import dyingstar_material_library.credit as credit  # noqa: E402
    meta = bpy.data.materials.new("mat_metal_credited").dyingstar
    meta.author_kind = credit.MEMBER
    meta.author_pseudo = "Kankan"
    meta.author_discord_id = "123456789012345678"
    assert meta.author == "Discord - Kankan - 123456789012345678" and credit.problem(meta.author) == ""
    meta.author_discord_id = "kankan#12"
    assert "long number" in credit.problem(meta.author), credit.problem(meta.author)
    meta.author_kind = credit.SOURCE
    meta.author_site, meta.author_name, meta.author_url = "ambientCG", "Lennart", "https://ambientcg.com/a/Metal029"
    assert meta.author == "ambientCG - Lennart - https://ambientcg.com/a/Metal029 - CC0 1.0", meta.author
    assert credit.problem(meta.author) == ""
    assert "CC0 1.0" in credit.problem("Poly Haven - Rob - https://polyhaven.com/a/x - CC BY 4.0")
    meta.set_author_line("Discord - Moye - 987654321098765432")
    assert (meta.author_kind, meta.author_pseudo, meta.author_discord_id) == (credit.MEMBER, "Moye", "987654321098765432")
    meta.set_author_line("AmbientCG")
    assert meta.author_kind == credit.AS_WRITTEN and meta.author == "AmbientCG", "an old bare name, shown to fix"
    assert "none of the credit forms" in credit.problem("AmbientCG")
    import dyingstar_material_library.properties as props  # noqa: E402
    assert [item[0] for item in props.LICENSE_ITEMS] == ["CC0-1.0"] and meta.license == "CC0-1.0"

    # 21. Preview in TurnTable asks Godot for the material's resource, shown on the preview bust.
    assert bridge.wait_taken.__name__ == "<lambda>", "the bridge is still the test's"
    sent_paths = []
    real_show = bridge.show_in_turntable
    bridge.show_in_turntable = lambda at, path: sent_paths.append(path) or "shown"
    assert bpy.ops.dyingstar.preview_material_in_turntable(material_name="mat_metal_plain_grey") == {"FINISHED"}
    assert sent_paths == ["res://assets/_universe/_shared/materials/mat_metal_plain_grey/mat_metal_plain_grey.tres"]
    try:
        bpy.ops.dyingstar.preview_material_in_turntable(material_name="mat_metal_not_there")
        raise AssertionError("a material in no library and not active is refused")
    except RuntimeError as error:
        assert "Add to Library first" in str(error), error
    bridge.show_in_turntable = real_show

    # 23. Library state: what Add to Library publishes is remembered; a change of a node, its settings or its
    # metadata shows, moving a node on the canvas does not.
    import dyingstar_material_library.library_state as state_of  # noqa: E402
    probe = bpy.data.materials["mat_metal_plain_grey"]
    state_of.remember(probe)
    assert state_of.state(probe) == state_of.SAME
    node = next(n for n in probe.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfPrincipled")
    node.location.x += 300
    assert state_of.state(probe) == state_of.SAME, "moved on the canvas: the same material"
    node.inputs["Base Color"].default_value = (0.9, 0.1, 0.1, 1.0)
    assert state_of.state(probe) == state_of.CHANGED and probe in state_of.changed_materials()
    node.inputs["Base Color"].default_value = (0.2, 0.2, 0.2, 1.0)
    assert state_of.state(probe) == state_of.SAME, "put back: the same again"
    probe.dyingstar.notes = "changed"
    assert state_of.state(probe) == state_of.CHANGED, "its metadata counts"
    probe.dyingstar.notes = ""
    assert state_of.state(bpy.data.materials.new("mat_metal_never_added")) == state_of.NOT_ADDED

    # 24. Revert to Library: the library's version takes the changed copy's place, same name, same objects.
    import dyingstar_material_library.library_builder as builder_of  # noqa: E402
    library_file = pathlib.Path(builder_of.library_dir(), builder_of.LIBRARY_FILE)
    library_file.parent.mkdir(parents=True, exist_ok=True)
    bpy.data.libraries.write(str(library_file), {probe})
    holder = bpy.data.objects.new("holder", bpy.data.meshes.new("holder"))
    bpy.context.scene.collection.objects.link(holder)
    holder.data.materials.append(probe)
    node.inputs["Base Color"].default_value = (0.9, 0.1, 0.1, 1.0)
    assert state_of.state(probe) == state_of.CHANGED
    reverted = builder_of.revert(probe)
    assert reverted.name == "mat_metal_plain_grey" and holder.data.materials[0] == reverted
    principled_back = next(n for n in reverted.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfPrincipled")
    assert abs(principled_back.inputs["Base Color"].default_value[0] - 0.2) < 1e-4, "the library's colour back"
    assert not [m for m in bpy.data.materials if m.name.startswith("mat_metal_plain_grey.")], "no copy left over"
    library_file.unlink()

    # 19. Send to Review: a branch materials/<id> from develop, holding the material's folder alone, made without
    # touching the artist's branch or index; refused while Godot has not built the material.
    import subprocess  # noqa: E402
    import dyingstar_material_library.review_branch as review  # noqa: E402

    def git(*args):
        return subprocess.run(["git", *args], cwd=project, capture_output=True, text=True, check=True).stdout.strip()

    git("init", "-q", "-b", "develop")
    git("config", "user.name", "tester")
    git("config", "user.email", "tester@example.com")
    git("add", "-A")
    git("commit", "-q", "-m", "start")
    git("update-ref", "refs/remotes/origin/develop", "HEAD")
    head = git("rev-parse", "HEAD")
    (project / "unrelated.txt").write_text("staged by the artist", encoding="utf-8")
    git("add", "unrelated.txt")
    sent = "mat_metal_plain_grey"
    folder = pathlib.Path(_export.materials_dir, sent)
    (folder / "material.json").write_text((folder / "material.json").read_text(encoding="utf-8") + "\n",
                                          encoding="utf-8")
    try:
        review.prepare(project, folder, fetch=False)
        raise AssertionError("a material Godot has not built is not sent")
    except review.ReviewError as error:
        assert "Godot has not built" in str(error), error
    import time  # noqa: E402
    time.sleep(1.1)
    (folder / (sent + ".tres")).write_text("[gd_resource]\n", encoding="utf-8")
    for picture in folder.iterdir():
        if picture.suffix in (".png", ".jpg"):
            picture.with_name(picture.name + ".import").write_text("[remap]\n", encoding="utf-8")
    prepared = review.prepare(project, folder, fetch=False)
    assert prepared.branch == "materials/" + sent and not prepared.updated
    assert prepared.files and all(f.startswith(f"assets/_universe/_shared/materials/{sent}/") for f in prepared.files),         prepared.files
    assert git("rev-parse", "HEAD") == head and git("branch", "--show-current") == "develop", "the artist's branch"
    assert git("diff", "--cached", "--name-only") == "unrelated.txt", "and what they had staged, untouched"
    assert git("log", "-1", "--format=%s", prepared.branch).startswith("feat(materials): update " + sent)
    try:
        review.prepare(project, folder, fetch=False)
        raise AssertionError("sent twice as it is")
    except review.ReviewError as error:
        assert "nothing new to send" in str(error), error
    assert bpy.ops.dyingstar.send_material_to_review.poll()
    # Send to Review has something to send only for a folder that differs from the repository's commit.
    review.forget_states()
    assert review.changed_files(project, folder), "changed since the commit: something to send"
    library_dir = pathlib.Path(_export.materials_dir)
    assert sent in review.unshared_materials(project, library_dir), "listed under To Send to Review"
    git("add", "-A")
    git("commit", "-q", "-m", "shared")
    review.forget_states()
    assert review.changed_files(project, folder) == [], "committed as it is: nothing to send"
    assert sent not in review.unshared_materials(project, library_dir), "and no longer listed"

    # 22. Long actions run in steps (progress.py); without a window they run at once, waits included. Send to Review
    # asks Godot to build a material only when it is not built yet.
    import dyingstar_material_library.progress as progress  # noqa: E402
    import dyingstar_material_library.operators as ops  # noqa: E402
    ticks = []
    said = progress.run("probe", [
        ("first", lambda: "one"),
        ("wait", lambda: (lambda: ticks.append(1) or len(ticks) >= 3)),
        ("last", lambda: "two"),
    ])
    assert said == ["one", "two"] and len(ticks) == 3 and not progress.busy(), (said, ticks)
    labels = [label for label, _ in ops._review_steps(project, folder)]
    assert labels == ["Preparing the review branch", "Sending to GitHub", "Opening the pull request page"], labels
    assert "write to the DyingStar repository" in review.push_failure("remote: Permission to x denied to bob. 403")
    assert "connection" in review.push_failure("fatal: unable to access 'https://github.com/': Could not resolve host")
    (folder / (sent + ".tres")).unlink()
    labels = [label for label, _ in ops._review_steps(project, folder)]
    assert labels[0] == "Waiting for Godot" and labels[-4] == f"Godot is building {sent}", labels
    assert hasattr(bpy.types, "DYINGSTAR_OT_refresh_asset_browser") and bpy.ops.dyingstar.refresh_asset_browser.poll()

    assert addon_utils.disable(ADDON) is None
    assert not hasattr(bpy.types, "DYINGSTAR_MT_main"), "the menu leaves with the add-on"
    if top_bar is not None:
        assert menus._draw_in_top_bar not in top_bar.draw._draw_funcs

    print("ADDON TEST OK (%s)" % scratch)


if __name__ == "__main__":
    try:
        main()
    except Exception:  # noqa: BLE001 - every failure is a failed test
        traceback.print_exc()
        sys.exit(1)
    sys.exit(0)
