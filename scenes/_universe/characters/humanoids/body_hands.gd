class_name BodyHands
extends SkeletonModifier3D
## Puts a character's hands on what it holds or touches: the sides of the crate it carries, both handles of a tool, the
## handle or the button E works, a rail it stands by, its own thighs once seated (on_lap). Runs after the feet and the gaze,
## before the DataPad's rig and the screen's (WristRaise, ScreenPoke), which take their arm over this one's as they rise.
##
## Each arm has one hold at a time (Hold): where its palm goes, where the palm faces, where the fingers point and how far
## they close. BodyRigs says them once a frame (hold, let_go), in the SKELETON's space, worked out through local transforms
## only (see WristRaise.drive); this rig eases into them and out.
##
## An arm is posed from its REST, not from the clip's arm turned onto the hold: the elbow bends in its own hinge, low and out,
## and the hand's turn about the forearm (palm up, palm down) is shared between the forearm and the wrist. Turned the short
## way from the clip's arm, an elbow bent sideways, and one joint alone took all of that turn: the skin was wrung like a cloth.

## How a hand closes on what it holds: its fingers by the curl it is told; the index straight, its tip there instead of the palm; or
## the palm against the side of a crate and the fingers round its bottom edge.
enum Grip { ROUND, POINTS, EDGE }

## Seconds a hand takes to reach what it holds, and to let go of it.
const TAKE_S: float = 0.28
const LEAVE_S: float = 0.35
## What a hand holds that is this far (m) from there the frame before is another thing: it goes from the one to the other, in
## TAKE_S too.
const ELSEWHERE_M: float = 0.08
## Which way an elbow hangs from its shoulder: a little out to its side, down, a little behind. It swings round the arm from
## there (radians) to where the arm is most at ease (strain): looked for all round as the hand sets out, by ELBOW_STEP; then
## beside where it is every ELBOW_EVERY_S (a hand on a thigh hardly moves: LAP_ELBOW_EVERY_S), and followed at this rate (1/s).
const ELBOW := Vector3(0.18, -0.5, -0.22)
const ELBOW_ROUND: float = deg_to_rad(120.0)
const ELBOW_STEP: float = deg_to_rad(30.0)
const ELBOW_BESIDE: float = deg_to_rad(8.0)
const ELBOW_EVERY_S: float = 0.1
const LAP_ELBOW_EVERY_S: float = 0.6
const ELBOW_RATE: float = 7.0
## The hand turns this far (radians) on what it holds, about its palm, to follow its forearm: no bar is held quite square.
const HAND_PLAY: float = deg_to_rad(38.0)
## What strains an arm, each angle (radians) or length (m) worth 1 on its own: the wrist bent, the forearm turned about
## itself, the elbow away from where it hangs, over its shoulder, and in the ribs.
const STRAIN_WRIST: float = deg_to_rad(45.0)
const STRAIN_TURN: float = deg_to_rad(60.0)
const STRAIN_SWING: float = deg_to_rad(100.0)
const STRAIN_HIGH_M: float = 0.08
const STRAIN_RIBS_M: float = 0.04
## How far (m) the palm's bones sit from what the palm touches.
const PALM_M: float = 0.022
## Where on the hand the palm's centre is, from the wrist to the knuckles (0..1).
const PALM_AT: float = 0.72
## A finger's last bone is this long, in lengths of the one before.
const LAST_PHALANX: float = 0.85
## How far (degrees) each joint of a finger closes round what it holds, knuckle out, at a full curl.
const CURL_DEG: Array[float] = [62.0, 78.0, 45.0]
## A crate is held as people hold a box (measured on one filmed, December 2026): the palms against its sides, their centre this far
## (m) over its bottom edges, the hands pointing down and a little ahead, the fingers bent to lie under it (under_an_edge). A hand
## stays as it is on it while its wrist bends no further than the first (radians); it turns as much as that takes, up to the second.
## They are at its middle, but no further ahead of the body's axis than this (m), for the elbows to stay bent, nor nearer than that to
## its near side.
const EDGE_AHEAD_M: float = 0.23
const EDGE_WITHIN_M: float = 0.07
const EDGE_PALM_M: float = 0.02
const EDGE_FINGERS := Vector3(0.0, -0.866, -0.5)
const EDGE_WRIST: float = deg_to_rad(33.0)
const EDGE_PLAY: float = deg_to_rad(30.0)
## The bones of a finger are this far (m) from what it touches; each of its joints straightens this much from how it rests, and bends
## no further than that, knuckle out (radians). One that would reach, straight, no further than the first of these under the edge (m)
## lies on the side of the crate; past the second it goes round the edge. A hand turned by more than the last (radians) has its
## fingers bent anew.
const FINGER_M: float = 0.009
const STRAIGHTENS: float = 0.25
const BENDS_MOST: Array[float] = [1.57, 1.75, 1.05]
const ROUND_IT_M := Vector2(0.018, 0.036)
const EDGE_ANEW: float = deg_to_rad(0.15)
## The half widths and the half heights (m, least and most) of what is held so: a narrower crate has no room for eight fingers under
## it, a wider or a taller one has its bottom edges out of the arms' reach, and the ones of a lower crate are too high for hands that
## point down. Those are held by the sides alone, as what has no edges (a rock): this share of the half height under the middle, the
## fingers pointing this much down.
const EDGE_WIDTHS_M := Vector2(0.08, 0.23)
const EDGE_HEIGHTS_M := Vector2(0.17, 0.225)
const UNDER_MIDDLE: float = 0.3
const FINGERS_DOWN: float = 0.3
## Past this half width (m) no arm goes round a crate: it is held from under its near edge, the hands this far apart (m).
const WIDEST_HALF_M: float = 0.36
const UNDER_HALF_M: float = 0.24
## The hands hold a crate no nearer to the body than this (m, ahead of its axis).
const NEAREST_M: float = 0.16
## A hand that falls short is helped by the back, as far as it needs: the chest turns that shoulder ahead and leans towards it, no
## further than this (radians), each bone of the back taking its share. That takes a hand this much further (m): turned alone,
## turned and leaning.
const TURN_MOST: float = deg_to_rad(30.0)
const LEAN_MOST: float = deg_to_rad(20.0)
const BACK_HELPS_M := Vector2(0.08, 0.2)
const BACK: Array = [["Spine", 0.4], ["Chest", 0.35], ["UpperChest", 0.25]]
## The bones of a thumb. The clips have it as at rest, well out of the palm's plane: in what a flat hand lies on. Closed less
## than this on something, a hand has it lifted by that angle (radians), beside the palm; round a handle it is the clip's.
const THUMB: Array[String] = ["ThumbMetacarpal", "ThumbProximal", "ThumbDistal"]
const FLAT_CURL: float = 0.4
const THUMB_LIFT: float = deg_to_rad(26.0)
## ... and brought this share of the way back to the fingers.
const THUMB_IN: float = 0.3
## The share of the hand's turn about the forearm that the forearm takes, the wrist has the rest.
const FOREARM_TURNS: float = 0.55
## A seated body lays its hands on its thighs (on_lap): the clips were made on slimmer ones, and have them inside. A palm that
## comes this near (m) over where it lies is taken there, and let go past the second.
const LAP_TAKES_M := Vector2(0.02, 0.05)
## How often (s) the clip is asked where it has them.
const LAP_ASK_S: float = 0.08
## Where on a thigh a hand lies: as far from the hip as the clip has it, but no nearer than somewhere between these shares of the
## way to the knee, its own for each hand of each body, nor further than this one: nearer, the elbows stick out; no further to
## either side of its top than this share of its thickness; this far (m) into the cloth.
const LAP_NEAREST := Vector2(0.58, 0.7)
const LAP_FARTHEST: float = 0.9
const LAP_ASIDE: float = 0.06
const LAP_PRESS_M: float = 0.004
## It points towards the knee, inward by no more than this (radians), each finger closed that much, index to little: at rest they
## bend a little, on a thigh they lie nearly straight, and less spread: that share of the way to all pointing the same way.
const LAP_INWARD: float = deg_to_rad(16.0)
const LAP_CURLS: Array[float] = [0.08, -0.08, -0.13, -0.2]
const LAP_GATHER: float = 0.65
## The lap (HumanBuilder.Baked.lap) of a body nobody measured.
const LAP_UNKNOWN: Array[Vector2] = [Vector2(0.4, 0.1), Vector2(0.7, 0.09)]
## An arm reaches with its elbow still a little bent: this share of its length.
const STRAIGHTEST: float = 0.985
## The emote a body plays as it works a door or a button (PlayerServer._relay_reach).
const REACH_EMOTE: String = "interact"
## The hands of a body seen again (pause) are where they are told to be for so many frames, not on their way there: the first asks
## the clip whether it has them on the thighs.
const SEEN_AGAIN: int = 2

## Whether the chest leans to help a hand, besides turning. Not on our own body: under the first-person camera it shows its collar.
var leans: bool = true
## Whether the body is seated with its hands free: they lie on its thighs where the clip has them there.
var on_lap: bool = false

var _arms: Array[HandsOnWheel.Arm] = []
var _rests: Array[Rest] = [Rest.new(), Rest.new()]
var _holds: Array[Hold] = [Hold.new(), Hold.new()]
var _back: Array = []  # [bone, share] of each bone of BACK, empty on a rig that lacks one
var _head: int = -1
var _legs: Array = []  # [thigh bone, shin bone] of the left leg and of the right one, empty on a rig that lacks one
var _lap := PackedVector2Array()  # how thick the thighs are (HumanBuilder.Baked.lap)
var _lap_from := Vector2(randf_range(LAP_NEAREST.x, LAP_NEAREST.y), randf_range(LAP_NEAREST.x, LAP_NEAREST.y))
var _lap_in: float = 0.0  # s before the clip is asked again (LAP_ASK_S)
var _seen_again: int = 0  # frames left of SEEN_AGAIN


## What one hand holds: all in the skeleton's space.
class Hold:
	var on: bool = false
	var laid: bool = false  # nothing held: on the thigh (on_lap)
	var on_thigh: bool = false  # ... which is where it was last told to go: what it closes on
	var thumb: float = 0.0  # eased, 0 = the clip's thumb .. 1 = beside the palm
	var weight: float = 0.0  # eased, 0 = the clip's arm .. 1 = the hand there
	var at: Vector3 = Vector3.ZERO  # the palm's centre, on what it touches
	var palm: Vector3 = Vector3.LEFT  # where the palm faces
	var fingers: Vector3 = Vector3.BACK  # where the fingers point
	var curl: float = 0.0  # 0 flat .. 1 closed
	var grip: Grip = Grip.ROUND
	var wrist: Vector3 = Vector3.ZERO  # where that has the wrist, this frame, and how the hand is turned (_aim)
	var hand: Basis = Basis.IDENTITY
	var passing: float = 0.0  # 1 .. 0 on its way from what it held before: the wrist, the hand and the fingers' joints there
	var from_wrist: Vector3 = Vector3.ZERO
	var from_hand: Quaternion = Quaternion.IDENTITY
	var from_closed: Array[Quaternion] = []
	var elbow: float = 0.0  # how far round the arm its elbow is (radians, from where it hangs), and where it goes
	var elbow_to: float = 0.0
	var elbow_in: float = 0.0  # seconds before that is looked for again
	var anew: bool = true  # ... all round the arm: the hand sets out, or goes to something else
	var play: float = 0.0  # how far the hand is turned on what it holds (radians, HAND_PLAY), and where that goes
	var play_to: float = 0.0
	var closed: Array[Quaternion] = []  # the fingers' joints (Rest.joints), closed by closed_by in the way of closed_as
	var closed_by: float = -1.0
	var closed_as: Grip = Grip.ROUND
	var closed_at: float = 0.0  # ... under an edge, the hand turned by this much (play)
	var draped: bool = false  # ... or each as on a thigh (LAP_CURLS)


## An arm at rest: its bones, from the frame of their direction and of the elbow's hinge (_frame), which turn with it.
class Rest:
	var upper: Basis = Basis.IDENTITY
	var lower: Basis = Basis.IDENTITY
	var hand: Basis = Basis.IDENTITY  # in the forearm bone's space
	var down: Vector3 = Vector3.UP  # shoulder to elbow, in the upper arm bone's space
	var along: Vector3 = Vector3.UP  # elbow to wrist, in the forearm bone's space
	var joints: PackedInt32Array = []  # the fingers' bones, one finger after the other, knuckle out
	var thumb: Array = []  # [bone, its rotation] of each joint of the thumb, beside the palm
	var palm: Vector3 = Vector3.ZERO  # from the wrist to what the palm touches, and to the tip of the index: X where the
	var tip: Vector3 = Vector3.ZERO  # fingers point, Y where the palm faces (_hand_of)
	var to_bone: Basis = Basis.IDENTITY  # from that frame to the hand bone's


## Build the rig under [param skeleton]. Null when an arm lacks a bone.
static func attach(skeleton: Skeleton3D) -> BodyHands:
	if skeleton == null:
		return null
	var rig := BodyHands.new()
	rig.name = "BodyHands"
	for side: String in ["Left", "Right"]:
		var arm: HandsOnWheel.Arm = HandsOnWheel.arm_of(skeleton, side)
		if arm == null:
			rig.free()
			return null
		rig._arms.append(arm)
	for part: Array in BACK:
		if skeleton.find_bone(part[0]) == -1:
			rig._back.clear()
			break
		rig._back.append([skeleton.find_bone(part[0]), part[1]])
	rig._head = skeleton.find_bone("Head")
	for side: String in ["Left", "Right"]:
		rig._legs.append([skeleton.find_bone(side + "UpperLeg"), skeleton.find_bone(side + "LowerLeg")])
	if rig._legs.any(func(leg: Array) -> bool: return leg.has(-1)):
		rig._legs.clear()
	rig._measure_rests(skeleton)
	skeleton.add_child(rig)
	rig.active = false
	return rig


## Measure the arms again from the skeleton's rests: a new body (HumanAppearance) moved the joints.
func remeasure(skeleton: Skeleton3D) -> void:
	for i in _arms.size():
		HandsOnWheel._measure_arm(skeleton, _arms[i], i == 0)
	_measure_rests(skeleton)


## The rest pose holds the arms out, the crook of the elbows ahead (+Z): that is what says where their hinge is.
func _measure_rests(skeleton: Skeleton3D) -> void:
	_lap = skeleton.get_meta(&"lap", PackedVector2Array())
	if _lap.is_empty():
		_lap = PackedVector2Array(LAP_UNKNOWN)
	for i in _arms.size():
		var upper: Transform3D = skeleton.get_bone_global_rest(_arms[i].upper).orthonormalized()
		var lower: Transform3D = skeleton.get_bone_global_rest(_arms[i].lower).orthonormalized()
		var hand: Transform3D = skeleton.get_bone_global_rest(_arms[i].hand).orthonormalized()
		var hinge: Vector3 = (lower.origin - upper.origin).cross(Vector3.BACK)
		var rest: Rest = _rests[i]
		rest.upper = _frame(lower.origin - upper.origin, hinge).inverse() * upper.basis
		rest.lower = _frame(hand.origin - lower.origin, hinge).inverse() * lower.basis
		rest.hand = lower.basis.inverse() * hand.basis
		rest.down = upper.basis.inverse() * (lower.origin - upper.origin).normalized()
		rest.along = lower.basis.inverse() * (hand.origin - lower.origin).normalized()
		rest.to_bone = Basis(_arms[i].reach, _arms[i].palm, _arms[i].reach.cross(_arms[i].palm)).inverse()
		rest.palm = Vector3(_arms[i].knuckles * PALM_AT, PALM_M, 0.0)
		rest.tip = rest.to_bone * _tip_of(skeleton, _arms[i], hand)
		rest.thumb = _thumb_beside(skeleton, _arms[i], hand, "Left" if i == 0 else "Right")
		_holds[i].closed_by = -1.0


## The tip of the index at rest, in the space of the hand bone: past its last joint, nearly as far as that is from the one before.
static func _tip_of(skeleton: Skeleton3D, arm: HandsOnWheel.Arm, hand: Transform3D) -> Vector3:
	var index: Array = arm.fingers[0]
	if index[-1] == -1 or index[-2] == -1:
		return arm.reach * arm.knuckles * 2.0
	var last: Vector3 = skeleton.get_bone_global_rest(index[-1]).origin
	return hand.affine_inverse() * (last + (last - skeleton.get_bone_global_rest(index[-2]).origin) * LAST_PHALANX)


## [bone, its rotation] of each joint of a thumb lifted beside the palm (THUMB_LIFT), empty on a hand that lacks one.
static func _thumb_beside(skeleton: Skeleton3D, arm: HandsOnWheel.Arm, hand: Transform3D, side: String) -> Array:
	var out: Array = []
	for joint: String in THUMB:
		var bone: int = skeleton.find_bone(side + joint)
		if bone == -1:
			return []
		out.append([bone, skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()])
	var along: Vector3 = hand.basis.inverse() * (skeleton.get_bone_global_rest(out[-1][0]).origin
			- skeleton.get_bone_global_rest(out[0][0]).origin)
	var back := Quaternion(arm.palm, along.slide(arm.palm).signed_angle_to(arm.reach, arm.palm) * THUMB_IN)
	out[0][1] = back * Quaternion(arm.palm.cross(along).normalized(), THUMB_LIFT) * (out[0][1] as Quaternion)
	return out


## The frame of a bone that runs [param along] beside an elbow that bends about [param hinge].
static func _frame(along: Vector3, hinge: Vector3) -> Basis:
	var x: Vector3 = along.normalized()
	var z: Vector3 = (hinge - x * hinge.dot(x)).normalized()
	return Basis(x, z.cross(x), z)


## The shoulder of arm [param side] (0 left, 1 right) as the clip has it now, skeleton's space.
func shoulder(side: int) -> Vector3:
	return get_skeleton().get_bone_global_pose(_arms[side].upper).origin


## How far (m) from its shoulder, as the clip has it, arm [param side]'s palm goes, or the tip of its index when it
## [param points], the back's help included.
func reach_of(side: int, points: bool = false) -> float:
	var rest: Rest = _rests[side]
	return _arms[side].length + (rest.tip.x if points else rest.palm.x) + (BACK_HELPS_M.y if leans else BACK_HELPS_M.x)


## Is hand [param side] on something, or on its way to it?
func holds(side: int) -> bool:
	return _holds[side].on


## Hand [param side] (0 left, 1 right) goes to [param at], its palm facing [param palm], its fingers pointing
## [param fingers] and closed by [param curl] (0..1), in the way of [param grip] (its index's tip goes there when it points), all
## in the skeleton's space. Said again every frame it holds; [param went]: how far what it holds has gone since, the hand with it.
func hold(side: int, at: Vector3, palm: Vector3, fingers: Vector3, curl: float, grip: Grip = Grip.ROUND, went := Vector3.ZERO) -> void:
	var h: Hold = _holds[side]
	h.on = true
	h.on_thigh = false
	h.at += went
	h.wrist += went
	h.from_wrist += went
	_go_to(h, at, palm, fingers, curl, grip)


## The Grip of a hold said as an array ([at, palm, fingers, curl], and its grip when it is not ROUND). Pure.
static func grip_of(held: Array) -> Grip:
	return held[4] if held.size() > 4 else Grip.ROUND


static func _go_to(h: Hold, at: Vector3, palm: Vector3, fingers: Vector3, curl: float, grip: Grip) -> void:
	if h.weight > 0.0 and (h.grip != grip or h.at.distance_squared_to(at) > ELSEWHERE_M * ELSEWHERE_M):
		h.passing = 1.0
		h.anew = true
		h.play_to = 0.0
		h.from_wrist = h.wrist
		h.from_hand = h.hand.get_rotation_quaternion()
		h.from_closed = h.closed.duplicate()
	h.at = at
	h.palm = palm
	h.fingers = fingers
	h.curl = curl
	h.grip = grip


## Hand [param side] goes back to the clip, or to its thigh (on_lap).
func let_go(side: int) -> void:
	if _holds[side].on:
		_holds[side].on = false
		_lap_in = 0.0


## Once a frame, after the holds are said: whether there is anything to do, and how far each hand is in it.
func drive(delta: float) -> void:
	var at_once: bool = _seen_again > 0
	if at_once:
		_seen_again -= 1
		delta = INF
	var seated: bool = on_lap and not _legs.is_empty()
	var any: bool = seated
	for h in _holds:
		h.laid = h.laid and seated and not h.on
		var there: bool = h.on or h.laid
		h.weight = move_toward(h.weight, 1.0 if there else 0.0, delta / (TAKE_S if there else LEAVE_S))
		if there:
			var beside: bool = h.grip == Grip.EDGE or (h.curl < FLAT_CURL and h.grip == Grip.ROUND)
			h.thumb = move_toward(h.thumb, 1.0 if beside else 0.0, delta / TAKE_S)
		elif h.weight <= 0.0:
			h.thumb = 0.0
			h.anew = true
		if at_once:
			h.passing = 0.0
		any = any or h.weight > 0.0
	active = any


## At once, nothing held: the arms are the clip's.
func drop() -> void:
	for h in _holds:
		h.on = false
		h.laid = false
		h.weight = 0.0
		h.passing = 0.0
		h.thumb = 0.0
		h.anew = true
	_seen_again = 0
	active = false


## Nobody sees this body any more: the arms cost nothing. Seen again (drive), its hands are where they are told to be, at once.
func pause() -> void:
	active = false
	_seen_again = SEEN_AGAIN
	_lap_in = 0.0


## Where the two hands hold a crate whose box, once turned, reaches [param half] (m) each way from its middle [param middle]
## (the body's frame: +X right, -Z ahead): [left, right], each [at, palm, fingers, curl], and their Grip. By its sides when an arm
## goes round it, the fingers under its bottom edges if it has [param edges] within reach; else from under its near edge. Pure.
static func on_a_crate(middle: Vector3, half: Vector3, edges: bool = true) -> Array:
	var under: bool = edges and half.x > EDGE_WIDTHS_M.x and half.x < EDGE_WIDTHS_M.y \
			and half.y > EDGE_HEIGHTS_M.x and half.y < EDGE_HEIGHTS_M.y
	var out: Array = []
	for side in 2:
		var right: float = 1.0 if side == 1 else -1.0
		if under:
			var ahead: float = minf(maxf(middle.z, -EDGE_AHEAD_M), minf(middle.z + half.z - EDGE_WITHIN_M, -NEAREST_M))
			out.append([Vector3(middle.x + right * half.x, middle.y - half.y + EDGE_PALM_M, ahead),
					Vector3(-right, 0.0, 0.0), EDGE_FINGERS.normalized(), 1.0, Grip.EDGE])
		elif half.x <= WIDEST_HALF_M:
			out.append([Vector3(middle.x + right * half.x, middle.y - half.y * UNDER_MIDDLE, minf(middle.z, -NEAREST_M)),
					Vector3(-right, 0.0, 0.0), Vector3(0.0, -FINGERS_DOWN, -1.0).normalized(), 0.12])
		else:
			var near: float = minf(middle.z + half.z, -NEAREST_M)
			out.append([Vector3(middle.x + right * minf(half.x * 0.7, UNDER_HALF_M), middle.y - half.y, near - 0.05), Vector3.UP,
					Vector3(-right * 0.35, 0.0, -1.0).normalized(), 0.3])
	return out


## The `action` event of the [param n]-th time a hand goes to what it works, at [param point] (the body's frame), with the
## body's own gesture (an emote): "emote:interact:<n>:x:y:z", or "emote:interact:<n>" when the point is not known (null).
static func reach_action(n: int, point: Variant) -> String:
	return "emote:%s:%d" % [REACH_EMOTE, n] + (":%.3f:%.3f:%.3f" % [point.x, point.y, point.z] if point != null else "")


## The point of a reach_action, null when [param action] has none.
static func parse_reach(action: String) -> Variant:
	var parts: PackedStringArray = action.split(":")
	if parts.size() != 6 or parts[0] != "emote":
		return null
	return Vector3(parts[3].to_float(), parts[4].to_float(), parts[5].to_float())


func _process_modification_with_delta(delta: float) -> void:
	var skeleton: Skeleton3D = get_skeleton()
	if skeleton == null or delta <= 0.0:  # (0: a pass of the physics step, before the one that is drawn)
		return
	_lap_in -= delta
	if on_lap and _lap_in <= 0.0 and not _legs.is_empty():
		_lap_in = LAP_ASK_S
		for side in 2:
			_lay(skeleton, side)
	for side in 2:
		if _holds[side].weight > 0.0:
			_aim(_rests[side], _holds[side], delta)
	if not _back.is_empty() and _holds.any(_may_fall_short):
		_bend_back(skeleton)
	for side in 2:
		if _holds[side].weight > 0.0:
			_place(skeleton, side, delta)


## A hand on its thigh does not, once there.
static func _may_fall_short(h: Hold) -> bool:
	return h.weight > 0.0 and (not h.laid or h.passing > 0.0)


## Hand [param side] on its thigh when it holds nothing and the clip has it there, or in it: from this frame's pose of the clip.
func _lay(skeleton: Skeleton3D, side: int) -> void:
	var h: Hold = _holds[side]
	if h.on:
		return
	var arm: HandsOnWheel.Arm = _arms[side]
	var hand: Transform3D = skeleton.get_bone_global_pose(arm.hand).orthonormalized()
	var fingers: Vector3 = hand.basis * arm.reach
	var palm: Vector3 = hand.origin + fingers * _rests[side].palm.x + hand.basis * arm.palm * PALM_M
	var place: Array = on_a_thigh(skeleton.get_bone_global_pose(_legs[side][0]).origin,
			skeleton.get_bone_global_pose(_legs[side][1]).origin, _lap, palm, fingers, _lap_from[side])
	h.laid = place[3] < (LAP_TAKES_M.y if h.laid else LAP_TAKES_M.x)
	if h.laid:
		h.on_thigh = true
		_go_to(h, place[0], place[1], place[2], 0.0, Grip.ROUND)


## Where a hand lies on a thigh that runs from [param hip] to [param knee], as thick as [param lap] says
## (HumanBuilder.Baked.lap), when the clip has its palm at [param palm] and its fingers pointing [param fingers]; no nearer to the
## hip than the share [param nearest] of the way: [at, palm, fingers], as hold takes them, and how far (m) the clip has the palm
## over the thigh, negative inside. Pure.
static func on_a_thigh(hip: Vector3, knee: Vector3, lap: PackedVector2Array, palm: Vector3, fingers: Vector3, nearest: float) -> Array:
	var along: Vector3 = knee - hip
	var length: float = along.length()
	along /= length
	var up: Vector3 = Vector3.UP.slide(along).normalized()
	var aside: Vector3 = along.cross(up)
	var share: float = clampf((palm - hip).dot(along) / length, nearest, LAP_FARTHEST)
	var thick: float = thickness_at(lap, share)
	var off: float = clampf((palm - hip).dot(aside), -thick * LAP_ASIDE, thick * LAP_ASIDE)
	var at: Vector3 = hip + along * share * length + aside * off + up * (sqrt(thick * thick - off * off) - LAP_PRESS_M)
	# It lies flat across the thigh, whose top is, and along it on the slope that goes down to the knee.
	var out: Vector3 = (up - along * (thickness_at(lap, share + 0.1) - thickness_at(lap, share - 0.1)) / (0.2 * length)).normalized()
	var ahead: Vector3 = along.slide(out).normalized()
	var askew: float = ahead.signed_angle_to(fingers.slide(out), out)
	return [at, -out, ahead.rotated(out, clampf(askew, -LAP_INWARD, LAP_INWARD)), (palm - at).dot(up)]


## How thick (m) a thigh measured as [param lap] is at [param share] of the way from the hip to the knee. Pure.
static func thickness_at(lap: PackedVector2Array, share: float) -> float:
	for k in range(1, lap.size()):
		if share < lap[k].x:
			return lerpf(lap[k - 1].y, lap[k].y, maxf(0.0, inverse_lerp(lap[k - 1].x, lap[k].x, share)))
	return lap[-1].y


## Where [param h] has the wrist this frame, and how the hand is turned: for the palm, or the index, to touch what it holds,
## on its way there from what it held before.
static func _aim(rest: Rest, h: Hold, delta: float) -> void:
	var on_it: Basis = _hand_of(h)
	h.wrist = _wrist(rest, h, on_it)
	h.hand = on_it * rest.to_bone
	if h.passing > 0.0:
		h.passing = move_toward(h.passing, 0.0, delta / TAKE_S)
		var left: float = smoothstep(0.0, 1.0, h.passing)
		h.wrist = h.wrist.lerp(h.from_wrist, left)
		h.hand = Basis(h.hand.get_rotation_quaternion().slerp(h.from_hand, left))


## Where the wrist of an arm resting as [param rest] goes for its palm, or its index, to touch what [param h] says, its hand as
## [param on_it] (_hand_of).
static func _wrist(rest: Rest, h: Hold, on_it: Basis) -> Vector3:
	return h.at - on_it * (rest.tip if h.grip == Grip.POINTS else rest.palm)


## The hand of [param h] as it is on what it holds: X where the fingers point, Y where the palm faces.
static func _hand_of(h: Hold) -> Basis:
	var fingers: Vector3 = h.fingers.normalized()
	var palm: Vector3 = (h.palm - fingers * h.palm.dot(fingers)).normalized()
	if h.play != 0.0:
		fingers = fingers.rotated(palm, h.play)
	return Basis(fingers, palm, fingers.cross(palm))


## The chest turned and leaning as far as the hands that fall short need it; the head keeps looking where it did.
func _bend_back(skeleton: Skeleton3D) -> void:
	var short := Vector2.ZERO  # how far (m) each hand falls short, left and right
	var share: float = 0.0
	for side in 2:
		var h: Hold = _holds[side]
		if h.weight <= 0.0:
			continue
		short[side] = maxf(0.0, shoulder(side).distance_to(h.wrist) - _arms[side].length * STRAIGHTEST)
		if short[side] > 0.0:
			share = maxf(share, smoothstep(0.0, 1.0, h.weight))
	if share <= 0.0:
		return
	var shoulders: Array[Vector3] = []
	var wrists: Array[Vector3] = []
	var reaches: Array[float] = []
	for side in 2:
		if _holds[side].weight > 0.0:
			shoulders.append(shoulder(side))
			wrists.append(_holds[side].wrist)
			reaches.append(_arms[side].length * STRAIGHTEST)
	# Each bone turns about its own joint: all of them together, about this point, as near as makes no difference.
	var pivot: Vector3 = Vector3.ZERO
	for part: Array in _back:
		pivot += skeleton.get_bone_global_pose(part[0]).origin * float(part[1])
	var towards: Vector3 = Vector3.ZERO
	for i in wrists.size():
		towards += (wrists[i] - pivot) * maxf(0.0, shoulders[i].distance_to(wrists[i]) - reaches[i])
	towards.y = 0.0
	var across: Vector3 = Vector3.UP.cross(towards.normalized()) if leans else Vector3.ZERO
	# (+X is the body's left: turning about +Y brings the right shoulder ahead.)
	var turn: float = TURN_MOST * (short.y - short.x) / (short.x + short.y)
	var bend: float = back_needed(pivot, across, turn, shoulders, wrists, reaches) * share
	if bend <= 0.0:
		return
	var head: Transform3D = skeleton.get_bone_global_pose(_head) if _head != -1 else Transform3D()
	for part: Array in _back:
		var pose: Transform3D = skeleton.get_bone_global_pose(part[0])
		var step := Quaternion(across, LEAN_MOST * bend * float(part[1])) if across.is_normalized() else Quaternion.IDENTITY
		pose.basis = Basis(step * Quaternion(Vector3.UP, turn * bend * float(part[1]))) * pose.basis
		skeleton.set_bone_global_pose(part[0], pose)
	if _head != -1:
		skeleton.set_bone_global_pose(_head, Transform3D(head.basis, skeleton.get_bone_global_pose(_head).origin))


## How much (0..1) of its lean about [param across] (zero: none) and of its [param turn] (radians, about the up) the back takes
## from [param pivot] for every one of [param shoulders] to come within its [param reaches] (m) of its [param wrists]: the
## least that does, to half a millimetre; when none does (what brings one nearer takes the other away), what leaves them the least
## short. Pure.
static func back_needed(pivot: Vector3, across: Vector3, turn: float, shoulders: Array[Vector3], wrists: Array[Vector3],
		reaches: Array[float]) -> float:
	var less: float = 0.0
	var enough: float = 1.0
	var short: float = _short_by(less, pivot, across, turn, shoulders, wrists, reaches)
	if short <= 0.0:
		return 0.0
	var spare: float = -_short_by(enough, pivot, across, turn, shoulders, wrists, reaches)
	if spare <= 0.0:
		var from: float = 0.0
		for _k in 9:  # closing in on where they are the least short
			var third: float = (enough - from) / 3.0
			if _short_by(from + third, pivot, across, turn, shoulders, wrists, reaches) \
					< _short_by(enough - third, pivot, across, turn, shoulders, wrists, reaches):
				enough -= third
			else:
				from += third
		enough = 1.0 if enough == 1.0 else (from + enough) * 0.5
		spare = -_short_by(enough, pivot, across, turn, shoulders, wrists, reaches)
		if spare <= 0.0:
			return enough
	for _k in 5:
		var bend: float = less + (enough - less) * short / (short + spare)
		var left: float = _short_by(bend, pivot, across, turn, shoulders, wrists, reaches)
		if absf(left) < 0.0005:
			return bend
		if left > 0.0:
			less = bend
			short = left
		else:
			enough = bend
			spare = -left
	return enough


## How far (m) the worst off of those hands is from its hold (negative: what it has to spare) with [param bend] of all that.
static func _short_by(bend: float, pivot: Vector3, across: Vector3, turn: float, shoulders: Array[Vector3],
		wrists: Array[Vector3], reaches: Array[float]) -> float:
	var back := Basis(Vector3.UP, turn * bend)
	if across != Vector3.ZERO:
		back = Basis(across, LEAN_MOST * bend) * back
	var worst: float = -INF
	for i in shoulders.size():
		worst = maxf(worst, (pivot + back * (shoulders[i] - pivot)).distance_to(wrists[i]) - reaches[i])
	return worst


## Arm [param side]: the wrist where the palm touches, the elbow low, the hand turned, the fingers closed; all of it as far as
## the hold has come.
func _place(skeleton: Skeleton3D, side: int, delta: float) -> void:
	var arm: HandsOnWheel.Arm = _arms[side]
	var rest: Rest = _rests[side]
	var h: Hold = _holds[side]
	var share: float = smoothstep(0.0, 1.0, h.weight)
	var from: Vector3 = skeleton.get_bone_global_pose(arm.upper).origin
	var out: float = 1.0 if side == 0 else -1.0
	h.elbow_in -= delta
	if h.elbow_in <= 0.0 or h.anew:
		h.elbow_in = LAP_ELBOW_EVERY_S if h.laid else ELBOW_EVERY_S
		if h.anew and h.passing <= 0.0:  # setting out: found at once, not followed
			h.play = 0.0
			h.play_to = 0.0
			_settle(h, arm, rest, from, out, NAN)
			h.play = h.play_to
			_settle(h, arm, rest, from, out, h.elbow_to)
			h.elbow = h.elbow_to
			h.play = h.play_to
			_aim(rest, h, 0.0)
		else:
			_settle(h, arm, rest, from, out, NAN if h.anew else h.elbow_to)
		h.anew = false
	h.elbow = lerpf(h.elbow, h.elbow_to, 1.0 - exp(-ELBOW_RATE * delta))
	h.play = lerpf(h.play, h.play_to, 1.0 - exp(-ELBOW_RATE * delta))
	var posed: Array[Basis] = arm_to(arm, rest, from, h.wrist, h.hand, out, h.elbow)
	var above: Basis = skeleton.get_bone_global_pose(skeleton.get_bone_parent(arm.upper)).basis.orthonormalized()
	_blend(skeleton, arm.upper, (above.inverse() * posed[0]).get_rotation_quaternion(), share)
	_blend(skeleton, arm.lower, (posed[0].inverse() * posed[1]).get_rotation_quaternion(), share)
	_blend(skeleton, arm.hand, (posed[1].inverse() * h.hand).get_rotation_quaternion(), share)
	if h.closed_by != h.curl or h.closed_as != h.grip or h.draped != h.on_thigh \
			or (h.grip == Grip.EDGE and absf(h.play - h.closed_at) > EDGE_ANEW):
		h.closed_by = h.curl
		h.closed_as = h.grip
		h.closed_at = h.play
		h.draped = h.on_thigh
		_close(skeleton, arm, rest, h)
	_close_fingers(skeleton, rest.joints, h, share)
	if h.thumb > 0.0:
		for joint: Array in rest.thumb:
			_blend(skeleton, joint[0], joint[1], share * h.thumb)


## The fingers [param share] (0..1) of the way from the clip's to closed on what they hold.
static func _close_fingers(skeleton: Skeleton3D, joints: PackedInt32Array, h: Hold, share: float) -> void:
	if share >= 1.0 and h.passing <= 0.0:
		for j in joints.size():
			skeleton.set_bone_pose_rotation(joints[j], h.closed[j])
		return
	var left: float = smoothstep(0.0, 1.0, h.passing) if h.from_closed.size() == joints.size() else 0.0
	for j in joints.size():
		_blend(skeleton, joints[j], h.closed[j].slerp(h.from_closed[j], left) if left > 0.0 else h.closed[j], share)


## Look for where the elbow of [param h] is most at ease (easiest_elbow, from [param now]), then for how far the hand turns on
## what it holds to follow that forearm.
static func _settle(h: Hold, arm: HandsOnWheel.Arm, rest: Rest, shoulder: Vector3, out: float, now: float) -> void:
	var on_it: Basis = _hand_of(h)
	var held: Basis = on_it * rest.to_bone
	var wrist: Vector3 = _wrist(rest, h, on_it)
	h.elbow_to = easiest_elbow(arm, rest, shoulder, wrist, held, out, now)
	var forearm: Vector3 = _bent(arm, rest, shoulder, wrist, _pole(wrist - shoulder, out, h.elbow_to))[1] * rest.along
	var flat: Vector3 = forearm - on_it.y * forearm.dot(on_it.y)
	var was: float = h.play_to
	h.play_to = 0.0
	if flat.length() > 0.3:  # the forearm comes square onto the palm (a hand leaned on): no way to turn
		var along: float = h.play + on_it.x.signed_angle_to(flat, on_it.y)
		if h.grip == Grip.EDGE:
			h.play_to = clampf(clampf(was, along - EDGE_WRIST, along + EDGE_WRIST), -EDGE_PLAY, EDGE_PLAY)
		else:
			h.play_to = clampf(along, -HAND_PLAY, HAND_PLAY)


## The upper arm and the forearm (skeleton's space) of [param arm], resting as [param rest], that carry a hand turned as
## [param held] at [param wrist] from [param shoulder]. [param out]: which way its side is, along X (+1 the left arm);
## [param elbow]: how far round the arm (radians) its elbow is from where it hangs. Pure.
static func arm_to(arm: HandsOnWheel.Arm, rest: Rest, shoulder: Vector3, wrist: Vector3, held: Basis, out: float,
		elbow: float) -> Array[Basis]:
	var posed: Array[Basis] = _bent(arm, rest, shoulder, wrist, _pole(wrist - shoulder, out, elbow))
	posed[1] = posed[1] * Basis(rest.along, _turn_of(posed[1], held, rest) * FOREARM_TURNS)
	return posed


## Where the elbow of that arm is most at ease: the least strain, of all round the arm when [param now] is NAN, else of
## [param now] and beside it. Pure.
static func easiest_elbow(arm: HandsOnWheel.Arm, rest: Rest, shoulder: Vector3, wrist: Vector3, held: Basis, out: float,
		now: float) -> float:
	var best: float = now
	var step: float = ELBOW_BESIDE
	var least: float = INF
	if is_nan(now):
		step = ELBOW_STEP
		for k in range(-int(ELBOW_ROUND / ELBOW_STEP), int(ELBOW_ROUND / ELBOW_STEP) + 1):
			var strained: float = strain(arm, rest, shoulder, wrist, held, out, k * ELBOW_STEP)
			if strained < least:
				least = strained
				best = k * ELBOW_STEP
	else:
		least = strain(arm, rest, shoulder, wrist, held, out, now)
	# The bottom of the parabola through it and both its sides.
	var before: float = strain(arm, rest, shoulder, wrist, held, out, best - step)
	var after: float = strain(arm, rest, shoulder, wrist, held, out, best + step)
	var curve: float = before + after - 2.0 * least
	if curve > 1e-6:
		best += step * clampf(0.5 * (before - after) / curve, -1.0, 1.0)
	elif minf(before, after) < least:
		best += step if after < before else -step
	return clampf(best, -ELBOW_ROUND, ELBOW_ROUND)


## How ill at ease (0 at rest) that arm is with its elbow [param elbow] (radians) round from where it hangs. Pure.
static func strain(arm: HandsOnWheel.Arm, rest: Rest, shoulder: Vector3, wrist: Vector3, held: Basis, out: float,
		elbow: float) -> float:
	var posed: Array[Basis] = _bent(arm, rest, shoulder, wrist, _pole(wrist - shoulder, out, elbow))
	var bent: float = (posed[1] * rest.along).angle_to(held * arm.reach) / STRAIN_WRIST
	var turned: float = _turn_of(posed[1], held, rest) / STRAIN_TURN
	var round_it: float = elbow / STRAIN_SWING
	var at: Vector3 = posed[0] * rest.down * arm.upper_length
	var high: float = maxf(0.0, at.y + STRAIN_HIGH_M) / STRAIN_HIGH_M
	var ribs: float = maxf(0.0, -at.x * out) / STRAIN_RIBS_M if at.z < arm.upper_length * 0.5 else 0.0
	return bent * bent + turned * turned + round_it * round_it + high * high + ribs * ribs


## Which way the elbow of an arm that runs [param along] is when it is [param elbow] (radians) round from where it hangs.
static func _pole(along: Vector3, out: float, elbow: float) -> Vector3:
	return Vector3(ELBOW.x * out, ELBOW.y, ELBOW.z).rotated(along.normalized(), elbow * out)


## That arm with its elbow towards [param pole] (from the shoulder), the forearm as at rest about itself.
static func _bent(arm: HandsOnWheel.Arm, rest: Rest, shoulder: Vector3, wrist: Vector3, pole: Vector3) -> Array[Basis]:
	var elbow: Vector3 = HandsOnWheel.elbow_for(shoulder, wrist, shoulder + pole, arm.upper_length, arm.lower_length)
	var hinge: Vector3 = pole.cross(wrist - shoulder)
	return [_frame(elbow - shoulder, hinge) * rest.upper, _frame(wrist - elbow, hinge) * rest.lower]


## How far (radians) a hand turned as [param held] is turned about the forearm [param lower], from the way it rests on it.
static func _turn_of(lower: Basis, held: Basis, rest: Rest) -> float:
	var turned: Quaternion = (lower.inverse() * held * rest.hand.inverse()).get_rotation_quaternion()
	return wrapf(2.0 * atan2(Vector3(turned.x, turned.y, turned.z).dot(rest.along), turned.w), -PI, PI)


## How the fingers' joints are turned once closed by the curl of [param h]: the same wherever the hand is, but under an edge.
static func _close(skeleton: Skeleton3D, arm: HandsOnWheel.Arm, rest: Rest, h: Hold) -> void:
	var axis: Vector3 = arm.reach.cross(arm.palm).normalized()
	var down: Vector3 = (_hand_of(h) * rest.to_bone).inverse() * Vector3.DOWN
	var edge: Vector3 = arm.reach * rest.palm.x + arm.palm * rest.palm.y + down * EDGE_PALM_M
	rest.joints.clear()
	h.closed.clear()
	for f in arm.fingers.size():
		var chain: Array = arm.fingers[f]
		var curl: float = LAP_CURLS[f] if h.on_thigh else (0.0 if h.grip == Grip.POINTS and f == 0 else h.curl)
		var under: Array[float] = []
		if h.grip == Grip.EDGE and not chain.has(-1):
			under = under_an_edge(_bones_of(skeleton, chain), axis, edge, arm.palm, down)
		var parent := Basis.IDENTITY
		for j in chain.size():
			var bone: int = chain[j]
			if bone == -1:
				break
			var from: Basis = parent * skeleton.get_bone_rest(bone).basis
			if h.on_thigh and j == 0 and chain[1] != -1:
				var along: Vector3 = (from * skeleton.get_bone_rest(chain[1]).origin).slide(arm.palm)
				from = Basis(arm.palm, along.signed_angle_to(arm.reach, arm.palm) * LAP_GATHER) * from
			var joint: Basis = Basis(axis, deg_to_rad(CURL_DEG[j] * curl) if under.is_empty() else under[j]) * from
			rest.joints.append(bone)
			h.closed.append((parent.inverse() * joint).get_rotation_quaternion())
			parent = joint


## A finger at rest, in the space of its hand's bone: its knuckle, then each of its three bones from one end to the other.
static func _bones_of(skeleton: Skeleton3D, chain: Array) -> PackedVector3Array:
	var first: Transform3D = skeleton.get_bone_rest(chain[0])
	var second: Transform3D = skeleton.get_bone_rest(chain[1])
	var out: PackedVector3Array = [first.origin, first.basis * second.origin,
			first.basis * second.basis * skeleton.get_bone_rest(chain[2]).origin]
	out.append(out[2] * LAST_PHALANX)
	return out


## How far (radians) each joint of the finger [param bones] (_bones_of) bends about [param axis] for it to go round the bottom
## [param edge] of a crate, a point of it, and lie flat under it, or to lie on its side when it is too high for that. [param inward]:
## which way the crate is from its side, where the palm is; [param down]: down. All in the space of the hand's bone. A hand that turns
## has its fingers bent little by little: none of them jumps. Pure.
static func under_an_edge(bones: PackedVector3Array, axis: Vector3, edge: Vector3, inward: Vector3, down: Vector3) -> Array[float]:
	var straight: Vector3 = bones[0] + bones[1] + bones[2] + bones[3]
	var under: float = smoothstep(ROUND_IT_M.x, ROUND_IT_M.y, (straight - edge).dot(down))
	if under <= 0.0 or under >= 1.0:
		return _bends_on(bones, axis, edge, inward, down, under > 0.0)
	var round_it: Array[float] = _bends_on(bones, axis, edge, inward, down, true)
	var beside: Array[float] = _bends_on(bones, axis, edge, inward, down, false)
	var out: Array[float] = []
	for k in 3:
		out.append(lerpf(beside[k], round_it[k], under))
	return out


## Those bends for a finger that goes [param under] the crate, whatever its height, or stays on its side.
static func _bends_on(bones: PackedVector3Array, axis: Vector3, edge: Vector3, inward: Vector3, down: Vector3, under: bool) -> Array[float]:
	var out: Array[float] = []
	var at: Vector3 = bones[0]
	var bent: float = 0.0
	for k in range(1, 4):
		var there := Vector2((edge - at).dot(down), (edge - at).dot(inward))
		var least: float = bent - STRAIGHTENS
		var turn: float = 0.0
		if not under:
			turn = _bend_to(bones[k], axis, -inward, FINGER_M - there.y, least)
		else:  # its end a finger's thickness under the crate, or as low as it gets
			turn = _bend_to(bones[k], axis, down, there.x + FINGER_M, least)
			if there.y > 0.0:  # ... and none of it nearer than that to the edge
				var past: float = there.angle() - asin(minf(1.0, FINGER_M / there.length()))
				turn = minf(turn, _bend_to(bones[k], axis, down * sin(past) - inward * cos(past), 0.0, least))
		turn = minf(turn, bent + BENDS_MOST[k - 1])
		at += bones[k].rotated(axis, turn)
		out.append(turn - bent)
		bent = turn
	return out


## How far (radians) [param bone] turns about [param axis], past where it goes furthest along [param way], for it to go no further
## than [param level] (m) that way; [param least] or more. Pure.
static func _bend_to(bone: Vector3, axis: Vector3, way: Vector3, level: float, least: float) -> float:
	var still: float = axis.dot(bone) * axis.dot(way)
	var turning := Vector2(way.dot(bone) - still, way.dot(axis.cross(bone)))
	return maxf(least, turning.angle() + acos(clampf((level - still) / maxf(turning.length(), 1e-4), -1.0, 1.0)))


## Turn [param bone] [param share] (0..1) of the way from where it is to [param to] (its local rotation).
static func _blend(skeleton: Skeleton3D, bone: int, to: Quaternion, share: float) -> void:
	skeleton.set_bone_pose_rotation(bone, to if share >= 1.0 else skeleton.get_bone_pose_rotation(bone).slerp(to, share))
