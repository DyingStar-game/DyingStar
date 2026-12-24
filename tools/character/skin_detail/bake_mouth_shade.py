"""The inside of the mouth's own shade, baked: how much of the light outside each tooth, the gums and the tongue get
through the lips of an open mouth. The engine's shadows are too coarse to fall inside a mouth: without it the molars are
lit as the front teeth are, and the throat as the tip of the tongue -- a toy's mouth.

    blender --background --python tools/character/skin_detail/bake_mouth_shade.py -- build/character/vitruvian_raw.npz .

Run by Blender (Cycles bakes it), on the raw Vitruvian export with its mouth opened (OPENED); only the mouth's UV square
is written:

  assets/_universe/characters/human/skin/skin_detail_mouth_shade.webp   grey, 1 = as lit as the face, 0 = dark;
        CharacterMaterials' "Mouth" dims the lights and the sky by it.

What a photo's mouth shows (260 laughs and 260 smiles of FFHQ, tools/character/face_survey): the front teeth 1.45 times as
bright as the skin, half of that at the canines and a tenth at the corners, the tongue about half as bright as the skin,
what is behind it a third. LIT is the share of the sky that counts as fully lit, BENT the exponent that lays the rest.
"""
import os
import sys

import bpy
import numpy as np

OUT_REL = "assets/_universe/characters/human/skin/skin_detail_mouth_shade.webp"
SIZE = 512
SAMPLES = 512
DISTANCE = 0.12  # m
# The shape keys of the open mouth baked, and their weights: a laugh's (FaceLife.EXPRESSIONS).
OPENED = {"FACS_Happy": 0.8, "FACS_Opened_GLOBAL_Left": 0.35, "FACS_Opened_GLOBAL_Right": 0.35, "FACS_aa_02": 0.3}
LIT = 0.65
BENT = 0.6
ZONE = "Mouth"


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    raw = np.load(args[0], allow_pickle=True)
    root = args[1] if len(args) > 1 else "."
    keys = [str(n) for n in raw["key_names"]]
    verts = raw["verts"].astype(np.float64)
    for name, weight in OPENED.items():
        k = keys.index(name)
        a, b = raw["key_ptr"][k], raw["key_ptr"][k + 1]
        verts[raw["key_index"][a:b]] += raw["key_delta"][a:b] * weight
    bpy.ops.wm.read_factory_settings(use_empty=True)
    quads = raw["quads"]
    mesh = bpy.data.meshes.new("body")
    mesh.from_pydata(verts.tolist(), [], quads.tolist())
    uv_layer = mesh.uv_layers.new(name="uv")
    uv_layer.data.foreach_set("uv", raw["quad_uv"].reshape(-1).astype(np.float32))
    body = bpy.data.objects.new("body", mesh)
    bpy.context.scene.collection.objects.link(body)
    names = [str(n) for n in raw["zone_names"]]
    target = None
    for name in names:
        material = bpy.data.materials.new(name)
        material.use_nodes = True
        node = material.node_tree.nodes.new("ShaderNodeTexImage")
        size = SIZE if name == ZONE else 8
        node.image = bpy.data.images.new("shade_" + name, size, size, alpha=False, float_buffer=True)
        material.node_tree.nodes.active = node
        mesh.materials.append(material)
        if name == ZONE:
            target = node.image
    mesh.polygons.foreach_set("material_index", raw["quad_zone"].astype(np.int32))
    mesh.polygons.foreach_set("use_smooth", np.ones(len(quads), dtype=bool))
    mesh.update()
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = SAMPLES
    scene.cycles.device = "CPU"
    if scene.world is None:
        scene.world = bpy.data.worlds.new("world")
    scene.world.light_settings.distance = DISTANCE
    scene.render.bake.margin = 8
    bpy.context.view_layer.objects.active = body
    body.select_set(True)
    bpy.ops.object.bake(type="AO")
    pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
    target.pixels.foreach_get(pixels)
    seen = pixels.reshape(SIZE, SIZE, 4)[::-1, :, 0].copy()  # Blender's rows run up the image
    shade = np.clip(seen / LIT, 0.0, 1.0) ** BENT
    from PIL import Image
    Image.fromarray((shade * 255.0 + 0.5).astype(np.uint8), "L").save(os.path.join(root, OUT_REL), lossless=True)
    print("baked", os.path.join(root, OUT_REL), "sky seen", np.percentile(seen, [5, 25, 50, 75, 95]).round(3))


if __name__ == "__main__":
    main()
