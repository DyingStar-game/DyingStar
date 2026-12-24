# The faces' complexion

A skin is not one colour: cheeks and nose are redder than a forehead, eyes sit in shade, a man's jaw is greyer, and no two
people share the pattern. `complexion_model.res` (`ComplexionModel`) holds how that goes, as statistics; the game works out one
map per person from it (`ComplexionNative`), from their age, sex, skin tone, origin, their settings and their seed. No part of
anyone's skin is in it: means over groups, a few directions people differ along, and how much each part of a face is mottled.

## What it is learnt from

- **FFHQ** (CC BY-NC-SA 4.0; `../face_survey/README.md` tells how to get it): 2,769 bare adult faces. Enough people to tell what
  age, sex and origin change, but every photo has its light, which is never wholly taken off, and shade reddens skin.
- **Multiface** (CC BY-NC 4.0): 13 people filmed under lights all round. No shade, but few people.

So a face's broad colours come from the second, and from the first what it alone can tell. The photos, and everything measured
per photo, stay on the machine that measures them.

## Steps

`PY` is the MediaPipe venv's python, `W` a work folder outside the repository.

```bash
cd tools/character/complexion
# 1. the photos on our face's texture square, their light taken off (as FFHQ-UV does)
$PY lay_photos.py ~/datasets/ffhq/survey/adults_lm.npz $W
# 2. what they say of age, sex, tone and origin; the lips; the shadows under the eyes; the mottling
$PY learn_photos.py $W
# 3. the same of skins under an even light
$PY learn_even_light.py prepare ~/datasets/multiface/tex $W/multiface
$PY ../face_survey/landmarks.py ~/datasets/ffhq/face_landmarker.task $W/multiface/landmarks.npz $W/multiface/list.txt
$PY learn_even_light.py learn ~/datasets/multiface/tex $W/multiface $W
# 4. both put together, then packed for the game
$PY fit_complexion.py $W $W/complexion.npz
godot --headless --path ../../.. res://tools/character/complexion/pack_complexion.tscn -- --npz=$W/complexion.npz
```

Step 5 sets the lips and the cheeks on photos through the game's own renders, two or three rounds of it: draw faces, measure,
move the maps, pack, draw again.

```bash
$PY match_photos.py measure ~/datasets/ffhq/survey/neutral_lm.npz $W/photos_colours.npz --labelled   # once
godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=<looks.json> --bare --out=$W/round1
$PY ../face_survey/landmarks.py ~/datasets/ffhq/face_landmarker.task $W/round1/lm.npz <list of its *_front.png>
$PY match_photos.py measure $W/round1/lm.npz $W/round1/colours.npz
$PY match_photos.py lips $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv --model $W/complexion.npz $W/next.npz
$PY match_photos.py cheeks $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv   # then --model too
```

The model shipped on 2026-12-24 went through these steps: three rounds on the lips over 184 people, then one on the cheeks. The
lips' ln(b/g) was then lowered by 0.05, and by 0.09 per unit of `u` (tone) on darker skins: lips are told over the cheeks, and the
photos' cheeks, under their warm lights, are yellower than ours, which made brown skins' lips mauve.

## What it reaches

Lips over the cheeks (ln of lightness, r/g and b/g; 1,260 photos of bare lips, 184 of our people): within about 0.1 in each band
of each lip for every age, sex and tone tried; b/g is kept 0.05 to 0.1 under on purpose (above). Cheeks over the forehead, r/g:
0.09 at 25 and 0.14 at 65 for a fair man, 0.12 and 0.17 for a woman, as on the photos (2,302). `match_photos.py lips` and
`cheeks` print these tables for the faces they are given.
