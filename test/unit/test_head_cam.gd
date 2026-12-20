extends GutTest
## HeadCam: the first-person camera holds each posture's eye point, taken once from the eyes standing
## still; moving, it follows the forward lean and nothing else; it follows the head through a stance
## transition or a vault; idle breathing, turning on the spot and a 3D screen move nothing. The tests
## move the eyes by offsets (body frame) from a rest 1.6 m up.

const FORWARD : float = 0.03
const CROUCH_Y : float = -0.5
const REST := Vector3(0.0, 1.6, 0.0)

var _cam : HeadCam


func before_each() -> void:
	_cam = HeadCam.new()
	_idle(Vector3.ZERO)  # standing still once: the standing eye


## One frame on foot in [param stance], with the eyes moved by [param head] from their rest.
func _walk(head: Vector3, stance: int = 0) -> Vector3:
	return _cam.target(REST + head, stance, false, true, false, false, FORWARD)


## One frame standing still in [param stance] (the posture's own pose).
func _idle(head: Vector3, stance: int = 0) -> Vector3:
	return _cam.target(REST + head, stance, false, false, true, false, FORWARD)


func test_a_stride_does_not_move_the_view_up_down_or_sideways() -> void:
	var first : Vector3 = _walk(Vector3.ZERO)
	for i in 20:
		var t : Vector3 = _walk(Vector3(sin(i) * 0.03, absf(cos(i)) * 0.05, 0.0))
		assert_almost_eq(t.x, first.x, 0.0001, "no sway")
		assert_almost_eq(t.y, first.y, 0.0001, "no bounce")


func test_moving_the_forward_lean_is_followed_in_full() -> void:
	var upright : Vector3 = _walk(Vector3.ZERO)
	var leaning : Vector3 = _walk(Vector3(0.0, 0.0, -0.2))
	assert_almost_eq(leaning.z - upright.z, -0.2, 0.0001, "the eye leans with the torso, the neck stays behind")
	assert_almost_eq(upright.z, -FORWARD, 0.0001, "just ahead of the eyes")


func test_breathing_standing_still_moves_nothing() -> void:
	var first : Vector3 = _idle(Vector3.ZERO)
	for i in 120:
		var breath := Vector3(0.0, sin(i * 0.1) * 0.02, cos(i * 0.1) * 0.015)
		assert_eq(_idle(breath), first, "frame %d" % i)


func test_turning_on_the_spot_moves_nothing() -> void:
	var first : Vector3 = _idle(Vector3.ZERO)
	# A turn clip swings the head: not moving, not still (the eye point is not retaken either).
	var turning : Vector3 = _cam.target(REST + Vector3(0.04, 0.02, -0.06), 0, false, false, false, false, FORWARD)
	assert_eq(turning, first)


func test_a_stance_transition_is_followed_then_its_eye_held() -> void:
	# Crouching down: the transition clip lowers the head, and the view goes down with it.
	var during : Vector3 = _cam.target(REST + Vector3(0.02, CROUCH_Y * 0.5, 0.0), 0, true, false, false, false, FORWARD)
	assert_almost_eq(during.y, 1.6 + CROUCH_Y * 0.5, 0.0001, "followed through the one-shot move")
	assert_almost_eq(during.x, 0.02, 0.0001)
	# The transition ends crouched: the first frame in the stance gives its eye...
	var crouched : Vector3 = _walk(Vector3(0.0, CROUCH_Y, 0.0), 1)
	assert_almost_eq(crouched.y, 1.6 + CROUCH_Y, 0.0001, "the crouch eye height")
	# ...and a crouched walk bobbing the head keeps it.
	var bobbing : Vector3 = _walk(Vector3(0.03, CROUCH_Y + 0.04, 0.0), 1)
	assert_almost_eq(bobbing.y, crouched.y, 0.0001, "held while moving")
	assert_almost_eq(bobbing.x, 0.0, 0.0001)


func test_the_eye_point_is_retaken_once_standing_still_then_never() -> void:
	_walk(Vector3(0.0, CROUCH_Y, 0.0), 1)  # first seen moving: provisional
	var settled : float = _idle(Vector3(0.0, CROUCH_Y + 0.1, 0.0), 1).y
	assert_almost_eq(settled, 1.6 + CROUCH_Y + 0.1, 0.0001, "taken from the still pose")
	assert_almost_eq(_idle(Vector3(0.0, CROUCH_Y + 0.13, 0.0), 1).y, settled, 0.0001, "a breath later: unchanged")


## Prone -> crouch has no transition clip: the poses crossfade, and on the first frames of the new
## stance the head is still where the old posture had it. Standing still, that head was taken as the
## crouch eye for good: every crouch then looked from the ground (reported as "C lies down like W").
func test_a_direct_stance_switch_does_not_take_the_old_posture_s_eye() -> void:
	var prone_y : float = -1.4
	_idle(Vector3(0.0, prone_y, 0.0), 2)  # lying still: the prone eye
	_cam.stance_switched(0.3)
	var first : Vector3 = _idle(Vector3(0.0, prone_y, 0.0), 1)  # shown crouched, the head not risen yet
	assert_almost_eq(first.y, 1.6 + prone_y, 0.0001, "the view starts from where the head is")
	_cam.advance(0.15)
	var rising : Vector3 = _idle(Vector3(0.0, (prone_y + CROUCH_Y) * 0.5, 0.0), 1)
	assert_almost_eq(rising.y, 1.6 + (prone_y + CROUCH_Y) * 0.5, 0.0001, "and follows it up")
	_cam.advance(0.2)
	assert_false(_cam.switching(), "the crossfade is over")
	var crouched : Vector3 = _idle(Vector3(0.0, CROUCH_Y, 0.0), 1)
	assert_almost_eq(crouched.y, 1.6 + CROUCH_Y, 0.0001, "the crouch eye is the crouched head's")
	assert_almost_eq(_idle(Vector3(0.0, CROUCH_Y + 0.02, 0.0), 1).y, crouched.y, 0.0001, "kept, a breath later")
	assert_almost_eq(_idle(Vector3(0.0, prone_y, 0.0), 2).y, 1.6 + prone_y, 0.0001, "the prone eye untouched")


func test_at_a_screen_the_view_holds_still() -> void:
	var still : Vector3 = _idle(Vector3.ZERO)
	var reading : Vector3 = _cam.target(REST + Vector3(0.02, 0.03, -0.1), 0, false, true, false, true, FORWARD)
	assert_eq(reading, still, "no lean, no sway, even walking at the console")


func test_the_rest_is_taken_once() -> void:
	_idle(Vector3(0.0, 0.05, 0.04))
	assert_eq(_cam.camera_base, REST, "the first still capture stands")


func test_the_view_keeps_to_the_body_s_axis() -> void:
	_cam = HeadCam.new()
	_cam.target(Vector3(0.015, 1.7, -0.18), 0, false, false, true, false, FORWARD)  # the idle head leans aside
	assert_eq(_cam.camera_base, Vector3(0.0, 1.7, -0.18), "on the axis, at the eyes' height and depth")


## Playtest 2026-12-20: standing still, one saw one's own neck. The first frame on foot comes before the
## clip has posed the skeleton: at rest, its eyes are 13 cm behind the idle pose's, over the collar. The
## standing eye taken there was kept for good; walking hid it (the lean follows the eyes as they are).
func test_an_unposed_first_frame_does_not_become_the_standing_eye() -> void:
	_cam = HeadCam.new()
	var unposed := Vector3(0.0, 1.64, -0.055)
	var idle := Vector3(0.0, 1.61, -0.19)
	_cam.stance_switched(0.3)  # the animator holds the eye points back until the clip has posed the body
	_cam.target(unposed, 0, false, false, true, false, FORWARD)
	_cam.advance(0.35)
	var standing : Vector3 = _cam.target(idle, 0, false, false, true, false, FORWARD)
	assert_almost_eq(standing, idle + Vector3(0.0, 0.0, -FORWARD), Vector3.ONE * 1e-6, "the idle pose's eyes")
	assert_almost_eq(_cam.camera_base, idle, Vector3.ONE * 1e-6)


func test_a_standing_eye_first_seen_moving_is_retaken_standing_still() -> void:
	_cam = HeadCam.new()
	_cam.target(Vector3(0.0, 1.66, -0.3), 0, false, true, false, false, FORWARD)  # spawned walking
	var idle := Vector3(0.0, 1.61, -0.19)
	assert_almost_eq(_cam.target(idle, 0, false, false, true, false, FORWARD).z, idle.z - FORWARD, 1e-6,
			"stopped: the still pose's eye")
	assert_almost_eq(_cam.target(idle + Vector3(0.0, 0.01, 0.01), 0, false, false, true, false, FORWARD).y,
			idle.y, 1e-6, "then held: a breath moves nothing")


func test_floating_or_seated_from_the_start_the_view_stays_put() -> void:
	# Reconnected in EVA (or seated): never on foot, no standing eye was taken. The base is the body's eye
	# at rest, given every frame; it never comes from the pivot the animator writes (2026-10-12: a base
	# retaken from that pivot climbed the eye height each frame, kilometres over the body).
	_cam = HeadCam.new()  # a fresh one: this player has never stood since connecting
	var rest := Vector3(0.0, 1.66, -0.17)
	for frame in 600:
		_cam.set_fallback(rest + Vector3(0.01, 0.0, 0.0))
	assert_almost_eq(_cam.camera_base, rest, Vector3.ONE * 1e-6, "ten seconds later: still the body's eye")
	_cam.target(Vector3(0.0, 1.64, -0.18), 0, false, false, true, false, FORWARD)  # then on foot, still
	_cam.set_fallback(rest)
	assert_almost_eq(_cam.camera_base, Vector3(0.0, 1.64, -0.18), Vector3.ONE * 1e-6, "on foot, the idle eye stands")


func test_another_body_looks_from_its_own_eyes() -> void:
	_idle(Vector3(0.0, CROUCH_Y, 0.0), 1)  # this body's crouch eye
	_cam.rest_changed()  # a taller body: its eyes are 12 cm higher
	var tall := REST + Vector3(0.0, 0.12, 0.0)
	assert_almost_eq(_cam.target(tall, 0, false, false, true, false, FORWARD).y, 1.72, 0.0001, "standing")
	var crouched : float = _cam.target(tall + Vector3(0.0, CROUCH_Y * 1.07, 0.0), 1, false, false, true, false, FORWARD).y
	assert_almost_eq(crouched, 1.72 + CROUCH_Y * 1.07, 0.0001, "the crouch eye retaken from the new body")
