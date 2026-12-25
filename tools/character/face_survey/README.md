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
   `regress.py train-views` does it over the same faces seen from the front and turned (`render_heads.tscn
   --random=2000 --flame --seed=7 --size=512`, then again with `--yaw=40` and `--yaw=-40`: the same seed, the
   same faces; also `--yaw=75` and `--yaw=-75` for true profiles, which MediaPipe finds on about half the faces):
   one regression per set of views holding the front, one turned view a side. On held-out FLAME faces: 1.80 mm
   from the front alone, 1.25 mm with a side at 40 degrees, 1.37 mm with a profile, 1.10 mm with both sides at 40
   (2.97 mm for the mean face). `pack_face_fit.tscn
   -- --npz=corr.npz --model=model_views.npz` ships it in `face_fit.res`, for the game's photo-to-character
   (`FaceFit`: the learned shape, the sliders fitted to it, then the landmark fit for the expression and pose).
6. `skin_measure.py`: relative skin numbers per photo (tone, redness, shadows, spots, creases, evenness).
   `eye_measure.py` (white of the eye against the skin, iris against the white, iris size) and `brow_measure.py`
   (height, darkness and mass of the brow's band at its head, body and tail) read the same landmarks on photos
   or on our renders (`photo_pairs.tscn`), to set the eye shaders and the bank's eyebrows on FFHQ's numbers.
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
   `shade_measure.py`: what colour a face takes in its own shade, on photos and on our renders: what `SHADE_TINT`
   (`human_skin_light.gdshaderinc`) is set on. Where the skin is a third as light as the lit cheek, ln(r/g) is 0.17 over it
   on 300 photos and 0.12 on ours (0.46 before: the picture's tone curve and saturation deepen what is dark).
   `hair_measure.py --grey`: the hair's lightness by age, on FFHQ (ages from ffhq-features) and on our random
   people (`photo_pairs.tscn --random=<seed>:<count>:-1:40`: those of 40 and over, with the run's `faces.tsv`): what
   the age hair greys from is set on (`CharacterAppearance.GREY_FROM_YEARS`, 44 give or take 10 from a person to the
   next, white 34 years later). FFHQ men's L\* (10th / median / 90th percentile): 6 / 21 / 48 at 40-50, 13 / 37 / 67
   at 50-60, 26 / 53 / 73 at 60-70; ours 16 / 20 / 39, 20 / 41 / 62 and 17 / 45 / 63 (n = 43, 21, 7; every one of
   ours past 50 was grey before, 42 / 54 / 64 at 50-60). Women's hair in photos is dyed: ours grey as men's. The
   ages are an estimator's, which white hair makes older: the photos' slope is, if anything, steeper than life's.
   `hair_measure.py --summary` on a `photo_pairs.tscn --random` run (landmarks first, features `-`): the bare
   forehead and the fringe of our random people beside FFHQ's, what how often a random head wears a fringe is set
   on (`CharacterAppearance.FRINGE_CHANCE`). Women with hair down to the brows (a bare forehead under 0.3 eye
   distances on the midline): FFHQ 16 %, ours 20 % (36 % before: `hair_stats.json`'s fringe is a mean over heads
   with one and without, and worn as drawn it gave nine women in ten a short one); men 4 % and 4 % (n = 64 and 56).
   Without a fringe our foreheads are the photos' (0.94 to 0.97 eye distances against 0.97).
   `variety_measure.py`: how much our random faces spread beside the photos of their origin, measure by measure
   (`photo_pairs.tscn --random=<seed>:<count>:<origin>`; `--tight 5` keeps the photos facing the camera, mouth
   shut): what `CharacterAppearance.RANDOM_FEATURES` are set on. The skull's proportions spread nearly as real ones
   do; the lips, the eyes' opening, the brows' height and the nose's width about half as much -- the bank keeps
   FLAME's first 50 directions. The creator has sliders for the lips, the mouth's width and the eyes' size (drawn
   narrowly since); none moved the brows' height, the lids' opening or the nose's width alone before
   `feature_keys.py` (step 12).
7. `measure_beards.tscn` + `beard_model.py`: the game's beard reading (`PhotoBeard`). The segmenter takes a beard
   for skin, so `PhotoBeard.measure` reads, in five zones (moustache, chin, cheeks, sideburns, neck), how much
   darker, less coloured and finer-textured they are than the upper cheeks; `beard_model.py` learns ridge
   regressions from those to FFHQ's facial hair labels (features/json, Azure's moustache / beard / sideburns), one
   from every measure for whether there is facial hair and one per zone from that zone's own (the labels go
   together, so only that tells a moustache from a beard), and writes their coefficients to `beard_model.json`.
   On 5 700 front photos (every bearded man, as many stubbled and shaven, 500 women), held out: facial hair or
   not AUC 0.94 (0.92 among men), MAE 0.11 on the labels' 0..1 (0.20 guessing their mean); the neck's measures
   tell nothing (the neck follows the beard's length).
8. Real faces, not our renders: `eval_now.tscn` + `eval_now.py` measure the photo-to-character's shapes against
   the NoW benchmark's scans (now.is.tue.mpg.de, after registering; its evaluation redone without the MPI
   libraries: crop, 7-landmark alignment, rigid ICP, scan-to-mesh distance; `metrical` keeps the face's size).
   On its 20 validation people (metrical, mean per person): the sliders fitted straight to the scans 0.71 mm (they
   can make real faces), the base face 1.96, the learned shape from the front 2.13 and from the front and both
   sides 2.12 (worse than nothing: learnt on our renders, it does not carry to real photos), the landmark fit
   alone from the front 1.78 (the game's since), with the sides 1.85. `eval_multiview.tscn` + `eval_multiview.py`
   ask the same without scans on the FEI face database (fei.edu.br/~cet: 200 people from profile to profile): how
   alike one person's shapes from separate photos are, and how well a shape explains a side photo it did not see.
9. The slider reader learnt on real faces (`ava/`): Ava-256 (Meta, CC BY-NC 4.0, github.com/facebookresearch/ava-256:
   256 people, a dome of calibrated cameras, a tracked 3D mesh per frame). `ava/fetch.py` takes only what is
   needed by HTTP range reads of its zips (626 MB, not the 4 TB package): per person two neutral frames
   (`EXP_neutral_peak`) seen from the front and about 45 degrees each way, with their meshes, head poses and
   cameras. `dump_landmarks.tscn` reads MediaPipe's landmarks on the photos as the game does; `ava/ava_prepare.py`
   places NoW's 7 alignment landmarks on Ava's topology and keeps its outer surface (no mouth bag); `ava/ava_targets.py`
   fits the creator's sliders to every mesh, for the man's and the woman's base (`eval_now.oracle`: 0.81 mm);
   `ava/ava_learn.py` learns a ridge from the photos' landmarks (aligned per view as `FaceFitNative.Read` does) to
   those sliders, per base and set of views, judges it on NoW (independent people) and `--export`s it for
   `pack_face_fit.tscn --reader=`. On NoW (metrical, 20 people): the reader alone 1.72 mm from the front, 1.64
   with both sides; half the reader and half the landmark fit (the game's until 2026-12-14) 1.61 from
   the front, 1.59 with the sides -- against 1.78 for the landmark fit alone and 1.96 for the base face.
   Since then the game fits the front photo's landmarks about the reader's sliders (`FaceFromPhoto.shape_of`, its
   ridge at `SHAPE_PRIOR` of its strength): halved with the reader, the fit no longer landed on its photo, and every
   face came out near the same one. `photo_pairs.tscn --overlay` shows it per photo (below); `shape_of`'s comment
   has the figures on FFHQ photos and on NoW through the whole chain.
   The targets are fitted with a ridge of 0.01 (`AVA_RIDGE`) over FaceFit's keys, the creator's nine nose sliders
   among them: with 0.001 FLAME's directions chased the meshes' details (rms 1.44 on NoW's scans, 7 % at their
   bounds) and the reader learnt those extremes -- a pointed nose on a webcam photo; the nose sliders bring the
   nose's error on the scans from 0.89 to 0.73 mm. With them: NoW 1.68 mm for the reader alone from the front,
   1.61 half and half.
10. The nose's bridge (`ava/ava_dorsum.py`): our nose sliders move the bridge's top or the whole lower nose, never its
    middle, so a hump or a scooped bridge was made of steps. `modes` measures, on Ava-256's meshes, the middle
    outline along the bridge minus our head's whose sliders were fitted to that mesh: the misses' first two
    directions (40 % and 21 % of their variance: a hump at the bridge's lower half, 0.83 mm a deviation; the bridge
    fuller at its top than at its bottom, 0.60 mm) go to `dorsum_modes.json`; `bank` makes them the shape keys
    `Nose_Dorsum_Hump` and `Nose_Dorsum_Curve` (3 deviations at a slider's end), then the bank is packed again.
    Only a profile shows them: read from the front or the 45-degree sides (learnt on Ava-256) they help nothing
    (NoW 1.61 mm from the front, 1.64 instead of 1.59 with the sides), so `FaceFit.PROFILE_KEYS` keeps them out of
    the reader; fitted to a NoW scan's own side outline they bring the nose from 1.45 to 1.30 mm (the nine older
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
    `variety_measure.py` shows the brows' gain (0.55 -> 0.70 of the photos' spread once drawn by
    `CharacterAppearance.RANDOM_FEATURES`) and next to nothing of the two others, which are judged by eye. A blink
    closes what the lid slider leaves (`CharacterAppearance.lid_room`).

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
   --direction Mouth_Lips_LowerAngle:- --cap BodyType_Emaciated:+:0.8 --cap Eyes_EyebrowsHeight:+:0.75
   --cap Nose_Width:-:0.75`.

## Face types per origin (random faces)

What `CharacterAppearance.random()` draws for an origin FFHQ shows enough of (`FaceTypes`, one
`<origin>_face_types.json` per origin: European, African, East Asian).

1. `ethnicity.py` (FairFace, `~/datasets/ffhq/.torch`): the origin FFHQ's adults read as -> `ethnicity.npz`; the photos
   of a group with p >= 0.7, no glasses, head turned < 25 deg -> `<origin>.json` / `.tsv` (sex, age, smile).
2. `fit_photos.tscn --origin=<i>` (headless, the creator's "From photos" fit over a base of that origin): per photo its
   FLAME, jaw and nose weights. The types in the game were made with the fit of 2026-11 (about the base face, half the
   reader's sliders); `fit_photos` now runs the game's present one (`FaceFromPhoto.shape_of`, about the reader):
   before making types again, measure the next step's bias with it too, and check the types against FFHQ as below.
3. `fit_bias.py`: renders of known random faces (`creator_survey.tscn --controls --no-types`) fitted the same way ->
   what the fit adds to any face (the nose's bridge sunk, the jaw moved...), taken off every photo. For the types
   only: off a player's photo it made the face worse against NoW's scans once the fit is about the reader (1.69 mm
   without, 1.96 with), what the reader gives our renders being what it knows of real faces.
4. `face_types.py --origin <name> --fit-bias <json> [--reject SEX:TRAIT:TYPE] [--min-photos N]`: per sex, trait and age
   band the types (k-means of the trait's landmark shapes), kept until they cover 70 % of the band. A sex under 600
   photos is left out (East Asian men: 300); Indian, Latino and Middle Eastern adults are too few in FFHQ: no file.
5. `render_types.tscn --origin=<i> --scale=2` renders each type for the review page.

Measured 2026-11-21 (MediaPipe, frontal neutral FFHQ photos of the same origin, the same seeds with and without
types): the types keep the variety (two thirds of the photos' in 2D, as FLAME alone) and widen the face by 0.2-0.9
sd, the women's most -- less once the fit bias is off; the rest is the photos' own (perspective, silhouette).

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
   skin's or the creator's light, the brows' assets, the lips' shading): the eyebrows' styles and shades
   (`PhotoBrows.STYLE_MASS_*`, `STYLE_DEPTH_*`, `SHADE_*`: the commands are in `photo_brows.gd`) and the lips' colours
   (`PhotoAppearance.LIPS_DRAWN`: `photo_pairs.tscn --plain="f25:1:25:2;f45:1:45:2;f30e:1:30:1" --sweep=lip_colour:0,1,...,15
   --bare`, then `measure_photos.tscn` on the fronts and, per colour, the lips over the cheek as
   `PhotoAppearance.lips_over_skin` gives them). `LIPS_NATURAL` and its spread are the same measure on photos of bare
   lips (the study's 166 fair-skinned FFHQ photos).

The skin's grain, pores and lines and the face's own shade come from `tools/character/skin_detail/`
(`make_skin_grain.py`, `bake_face_pores.py`, `make_face_lines.py`, `bake_face_ao.py` and, for the inside of the mouth,
`bake_mouth_shade.py`; the last two run by Blender).

### Expressions and mouths

`photo_pairs.tscn ... --express=smile,laugh,angry` (or `all`) also takes each face holding `FaceLife.EXPRESSIONS`.

- **How far a face moves**: `expression_measure.py` puts our expressions beside those of RAVDESS' 24 actors, tracked. Weighed
  by eye, ours drew the brows of an anger 10 mm down over shut lids (the actors: 4 mm, their lids wider open), those of a
  laugh lower (theirs rise), and a sadness raised the inner brows 8 mm. A held expression is set at about 1.4 times the
  actors' mean over a clip: their emotion at its height.
- **What a mouth shows**: `mouth_measure.py`. On 520 smiles and laughs of FFHQ the front teeth are 1.35 times as bright as the
  skin (red over green 1.25 to 1.3), half of that at the canines, a tenth at the corners; the tongue is 0.66, the gap between
  them 0.45. Before `human_mouth.gdshader`, ours were 2 all along the row, the tongue 1.07 and the red of a sweet. Beside a dark
  skin the photos' teeth are 2.1 times as light as the cheek and the tongue 1.2 times (ours were 3.8 and 2.9).

- **What the lips do with a voice**: `speech_measure.py` (RAVDESS' 24 actors, 1 430 takes, voice and tracked face). Ordinary
  speech parts the lips by 1.9 mm (median), 12 mm at the widest; a "b" shuts them; they are 33 to 67 ms ahead of the sound.
  A sound tells a quarter of what the lips do, even to a neural net trained on these takes: `MouthSpeech.of_bands` keeps to
  phonetics' own rules, checked on the mean of the 24 actors saying the same sentence -- its width follows theirs at 0.85,
  its opening at 0.6 to 0.7, as wide as theirs. The mouth used to open by the voice's level alone.
- **What a face does for nothing**: the same tool. The brows wander by 0.35 mm on a silent face and 0.8 on a speaking one, the
  corners of the lips by 0.55 and 1.4, each forgetting where it was in about 0.3 s; speaking, one blinks 26 times a minute.
  The two halves of a face are not as strong: `CharacterAppearance.lopsided`.

## The hair people wear (random heads)

`assets/_universe/characters/human/hair_stats.json` is what `CharacterAppearance.random()` draws a head of hair from:
per sex and age band, eight families of cuts and how often each is worn. It is learnt through the game's own photo
reader, so that a random head wears what a photo of somebody would have been read as:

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
After `hair_stats.py`: set `CharacterAppearance.FRINGE_CHANCE` again (`test_random_heads_wear_a_fringe_or_none`:
14 % of random men and 27 % of women wear a fringe, FFHQ's 13 % and 26 %), and update the pinned NPC of
`test_character_appearance.gd` -- its hair alone may change (a new field or family must not move the look's own
draws: women over 60 keep theirs apart).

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
