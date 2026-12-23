class_name TorchShakeProbe
extends Node

## Diagnostic (client.ini debug_torch_probe=true): what moves the torch's beam while the torch is on.
## "The beam trembles when I look left and right" can be the beam against the view (what the eye gets),
## the view against the body (the look being written), or the head the torch hangs from -- told apart here,
## twice a second, as "[TorchShake]" lines.
##
## Each frame, after the animator has aimed the torch, it takes those links IN THEIR PARENT'S FRAME or in
## the camera's (the world is 4e10 m out and would add its own rounding) and prints how far each moved over
## the window (PadShakeProbe.Span: µm and µrad, peak to peak), and, for the beam in the view, how many times
## its turn reversed from one frame to the next: a smooth turn reverses at most once, a tremble every frame.
##   beam in view      the torch against the camera: the only figure the eye gets;
##   view in body      the camera pivot's look, as the mouse writes it;
##   head in body      the head bone the torch rides (its place, not its aim);
##   reversals         frames where the beam's sideways turn changed direction.

## Seconds between two lines.
const WINDOW_S: float = 0.5
## A sideways turn of the beam smaller than this (radians) between two frames is rounding, not a turn: its
## sign is noise, and counted it made a still beam look like a trembling one.
const STILL_RAD: float = 1.0e-5

var _player = null  # the Player facade
var _spans: Dictionary = {}  # name -> PadShakeProbe.Span
var _frames: int = 0
var _t: float = 0.0
var _last_yaw: float = 0.0
var _last_step: float = 0.0
var _reversals: int = 0


static func enabled() -> bool:
	return ClientConfig.get_bool("debug_torch_probe", false)


func setup(player) -> void:
	_player = player
	process_priority = 1000  # after the animator has posed the head and aimed the torch


func _process(delta: float) -> void:
	var torch: Node3D = _player.flashlight if _player != null else null
	var camera: Camera3D = _player.camera if _player != null else null
	if not is_instance_valid(torch) or not is_instance_valid(camera) or not torch.is_visible_in_tree():
		return
	var in_view: Transform3D = camera.global_transform.affine_inverse() * torch.global_transform
	_add("beam in view", in_view)
	_add("view in body", _player.camera_pivot.transform)
	if is_instance_valid(_player.head_mount):
		_add("head in body", _player.global_transform.affine_inverse() * _player.head_mount.global_transform)
	var forward: Vector3 = -in_view.basis.z
	var yaw: float = atan2(forward.x, -forward.z)
	var step: float = yaw - _last_yaw
	_last_yaw = yaw
	if absf(step) >= STILL_RAD:
		if _frames > 1 and step * _last_step < 0.0:
			_reversals += 1
		_last_step = step
	_frames += 1
	_t += delta
	if _t < WINDOW_S:
		return
	print(line(_spans, _frames, _reversals))
	_spans.clear()
	_frames = 0
	_t = 0.0
	_reversals = 0


func _add(key: String, xf: Transform3D) -> void:
	if not _spans.has(key):
		_spans[key] = PadShakeProbe.Span.new()
	(_spans[key] as PadShakeProbe.Span).add(xf)


## The window in one line. Static and pure, for the tests.
static func line(spans: Dictionary, frames: int, reversals: int) -> String:
	var parts: PackedStringArray = []
	for key: String in ["beam in view", "view in body", "head in body"]:
		var span: PadShakeProbe.Span = spans.get(key)
		if span != null:
			parts.append("%s %.1f um %.1f urad" % [key, span.moved() * 1e6, span.angle * 1e6])
	return "[TorchShake] %d frames | %s | reversals %d" % [frames, " | ".join(parts), reversals]
