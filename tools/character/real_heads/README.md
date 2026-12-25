# Faces learnt from real heads

A random face used to be put together: a nose drawn here, a mouth there, a jaw from somewhere else, each likely and the whole
nobody. Here it is drawn whole. The shapes that make it are the mean of 256 real heads and the main ways they differ; the numbers
that move them are drawn together (`FacePopulation`), about the mean of an origin and a sex, with what age adds.

What leaves this folder for the game are means, principal directions and how they spread: `Head_Real_*` and `Head_Uneven_*` (how
lopsided a face is), `Eyes_Real_*`, `Age_Face_*` and `Age_Body` in the character's bank, and `face_population.json`. No face of
anyone, nor anything of the size of a detail.

## What it is learnt from

- **Ava-256** (Meta, CC BY-NC 4.0, https://github.com/facebookresearch/ava-256): 256 people, a tracked mesh of each and photos all
  round. `../face_survey/ava/fetch.py` takes the little that is needed. They tell the shapes, and how they go together.
- **FFHQ** (CC BY-NC-SA 4.0) and FairFace's reading of it (CC BY 4.0; `../face_survey/README.md`, `ethnicity.py`): thousands of
  adults facing the camera. They tell the mean of each origin and sex, of which 256 people are too few.

Photos, captures and all that is measured on somebody stay in a folder of their own (`REAL_HEADS`, `~/datasets/ava256/real_heads`
otherwise), never in the repository.

## Steps

`PY` is the MediaPipe venv's python, `W` that folder, `SURVEY=../face_survey`, `TASK=~/datasets/ffhq/face_landmarker.task`. Each
script says at its top what it reads and writes.

```bash
cd tools/character/real_heads
# 1. The photos of the 256 people read, and their heads laid on one another. who.tsv says who they are (ava_heads.py's
#    doc: ethnicity.py on the same photos, the beards by eye).
ls ~/datasets/ava256/data/*/*_front.png > $W/fronts.txt
$PY $SURVEY/landmarks.py $TASK $W/photos.npz $W/fronts.txt
$PY ava_heads.py $W/photos.npz $W/who.tsv
# 2. Our head laid on their mean, then each of them told in our own vertices.
$PY lay.py
# 3. The body the game gives their sex, age and origins, no slider moved.
$PY people.py
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --spec=$W/plain.json --out=$W/plain
# 4. What every face shares and real ones correct (eyes, ageing); then what separates each person from their plain body.
$PY base_shapes.py
$PY targets.py
# 5. The shape keys, how people spread along them, and both into the game.
$PY keys.py targets.npz && $PY population.py && $PY write_keys.py
godot --headless --path ../../.. res://tools/character/human_bank/pack_human_bank.tscn -- \
    --npz=$PWD/../../../build/character/human_bank.npz --textures=$PWD/../../../build/character/textures.json
godot --headless --path ../../.. --import
```

A capture tells a face's surface, not what is drawn on it: lids, corners of the eyes and lips' edges slid by 1 to 2 mm. So these
people are drawn by the game and read as their photos are, and their features set where the photos show them:

```bash
# 6. (people.json: keys.py's)
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --spec=$W/people.json --out=$W/people
godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=$W/people_looks.json --bare --front \
    --rise=5 --size=512 --poses --out=$W/people_drawn
$PY $SURVEY/landmarks.py $TASK $W/people_drawn/lm.npz $W/people_drawn
$PY features.py $W/people_shapes.json $W/people_drawn
$PY keys.py && $PY population.py && $PY write_keys.py          # then pack and import as in 5.
```

Last, the means are set on FFHQ. What a detector adds to a drawing, and the height a photo is taken from, are read on the 256
people, drawn and photographed:

```bash
# 7. The people drawn again (6.'s three commands), and 2,000 random ones drawn and read the same way.
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --random=200000:2000 --out=$W/random
$PY against_photos.py $W/random_shapes.json $W/random_drawn $W/people_drawn $W/means_first.json
$PY population.py $W/means_first.json
#    Once more on faces drawn from these means: what is left is added to them.
$PY against_photos.py $W/random_shapes.json $W/random_drawn $W/people_drawn $W/means_more.json
$PY population.py $W/means_first.json $W/means_more.json
```

`write_keys.py` writes its sliders whole each time, always last in the catalogue: a slider is known by its place there, and a
saved character must find its own again.

## The photo reader

A face is made from a photo by laying our head's landmarks on the photo's (`FaceFromPhoto`). Once the heads change, so do the
places the detector sees them at, and the sliders that make a real head. Both are read again on random people of ours, hair and
clothes on, and on the 256 people's meshes:

```bash
# 8. Where the landmarks lie on our heads, and how surely (S: a folder of its own; people.json, looks.json, shapes.json: looks.tscn's).
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --random=<seed>:300 --out=$S/marks
godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=$S/marks_looks.json --front --rise=5 --size=512 \
    --poses --out=$S/marks_drawn
$PY $SURVEY/landmarks.py $TASK $S/marks_drawn/lm.npz $S/marks_drawn
$PY reader_marks.py $S/marks_shapes.json $S/marks_drawn <the last corr.npz> $S/corr.npz
#    The reader (../face_survey/README.md, 9.), on today's two bases.
godot --headless --path ../../.. res://tools/character/face_survey/eval_now.tscn -- --model --out=$S/bases
$PY $SURVEY/ava/ava_targets.py $S/bases <Ava-256's folder>/targets.json
$PY -I $SURVEY/ava/ava_learn.py $S/bases --export $S/reader.npz
godot --headless --path ../../.. res://tools/character/face_survey/pack_face_fit.tscn -- --npz=$S/corr.npz --reader=$S/reader.npz
#    Last, FaceFromPhoto.RENDER_LEAN: photo_pairs.tscn --list= on photos, both read by landmarks.py.
```

## What it reaches

- The 61 keys make these 256 people within 1.36 mm (rms over the face); their measures keep 0.96 of their spread.
- Drawn in 3D, random faces' measures vary 1.03 times as real heads' (median) and their correlations are 0.044 from real ones'
  (`population.py`).
- Read on pictures (`against_photos.py`, 2,000 random faces beside 3,857 photos), the mean of each origin and sex is 0.16 to
  0.31 deviations from the photos', from 0.47 to 0.79 before step 7 and 0.28 to 0.39 after its first round. Their measures vary
  0.87 times as the photos': the 256 people themselves, once drawn, vary 0.94 times as their own photos, a detector finding
  drawn eyes and lips more alike than photographed ones. The correlations are 0.17 apart, the detector's own share.
- A skull is not told by the captures, hair hides it: `skull.py` follows the face by an affine move and holds the length and
  breadth of each group's head to anthropometry's.

Nobody's likeness: `nearest.py` asks whether a random face comes nearer to somebody than two people come to each other. The
nearest of 2,000, then the nearest 1 % of them:

| distance to the nearest | of all | 1 % | half of them |
|---|---|---|---|
| a person to the nearest other of 256 (3D, mm) | 2.10 | 2.21 | 3.02 |
| a random face to the nearest of the 256 | 2.09 | 2.67 | 3.59 |
| two photos of one person (landmarks, % of a face) | 0.18 | 0.20 | 0.46 |
| a photo to the nearest other of 1,858 | 0.92 | 1.10 | 1.97 |
| a random face to the nearest photo | 1.03 | 1.42 | 2.20 |
