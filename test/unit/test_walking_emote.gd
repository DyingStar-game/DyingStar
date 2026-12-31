extends GutTest
## The emote that walks ("walk_now_we_are_free"): the server takes the body ahead at the pace of the clip's own steps, the player only
## steers, and anything else they do ends it, for everyone.

const LED_WALK := preload("res://scenes/player/led_walk.gd")
const ANIM_SET := preload("res://scenes/_universe/characters/humanoids/ual_animation_set.tres")
const LIBRARY: AnimationLibrary = preload("res://assets/_universe/characters/humanoids/man_ddurieux_animations.res")
const KEY := "walk_now_we_are_free"
const DT: float = 1.0 / 60.0


## A Player whose words to the clients are kept.
class Said:
	extends Player

	var actions: PackedStringArray = []

	func server_send_properties_to_client(data: Dictionary) -> void:
		if data.has("action"):
			actions.append(data["action"])


var _player: Said
var _role: PlayerServer


## A player on the server, on its feet in a frame of its own; its scene and its physics are not needed here.
func before_each() -> void:
	var ground: Node3D = autofree(Node3D.new())
	_player = Said.new()
	ground.add_child(_player)
	_role = autofree(PlayerServer.new())
	_role.player = _player


func _emote(key: String) -> void:
	_role.server_action_received({"action": "emote", "key": key})


func _walks() -> bool:
	return _role._led != null and _role._led_for == PlayerServer.Led.EMOTE


func test_the_wheel_offers_it() -> void:
	assert_true(EmoteCatalog.WHEEL.any(func(entry: Dictionary) -> bool: return entry.get("key") == KEY))
	for key: String in EmoteCatalog.EMOTES:
		assert_eq(EmoteCatalog.walks_at(key) > 0.0, key == KEY, key)
	assert_eq(EmoteCatalog.walks_at("no such emote"), 0.0)


func test_the_body_goes_at_the_pace_of_its_steps() -> void:
	var clip: Animation = LIBRARY.get_animation(ANIM_SET.get(EmoteCatalog.get_emote(KEY)["idle"]))
	assert_ne(clip.loop_mode, Animation.LOOP_NONE, "for as long as they want")
	assert_almost_eq(EmoteCatalog.walks_at(KEY), float(clip.get_meta(&"ground_speed")), 0.005)


func test_it_walks_ahead_until_a_key_is_pressed() -> void:
	_emote(KEY)
	assert_true(_walks())
	assert_eq(_player.actions, PackedStringArray(["emote:%s:1" % KEY]))
	_role._server_update_led_walk(DT)
	assert_eq(_player.input_direction, Vector2(0.0, -1.0), "the key ahead, held for the player")
	_player.input_from_server["input_direction"] = Vector2(1.0, 0.0)
	_role._server_update_led_walk(DT)
	assert_null(_role._led)
	assert_eq(_player.input_direction, Vector2(1.0, 0.0), "the owner's key at once")
	assert_eq(_player.actions[-1], "emote::2", "everyone is told it is over")


func test_anything_else_they_do_ends_it() -> void:
	for what: String in ["jump", "crouch", "ask to crouch", "take a load", "fall"]:
		_player.actions.clear()
		_emote(KEY)
		assert_true(_walks(), what)
		match what:
			"jump": _player.is_jumping = true
			"crouch": _role._stance = 1
			"ask to crouch": _role._stance_request = 1
			"take a load": _player.hands_item = autofree(Node3D.new())
			"fall":
				_role._was_airborne = true
				_role._led_air_s = PlayerServer.EMOTE_WALK_AIR_S
		_role._server_update_led_walk(DT)
		assert_null(_role._led, what)
		assert_eq(_player.input_direction, Vector2.ZERO, what)
		assert_string_starts_with(_player.actions[-1], "emote::", what)
		_player.is_jumping = false
		_role._stance = 0
		_role._stance_request = 0
		_player.hands_item = null


func test_another_emote_takes_over() -> void:
	_emote(KEY)
	_emote("dance")
	assert_null(_role._led)
	assert_eq(_player.actions, PackedStringArray(["emote:%s:1" % KEY, "emote:dance:2"]), "one word: the last of two is all that is kept")


func test_refused_to_who_cannot_walk_it() -> void:
	for what: String in ["seated", "weightless", "loaded", "walked back"]:
		match what:
			"seated": _player.piloting = true
			"weightless": _player.floating = true
			"loaded": _player.hands_item = autofree(Node3D.new())
			"walked back":  # retreat(), which wants the body in the world
				_role._led = LED_WALK.new()
				_role._led_for = PlayerServer.Led.RETREAT
		_player.actions.clear()
		_emote(KEY)
		assert_false(_walks(), what)
		assert_eq(_player.actions.size(), 0, what)
		_player.piloting = false
		_player.floating = false
		_player.hands_item = null
	assert_not_null(_role._led, "the walk back goes on")
	_emote("dance")
	assert_eq(_player.actions, PackedStringArray(["emote:dance:1"]), "an emote that stays there asks for nothing")


func test_one_nobody_knows_is_nothing() -> void:
	_emote("no such emote")
	assert_eq(_player.actions.size(), 0)


func test_a_teleport_ends_it_and_says_so() -> void:
	_emote(KEY)
	_role.cancel_scripted_motion()
	assert_null(_role._led)
	assert_eq(_player.actions[-1], "emote::2")
