class_name BodyRigs
extends RefCounted
## What a character's body does over its clips, a driver's wheel and the wrist's DataPad apart (CharacterAnimator has those): its
## feet on the ground (BodyIK), its head and chest turned to people (BodyGaze), its hands on what it carries, works or leans on
## (BodyHands). CharacterAnimator makes one for each avatar and drives it once a frame, once the puppet is where it is drawn.
## Only the few bodies nearest to the camera have any of it (among_nearest): the others are their clips alone, past some metres
## nobody sees a foot float.

const CrateGesture := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")

## Bodies that have it at once, the nearest to the camera, and how far (m) at most.
const MOST_BODIES: int = 8
const FARTHEST_M: float = 12.0
## How often (s) a body asks whether it is among those near enough, and reads again what seldom changes.
const ASK_S: float = 0.25
## Seconds to blend the feet in and out, and the gaze.
const FEET_IN_S: float = 0.15
const FEET_OUT_S: float = 0.08
const GAZE_S: float = 0.6
## How fast (1/s) the feet come together, or apart, as the width of the stance changes (CharacterAnimator.stance_width).
const STANCE_RATE: float = 1.5
## Slower than this (m/s) a body stands still, and after this long (s) the slope it has not learned is read under it.
const STILL_MPS: float = 0.15
const SLOPE_AFTER_S: float = 0.5
## Hands with nothing to do ask this often (s) whether there is something for them.
const HANDS_ASK_S: float = 0.1
## Seconds from the word that something is worked to the hand coming back from it: it is there as the door moves
## (PlayerServer.DOOR_REACH_S).
const REACH_S: float = 0.45
## The hand that works something touches it with the tip of its index, which points there from about the shoulder (the body's
## frame, the right one), halfway between that and straight ahead; the palm down and in, the other fingers half closed. The right
## hand, or the left when the thing is this far (m) to the left of the body.
const REACH_FROM := Vector3(0.18, 1.4, 0.0)
const REACH_PALM := Vector3(-0.6, -0.8, 0.0)
const REACH_CURL: float = 0.55
const REACH_LEFT_M: float = 0.15
## A hand takes what is no further than its reach times the first, and lets go past the second.
const TAKES_WITHIN := Vector2(1.02, 1.12)
## A body still for this long (s) rests a hand on a rail that runs by it, no further than this (m) from where the hand hangs
## ([member RAIL_HAND], the body's frame, the right one).
const RAIL_AFTER_S: float = 0.7
const RAIL_REACH_M: float = 0.3
const RAIL_HAND := Vector3(0.3, 0.93, -0.22)
const RAIL_CURL: float = 0.55
## The hand keeps this far (m) from the end of a rail.
const RAIL_MARGIN_M: float = 0.08
## The places of a tool the hands hold it by, left and right: nodes of its scene, whose -Z is where the fingers point and -Y
## where the palm faces.
const GRIPS: Array[StringName] = [&"GripLeft", &"GripRight"]
const GRIP_CURL: float = 0.85
## A crate turned in the arms keeps its bottom edges where its box has them while its faces are square to the body: each within the
## angle of this cosine.
const SQUARE: float = 0.98

## The bodies that ask to be among the nearest, by the instance id of their rigs: how far (m) from the camera.
static var _asking: Dictionary = {}

## What CharacterAnimator lets this body do (its exports of the same names).
var feet_on_ground: bool = true
var looks_at_people: bool = true
var hands_on_things: bool = true
var hips_drop_max: float = BodyIK.MOST_DROP_M
## How far apart it keeps its feet when it stands still, as a share of the clip's stance.
var stance: float = 1.0
## Whether the clip under way has its feet exactly where a flat ground is (CharacterAnimator): they are left there (BodyIK.grounded).
var exact_feet: bool = false
## What takes a crate off the ground, or lays it there, with the whole body: it says then where the hands are.
var crate: CrateGesture = null
## Whether its arms are a gesture's now (an emote): no rail keeps them from it, and the tool is on the belt (CharacterAnimator).
var gesturing: bool = false

var _id: int = 0  # its key in _asking: a RefCounted cannot ask itself any more as it goes
var _player: Node3D = null
var _puppet: Node3D = null
var _skeleton: Skeleton3D = null
var _is_local: bool = false
var _radius: float = 0.25
var _feet: BodyIK = null
var _gaze: BodyGaze = null
var _hands: BodyHands = null
var _near: bool = false  # among the bodies near enough
var _asked: bool = false  # a frame when what seldom changes is read again (ASK_S)
var _ask_in: float = 0.0
var _quiet: bool = true  # nothing under way: a far body costs a test a frame
var _slept: bool = false  # not driven since nobody saw it (sleep): what it does then, it does at once
var _feet_weight: float = 0.0
var _gaze_weight: float = 0.0
var _gaze_on: bool = false
var _reach_seen: int = 0  # Player.reach_serial already played
var _reach_left: float = 0.0
var _reach_side: int = 1
var _still_for: float = 0.0
var _hands_in: float = 0.0  # s before the idle hands ask again
var _in_puppet: Transform3D = Transform3D.IDENTITY  # the skeleton in the puppet
var _space: PhysicsDirectSpaceState3D = null  # what the feet's rays are cast in
var _slope: StandingSlope = null  # being read
var _load: RigidBody3D = null  # what is carried, and its size as it is turned
var _load_turn: Basis = Basis.from_scale(Vector3.ZERO)
var _load_box: AABB = AABB()
var _load_edges: bool = false  # whether it has bottom edges the fingers go under
var _tool: Node3D = null  # the tool whose grips are known
var _tool_grips: Array = []
var _rails: Array = [null, null]  # the rail each hand rests on: [Handrails.Rail, the place on it], or null


## The feet and the gaze, under [param skeleton] before every rig of the arms, which reach from the body as these leave it.
func _init(player: Node3D, puppet: Node3D, skeleton: Skeleton3D, is_local: bool, radius: float) -> void:
	_id = get_instance_id()
	_player = player
	_puppet = puppet
	_skeleton = skeleton
	_is_local = is_local
	_radius = radius
	_reach_seen = _player.reach_serial
	_feet = BodyIK.attach(skeleton)
	if not is_local:  # ours has no head to turn: first person hides it
		_gaze = BodyGaze.attach(skeleton)
		if _gaze != null:
			_gaze.face = puppet.get_node_or_null(^"FaceLife") as FaceLife


## The hands, after the driver's and before the DataPad's: modifiers run in the order they are added.
func add_hands() -> void:
	_hands = BodyHands.attach(_skeleton)
	if _hands != null and _is_local:
		_hands.leans = false


## Another body (HumanAppearance): its bones are measured again.
func remeasure() -> void:
	if _feet != null:
		_feet.remeasure(_skeleton)
	if _hands != null:
		_hands.remeasure(_skeleton)


## Nobody sees this body: its place among the nearest is another's. Its rigs, which the skeleton would go on running for nobody, stop
## as they are.
func sleep() -> void:
	_near = false
	_ask_in = 0.0
	_hands_in = 0.0
	_slept = true
	_asking.erase(_id)
	if _feet != null:
		_feet.rest()
	if _gaze != null:
		_gaze.pause()
	if _hands != null:
		_hands.pause()


## Once a frame, before drive: whether there is anything to do. A body too far from the camera, with nothing under way, has
## not, and costs no more than this.
func at_work(delta: float) -> bool:
	_ask_in -= delta
	_asked = _ask_in <= 0.0
	if _asked:
		_ask_in = ASK_S
		_in_puppet = LocalFrame.of(_skeleton, _puppet)
		_space = _player.get_world_3d().direct_space_state
		var camera: Camera3D = _player.get_viewport().get_camera_3d()
		_near = camera != null and among_nearest(_id, camera.global_position.distance_to(_player.global_position))
	var works: bool = _near or not _quiet
	if _slept or not works:
		_reach_seen = _player.reach_serial  # what it worked while nobody saw it is not played late
		_reach_left = 0.0
		_rails.fill(null)  # nor is the rail it leaned on where it was: it has turned, or gone
	return works


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_asking.erase(_id)


## Is the body whose rigs are [param rigs_id] (instance id), [param distance] (m) from the camera, among those near enough? Every
## body asks, a few times a second.
static func among_nearest(rigs_id: int, distance: float) -> bool:
	if distance > FARTHEST_M:
		_asking.erase(rigs_id)
		return false
	_asking[rigs_id] = distance
	if _asking.size() <= MOST_BODIES:
		return true
	var nearer: int = 0
	for other: int in _asking:
		if _asking[other] < distance:
			nearer += 1
	return nearer < MOST_BODIES


## After at_work: does this body take its settings again now (CharacterAnimator's exports)?
func takes_settings() -> bool:
	return _asked


## Once a frame, once the puppet is in its place: [param stands] whether the body is on its feet.
func drive(delta: float, stands: bool) -> void:
	var sample: Dictionary = _player.locomotion_sample
	_drive_feet(delta, stands and _near and feet_on_ground, sample)
	_drive_gaze(delta, sample)
	_drive_hands(delta, stands, sample)
	_quiet = _feet_weight <= 0.0 and _gaze_weight <= 0.0 and not (_hands != null and _hands.active)
	_slept = false


## [param weight] a frame nearer to 1 when it is [param on], to 0 else, in [param seconds] from the one to the other; at once for
## a body nobody saw.
func _eased(weight: float, on: bool, seconds: float, delta: float) -> float:
	var goal: float = 1.0 if on else 0.0
	return goal if _slept else move_toward(weight, goal, delta / seconds)


func _drive_feet(delta: float, on: bool, s: Dictionary) -> void:
	if _feet == null:
		return
	_feet_weight = _eased(_feet_weight, on, FEET_IN_S if on else FEET_OUT_S, delta)
	if _feet_weight <= 0.0:
		if _feet.active:  # once, on letting go
			_feet.follow(0.0, _player, _puppet, _in_puppet, _space, Vector3.ZERO, 0.0, 0.0, _radius, delta)
		return
	if _feet.stance != stance:
		_feet.stance = move_toward(_feet.stance, stance, delta * STANCE_RATE)
	_feet.grounded = _eased(_feet.grounded, exact_feet, FEET_IN_S, delta)
	_feet.follow(_feet_weight, _player, _puppet, _in_puppet, _space, Vector3(s.get("right", 0.0), 0.0, -float(s.get("forward", 0.0))),
			_yaw_rate(s), hips_drop_max, _radius, delta)
	if _slope != null or (_asked and _still_for > SLOPE_AFTER_S and _feet.asks_slope()):
		_read_slope(_player.get_parent() as Planet)


## How fast the body turns over its feet (radians/s): with its player's look, but for a crate it stays turned to.
func _yaw_rate(s: Dictionary) -> float:
	var look: float = s.get("yaw_rate", 0.0)
	return crate.yaw_rate(look) if crate != null else look


## A body that stood there when it came near: it has gone no way to learn the slope of the planet's relief from.
func _read_slope(planet: Planet) -> void:
	if planet == null or planet.planet_data == null or not _feet.asks_slope():
		_slope = null
		return
	if _slope == null:
		_slope = StandingSlope.new(planet.planet_data, _player.position)
	if _slope.read():
		_feet.take_slope(_slope.rise)
		_slope = null


## An NPC looks at people; a player's avatar looks where its player does (CharacterAnimator), and its head only moves with
## what it says.
func _drive_gaze(delta: float, s: Dictionary) -> void:
	if _gaze == null:
		return
	if _asked:
		_gaze_on = _near and looks_at_people and not _player.floating and not _player.vr_hands_live and not bool(s.get("lying", false))
		_gaze.looks_around = _player.is_npc
	_gaze_weight = _eased(_gaze_weight, _gaze_on, GAZE_S, delta)
	if _gaze_weight <= 0.0 and not _gaze.present:
		return
	var seen_from := Vector3.INF
	if _gaze.looks_around:
		var camera: Camera3D = _player.get_viewport().get_camera_3d()
		seen_from = camera.global_position if camera != null else Vector3.INF
		_gaze.walking = float(s.get("planar_speed", 0.0)) > STILL_MPS
	_gaze.drive(_gaze_weight, seen_from, delta)


func _drive_hands(delta: float, stands: bool, s: Dictionary) -> void:
	if _hands == null:
		return
	if _player.reach_serial != _reach_seen:
		_reach_left = REACH_S if takes_reach() else 0.0
		_reach_side = _side_of(_player.reach_point)
		_reach_seen = _player.reach_serial
	_reach_left -= delta
	_hands_in -= delta
	if _hands_in > 0.0 and _reach_left <= 0.0 and not _hands.active:
		return
	var still: bool = stands and float(s.get("planar_speed", 0.0)) < STILL_MPS and absf(float(s.get("yaw_rate", 0.0))) < STILL_MPS
	_still_for = _still_for + HANDS_ASK_S - _hands_in if still else 0.0
	_hands_in = HANDS_ASK_S
	var ours: bool = _hands_are_ours()
	var seated: bool = bool(s.get("seated", false))
	var holds: Array = _wanted(seated) if ours else []
	_hands.on_lap = ours and seated and not bool(s.get("driver", false))  # (a driver's are on the wheel)
	if holds.is_empty() and not _hands.active and not _hands.on_lap:
		if _slept:
			_hands.drop()  # what they held before is not there
		return
	var to_skeleton: Transform3D = _in_body().affine_inverse()
	var went: Vector3 = to_skeleton.basis * crate.went if crate != null and crate.has_hands() else Vector3.ZERO
	for side in 2:
		var h: Array = holds[side] if not holds.is_empty() else []
		if h.is_empty() or not _within_reach(side, to_skeleton * (h[0] as Vector3), BodyHands.grip_of(h) == BodyHands.Grip.POINTS):
			_hands.let_go(side)
		else:
			_hands.hold(side, to_skeleton * (h[0] as Vector3), to_skeleton.basis * (h[1] as Vector3), to_skeleton.basis * (h[2] as Vector3),
					h[3], BodyHands.grip_of(h), went)
	_hands.drive(delta)


## May this rig move the hands: near enough to be seen, not weightless, no headset's hands on this body?
func _hands_are_ours() -> bool:
	return hands_on_things and _near and not _player.floating and _player.vr_rig == null and not _player.vr_hands_live


## Can hand [param side], or the tip of its index when it [param points], go to [param at] (the skeleton's space), or stay there?
func _within_reach(side: int, at: Vector3, points: bool) -> bool:
	return at.distance_to(_hands.shoulder(side)) < _hands.reach_of(side, points) * (TAKES_WITHIN.y if _hands.holds(side) else TAKES_WITHIN.x)


static func _side_of(at: Vector3) -> int:
	return 0 if at.x < -REACH_LEFT_M else 1


## Does a hand go by itself to what has just been worked (Player.reach_point)? Not to what is too far for it, nor on a body too far
## to be looked at: the clip's own gesture tells it then (CharacterAnimator).
func takes_reach() -> bool:
	if _hands == null or _player.reach_serial == _reach_seen or not _hands_are_ours():
		return false
	var side: int = _side_of(_player.reach_point)
	return _within_reach(side, _in_body().affine_inverse() * _player.reach_point, true)


## How hand [param side] touches [param point] (BodyHands.hold's, the body's frame). Pure.
static func touching(point: Vector3, side: int) -> Array:
	var mirror := Vector3(1.0 if side == 1 else -1.0, 1.0, 1.0)
	var fingers: Vector3 = (point - REACH_FROM * mirror).normalized() + Vector3.FORWARD
	fingers = fingers.normalized() if fingers.length_squared() > 1e-6 else Vector3.FORWARD  # (a point right behind: no way halfway)
	return [point, REACH_PALM * mirror, fingers, REACH_CURL, BodyHands.Grip.POINTS]


## What the two hands hold now, left then right: each [at, palm, fingers, curl] in the body's frame, and after them how it closes
## when not all round it (BodyHands.Grip), empty for a hand that is free; or nothing at all. What is carried first, then a tool, unless
## [param seated], then a rail; and one hand goes to what has just been worked, whatever it held.
func _wanted(seated: bool) -> Array:
	var lifts: bool = crate != null and crate.has_hands()
	var holds: Array = crate.holds() if lifts else _of_the_load()
	if holds.is_empty() and not seated and not lifts:
		holds = _of_the_tool()
	if _still_for <= RAIL_AFTER_S or gesturing:
		_rails.fill(null)
	elif holds.is_empty() and not lifts:
		holds = _of_the_rails()
	if _reach_left > 0.0:
		if holds.is_empty():
			holds = [[], []]
		holds[_reach_side] = touching(_player.reach_point, _reach_side)
	return holds


func _of_the_load() -> Array:
	if not _player.still_carries() and not (crate != null and crate.carries(false)):
		_load = null
		return []
	if not is_instance_valid(_load) or _load.get_parent() != _player:
		_load = null
		_load_turn = Basis.from_scale(Vector3.ZERO)
		for child: Node in _player.get_children():
			if child is RigidBody3D:
				_load = child
				break
	if _load == null:
		return []
	if not _load.basis.is_equal_approx(_load_turn):  # it can be turned in the arms
		_load_turn = _load.basis
		_load_box = Globals.collision_aabb(_load, Transform3D(_load_turn, Vector3.ZERO))
		_load_edges = has_edges(_load, _load_turn)
	if _load_box.size == Vector3.ZERO:
		return []
	return BodyHands.on_a_crate(_load.position + _load_box.get_center(), _load_box.size * 0.5, _load_edges)


## Whether [param carried] is a crate, not a rock or a wheel, its faces square to the body that carries it turned by [param turn].
static func has_edges(carried: Node3D, turn: Basis) -> bool:
	for axis in 3:
		var along: Vector3 = turn[axis].normalized().abs()
		if along[along.max_axis_index()] < SQUARE:
			return false
	return CarryPlacement.is_a_box(carried)


func _of_the_tool() -> Array:
	var held: Node3D = null
	if _player.mining_tool != null and _player.mining_tool.in_hand():
		held = _player.mining_tool.equipment_mount()
	elif _player.repair_held != null:
		held = _player.repair_held.in_hand()
	if held != _tool:
		_tool = held
		_tool_grips = []
		if held != null:
			for grip: StringName in GRIPS:
				_tool_grips.append(held.find_child(grip, true, false))
	if held == null or _tool_grips == [null, null]:
		return []
	var holds: Array = [[], []]
	for side in 2:
		var grip := _tool_grips[side] as Node3D
		if grip != null:
			var there: Transform3D = LocalFrame.of(grip, _player)
			holds[side] = [there.origin, -there.basis.y.normalized(), -there.basis.z.normalized(), GRIP_CURL]
	return holds


## A hand on the rail that runs by, palm down, the fingers over it; which rail and where is chosen once, as the body has come to
## a stop, and kept: on a lift that moves, the place moves with it.
func _of_the_rails() -> Array:
	var body: Transform3D = _player.global_transform
	if _rails == [null, null]:
		_rails = [[], []]
		for rail: Handrails.Rail in Handrails.near(body.origin):
			var to_rail: Transform3D = rail.node.global_transform.affine_inverse() * body
			for side in 2:
				var hand := Vector3(RAIL_HAND.x * (1.0 if side == 1 else -1.0), RAIL_HAND.y, RAIL_HAND.z)
				var place: Vector3 = Handrails.nearest_on(rail, to_rail * hand, RAIL_MARGIN_M)
				var far: float = (to_rail.affine_inverse() * place).distance_to(hand)
				if far < RAIL_REACH_M and (_rails[side].is_empty() or far < _rails[side][2]):
					_rails[side] = [rail, place, far]
	if _rails == [[], []]:
		return []
	var holds: Array = [[], []]
	for side in 2:
		if _rails[side].is_empty() or not is_instance_valid((_rails[side][0] as Handrails.Rail).node):
			continue
		var rail: Handrails.Rail = _rails[side][0]
		var to_body: Transform3D = body.affine_inverse() * rail.node.global_transform
		var at: Vector3 = to_body * (_rails[side][1] as Vector3)
		var along: Vector3 = (to_body.basis * (rail.to - rail.from)).normalized()
		var over: Vector3 = Vector3(at.x, 0.0, at.z).slide(along)
		over = (over.normalized() if over.length() > 0.02 else Vector3.FORWARD)
		holds[side] = [at, Vector3.DOWN, over, RAIL_CURL]
	return holds


## The skeleton in the body's frame, through local transforms alone (LocalFrame): the world is some 4e10 m out.
func _in_body() -> Transform3D:
	return _puppet.transform * _in_puppet
