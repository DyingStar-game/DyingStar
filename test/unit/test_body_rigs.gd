extends GutTest
## What a body does over its clips (BodyRigs): nothing for a far one; both hands on what is carried and on a two-handed tool,
## one on what has just been worked; and the slope read under a body that never walked there.

const DT: float = 1.0 / 60.0
const DRILL := "res://scenes/_universe/props/tools/hammerdrill.tscn"


## What the rigs ask of a Player.
class Body:
	extends Node3D
	var reach_serial: int = 0
	var reach_point := Vector3.ZERO
	var locomotion_sample: Dictionary = {}
	var mining_tool: Node = null
	var repair_held: Node = null
	var floating: bool = false
	var vr_hands_live: bool = false
	var vr_rig: Node = null
	var is_npc: bool = false
	var carries: bool = false

	func still_carries() -> bool:
		return carries


## A drill in the hands, as MiningTool says it.
class Tool:
	extends Node
	var is_perforating: bool = false
	var put_away: bool = false
	var mount: Node3D = null

	func in_hand() -> bool:
		return mount != null and not put_away

	func equipment_mount() -> Node3D:
		return mount


## A planet whose ground is one plane, rising by [member rise] (m per m, planet frame) from [member at].
class SlopedGround:
	extends PlanetData
	var at := Vector3.ZERO
	var rise := Vector3.ZERO
	var reads: int = 0

	func carved_surface_dist(dir: Vector3, _memo: Variant = null) -> float:
		reads += 1
		var there: Vector3 = dir * at.length()
		return at.length() + rise.dot(there - at)


var _body: Body
var _puppet: Node3D
var _skeleton: Skeleton3D
var _camera: Camera3D
var _rigs: BodyRigs


func before_each() -> void:
	_body = Body.new()
	add_child_autofree(_body)
	_puppet = (load("res://scenes/_universe/characters/humanoids/human_puppet.tscn") as PackedScene).instantiate()
	_puppet.basis = Basis(Vector3.UP, PI)  # as player.tscn has it: the body looks along its -Z
	_body.add_child(_puppet)
	var anim: AnimationPlayer = _puppet.get_node("AnimationPlayer")
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	anim.play("ds_idle")
	anim.advance(0.5)
	_skeleton = _puppet.find_children("*", "Skeleton3D", true, false)[0]
	_camera = Camera3D.new()
	add_child_autofree(_camera)
	_camera.current = true
	_camera.position = Vector3(0.0, 1.6, -2.5)
	_rigs = BodyRigs.new(_body, _puppet, _skeleton, false, 0.25)
	_rigs.add_hands()


func after_each() -> void:
	_rigs.sleep()
	_rigs = null


func _live(seconds: float) -> void:
	for frame in int(seconds / DT):
		if _rigs.at_work(DT):
			_rigs.drive(DT, true)


func _hands() -> BodyHands:
	return _rigs._hands


func test_a_far_body_does_nothing() -> void:
	_camera.position = Vector3(0.0, 1.6, -40.0)
	_live(1.0)
	assert_false(_rigs.at_work(DT))
	for rig: SkeletonModifier3D in [_rigs._feet, _rigs._gaze, _rigs._hands]:
		assert_false(rig.active, "%s sleeps" % rig.name)


func test_feet_that_are_right_as_the_clip_has_them_are_left_there() -> void:
	_live(0.5)
	assert_eq(_rigs._feet.grounded, 0.0)
	_rigs.exact_feet = true
	_live(BodyRigs.FEET_IN_S * 0.5)
	assert_between(_rigs._feet.grounded, 0.2, 0.8, "little by little, as the clip comes in")
	_live(BodyRigs.FEET_IN_S)
	assert_eq(_rigs._feet.grounded, 1.0)


func test_a_near_body_has_its_feet_on_the_ground() -> void:
	_live(0.5)
	assert_true(_rigs._feet.active)
	assert_false(_hands().active, "its hands are free")
	_camera.position = Vector3(0.0, 1.6, -40.0)
	_live(1.5)
	assert_false(_rigs._feet.active, "and lets go of it once far")


## A crate in the body's arms.
func _carry() -> void:
	var crate := RigidBody3D.new()
	crate.freeze = true
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(0.4, 0.4, 0.4)
	crate.add_child(shape)
	crate.position = Vector3(0.0, 1.15, -0.36)
	_body.add_child(crate)
	_body.carries = true


func test_a_crate_carried_is_held_by_both_hands() -> void:
	_carry()
	_live(0.6)
	for side in 2:
		assert_true(_hands().holds(side), "hand %d on it" % side)
		var at: Vector3 = (_rigs._in_body() * _hands()._holds[side].at)
		assert_almost_eq(absf(at.x), 0.2, 0.01, "on its side")
	_body.carries = false
	_live(0.6)
	assert_false(_hands().holds(0) or _hands().holds(1), "put down: free again")


func test_a_crate_square_to_the_body_is_held_by_its_edges() -> void:
	_carry()
	_live(0.6)
	assert_eq(_hands()._holds[0].grip, BodyHands.Grip.EDGE, "the fingers under it")
	var crate: RigidBody3D = _rigs._load
	crate.basis = Basis(Vector3.UP, PI / 2.0)
	_live(0.6)
	assert_eq(_hands()._holds[0].grip, BodyHands.Grip.EDGE, "turned to another of its sides as well")
	crate.basis = Basis(Vector3.UP, 0.6)
	_live(0.6)
	assert_eq(_hands()._holds[0].grip, BodyHands.Grip.ROUND, "turned askew, its edges are not where its box has them")
	assert_true(_hands().holds(0) and _hands().holds(1), "it is held all the same")
	crate.basis = Basis.IDENTITY
	(crate.get_child(0) as CollisionShape3D).shape = SphereShape3D.new()
	assert_false(BodyRigs.has_edges(crate, crate.basis), "a boulder has none")


# Was (2026-12-25): off the screen the three rigs went on with the skeleton, and back on it the feet and the hands were seen on their
# way to where they already were.
func test_a_body_nobody_sees_costs_nothing_and_is_found_as_it_is() -> void:
	_carry()
	_live(0.6)
	_rigs.sleep()
	for rig: SkeletonModifier3D in [_rigs._feet, _rigs._gaze, _rigs._hands]:
		assert_false(rig.active, "%s sleeps" % rig.name)
	_live(DT)
	assert_eq(_rigs._feet.influence, 1.0, "seen again: the feet on the ground at once")
	assert_true(_hands().active)
	assert_eq(_hands()._holds[0].weight, 1.0, "and the hands on the crate")
	_rigs.sleep()
	_body.carries = false  # put down meanwhile
	_live(DT)
	assert_false(_hands().active, "nothing in the hands any more")
	assert_eq(_hands()._holds[0].weight, 0.0)
	_body.carries = true  # and picked up before our eyes
	_live(BodyRigs.HANDS_ASK_S + 0.1)
	assert_between(_hands()._holds[0].weight, 0.1, 0.9, "the hands go to it")


func test_what_was_worked_unseen_is_not_played_late() -> void:
	_body.reach_point = Vector3(0.28, 1.25, -0.45)
	_camera.position = Vector3(0.0, 1.6, -40.0)
	_live(1.0)
	_body.reach_serial += 1
	_live(0.3)
	_camera.position = Vector3(0.0, 1.6, -2.5)
	for k in 12:  # (it notices the camera within BodyRigs.ASK_S; a hand would be back after REACH_S)
		_live(0.05)
		assert_false(_hands().holds(1), "worked by a body too far to be looked at")
	_rigs.sleep()
	_body.reach_serial += 1
	_live(0.3)
	assert_false(_hands().holds(1), "or off the screen")
	_body.reach_serial += 1
	_live(0.2)
	assert_true(_hands().holds(1), "the next one is seen")
	_rigs.sleep()
	_live(0.1)
	assert_false(_hands().holds(1), "but not what is left of it, seen again much later")


# Was (2026-12-25): an emote waved with its hands on the drill or the rail, and a driver kept a hand on the wrench.
func test_a_gesture_has_its_arms() -> void:
	var tool := Tool.new()
	add_child_autofree(tool)
	tool.mount = Node3D.new()
	_body.add_child(tool.mount)
	for side in 2:
		var grip := Node3D.new()
		grip.name = BodyRigs.GRIPS[side]
		grip.position = Vector3(0.15 if side == 1 else -0.15, 1.15, -0.4)
		tool.mount.add_child(grip)
	_body.mining_tool = tool
	_live(0.6)
	assert_true(_hands().holds(0) and _hands().holds(1), "a tool out, in both hands")
	_rigs.gesturing = true
	_live(0.2)
	assert_true(_hands().holds(0) and _hands().holds(1), "the gesture at a button too far for a hand leaves it there")
	tool.put_away = true
	_live(0.2)
	assert_false(_hands().holds(0) or _hands().holds(1), "an emote has them (CharacterAnimator puts the tool on the belt)")
	_rigs.gesturing = false
	tool.put_away = false
	_live(0.2)
	assert_true(_hands().holds(0) and _hands().holds(1))
	_body.locomotion_sample = {"seated": true, "driver": true}
	_live(0.2)
	assert_false(_hands().holds(0) or _hands().holds(1), "a driver has a wheel")
	_body.locomotion_sample = {"planar_speed": 1.0}  # up and away, to a rail
	_body.mining_tool = null
	_live(0.2)
	_body.locomotion_sample = {}
	Handrails._rails.clear()
	var rail := Node3D.new()
	add_child_autofree(rail)
	Handrails.add(rail, Vector3(0.35, 0.95, -2.0), Vector3(0.35, 0.95, 2.0))
	_live(1.5)
	assert_true(_hands().holds(1), "a rail runs by its right hand")
	_rigs.gesturing = true
	_live(0.2)
	assert_false(_hands().holds(1), "but it waves")
	Handrails._rails.clear()


# Was (2026-12-25): seen again after it had turned round, a body had its hand stretched to where the rail had been.
func test_the_rail_is_looked_for_again_once_seen_again() -> void:
	Handrails._rails.clear()
	var rail := Node3D.new()
	add_child_autofree(rail)
	Handrails.add(rail, Vector3(0.35, 0.95, -2.0), Vector3(0.35, 0.95, 2.0))
	_live(1.5)
	assert_true(_hands().holds(1) and not _hands().holds(0), "the rail is on its right")
	_rigs.sleep()
	_body.rotate_y(PI)
	_camera.position = Vector3(0.0, 1.6, 2.5)
	_live(0.05)
	assert_true(_hands().holds(0) and not _hands().holds(1), "and now on its left")
	Handrails._rails.clear()


func test_the_drill_is_held_by_its_two_grips() -> void:
	var tool := Tool.new()
	add_child_autofree(tool)
	var mount := Node3D.new()
	var own := MiningTool.new()
	mount.position = own.equipment_hand_offset_others
	var turn: Vector3 = own.equipment_item_rotation_deg
	own.free()
	_body.add_child(mount)
	var drill: Node3D = (load(DRILL) as PackedScene).instantiate()
	drill.process_mode = Node.PROCESS_MODE_DISABLED
	drill.rotation_degrees = turn
	mount.add_child(drill)
	tool.mount = mount
	_body.mining_tool = tool
	_live(0.6)
	for side in 2:
		var grip: Node3D = drill.find_child(BodyRigs.GRIPS[side], true, false)
		assert_not_null(grip, "the drill has its %s" % BodyRigs.GRIPS[side])
		assert_true(_hands().holds(side), "hand %d on it" % side)
		assert_almost_eq(_rigs._in_body() * _hands()._holds[side].at, LocalFrame.of(grip, _body).origin, Vector3.ONE * 0.001)
	assert_lt(LocalFrame.of(drill.find_child("GripLeft", true, false), _body).origin.z,
			LocalFrame.of(drill.find_child("GripRight", true, false), _body).origin.z - 0.2, "the left hand ahead of the right")


func test_a_drill_at_work_stays_in_the_hands() -> void:
	var rest := Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(0.12, 1.0, -0.34))
	var grip := Vector3(0.16, 0.155, -0.023)
	var tip := Vector3(-0.55, 0.24, 0.0)
	var reach := Vector2(0.12, 0.2)
	var hand: Vector3 = rest * grip
	for hit: Vector3 in [Vector3(0.0, 1.2, -0.95), Vector3(-0.15, 0.8, -0.9), Vector3(0.3, 1.55, -0.85)]:
		var held: Transform3D = MiningTool.held_at_work(rest, hit, grip, tip, reach)
		assert_lt((held * tip).distance_to(hit), 0.001, "the bit on the rock at %s" % hit)
		assert_lt((held * grip).distance_to(hand), 0.2 + 1e-4, "its rear grip no further than the hands follow")
	var far: Transform3D = MiningTool.held_at_work(rest, Vector3(0.0, 1.2, -4.0), grip, tip, reach)
	assert_almost_eq((far * grip).distance_to(hand), 0.2, 0.001, "a far rock: as far as they follow")
	assert_true(MiningTool.held_at_work(rest, Vector3(0.0, 1.2, 1.0), grip, tip, reach).is_equal_approx(rest), "nothing behind")


func test_a_hand_goes_to_what_is_worked() -> void:
	for case: Array in [[Vector3(0.28, 1.25, -0.45), 1], [Vector3(-0.28, 1.25, -0.45), 0], [Vector3(0.0, 1.25, -0.45), 1]]:
		_live(0.6)
		_body.reach_point = case[0]
		_body.reach_serial += 1
		assert_true(_rigs.takes_reach(), "within reach at %s" % case[0])
		_live(0.3)
		assert_true(_hands().holds(case[1]), "hand %d goes" % case[1])
		assert_false(_hands().holds(1 - case[1]), "alone")
		_live(1.0)
		assert_false(_hands().holds(case[1]), "and comes back")
	_body.reach_point = Vector3(0.0, 1.2, -2.0)
	_body.reach_serial += 1
	assert_false(_rigs.takes_reach(), "too far for a hand: the clip's gesture")


func test_the_fingertips_touch_what_is_worked() -> void:
	for point: Vector3 in [Vector3(0.3, 1.1, -0.55), Vector3(0.1, 1.7, -0.45), Vector3(-0.3, 0.9, -0.5)]:
		for side in 2:
			var held: Array = BodyRigs.touching(point, side)
			assert_eq(held[0], point)
			assert_eq(held[4], BodyHands.Grip.POINTS, "touched with the tip of the index")
			assert_lt((held[2] as Vector3).z, -0.5, "pointing ahead")
			assert_lt((held[1] as Vector3).y, 0.0, "the palm down")
			assert_lt((held[1] as Vector3).x * (1.0 if side == 1 else -1.0), 0.0, "and turned in")
	assert_eq(BodyRigs.touching(BodyRigs.REACH_FROM + Vector3.BACK, 1)[2], Vector3.FORWARD, "right behind the shoulder: still a way to point")


func test_the_slope_is_read_under_a_body_that_never_walked() -> void:
	var planet := Planet.new()
	planet.process_mode = Node.PROCESS_MODE_DISABLED
	autofree(planet)
	var ground := SlopedGround.new()
	ground.at = Vector3(0.0, 6000.0, 0.0)
	ground.rise = Vector3(0.2, 0.0, -0.3)
	planet.planet_data = ground
	var asked: int = ground.reads
	_rigs._feet.drive(1.0, Transform3D(Basis.IDENTITY, ground.at), 1, Vector3.ZERO, 0.0)
	_rigs._feet._process_modification_with_delta(DT)
	assert_true(_rigs._feet.asks_slope(), "it stands on nothing it knows")
	_body.position = ground.at
	for k in 12:
		_rigs._read_slope(planet)
		await get_tree().process_frame
	assert_eq(ground.reads - asked, 3, "three heights, once")
	assert_false(_rigs._feet.asks_slope())
	assert_almost_eq(_rigs._feet._feet.Rise(), ground.rise, Vector3.ONE * 0.005, "the slope of that ground")


func test_a_body_over_the_ground_stands_level() -> void:
	var ground := SlopedGround.new()
	ground.at = Vector3(0.0, 6000.0, 0.0)
	ground.rise = Vector3(0.2, 0.0, -0.3)
	var slope := StandingSlope.new(ground, Vector3(0.0, 6004.0, 0.0))
	for k in 3:
		slope.add(TAU * k / 3.0)
	assert_eq(slope.rise, Vector3.ZERO, "on a roof the client has no collision of")


func test_only_the_nearest_bodies_have_it() -> void:
	BodyRigs._asking.clear()
	for i in 12:
		BodyRigs.among_nearest(1000 + i, 1.0 + i * 0.5)
	assert_true(BodyRigs.among_nearest(1000, 1.0), "the nearest has it")
	assert_true(BodyRigs.among_nearest(1000 + BodyRigs.MOST_BODIES - 1, 1.0 + (BodyRigs.MOST_BODIES - 1) * 0.5), "the last of the few")
	assert_false(BodyRigs.among_nearest(1000 + BodyRigs.MOST_BODIES, 1.0 + BodyRigs.MOST_BODIES * 0.5), "not the next")
	assert_false(BodyRigs.among_nearest(5000, BodyRigs.FARTHEST_M + 0.1), "nor anyone that far")
	for i in 12:
		BodyRigs.among_nearest(1000 + i, INF)
	assert_eq(BodyRigs._asking.size(), 0, "who wants it no more is forgotten")


func test_a_passenger_s_hands_lie_on_its_thighs() -> void:
	_body.locomotion_sample = {"seated": true}
	_live(0.3)
	assert_true(_hands().on_lap, "nothing else to do")
	assert_true(_hands().active)
	_body.locomotion_sample = {"seated": true, "driver": true}
	_live(1.0)
	assert_false(_hands().on_lap, "a driver's are on the wheel")
	assert_false(_hands().active)
	_body.locomotion_sample = {"seated": true}
	_live(0.3)
	_camera.position = Vector3(0.0, 1.6, -40.0)
	_live(1.0)
	assert_false(_hands().on_lap, "nobody near to see them")
