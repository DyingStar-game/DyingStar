# Character bank (Vitruvian Project -> game)

Builds `assets/_universe/characters/human/human_bank.res`, the skin textures and
`human_catalogue.json`: what the game bakes a body from at runtime (HumanBuilder), from the Vitruvian
Project human by Hopefullyidont1 (CC0; its mesh is Antonia by Olaf Delgado-Friedrichs, CC0).

Source: `VitruvianProject142Pack.blend` (not in the repository, 760 MB): 37 436 vertices, all quads, an
A pose, material zones with their own UVs and 4K maps, 251 shape keys (morphology, gender, origins, age,
FACS face units, phonemes, emotions), eyebrow and eyelash strands.

## Regenerate

```bash
B=build/character   # git-ignored
# 1. mesh, shape keys, weights, rig, strands -- and the textures, raw
blender -b VitruvianProject142Pack.blend --python tools/character/vitruvian/export_vitruvian.py -- $PWD/$B/vitruvian_raw.npz
blender -b VitruvianProject142Pack.blend --python tools/character/vitruvian/dump_textures.py -- $PWD/$B/vitruvian_tex
python3 tools/character/vitruvian/convert_textures.py $B/vitruvian_tex .
# 2. the bank, then the outfits re-fitted on it (needs MPFB's data: tools/character/human_bank)
python3 tools/character/vitruvian/build_vitruvian_bank.py $B/vitruvian_raw.npz $B/human_bank.npz .
python3 tools/character/vitruvian/refit_outfits.py $B/human_bank.npz . --import assets/_universe/characters/humanoids/man_ddurieux.glb.import
python3 tools/character/vitruvian/make_slider_labels.py .
# 2b. hair, eyebrows, eyelashes: generated (tools/character/hair_groom), after the outfits
python3 tools/character/hair_groom/make_textures.py .
python3 tools/character/hair_groom/groom.py $B/human_bank.npz $B/vitruvian_raw.npz .
# 2d. the outfits out of the bank, into garment files (one per piece: tools/character/garments/README.md)
python3 tools/character/garments/convert_bank_outfits.py $B/human_bank.npz . --strip
python3 tools/character/garments/garment_labels.py .
# 2c. real faces' identity directions from FLAME 2023 Open (tools/character/flame/README.md)
# 3. import the textures, then pack
godot --headless --editor --path . --quit
godot --headless --path . res://tools/character/human_bank/pack_human_bank.tscn -- \
    --npz=$PWD/$B/human_bank.npz --textures=$PWD/$B/textures.json
```

A NEW texture is imported by Godot with its defaults (lossless, no mipmaps): set it to VRAM compressed
with mipmaps (`compress/mode=2`, `mipmaps/generate=true`, `detect_3d/compress_to=0`,
`compress/normal_map=1` for `*_normal`), as the existing `.import` files are.

The catalogue (sliders, origins, asset choices) is **append-only**: an appearance's replicated string
(CharacterAppearance) stores positions in it. The tools that write it stop when an entry would move or go
(`human_bank/catalogue_guard.py`; `DS_CATALOGUE_REORDER=1` overrides, then a CharacterMigrations step must follow),
and `test/unit/test_catalogue_order.gd` checks it against `test/data/character/catalogue_order.json`, where what
is appended to the catalogue is appended too.

## What the game does with it

- **Pose.** Vitruvian rests in an A pose; the game skeleton (53 humanoid bones) and its animation library
  rest in a T pose. The mesh stays as modelled: each bone's skin bind carries its turn from the A
  direction to the template's (`HumanBuilder._pose_skeleton`, `bone_aim`). No re-retargeting.
- **Joints** are affine combinations of the 48 mesh vertices around them (exact on the neutral body), so
  they follow every shape; Rigify's deform bones are merged onto the 53.
- **Zones.** One mesh surface per material zone (Face, Torso, Arms, Legs, Iris, Pupil, Sclera_Cornea,
  Mouth, Tearline), normals computed over the whole welded body.
- **Skin.** One set of maps for everyone: a light and a dark colour mixed by the person's skin tone, a
  normal map from the sculpt's height, roughness, and old-age wrinkles faded in with age. The sculpt is of a
  grown man: on the upper lids `convert_textures.py` keeps its fine grain and drops its folds (`without_lid_folds`),
  which every young woman wore too; the lids' own fold is drawn by age (`../skin_detail/make_face_lines.py`). His finest
  grain is softened too (`softer_grain`), but on the nose and the lips: every cheek of twenty had the pores of one of sixty.
  A crease of his, from the left corner of the mouth to the chin, is taken off with the right one's skin (`without_mouth_crease`).
  `--only=face_height` makes that one map again.
- **Hollows.** The model has no nostrils (they end a few millimetres in, as light as the skin round them) and the corners of
  its mouth are smooth: `hollows.py` paints both, in the face's two colours (`convert_textures.py`,
  `--only=face_light,face_dark`) and in its shade (`../skin_detail/bake_face_ao.py`). A nose without them is one heavy block.
- **The eyes' edges.** The painted lids are one orange, with a large red corner by the nose and nothing at all where the lids meet by
  the temple. `eye_edges.py` puts in the two colours what FFHQ's bare-eyed photos have there and our heads lack
  (`eye_edges.npz`, made by `../face_survey/eye_field.py correct`: a mean over 900 faces, nobody's). Within 3 mm of the lids'
  edges ours were 0.32 (women) and 0.23 (men) off the photos', in the logarithm of the light; now 0.22 and 0.14, the rest being the
  creator's light. His upper lids, once orange, were left a grey green, which on a man with wide lids passed for a slate eye shadow:
  they take the hue of the skin round them, as photos' bare lids have it to 0.03 (`lid_hued`; `LID_OVER_SKIN` takes off the red the
  game's shade adds by itself: set it on heads as drawn). The white of the eye, the flesh of its corner and what a made-up eye wears
  are the shaders'
  (`human_eye.gdshader`, `human_skin_detail.gdshaderinc`).
- **Outfits.** Worn as garments now, each its own file (`tools/character/garments`); MakeHuman's six outfits came
  from here, re-fitted (`refit_outfits.py`) then turned into garments (`convert_bank_outfits.py`): the bones carry each garment from a MakeHuman
  body to the Vitruvian one, about the centre of each bone's flesh and alike across its pieces (a top stays
  over the waistband); the old skin, so carried, is registered onto the new one and takes the garment along
  (MakeHuman's bust sat 4 cm higher); the clearance it had over the skin is restored, the garment is ironed
  (no folds, edges kept, nothing through the skin), and it is bound to the new body. 6 of 7 kept (the sport top ends above the Vitruvian bust line).

- **Head and face.** The head is a mesh of its own; seen close up it is baked again with 17 blend shapes
  summed from the FACS keys (`HumanBuilder.LIFE_SHAPES`), which `FaceLife` drives.
- **Hair.** Generated by `tools/character/hair_groom/groom.py` (styles are the `STYLES` table: add one at
  the END, the catalogue is append-only). A style is a shell over the scalp plus guide strands grown on it;
  the game makes the hairs around the guides once per style (`HairStrands`: thousands of strips a fraction
  of a millimetre wide, turned to the camera by `human_hair_strands.gdshader`), as one unskinned mesh on
  the Head bone shared by everyone who wears the style, fitted to each head by a transform. Beards,
  eyebrows and eyelashes are hairs too, bound to the skin so they move with the face. The eyebrows' 12 styles
  follow the lines of the model's strand sets; how full they are along the brow, how high and which way their
  hairs lie are FFHQ's (the `BROW_*` tables). `groom.py ... --only=eyebrows,eyelashes` remakes those alone in a
  finished bank (then `pack_human_bank.tscn`); the photo reader's tables follow
  (`tools/character/face_survey/README.md`, point 5).
- **Origins.** The model's own origin keys barely move a face: `HumanMacros.ORIGIN_FEATURES` adds, per
  origin, the feature sliders that make its faces.

`test/character/human_preview.tscn -- --count=6 --outfit=0` shows bodies; `--face` the faces,
`--face --still --hair=1 --count=4` hair styles from the first on.
