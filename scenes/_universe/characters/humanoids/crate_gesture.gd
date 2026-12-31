extends RefCounted
## A crate taken off the ground, or laid on it, with the whole body: what each client shows of it. For the server it is carried, or
## laid, at once, so nobody else can have it, and it says so ("crate:lift:<ms>:<n>", "crate:place:<ms>:<n>", PlayerServer): the body
## has that long to walk up to it, then plays the filmed gesture. The crate meanwhile is drawn where it is seen to be, on the ground,
## then in the hands (PropSync.draw_at). "crate::<n>", or anything else the body does: the crate goes where the server has it, in the hands
## of a body that was down after it and stands up again.
##
## CharacterAnimator drives it: update, then the clip it asks for, then follow once that clip has posed the body.

## What is written on the timeline of such a clip (test/animation/clip_gesture.gd finds it when the clip is built): the last still
## moment before the body bends, when the crate leaves the ground with the hands or touches it, and when the body stands again.
const START := &"start"
const HANDS := &"hands"
const END := &"end"
## Its meta: where the wrists are at each frame from START to END, halfway between the two (their height, how far ahead; m).
const PATH := &"hands_path"

const LIFT := &"lift"
const PLACE := &"place"
const WORD := "crate:"
## How long the two gestures last (s): how long the server watches for something else the player does.
const LASTS := {LIFT: 4.6, PLACE: 3.7}

## What is lifted that way: as wide as two hands go round (m), and no taller nor deeper than that. A biscuit is just taken, a pallet is
## held from under its edge.
const WIDTHS_M := Vector2(0.2, 0.72)
const LARGEST_M := 0.72
## Its underside is no higher nor lower than this (m) from the feet: on the ground, not on a shelf or a truck's bed.
const LEVEL_M := 0.35
## The hands take it, or lay it, straight ahead, its near side this far from the body (m), clear of the toes and of the body's own
## collider; the body walks that far at most to have it there.
const NEAR_M := 0.3
const WALK_MOST_M := 0.9

## How long (s) the crate is kept where it is seen while the word that says why it changed hands may still be on its way, how long that
## word is known to be too late once it has not come by then, and how long the owner's own body waits for the server's answer to the key.
const WORD_S := 0.25
const TOO_LATE_S := 1.5
const ANSWER_S := 0.6
## How long (s) the crate takes to go where it is for the server once the gesture is over before its end; and how long the body takes to
## stand up again then (CharacterAnimator's crossfade out of the clip), the crate it had gone down for coming up with it, in its hands.
const JOIN_S := 0.2
const RISE_S := 0.3
## How high the wrists are from the middle of a crate in the arms (m), about: under it.
const WRISTS_M := -0.1
## Cut short because the body goes elsewhere, the clip goes on until it is seen to go (LEAVES_MPS), that long (s) at most: straight from
## that clip to its steps. Standing in between, the crossfade would begin again: nothing of it at first, then all of it at once.
## (Another's speed is known from where they are said to be, 0.2 s after the word.)
const CUT_S := 0.3
## A body that goes faster than this (m/s; CharacterAnimator has it walk by then) this long (s) after the gesture began does something
## else, whatever was said.
const LEAVES_MPS := 0.35
const LEAVES_AFTER_S := 0.5
## The body faces what it lifts or lays, and stays turned to it while the look goes with the mouse, that far. How fast (rad/s) it comes
## round to it, or back to the look once it is over, and more slowly as it stands up again.
const LOOK_MOST := deg_to_rad(60.0)
const TURN_RPS := 3.0
const RISE_TURN_RPS := 1.2
## The hands are on the crate from this far above where they take it (m), and off it once they have risen that much from it.
const ON_IT_M := 0.06
const OFF_IT_M := 0.03
## On the ground a crate is held flat by its sides, the palms that high above its underside; its bottom edges are for the fingers once
## it is this far off the ground.
const SIDE_PALM_M := 0.13
const SIDE_FINGERS := Vector3(0.0, -0.8, -0.6)
const SIDE_CURL := 0.12
const EDGES_FROM_M := 0.12
## One that lies turned from the body has a corner on each side, the nearer to 45 degrees the more: from this angle the hands are there,
## not in the middle of its sides, where a forearm would go through it. They turn it square on the ground before it goes up.
const CORNERS_FROM := deg_to_rad(20.0)
const HAND_ON_S := 0.15
## The eye of the one who lifts it is never nearer to its top than this (m), as when it is in the arms (PlayerServer.carry_mount): the
## head comes down right over it, and a small body's would be in it. Kept from this far around it (m), less and less.
const EYE_OVER_M := 0.2
const EYE_AROUND_M := 0.15

enum Phase { NONE, WALK, PLAY, JOIN }

## How far (m, the body's frame) the crate has gone from the last time the hands were told where to hold it (holds): they go with it.
var went: Vector3 = Vector3.ZERO

var _player: Node3D = null
var _anim: AnimationPlayer = null
var _skeleton: Skeleton3D = null
var _wrists := Vector2i(-1, -1)
var _clips: Dictionary = {}  # kind -> the name of its clip
var _phase: Phase = Phase.NONE
var _kind: StringName = LIFT
var _said: bool = false  # the server said it: the crate alone may change hands for another reason
var _wait_s: float = 0.0
var _since_s: float = 0.0
var _expected: StringName = &""  # what the owner has just asked for, and how long it is waited for
var _expected_s: float = 0.0
var _plain_s: float = 0.0  # how long what the server said without a word may still be of the crate that comes
var _missed: StringName = &""  # what word did not come in time, and how long it is not to be listened to
var _missed_s: float = 0.0
var _time: float = 0.0  # in the clip
var _starts: bool = false  # the clip starts this frame
var _times: Vector3 = Vector3.ZERO  # its START, HANDS and END (s)
var _path := PackedVector2Array()
var _held_from: float = 0.0  # when the hands are on the crate (s)
var _held_to: float = 0.0
var _rises_from: float = 0.0  # when the body, on its way up again, comes round to where it looks (s)
var _frame: Node = null  # what the body stands in (its parent)
var _ahead: Vector3 = Vector3.FORWARD  # where the body is turned while the clip has it, in that frame
var _turned: float = 0.0  # the body as it is drawn, turned from where it looks (rad)
var _late: float = 0.0  # what is left of that to come round to (rad)
var _turning: float = 0.0  # how fast that body turns by itself (rad/s)
var _sync: PropSync = null  # the crate's
var _lies: Transform3D = Transform3D.IDENTITY  # LIFT: the crate on the ground, in the frame the body stands in
var _mount: Transform3D = Transform3D.IDENTITY  # PLACE: the crate in the arms, in the body's
var _drawn: Transform3D = Transform3D.IDENTITY  # the crate as it is drawn, in the body's frame
var _held_at: Vector3 = Vector3.INF  # where it was when the hands were last told, INF: they had nothing of it
var _heard: bool = false  # its pick-up sound was played
var _from: Transform3D = Transform3D.IDENTITY  # JOIN: from there, in the frame the body stands in or in the body's
var _from_ground: bool = false
var _rises: bool = false  # ... with the hands of the body, which stands up again
var _hands_from: float = 0.0  # how high (m) they were then, and are with the crate in the arms
var _hands_to: float = 1.0
var _cut_s: float = 0.0  # what is left (s) of CUT_S, 0: not cut short
var _crate_seen: Node3D = null  # the crate whose box is known, turned as it is in the arms
var _crate_turn: Basis = Basis.IDENTITY
var _box: AABB = AABB()
var _edges: bool = false


func _init(player: Node3D, anim: AnimationPlayer, skeleton: Skeleton3D, lift: StringName, place: StringName) -> void:
	_player = player
	_anim = anim
	_skeleton = skeleton
	if skeleton != null:
		_wrists = Vector2i(skeleton.find_bone("LeftHand"), skeleton.find_bone("RightHand"))
	_clips = {LIFT: lift, PLACE: place}


## The word for the [param n]-th gesture, [param kind], that begins in [param wait_s] seconds; none: it is over.
static func word(kind: StringName, wait_s: float, n: int) -> String:
	return "%s%s:%d:%d" % [WORD, kind, roundi(wait_s * 1000.0), n] if kind != &"" else "%s:%d" % [WORD, n]


## The box of [param crate] (the body's frame) when it lies as [param lies] there, once the hands have turned it square.
static func box_of(crate: Node3D, lies: Transform3D) -> AABB:
	return Globals.collision_aabb(crate, Transform3D(squared(lies.basis, CarryPlacement.is_a_box(crate)), lies.origin))


## The way the body has to go (its own frame, level) to have the crate whose box is [param box] there straight ahead, as near as the
## hands take it; Vector3.INF when it is not lifted, or laid, that way: too small, too large, not at the feet, too far or behind. Pure.
static func way_to(box: AABB) -> Vector3:
	var size: Vector3 = box.size
	if size.x < WIDTHS_M.x or size.x > WIDTHS_M.y or maxf(size.y, size.z) > LARGEST_M or maxf(size.y, size.z) < WIDTHS_M.x:
		return Vector3.INF
	var middle: Vector3 = box.get_center()
	var way := Vector3(middle.x, 0.0, box.end.z + NEAR_M)
	if absf(box.position.y) > LEVEL_M or middle.z > 0.0 or way.length() > WALK_MOST_M:
		return Vector3.INF
	return way


## How a crate that lies turned by [param lies] (the body's frame) is best held: turned by the least that has its faces square to the
## body. What has no [param edges] stays as it lies. Pure.
static func squared(lies: Basis, edges: bool) -> Basis:
	var turned: Basis = lies.orthonormalized()
	if not edges:
		return turned
	var x: Vector3 = CarryPlacement.nearest_axis(turned.x)
	var y: Vector3 = CarryPlacement.nearest_axis(turned.y, x)
	return Basis(x, y, x.cross(y))


## How far [param to] is turned from [param from] about the body's up (rad). Pure.
static func turn_between(from: Basis, to: Basis) -> float:
	var turn: Quaternion = to.get_rotation_quaternion() * from.get_rotation_quaternion().inverse()
	return wrapf(2.0 * atan2(turn.y, turn.w), -PI, PI)


## A crate that lies as [param lies], turned on what it lies on [param share] of the way to how [param to] is turned. Pure.
static func turned_to(lies: Basis, to: Basis, share: float) -> Basis:
	var ups: Vector3 = lies.transposed() * Vector3.UP
	var upright: Vector3 = lies * CarryPlacement.nearest_axis(ups)
	return Basis(upright.normalized(), turn_between(lies, to) * share) * lies


## The server said [param action], a WORD.
func begin(action: String) -> void:
	var said: PackedStringArray = action.trim_prefix(WORD).split(":")
	_expected_s = 0.0
	if said.size() < 3 or not _learn(StringName(said[0])):
		cut()
		return
	var kind := StringName(said[0])
	_plain_s = 0.0
	if _missed_s > 0.0 and _missed == kind:
		_missed_s = 0.0
		return  # the crate has gone without it
	if _phase != Phase.WALK or _said or _kind != kind:  # (else the crate came first: it is already kept where it is)
		_let_go()
	_kind = kind
	_said = true
	_enter(Phase.WALK)
	_wait_s = float(said[1]) / 1000.0


## The owner has just asked for that: [param kind] in all likelihood. Until the server answers the body waits as it is.
func expect(kind: StringName) -> void:
	if _phase == Phase.NONE and _learn(kind):
		_expected = kind
		_expected_s = ANSWER_S


## The server said that the player carries something now, or no longer does; without a word before that (begin), at once.
func answered() -> void:
	_expected_s = 0.0
	if _phase == Phase.NONE:
		_plain_s = WORD_S  # the crate may still be on its way
	elif _phase == Phase.WALK and not _said:
		interrupt()


## The crate of [param sync] has just been put in the player's arms, where it was drawn in the world. True when it is kept there for
## now: its pick-up will be heard once it is up (PropSync.sound_taken).
func taken(sync: PropSync) -> bool:
	var crate: Node3D = sync.get_parent()
	if _phase == Phase.JOIN or (_phase != Phase.NONE and _kind != LIFT) or not _is_seen():
		_goes_back(sync, LIFT)
		return false
	if _phase == Phase.NONE:
		if way_to(box_of(crate, crate.transform)) == Vector3.INF or not _learn(LIFT):
			return false
		_await_word(LIFT)
	_sync = sync
	_heard = false
	_lies = _player.transform * crate.transform
	_drawn = crate.transform
	sync.draw_at(crate.transform)
	if _plain_s > 0.0:
		interrupt()
	return true


## The crate of [param sync] has just left the player's arms, where it was held as [param mount] (the body's frame).
func left(sync: PropSync, mount: Transform3D) -> void:
	if _phase == Phase.JOIN or (_phase != Phase.NONE and _kind != PLACE) or not _is_seen():
		_goes_back(sync, PLACE)
		return
	if _phase == Phase.NONE:
		if not _learn(PLACE):
			return
		_await_word(PLACE)
	_sync = sync
	_heard = true
	_mount = mount
	_drawn = mount
	sync.draw_at(sync.get_parent().transform)
	if _plain_s > 0.0:
		interrupt()


## The crate changes hands again before that gesture is over, or is where it should be: it goes there from where it is seen, the body
## no longer after it.
func _goes_back(sync: PropSync, kind: StringName) -> void:
	if sync != _sync or not _is_seen():
		_let_go()
		return
	_kind = kind
	_from_ground = false
	_from = _drawn
	_enter(Phase.JOIN)
	sync.draw_at(_drawn if kind == LIFT else _player.transform * _drawn)


## The body goes elsewhere: as soon as it is seen to, the crate goes where the server has it.
func cut() -> void:
	if _phase != Phase.PLAY:
		interrupt()
	elif _cut_s <= 0.0:
		_cut_s = CUT_S


## The body does something else: the crate goes at once where the server has it.
func interrupt() -> void:
	_expected_s = 0.0
	if _phase == Phase.NONE or _phase == Phase.JOIN:
		return
	_from_ground = _share().x <= 0.0
	_from = _player.transform * _drawn if _from_ground else _drawn
	_enter(Phase.JOIN)


## Nobody sees this body, or it is somewhere else: nothing is left of it.
func drop() -> void:
	_expected_s = 0.0
	_let_go()
	_turned = 0.0


## Is there a gesture under way, the walk up to it included?
func is_on() -> bool:
	return _phase == Phase.WALK or _phase == Phase.PLAY


## Does the server walk the body up to it: its keys do not set its gait?
func walks() -> bool:
	return _phase == Phase.WALK


## Are the hands no longer for a tool: the owner has asked for it already?
func takes_hands() -> bool:
	return is_on() or _expected_s > 0.0


## Does the head go with the clip: all the way down to the ground and back?
func moves_head() -> bool:
	return _phase == Phase.PLAY or _phase == Phase.JOIN


## Does the body have the crate in its arms for whoever sees it, when it is [param said] to carry one?
func carries(said: bool) -> bool:
	if _expected_s > 0.0:
		return _expected == PLACE
	return _kind == PLACE if _phase == Phase.WALK else said


## How the body is turned from where it looks (rad, about its up).
func turned() -> float:
	return _turned


## How fast the body that is drawn turns over its feet (rad/s), when the look turns at [param look] rad/s.
func yaw_rate(look: float) -> float:
	return _turning if _phase == Phase.PLAY else look + _turning


## A frame of [param delta] s goes by, the body going [param speed] m/s: the clip it plays now, or none.
func update(delta: float, speed: float) -> StringName:
	_expected_s = maxf(_expected_s - delta, 0.0)
	_plain_s = maxf(_plain_s - delta, 0.0)
	_missed_s = maxf(_missed_s - delta, 0.0)
	if _phase == Phase.NONE:
		_come_back(delta)
		return &""
	_since_s += delta * (absf(_anim.speed_scale) if _phase == Phase.JOIN and _rises else 1.0)  # (a crossfade goes as fast as the clip)
	_starts = false
	if _player.get_parent() != _frame or (_sync != null and not is_instance_valid(_sync)):
		drop()
	elif _phase == Phase.WALK and _since_s >= _wait_s:
		if _said:
			_play()
		else:
			_missed = _kind
			_missed_s = TOO_LATE_S
			interrupt()
	elif _phase == Phase.PLAY and (_player.datapad_raised or (_since_s > LEAVES_AFTER_S and speed > LEAVES_MPS)):
		interrupt()
	elif _phase == Phase.PLAY and _time >= _times.z:
		interrupt()  # what is left to join: how far they looked away meanwhile
	elif _phase == Phase.PLAY and _cut_s > 0.0:
		_cut_s -= delta
		if _cut_s <= 0.0 or speed > LEAVES_MPS:
			interrupt()
	if _phase == Phase.PLAY:
		_stay_turned(delta)
	if _phase != Phase.PLAY:
		_come_back(delta)
	return _clips[_kind] if _phase == Phase.PLAY else &""


## The body stays turned to what it lifts or lays, whatever its player looks at, until it stands up again.
func _stay_turned(delta: float) -> void:
	var from_look: float = _from_look()
	if absf(from_look) > LOOK_MOST:
		interrupt()
		return
	var late: float = move_toward(_late, 0.0, TURN_RPS * delta)
	_turning = (late - _late) / delta if delta > 0.0 else 0.0
	_late = late
	if _time > _rises_from:
		var comes: float = clampf(-from_look, -RISE_TURN_RPS * delta, RISE_TURN_RPS * delta)
		_ahead = _ahead.rotated(_player.transform.basis.y.normalized(), comes)
		from_look += comes
		_turning += comes / delta if delta > 0.0 else 0.0
	_turned = from_look + _late


func _come_back(delta: float) -> void:
	var turned_now: float = move_toward(_turned, 0.0, TURN_RPS * delta)
	_turning = (turned_now - _turned) / delta if delta > 0.0 else 0.0
	_turned = turned_now


## How far what the body is turned to is from where its player looks (rad, about its up).
func _from_look() -> float:
	return (-_player.transform.basis.z).signed_angle_to(_ahead, _player.transform.basis.y)


## Where in its clip the gesture starts (s) when it does so this frame, else -1.
func starts_at() -> float:
	return _times.x if _starts else -1.0


## The clip has the body at [param time] (s): the crate is drawn with it.
func follow(time: float) -> void:
	if _phase == Phase.PLAY:
		_time = time
	if _phase == Phase.NONE or _sync == null:
		return
	var held: bool = _sync.get_parent().get_parent() == _player
	if held != (_kind == LIFT) or (not held and _sync.get_parent().get_parent() != _frame):
		_let_go()  # it changed hands again
		return
	var share: Vector2 = _share()
	var there: Transform3D = _sync.placed()  # for the server: in the arms, or on the ground
	var arms: Transform3D = there if held else _mount
	var ground: Transform3D = _player.transform.affine_inverse() * (_lies if held else there)
	if _phase == Phase.JOIN:
		var from: Transform3D = _player.transform.affine_inverse() * _from if _from_ground else _from
		var gone: float = clampf(_since_s / RISE_S, 0.0, 1.0) if _rises else smoothstep(0.0, JOIN_S, _since_s)
		_drawn = from.interpolate_with(arms if held else ground, _risen(gone) if _rises else gone)
		if gone >= 1.0:
			_sound_taken()
			_let_go()
			return
	else:
		var turn := Transform3D(Basis(Vector3.UP, _turned), Vector3.ZERO)
		var lies: Transform3D = turn.affine_inverse() * ground
		if _kind == LIFT and _phase == Phase.PLAY:
			lies.basis = turned_to(lies.basis, arms.basis, smoothstep(_held_from + HAND_ON_S, _times.y, _time))
		_drawn = turn * between(lies, arms, share)
		if share.x > 0.0:
			_sound_taken()
		elif _kind == PLACE and _phase == Phase.PLAY:
			return  # it lies there: the hands leave it (see holds)
	_sync.draw_at(_drawn if held else _player.transform * _drawn)


## How far up the hands are, from where they were when the gesture was cut short to the arms, once the body has gone [param gone] of the
## crossfade by which it stands up again: the crate comes up with them, whatever the way the body does.
func _risen(gone: float) -> float:
	var up: float = (_hands_height() - _hands_from) / maxf(_hands_to - _hands_from, 0.1)
	return lerpf(clampf(up, 0.0, 1.0), 1.0, smoothstep(0.6, 1.0, gone))


## How high (m) the clip has the hands over the feet, halfway between the wrists.
func _hands_height() -> float:
	var between: Vector3 = (_skeleton.get_bone_global_pose(_wrists.x).origin + _skeleton.get_bone_global_pose(_wrists.y).origin) * 0.5
	return _player.to_local(_skeleton.to_global(between)).y


## The body has been moved since then, this frame (PlayerClient): the crate is drawn again, with it or left where it lies.
func moved() -> void:
	if _phase != Phase.NONE:
		follow(_time)


## The crate from where it lies, [param ground], to the arms, [param arms], once the hands have gone [param share] of the way: up (x),
## and towards the body (y). Pure.
static func between(ground: Transform3D, arms: Transform3D, share: Vector2) -> Transform3D:
	var at: Vector3 = ground.origin.lerp(arms.origin, share.x)
	at.z = lerpf(ground.origin.z, arms.origin.z, share.y)
	var turn: Quaternion = ground.basis.get_rotation_quaternion().slerp(arms.basis.get_rotation_quaternion(), clampf(share.x, 0.0, 1.0))
	return Transform3D(Basis(turn), at)


## The owner's eye, meant to be at [param eye] (the body's frame): there, or higher, clear of what they lift or lay.
func clear_of(eye: Vector3) -> Vector3:
	if _sync == null or not moves_head():
		return eye
	var crate: Node3D = _sync.get_parent()
	_measure(crate, (_sync.placed() if _kind == LIFT else _mount).basis)
	var top: AABB = Transform3D(_drawn.basis * _crate_turn.inverse(), _drawn.origin) * _box
	var beside: float = maxf(maxf(top.position.x - eye.x, eye.x - top.end.x), maxf(top.position.z - eye.z, eye.z - top.end.z))
	var over: float = EYE_OVER_M * (1.0 - smoothstep(0.0, EYE_AROUND_M, beside))
	return Vector3(eye.x, maxf(eye.y, top.end.y + over), eye.z) if over > 0.0 else eye


## Does it say where the hands go (holds)? Else they hold what the body carries as always (BodyRigs).
func has_hands() -> bool:
	return _phase != Phase.NONE


## What the two hands hold of the crate (BodyHands.on_a_crate's, the body's frame), or nothing: the clip has them.
func holds() -> Array:
	var held_at: Vector3 = _held_at
	_held_at = Vector3.INF
	went = Vector3.ZERO
	if _sync == null or _phase == Phase.NONE or (_phase == Phase.WALK and _kind == LIFT) or (_phase == Phase.JOIN and _kind == PLACE) \
			or (_phase == Phase.PLAY and (_time < _held_from or _time > _held_to)):
		return []
	var arms: Transform3D = _sync.placed() if _kind == LIFT else _mount
	_measure(_sync.get_parent(), arms.basis)
	if _box.size == Vector3.ZERO:
		return []
	_held_at = _drawn.origin
	if held_at != Vector3.INF:
		went = _held_at - held_at
	var middle: Vector3 = arms.origin + _box.get_center()
	var on_it: Array = BodyHands.on_a_crate(middle, _box.size * 0.5, _edges)
	var off_ground: float = _drawn.origin.y - _on_ground().origin.y
	var gone: Transform3D = _drawn * arms.affine_inverse()  # from the arms to where it is
	var askew: float = turn_between(Basis(Vector3.UP, _turned), gone.basis)
	var cornered: float = clampf(absf(askew) / CORNERS_FROM, 0.0, 1.0)
	var palms: Basis = Basis(Vector3.UP, -askew * cornered) * gone.basis
	for side in 2:
		var hold: Array = on_it[side]
		if BodyHands.grip_of(hold) == BodyHands.Grip.EDGE and off_ground < EDGES_FROM_M:
			hold[0].y = middle.y - _box.size.y * 0.5 + SIDE_PALM_M
			hold[2] = SIDE_FINGERS
			hold[3] = SIDE_CURL
			hold[4] = BodyHands.Grip.ROUND
		var corner: float = middle.z + _box.size.z * 0.5 * signf(askew) * (1.0 if side == 1 else -1.0)
		hold[0].z = lerpf(hold[0].z, corner, cornered)
		hold[0] = gone * (hold[0] as Vector3)
		hold[1] = palms * (hold[1] as Vector3)
		hold[2] = palms * (hold[2] as Vector3)
	return on_it


func _on_ground() -> Transform3D:
	return _player.transform.affine_inverse() * (_lies if _kind == LIFT else _sync.placed())


func _measure(crate: Node3D, turn: Basis) -> void:
	if crate == _crate_seen and turn.is_equal_approx(_crate_turn):
		return
	_crate_seen = crate
	_crate_turn = turn
	_box = Globals.collision_aabb(crate, Transform3D(turn, Vector3.ZERO))
	_edges = BodyRigs.has_edges(crate, turn)


## How far the crate is from the ground (0) to the arms (1): up, and towards the body. The hands' own way in the clip, whatever the
## crate and the body it is for.
func _share() -> Vector2:
	if _phase != Phase.PLAY:
		return Vector2.ZERO if _kind == LIFT else Vector2.ONE
	return share_at(_path, _times, _time, _kind == LIFT)


## The same for a clip whose wrists go along [param path] (PATH), at [param time] (s) of it; [param times]: its START, HANDS and END.
## [param up]: it takes the crate off the ground. Pure.
static func share_at(path: PackedVector2Array, times: Vector3, time: float, up: bool) -> Vector2:
	if time <= times.y if up else time >= times.y:
		return Vector2.ZERO
	var low: Vector2 = _along(path, times, times.y)
	var high: Vector2 = _along(path, times, times.z if up else times.x)
	var gone: Vector2 = _along(path, times, time) - low
	var raised: float = clampf(gone.x / maxf(high.x - low.x, 0.1), 0.0, 1.0)
	return Vector2(raised, gone.y / (high.y - low.y) if absf(high.y - low.y) > 0.02 else raised)


static func _along(path: PackedVector2Array, times: Vector3, time: float) -> Vector2:
	var at: float = clampf(inverse_lerp(times.x, times.z, time), 0.0, 1.0) * float(path.size() - 1)
	var before: int = mini(int(at), path.size() - 2)
	return path[before].lerp(path[before + 1], at - float(before))


## Reads the clip of [param kind]: false when there is none made for that.
func _learn(kind: StringName) -> bool:
	var clip: StringName = _clips.get(kind, &"")
	if clip == &"" or not _anim.has_animation(clip):
		return false
	var animation: Animation = _anim.get_animation(clip)
	if not animation.has_marker(HANDS) or not animation.has_meta(PATH):
		return false
	_times = Vector3(animation.get_marker_time(START), animation.get_marker_time(HANDS), animation.get_marker_time(END))
	_path = animation.get_meta(PATH)
	var low: float = _along(_path, _times, _times.y).x
	_held_from = _times.x if kind == PLACE else _times.y
	_held_to = _times.z
	_rises_from = _times.z
	var step: float = (_times.z - _times.x) / float(_path.size() - 1)
	for frame in _path.size():
		var time: float = _times.x + step * frame
		if time > _times.y and _path[frame].x > (low + _path[-1].x) * 0.5:
			_rises_from = minf(_rises_from, time)
		if kind == LIFT and time < _times.y and _path[frame].x < low + ON_IT_M:
			_held_from = minf(_held_from, time)
		elif kind == PLACE and time > _times.y and _path[frame].x > low + OFF_IT_M:
			_held_to = minf(_held_to, time)
	return true


func _await_word(kind: StringName) -> void:
	_kind = kind
	_said = false
	_missed_s = 0.0
	_enter(Phase.WALK)
	_wait_s = WORD_S


func _play() -> void:
	_enter(Phase.PLAY)
	_starts = true
	_time = _times.x
	_ahead = -_player.transform.basis.z
	if _sync != null:  # (its place in the frame the body stands in)
		var up: Vector3 = _player.transform.basis.y.normalized()
		var to_it: Vector3 = ((_lies if _kind == LIFT else _sync.placed()).origin - _player.position).slide(up)
		if to_it.length() > NEAR_M:
			_ahead = to_it.normalized()
	_late = _turned - _from_look()


func _enter(phase: Phase) -> void:
	_rises = phase == Phase.JOIN and _kind == LIFT and _phase == Phase.PLAY and _time < _times.z and _wrists.x != -1 and _wrists.y != -1
	if _rises:
		_hands_from = _hands_height()
		_hands_to = _sync.placed().origin.y + WRISTS_M if _sync != null else 1.0
	_phase = phase
	_since_s = 0.0
	_cut_s = 0.0
	_frame = _player.get_parent()


func _let_go() -> void:
	_phase = Phase.NONE
	_starts = false
	if _sync != null and is_instance_valid(_sync):
		_sound_taken()
	_sync = null
	_crate_seen = null


func _sound_taken() -> void:
	if not _heard and _sync != null:
		_heard = true
		_sync.sound_taken()


## Is the body shown at all? One that is not has its crate where the server has it.
func _is_seen() -> bool:
	return _anim != null and _anim.active
