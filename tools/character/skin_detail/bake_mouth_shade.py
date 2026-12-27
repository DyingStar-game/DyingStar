"""The inside of the mouth's own shade, baked: how much of the light outside each tooth, the gums and the tongue get
through the lips of an open mouth. The engine's shadows are too coarse to fall inside a mouth: without it the molars are
lit as the front teeth are, and the throat as the tip of the tongue -- a toy's mouth.

    blender --background --python tools/character/skin_detail/bake_mouth_shade.py -- build/character/vitruvian_raw.npz \
        build/character/human_bank.npz .

Run by Blender (Cycles bakes it), on the Vitruvian's head -- its faces from the raw export, its points and what opens its mouth from
the bank --, twice: laughing (LAUGHING), and gaping (GAPING), where the tongue shows and the lower teeth come out from behind the upper
ones. Only the mouth's UV square is written:

  assets/_universe/characters/human/skin/skin_detail_mouth_shade.webp   red = laughing, green = open otherwise: 1 = as lit as the face, 0 = dark;
        CharacterMaterials' "Mouth" dims the lights and the sky by it (human_mouth.gdshader).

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
# The bank's keys that open the mouth baked, and their weights: a laugh's and a surprise's (FaceLife.EXPRESSIONS, by
# HumanBuilder.LIFE_SHAPES). A smile goes round the teeth: what its two ends show is the inside of the cheeks, and dark.
LAUGHING = {"Smile_Real_Teeth_Left": 1.1, "Smile_Real_Teeth_Right": 1.1, "FACS_aa_02": 0.15, "FACS_Lips_Dn_Raised": 0.12}
GAPING = {"FACS_aa_02": 0.65, "FACS_Lips_Dn_Raised": 0.52}
LIT = 0.65
BENT = 0.6
ZONE = "Mouth"


def opened(bank, keys):
    """The bank's points with the mouth open."""
    verts = bank["base"].astype(np.float64)
    names = [str(n) for n in bank["target_names"]]
    for name, weight in keys.items():
        t = names.index(name)
        start, count, sparse = (int(bank[of][t]) for of in ("target_delta_start", "target_count", "target_sparse_start"))
        those = slice(None) if bank["target_dense"][t] else bank["sparse_index"][sparse:sparse + count].astype(np.int64)
        verts[those] += bank["delta"][start:start + 3 * count].reshape(-1, 3) * float(bank["target_scale"][t]) * weight
    return verts


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    raw = np.load(args[0], allow_pickle=True)
    with np.load(args[1], allow_pickle=True) as kept:
        bank = {name: kept[name] for name in ("base", "target_names", "target_delta_start", "target_count", "target_sparse_start",
                                              "target_dense", "target_scale", "sparse_index", "delta")}
    root = args[2] if len(args) > 2 else "."
    bpy.ops.wm.read_factory_settings(use_empty=True)
    quads = raw["quads"]
    mesh = bpy.data.meshes.new("body")
    mesh.from_pydata(bank["base"].tolist(), [], quads.tolist())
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

    seen = np.zeros((SIZE, SIZE, 3))
    for way, keys in enumerate((LAUGHING, GAPING)):
        mesh.vertices.foreach_set("co", opened(bank, keys).reshape(-1).astype(np.float32))
        mesh.update()
        mesh.update_tag()
        bpy.context.view_layer.update()
        bpy.ops.object.bake(type="AO")
        pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
        target.pixels.foreach_get(pixels)
        seen[..., way] = pixels.reshape(SIZE, SIZE, 4)[::-1, :, 0]  # Blender's rows run up the image
    seen[..., 1] = seen.max(2)  # (teeth bared without a smile are lit as a laugh's)
    shade = np.clip(seen / LIT, 0.0, 1.0) ** BENT
    from PIL import Image
    Image.fromarray((shade * 255.0 + 0.5).astype(np.uint8), "RGB").save(os.path.join(root, OUT_REL), lossless=True)
    print("baked", os.path.join(root, OUT_REL), "sky seen", np.percentile(seen[..., :2], [50, 75, 95], (0, 1)).T.round(3).tolist())


if __name__ == "__main__":
    main()
