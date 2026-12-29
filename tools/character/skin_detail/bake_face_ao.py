"""The face's own shade, baked: how much of the sky each point of the neutral face sees (ambient occlusion) -- the
nostrils, the line between the lips, the lids' rims, the folds of the ears and of the nose's wings. The engine's
screen-space occlusion is optional and too coarse for a face; without it a face is lit as a ball is.

    blender --background --python tools/character/skin_detail/bake_face_ao.py -- build/character/vitruvian_raw.npz .

Run by Blender (Cycles bakes it), on the raw Vitruvian export: the whole body occludes (the eyes shade their
sockets, the teeth the mouth), only the face's UV square is written:

  assets/_universe/characters/human/skin/skin_detail_face_ao.webp   grey, 1 = open to the sky, 0 = shut in;
        human_skin.gdshader dims the ambient light by it, the lights a little, and the skin's shine.

Two bakes, multiplied: rays stopped at FOLD_DISTANCE (the folds, at full strength) and at FORM_DISTANCE (the eye
sockets, under the nose and the lower lip, behind the ears; FORM_SHARE of it) -- not further: the chin's shadow on
the neck is the lights' to cast. The neck's lower rim, tucked under the trunk's skin, is left open: it is shut in
on the model only. The nostrils and the corners of the mouth, which the model has none of, are shut in after
(vitruvian/hollows.py).
"""
import os
import sys

import numpy as np

sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "vitruvian"))
import hollows  # noqa: E402

OUT_REL = "assets/_universe/characters/human/skin/skin_detail_face_ao.webp"
SIZE = 1024
SAMPLES = 256
FOLD_DISTANCE = 0.03  # m
FORM_DISTANCE = 0.1
FORM_SHARE = 0.6
NECK_RIM_V = 0.93  # below this (v, down the image) the face's map is the neck's rim under the trunk
ZONE = "Face"


def write(grey, root):
    from PIL import Image  # Blender's Python may lack it: then save the raw array beside the output instead
    Image.fromarray((np.clip(grey, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8), "L").save(os.path.join(root, OUT_REL),
            lossless=True)
    print("baked", os.path.join(root, OUT_REL))


def main():
    import bpy
    args = sys.argv[sys.argv.index("--") + 1:]
    raw = np.load(args[0], allow_pickle=True)
    root = args[1] if len(args) > 1 else "."
    bpy.ops.wm.read_factory_settings(use_empty=True)
    verts = raw["verts"].astype(np.float64)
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
        node.image = bpy.data.images.new("ao_" + name, size, size, alpha=False, float_buffer=True)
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
    scene.render.bake.margin = 16
    bpy.context.view_layer.objects.active = body
    body.select_set(True)
    bakes = []
    for distance in (FOLD_DISTANCE, FORM_DISTANCE):
        scene.world.light_settings.distance = distance
        bpy.ops.object.bake(type="AO")
        pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
        target.pixels.foreach_get(pixels)
        bakes.append(pixels.reshape(SIZE, SIZE, 4)[::-1, :, 0].copy())  # Blender's rows run up the image
    grey = bakes[0] * (1.0 - FORM_SHARE * (1.0 - bakes[1]))
    grey[int(NECK_RIM_V * SIZE):] = 1.0
    write(hollows.shaded(grey), root)


if __name__ == "__main__":
    main()
