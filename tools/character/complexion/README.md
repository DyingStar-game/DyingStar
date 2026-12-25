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

Step 5 sets the lips, the lids, the cheeks and how red the skin is on photos, through the game's own renders, two or three
rounds of it: draw faces, measure, move the maps, pack, draw again.

```bash
$PY match_photos.py measure ~/datasets/ffhq/survey/neutral_lm.npz $W/photos_colours.npz --labelled   # once
godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=<looks.json> --bare --out=$W/round1
$PY ../face_survey/landmarks.py ~/datasets/ffhq/face_landmarker.task $W/round1/lm.npz <list of its *_front.png>
$PY match_photos.py measure $W/round1/lm.npz $W/round1/colours.npz
$PY match_photos.py lips $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv --model $W/complexion.npz $W/next.npz
$PY match_photos.py lids $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv     # then --model too
$PY match_photos.py cheeks $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv   # then --model too
$PY match_photos.py skin $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv     # for SKIN_RED (below)
```

The model shipped on 2026-12-25 went through these steps: five rounds on the lips over 184 people, one on the cheeks, one on the
lids (gain 0.6), then two more on the lips over random people of every age and origin (`photo_pairs.tscn --random`). What these
rounds taught:

- **Where the lower lip is.** Closed, the lips touch: MediaPipe's landmarks of the line between them all fall on the upper lip's
  side, and the inside of the mouth lies between the two on the map. The lower lip's colour was painted in there, unseen, and the
  lip stayed the painted skin's. `face_layout.Layout.lower_lip_line` finds its own side of the line.
- **Lips less blue than measured** (`LESS_BLUE`). They are told over the cheeks, and the photos' cheeks, under their warm lights,
  are yellower than ours: aimed at as measured, brown skins' lips came out mauve.
- **A lightness of their own** (`own_light`). Elsewhere a colour carries its lightness with it, as blood under a skin does; lips
  and lids do not follow that rule, so the model holds how light they are by themselves.
- **No darker than photos tell** (`ComplexionNative.DarkestTold`). FFHQ has too few of the darkest skins for a trend to be read
  past a tone of 0.76: the maps of a darker skin are that tone's.
- **When to stop.** Once the upper lids' fold is drawn (`../skin_detail/make_face_lines.py`), what is measured over the lashes holds
  its shade too, and reads 0.1 to 0.2 redder than the photos'. Taken off the map, everyone wore a violet eye shadow: the lids
  keep the colours of the round before the fold.
- **Lipstick on a dark skin.** The colour a lipstick is sold as shows on fair lips; on dark ones the lip shows through
  (`CharacterAppearance.LIP_ON_DARK`).

### How red a skin is

The maps are told over the cheeks and the forehead of the painted skin they are laid on, so they cannot say how red the whole skin
is. The painted skins, seen as the game draws them, were redder than the photos' on dark and on East Asian skins, and did not
redden with age. `match_photos.py skin` compares cheeks and forehead by themselves and prints what is to be added to
`CharacterAppearance.SKIN_RED`, which multiplies the skin all over the body. Two rounds. A photo's exposure is its photographer's,
and so is much of its yellow: only r/g is taken from them, neither the lightness nor b/g.

## What it reaches

Against 2,900 photos, at the same age, sex, tone and origin (ln; `match_photos.py lips`, `lids`, `cheeks` and `skin` print these
tables for the faces they are given): lips over the cheeks within about 0.1 in each band of each lip, b/g kept 0.05 to 0.1 under on
purpose (above); lids over the cheeks within 0.1 before their fold was drawn (above); cheeks and forehead, r/g by themselves,
within about 0.05.
