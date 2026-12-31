extends GutTest
## A crate taken off the ground, or laid on it, with the whole body: when the server has the body do it, the step it takes to it first,
## and what ends it. The crate itself changes hands at once, as it always did.

const CrateGesture := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")
const DT: float = 1.0 / 60.0
const EYE: float = 1.6
const AT_THE_FEET := Vector3(0.0, 0.2, -0.5)


## A Player whose words to the clients are kept.
class Said:
	extends Player

	var actions: PackedStringArray = []

	func server_send_properties_to_client(data: Dictionary) -> void:
		if data.has("action"):
			actions.append(data["action"])


var _player: Said
var _role: PlayerServer
var _crate: RigidBody3D


## A player on the server, on its feet in a frame of its own; its scene and its physics are not needed here.
func before_each() -> void:
	var ground: Node3D = autofree(Node3D.new())
	_player = Said.new()
	ground.add_child(_player)
	_player.camera_pivot = autofree(Node3D.new())
	_player.camera_pivot.position.y = EYE
	_player.camera_pivot_rest = Vector3(0.0, EYE, 0.0)
	_role = autofree(PlayerServer.new())
	_role.player = _player
	_crate = RigidBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3.ONE * 0.4
	_crate.add_child(shape)
	_player.add_child(_crate)
	_crate.position = AT_THE_FEET


func _begin(kind: StringName = CrateGesture.LIFT) -> String:
	return _role._begin_crate_gesture(kind, _crate)


func _watch(seconds: float) -> void:
	for tick in roundi(seconds / DT):
		if _role._crate_eye_s > 0.0:
			_role._server_watch_crate_gesture(DT)


func test_a_body_that_stands_there_does_it_whole() -> void:
	for kind: StringName in [CrateGesture.LIFT, CrateGesture.PLACE]:
		_role._crate_count = 0
		assert_eq(_begin(kind), "crate:%s:0:1" % kind)
		assert_null(_role._led, "no step is missing")
		_player.actions.clear()
		_watch(float(CrateGesture.LASTS[kind]) + PlayerServer.CRATE_EYE_BACK_S + 0.1)
		assert_eq(_role._crate_left_s, 0.0)
		assert_eq(_player.actions.size(), 0, "over at its own end: nobody has to be told")


func test_the_step_that_is_missing_comes_first() -> void:
	_crate.position = AT_THE_FEET + Vector3(0.0, 0.0, -0.5)
	assert_eq(_begin(), "crate:lift:500:1", "half a metre at %.1f m/s" % PlayerServer.CRATE_WALK_SPEED)
	assert_not_null(_role._led)
	assert_eq(_role._led_for, PlayerServer.Led.CRATE)
	assert_eq(_role._led.speed, PlayerServer.CRATE_WALK_SPEED)
	assert_almost_eq(_role._crate_left_s, 0.5 + float(CrateGesture.LASTS[CrateGesture.LIFT]), 0.001)


func test_one_that_lies_askew_is_walked_to_no_nearer_than_its_corner() -> void:
	_crate.position = Vector3(0.0, 0.2, -1.0)
	_crate.basis = Basis(Vector3.UP, PI * 0.25)
	var corner: float = 1.0 - 0.2 * sqrt(2.0)
	assert_eq(_begin(CrateGesture.PLACE), "crate:place:%d:1" % roundi((corner - CrateGesture.NEAR_M) * 1000.0), "solid already: not into it")


func test_not_by_who_cannot_or_does_something_else() -> void:
	for what: String in ["npc", "vr", "seated", "weightless", "in the air", "walking", "a key held", "jumping", "crouched", "asked to crouch",
			"reading the DataPad", "walked back", "a shelf", "too far"]:
		var body := {"npc": &"is_npc", "seated": &"piloting", "weightless": &"floating", "jumping": &"is_jumping",
				"reading the DataPad": &"datapad_raised"}
		if body.has(what):
			_player.set(body[what], true)
		match what:
			"vr": _role._in_vr = true
			"in the air": _role._was_airborne = true
			"walking": _player.velocity = Vector3(0.5, 0.0, 0.0)
			"a key held": _player.input_from_server["input_direction"] = Vector2(0.0, -1.0)
			"crouched": _role._stance = 1
			"asked to crouch": _role._stance_request = 1
			"walked back": _role._led = PlayerServer.LED_WALK.new()
			"a shelf": _crate.position.y = 0.9
			"too far": _crate.position.z = -1.8
		assert_eq(_begin(), "", what)
		assert_eq(_role._crate_left_s, 0.0, what)
		if body.has(what):
			_player.set(body[what], false)
		_role._in_vr = false
		_role._was_airborne = false
		_player.velocity = Vector3.ZERO
		_player.input_from_server["input_direction"] = Vector2.ZERO
		_role._stance = 0
		_role._stance_request = 0
		_role._led = null
		_crate.position = AT_THE_FEET
	assert_eq(_begin(), "crate:lift:0:1", "none of that: it does")


func test_a_player_in_vr_is_known_by_their_hands() -> void:
	_role.server_action_received({"action": "update_property", "vr_hands": "A".repeat(VrHandsCodec.TEXT_LENGTH)})
	assert_true(_role._in_vr)
	_role.server_action_received({"action": "update_property", "vr_hands": ""})
	assert_false(_role._in_vr, "the headset is off")


func test_anything_else_the_player_does_ends_it_for_everyone() -> void:
	for what: String in ["a key", "jump", "crouch", "seat"]:
		_player.actions.clear()
		_role._crate_count = 0
		_crate.position = AT_THE_FEET + Vector3(0.0, 0.0, -0.5)
		_begin()
		_watch(0.2)
		assert_eq(_player.actions.size(), 0, what)
		match what:
			"a key": _player.input_from_server["input_direction"] = Vector2(1.0, 0.0)
			"jump": _player.is_jumping = true
			"crouch": _role._stance_request = 1
			"seat": _player.piloting = true
		_watch(DT)
		assert_eq(_player.actions, PackedStringArray(["crate::2"]), what)
		assert_null(_role._led, "%s: nor does it walk on" % what)
		_watch(1.0)
		assert_eq(_player.actions.size(), 1, "%s: said once" % what)
		_player.input_from_server["input_direction"] = Vector2.ZERO
		_player.is_jumping = false
		_role._stance_request = 0
		_player.piloting = false


func test_asked_again_before_it_is_over_is_at_once() -> void:
	_begin()
	_watch(1.0)
	assert_eq(_begin(CrateGesture.PLACE), "crate::2")
	assert_eq(_role._crate_left_s, 0.0)
	assert_eq(_begin(CrateGesture.LIFT), "crate:lift:0:3", "and the next one is whole again")


func test_an_emote_takes_over() -> void:
	_crate.position = AT_THE_FEET + Vector3(0.0, 0.0, -0.5)
	_begin()
	_role.server_action_received({"action": "emote", "key": "dance"})
	assert_null(_role._led)
	assert_eq(_role._crate_left_s, 0.0)
	assert_eq(_player.actions, PackedStringArray(["emote:dance:1"]), "one word: the last of two is all that is kept")


func test_a_teleport_ends_it() -> void:
	_begin()
	_role.cancel_scripted_motion()
	assert_eq(_role._crate_left_s, 0.0)


func test_the_arms_stay_where_they_are_while_the_eye_goes_down_with_the_head() -> void:
	_role._carry_half = Vector3.ONE * 0.2
	var held: float = _role._carry_mount_transform().origin.y
	_begin()
	_player.camera_pivot.position.y = 0.7  # bent over it
	_watch(1.0)
	assert_almost_eq(_role._carry_mount_transform().origin.y, held, 0.001)
	_role._stop_gesture()
	_watch(PlayerServer.CRATE_EYE_BACK_S * 0.5)
	assert_almost_eq(_role._carry_mount_transform().origin.y, held, 0.001, "nor while it comes up again")
	_player.camera_pivot.position.y = 1.5
	_watch(PlayerServer.CRATE_EYE_BACK_S)
	assert_lt(_role._carry_mount_transform().origin.y, held, "then they follow it again")
