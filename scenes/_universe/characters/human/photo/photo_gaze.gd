class_name PhotoGaze
extends RefCounted

## Eyes that look down on a photo, squint or are shut, put back as they are when they look at the camera (the photo-to-character).
##
## A lid goes with its eye. Who looks at their screen, not at the camera over it, shows half of their eyes, and their character was
## heavy-lidded for good. On 22 600 adults of FFHQ seen from the front (tools/character/face_survey/gaze_lids.py, 2026-12-29), eyes are
## open by 0.087 of the distance between their outer corners where the irises stand as high as most do, by 0.047 where they stand 0.02
## lower, by 0.02 lower still.
##
## So the lids go back up as the irises must, and the lower the eyes look, the less what is left is believed: of shut eyes nothing is, and
## theirs are those of people of their age. The same goes for eyes half as open as most: of 24 such looked at one by one, nearly all laughed
## or had the sun in their face. Narrow eyes stay narrow.

## All over the distance between the eyes' outer corners. How high the irises stand over the line of their eye's corners when they look at
## the camera; from where on they look down (the lowest tenth of people), and from where on the lids tell nothing.
const IRIS_AHEAD: float = 0.0235
const DOWN := Vector2(0.014, -0.012)
## How far the upper lid goes for what the iris does.
const LID_FOLLOWS: float = 0.9
## How open eyes are that look at the camera, on a face at rest: a woman's of 35, how much more a man's, and what 15 years add. What each of
## the seven origins PhotoTraits tells adds (its order), and what an ordinary smile takes.
const OPEN_USUAL := Vector3(0.104, -0.009, -0.003)
const OPEN_OF: Array[float] = [0.0, 0.002, 0.003, 0.0, -0.01, 0.003, 0.015]
const SMILE_NARROWS: float = 0.021
## Under x, they squint, and tell less and less; from y on they are shut.
const SHUT := Vector2(0.055, 0.03)
## Per eye: its corners, the middles of its upper and lower lid, its iris, and how far the landmarks about it go when the upper lid's middle
## goes by one.
const EYES: Array[Dictionary] = [
	{"corners": [33, 133], "lids": [159, 145], "iris": [468, 469, 470, 471, 472], "with": {246: 0.26, 161: 0.52, 160: 0.81, 159: 1.0,
			158: 0.93, 157: 0.6, 173: 0.21, 29: 0.2, 27: 0.37, 28: 0.43, 56: 0.37, 190: 0.19, 7: -0.1, 163: -0.15, 144: -0.16, 145: -0.15,
			153: -0.11, 154: -0.09, 155: -0.07}},
	{"corners": [263, 362], "lids": [386, 374], "iris": [473, 474, 475, 476, 477], "with": {466: 0.26, 388: 0.52, 387: 0.81, 386: 1.0,
			385: 0.93, 384: 0.6, 398: 0.21, 259: 0.2, 257: 0.37, 258: 0.43, 286: 0.37, 414: 0.19, 249: -0.1, 390: -0.15, 373: -0.16, 374: -0.15,
			380: -0.11, 381: -0.09, 382: -0.07}}]
const FOREHEAD: int = 10
const CHIN: int = 152


## How far the eyes of a photo from the front look down ([param points]: FaceDetectNative's landmarks): 0 ahead or up, 1 so far down, or
## shut, that their lids tell nothing.
static func down(points: PackedVector3Array) -> float:
	return clampf(inverse_lerp(DOWN.x, DOWN.y, _iris(points)), 0.0, 1.0)


## Whether both eyes of a photo are shut (a blink).
static func shut(points: PackedVector3Array) -> bool:
	return maxf(_open(points, EYES[0]), _open(points, EYES[1])) < SHUT.y


## How open the eyes of a woman or a man of [param years] are as a rule, of the origins [param groups] (PhotoTraits' seven odds; none:
## any), on the camera, smiling by [param smile] (PhotoShape.smile()'s).
static func usual(woman: bool, years: float, groups := PackedFloat32Array(), smile: float = 0.0) -> float:
	var out: float = OPEN_USUAL.x + (0.0 if woman else OPEN_USUAL.y) + OPEN_USUAL.z * (years - 35.0) / 15.0
	for g in mini(groups.size(), OPEN_OF.size()):
		out += OPEN_OF[g] * groups[g]
	return out - SMILE_NARROWS * clampf(smile, 0.0, 1.0)


## [param points] as they would be with the eyes on the camera, those of somebody whose eyes are open by [param as_a_rule] (usual()'s).
static func ahead(points: PackedVector3Array, as_a_rule: float) -> PackedVector3Array:
	var out: PackedVector3Array = points.duplicate()
	var up: Vector2 = _up(points) * _unit(points)
	var iris: float = _iris(points)
	var lowered: float = down(points)
	for eye in EYES:
		var open: float = _open(points, eye)
		var lost: float = maxf(smoothstep(0.0, 1.0, lowered), 1.0 - smoothstep(SHUT.y, SHUT.x, open))
		var wanted: float = lerpf(open + LID_FOLLOWS * maxf(0.0, DOWN.x - iris), as_a_rule, lost)
		var by: float = (wanted - open) / (float(eye["with"][eye["lids"][0]]) - float(eye["with"][eye["lids"][1]]))
		for i: int in eye["with"]:
			out[i] += _on_picture(up * by * float(eye["with"][i]))
		for i: int in eye["iris"]:
			out[i] += _on_picture(up * (IRIS_AHEAD - iris) * maxf(lowered, lost))
	return out


## How open an eye is.
static func _open(points: PackedVector3Array, eye: Dictionary) -> float:
	return (_at(points, eye["lids"][0]) - _at(points, eye["lids"][1])).dot(_up(points)) / _unit(points)


## How high the irises stand over the line of their eye's corners, the mean of both.
static func _iris(points: PackedVector3Array) -> float:
	var up: Vector2 = _up(points)
	var across: Vector2 = up.orthogonal()
	var out: float = 0.0
	for eye in EYES:
		var from: Vector2 = _at(points, eye["corners"][0])
		var line: Vector2 = _at(points, eye["corners"][1]) - from
		var to: Vector2 = _at(points, eye["iris"][0]) - from
		var width: float = line.dot(across)
		out += to.dot(up) - (line.dot(up) * to.dot(across) / width if absf(width) > 1e-3 else 0.0)
	return out / EYES.size() / _unit(points)


## From the chin to the forehead, on the picture.
static func _up(points: PackedVector3Array) -> Vector2:
	return (_at(points, FOREHEAD) - _at(points, CHIN)).normalized()


## The distance between the eyes' outer corners (px).
static func _unit(points: PackedVector3Array) -> float:
	return maxf(_at(points, EYES[0]["corners"][0]).distance_to(_at(points, EYES[1]["corners"][0])), 1e-3)


static func _at(points: PackedVector3Array, i: int) -> Vector2:
	return Vector2(points[i].x, points[i].y)


static func _on_picture(by: Vector2) -> Vector3:
	return Vector3(by.x, by.y, 0.0)
