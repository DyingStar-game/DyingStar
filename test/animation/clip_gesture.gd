extends RefCounted

## Finds what is worth playing in a filmed gesture that takes something off the ground or lays it there, and writes it on the
## animation's timeline as markers (the game reads them; moved by hand in the editor, they hold until the next build):
##   START   the last still moment before the body bends
##   HANDS   what is taken leaves the ground with the hands, or what is laid touches it
##   END     standing upright again
## A take has a second or two of standing around them, to be joined to other clips: no one who plays wants to wait for it.
## The way the hands go between the first and the last (CrateGesture.PATH) goes with it: what they carry goes the same way.

const ClipSeams := preload("res://test/animation/clip_seams.gd")
const CrateGesture := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")

const START := CrateGesture.START
const HANDS := CrateGesture.HANDS
const END := CrateGesture.END
## Hands that go lower than this (m, halfway between the wrists) reach for the ground: below the knees.
const REACH_M := 0.5
## They are on what they take, or lay, within this of their lowest point (m).
const ON_IT_M := 0.02
## The chest is up when no lower than this under where it is standing (m).
const UPRIGHT_M := 0.01
## The body is still when no joint above the hips goes faster than this (m/s): before the gesture, then after it, where what is
## left of the move is lost in the change to the next clip.
const STILL := Vector2(0.1, 0.25)
## Speeds are averaged over this time (s).
const STEADY_S := 0.15
const CHEST := &"Chest"


## Writes the three markers and the hands' way, and returns what was found, for the log; "" when the clip is no such gesture.
static func mark(animation: Animation, clip: ClipSeams.Clip) -> String:
	var found: Vector3i = find(clip)
	if found.z == 0:
		return ""
	animation.add_marker(START, found.x / clip.fps)
	animation.add_marker(HANDS, found.y / clip.fps)
	animation.add_marker(END, found.z / clip.fps)
	var path := PackedVector2Array()
	for frame in range(found.x, found.z + 1):
		var between: Vector3 = _between_wrists(clip, frame)
		path.append(Vector2(between.y, between.z))
	animation.set_meta(CrateGesture.PATH, path)
	return ", played from %.2f to %.2f s, the hands at %.2f" % [found.x / clip.fps, found.z / clip.fps, found.y / clip.fps]


## The frames of START, HANDS and END (all 0 when the hands never go to the ground, or hold nothing before and after).
static func find(clip: ClipSeams.Clip) -> Vector3i:
	var hands: PackedFloat32Array = []
	var lowest: int = 0
	for frame in clip.frames:
		hands.append(_between_wrists(clip, frame).y)
		if hands[frame] < hands[lowest]:
			lowest = frame
	var held: bool = clip.holds[0].z < ClipSeams.HOLDING_M
	var holds: bool = clip.holds[-1].z < ClipSeams.HOLDING_M
	if held == holds or hands[lowest] > REACH_M:
		return Vector3i.ZERO
	var step: int = 1 if holds else -1  # taken, it leaves with the hands; laid, it is down as soon as they are
	var at: int = lowest
	while at + step > 0 and at + step < clip.frames - 1 and hands[at + step] < hands[lowest] + ON_IT_M:
		at += step
	return Vector3i(_still(clip, lowest, -1), at, _still(clip, lowest, 1))


static func _between_wrists(clip: ClipSeams.Clip, frame: int) -> Vector3:
	return (clip.joints[frame][ClipSeams.LEGS_FROM - 2] + clip.joints[frame][ClipSeams.LEGS_FROM - 1]) * 0.5


## The first frame, going back or forward from the lowest one, where the body stands upright and still.
static func _still(clip: ClipSeams.Clip, lowest: int, step: int) -> int:
	var chest: int = ClipSeams.JOINTS.find(CHEST)
	var last: int = 0 if step < 0 else clip.frames - 1
	var up: float = clip.joints[last][chest].y - UPRIGHT_M
	var frame: int = lowest
	while frame != last and (clip.joints[frame][chest].y < up or _fastest(clip, frame) > (STILL.x if step < 0 else STILL.y)):
		frame += step
	return frame


## How fast the fastest joint above the legs goes (m/s).
static func _fastest(clip: ClipSeams.Clip, frame: int) -> float:
	var half: int = maxi(1, int(round(STEADY_S * 0.5 * clip.fps)))
	var from: int = maxi(frame - half, 0)
	var to: int = mini(frame + half, clip.frames - 1)
	var most: float = 0.0
	for joint in ClipSeams.LEGS_FROM:
		most = maxf(most, clip.joints[from][joint].distance_to(clip.joints[to][joint]))
	return most / (float(to - from) / clip.fps)
