class_name StandingSlope
extends RefCounted
## How a planet's relief slopes under a body that was already standing there when it came near: the client has no collision
## of the terrain, and the feet (BodyIK) learn a slope from the way the body goes over it. Three heights around the body, read
## from the planet's data one a frame, whoever asks: each costs about half a millisecond (2026-12-25, Tarsis III).

## How far (m) from the body the three points are. The ground is drawn and stood on in facets of some 25 m: what is finer in
## the relief is under nobody's feet.
const AROUND_M: float = 4.0
## A body further (m) than this from the relief under it stands on something else, taken for level.
const STANDS_WITHIN_M: float = 1.5

static var _last_read: int = -1  # the frame of the last height read

## How the ground rises (m per m, along it), in the planet's frame. Known once read() says so.
var rise: Vector3 = Vector3.ZERO

var _data: PlanetData
var _at: Vector3
var _axes: Array
var _read: int = 0
var _mean: float = 0.0
var _memo: Dictionary = {}


## For a body whose feet are at [param at], in the frame of the planet of [param data].
func _init(data: PlanetData, at: Vector3) -> void:
	_data = data
	_at = at
	_axes = Planet.local_axes(at)


## Read one height more, unless one was read this frame already. True once [member rise] is known.
func read() -> bool:
	var frame: int = Engine.get_process_frames()
	if frame == _last_read:
		return false
	_last_read = frame
	return add(TAU * _read / 3.0)


## The height at [param bearing] (radians) around the body, added to the plane that fits the three.
func add(bearing: float) -> bool:
	var way: Vector3 = (_axes[0] as Vector3) * cos(bearing) + (_axes[1] as Vector3) * sin(bearing)
	var height: float = _data.carved_surface_dist((_at + way * AROUND_M).normalized(), _memo) - _at.length()
	rise += way * height * 2.0 / (3.0 * AROUND_M)
	_mean += height / 3.0
	_read += 1
	if _read < 3:
		return false
	if absf(_mean) > STANDS_WITHIN_M:
		rise = Vector3.ZERO
	return true
