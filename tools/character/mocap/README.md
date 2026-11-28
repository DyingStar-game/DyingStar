# Multi-camera motion capture

Turns a move filmed by several fixed cameras into an animation of our character, with no body model and only
freely licensed tools: rtmlib / RTMPose (Apache 2.0) for the 2D points, OpenCV, SciPy, NumPy.

```
videos (one per camera) --sync.py--> session.json --detect2d.py--> <cam>_kp2d.npz
   several takes --calibrate.py--> calibration.json (once per camera set-up)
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

## Filming

- Cameras fixed for the whole session, no zoom. Each one sees the whole body if possible: a joint seen by a
  single camera cannot be triangulated (a low camera that cuts the head leaves the head to the others).
- Spread the cameras around the person, not face to face: two opposite cameras look along the same line and
  measure depth along it badly.
- Sound recorded on every camera: the takes are synchronised by it (a clap at the start helps).
- Bright light (short exposure, no motion blur), clothes that show the joints.

## One take

```sh
cd tools/character/mocap   # the scripts import mocap_common.py from here
PY=~/developpement/sources/mocap-env/bin/python
WORK=~/Videos/Cam4k/mocap
$PY sync.py --take Idle_Loop --out $WORK --root ~/Videos/Cam4k --index 0     # or list the videos
$PY detect2d.py $WORK/Idle_Loop/session.json                                  # ~45 s per 20 s view, RTX 2060
$PY triangulate.py $WORK/Idle_Loop --calibration $WORK/calibration.json --start 3 --end 17 --loop
$PY overlay.py $WORK/Idle_Loop --calibration $WORK/calibration.json           # check by eye
```

Then in Godot:

```sh
godot --path . res://test/animation/flowhmr_preview.tscn -- \
    --keypoints=$WORK/Idle_Loop/Idle_Loop_kp3d.npz --in-place --loop-blend=0.3 --show-points \
    --save=res://test/animation/Idle_Loop.res
```

## Calibration (once per camera set-up)

No checkerboard: the person is the target. Detect the 2D points on a few takes with large movements all over
the space, then:

```sh
$PY calibrate.py --out $WORK/calibration.json --height 1.80 $WORK/calib_1 $WORK/calib_2 ...
```

It prints the reprojection error per camera (a few pixels on a 4K picture is good) and where each camera
stands. `--height` (the person's height, metres) only sets the unit; the retargeting scales to the character's
legs anyway.
