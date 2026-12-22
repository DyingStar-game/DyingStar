class_name HeadCam
extends RefCounted
## Where the first-person camera sits, from the body's eyes: the posture's eye, never the stride.
##
## The camera used to take the head bone's whole movement, scaled by a "bob" amount. The team wanted
## the bob gone everywhere, but that one movement also carried what the view must keep: going down when
## you crouch or lie prone, up as you climb over a ledge, forward as the torso leans into a sprint (or
## you look at your own neck). So the movement is split by what it is, not damped:
##   - A ONE-SHOT move (a stance transition, a vault) is followed in full: the view goes where the head
##     goes.
##   - Otherwise the camera holds the posture's EYE: a fixed point per stance, taken once from the eyes
##     standing still in that stance. Idle breathing, turning on the spot, an emote: nothing moves it.
##   - Moving, the FORWARD lean (z) is still followed in full — a sprint leans the torso far enough to
##     show the neck otherwise. Up / down and sideways never are: that is the bob.
## No clip-by-clip tuning: a new animation set brings its own eye points, and a new body its own eyes
## (CharacterAnimator.eye_point): short or tall, the view is where the avatar's eyes are.

## Where the camera stands with the body standing still (body frame): the eye of the idle pose, on the
## body's axis. Until the body has been seen on foot, the eye of the body at rest (set_fallback).
var camera_base : Vector3 = Vector3.ZERO
## The eye's position (body frame) standing: what a one-shot move's sideways sway is measured from.
var eye_rest : Vector3 = Vector3.ZERO
## Whether the standing eye has been taken (camera_base is then the body's own, not the fallback).
var rest_captured : bool = false
## Stance (0 standing, 1 crouched, 2 prone) -> its eye point (y, z), body frame.
var _eye : Dictionary = {}
## Stances whose eye point was taken standing still: final, never retaken (a breath would move it).
var _settled : Dictionary = {}
## Time (s) left of a posture change played as a plain crossfade (stance_switched): the head is still
## on its way from the old posture, so it is followed and no eye point is taken from it.
var _switch_left : float = 0.0


## The eye of the body at rest (body frame): camera_base until the body has been seen on foot -- a
## player who connects seated or in EVA. The body's own eye, never a pivot a scene placed: the camera
## once took its base from the pivot it had itself raised, and climbed by that much each frame
## (2026-10-12); it never reads the pivot back now.
func set_fallback(eye: Vector3) -> void:
	if not rest_captured:
		camera_base = Vector3(0.0, eye.y, eye.z)


## The body changed (HumanAppearance): its eyes are elsewhere -- a taller body looks from higher up. The
## stances' eye points, standing included, are taken again from the new body.
func rest_changed() -> void:
	rest_captured = false
	_eye = {}
	_settled = {}


## The shown stance just changed with no transition clip (crouch <-> prone): for [param blend_s] the
## poses crossfade, and the head is not yet where the new posture holds it. Without this the eye of the
## new stance was taken on that very frame -- from the OLD posture's head -- and kept for good when the
## player stood still: after prone -> crouch, every crouch looked from the ground.
func stance_switched(blend_s: float) -> void:
	_switch_left = maxf(blend_s, 0.0)


## Time passes ([param delta] s): once a frame, before target.
func advance(delta: float) -> void:
	_switch_left = maxf(_switch_left - delta, 0.0)


## Whether a posture change is still crossfading (stance_switched): a one-shot move for the camera.
func switching() -> bool:
	return _switch_left > 0.0


## The camera's target (body frame) for the eye at [param eye_now] (body frame).
## [param stance]: the stance currently shown. [param follows_head]: a one-shot move is playing (stance
## transition, vault). [param moving]: walking, running or crawling. [param still]: standing still in
## the stance with nothing playing over it — the moment its eye point is taken. [param at_screen]:
## reading a 3D screen, the view holds still. [param forward]: how far the camera sits in front of the
## eyes (m).
func target(eye_now: Vector3, stance: int, follows_head: bool, moving: bool, still: bool, at_screen: bool,
		forward: float) -> Vector3:
	var eye : Vector3
	if follows_head or switching():
		eye = Vector3(eye_now.x - eye_rest.x, eye_now.y, eye_now.z)
	else:
		var point : Vector2 = _eye_point(stance, eye_now, still)
		# Moving: the lean in full -- the stride moves it under 3 cm, the gait ~24 cm, and the animator
		# eases the camera to it (head_cam_lean_smooth). Not moving, nothing leans.
		var lean : float = eye_now.z if moving and not at_screen else point.y
		eye = Vector3(0.0, point.x, lean)
	return eye + Vector3(0.0, 0.0, -forward)


## The eye point (y, z) of [param stance]. Taken from the eyes the first frame the stance is seen (the
## end of the transition into it), then once more, for good, the first time it is held [param still].
## Standing too: its first frame may come before the clip has posed the body (the skeleton still at
## rest, its eyes 13 cm back over the collar), and a standing eye taken there for good left the view
## over one's own neck whenever one stood still (playtest 2026-12-20). The standing eye is camera_base.
func _eye_point(stance: int, eye_now: Vector3, still: bool) -> Vector2:
	if not _settled.get(stance, false) and (still or not _eye.has(stance)):
		_eye[stance] = Vector2(eye_now.y, eye_now.z)
		_settled[stance] = still
		if stance == 0:
			eye_rest = eye_now
			camera_base = Vector3(0.0, eye_now.y, eye_now.z)  # on the body's axis: the idle head leans aside
			rest_captured = true
	return _eye[stance]
