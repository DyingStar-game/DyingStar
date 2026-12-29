# Face survey (FFHQ)

Measures real adult faces to learn what the character creator lacks and how skins vary. The photos and
everything measured per photo stay in `~/datasets/ffhq/`, never in this repository: only aggregate results
(distributions, principal axes, new shape keys learnt over thousands of faces) may come in, credited.

FFHQ (NVIDIA) and its labels (DCGM/ffhq-features-dataset) are CC BY-NC-SA 4.0, like our assets. FFHQ must
not serve face recognition: nothing here identifies anyone.

## Data

```bash
cd ~/datasets/ffhq
# labels and metadata: features/ (git clone DCGM/ffhq-features-dataset), ffhq-dataset-v2.json (gdown)
# keep.txt: adults (estimated age >= 20), no glasses, |yaw| < 25, |pitch| < 20, sharp, eyes and mouth visible
.venv/bin/python tools/fetch_adults.py --threads 8   # the kept images, from the HF mirror marcosv/ffhq-dataset
```

## Pipeline

1. `render_heads.tscn` renders baked heads unskinned (bank space) through an orthographic camera, with
   their true target weights beside each PNG: `--looks=<file>` (`neutral`, or encoded looks) or
   `--random=N --seed=S` (training faces: every face slider moved, pose and light varied).
2. `landmarks.py` (MediaPipe venv): 478 landmarks, 52 expression scores, pose, per image.
3. `correspond.py`: where each landmark lies on the neutral head (from its render).
4. `fit.py`: fits sliders to landmarks directly. `--truth` scores it on our own renders: MediaPipe's
   landmarks are too loose for that (their error is as large as the difference between two faces).
5. `regress.py train` learns, on the random renders, landmarks -> dense face shape (ridge on its principal
   components); `regress.py apply` predicts photos' shapes, fits the sliders to them and keeps what the
   sliders cannot make (the residual: what the creator lacks).
   Where the detector sees each landmark on our heads, and how surely, is `../real_heads/reader_marks.py`'s to say (its
   `corr.npz` is step 3's, set right): `pack_face_fit.tscn -- --npz=corr.npz` ships it in `face_fit.res`, which the game's
   photo-to-character lays a head on a photo by (`FaceFit`).
   `smile_learn.py`, then `pack_face_fit.tscn -- --smiles=smile.npz`: what a smile does to the landmarks, over FFHQ's adults, in the same
   file (`smile_seen.py`'s now, which begins with these: below, "A smile is not a shape"). A photo's smile is told by it and left out of
   the face. The bank's own smiles draw the jaw in by a tenth and leave the nose as it
   is, where people's widen the nose by 7 hundredths of the eyes' distance and hardly touch the jaw: told by those, whoever smiled was
   given a mouth, a nose and a jaw too wide.
6. `skin_measure.py`: relative skin numbers per photo (tone, redness, shadows, spots, creases, evenness).
   `eye_measure.py` (white of the eye against the skin, iris against the white, iris size) and `brow_measure.py`
   (height, darkness and mass of the brow's band at its head, body and tail) read the same landmarks on photos
   or on our renders (`photo_pairs.tscn`), to set the eye shaders and the bank's eyebrows on FFHQ's numbers.
   `eye_field.py`: the colours about an eye, every 0.4 mm on a grid laid by its two corners, on 1 350 photos and on our bare heads,
   and what the painted skin lacks of them (`../vitruvian/eye_edges.py`).
   `age_measure.py`: what age and sex do to a face's proportions (lips, mouth, jaw, lower face, eyes, brows) on
   FFHQ's neutral front adults, beside our plain faces of the same ages (`photo_pairs.tscn --plain`; `--mods`
   shows what one slider does): what `HumanMacros.AGE_FEATURES` are set on.
   `stubble_measure.py`: how much a beard darkens the skin under the nose, on the chin and on the cheeks, as a share
   of the way from the skin's lightness to the hair's (`measure_beards.tscn`'s numbers, a shaven face's taken off),
   on FFHQ's dark-haired men by their facial hair labels and on our renders of the same faces shaven and bearded:
   what the skin's shade under a beard is checked on (`human_skin_detail.gdshaderinc` `beard_shadow`). FFHQ: 0.18 /
   0.11 / 0.11 for a short beard, 0.55 / 0.35 / 0.28 for a beard (most of them trimmed ones; a quarter over 0.71 / 0.57 /
   0.53); ours on 20 dark-haired men (2026-12-24, beards grown hair by hair): the stubble 0.11 / 0.10 / 0.12, a trimmed
   beard of 8 mm 0.49 / 0.39 / 0.42, the full one of 2 cm 0.81 / 0.65 / 0.67.
   `skin_texture_measure.py`: how much texture skin has, zone by zone and scale by scale (0.6 mm to 1 cm), ours over the
   photos' of the same faces (`photo_pairs.tscn --list`): under 1, ours is the smoother. What the skin's relief and its
   blotches are set on. On 184 pairs in the creator's light, 0.6-1.3 / 1.3-2.5 / 2.5-5 / 5-10 mm (2026-12-24): forehead
   0.87 / 0.88 / 0.70 / 0.67, cheeks 1.25 / 0.97 / 0.85 / 0.75, chin 0.96 / 0.83 / 0.83 / 0.80, nose 0.91 / 0.85 / 0.86 /
   1.02 (before: forehead 0.51 / 0.47 / 0.44 / 0.55). A photo's widest band also holds its light and its folds.
   `skin_patches.py`: how a skin's lightness, its red and its gold vary from place to place, each by itself, by the size of the patch
   (0.7 mm to 2 cm). What tells a mottled skin: on studio photos alone, for a photo's grain is told as spots. On a forehead of twenty the
   red varies by 5 thousandths from 1.3 to 2.5 mm in a studio, by 6 on ours (17 while the pores and the lines were set on everyday
   photos). The picture's own tone curve deepens it: a man's forehead varies as a studio's does once drawn without it
   (`TONE_MAPPER_LINEAR`), by half as much again with it, as on any camera's photo.
   `skin_hue.py`: what of a photo's skin colour is its lamp's (the white of the eyes tells): `PhotoAppearance.SKIN_LAW`; with `--studio`,
   how much redder and more golden our skins are than the same people's: `CharacterAppearance.SKIN_RED` and `SKIN_OF_KIN`. (Ava-256's photos
   are linear and in their sensor's colours: `developed()` makes ordinary pictures of them. Read as they are, they are greenish and dark.)
   `lines_stats.py`, `lines_train.py` and `lines_law.py`: the lines of a face. The first counts and measures those traced by hand on 601
   photos (FFHQ-Wrinkle), what the layouts of `../skin_detail/make_face_lines.py` are drawn from; the second learns to trace them on any
   photo (81 % of the strokes of photos held out, 86 % of its own being true) and traces FFHQ's adults; the third turns that ink, by way
   of our own faces drawn with lines of known depths, into how deep people's are by age, sex and origin: `ComplexionMaps.LINES_*`. Layouts
   that change must keep the ink of each depth, zone by zone (thirty people drawn with both at the same depths), or all of it is to do again.
   `lines_stats.py hue` tells what colour lines are: `line_hue` and `lid_hue` of `human_skin.gdshader`.
   `shade_measure.py`: what colour a face takes in its own shade, on photos and on our renders: what `SHADE_TINT`
   (`human_skin_light.gdshaderinc`) is set on. Where the skin is a third as light as the lit cheek, ln(r/g) is 0.17 over it
   on 300 photos and 0.12 on ours (0.46 before: the picture's tone curve and saturation deepen what is dark).
   `hair_measure.py --grey`: the hair's lightness by age, on FFHQ (ages from ffhq-features) and on our random
   people (`photo_pairs.tscn --random=<seed>:<count>:-1:40`: those of 40 and over, with the run's `faces.tsv`): how
   light hair gets as it greys. FFHQ men's L\* (10th / median / 90th percentile): 6 / 21 / 48 at 40-50, 13 / 37 / 67
   at 50-60, 26 / 53 / 73 at 60-70. When it greys is told by ffhq-features' own hair colours: the share of heads called grey
   at each age, a man's and a woman's -- hers is often dyed; how light it is by then, by the light of the hair just over the
   hairline over the forehead's (`RandomLook.GREY_MAN` and `GREY_WOMAN`, their comment has the figures).
   `hair_measure.py --summary` on a `photo_pairs.tscn --random` run (landmarks first, features `-`): the bare
   forehead and the fringe of our random people beside FFHQ's, what how often a random head wears a fringe is set
   on (`RandomLook.FRINGE_WOMAN`, `FRINGE_MAN_YOUNG`). `hair_stats.json`'s fringe is a mean over heads with one and without: worn as drawn it
   gave nine women in ten a short one, and 36 % hair down to the brows (a bare forehead under 0.3 eye distances on the
   midline) where FFHQ has 15 %. Without a fringe our foreheads are the photos' (0.94 to 0.97 eye distances against 0.97).
   `variety_measure.py`: how much our random faces spread beside the photos of their origin, measure by measure
   (`photo_pairs.tscn --random=<seed>:<count>:<origin>`; `--tight 5` keeps the photos facing the camera, mouth
   shut). FLAME's first 50 directions gave the skull's proportions nearly the spread of real ones, and the lips, the eyes'
   opening, the brows' height and the nose's width about half of it: why random faces are now learnt whole from real heads
   (`../real_heads/README.md`).
7. `measure_beards.tscn`: what a beard does to the skin, which the segmenter takes it for: in five zones (moustache, chin,
   cheeks, sideburns, neck), how much darker, less coloured and finer-textured than the upper cheeks. `stubble_measure.py`
   (above) reads it. The game told a photo's beard from these, by regressions learnt on FFHQ's facial hair labels, until its
   photo's network did (2026-12-26, "Who a photo shows" below): which beard, how long, where it grows.
8. Real faces, not our renders: `eval_now.tscn` + `eval_now.py` measure the photo-to-character's shapes against
   the NoW benchmark's scans (now.is.tue.mpg.de, after registering; its evaluation redone without the MPI
   libraries: crop, 7-landmark alignment, rigid ICP, scan-to-mesh distance; `metrical` keeps the face's size):

   ```bash
   godot --headless --path ../../.. res://tools/character/face_survey/eval_now.tscn -- --model --out=$S
   godot --headless --path ../../.. res://tools/character/face_survey/eval_now.tscn -- --heads --root=<iphone_pictures> \
       --list=<imagepathsvalidation.txt> --out=$S [--part=0/2]   # and --part=1/2 beside it
   python3 eval_now.py --now <the benchmark> --heads $S
   ```

   `--mirror` with `--heads`, on a screen (no `--headless`): the characters put right first, as the creator does (`PhotoMirror`),
   which is what players get: their brows, their lids and their hair, no other part of the face.

   On its 20 validation people (metrical, mean per person, 2026-12-26): the sliders fitted straight to the scans 0.45 mm (they
   can make real faces; 0.41 since 2026-12-28, ../real_heads/README.md), the mean face of a person's sex, age and origins 1.65, the character made of the front photo 1.46, of
   the front and both sides 1.44. With the heads sculpted again and the shape read in the picture (2026-12-28): 1.36 from the front, 1.40 with
   both sides, the mean face 1.68. With turned heads read as such (2026-12-29): 1.36 and 1.33, the side photos helping at last; size aside
   (`--protocol nonmetrical`) 1.15, 1.10 and the mean face 1.41: heads of ours are larger than real ones. Before the reader's own errors were told apart from the face's shape (`misread.py`,
   ../real_heads/README.md) and foreheads were a woman's and a man's, those were 1.77, 1.68 and 1.64: women came out with a man's
   brow, broad and older than their photo. Putting the whole face right by how it reads once drawn took it away from the scans at each
   time (1.51, 1.62, 1.71) while it brought it nearer the photo on pictures: that is not a judge of shape.
   `eval_multiview.tscn` + `eval_multiview.py`
   ask the same without scans on the FEI face database (fei.edu.br/~cet: 200 people from profile to profile): how
   alike one person's shapes from separate photos are, and how well a shape explains a side photo it did not see.
9. A slider reader learnt on real faces (`ava/`), the game's until 2026-12-26: Ava-256 (Meta, CC BY-NC 4.0,
   github.com/facebookresearch/ava-256: 256 people, a dome of calibrated cameras, a tracked 3D mesh per frame).
   `ava/fetch.py` takes only what is needed by HTTP range reads of its zips (626 MB, not the 4 TB package): per person two
   neutral frames (`EXP_neutral_peak`) seen from the front and about 45 degrees each way, with their meshes, head poses and
   cameras. `dump_landmarks.tscn` reads MediaPipe's landmarks on the photos as the game does; `ava/ava_prepare.py`
   places NoW's 7 alignment landmarks on Ava's topology and keeps its outer surface (no mouth bag); `ava/ava_targets.py`
   fits the creator's sliders to every mesh, for the man's and the woman's base (`eval_now.oracle`: 0.81 mm);
   `ava/ava_learn.py` learns a ridge from the photos' landmarks to those sliders, per base and set of views, and judges it on
   NoW (independent people): 1.72 mm from the front alone, 1.64 with both sides; the landmarks fitted about what it read, 1.66.
   The law of real heads (`FacePopulation`: 256 people's meshes and FFHQ's photos, `../real_heads/README.md`) as what the
   landmark fit leans on does better without it, from one photo or several (8.), and does not have to be learnt again when the
   base bodies change. `ava/` stays for the nose's profile (10., 11.), which is measured on the same meshes.
10. The nose's bridge (`ava/ava_dorsum.py`): our nose sliders move the bridge's top or the whole lower nose, never its
    middle, so a hump or a scooped bridge was made of steps. `modes` measures, on Ava-256's meshes, the middle
    outline along the bridge minus our head's whose sliders were fitted to that mesh: the misses' first two
    directions (40 % and 21 % of their variance: a hump at the bridge's lower half, 0.83 mm a deviation; the bridge
    fuller at its top than at its bottom, 0.60 mm) go to `dorsum_modes.json`; `bank` makes them the shape keys
    `Nose_Dorsum_Hump` and `Nose_Dorsum_Curve` (3 deviations at a slider's end), then the bank is packed again.
    Only a profile shows them: read from the front or the 45-degree sides (learnt on Ava-256) they help nothing
    (NoW 1.61 mm from the front, 1.64 instead of 1.59 with the sides), so `FaceFit.PROFILE_KEYS` keeps them out of
    the fit; fitted to a NoW scan's own side outline they bring the nose from 1.45 to 1.30 mm (the nine older
    nose sliders fitted the same way made it worse, 1.67-2.13: they change its width too).
11. The profile photo (the creator's fourth, optional): `PhotoProfile.measure` reads the face's edge row by row from
    the segmenter's mask (person against background, kept where it is skin), the rows and the scale from the face
    detector's box -- MediaPipe's landmarks are loose on a true profile, all of them by the eye on some; the
    segmenter is fed a dim face brightened (`FaceDetectNative.Segment`), or it loses the skin. On Ava-256's 75 and
    90 degree views (`ava/fetch.py --profiles`, `dump_landmarks.tscn --profile`) that edge lies 0.3-2 px from the
    mesh's own silhouette. `FaceFit.fit_profile` (C#: `FaceFitNative.FitProfile`) lays it on our head's side outline
    by the forehead, lips and chin (a trimmed ICP by a 2D similarity, the best of a few views and starting scales),
    then moves the bridge's keys (`PROFILE_KEYS`) so that the nose's outline follows it. `profile_fit.py` is its
    prototype and judge on NoW (19 people with a real profile): the nose 1.445 -> 1.37 mm, the face 1.565 -> 1.56,
    15 of 19 better or alike (the scan's own outline: 1.30); the nine older nose sliders fitted the same way made it
    worse. `ava/ava_profile.py` asked the same of a reader learnt on Ava's profiles: barely better (1.43).
12. Three fine features as sliders (`feature_keys.py`, then pack the bank): `Eyes_EyebrowsHeight`,
    `Eyes_EyelidsOpening` and `Nose_Width`, each a mix of the model's expression keys (brows raised minus lowered,
    upper lids up minus eyes closed, nostrils flared minus pinched sideways), both sides together, cut down to the
    head (those keys carry ~1 mm of noise on the arms) and without the eyeballs. A slider's end is 7 mm of brow,
    2.3 mm of upper lid, 4 mm of nose wing a side: set by eye on `photo_pairs.tscn --mods` sweeps so that both ends
    stay faces one meets, about 2.5 to 3 deviations of real faces by anthropometry's orders of magnitude (brow height
    and lid opening spread ~1-2.5 mm, the nose's width ~2-3 mm). MediaPipe's landmarks read the brows' move nearly
    whole on our renders (2.1 photo deviations a slider unit) but a third of the lids' and a sixth of the nose's:
    `variety_measure.py` shows the brows' gain and next to nothing of the two others, which are judged by eye. A blink
    closes what the lid slider leaves (`CharacterAppearance.lid_room`). A fourth, `Eyes_EyebrowsTail`, is made of no key of
    the model's, which has none for it: the skin of the brow's outer end slides over the head's own surface, its hairs with it, by
    what people differ there (3 119 of FFHQ, "Where a brow's hairs are" below). Its ends are 5 mm of the tail's hairs, two deviations.

## What a player can make (creator survey)

Where the creator's sliders must stop: looks made the way a player makes them, judged by eye.

1. `creator_survey.tscn -- --subject=face|body --out=DIR --from=1 --count=N` (GPU, not `--headless`): each sample
   is a `CharacterAppearance.random()` look plus a few gestures on the creator's own controls (face: detail
   sliders, overall axes, origins; body: gender, age, height, body sliders, origins), drawn over their whole
   travel, rendered through the creator's preview. One id in ten is an untouched control. Faces are seen front and
   three-quarter; bodies front and side, without garments (the tool strips them from the bake: the game always
   dresses a look). `samples.json` holds each sample's gestures and final sliders.
2. `clip_judge.py DIR --subject face|body` (torch + open_clip, outside the project: `~/datasets/clip/.venv`):
   a zero-shot guess per sample, its threshold set on the controls, and the age CLIP reads -> `clip.json`.
3. `random_faces_sheets.py DIR --subject face|body --out SHEETS --prefix face|body`: contact sheets for the
   rating page, where the guesses are corrected by hand.
   `--sweep=0.4,0.7,1` moves one control per sample instead (every control, both ways, each level; `--keys=A,B`
   only those sliders, `--repeat=N` each move on N faces: how new sliders are judged);
   `--combos=mouth,eyes --levels=0.5,1,1.5,2,3` moves 2 to 5 sliders of one tab together, at a set sum of squares.
   400 samples is what one rating session gets through. CLIP disagreed with the eye on 75 of 78 corrected faces
   (2026-11-20): later series start every sample OK and are rated by hand alone.
4. `fit_limits.py --series DIR:VERDICTS[:clip] ... --target 0.03` -> `creator_limits.json`, read by `CreatorLimits`:
   a face's load (per tab, a weight times the sum of its sliders' squares) and the budget the creator holds it to.
   On the European series (1 200 faces): one slider alone broke 4 faces in 399; together, the mouth's weigh most
   (1), then the eyes' (0.5), the jaw's (0.28), the nose's, the skull's, the ears' hardly; FLAME's none.
   `--direction Mouth_Lips_LowerAngle:-` gives one slider, one way, a weight of its own: the counter-survey (series 3's
   faces and gestures, under the limits: `creator_survey --limits=1`) still had 7 of its 12 rejects there. Snapshot
   the verdicts (ArtifactData `out_dir`) before each fit, and never rewrite a stored look: to relax, refit with a
   higher `--target` or lower `CreatorLimits.strength`.
   Bodies carry no load: 4 European bodies in 400 player-made were judged not human, then 1 in 400 when each body
   slider was swept alone (`--sweep=0.4,0.6,0.8,1`) and each tab's moved together (`--combos=shape,torso,hips,arms,legs
   --levels=0.5,1,2,3`), 2026-11-21. Only `BodyType_Emaciated` broke a body alone (passed at 0.8, broke at 1):
   `--cap BodyType_Emaciated:+:0.8` stops it there, outside the load.
   The three sliders of step 12 swept alone (2026-12-11: each at 0.5, 0.75 and 1, both ways, on 7 random faces, among
   274 untouched random faces that draw them narrowly): 2 faces in 400 judged not human, both at a slider's end --
   the brows raised whole (1 of 7) and the nose's wings pinched whole (1 of 7); none at 0.75, none of the untouched.
   Both ends are capped at 0.75 (the lids' slider and the other ways are not).
   Current file: `fit_limits.py` on series eu2 (`:clip`), eu3, eu4, eu5 (verdicts 2026-11-20c..f) `--target 0.03
   --direction Mouth_Lips_LowerAngle:- --later Eyes_EyelidsOpening:-:0.025 --later Eyes_EyebrowsHeight:-:0.1 --later Eyes_EyebrowsTail:-:0.025
   --later Eyes_EyebrowsTail:+:0.025 --cap BodyType_Emaciated:+:0.8
   --cap Eyes_EyebrowsHeight:+:0.75 --cap Nose_Width:-:0.75`. Narrowed lids have a weight of their own since
   2026-12-26 (`--later`: set by hand, and left out for the looks shown before it): the slider is younger than those series, so it had the eyes' tab's (0.625), learnt on sliders that change an
   eye's size and place -- while whole on 7 faces, it broke none, and at its end an eye is a quarter less open. A narrow-eyed face
   made from its photo spent on it what the rest of the face needed. The brow's tail (step 12, 2026-12-27) has the same weight,
   both ways, and brows brought down one of 0.1: they broke none of those 7 faces either, and are ordinary on men.

## Random faces

A random person (`CharacterAppearance.random`, drawn by `RandomLook`) is people's statistics, never a person:

- **The face, whole**: `FacePopulation`, learnt from 256 real heads and set on FFHQ's photos (`../real_heads/README.md`).
- **Who an FFHQ photo shows**: `ethnicity.py` (FairFace, `~/datasets/ffhq/.torch`) reads the origin, the sex and an age band of
  FFHQ's adults -> `ethnicity.npz`, the one everything told "by origin" below and in `../complexion` comes from; and the photos
  of a group with p >= 0.7, no glasses, head turned < 25 deg -> `<origin>.json` / `.tsv` (sex, age, smile).
- **The eyes' colours**: `eye_family.py read --count` then `people` (its doc) read adults' irises origin by origin, as the game reads a
  photo's, and tell which of ours each is nearest: `RandomLook.PALE_CHANCE`, `BROWNS_WORN` and `PALES_WORN`. Its `fit` sets how a
  photo's eyes are told brown, hazel or blue (`PhotoAppearance.EYE_FAMILY_LAW`), on irises told by eye, each seen under other lamps too: by a
  law that knew the photo's own alone, one to three people in ten had other eyes under another lamp.
- **The hair's colours**: how dark and how red people's hair is (`RandomLook.DARK_WOMAN`, `DARK_MAN`, `DARK_ELSEWHERE`,
  `RED_OF_FAIR`) is what the photos' network reads on FFHQ's (`measure_photos.tscn`, its "estimate"), as the game wears it. The
  colour those pigments are drawn in (`CharacterAppearance.pigment_colour`) is set by `hair_hue.py`: hair's hue over the skin
  beside it, on photos and on our own people, at equal pigments. How light hair is does not tell its colour: a photo's light
  changes it, and hair in the sun or grey hair pass for blond. Both are to be measured again when the network is taught again.
- **Hair, beards, eyebrows' styles**: `hair_stats.json`, below. **How full and how thick the eyebrows are**
  (`RandomLook.BROWS_WOMAN` and `BROWS_MAN`): what `PhotoBrows.look_for` reads on 6 132 neutral photos by sex and age
  (`measure_photos.tscn --only=brows`); drawn so, their masses are the photos' to within a tenth. A style is one density for all its
  wearers: worn whole the brows were up to twice too heavy, and as thick for everybody a sixth (women) to a third (men) too thick.

FairFace is also the judge: it should read our random women as women, our men as men and people as the age they are drawn at.

## Real faces beside ours, close up (realism)

To judge the skin, the eyes, the brows and the lips against photos rather than by memory:

1. `photo_pairs.tscn -- --list=photos.tsv --out=DIR` (needs a GPU): per photo, the character the creator's "From
   photos" makes of it, drawn through the creator's preview from the front and three-quarter, 1024 px on the
   head, and `DIR/looks.json`. `--looks=DIR/looks.json` draws those looks again without reading the photos (a
   shader change compared on the same faces); `--set=fields.json` overwrites fields of a look (the colours a
   photo's exposure made it read wrong); `--variants=variants.json` tries shader settings side by side;
   `--sweep=eyebrows:0,1,2` one field's values; `--turn=-77` the second view turned to a profile (an ear, a jaw, the
   neck under a beard: what neither the front nor the three-quarter shows); `--overlay` writes per photo
   `<name>_overlay.png` -- the photo's landmarks (green) and the made head's own, set on the photo as the fit poses it
   (red; `FaceFit.placed`) -- and `overlay.tsv`, their mean gap in hundredths of the distance between the eyes: a
   head that could not follow its photo (they part) told from one that follows it and still looks like anyone (they
   meet: the keys lack reach, or what tells the face apart is not in the landmarks); `--light=sun` a hard sun instead of the studio (`sun:40`: 40
   degrees to the side instead of 60, its shadow's edge on the cheek), `--light=day` the game's own day (tarsis_3's sky, sun
   and exposure through `GameLook`, the sun 60 degrees to the side, `day:30` 30: what a face is under outdoors; the
   studio's sky is black: nothing for a wet eye to reflect, no light in the shade), `--light=top` a lamp overhead
   in a dim room (`top:16`: 16 degrees behind the head), `--light=panel` the game's LED panel there (an
   `AreaLight3D`, which a shader's `light()` gets only through `human_lamp.gdshaderinc`: the interiors' light);
   `--view=0.10 --lift=-0.012` the eyes alone. Without photos: `--plain="m25:0:25:2;m70:0:70:2"` plain faces
   (name:female:years:origin -- what age or an origin alone does), `--random=100:60` the random faces of 60 seeds
   (`--random=100:60:2`: the first 60 from seed 100 of origin 2). Each run writes `faces.tsv` (name, female, years,
   origin, skin tone).
   Framed as photos are, their landmarks (`landmarks.py`) compare with FFHQ's neutral photos: how the rest
   features of `HumanMacros` (lids, mouth corners, brows) were measured.
2. `photo_pairs_sheet.py photos.tsv DIR SHEETS`: photo | front | three-quarter, one image per photo.
3. The same faces where the game shows them: `godot --path . -- --village-bench --bench-faces=DIR/looks.json`
   (`levels/menu_stage/village_bench.gd`; needs the tile service, ~2 min before the first picture). Each look of
   `looks.json` stands in the mining village under the player's own sky -- sun on the face, from the side, behind,
   a wall's shade, the garage, the town hall by day and by night, a low sun, the viewer's torch at night
   (`FACE_SPOTS`) -- and is taken at 3 m, at talking distance and enlarged (`FACE_SHOTS`), in
   `user://benchmarks/faces/<spot>_<name>_<shot>.png`. `--bench-face-spots=sun,shade` for some spots only. Out
   of direct light the game shows a face at some 7 % of its sunlit level (2026-12-12), and that dark is the
   game's own, not a fault to light away: judge there that a face stays itself, not that it stays bright.
4. Before blaming a material for what a picture shows in the dark, measure without the tone curve:
   `photo_pairs.tscn ... --light=soft --linear` then `--light=sun --linear` (pixels proportional to the light).
   The game's curve (AgX) deepens and saturates what is dim and pales what is bright: through it, fair hair
   in the shade read 20 times darker than in the sun against the skin beside it; measured, 1.5 times.

5. What `FaceFromPhoto` reads against tables of our own renders must be measured again when the renders change (the
   skin's or the creator's light, the brows' assets, the lips' shading): the eyebrows' styles, shades, densities and thicknesses
   (`PhotoBrows.STYLE_MASS_*`, `STYLE_DEPTH_*`, `SHADE_*`, `DENSITY_SHARE`, `THICK_*`: the commands are in `photo_brows.gd`) and the lips' colours
   (`PhotoAppearance.LIPS_DRAWN`: `photo_pairs.tscn --plain="t20:1:30:2;t85:1:30:0" --set=<skin_tone 0.2 and 0.85, four skin_seed of each> --bare
   --front --sweep=lip_colour:0,1,...,15`, then `measure_photos.tscn` on the fronts and, per colour, the lips over the cheek as
   `PhotoAppearance.lips_over_skin` gives them; `LIPS_ON_TONES`, what the skin adds: seven of the colours on skins of 0.35, 0.5, 0.65 and
   0.75 too, for it does not grow in a line from the fair to the dark, less what they are at 0.2. One seed is not enough: how red
   somebody's own lips are comes from it). `LIPS_BARE` is the same measure on photos of bare lips, by skin tone (300 of
   FFHQ's women, 2026-12-26: those whose odds of lipstick the network reads low).

### Who a photo shows, and what would draw them: the photo's network

`face_traits.onnx` (`FaceDetectNative.Traits`, read by `PhotoTraits` and `PhotoLook`) tells a photo's sex, age and origins, and the
settings of ours that would draw its hair, its beard and its colours. How it learns, and what it is worth, is `look_train.py`'s comment.

```bash
DAY=$HOME/datasets/<day>; SURVEY=tools/character/face_survey                    # (from the repository's root)
python3 $SURVEY/look_crops.py $DAY/crops                                        # FFHQ's photos as the game cuts them, 6 min
#   beside them: held.txt, the FFHQ numbers of the photos kept to judge by (with one in twenty, nothing is learnt from them), and what the
#   network starts from, weights/mobilenet_v3_large_v2.pth (https://download.pytorch.org/models/mobilenet_v3_large-5c1a4163.pth)
godot --path . res://$SURVEY/look_views.tscn -- --out=$DAY/views --seed=10000 --looks=10000 --views=3 --booths=7 \
    --backs=$DAY/crops/crops.npy                                                # 30 000 pictures of ours, 36 min
~/datasets/ffhq/.torch/bin/python $SURVEY/look_train.py $DAY/crops $DAY/views $DAY/look.pt                             # 22 min
HF_HUB_OFFLINE=1 ~/datasets/clip/.venv/bin/python $SURVEY/look_ties.py $DAY/crops $DAY/ties_by_eye.json $DAY/look.pt $DAY/look_ties.pt    # 10 min
PYTHONPATH=$HOME/datasets/ffhq/.onnx/lib/python3.12/site-packages \
    ~/datasets/ffhq/.torch/bin/python $SURVEY/look_export.py $DAY/look_ties.pt $DAY/face_traits.onnx     # (and its check beside it)
cp $DAY/face_traits.onnx assets/_universe/characters/human/face_models/
```

`look_ties.py` teaches the last output alone, whether a woman's hair is tied behind her head: our own pictures do not teach it (a bun's
front is a short cut's), and no label of FFHQ's says it. `ties_by_eye.json` is the few photos somebody looked at; it stays with them.
They were chosen among those whose hair reads short. Of 157 women taken at random (2026-12-26: 29 tied, 110 loose and long, 18 short) it
took one in eight of the others for tied, and `PhotoLook.tied()` weighs how much hair the photo shows with it: one in twenty now, for
three in a hundred fewer of the tied. (Laying a tied cut and a loose one on the photo, and keeping the nearer, told no better than that; nor
did where the hair shows: beside the neck, along the jaw, down to the photo's edge. 2026-12-29.)

What it learnt of beards on our own characters is put right by photos: `measure_beards.tscn` reads them, and 160 bearded men of FFHQ were told by
eye (2026-12-28), how long their beard is, whether their cheeks are bare and whether they wear a moustache alone. It says 14 mm of a
beard of 8 and 44 of one of 28 (`PhotoLook.BEARD_LENGTH_WORN`), and gave a full beard to six goatees in ten: the sideburns that `PhotoTraits`,
which learnt on photos, tells say it better (`BARE_CHEEKS`, `MOUSTACHE_ALONE`: fitted on 80 of them, right for 86 and 96 in 100 of the others).
All 160 wear a moustache: none could tell that a chin fuller than the lip is no moustache alone, and a beard worn under the jaw was shaved
off (2026-12-29). Nor is a day's growth as grey as the beard it would make: its white hairs do not show, and by the law of grown beards a man
of 58 had grains of salt on his chin (`STUBBLE_GREY`: 18 stubbles of men over 40 told by eye).

Learn it again when what it reads changes: the cuts' or the beards' shape (`HairGroom`, `BeardGroom`), a setting added to
`PhotoLook`'s lists, the creator's light. Our pictures come from `RandomLook`, half of them further than people wear.

### The shape a photo shows: the second network

`face_shape.onnx` (`FaceDetectNative.Shape`, read by `PhotoShape`) tells a face's shape from the picture itself, where its landmarks are
silent: how full its cheeks are, how its bones stand out. `FaceFit` weighs its word against theirs. What it learns from, and why, is
`shape_train.py`'s comment; how far it is believed, `shape_sure.py`'s.

```bash
DAY=$HOME/datasets/<day>; SURVEY=tools/character/face_survey; TORCH=$HOME/datasets/ffhq/.torch/bin/python    # (from the repository's root)
AVA=$HOME/datasets/ava256; HEADS=$AVA/real_heads; RELIEF="$HEADS/relief/kinds_shapes.json $HEADS/reader/corr.npz,$HEADS/reader/misread.npz"
.venv/bin/python $SURVEY/shape_metric.py $DAY/metric.npz                        # (needs ../real_heads' keys.npz)
.venv/bin/python $SURVEY/ava/develop.py $AVA/data $AVA/developed                # (Ava's photos come dark and greenish; the smiling ones too)
MARKS=$AVA/landmarks_developed.jsonl,$AVA/landmarks_smiles_developed.jsonl,$AVA/landmarks_between.jsonl      # (../real_heads/README.md, 10.)
.venv/bin/python $SURVEY/shape_crops.py <look_crops.py's labels.npz> $MARKS $DAY/shape <the photos the game is judged on>.txt      # 6 min
for i in 0 1; do godot --path . res://$SURVEY/look_views.tscn -- --out=$DAY/faces --seed=$((600000 + i * 10000)) --looks=6000 --views=3 \
    --booths=6 --face --size=340 --backs=<look_crops.py's crops.npy> & done; wait          # 36 000 pictures of ours
.venv/bin/python $SURVEY/shape_crops.py --drawn $DAY/faces <face_landmarker.task>          # (where their landmarks lie)
marks() { for i in $(seq 0 7); do godot --headless --path . res://$SURVEY/shape_marks.tscn -- --in=$DAY/shape/$1.f32 --out=$2 --part=$i/8 $3 & done; wait; }
marks marks $DAY/fits/photos; marks people $DAY/fits/people                     # what landmarks say of FFHQ's and of Ava's, 40 min
#   (which also tell the means of each sex and origin: ../real_heads/README.md, 11.; the labels are told over them before the network learns)
DAVID="$TORCH tools/character/real_heads/david.py <normal-model-vitl16_384.onnx>"                   # what light says of each: 7 a second
$DAVID $DAY/shape/relief --side=256; $DAVID $DAY/shape/relief_people --side=256; $DAVID $DAY/faces --drawn=340 --every=3
.venv/bin/python tools/character/real_heads/smile_keys.py ways                  # how one's smile is not another's
.venv/bin/python $SURVEY/shape_relief.py learn $RELIEF $DAY/shape/people.f32,$DAY/fits/people,$DAY/shape/relief_people $HEADS/relief/errors.npz
.venv/bin/python $SURVEY/shape_relief.py tell $RELIEF $DAY/shape/marks.f32,$DAY/fits/photos,$DAY/shape/relief $HEADS/relief/errors.npz $DAY/fits/both
.venv/bin/python $SURVEY/shape_relief.py maps $DAY/shape/marks.f32 $DAY/shape/relief $DAY/shape/maps.npy
$TORCH $SURVEY/shape_train.py $DAY/faces $DAY/shape $DAY/metric.npz <torchvision's convnext_tiny.pth> $DAY/shape.pt \
    --relief=$DAY/shape/maps.npy --marks=$DAY/fits/both --relief-count=3 --epochs=7                                       # 1 h 03, 5 GB
smile() { $TORCH $SURVEY/smile_seen.py learn $DAY/shape.pt $DAY/shape $DAY/fits $DAY/smile_seen.npz; }      # how much each photo smiles, 2 min
smile
marks marks $DAY/fits/photos --smiles=$DAY/smiles_photos.f32; marks people $DAY/fits/people --smiles=$DAY/smiles_people.f32       # 40 min
smile                                                                           # (and what a smile leaves in faces fitted knowing it)
.venv/bin/python $SURVEY/shape_sure.py $DAY/metric.npz $DAY/shape $DAY/smile_seen.npz $DAY/sure.npz $DAY/shape.pt.people.npz    # its worth
PYTHONPATH=$HOME/datasets/ffhq/.onnx/lib/python3.12/site-packages \
    $TORCH $SURVEY/shape_export.py $DAY/shape.pt $DAY/metric.npz $DAY/sure.npz $DAY/smile_seen.npz $DAY/face_shape.onnx    # (and its check)
cp $DAY/face_shape.onnx assets/_universe/characters/human/face_models/
#   ../real_heads/misread.py again, with this smile_seen.npz (its README, 10.), then
godot --headless --path . res://$SURVEY/pack_face_fit.tscn -- --smiles=$DAY/smile_seen.npz --misread=$HEADS/reader/misread.npz
```

(The first time nothing says how much a photo smiles, and the landmarks of all are read as a face at rest's. The faces the network learns
from are better fitted knowing it: once it is told, `shape_relief.py learn` and `tell` may be run over those and the network taught on.
Two more passes so, on 2026-12-29, told no more of strangers: 0.321 of a face at rest for 0.324, 0.194 of one that smiles for 0.204.)

FFHQ's people were nobody's head: a photo's landmarks alone said something of them, and hardly anything of a nose or of a cheek. DAViD
(`../real_heads/david.py`), a network taught on drawn people, reads which way the skin faces at every pixel, and `shape_relief.py` turns that
into a face of ours. It learns how DAViD errs on Ava-256's people, whose heads are known, before it is believed on anybody else's photo
(`shape_relief.py kinds`, `looks.tscn`, then `learn`: its own comment). It is too large for the game (1.7 GB): it teaches the game's.

What it is worth (2026-12-28). None of Ava-256's 256 people taught it: they tell what it says of a stranger. From one photo from the front, of
what sets a face at rest apart from those of people like it, the landmarks alone tell 0.34, and 0.30 of its relief; with the network's word
0.42 and 0.39. Smiling, 0.23 and 0.18, then 0.30 and 0.25. DAViD's own reading of the same photos tells 0.44 of the relief at rest: a photo
from the front shows no more of how far forward a face stands. On NoW's 20 scans, which taught nothing, the face made of
one photo from the front is 1.15 mm from the person's, for 1.41 of the usual face of their sex, age and origins (`eval_now.py`, their size
left aside; 1.36 for 1.68 with it): 18 % nearer, where the network taught on our drawings alone made it 11.

Taught too from three quarters of the captured people (`--people=12 --fold=0`), it told no more of the others: 0.35 of their relief for 0.36.

When the keys move (`../real_heads/keys.py`), or the law of faces, all of it is to do again: what each picture teaches is told in their ways.
(The game's own was taught in three goes: seven passes, then two more each time the heads were put right, at a rate of 6e-5: hair taken for
jaws, then the mouths; its last layer is carried to the new keys first, and starts nearly where it was.)

**A smile is not a shape.** Four photos in five of FFHQ's smile, and neither the landmarks' fit nor the network had seen a smile apart from
the face that wears it. By both together, a whole smile widened the mouth and the nose by a deviation of people (+1.2 and +1.0), thinned the
upper lip (-0.6) and shortened the chin (-0.8).

So the first thing the network tells of a photo is how much it smiles (`smile_seen.py`), and the rest goes by it: what a smile does to
the landmarks and to what the network reads is taken off, as much as the photo smiles; and as everyone smiles in their own way, what is left
is believed less, the landmarks' word (`../real_heads/misread.py`, a kind of reading of its own) and the network's (`shape_sure.py`, learnt at
rest and in a smile). With one word for all photos, somebody who smiles was given a face further from theirs than need be: of the relief that
sets a face apart 0.20 was told, and 0.25 is now; and a face at rest, no longer told as if it might smile, gains too (0.38, then 0.39).

What a whole smile still leaves in the faces: 0.14 of a deviation of people, over all their measures (0.25 before), on FFHQ's as on Ava-256's,
whose faces at rest are known: the nose 0.2 narrower or as it was, the eyes 0.1 more open. One person's face made of a photo at rest and of one
that smiles are 1.5 mm apart, two people's 3.4. To tell it again:

```bash
TOLD="$HOME/datasets/ffhq/.onnx/bin/python $SURVEY/smile_seen.py told assets/_universe/characters/human/face_models/face_shape.onnx $DAY/shape"
$TOLD photos $DAY/told 10; $TOLD people $DAY/told                               # one photo in ten of FFHQ's: 0.1 s each
after() { for i in $(seq 0 7); do godot --headless --path . res://$SURVEY/shape_marks.tscn -- --in=$DAY/told/$1.f32 --out=$DAY/after/$2 \
    --told=$DAY/told/told_$2.f32 --part=$i/8 & done; wait; }
after marks photos; after people people
.venv/bin/python $SURVEY/smile_seen.py left $DAY/metric.npz $DAY/shape $DAY/told $DAY/after
```

(Learnt again over fits made with the moves it wrote, it adds to them what is still left.) The smile is told once: what it leaves in the
network's word is taken off before the fit, by as much as the network itself says the photo smiles. Left to be found with the face, by both
words, the smile the fit chose was another, and the mouth and the nose went narrower for it (by 0.5 of a deviation; 2026-12-28).

**Nor is a turned head another shape.** The network learnt from photos of all angles and tells which way a head looks, but what it says of a
turned one was taken for a word from the front: of the whole of a face, by itself, it told 0.39 of what sets it apart from the front, 0.24
at 28 degrees and 0.10 at 45. `shape_sure.py` learns its worth at each angle ("turned", "aside"), `shape_export.py` puts them together by
how far the head is turned, as `FaceFit` does the landmarks' errors (`TURNS`): 0.37 and 0.30.

What the game makes of photos of Ava-256's people, of what sets a whole head apart from the usual one of people like it (their photos taught
the errors at each angle, none the network): from one photo turned a little 0.38 (180 photos), where it was 0.26; from one at 45 degrees
0.27 (120), where the head was further from the true one than the usual face is. With a photo from either side beside the front one 0.43
(119 people, 3.14 mm), for 0.35 of the front one alone (3.35) and 0.37 when only the landmarks of the others counted; the usual face is
4.25 mm off.

**The outline, gone.** Where a face ends on its photo was read along 14 rays, and our head's edge brought there. It helped while the shape came
from landmarks alone; beside this network it took the heads further from the true ones, on photos at rest, smiling, dark, warm or blurred
(292 photos of people whose heads are known, 2026-12-28).

### The lines, the dimple and the make-up a photo shows: the third network

`face_lines.onnx` (`FaceDetectNative.Lines`, read by `PhotoLines` and `PhotoMakeup`) is three small networks in one file: how deep the lines
of each zone of a face are, at rest; what dimple its chin has, how deep and how high; what its eyes wear. What each learns from, and why, is
the comment of `lines_read.py` and of `makeup_read.py`; what was told by eye, `chins_told.json` and `eyes_told.json` (FFHQ's numbers alone).

```bash
DAY=$HOME/datasets/<day>; SURVEY=tools/character/face_survey; TORCH=$HOME/datasets/ffhq/.torch/bin/python    # (from the repository's root)
LABELS=<look_crops.py's labels.npz>; FFHQ=<FFHQ's photos>; NET=<weights/mobilenet_v3_large_v2.pth>
.venv/bin/python $SURVEY/lines_read.py targets <lines_train.py's people.npz> $LABELS <lines_law.py's ours.npz> <adults_lm.npz> $DAY/targets.npz
.venv/bin/python $SURVEY/lines_read.py crops $LABELS $FFHQ $DAY/targets.npz $DAY/faces.npy                  # 14 GB
.venv/bin/python $SURVEY/lines_read.py chins $LABELS $FFHQ $DAY/chins.npz
.venv/bin/python $SURVEY/makeup_read.py crops $LABELS $FFHQ $DAY/eyes.npz
$TORCH $SURVEY/lines_read.py learn-lines $DAY/targets.npz $DAY/faces.npy $NET $DAY/lines.pt
$TORCH $SURVEY/lines_read.py learn-chins $DAY/chins.npz $NET $DAY/chin.pt
$TORCH $SURVEY/makeup_read.py learn $DAY/eyes.npz $NET $DAY/eyes.pt --told $SURVEY/eyes_told.json
PYTHONPATH=$HOME/datasets/ffhq/.onnx/lib/python3.12/site-packages \
    $TORCH $SURVEY/lines_read.py export $DAY/lines.pt $DAY/chin.pt $DAY/eyes.pt $DAY/face_lines.onnx         # (then its check)
cp $DAY/face_lines.onnx assets/_universe/characters/human/face_models/
```

What it is worth (2026-12-28), on photos it never saw. The lines go with those traced at 0.85 on the forehead, 0.80 beside the mouth, 0.73 at
the eyes' corners, 0.35 where people have few (cheeks, lips): by the age alone everybody of forty had the same ones. A plain dimple is seen
87 times in 100 and one that is not there 3 in 100; its kind is right 72 times in 100, its height 2.9 mm off. Of 384 women's eyes told by
eye, a line or none is right for 86 in 100, a shadow or none for 83, and none of 145 bare pairs was given a full line; the colour of
a shadow is right for four in ten only, the others taking one next to it.

Learn it again when the lines are drawn otherwise (`../skin_detail/make_face_lines.py`, `skin_details_lines`), the dimple
(`human_skin_cleft.gdshaderinc`: `cleft_measure.py` first) or the make-up (`makeup_read.py law` then prints `PhotoMakeup`'s constants).

### Somebody with glasses

Every reading here leaves people with glasses out, and so did what the three networks learnt from: nobody with a pair on had been tried
until 2026-12-29. Behind the glass hardly a line about the eyes is found, so that people of 50 to 60 had the wrinkles usual at 30 (0.18,
where people of that age without have 0.61); the light on the lenses gave blue eyes to 31 Black and Indian people in 100; four lines
drawn along the lashes in five were missed; and the skin was read a little too dark.

`PhotoLines` tells the glasses by that silence, and by the network's own doubt of it: 97 pairs in 100, and one on 2 bare faces in 100. The
zones they hide are then left to the age that the others tell, and the forehead is read deeper (0.50 at 50 to 60). How far an iris is
believed against the odds of its people has a limit, on every photo (`PhotoAppearance.EYE_FAMILY_SURE`), and brown is a little likelier
behind a lens than it looks. A line and a mascara are drawn at smaller odds (`PhotoMakeup.GLASSES_TAKE`): 6 lines in 10 are found, and one
is drawn on 2 bare eyes in 10. The player is asked to take them off all the same (`FacePhotoCheck.Problem.GLASSES`): whoever has more or
fewer lines about the eyes than is usual, or a shadow on the lids, is not told through them. The game has no glasses to wear.

```bash
python $SURVEY/glasses_law.py photos glasses.txt            # 560 photos with a pair on, by their numbers (glasses_told.json)
# (in ~/datasets/ffhq) .venv/bin/python tools/fetch_adults.py --keep glasses.txt, then landmarks.py on them, in that order
ONNX=$HOME/datasets/ffhq/.onnx/bin/python
$ONNX $SURVEY/glasses_law.py read glasses_lm.npz $HOME/datasets/ffhq/features/json $LABELS $FFHQ read.npz
python $SURVEY/glasses_law.py law read.npz measures.json    # (measure_photos.tscn's, of the same people: the colour of their eyes)
```

### Is it that person?

`photo_likeness.tscn` makes characters from a list of photos as the creator does -- from the photo alone, then drawn, looked at and
put right (`PhotoMirror`) -- and draws each at its photo's own angle, so that one lies over the other; `photo_likeness.py` compares.

```bash
godot --path . res://tools/character/face_survey/photo_likeness.tscn -- --list=photos.tsv --out=DIR --front
python3 photo_likeness.py DIR [DIR before] --sheet sheet.jpg --front
```

It prints, per photo and per time the character was drawn, how far its brows and lids (`PhotoMirror.gap_of`: 0 the same, 1 a
stranger's), its hair and its brows' darkness still are, and how the hair was combed. Take photos the network never learnt from (FFHQ numbers that are 7
modulo 20), as people take them: turned a little, dim, smiling a little. The photos of the older studies, all from the front and well
lit, were kinder than players': a bench on them said all was well where a man seen from three quarters came out as somebody else
(2026-12-25).

The skin's grain, pores and lines and the face's own shade come from `tools/character/skin_detail/`
(`make_skin_grain.py`, `bake_face_pores.py`, `make_face_lines.py`, `bake_face_ao.py` and, for the inside of the mouth,
`bake_mouth_shade.py`; the last two run by Blender).

### Expressions and mouths

`photo_pairs.tscn ... --express=smile,laugh,angry` (or `all`) also takes each face holding `FaceLife.EXPRESSIONS`.

- **How far a face moves**: `expression_measure.py` puts our expressions beside those of RAVDESS' 24 actors, tracked. Weighed
  by eye, ours drew the brows of an anger 10 mm down over shut lids (the actors: 4 mm, their lids wider open), those of a
  laugh lower (theirs rise), and a sadness raised the inner brows 8 mm. A held expression is set at about 1.4 times the
  actors' mean over a clip: their emotion at its height. The smiles are people's own, in 3D (`../real_heads/README.md`), and come out
  within 1 mm of the actors' joy at the mouth's corners, the nose's wings and the lids (they part the lips by 2 mm more: the
  actors were speaking).
- **What a smile draws beside the mouth**: `fold_measure.py`. On 240 smiles of people of 18 to 27 the fold from the nose to the mouth is a
  soft one: its shade spreads over 3 to 4 mm on each side, takes a fifth to a quarter of the light with the lips shut and a third on the
  teeth, two thirds as much of the red as of the green. Past 48 it is there at rest, and a smile adds little. Ours was a relief, whose
  far side caught the light in a pale ridge that no photo has.
- **How far the lids go with the eyes**: `gaze_lids.py`. On 22 600 adults of FFHQ seen from the front, one in eleven looks down, and eyes
  that do are half as open: read as the face's own, a character kept for good the lids of somebody who looked at their screen when the
  photo was taken. `PhotoGaze` puts them back on the camera. Shut eyes, and those a laugh or the sun narrows (one in twenty-five), get what is
  usual at that age.
- **What a mouth shows**: `mouth_measure.py`. On 520 smiles and laughs of FFHQ the front teeth are 1.35 times as bright as the
  skin (red over green 1.25 to 1.3), half of that at the canines, a tenth at the corners, where a smile shows the dark inside of the
  cheeks (`../skin_detail/bake_mouth_shade.py`); the tongue is 0.66, the gap between
  them 0.45. Before `human_mouth.gdshader`, ours were 2 all along the row, the tongue 1.07 and the red of a sweet. Beside a dark
  skin the photos' teeth are 2.1 times as light as the cheek and the tongue 1.2 times (ours were 3.8 and 2.9).

- **What made-up eyes show**: neither how dark the lashes are nor how wide. A bare eye's are as black as a line drawn along them, and
  two millimetres of them; the shade of an eye set deep passes for a dark shadow, a blue light for a blue one. Measured so, 13 women of 34 who
  wore no line were given one (2026-12-28). A network shown both eyes tells it instead (`makeup_read.py`, above). `lids_measure.py photos` reads
  the lids of FFHQ's women, made up and bare, against their skin and `lids_measure.py law` prints what `PhotoMakeup` tells the colour of
  a shadow by: the hue the lids would have bare, by the skin's lightness, the origin and the light that the white of the eyes shows.
- **What the lips show**: how red bare lips are over the cheeks depends on who wears them (ln r/g: European men 0.42, women 0.46, East Asian 0.49
  to 0.71, Indian 0.27 to 0.42, Black 0.04 to 0.19: FFHQ's medians), and from one person to the next (0.25): the faces' complexions hold
  both (`../complexion/README.md`, step 5). A lipstick's shine is the lower lip's brightest 2, 5 and 0.5 % over its middle (`lip_paint_shine` and `lip_paint_roughness` of
  `human_skin.gdshader`).
- **Where it lies**: `eye_field.py photos` (450 women made up, 450 bare). The mean of the ones less that of the others is no shadow:
  it is the line, the lashes and the shadow at once, darkest at the eye's outer corner, and a shadow painted by it was three times
  too dark there. Told apart face by face -- what goes with the light of the lid's middle, what with the lashes' line -- the shadow
  lies over the middle of the lid and fades before both corners; the dark under the eye goes with the line, by half of it, and hardly
  with the shadow. What shows of each on the photos was brought to the face's square as `eye_field.py correct` does the skin's:
  `SHADOW_SPOTS` and `SMUDGE_SPOTS` of `human_skin_detail.gdshaderinc`.
- **How a mouth is held**: `mouth_measure.py corners`. Let go, as people are scanned (Ava-256, 400 corners of women) and as our
  heads are made, the corners of a mouth are 1 mm lower than its line 8 mm inside. On photos of women of twenty who do not smile
  (FFHQ, 120 corners) they are 0.3 to 0.4 mm higher; past 45, 0.3 lower. Ours, let go, looked sad and older than they were:
  `FaceLife.HELD` holds them. The dark there (`../vitruvian/hollows.py`) runs out nearly level, 0.39 of the cheek's light at 2 mm,
  0.60 at 4, 0.72 at 6 (ours 0.40, 0.59, 0.80), as red as photos have it (ln r/g over the cheek 0.76, ours 0.78).
- **What the lips do with a voice**: `speech_measure.py` (RAVDESS' 24 actors, 1 430 takes, voice and tracked face). Ordinary
  speech parts the lips by 1.9 mm (median), 12 mm at the widest; a "b" shuts them; they are 33 to 67 ms ahead of the sound.
  A sound tells a quarter of what the lips do, even to a neural net trained on these takes: `MouthSpeech.of_bands` keeps to
  phonetics' own rules, checked on the mean of the 24 actors saying the same sentence -- its width follows theirs at 0.85,
  its opening at 0.6 to 0.7, as wide as theirs. The mouth used to open by the voice's level alone.
- **What a face does for nothing**: the same tool. The brows wander by 0.35 mm on a silent face and 0.8 on a speaking one, the
  corners of the lips by 0.55 and 1.4, each forgetting where it was in about 0.3 s; speaking, one blinks 26 times a minute.
  The two halves of a face are not as strong: `CharacterAppearance.lopsided`.

### Where a brow's hairs are

`dump_landmarks.tscn`'s landmarks say where a brow is, not where its hairs run: from face to face the middle of the hairs spreads
2.8 mm at the tail, the landmarks 1.5 (800 people of FFHQ). A brow put where its landmarks were came out as everybody's, flatter
than an arched one, lower than a high one. `PhotoBrows.line` finds the hairs by themselves: how high over the eyes they run at
five places from the tail to the head, on a photo as on a character drawn, each so many millimetres out from the middle of the
eye. (Read at the landmarks' own places, which are 2 mm further out, up to 4, on a head of ours, at rest, than on the photo of
somebody who smiles, every tail of ours was compared with a place where the photo's was higher: they all came out flat, and faces
hard.) What a face's own line is, what each style of the catalogue adds to it and what the sliders do simply add up
(`brow_lines.py` makes both tables; what is left from one face to the next is 0.2 to 0.4 mm), so the style and the sliders are
solved for the photo's line at once (`PhotoBrows.laid`) and `PhotoMirror` has only the face's own line left to read off its
drawings. The brow's masses are put right the same way: what the drawings read over what the tables say is the face's, and is
taken off what the photo's brow is asked. Keeping the round that read the nearest instead was keeping the luckiest reading. (Since
2026-12-28 a character is compared holding its breath, and one drawing reads as the next: a style that was drawn is judged by what it
showed itself, and the last brows are chosen among those drawn. By the tables alone a dark-haired man got brows that are his on other
heads and end too soon on his, when the right ones had been drawn: of 25 people the tail's mass is 0.012 off the photo's, for 0.016.)

How dark a brow looks is also its photo's doing. In a light that comes from all sides, or on a pale print, the pupils and the nostrils
are pale too, and black brows look brown: 0.63 deep on the fifth of FFHQ's photos with the lightest hollows, 0.81 on that with the
darkest, for the same hair, sex, age and origins; 0.55 on Ava-256's, for people whose brows should read 0.72. `PhotoBrows.lit` tells it
by those hollows (`hollows`) and gives the photo's brows the depth an ordinary light would show (`brow_light.py` makes its constants from
`measure_photos.tscn --only=brows`). NoW, whose people are photographed several times, judged it: how deep one person's brows read moved
0.59 times as much as from one person to another, and 0.52 times once put right. Our own drawings are taken as they are: the tables were.

Nothing in the creator moved a brow's tail, and it is where brows differ the most: 2.4 mm from one person to the next, falling with age,
lower on men (over the brow's own middle, 22 mm out from the eye's: women -2.1 mm at 17-30, -3.3 at 45-58; men -2.3 and -4.5). Judged on
young women alone, whose tails ours have, it did not show; men and older people had a flat brow, which hardens a face. Hence a slider of
its own, told by the photo's hairs as the three others are; random people have the usual of their sex and age (`RandomLook`).

How far a brow goes was missed the same way, no measure looking past 22 mm: followed one by one from the arch outwards, FFHQ's
are still 0.39 (women) and 0.55 (men) as dark as at the arch 24 mm out from the pupil, ours were 0.22 and 0.35, and as thick
there as in their middle. A brow that stops square over the eye's corner coarsens a face more than one a little too heavy does.
They are grown to where people's go since (`hair_groom/groom.py`: `BROW_PAST`, `BROW_FULL`, `BROW_HALF`), a woman's to a point,
a man's as thick all along (`CharacterMaterials.FEMALE_PLUCKED`, `MALE_PLUCKED`: at the head and at the tail). Hairs that a brow
lacks are missing all along it, at its tail as in its middle (on photos the one weighs as much over the other whatever their
darkness).

How a brow starts was hidden by a mean. No two start at the same place, so that all of them together seem to come in over a
third of their length, and ours were grown so: each head faded out in a wisp by the nose. One by one, FFHQ's go from a fifth of
their darkness to four fifths in 7.5 mm (645 women's) and 8.5 (720 men's), one in five in less than 3; ours took 10 to 12,
then 7 and 8. Which was not all: a brow that comes in as fast as people's still began by a square end, for its first hairs are as many as
the others from where they start. Over the middle of the brow's darkness, 440 of FFHQ's faces are at nine tenths 17.5 mm out from the middle of
the face, ours were at 10.5 on men. `BROW_HEAD` (`human_hair_strands.gdshaderinc`) thins the first quarter; chosen by eye on thirty people beside
their studio photo, for the shade of the eye's socket is in every measure of a brow's head.

Every table of `PhotoBrows`, the styles people wear (`hair_stats.json`) and `RandomLook`'s brows are to be made again after such
changes of the brows' shape, in that order.

What colour a brow is goes by the hair's pigments, but not as a head of hair's: `brow_hue.py`, `CharacterAppearance.BROW_HUE`. A head's gold
comes of the many hairs light goes through; a brow is one layer of them on the skin, and those of fair people came out straw where photos'
are a grey brown.

Averaging photos laid over each other says nothing of how thick a brow is: each is measured on its own middle (`PhotoBrows.measure`'s
"thick"), or the mean of thin brows at different heights is one thick band -- what the catalogue's had been set on. A brow's head is
often paler than its body: read against the body's darkness it was found 1 to 2.5 mm too low, so it is read against its own.

## The hair people wear (random heads)

`assets/_universe/characters/human/hair_stats.json` is what `CharacterAppearance.random()` draws a head of hair from: per sex
and age band, eight families of cuts and how often each is worn; and, with `--brows` and `--who`, how often each style of
eyebrows is, by sex, age and origin (`"brows"`): a photo tells a brow's style only roughly, so it counts for every style it may
be, as much as it may (`measure_photos.gd`'s `brows_of()`; given to the nearest one alone, three women in ten wore the same).
The cuts are learnt from the hair's outline and strands on each photo (`PhotoHair`), which is how the photo-to-character read a
cut until its network (2026-12-25, above): learning these statistics again through it is still to do -- it would settle the
known limits below.

```bash
# photos.tsv: "<path>\t<female 0|1>\t<years>\t<yaw>", FFHQ adults facing the camera (|yaw| < 20), as many per sex and
# age band (400 each, every woman over 60: 3 045), heads under a hat left out (features/json: accessories' headwear,
# hair.invisible -- 237 of them; the reader takes a cap for a shaven head)
godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --list=paths.txt --out=m.json --only=hair
godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --list=m.json --out=cuts.json --only=cuts
python3 hair_stats.py cuts.json photos.tsv ~/datasets/ffhq/survey/hair.npz . --seen=seen.json
```

`--only=hair` takes ~7 s a photo on one core (ten lists side by side: an hour). `seen.json` is what the photos
cannot tell and an eye can: from the front, hair tied back reads as a short cut, and a hat the labels missed as a
shaven head. Contact sheets of the women read under 12 cm on top (229 of 1 355) gave 82 tied and 30 covered; of
the men read long and combed back, 3 tied. Women whose tied hair still reads long are not counted: the 4 % of
random women with tied hair is a floor (it was 3 %, and 21 % of the men, most of them in a bun).

What the statistics were wrong about (2026-12-13, 4 000 random heads before and after): men's hair on top had a
median of 12.4 cm, 63 % of them 10 cm or more, and 21 % wore it tied; now 3.2 cm, 28 % and under 1 %. The first
statistics came from a Python measure of the hair's outline; the library the reader matches against was drawn from
them, and held no short cut with a receding hairline -- so `hair_library_looks.tscn --short=200` adds short cuts
drawn evenly rather than from `random()` (pack them with the others' measures: `pack_hair_library.py`), and
`PhotoHair.match_cut(views, hidden_short)` takes what a man's front photo hides behind the head to be short.
Long hair had the same hole (2026-12-13): it lay flat on the skull, the tallest renders were the un-parted ones
combed back, every photo of full hair matched those, and the statistics held next to no centre parting -- so
`--long=240` adds long cuts worn loose, drawn evenly too (four in six parted), and long parted hair falls over the
forehead's corners (`hair_groom.gd`'s curtain). The library is 840 cuts: 400 of `random()`, 200 short, 240 long.
Render it again when the cuts' shape changes (`pack_hair_library.py` has the commands; the same cuts, taken from the
library itself, tell what the change alone does). On 2026-12-24, after the cuts were laid on the head, a head's hair is
0.15 eye distance narrower: read through the old renders the 184 photos of the study gave cuts 0.60 spread off their
photo's width for the women (0.36 for the hair's amount), 0.46 (0.28) through the new.
On 2026-12-25 again, after the partings, the swept fringes and the coily hair; then from 7 degrees over the face, as
photos are taken (`--rise=7`), and no longer from the creator's camera, 3 degrees under, whence the same hair stands lower
over the brows: seen as the photos are, the hair picked comes 0.55 spread off a man's (0.61 through the renders from
under; nearer on 65 heads of 96) and 0.64 off a woman's (0.68; 49 of 84).
After `hair_stats.py`: set `RandomLook.FRINGE_WOMAN` and `FRINGE_MAN_YOUNG` again (`test_random_heads_wear_a_fringe_or_none`:
15 % of random men, the young above all, and 27 % of women wear a fringe, FFHQ's 13 % and 26 %), and update the pinned NPC of
`test_character_appearance.gd` -- its hair, beard and brows alone may change: each theme is drawn from numbers of its
own (`RandomLook.Numbers`).

Known limit: of 36 men read at random, 5 with short hair still came out with a bob or long hair combed back
(thick short hair, a busy background); about one random man in five wears hair over the ears, twice what the
photos show by eye.

The parting is not read from the outline (2026-12-14): the renders nearest a photo's outline wear any parting, and
of 85 women with one on the photos noted by eye, 22 came out with theirs. `PhotoHair.parting()` reads it from the
way the strands run above the forehead (`FaceDetectNative.HairFlow`, the structure tensor the texture is read from):
hair slants away from its parting on either side, and the scalp's line shows between strands lying across. On those
photos the side is right for 71 of 85 (the middle, the image's left or right), and 48 of 67 heads without a parting
are read as such (hair combed back, curls). `match_cut` prefers the renders that wear the parting read and gives it
to the cut; cuts under `TIE_LENGTH` stay combed from the whorl. Through the whole chain (`photo_pairs`, the study's
70 women noted), 32 of 41 partings come out on their side (11 before) and 21 of 29 heads without one stay so (12);
the outline follows a little less (hair amount: r 0.85 to 0.82). A small or soft photo (a face under 200 px, a
sharpness under 0.2) still tells a parting's side (64 of 81) but not its absence, which is left unread there. The
statistics `hair_stats.py` draws random heads from were read before it: measure the photos again
(`measure_photos.tscn --only=hair`, then `--only=cuts`) for their partings to follow.
