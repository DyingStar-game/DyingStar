# Faces learnt from real heads

A random face used to be put together: a nose drawn here, a mouth there, a jaw from somewhere else, each likely and the whole
nobody. Here it is drawn whole. The shapes that make it are the mean of 256 real heads and the main ways they differ; the numbers
that move them are drawn together (`FacePopulation`), about the mean of an origin and a sex, with what age adds.

What leaves this folder for the game are means, principal directions and how they spread: `Head_Real_*` and `Head_Uneven_*` (how
lopsided a face is), `Eyes_Real_*`, `Age_Face_*` and `Age_Body` in the character's bank, and `face_population.json`. No face of
anyone, nor anything of the size of a detail. And what a smile does to them all, `Smile_Real_*` (below).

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
$PY outlines.py                                                # how far the cheekbones are from the people's own photos (below)
```

Last, a check: how our random faces are read beside FFHQ's thousands, both seen by the same detector.

```bash
# 7. The people drawn again (6.'s three commands), and 2,000 random ones drawn and read the same way.
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --random=200000:2000 --out=$W/random
$PY against_photos.py $W/random_shapes.json $W/random_drawn $W/people_drawn
```

It can also tell what to add to the means for that gap to close (`means.json`, which `population.py` takes). Until 2026-12-26 it was
added: but a detector does not read a photo and a drawing alike, and what it reads otherwise went into every face. The mean face of
somebody's sex, age and origin was then 1.77 mm from their scan (NoW's 20 people, `../face_survey/eval_now.py`); left as the 256
people have it, 1.69, and 1.65 with each sex's forehead (`keys.py`).

A capture is smoother than its person: its skin is where photos agree it is, and on a bare cheek they have little to agree on.
`outlines.py` measures it on the captured people's own photos: seen from three quarters by the same camera, the far cheek's edge is
further out than their heads' over the cheekbone, for women as for men and at every age, and hardly under it. 1.5 mm of travel close that
gap to within 0.2 mm. `population.py` gives the means it (`CHEEKS`), the features kept in place; people differ around them as the captures
say. The shade on FFHQ's photos (`../complexion/own_light.py cheeks`) says so too, but not by how much: it hardly changes with that travel.

Old women are few among them, six over 55: `base_shapes.py` carries on what the years do to the others, straight on. Women's faces
do not age so. Among 88 people of 26 to 90, they changed about twice as fast as men's, and up to three times as fast from 50 to 60
([Windhager and others 2019](https://doi.org/10.1002/ajpa.23878)); on these heads, 0.55 mm a decade for women and 0.76 for men, the
noise taken off (the slopes of two halves of the people, one against the other). `HumanMacros.WOMAN_TURN` adds 15 years of ageing to
the shape of a woman's face from 45 to 60.

`write_keys.py` writes its sliders whole each time, always last in the catalogue: a slider is known by its place there, and a
saved character must find its own again.

## Their smiles

The same people were photographed smiling. What a smile did to their heads is every smile of the game (`HumanBuilder.LIFE_SHAPES`):

```bash
$PY -I $SURVEY/ava/fetch.py ~/datasets/ava256/smiles --smiles --ids=256_ids.csv                    # their photos, smiling
godot --headless --path ../../.. res://tools/character/face_survey/dump_landmarks.tscn -- --list=<those photos> \
    --out=$HOME/datasets/ava256/landmarks_smiles.jsonl
$PY smile_keys.py choose                                                                           # lips shut, or on the teeth
$PY -I $SURVEY/ava/fetch.py ~/datasets/ava256/smiles --smile-meshes=$W/smiles.json --ids=256_ids.csv    # those heads, in 3D
$PY smile_keys.py learn $W/smile_sheets                                                            # then pack and import as in 5.
```

A smile with the lips shut (219 people) brings the mouth's corners 4.5 mm out, 8.5 up and 7.2 back, round the teeth; one on the teeth
(128) 5.3, 6.5 and 10.8. The game's, made by hand, went out and up along the front of the face: a mouth too wide, which aged a young
one. A smile has its age: of 18 to 27, its corners go 5.1 mm out and 8.1 up, past 48 4.0 and 10.2, and the cheeks 4.7 then 6.4, three times
what chance would make of as many people. A man's and a woman's are about 1 mm apart. `Order.smile_of` tells the builder both.

No fold is in the keys, everybody's is elsewhere: `../skin_detail/make_skin_detail.py` draws the one from the nose to the mouth, as dark, as
wide and of the colour that photos have it (`../face_survey/fold_measure.py`). Nor is anyone's as strong on both sides: the unevenness of
their lifts is 0.11 of the lift (one deviation), `CharacterAppearance.lopsided`'s measure.

## The photo reader

A face is made from a photo by laying our head's landmarks on the photo's (`FaceFromPhoto`), moved along the directions these
people differ in (`FacePopulation`). Once the heads change, so do the places the detector sees them at, which are read again on
random people of ours, hair and clothes on:

```bash
# 8. Where the landmarks lie on our heads, and how surely (S: a folder of its own; people.json, looks.json, shapes.json: looks.tscn's).
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --random=<seed>:300 --out=$S/marks
godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=$S/marks_looks.json --front --rise=5 --size=512 \
    --poses --out=$S/marks_drawn
$PY $SURVEY/landmarks.py $TASK $S/marks_drawn/lm.npz $S/marks_drawn
$PY reader_marks.py $S/marks_shapes.json $S/marks_drawn <the last corr.npz> $S/corr.npz

# 9. How the detector errs on photos: the 256 people's own, front and aside, read as the game reads one, against their heads
#    (people_looks.json, people_marks.f32, people_shapes.json: looks.tscn's for people.json).
godot --headless --path ../../.. res://tools/character/face_survey/dump_landmarks.tscn -- --list=<their photos> --out=$S/photos.jsonl
$PY misread.py $S/people $S/photos.jsonl $S/corr.npz $S/misread.npz
godot --headless --path ../../.. res://tools/character/face_survey/pack_face_fit.tscn -- --npz=$S/corr.npz --misread=$S/misread.npz
```

A landmark is not off by itself: a whole brow, a jaw's edge or a cheek is read a few millimetres away, and more so on an unusual
face, which the detector draws back to a usual one. What it does to everybody, the 40 ways it errs from a photo to the next and what is
left of each landmark are told apart (`misread.py`), and `FaceFit` looks for the likeliest person and errors together. The same was
learnt of our own drawings, to put a character right by how it is read once drawn: each time took the faces further from the scans
(1.46 mm as first made, then 1.51, 1.62, 1.71), so a photo is asked once, and only brows, lids and hair are put right (`PhotoMirror`).

## What it reaches

- The 61 keys make these 256 people within 1.36 mm (rms over the face); their measures keep 0.96 of their spread.
- Drawn in 3D, random faces' measures vary 1.03 times as real heads' (median) and their correlations are 0.044 from real ones'
  (`population.py`).
- On scans of people who are not among these (NoW's 20), the mean face of their sex, age and origin is 1.64 mm away; they judge, nothing is
  taken from them.
- Read on pictures (`against_photos.py`), faces drawn vary 0.87 times as the photos': the 256 people themselves, once drawn, vary
  0.94 times as their own photos, a detector finding drawn eyes and lips more alike than photographed ones.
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
