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

`PY` is the MediaPipe venv's python (with scipy), `W` that folder, `SURVEY=../face_survey`, `TASK=~/datasets/ffhq/face_landmarker.task`.
Each script says at its top what it reads and writes.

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
# 5. The shape keys, how people spread along them, the relief captures lack (below), and all of it into the game.
$PY keys.py targets.npz && $PY population.py && $PY scans.py <flame2023_Open.pkl> && $PY write_keys.py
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
```

The lips are not read on these pictures: where ours are is known, they are painted, and photos show the landmarks on that very edge, to the
corners (512 photos). Read, they ran away at each round, for a fold beside the mouth was taken for its corner: everybody had a short, sad
mouth before it was seen (2026-12-28).

Nor does it tell the shape finely: a capture is smooth where photos have little to agree on, so all 256 had flat lips, soft folds and much
the same nose. The relief their photos show is read by a network, [DAViD](https://github.com/microsoft/DAViD) (Microsoft, MIT licence, its
weights 1.7 GB), and sculpted into their heads; it stays beside the photos, nothing of it is in the game.

```bash
# 7. Their 3 560 photos in ordinary colours, which way the skin faces on each (12 min of a graphics card), their heads sculpted (10 min).
$PY relief.py views $W/relief
~/datasets/ffhq/.torch/bin/python david.py <normal-model-vitl16_384.onnx> $W/relief
$PY relief.py sculpt $W/relief
$PY $SURVEY/ava/develop.py ~/datasets/ava256/data ~/datasets/ava256/developed      # where their faces end on those at rest
ls ~/datasets/ava256/developed/*/*.jpg > $W/edges/list.txt
godot --headless --path ../../.. res://tools/character/face_survey/dump_landmarks.tscn -- --list=$W/edges/list.txt \
    --out=$W/edges/seen_0.jsonl --masks=$W/edges/masks
$PY edges.py $W/edges
$PY keys.py && $PY population.py && $PY scans.py <flame2023_Open.pkl> && $PY write_keys.py    # then pack and import as in 5.
$PY ../flame/make_axes.py ../../../build/character/human_bank.npz $W/reader/corr.npz ../../..    # the creator's overall shape, in these keys
$PY outlines.py                                                # how far the cheekbones are from the people's own photos (below)
```

What is as wide as a brow or as the middle of a cheek neither of them tells: a capture keeps it smooth, and the photos' relief is read within a
feature. Our mean face had hardly a brow, and cheeks like plates. FLAME's (3,800 people scanned, CC BY 4.0) has both: `scans.py` gives every
face what it has over ours that is 4 to 15 mm wide, 1.1 mm at most, over the brows and on the cheeks. The whole of its shape would be another
people's. On NoW's scans, which only judge, 18 of 20 people's faces come nearer, by 0.02 mm of 1.22, one goes further.

6. and 7. again until a landmark's place on our heads (`features.py`) no longer moves: by 2.4 mm the first time, 0.7 the second. One that keeps
going the same way is running away: look at the mean faces close up (`head.clay`), the mouth first.

What hair and beards hide of a face is guessed from the rest of it, as the others have it (`hidden.py`); hair lying on a cheek is told by its
colour. What a capture could not tell was decided by sex before: no woman's jaw was believed, and they all had the same one. And hair hanging
beside a jaw is as good as skin to a capture: ten people with long hair, eight of them women, had a jaw 4 to 11 mm too wide, which widened
every woman drawn. Where a face ends is read on its photos (`edges.py`): the game's segmenter tells it from its hair and from its neck, along
the jaw, the same way on everybody to 2 or 3 mm. A capture further out than its photos is guessed there, by them as well. The scalp is
`skull.py`'s: it follows the face by an affine move, and half of the plain body's own swells (an Asian forehead's 4 mm) are taken off it.
The lids are laid on the eyeball, and told by photos with the eyes open: twelve of the 256 blinked on one of their two. **Look at the people
drawn** (`people_drawn`), all of them, before going on: a lock of hair taken for a jaw, a roll of skin under the eyes or a shut eye show at
once there and in no figure.

Last, a check: how our random faces are read beside FFHQ's thousands, both seen by the same detector.

```bash
# 8. The people drawn again (6.'s three commands), and 2,000 random ones drawn and read the same way.
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --random=200000:2000 --out=$W/random
$PY against_photos.py $W/random_shapes.json $W/random_drawn $W/people_drawn
```

Until 2026-12-26 what closes that gap was added to the means: but a detector does not read a photo and a drawing alike, and what it reads
otherwise went into every face. The mean face of somebody's sex, age and origin was then 1.77 mm from their scan (NoW's 20 people,
`../face_survey/eval_now.py`); left as the 256 people have it, 1.69. Photos are laid beside photos since, whose word goes the other way
(11. below).

A capture is smoother than its person: its skin is where photos agree it is, and on a bare cheek they have little to agree on.
`outlines.py` measures it on the captured people's own photos: seen from three quarters by the same camera, the far cheek's edge is
further out than their heads' over the cheekbone, for women as for men and at every age, and hardly under it. The captures alone were 1.5 mm
of travel short of it; sculpted (7.), 0.6 mm (0.2 to 0.9, women and men alike). `population.py` gives the means 0.5 (`CHEEKS`), the features
kept in place; people differ around them as the captures say. The shade on FFHQ's photos (`../complexion/own_light.py cheeks`) says so too,
but not by how much: it hardly changes with that travel.

Old people are few among them, six women over 55: `base_shapes.py` carries on what the years do to the others, straight on, for a woman as
for a man. Among 88 people of 26 to 90, women's faces changed up to three times as fast as men's from 50 to 60
([Windhager and others 2019](https://doi.org/10.1002/ajpa.23878)), and for two days (2026-12-27) ours were given 15 years more there. FFHQ's
photos do not say so: what DAViD reads of 3,547 of them, laid beside our faces of the same age, asks for no more ageing past 42 but for less,
by 0.5 to 8 years for women and 2 to 9 for men, and it reads the captured people, whose heads are known, 5 to 7 years too young past 48.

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
# 9. Where the landmarks lie on our heads, and how surely (S: a folder of its own; people.json, looks.json, shapes.json: looks.tscn's).
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --random=<seed>:300 --out=$S/marks
godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=$S/marks_looks.json --front --rise=5 --size=512 \
    --poses --out=$S/marks_drawn
$PY $SURVEY/landmarks.py $TASK $S/marks_drawn/lm.npz $S/marks_drawn
$PY reader_marks.py $S/marks_shapes.json $S/marks_drawn <the last corr.npz> $S/corr.npz
godot --headless --path ../../.. res://tools/character/face_survey/pack_face_fit.tscn -- --npz=$S/corr.npz

# 10. How the detector errs on photos: the 256 people's own, front and aside, read as the game reads one, against their heads.
#     Not before corr.npz is packed: looks.tscn's landmarks (people_marks.f32) lie where the game has them.
godot --headless --path ../../.. res://tools/character/face_survey/dump_landmarks.tscn -- --list=<the list of those> --out=$S/photos.jsonl
#     (and of those where they were asked for a smile, --out=$S/smiling.jsonl; and with the head turned a little, --out=$S/turned.jsonl:
$PY -I $SURVEY/ava/fetch.py ~/datasets/ava256/data --between --ids=256_ids.csv && $PY $SURVEY/ava/develop.py ~/datasets/ava256/data ~/datasets/ava256/developed
#     fetches those, 15 or 28 degrees to one side or the other.)
godot --headless --path ../../.. res://tools/character/real_heads/looks.tscn -- --spec=$W/people.json --out=$S/people
$PY misread.py $S/people $S/photos.jsonl,$S/turned.jsonl $S/corr.npz $S/smiling.jsonl <../face_survey/smile_seen.py's smile_seen.npz> \
    $S/misread.npz
godot --headless --path ../../.. res://tools/character/face_survey/pack_face_fit.tscn -- --npz=$S/corr.npz --misread=$S/misread.npz
```

What a smile does to the landmarks and to what the network reads is learnt over these (`../face_survey/README.md`), and so is the network.

A landmark is not off by itself: a whole brow, a jaw's edge or a cheek is read a few millimetres away, and more so on an unusual
face, which the detector draws back to a usual one. What it does to everybody, the 40 ways it errs from a photo to the next and what is
left of each landmark are told apart (`misread.py`), and `FaceFit` looks for the likeliest person and errors together. What it does to
everybody is told from where the photos' own cameras have those heads: laid on its landmarks, a head is tipped back by two degrees, and
taken for its stance that hid them (2026-12-28). A face that smiles is read with errors of its own, for everyone smiles in their own way.
So is a head that is turned, a little (`TURNED`) or by 45 degrees (`ASIDE`): its cheek and its jaw are read further and further off. Read
as one from the front, a photo at 45 degrees gave a head further from its own than the usual face of people like it, and two more photos,
one from either side, told nothing more. In between, a photo is read as both kinds it lies between (`FaceFit.TURNS`; 2026-12-29). The same was
learnt of our own drawings, to put a character right by how it is read once drawn: each time took the faces further from the scans
(1.46 mm as first made, then 1.51, 1.62, 1.71), so a photo is asked once, and only brows, lids and hair are put right (`PhotoMirror`).

**The means, by thousands of photos.** The 256 people are volunteers of one town, and few: two Hispanic men, one from the Middle East. Seen
by the same detector, FFHQ's 5,400 at rest and from the front have a smaller mouth, and its men a lower face 3 to 4 mm narrower at the
jaw's corners. `photo_means.py` tells it in the ways people differ, each photo weighed by how surely its landmarks tell a way; half of it
is believed, for an everyday photo has more than another face in it. Once the network's photos are told in these keys
(`../face_survey/README.md`: `DAY` and the fits of `shape_marks.tscn`), and before it learns:

```bash
# 11. What is added to the means; then the labels as they are over the new ones (a minute: the fits need not be made again).
$PY photo_means.py $DAY/shape/people.f32,$DAY/fits/people,$DAY/shape/relief_people/views.tsv \
    $DAY/shape/marks.f32,$DAY/fits/photos,$DAY/shape/relief/views.tsv <look_crops.py's labels.npz> $W/photo_means.json
$PY population.py $W/photo_means.json     # and make_axes.py as in 7.
$PY photo_means.py --told $W/photo_means.json none $DAY/fits/both $DAY/shape/marks.f32 $DAY/told/both/fit_0.f32     # and people, and photos
```

The faces of photos held out are the likelier for it (3.3 nats a photo for men, 4.1 for women), and on NoW's scans, which only judge, the
usual face of somebody's sex, age and origin comes from 1.42 mm to 1.40, their size left aside (men by 0.05 +- 0.025, women not), and from
1.70 to 1.67 with it: the base body's head is 2 to 4 % larger than people's, and stays so.

## What it reaches

- The 69 keys (the mean, 60 ways both sides share and 8 lopsided ones) make these 256 people within 1.08 mm (rms over the face); their
  measures keep 0.98 of their spread.
- Drawn in 3D, random faces' measures vary 1.03 times as real heads' (median) and their correlations are 0.037 from real ones'
  (`population.py`).
- On scans of people who are not among these (NoW's 20; they judge, nothing is taken from them), the sliders fitted to each come within
  0.41 mm, and hold 73 % of the relief of a face: 93 % of the cheeks', 80 % of the folds' beside the mouth, 52 % of the lips', 43 % of the
  wings' of the nose. With the keys learnt from the captures alone (61, until 2026-12-28), 0.45 mm and 67 %: 91, 70, 24 and 25.
- Read on pictures (`against_photos.py`), faces drawn vary 0.87 times as the photos': the 256 people themselves, once drawn, vary
  0.94 times as their own photos, a detector finding drawn eyes and lips more alike than photographed ones.
- A skull is not told by the captures, hair hides it: `skull.py` follows the face by an affine move and holds the length and
  breadth of each group's head to anthropometry's.

Nobody's likeness: `nearest.py` asks whether a random face comes nearer to somebody than two people come to each other. The
nearest of 2,000, then the nearest 1 % of them:

| distance to the nearest | of all | 1 % | half of them |
|---|---|---|---|
| a person to the nearest other of 256 (3D, mm) | 2.32 | 2.32 | 3.14 |
| a random face to the nearest of the 256 | 2.43 | 2.80 | 3.74 |
| two photos of one person (landmarks, % of a face) | 0.18 | 0.20 | 0.46 |
| a photo to the nearest other of 1,858 | 0.92 | 1.10 | 1.97 |
| a random face to the nearest photo | 1.03 | 1.42 | 2.20 |
