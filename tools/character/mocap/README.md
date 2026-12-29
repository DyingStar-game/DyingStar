# Multi-camera motion capture

Turns a move filmed by several fixed cameras into an animation of our character, with no body model and only
freely licensed tools: rtmlib / RTMPose (Apache 2.0) for the 2D points, OpenCV, SciPy, NumPy.

```
videos (one per camera) --sync.py--> session.json --detect2d.py--> <cam>_kp2d.npz
   calibration take (ChArUco boards) --calibrate_charuco.py--> calibration.json (once per camera set-up)
   take + calibration --triangulate.py--> <take>_kp3d.npz --(Godot) flowhmr_preview.tscn --keypoints=--> Animation
```

## Set-up

A virtual environment outside the repository (the FlowHMR one pins another torch):

```sh
uv venv --python 3.10 ~/developpement/sources/mocap-env
uv pip install --python ~/developpement/sources/mocap-env/bin/python rtmlib "onnxruntime-gpu>=1.20" \
    nvidia-cudnn-cu12 nvidia-cublas-cu12 nvidia-cuda-runtime-cu12 nvidia-cufft-cu12 nvidia-curand-cu12 \
    scipy numpy opencv-python
```

`ffmpeg` / `ffprobe` must be on the PATH. The models (YOLOX-m, RTMW-x-l 384 x 288) download on first use.
The commands below run from this folder (the scripts import mocap_common.py from here), with:

```sh
cd tools/character/mocap
PY=~/developpement/sources/mocap-env/bin/python
WORK=~/Videos/Cam4k/mocap
```

## Filming

Measured with 4K cameras whose lens sees about 70 deg across (f ~ 2700 px), four of them.

**Where the cameras go**

- One in each corner of the room, all aimed at the same spot in the middle (tape a cross on the floor), about
  90 deg apart around it.
- **Every camera sees the whole body all the time**, feet to raised hands, with about 10 % of margin at the top
  and bottom. A camera that cuts the head leaves the head to the others: two cameras facing each other then
  measure its depth badly, and the 3D trembles.
- Distance: about 3.2 m from the middle in landscape (2.6 m of height in the picture). In a smaller room, turn
  the cameras to portrait at about 2 m (enough for moves on the spot, +-0.7 m). A camera that stores its portrait
  pictures lying on their side (no rotation in the file) is fine: detect2d.py stands each view upright itself.
- **Around the person, not on one side.** Each side of the body needs a camera that sees it: with no camera on
  the person's right, every view guesses the right hip and shoulder from an angle, each a few centimetres
  differently. Check from above that the four cameras surround the circle, about 90 deg apart.
- Heights alternate: two cameras diagonally opposite at 2.0-2.2 m, tilted about 15 deg down (they see the
  shoulders, the hands and the top of the feet), the other two at 1.2-1.4 m. Every pair of neighbours is then
  one high, one low, and the cameras facing each other are no longer on one line.
- The moves stay in a circle of about 1.5 m (tape it); check on every camera that the feet and the raised hands
  stay in the picture at its edge.
- Fix the cameras firmly. One that moves, even slightly, needs the calibration take again.

**Settings, the same on every camera, locked**

- **Electronic stabilisation OFF**: it re-frames the picture all the time, the calibration no longer holds.
- Lens correction ("linear", "superview"...) off: the calibration measures the distortion.
- Fixed zoom (no digital zoom), fixed focus, manual exposure, ISO and white balance.
- 60 fps if the camera can, shutter 1/250 s or faster (1/500 s for fast moves): needs a lot of soft light, no
  window behind the person.
- Sound recorded on every camera: the takes are synchronised by it; clap at the start of each take.
- Fitted clothes that stand out from the room, elbows, wrists and ankles visible.
- Hands: RTMW reads the whole body at 288 x 384, so detect2d.py reads each hand again on a crop of the frame at
  its filmed size. Fingers are only as good as the hand's pixels: 70-190 px in 1080p at 2 m is enough for a hand
  opening or closing, not for finger detail; for takes where the fingers matter, bring cameras closer to the
  hands or film in 4K (the body needs no more than 1080p), 30 fps being enough. Two cameras at least must see each
  hand: what a single one shows, or none, is only bridged by what a hand and its forearm can do.

## The ChArUco boards (A4 printer)

A ChArUco sheet is a chessboard whose white squares hold ArUco markers: every corner is found by name, sub-pixel
precise, even when the sheet is half seen or tilted. Print five A4 sheets:

```sh
$PY charuco_board.py --out $WORK/board          # sheet_0.svg ... sheet_4.svg + board.json
```

- Print at **100 % / actual size** (never "fit to page"), on matte paper. The 100 mm bar in the margin checks the
  scale; **measure a square with a ruler** (45 mm if the print is right) and give that to the calibration.
- **Near board**: sheet 0 alone, glued flat on a rigid board (5 mm foam board, MDF, dibond; not corrugated
  cardboard, it warps).
- **Large board**: sheets 1-4 glued 2 x 2 on one rigid board of about 60 x 42 cm. They need not be lined up: the
  calibration measures where each one sits. They must be flat and never move once glued.

## Calibration (once per camera set-up)

Film one calibration take at the start of the session, the four cameras recording, then touch nothing:

1. A loud clap (sound sync).
2. **Lenses, about 30 s per camera**: in front of each camera, the near board **50-80 cm** from it, moved
   slowly over the whole picture (centre, the four corners, the edges) and tilted up to 60 deg in every
   direction, with pauses. Close and tilted pins the focal length (at 1-1.6 m an A4 sheet leaves it +-20 px).
3. **Cameras, about 1 min**: in the middle, the large board (or the near one, carried to about 2 m from each pair
   of neighbouring cameras), turned by steps so that two neighbouring cameras see it at once, at several heights.
   **Pause about one second at each step**: only a still board counts (the sound syncs the cameras to about a
   frame, a moving board would sit at a different place in each).
4. **Floor, about 3 s, optional**: the large board lying flat in the middle, still. Without it, the floor is
   taken from the feet of the --body takes.

The lenses stay valid from one session to the next while zoom, resolution and mode do not change; a camera that
moved needs steps 3 and 4 again.

```sh
$PY sync.py --take calib --out $WORK --root ~/Videos/Cam4k --index 0
$PY calibrate_charuco.py $WORK/calib --board $WORK/board/board.json --square-mm 45.0 \
    --out $WORK/calibration.json --height 1.86 [--body $WORK/Idle_Loop ...]
```

It prints, per camera: the lens fit (a few tenths of a pixel), whether every part of the picture saw a corner,
the bundle error (well under a pixel), where the camera stands, and where the floor came from. `--body` adds the
person's joints of takes already through detect2d.py: they tie cameras no board linked and give the floor from
the feet; `--height` only checks the metre against the eye height. `selftest_charuco.py --work <tmp>` renders a
known 4-camera room and checks the whole chain (about 8 min; points come back within a millimetre).

**The floor in a take of its own** (the board lying still, nothing else moving), and a second floor for the same
cameras (a treadmill's belt):

```sh
$PY calibrate_charuco.py $WORK/calib --board ... --square-mm 45.0 --out $WORK/calibration.json --floor-take $WORK/floor
$PY calibrate_charuco.py --board ... --square-mm 45.0 --refloor $WORK/calibration.json \
    --floor-take $WORK/floor_treadmill --out $WORK/calibration_treadmill.json
```

A board on the floor across the room is too small for the usual detection (markers 15-20 px wide): in a floor
take each camera's frames are averaged into one picture and the board is read by its geometry, so two cameras
that see its face are enough. `--refloor` keeps the cameras and lays the world on the other board; it prints how
far and how tilted that floor is from the first.

**A camera that turned on its mount after the calibration** (bumped, its tripod head slipped): the still room
tells by how much, no new calibration take is needed while it only turned.

```sh
$PY calibrate_charuco.py --board ... --square-mm 45.0 --reaim $WORK/calibration.json \
    --from-take $WORK/floor --to-take $WORK/walk --out $WORK/calibration_walk.json
```

It prints, per camera, how far the room shifted in the picture and what is left once the turn is taken off (about
a pixel: fine; several: the camera also slid, calibrate again). The tell-tale of a moved camera in triangulate.py
is one camera's body error several times the others', growing towards the feet or the head.

**A calibration take that did not follow the steps** can still serve, with what an earlier good one measured:

```sh
$PY calibrate_charuco.py $WORK/calib --board $WORK/board/board.json --square-mm 45.0 --out $WORK/calibration.json \
    --lens-prior <earlier>/calibration.json --centre fit --eye-height 1.795 --body-step 10 \
    --body $WORK/take_01 $WORK/take_10 $WORK/take_11 ...
```

- `--lens-prior`: the board stayed in the middle of the pictures. The distortion is taken from an earlier session
  with the same camera model (it does not depend on the resolution) and only the focal length and the centre are
  fitted; `--centre fit` then keeps that centre in the bundle adjustment (left free, it drifts by hundreds of
  pixels and the floor comes out tilted: feet 5 cm under it at one end of the room).
- `--body` with no board seen by two cameras at once (the board never paused): the cameras are tied by the
  person's joints alone, so pass takes where the person moves across the room, and the metre comes from
  `--eye-height`, the eye height an earlier board-scaled calibration printed for that person.

Without boards, `calibrate.py` calibrates on the person alone, far less precisely (about 10 px on a 4K picture):

```sh
$PY calibrate.py --out $WORK/calibration.json --height 1.80 $WORK/calib_1 $WORK/calib_2 ...
```

## One take

```sh
$PY sync.py --take Idle_Loop --out $WORK --root ~/Videos/Cam4k --index 0     # or list the videos
$PY detect2d.py $WORK/Idle_Loop/session.json                                  # ~45 s per 20 s view, RTX 2060
                                                       # stands each view upright, kept in session.json;
                                                       # reads each hand again on a full-resolution crop
$PY triangulate.py $WORK/Idle_Loop --calibration $WORK/calibration.json --start 3 --end 17 --loop
$PY overlay.py $WORK/Idle_Loop --calibration $WORK/calibration.json           # check by eye
$PY model_overlay.py $WORK/Idle_Loop --calibration $WORK/calibration.json --godot <godot binary>
```

Every take of a session becomes an animation of the game, `ds_<take>.res` in
`assets/_universe/characters/humanoids/animations/` (`ds_`: made by us; what the game plays without that prefix is
still to be made):

```sh
godot --headless --path . res://test/animation/mocap_edit_build.tscn -- --takes=$WORK
```

The characters play them out of one library. A file that changes needs nothing more; when one is new or gone, put them in it:

```sh
godot --headless --path . res://tools/ds_animations.tscn
```

It also takes out of the library the bought animations ours replace, and lists those the game still plays. Which animation
plays when is written in `scenes/_universe/characters/humanoids/character_animation_set.gd`.

To look at them and edit them in the editor's Animation panel (move or delete keys, trim a clip), open
`test/animation/mocap_edit.tscn`: it plays the very files the game does. Building again overwrites them, edits included.

To keep only part of a take, write the seconds to keep (as the Animation panel's timeline shows them) in
`$WORK/trims.json` and build again: `{"take_10": {"start": 1.5, "end": 6.2, "name": "carry_box"}}`. The kept
part starts at the middle of the scene.

The same file makes loops, and clips that follow one another without a jump (`test/animation/clip_seams.gd`):

```json
{
 "idle": {"start": 7.9, "end": 13.1, "loop": true},
 "idle_2": {"start": 4.3, "end": 12.8, "from": "idle", "to": "idle"},
 "walk": {"start": 4.0, "end": 11.1, "loop": "stride", "starts_like": "idle"},
 "lift_box": {"start": 3.1, "end": 13.8, "from": "idle", "to": "walk"}
}
```

- `"loop": true` keeps the longest part that closes well, `"stride"` one left and one right step. `"starts_like"` picks
  the loop's first frame, and its place on the floor, after another loop's.
- `"from"` and `"to"` name the loops played before and after a clip (by their `"name"` when they have one): it starts and
  ends on their first frame, at their speed. From a loop to the same loop, it can be played again and again.
- The cut is made inside the seconds given, where the poses are nearest; the build prints it, and how far the ends had
  to be moved. The rest is eased in 0.8 to 1.8 s. Feet on the ground are left alone: what separates two takes is made up
  while a foot is in the air. Hands on a box keep its width.

From the same file, still without filming more:

```json
{
 "walk": {"start": 4.0, "end": 11.1, "loop": "stride", "starts_like": "idle", "paces": [1.0, 1.5, 2.0]},
 "idle_with_box": {"take": "lift_box", "start": 10.4, "end": 13.7, "loop": true}
}
```

- `"paces"` makes faster walks out of one filmed on a treadmill (`test/animation/clip_paces.gd`), `ds_walk_150` for 1.5 m/s:
  steps longer and quicker by as much, feet that do not slide, knees that bend as a person's do at that speed, the arms and the
  trunk as well. Hands that hold a box keep it where it was filmed. Their feet are exactly where a flat ground is: the clip says
  so (its meta `grounded`) and the game leaves them there (`BodyIK.grounded`).
- `"take"` cuts another clip out of a take, under the name of its key.
- A gesture whose hands go down to the ground gets three markers on its timeline (`test/animation/clip_gesture.gd`): `start`
  and `end`, between which the game plays it, and `hands`, when they take the box or let go of it. Nothing to write.

Less has to be eased when every take starts and ends standing on the same marks as the idle, arms the same way, and
when a box is held as high at the end of the lift as in the walk (11 cm lower in December 2026).

`model_overlay.py` films the animated character from every calibrated camera (Godot, the preview scene's
`--views`) and lays it over that camera's undistorted video: where the character leaves the person, the
animation (not the capture) is wrong. It writes two videos, `<take>_model_overlay.mp4` (the whole pictures) and
`<take>_hands_overlay.mp4` (each hand close up in every camera). The character has the person's arm lengths there:
its own are a quarter shorter (48 cm from shoulder to wrist, 62 on the person filmed in December 2026), so its hands
cannot be where the filmed ones are; `--game-arms` shows it with its own, as in the game. `overlay.py` checks the
capture itself: the triangulated skeleton over the 2D detections.

The same comparison in numbers, in a few seconds and with no picture (wrists, elbows, palms and every phalanx of the
converted take against the filmed ones, and how much they tremble):

```sh
godot --headless --path . res://test/animation/mocap_check.tscn -- --keypoints=$WORK/Idle_Loop/Idle_Loop_kp3d.npz
```

Then in Godot:

```sh
godot --path . res://test/animation/flowhmr_preview.tscn -- \
    --keypoints=$WORK/Idle_Loop/Idle_Loop_kp3d.npz --in-place --loop-blend=0.3 --show-points \
    --save=res://test/animation/Idle_Loop.res
```

## The body

- `triangulate.py` lays the body, from the head to the toes, on all the views at once as bones of constant length
  (`body_fit.py`), measured on the take. Triangulated one by one, the hips of someone bent down to the floor are 10 cm
  off (each camera reads them its own way) and a point only one camera sees is lost, the head for as long as each ear
  is seen by one. It prints the lengths it found (the same person's agree within a centimetre from one take to the
  next; the thighs, whose top no camera really sees, within four) and each camera's median error (2-6 mrad, 10-40 for
  the hips). `--no-body-fit` keeps the points triangulated one by one, to compare. After changing it, run
  `selftest_body.py` (three seconds): a made-up person picks something up in front of four cameras as wrong as real
  ones.
- The conversion copies the angles, but the character's thighs are longer than a person's and its shins shorter
  (49 and 41 cm, against 44 and 46): its legs reach for where the ankles were filmed, the knees bent as filmed, the
  hips giving way by a centimetre or two. `mocap_check.tscn` prints how far a planted foot slides (under a centimetre: that
  much the filmed ankle moves too).
- Someone who stands keeps still: a foot that stays within 2.5 cm of its place for 0.4 s is held there (its heel can still come
  up), and a knee about straight points where its foot does. The cameras see a straight knee 2 cm inside the leg's line and
  trembling, which turned the whole leg from side to side.

## The hands

- `triangulate.py` ends by laying each hand on all the views at once as a jointed hand of constant size
  (`hand_fit.py`): no hole behind a finger or a box, joints that only bend as they can, a hand turned about its
  forearm and bent at the wrist no further than a real one, two hands that touch without going through each other.
  It prints the bone lengths it found, each camera's median error (2-3 mrad is good) and how often two cameras at
  least saw the hand. `--no-hand-fit` keeps the points triangulated one by one, to compare. After changing it, run
  `selftest_hands.py` (twenty seconds): made-up hands clap, then fold their arms, in front of four cameras that are as
  wrong as real ones.
- A hidden hand is read somewhere all the same, and as surely. Four rules keep it in place: a hand read where the other
  one is, is forgotten (`forget_hands_read_twice` in `mocap_common.py`: up to 44 % of a take from one camera); the
  cameras believed are the two that make a hand of a hand's size at the end of its forearm; hidden from the others for
  a while, it keeps still on its forearm, as its best read frames show it; its wrist is the forearm's end, for which a
  wrist read faintly counts when it agrees with the others. It is still a guess: look at the hands in the comparison
  video, and film a hand slid under an arm or put behind the head so that two cameras see it.
- The conversion (`test/animation/keypoints_motion.gd`) copies the angles: every phalanx, the palm and the elbow are
  turned as filmed. The hands' place only counts where it means something: two hands near each other keep their
  distance (a clap, a box) and, within a few degrees, the way they lie to each other; a hand on the trunk or the thighs
  stays on it, one on the head keeps its place on the head, and with the arms folded each keeps its distance to the
  other arm. A hand no camera saw well enough is left at rest.
