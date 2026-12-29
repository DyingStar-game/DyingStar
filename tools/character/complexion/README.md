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
rounds of it: draw faces, measure, move the maps, pack, draw again. The same faces are drawn once more as where on their texture
each pixel is, which tells what a lip shows of the maps.

```bash
$PY match_photos.py measure ~/datasets/ffhq/survey/neutral_lm.npz $W/photos_colours.npz --labelled   # once
$PY match_photos.py lips $W/photos_colours.npz --model $W/complexion.npz $W/start.npz   # once: the lips as the photos alone tell
DRAW="godot --path ../../.. res://tools/character/face_survey/photo_pairs.tscn -- --looks=<looks.json> --bare --front"
$DRAW --out=$W/texture --texture   # once
$DRAW --out=$W/round1
$PY ../face_survey/landmarks.py ~/datasets/ffhq/face_landmarker.task $W/round1/lm.npz <list of its *_front.png>
$PY match_photos.py measure $W/round1/lm.npz $W/round1/colours.npz --texture $W/texture $W/start.npz
$PY match_photos.py lips $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv --model $W/start.npz $W/next.npz --gain 1
$PY match_photos.py lids $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv     # then --model too
$PY match_photos.py cheeks $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv   # then --model too
$PY match_photos.py skin $W/photos_colours.npz $W/round1/colours.npz $W/round1/faces.tsv     # how red the whole skin is (below)
```

The model shipped on 2026-12-25 went through these steps: one round on the cheeks, one on the lids (gain 0.6), then the lips, from
what the photos alone tell and in two rounds over 338 random people of every age and origin (`photo_pairs.tscn --random`), once
brown skins were golden enough (below). What these rounds taught:

- **Where the lower lip is.** Closed, the lips touch: MediaPipe's landmarks of the line between them all fall on the upper lip's
  side, and the inside of the mouth lies between the two on the map. The lower lip's colour was painted in there, unseen, and the
  lip stayed the painted skin's. `face_layout.Layout.lower_lip_line` finds its own side of the line.
- **A thin lip does not show what a full one does.** It is rolled in: its outside is all one sees of it. Moved as if every lip
  showed the same bands, the maps went wrong for one person in ten, their hidden inside painted darker at each round: old men had
  a grey lower lip edged with pink. Each render now tells of what it shows. And what is left of an old lip's outside on a photo is
  skin: what age does to lips is first read on their inside, since our old heads have thin lips too.
- **A map has an end.** It makes the painted skin twice as dark or as light at most (0.7, ln). Past that the lightness is given up
  and the colour kept (`ComplexionNative.Bake`): each channel cut by itself, all three ended alike, a grey.
- **Mauve lips are a skin's doing.** Lips are told over the cheeks. While brown cheeks were not golden enough (below), lips as far
  from them as on photos came out mauve. Look at the lips by themselves too, not only over the cheeks.
- **Bare lips only.** Six random people in forty wear lipstick: they stay out of `faces.tsv`, as the photos labelled made up stay
  out of theirs.
- **A lightness of their own** (`own_light`). Elsewhere a colour carries its lightness with it, as blood under a skin does; lips
  and lids do not follow that rule, so the model holds how light they are by themselves, and neither do cheekbones (below).
- **No darker than photos tell** (`ComplexionNative.DarkestTold`). FFHQ has too few of the darkest skins for a trend to be read
  past a tone of 0.76: the maps of a darker skin are that tone's.
- **Set them again when the rest changes.** On 2026-12-28, once the skins' red and gold, the cheeks and the heads had been, the same maps gave
  everybody lips 0.15 to 0.2 too red, the upper one 0.4 too dark: two more rounds, over 360 random people (gains 1,0.9,0.9 then 0.8),
  within 0.05 in every band since, but for a dark man's lower lip, which photos have a third lighter than his cheek and a map a fifth,
  at its end. (What the maps are asked for there is held to that end: asked for more at each round, they gave it to the darkest skins
  alone, whose painted lip is lighter.)
- **Never on one skin.** Lips differ from one person to the next by as much as from one origin to another. Set on faces that all had the same
  seed, whose lips happened to be paler than most, a correction in the skin's shader made everyone else's too red; and as it stopped
  dead at the lip's edge, where a map's red fades, it left an olive line there.
- **When to stop.** Once the upper lids' fold is drawn (`../skin_detail/make_face_lines.py`), what is measured over the lashes holds
  its shade too, and reads 0.1 to 0.2 redder than the photos'. Taken off the map, everyone wore a violet eye shadow: the lids
  keep the colours of the round before the fold.
- **Lipstick on a dark skin.** The colour a lipstick is sold as shows on fair lips; on dark ones the lip shows through
  (`CharacterAppearance.LIP_ON_DARK`).

### How light a cheekbone is

By its redness a cheek was dark, so the apples of ours were 0.15 to 0.2 (ln) darker than photos have them and the skin under the bone
lighter: a face with no volume. How light a skin is by itself no photo tells before its light is taken off it, which shade and shape
make up as well. `own_light.py` puts each photo's own light on our head of that person: any light is a mix of one lamp at a time.
What is left, people being lit from every side, is the skin's. Two rounds, on the characters made from 80 photos
(`../face_survey/photo_likeness.tscn`: `$W/run`, whose `made_*.json` put together are `looks.json`):

```bash
STAGE="godot --path ../../.. res://tools/character/face_survey/light_stage.tscn -- --looks=$W/looks.json"
$STAGE --out=$W/stage1    # then dump_landmarks.tscn on its *_00.png, to $W/stage1/lm.jsonl
$PY own_light.py lack $W/run $W/stage1 $W/lack1.npz
$PY own_light.py set $W/lack1.npz $W/complexion.npz $W/own1.npz    # then pack
$STAGE --out=$W/stage2    # drawn with it, and read again
$PY own_light.py lack $W/run $W/stage2 $W/lack2.npz
$PY own_light.py set $W/lack2.npz $W/own1.npz $W/own2.npz --gain 0.8    # then pack
```

Under their photos' light, the cheeks of the women of twenty had 0.6 to 0.7 of the play of light of their photos, then 0.9. The same
pictures say, roughly, whether cheeks stand further forward than ours (`own_light.py cheeks`, `../real_heads/population.py` `CHEEKS`).

### Which parts of a face are red

The broad colours came from Multiface's 13 people. With them our heads had a redder nose and redder skin between the brows than the
2,769 bare faces of FFHQ, and paler skin about the mouth and at the eyes' inner corners. The photos could not be believed before: shade
reddens a skin.
Our heads can be put in that shade too. `own_light.py relit` draws each of them as its own photo is lit, colours included; `colour`
reads them as the photos were read (step 1), and brings the maps to what step 2 learnt of the photos: what a light does to a skin is
then on both sides.

```bash
$PY own_light.py relit $W/run $W/stage2 $W/relit
$PY own_light.py colour $W/run $W/relit $W/photos_model.npz $W/own2.npz $W/red1.npz    # then pack, draw the stage, relit again
$PY own_light.py colour $W/run $W/relit2 $W/photos_model.npz $W/red1.npz $W/red2.npz --gain 0.8
```

Two rounds: the second moved the maps by a third of what the first did. How light each part is `colour` leaves as it was: `lack` and
`set` once more, last.

### What make-up does to it

A woman whose eyes and lips are made up has made-up skin too: on FFHQ's, the red of the nose, of the mouth's sides and of the eyes'
corners is gone, the shade there is lighter, and the outer cheekbones are pinker. In its photo's own light, what
a made-up face has over a bare one is the bare one's pattern upside down (r -0.86): one number, how much of it is hidden, tells most of
it. That is the `foundation` of `ComplexionNative.Bake`; the `blusher` is the rest. `foundation.py` tells how much of each goes with
made-up eyes and painted lips at each age (`PhotoMakeup.SKIN_WITH_BOTH`...). The skin's grain stays: it is what a face is not smooth by.

### How red and how golden a skin is

The maps are told over the cheeks and the forehead of the painted skin they are laid on, so they cannot say how red the whole skin
is. The painted skins, seen as the game draws them, are redder than people's, dark and East Asian ones the most.
`CharacterAppearance.SKIN_RED` (by tone) and `SKIN_OF_KIN` (by origin) are what is missing; they multiply the skin all over the body.
They are set on 256 people photographed under one set of lamps (Ava-256), 30 of whom we have the look of:
`../face_survey/skin_hue.py --studio` prints how far ours are, by origin (European foreheads within 0.015 of red and 0.03 of gold).
Everyday photos do not tell it, their lamps and their cameras being in it: learnt on them (`match_photos.py skin`, which still prints
the comparison), the red grew with age and in women, and a woman of sixty was orange beside her own photo.

At one tone and one origin people still differ, by 0.051 in red and 0.075 in gold, the redder the less golden (-0.23): that is
`skin_rose` and `skin_warmth`, the creator's two sliders, which a photo tells once its lamp is taken off it (`PhotoAppearance.own_hue`).

The yellow by tone comes from people measured with a spectrophotometer. In the Leeds-Liverpool database (Wang et al., "Measuring human skin
colour", 2015: 188 people) the hue angle is 54 degrees on European skins, 60 on South Asian and East Asian ones, 53 on African ones:
brown skins are the most golden, ln(b/g) 0.17 under fair ones, where the painted skins had them 0.07 under.
`CharacterAppearance.SKIN_GOLD` is what was missing, by tone. The photos show the same, more strongly (0.25).

## What it reaches

Against 2,900 photos, at the same age, sex, tone and origin (ln; `match_photos.py lips`, `lids`, `cheeks` and `skin` print these
tables for the faces they are given): lips over the cheeks within 0.05 in each band of each lip, but for the inside of the lower one
on dark skins, 0.1 darker, as light as a map can make it; lids over the cheeks within 0.1 before their
fold was drawn (above); cheeks and forehead by themselves, r/g within 0.04 and b/g within 0.03 on brown and dark skins, 0.1 on
fair ones, whose photos tell their light's yellow as much as theirs.

What reads a photo is told by our own renders too: after a change of the lips, `PhotoAppearance.LIPS_DRAWN` and `LIPS_ON_TONES` are
measured again (`../face_survey/README.md`).
